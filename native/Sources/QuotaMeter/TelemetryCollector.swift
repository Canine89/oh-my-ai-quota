import Foundation
import SQLite3

final class TelemetryCollector {
    private let fm = FileManager.default
    private let home = FileManager.default.homeDirectoryForCurrentUser.path

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoStandard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = .current
        return f
    }()

    private static let dayLabelFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd"
        f.timeZone = .current
        return f
    }()

    private func parseISO(_ str: String?) -> Date? {
        guard let str = str, !str.isEmpty else { return nil }
        if let d = Self.isoFractional.date(from: str) { return d }
        if let d = Self.isoStandard.date(from: str) { return d }
        // Handle microsecond precision ISO strings like 2026-11-28T16:00:00.109428+00:00
        let cleaned = str.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return Self.isoStandard.date(from: cleaned)
    }

    private func formatISO(_ date: Date) -> String {
        Self.isoStandard.string(from: date)
    }

    private func formatResetCountdown(_ date: Date?, now: Date) -> String? {
        guard let date = date else { return nil }
        let diff = date.timeIntervalSince(now)
        if diff <= 0 { return "리셋 완료" }
        let totalMin = Int(diff / 60)
        let days = totalMin / (60 * 24)
        let hours = (totalMin % (60 * 24)) / 60
        let mins = totalMin % 60
        if days > 0 {
            return "\(days)D \(hours)H"
        } else if hours > 0 {
            return "\(hours)H \(mins)M"
        } else {
            return "\(max(1, mins))M"
        }
    }

    private func runShell(_ executable: String, args: [String], timeoutSec: TimeInterval = 8.0) -> (Int32, String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        var env = ProcessInfo.processInfo.environment
        let extraPaths = [
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin"
        ]
        let existingPath = env["PATH"] ?? ""
        env["PATH"] = (extraPaths + [existingPath]).joined(separator: ":")
        proc.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
        } catch {
            return (-1, "")
        }

        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }
        let waitResult = sem.wait(timeout: .now() + timeoutSec)
        if waitResult == .timedOut {
            proc.terminate()
            return (-2, "")
        }

        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8) ?? ""
        return (proc.terminationStatus, text)
    }

    private func findBinary(_ name: String) -> String? {
        let candidates = [
            "\(home)/.local/bin/\(name)",
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)"
        ]
        for c in candidates where fm.isExecutableFile(atPath: c) {
            return c
        }
        return nil
    }

    func collect() -> TelemetrySnapshot {
        let start = Date()
        let now = start

        // Build 7-day rolling bucket map
        var dayOrder: [String] = []
        var dayTotals: [String: (claude: Int64, codex: Int64, gemini: Int64, input: Int64, output: Int64, cache: Int64)] = [:]
        let cal = Calendar.current
        for offset in stride(from: -6, through: 0, by: 1) {
            if let d = cal.date(byAdding: .day, value: offset, to: now) {
                let key = Self.dayKeyFormatter.string(from: d)
                dayOrder.append(key)
                dayTotals[key] = (0, 0, 0, 0, 0, 0)
            }
        }

        let lock = NSLock()
        var agentsByOrder: [Int: AgentStatus] = [:]
        var allSessions: [SessionItem] = []

        func addDaily(date: Date, agent: String, input: Int64, output: Int64, cache: Int64, total: Int64) {
            let key = Self.dayKeyFormatter.string(from: date)
            lock.lock()
            defer { lock.unlock() }
            guard var cur = dayTotals[key] else { return }
            switch agent {
            case "claude": cur.claude += total
            case "codex": cur.codex += total
            case "gemini": cur.gemini += total
            default: break
            }
            cur.input += input
            cur.output += output
            cur.cache += cache
            dayTotals[key] = cur
        }

        func appendSessions(_ items: [SessionItem]) {
            lock.lock()
            allSessions.append(contentsOf: items)
            lock.unlock()
        }

        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let status = self.collectAntigravity(now: now)
            lock.lock(); agentsByOrder[0] = status; lock.unlock()
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let (status, sessions) = self.collectCodex(now: now, addDaily: addDaily)
            lock.lock(); agentsByOrder[1] = status; lock.unlock()
            appendSessions(sessions)
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let (status, sessions) = self.collectClaude(now: now, addDaily: addDaily)
            lock.lock(); agentsByOrder[2] = status; lock.unlock()
            appendSessions(sessions)
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let (status, sessions) = self.collectCursor(now: now)
            lock.lock(); agentsByOrder[3] = status; lock.unlock()
            appendSessions(sessions)
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let (status, sessions) = self.collectGemini(now: now, addDaily: addDaily)
            lock.lock(); agentsByOrder[4] = status; lock.unlock()
            appendSessions(sessions)
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let status = self.collectGitHub(now: now)
            lock.lock(); agentsByOrder[5] = status; lock.unlock()
            group.leave()
        }

        group.wait()

        let orderedAgents = (0...5).compactMap { agentsByOrder[$0] }

        let dailyBurn: [DailyBurn] = dayOrder.map { key in
            let v = dayTotals[key] ?? (0, 0, 0, 0, 0, 0)
            let parts = key.split(separator: "-")
            let label = parts.count == 3 ? "\(parts[1])/\(parts[2])" : key
            return DailyBurn(
                date: key,
                label: label,
                totalTokens: v.claude + v.codex + v.gemini,
                claudeTokens: v.claude,
                codexTokens: v.codex,
                geminiTokens: v.gemini,
                inputTokens: v.input,
                outputTokens: v.output,
                cacheTokens: v.cache
            )
        }

        allSessions.sort { $0.timestamp > $1.timestamp }
        let topSessions = Array(allSessions.prefix(24))

        let installedCount = orderedAgents.filter { $0.installed }.count
        let loggedInCount = orderedAgents.filter { $0.loggedIn }.count
        let quotaAgents = orderedAgents.filter { $0.primaryRemainingPercent != nil }
        let freshQuotaAgents = quotaAgents.filter { ag in
            ag.buckets.contains { !$0.isStale && $0.remainingPercent != nil }
        }
        let poolForLowest = freshQuotaAgents.isEmpty ? quotaAgents : freshQuotaAgents
        let lowest = poolForLowest.min { ($0.primaryRemainingPercent ?? 100) < ($1.primaryRemainingPercent ?? 100) }

        let summary = TelemetrySummary(
            installedCount: installedCount,
            loggedInCount: loggedInCount,
            quotaTrackedCount: quotaAgents.count,
            lowestRemainingPercent: lowest?.primaryRemainingPercent,
            lowestRemainingAgent: lowest?.name,
            totalTokens7d: orderedAgents.reduce(0) { $0 + $1.tokens7d },
            totalTokens24h: orderedAgents.reduce(0) { $0 + $1.tokens24h },
            totalTokens5h: orderedAgents.reduce(0) { $0 + $1.tokens5h }
        )

        let durationMs = Int(Date().timeIntervalSince(start) * 1000)

        return TelemetrySnapshot(
            generatedAt: formatISO(now),
            hostName: Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
            refreshDurationMs: durationMs,
            summary: summary,
            agents: orderedAgents,
            dailyBurn: dailyBurn,
            recentSessions: topSessions
        )
    }

    // MARK: - 01. Antigravity (Official `agy usage --json`)
    private func collectAntigravity(now: Date) -> AgentStatus {
        let bin = findBinary("agy")
        let appInstalled = fm.fileExists(atPath: "/Applications/Antigravity.app")
        let installed = bin != nil || appInstalled

        var buckets: [QuotaBucket] = []
        var loggedIn = false
        var extraMetrics: [ExtraMetric] = []
        var account: String? = nil

        // Read google account from ~/.gemini/google_accounts.json if present
        let gAccPath = "\(home)/.gemini/google_accounts.json"
        if let data = fm.contents(atPath: gAccPath),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let active = obj["active"] as? String, !active.isEmpty {
            account = active
        }

        // Count local conversations in ~/.gemini/antigravity/conversation_summaries.db
        let agDbPath = "\(home)/.gemini/antigravity/conversation_summaries.db"
        if fm.fileExists(atPath: agDbPath) {
            var db: OpaquePointer?
            if sqlite3_open_v2(agDbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK {
                defer { sqlite3_close(db) }
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM conversation_summaries", -1, &stmt, nil) == SQLITE_OK {
                    if sqlite3_step(stmt) == SQLITE_ROW {
                        let cnt = sqlite3_column_int64(stmt, 0)
                        extraMetrics.append(ExtraMetric(label: "저장된 대화", value: "\(cnt)건"))
                    }
                    sqlite3_finalize(stmt)
                }
            }
        }

        if let bin = bin {
            let (code, output) = runShell(bin, args: ["usage", "--json"], timeoutSec: 12.0)
            if code == 0, let jsonStart = output.firstIndex(of: "{"),
               let data = String(output[jsonStart...]).data(using: .utf8),
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let cmd = root["command"] as? [String: Any],
               let cmdData = cmd["data"] as? [String: Any],
               let groups = cmdData["groups"] as? [[String: Any]] {
                loggedIn = true
                for g in groups {
                    let gName = g["name"] as? String ?? "Models"
                    let gDesc = g["description"] as? String
                    let shortGroup = gName.contains("Gemini") ? "Gemini" : "Claude · GPT"
                    let gBuckets = g["buckets"] as? [[String: Any]] ?? []
                    for b in gBuckets {
                        let bid = b["id"] as? String ?? UUID().uuidString
                        let win = b["window"] as? String ?? "5h"
                        let remFrac = b["remaining_fraction"] as? Double ?? 1.0
                        let remPct = max(0, min(100, (remFrac * 1000).rounded() / 10.0))
                        let usedPct = max(0, min(100, ((100.0 - remPct) * 10).rounded() / 10.0))
                        let resetRaw = b["reset_time"] as? String
                        let resetDate: Date? = {
                            guard let r = resetRaw, !r.hasPrefix("1970-") else { return nil }
                            return parseISO(r)
                        }()
                        let winLabel = win == "5h" ? "5시간 한도" : "주간 한도"
                        buckets.append(QuotaBucket(
                            id: bid,
                            label: "\(shortGroup) · \(winLabel)",
                            windowType: win,
                            remainingPercent: remPct,
                            usedPercent: usedPct,
                            resetAt: resetDate.map { formatISO($0) },
                            resetHuman: resetDate != nil ? formatResetCountdown(resetDate, now: now) : "미소진",
                            detail: gDesc?.replacingOccurrences(of: "Models within this group: ", with: ""),
                            isStale: false
                        ))
                    }
                }
            }
        }

        // Choose tightest active bucket as primary readout
        let primaryBucket = buckets.min { ($0.remainingPercent ?? 100) < ($1.remainingPercent ?? 100) }
        if !buckets.isEmpty {
            extraMetrics.insert(ExtraMetric(label: "모델 풀", value: "\(buckets.count / 2)개 그룹"), at: 0)
        }

        return AgentStatus(
            id: "antigravity",
            indexCode: "01 · AGY",
            name: "Antigravity",
            vendor: "Google DeepMind",
            installed: installed,
            loggedIn: loggedIn,
            account: account,
            plan: "GOOGLE OAUTH",
            cliVersion: bin != nil ? "CLI + Desktop" : "Desktop",
            sourceKind: "live_cli",
            sourceLabel: "실시간 CLI 쿼터",
            sourcePath: "agy usage --json",
            lastUpdatedAt: formatISO(now),
            primaryRemainingPercent: primaryBucket?.remainingPercent,
            primaryWindowLabel: primaryBucket?.label,
            primaryResetAt: primaryBucket?.resetAt,
            buckets: buckets,
            tokens5h: 0,
            tokens24h: 0,
            tokens7d: 0,
            inputTokens7d: 0,
            outputTokens7d: 0,
            cacheTokens7d: 0,
            estimatedValueUsd7d: nil,
            extraMetrics: extraMetrics,
            models: [],
            notes: "공식 agy CLI에서 Gemini 및 3rd-party(Claude/GPT) 모델 풀의 5시간·주간 잔여 비율을 실시간으로 조회합니다."
        )
    }

    // MARK: - 02. Codex CLI (`~/.codex/sessions/**/*.jsonl` + `auth.json`)
    private func collectCodex(
        now: Date,
        addDaily: (Date, String, Int64, Int64, Int64, Int64) -> Void
    ) -> (AgentStatus, [SessionItem]) {
        let bin = findBinary("codex")
        let authPath = "\(home)/.codex/auth.json"
        let installed = bin != nil || fm.fileExists(atPath: "\(home)/.codex")

        var loggedIn = false
        var authMode = "unknown"
        if let data = fm.contents(atPath: authPath),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            authMode = obj["auth_mode"] as? String ?? "unknown"
            if authMode == "chatgpt" || (obj["tokens"] as? [String: Any]) != nil {
                loggedIn = true
            }
        }

        var cliVersion: String? = nil
        if let bin = bin {
            let (c, out) = runShell(bin, args: ["--version"], timeoutSec: 3.0)
            if c == 0 {
                cliVersion = out.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // Scan session JSONLs in ~/.codex/sessions
        let sessionsRoot = "\(home)/.codex/sessions"
        var jsonlFiles: [(path: String, mtime: Date)] = []
        if let enumerator = fm.enumerator(atPath: sessionsRoot) {
            while let rel = enumerator.nextObject() as? String {
                if rel.hasSuffix(".jsonl") {
                    let full = "\(sessionsRoot)/\(rel)"
                    let attrs = try? fm.attributesOfItem(atPath: full)
                    let mtime = attrs?[.modificationDate] as? Date ?? Date.distantPast
                    jsonlFiles.append((full, mtime))
                }
            }
        }
        jsonlFiles.sort { $0.mtime > $1.mtime }

        var latestRLDate: Date? = nil
        var planType: String? = nil
        var creditBalance: Double? = nil
        var primaryUsedPct: Double? = nil
        var primaryWindowMin: Int? = nil
        var primaryResetDate: Date? = nil
        var secondaryUsedPct: Double? = nil
        var secondaryWindowMin: Int? = nil
        var secondaryResetDate: Date? = nil
        var lastContextWindow: Int64 = 0

        let cut5h = now.addingTimeInterval(-5 * 3600)
        let cut24h = now.addingTimeInterval(-24 * 3600)
        let cut7d = now.addingTimeInterval(-7 * 86400)

        var tok5h: Int64 = 0
        var tok24h: Int64 = 0
        var tok7d: Int64 = 0
        var inp7d: Int64 = 0
        var out7d: Int64 = 0
        var cache7d: Int64 = 0
        var modelTotals: [String: (inp: Int64, out: Int64, cacheR: Int64, total: Int64)] = [:]
        var recentSessions: [SessionItem] = []

        for file in jsonlFiles {
            guard let content = try? String(contentsOfFile: file.path, encoding: .utf8) else { continue }
            let lines = content.split(separator: "\n")
            var sessionModel = "codex"
            var sessionTitle = URL(fileURLWithPath: file.path).deletingPathExtension().lastPathComponent
            var sessionMaxTotal: Int64 = 0
            var sessionMaxInput: Int64 = 0
            var sessionMaxOutput: Int64 = 0
            var sessionLastTs = file.mtime

            for lineSub in lines {
                let line = String(lineSub)
                if line.contains("turn_context") || line.contains("session_meta") {
                    if let d = line.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                       let payload = obj["payload"] as? [String: Any] {
                        if let m = payload["model"] as? String, !m.isEmpty {
                            sessionModel = m
                        }
                        if let cwd = payload["cwd"] as? String, !cwd.isEmpty {
                            sessionTitle = URL(fileURLWithPath: cwd).lastPathComponent
                        }
                    }
                    continue
                }
                guard line.contains("token_count") || line.contains("rate_limits") else { continue }
                guard let d = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                      let payload = obj["payload"] as? [String: Any] else { continue }

                let evDate = parseISO(obj["timestamp"] as? String) ?? file.mtime
                if evDate > sessionLastTs { sessionLastTs = evDate }

                if let rl = payload["rate_limits"] as? [String: Any] {
                    if latestRLDate == nil || evDate > latestRLDate! {
                        latestRLDate = evDate
                        if let pt = rl["plan_type"] as? String { planType = pt.uppercased() }
                        if let cr = rl["credits"] as? [String: Any], let balStr = cr["balance"] as? String, let bal = Double(balStr) {
                            creditBalance = bal
                        }
                        if let p = rl["primary"] as? [String: Any] {
                            primaryUsedPct = p["used_percent"] as? Double
                            primaryWindowMin = p["window_minutes"] as? Int
                            if let ra = p["resets_at"] as? Double {
                                primaryResetDate = Date(timeIntervalSince1970: ra)
                            } else if let ra = p["resets_at"] as? Int {
                                primaryResetDate = Date(timeIntervalSince1970: Double(ra))
                            }
                        }
                        if let s = rl["secondary"] as? [String: Any] {
                            secondaryUsedPct = s["used_percent"] as? Double
                            secondaryWindowMin = s["window_minutes"] as? Int
                            if let ra = s["resets_at"] as? Double {
                                secondaryResetDate = Date(timeIntervalSince1970: ra)
                            } else if let ra = s["resets_at"] as? Int {
                                secondaryResetDate = Date(timeIntervalSince1970: Double(ra))
                            }
                        }
                    }
                }

                if let info = payload["info"] as? [String: Any] {
                    if let cw = info["model_context_window"] as? Int64 {
                        lastContextWindow = max(lastContextWindow, cw)
                    } else if let cw = info["model_context_window"] as? Int {
                        lastContextWindow = max(lastContextWindow, Int64(cw))
                    }
                    if let tot = info["total_token_usage"] as? [String: Any] {
                        let tAll = (tot["total_tokens"] as? NSNumber)?.int64Value ?? 0
                        if tAll > sessionMaxTotal {
                            sessionMaxTotal = tAll
                            sessionMaxInput = (tot["input_tokens"] as? NSNumber)?.int64Value ?? 0
                            sessionMaxOutput = (tot["output_tokens"] as? NSNumber)?.int64Value ?? 0
                        }
                    }
                    if let last = info["last_token_usage"] as? [String: Any], evDate >= cut7d {
                        let lInp = (last["input_tokens"] as? NSNumber)?.int64Value ?? 0
                        let lCache = (last["cached_input_tokens"] as? NSNumber)?.int64Value ?? 0
                        let lOut = (last["output_tokens"] as? NSNumber)?.int64Value ?? 0
                        let lTot = (last["total_tokens"] as? NSNumber)?.int64Value ?? (lInp + lOut)
                        tok7d += lTot
                        inp7d += lInp
                        out7d += lOut
                        cache7d += lCache
                        if evDate >= cut24h { tok24h += lTot }
                        if evDate >= cut5h { tok5h += lTot }
                        addDaily(evDate, "codex", lInp, lOut, lCache, lTot)
                        var mCur = modelTotals[sessionModel] ?? (0, 0, 0, 0)
                        mCur.inp += lInp; mCur.out += lOut; mCur.cacheR += lCache; mCur.total += lTot
                        modelTotals[sessionModel] = mCur
                    }
                }
            }

            if sessionMaxTotal > 0 && recentSessions.count < 8 {
                recentSessions.append(SessionItem(
                    id: URL(fileURLWithPath: file.path).lastPathComponent,
                    agentId: "codex",
                    agentName: "Codex CLI",
                    title: sessionTitle,
                    model: sessionModel,
                    timestamp: formatISO(sessionLastTs),
                    totalTokens: sessionMaxTotal,
                    inputTokens: sessionMaxInput,
                    outputTokens: sessionMaxOutput
                ))
            }
        }

        var buckets: [QuotaBucket] = []
        if let used = primaryUsedPct {
            let isResetPast = primaryResetDate != nil && primaryResetDate! <= now
            let effUsed = isResetPast ? 0.0 : used
            let rem = max(0, min(100, ((100.0 - effUsed) * 10).rounded() / 10.0))
            let winLabel = (primaryWindowMin ?? 10080) >= 1440 ? "주간 한도 (7일)" : "5시간 한도"
            let winType = (primaryWindowMin ?? 10080) >= 1440 ? "weekly" : "5h"
            buckets.append(QuotaBucket(
                id: "codex-primary",
                label: winLabel,
                windowType: winType,
                remainingPercent: rem,
                usedPercent: effUsed,
                resetAt: primaryResetDate.map { formatISO($0) },
                resetHuman: formatResetCountdown(primaryResetDate, now: now),
                detail: "최신 세션 rate_limits 실측값",
                isStale: false
            ))
        }
        if let used = secondaryUsedPct {
            let isResetPast = secondaryResetDate != nil && secondaryResetDate! <= now
            let effUsed = isResetPast ? 0.0 : used
            let rem = max(0, min(100, ((100.0 - effUsed) * 10).rounded() / 10.0))
            let winLabel = (secondaryWindowMin ?? 300) >= 1440 ? "주간 한도" : "5시간 한도"
            let winType = (secondaryWindowMin ?? 300) >= 1440 ? "weekly" : "5h"
            buckets.append(QuotaBucket(
                id: "codex-secondary",
                label: winLabel,
                windowType: winType,
                remainingPercent: rem,
                usedPercent: effUsed,
                resetAt: secondaryResetDate.map { formatISO($0) },
                resetHuman: formatResetCountdown(secondaryResetDate, now: now),
                detail: "보조 레이트 리밋 윈도우",
                isStale: false
            ))
        }

        var extraMetrics: [ExtraMetric] = []
        if let bal = creditBalance {
            let fmt = NumberFormatter()
            fmt.numberStyle = .decimal
            fmt.maximumFractionDigits = 0
            let balStr = fmt.string(from: NSNumber(value: bal)) ?? "\(Int(bal))"
            extraMetrics.append(ExtraMetric(label: "잔여 크레딧", value: "\(balStr) CR"))
        }
        if lastContextWindow > 0 {
            extraMetrics.append(ExtraMetric(label: "컨텍스트 창", value: "\(lastContextWindow / 1000)K"))
        }
        extraMetrics.append(ExtraMetric(label: "세션 로그", value: "\(jsonlFiles.count)개"))

        let models = modelTotals.map { (k, v) in
            ModelUsage(model: k, inputTokens: v.inp, outputTokens: v.out, cacheReadTokens: v.cacheR, cacheWriteTokens: 0, totalTokens: v.total)
        }.sorted { $0.totalTokens > $1.totalTokens }

        let primaryBucket = buckets.min { ($0.remainingPercent ?? 100) < ($1.remainingPercent ?? 100) }

        let status = AgentStatus(
            id: "codex",
            indexCode: "02 · CDX",
            name: "Codex CLI",
            vendor: "OpenAI",
            installed: installed,
            loggedIn: loggedIn,
            account: authMode == "chatgpt" ? "ChatGPT OAuth" : authMode,
            plan: planType ?? "CHATGPT",
            cliVersion: cliVersion,
            sourceKind: "session_telemetry",
            sourceLabel: "세션 텔레메트리",
            sourcePath: "~/.codex/sessions/**/*.jsonl",
            lastUpdatedAt: latestRLDate.map { formatISO($0) },
            primaryRemainingPercent: primaryBucket?.remainingPercent,
            primaryWindowLabel: primaryBucket?.label,
            primaryResetAt: primaryBucket?.resetAt,
            buckets: buckets,
            tokens5h: tok5h,
            tokens24h: tok24h,
            tokens7d: tok7d,
            inputTokens7d: inp7d,
            outputTokens7d: out7d,
            cacheTokens7d: cache7d,
            estimatedValueUsd7d: nil,
            extraMetrics: extraMetrics,
            models: models,
            notes: "Codex CLI가 로컬 세션에 기록하는 공식 rate_limits 및 잔여 크레딧, 토큰 로그를 직접 집계합니다."
        )
        return (status, recentSessions)
    }

    // MARK: - 03. Claude Code (`~/.claude.json` + `~/.claude/projects/**/*.jsonl`)
    private func collectClaude(
        now: Date,
        addDaily: (Date, String, Int64, Int64, Int64, Int64) -> Void
    ) -> (AgentStatus, [SessionItem]) {
        let bin = findBinary("claude")
        let claudeJsonPath = "\(home)/.claude.json"
        let installed = bin != nil || fm.fileExists(atPath: claudeJsonPath)

        var loggedIn = false
        var account: String? = nil
        var plan: String? = nil
        var buckets: [QuotaBucket] = []
        var extraMetrics: [ExtraMetric] = []
        var cachedFetchedAt: Date? = nil
        var cliVersion: String? = nil

        if let bin = bin {
            let (c, out) = runShell(bin, args: ["--version"], timeoutSec: 3.0)
            if c == 0 {
                cliVersion = out.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        if let data = fm.contents(atPath: claudeJsonPath),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let oa = root["oauthAccount"] as? [String: Any] {
                account = oa["emailAddress"] as? String
                loggedIn = account != nil
                let tier = oa["organizationRateLimitTier"] as? String ?? ""
                let planName = oa["planDisplayName"] as? String ?? ""
                if tier.contains("max_20x") {
                    plan = "MAX 20X · \(planName.uppercased())"
                } else if !planName.isEmpty {
                    plan = planName.uppercased()
                } else {
                    plan = "PRO / MAX"
                }
            }

            if let cu = root["cachedUsageUtilization"] as? [String: Any] {
                if let ms = cu["fetchedAtMs"] as? Double {
                    cachedFetchedAt = Date(timeIntervalSince1970: ms / 1000.0)
                }
                if let util = cu["utilization"] as? [String: Any] {
                    if let fh = util["five_hour"] as? [String: Any],
                       let uPct = (fh["utilization"] as? NSNumber)?.doubleValue {
                        let rDate = parseISO(fh["resets_at"] as? String)
                        let stale = (rDate != nil && rDate! < now)
                        let rem = max(0, min(100, ((100.0 - uPct) * 10).rounded() / 10.0))
                        buckets.append(QuotaBucket(
                            id: "claude-5h",
                            label: "5시간 롤링 한도",
                            windowType: "5h",
                            remainingPercent: rem,
                            usedPercent: uPct,
                            resetAt: rDate.map { formatISO($0) },
                            resetHuman: stale ? "갱신 필요" : formatResetCountdown(rDate, now: now),
                            detail: stale ? "이전 리셋 시점 캐시 — /usage 실행 시 최신화" : "Claude Code 공식 캐시",
                            isStale: stale
                        ))
                    }
                    if let sd = util["seven_day"] as? [String: Any],
                       let uPct = (sd["utilization"] as? NSNumber)?.doubleValue {
                        let rDate = parseISO(sd["resets_at"] as? String)
                        let stale = (rDate != nil && rDate! < now)
                        let rem = max(0, min(100, ((100.0 - uPct) * 10).rounded() / 10.0))
                        buckets.append(QuotaBucket(
                            id: "claude-7d",
                            label: "주간 통합 한도",
                            windowType: "weekly",
                            remainingPercent: rem,
                            usedPercent: uPct,
                            resetAt: rDate.map { formatISO($0) },
                            resetHuman: stale ? "리셋 경과 (캐시)" : formatResetCountdown(rDate, now: now),
                            detail: stale ? "캐시 기준 잔여치 — Claude Code /usage로 최신 동기화" : "Claude Code 공식 주간 한도",
                            isStale: stale
                        ))
                    }
                }
            }
        }

        // Parse active Claude Code JSONL transcripts (last 7 days) with message.id deduplication!
        let projectsRoot = "\(home)/.claude/projects"
        let cut5h = now.addingTimeInterval(-5 * 3600)
        let cut24h = now.addingTimeInterval(-24 * 3600)
        let cut7d = now.addingTimeInterval(-7 * 86400)

        var activeFiles: [(path: String, mtime: Date, project: String)] = []
        if let enumerator = fm.enumerator(atPath: projectsRoot) {
            while let rel = enumerator.nextObject() as? String {
                if rel.hasSuffix(".jsonl") {
                    let full = "\(projectsRoot)/\(rel)"
                    if let attrs = try? fm.attributesOfItem(atPath: full),
                       let mtime = attrs[.modificationDate] as? Date,
                       mtime >= cut7d {
                        let folder = rel.split(separator: "/").first.map(String.init) ?? "workspace"
                        let cleanProj = folder
                            .replacingOccurrences(of: "-Users-\(NSUserName())-", with: "")
                            .replacingOccurrences(of: "-", with: "/")
                        activeFiles.append((full, mtime, cleanProj))
                    }
                }
            }
        }
        activeFiles.sort { $0.mtime > $1.mtime }

        struct MsgUsageRec {
            let date: Date
            let model: String
            let input: Int64
            let output: Int64
            let cacheRead: Int64
            let cacheWrite: Int64
        }

        var tok5h: Int64 = 0
        var tok24h: Int64 = 0
        var tok7d: Int64 = 0
        var inp7d: Int64 = 0
        var out7d: Int64 = 0
        var cacheRead7d: Int64 = 0
        var cacheWrite7d: Int64 = 0
        var modelTotals: [String: (inp: Int64, out: Int64, cacheR: Int64, cacheW: Int64, total: Int64)] = [:]
        var recentSessions: [SessionItem] = []
        var latestMsgDate: Date? = nil

        for file in activeFiles {
            guard let content = try? String(contentsOfFile: file.path, encoding: .utf8) else { continue }
            var dedup: [String: MsgUsageRec] = [:]
            var fallbackIdx = 0

            for lineSub in content.split(separator: "\n") {
                guard lineSub.contains("\"usage\"") else { continue }
                guard let d = String(lineSub).data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                      let msg = obj["message"] as? [String: Any],
                      let u = msg["usage"] as? [String: Any] else { continue }

                let evDate = parseISO(obj["timestamp"] as? String) ?? file.mtime
                if evDate < cut7d { continue }

                let model = (msg["model"] as? String) ?? "claude"
                let inp = (u["input_tokens"] as? NSNumber)?.int64Value ?? 0
                let out = (u["output_tokens"] as? NSNumber)?.int64Value ?? 0
                let cr = (u["cache_read_input_tokens"] as? NSNumber)?.int64Value ?? 0
                let cw = (u["cache_creation_input_tokens"] as? NSNumber)?.int64Value ?? 0
                let key = (msg["id"] as? String) ?? (obj["requestId"] as? String) ?? "row-\(fallbackIdx)"
                fallbackIdx += 1

                if let existing = dedup[key] {
                    if out >= existing.output {
                        dedup[key] = MsgUsageRec(date: evDate, model: model, input: inp, output: out, cacheRead: cr, cacheWrite: cw)
                    }
                } else {
                    dedup[key] = MsgUsageRec(date: evDate, model: model, input: inp, output: out, cacheRead: cr, cacheWrite: cw)
                }
            }

            var sessTot: Int64 = 0
            var sessInp: Int64 = 0
            var sessOut: Int64 = 0
            var sessModel = "claude"
            var sessLast = file.mtime

            for rec in dedup.values {
                let tot = rec.input + rec.output + rec.cacheRead + rec.cacheWrite
                tok7d += tot
                inp7d += rec.input
                out7d += rec.output
                cacheRead7d += rec.cacheRead
                cacheWrite7d += rec.cacheWrite
                if rec.date >= cut24h { tok24h += tot }
                if rec.date >= cut5h { tok5h += tot }
                if latestMsgDate == nil || rec.date > latestMsgDate! { latestMsgDate = rec.date }

                addDaily(rec.date, "claude", rec.input, rec.output, rec.cacheRead + rec.cacheWrite, tot)

                var mCur = modelTotals[rec.model] ?? (0, 0, 0, 0, 0)
                mCur.inp += rec.input
                mCur.out += rec.output
                mCur.cacheR += rec.cacheRead
                mCur.cacheW += rec.cacheWrite
                mCur.total += tot
                modelTotals[rec.model] = mCur

                sessTot += tot
                sessInp += rec.input
                sessOut += rec.output
                sessModel = rec.model
                if rec.date > sessLast { sessLast = rec.date }
            }

            if sessTot > 0 && recentSessions.count < 10 {
                recentSessions.append(SessionItem(
                    id: URL(fileURLWithPath: file.path).deletingPathExtension().lastPathComponent,
                    agentId: "claude",
                    agentName: "Claude Code",
                    title: file.project.isEmpty ? "Home" : file.project,
                    model: sessModel,
                    timestamp: formatISO(sessLast),
                    totalTokens: sessTot,
                    inputTokens: sessInp,
                    outputTokens: sessOut
                ))
            }
        }

        // Compute API-equivalent USD estimate (Opus ~15/75/1.5/18.75, Sonnet ~3/15/0.3/3.75, Haiku ~0.8/4/0.08/1)
        var estUsd: Double = 0
        for (model, v) in modelTotals {
            let m = model.lowercased()
            let (pIn, pOut, pCR, pCW): (Double, Double, Double, Double)
            if m.contains("opus") || m.contains("fable") {
                (pIn, pOut, pCR, pCW) = (15.0, 75.0, 1.5, 18.75)
            } else if m.contains("haiku") {
                (pIn, pOut, pCR, pCW) = (0.8, 4.0, 0.08, 1.0)
            } else {
                (pIn, pOut, pCR, pCW) = (3.0, 15.0, 0.3, 3.75)
            }
            estUsd += (Double(v.inp) * pIn + Double(v.out) * pOut + Double(v.cacheR) * pCR + Double(v.cacheW) * pCW) / 1_000_000.0
        }

        let cacheHitRatio: Double = (inp7d + cacheRead7d) > 0 ? (Double(cacheRead7d) / Double(inp7d + cacheRead7d)) * 100.0 : 0
        extraMetrics.append(ExtraMetric(label: "7일 활성 세션", value: "\(activeFiles.count)개"))
        extraMetrics.append(ExtraMetric(label: "캐시 히트율", value: String(format: "%.1f%%", cacheHitRatio)))
        if estUsd > 0 {
            extraMetrics.append(ExtraMetric(label: "API 환산가치(7일)", value: String(format: "$%.1f", estUsd)))
        }

        let models = modelTotals.map { (k, v) in
            ModelUsage(model: k, inputTokens: v.inp, outputTokens: v.out, cacheReadTokens: v.cacheR, cacheWriteTokens: v.cacheW, totalTokens: v.total)
        }.sorted { $0.totalTokens > $1.totalTokens }

        // Only expose primaryRemainingPercent if bucket exists; keep stale flag transparent
        let primaryBucket = buckets.first { !$0.isStale } ?? buckets.first
        let hasFreshQuota = buckets.contains { !$0.isStale }

        let status = AgentStatus(
            id: "claude",
            indexCode: "03 · CLD",
            name: "Claude Code",
            vendor: "Anthropic",
            installed: installed,
            loggedIn: loggedIn,
            account: account,
            plan: plan ?? "MAX",
            cliVersion: cliVersion,
            sourceKind: hasFreshQuota ? "local_cache" : "session_telemetry",
            sourceLabel: hasFreshQuota ? "로컬 로그 + 캐시" : "로컬 JSONL 실측",
            sourcePath: "~/.claude/projects/**/*.jsonl",
            lastUpdatedAt: (latestMsgDate ?? cachedFetchedAt).map { formatISO($0) },
            primaryRemainingPercent: primaryBucket?.remainingPercent,
            primaryWindowLabel: primaryBucket.map { $0.isStale ? "\($0.label) (캐시)" : $0.label },
            primaryResetAt: primaryBucket?.resetAt,
            buckets: buckets,
            tokens5h: tok5h,
            tokens24h: tok24h,
            tokens7d: tok7d,
            inputTokens7d: inp7d,
            outputTokens7d: out7d,
            cacheTokens7d: cacheRead7d + cacheWrite7d,
            estimatedValueUsd7d: estUsd > 0 ? (estUsd * 100).rounded() / 100 : nil,
            extraMetrics: extraMetrics,
            models: models,
            notes: "스트리밍 중복을 제거(message.id 기준)해 5시간·24시간·7일 실제 토큰을 계산합니다. 한도(%)는 ~/.claude.json 캐시 기준이며 Claude Code에서 /usage 실행 시 갱신됩니다."
        )
        return (status, recentSessions)
    }

    // MARK: - 04. Cursor (`state.vscdb` + `ai-code-tracking.db`)
    private func collectCursor(now: Date) -> (AgentStatus, [SessionItem]) {
        let stateDb = "\(home)/Library/Application Support/Cursor/User/globalStorage/state.vscdb"
        let trackDb = "\(home)/.cursor/ai-tracking/ai-code-tracking.db"
        let installed = fm.fileExists(atPath: "/Applications/Cursor.app") || fm.fileExists(atPath: stateDb)

        var loggedIn = false
        var account: String? = nil
        var plan: String? = nil
        var subStatus: String? = nil
        var extraMetrics: [ExtraMetric] = []
        var recentSessions: [SessionItem] = []
        var lastUpdated: Date? = nil

        if fm.fileExists(atPath: stateDb) {
            var db: OpaquePointer?
            if sqlite3_open_v2(stateDb, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK {
                defer { sqlite3_close(db) }

                func readItem(_ key: String) -> String? {
                    var stmt: OpaquePointer?
                    defer { sqlite3_finalize(stmt) }
                    if sqlite3_prepare_v2(db, "SELECT value FROM ItemTable WHERE key = ?", -1, &stmt, nil) == SQLITE_OK {
                        sqlite3_bind_text(stmt, 1, (key as NSString).utf8String, -1, nil)
                        if sqlite3_step(stmt) == SQLITE_ROW, let cstr = sqlite3_column_text(stmt, 0) {
                            return String(cString: cstr)
                        }
                    }
                    return nil
                }

                account = readItem("cursorAuth/cachedEmail")
                plan = readItem("cursorAuth/stripeMembershipType")?.uppercased()
                subStatus = readItem("cursorAuth/stripeSubscriptionStatus")
                loggedIn = (account != nil && !account!.isEmpty)

                // Composer sessions summary
                let cut7dMs = Int64(now.addingTimeInterval(-7 * 86400).timeIntervalSince1970 * 1000)
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "SELECT COUNT(*), SUM(CASE WHEN lastUpdatedAt >= ? THEN 1 ELSE 0 END) FROM composerHeaders", -1, &stmt, nil) == SQLITE_OK {
                    sqlite3_bind_int64(stmt, 1, cut7dMs)
                    if sqlite3_step(stmt) == SQLITE_ROW {
                        let total = sqlite3_column_int64(stmt, 0)
                        let week = sqlite3_column_int64(stmt, 1)
                        extraMetrics.append(ExtraMetric(label: "전체 Composer", value: "\(total)건"))
                        extraMetrics.append(ExtraMetric(label: "최근 7일 세션", value: "\(week)건"))
                    }
                    sqlite3_finalize(stmt)
                }

                // Latest composer headers
                if sqlite3_prepare_v2(db, "SELECT composerId, lastUpdatedAt, value FROM composerHeaders ORDER BY lastUpdatedAt DESC LIMIT 6", -1, &stmt, nil) == SQLITE_OK {
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        let cid = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? UUID().uuidString
                        let tsMs = sqlite3_column_int64(stmt, 1)
                        let d = Date(timeIntervalSince1970: Double(tsMs) / 1000.0)
                        if lastUpdated == nil || d > lastUpdated! { lastUpdated = d }
                        var title = "Composer Session"
                        var ctxPct: Double = 0
                        if let raw = sqlite3_column_text(stmt, 2),
                           let data = String(cString: raw).data(using: .utf8),
                           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                            if let n = obj["name"] as? String, !n.isEmpty { title = n }
                            if let c = obj["contextUsagePercent"] as? Double { ctxPct = c }
                        }
                        recentSessions.append(SessionItem(
                            id: cid,
                            agentId: "cursor",
                            agentName: "Cursor",
                            title: title,
                            model: ctxPct > 0 ? String(format: "ctx %.0f%%", ctxPct) : "composer",
                            timestamp: formatISO(d),
                            totalTokens: 0,
                            inputTokens: 0,
                            outputTokens: 0
                        ))
                    }
                    sqlite3_finalize(stmt)
                }
            }
        }

        if fm.fileExists(atPath: trackDb) {
            var db: OpaquePointer?
            if sqlite3_open_v2(trackDb, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK {
                defer { sqlite3_close(db) }
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "SELECT COUNT(*), AVG(v2AiPercentage), SUM(composerLinesAdded + tabLinesAdded) FROM scored_commits", -1, &stmt, nil) == SQLITE_OK {
                    if sqlite3_step(stmt) == SQLITE_ROW {
                        let commits = sqlite3_column_int64(stmt, 0)
                        let avgAi = sqlite3_column_double(stmt, 1)
                        let lines = sqlite3_column_int64(stmt, 2)
                        if commits > 0 {
                            extraMetrics.append(ExtraMetric(label: "AI 커밋 비중", value: String(format: "%.0f%% (%lld건)", avgAi, commits)))
                            extraMetrics.append(ExtraMetric(label: "AI 작성 라인", value: "+\(lines)"))
                        }
                    }
                    sqlite3_finalize(stmt)
                }
            }
        }

        let planLabel: String? = {
            guard let p = plan else { return nil }
            if let s = subStatus, s == "active" { return "\(p) · ACTIVE" }
            return p
        }()

        let status = AgentStatus(
            id: "cursor",
            indexCode: "04 · CRS",
            name: "Cursor",
            vendor: "Anysphere",
            installed: installed,
            loggedIn: loggedIn,
            account: account,
            plan: planLabel,
            cliVersion: "Desktop IDE",
            sourceKind: "local_db",
            sourceLabel: "로컬 SQLite DB",
            sourcePath: "~/Library/Application Support/Cursor/.../state.vscdb",
            lastUpdatedAt: lastUpdated.map { formatISO($0) },
            primaryRemainingPercent: nil,
            primaryWindowLabel: nil,
            primaryResetAt: nil,
            buckets: [],
            tokens5h: 0,
            tokens24h: 0,
            tokens7d: 0,
            inputTokens7d: 0,
            outputTokens7d: 0,
            cacheTokens7d: 0,
            estimatedValueUsd7d: nil,
            extraMetrics: extraMetrics,
            models: [],
            notes: "Cursor는 구독 한도(%)를 로컬 파일에 저장하지 않아 계정·구독 등급(Ultra), Composer 세션 활동 및 AI 코드 기여도를 로컬 SQLite에서 안전하게 읽기 전용으로 수집합니다."
        )
        return (status, recentSessions)
    }

    // MARK: - 05. Gemini CLI (`~/.gemini/google_accounts.json` + `~/.gemini/tmp/**/chats/*.json`)
    private func collectGemini(
        now: Date,
        addDaily: (Date, String, Int64, Int64, Int64, Int64) -> Void
    ) -> (AgentStatus, [SessionItem]) {
        let bin = findBinary("gemini")
        let accPath = "\(home)/.gemini/google_accounts.json"
        let credsPath = "\(home)/.gemini/oauth_creds.json"
        let installed = bin != nil || fm.fileExists(atPath: accPath)

        var account: String? = nil
        if let data = fm.contents(atPath: accPath),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            account = obj["active"] as? String
        }
        let loggedIn = (account != nil && !account!.isEmpty) && fm.fileExists(atPath: credsPath)

        var cliVersion: String? = nil
        if let bin = bin {
            let (c, out) = runShell(bin, args: ["--version"], timeoutSec: 3.0)
            if c == 0 {
                cliVersion = out.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        let tmpRoot = "\(home)/.gemini/tmp"
        var chatFiles: [(path: String, mtime: Date)] = []
        if let enumerator = fm.enumerator(atPath: tmpRoot) {
            while let rel = enumerator.nextObject() as? String {
                if rel.contains("/chats/") && rel.hasSuffix(".json") {
                    let full = "\(tmpRoot)/\(rel)"
                    let attrs = try? fm.attributesOfItem(atPath: full)
                    let mtime = attrs?[.modificationDate] as? Date ?? Date.distantPast
                    chatFiles.append((full, mtime))
                }
            }
        }
        chatFiles.sort { $0.mtime > $1.mtime }

        let cut5h = now.addingTimeInterval(-5 * 3600)
        let cut24h = now.addingTimeInterval(-24 * 3600)
        let cut7d = now.addingTimeInterval(-7 * 86400)

        var tok5h: Int64 = 0
        var tok24h: Int64 = 0
        var tok7d: Int64 = 0
        var inp7d: Int64 = 0
        var out7d: Int64 = 0
        var cache7d: Int64 = 0
        var allTimeTok: Int64 = 0
        var modelTotals: [String: (inp: Int64, out: Int64, cacheR: Int64, total: Int64)] = [:]
        var recentSessions: [SessionItem] = []
        var latestDate: Date? = nil

        for f in chatFiles {
            guard let data = fm.contents(atPath: f.path),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let msgs = root["messages"] as? [[String: Any]] else { continue }

            var sessTot: Int64 = 0
            var sessInp: Int64 = 0
            var sessOut: Int64 = 0
            var sessModel = "gemini"
            var sessLast = f.mtime

            for m in msgs {
                guard let t = m["tokens"] as? [String: Any] else { continue }
                let evDate = parseISO(m["timestamp"] as? String) ?? f.mtime
                let model = (m["model"] as? String) ?? "gemini"
                let inp = (t["input"] as? NSNumber)?.int64Value ?? 0
                let out = (t["output"] as? NSNumber)?.int64Value ?? 0
                let cached = (t["cached"] as? NSNumber)?.int64Value ?? 0
                let thoughts = (t["thoughts"] as? NSNumber)?.int64Value ?? 0
                let tot = (t["total"] as? NSNumber)?.int64Value ?? (inp + out + thoughts)

                allTimeTok += tot
                sessTot += tot; sessInp += inp; sessOut += out + thoughts; sessModel = model
                if evDate > sessLast { sessLast = evDate }
                if latestDate == nil || evDate > latestDate! { latestDate = evDate }

                if evDate >= cut7d {
                    tok7d += tot; inp7d += inp; out7d += out + thoughts; cache7d += cached
                    if evDate >= cut24h { tok24h += tot }
                    if evDate >= cut5h { tok5h += tot }
                    addDaily(evDate, "gemini", inp, out + thoughts, cached, tot)
                }
                var mCur = modelTotals[model] ?? (0, 0, 0, 0)
                mCur.inp += inp; mCur.out += out + thoughts; mCur.cacheR += cached; mCur.total += tot
                modelTotals[model] = mCur
            }

            if sessTot > 0 && recentSessions.count < 4 {
                recentSessions.append(SessionItem(
                    id: URL(fileURLWithPath: f.path).deletingPathExtension().lastPathComponent,
                    agentId: "gemini",
                    agentName: "Gemini CLI",
                    title: URL(fileURLWithPath: f.path).deletingPathExtension().lastPathComponent,
                    model: sessModel,
                    timestamp: formatISO(sessLast),
                    totalTokens: sessTot,
                    inputTokens: sessInp,
                    outputTokens: sessOut
                ))
            }
        }

        let extraMetrics = [
            ExtraMetric(label: "누적 세션", value: "\(chatFiles.count)개"),
            ExtraMetric(label: "누적 기록 토큰", value: formatCompact(allTimeTok))
        ]
        let models = modelTotals.map { (k, v) in
            ModelUsage(model: k, inputTokens: v.inp, outputTokens: v.out, cacheReadTokens: v.cacheR, cacheWriteTokens: 0, totalTokens: v.total)
        }.sorted { $0.totalTokens > $1.totalTokens }

        let status = AgentStatus(
            id: "gemini",
            indexCode: "05 · GEM",
            name: "Gemini CLI",
            vendor: "Google",
            installed: installed,
            loggedIn: loggedIn,
            account: account,
            plan: "GOOGLE ACCOUNT",
            cliVersion: cliVersion,
            sourceKind: "session_telemetry",
            sourceLabel: "로컬 세션 로그",
            sourcePath: "~/.gemini/tmp/**/chats/*.json",
            lastUpdatedAt: latestDate.map { formatISO($0) },
            primaryRemainingPercent: nil,
            primaryWindowLabel: nil,
            primaryResetAt: nil,
            buckets: [],
            tokens5h: tok5h,
            tokens24h: tok24h,
            tokens7d: tok7d,
            inputTokens7d: inp7d,
            outputTokens7d: out7d,
            cacheTokens7d: cache7d,
            estimatedValueUsd7d: nil,
            extraMetrics: extraMetrics,
            models: models,
            notes: "Gemini CLI 로컬 채팅 로그의 input·output·cached·thoughts 토큰을 집계합니다. 실시간 Google 쿼터 비율은 Antigravity 항목에서 통합 확인 가능합니다."
        )
        return (status, recentSessions)
    }

    // MARK: - 06. GitHub / Copilot (`gh auth status` + `~/.copilot`)
    private func collectGitHub(now: Date) -> AgentStatus {
        let bin = findBinary("gh")
        let copilotDir = "\(home)/.copilot"
        let installed = bin != nil || fm.fileExists(atPath: copilotDir)

        var loggedIn = false
        var activeUser: String? = nil
        var accountCount = 0

        if let bin = bin {
            let (c, out) = runShell(bin, args: ["auth", "status"], timeoutSec: 4.0)
            if c == 0 {
                let lines = out.split(separator: "\n").map(String.init)
                var currentUser: String? = nil
                for line in lines {
                    if line.contains("Logged in to github.com account") {
                        loggedIn = true
                        accountCount += 1
                        let parts = line.components(separatedBy: "account ")
                        if parts.count > 1 {
                            currentUser = parts[1].split(separator: " ").first.map(String.init)
                        }
                    }
                    if line.contains("Active account: true"), let u = currentUser {
                        activeUser = u
                    }
                }
                if activeUser == nil { activeUser = currentUser }
            }
        }

        let logFiles = (try? fm.contentsOfDirectory(atPath: "\(copilotDir)/logs"))?.filter { $0.hasSuffix(".log") } ?? []

        let extraMetrics = [
            ExtraMetric(label: "연결된 계정", value: "\(accountCount)개"),
            ExtraMetric(label: "Copilot 로그", value: "\(logFiles.count)건")
        ]

        return AgentStatus(
            id: "github",
            indexCode: "06 · GHB",
            name: "GitHub / Copilot",
            vendor: "GitHub",
            installed: installed,
            loggedIn: loggedIn,
            account: activeUser,
            plan: loggedIn ? "KEYRING AUTH" : nil,
            cliVersion: bin != nil ? "gh CLI" : nil,
            sourceKind: "cli_auth",
            sourceLabel: "CLI 인증 상태",
            sourcePath: "gh auth status · ~/.copilot",
            lastUpdatedAt: formatISO(now),
            primaryRemainingPercent: nil,
            primaryWindowLabel: nil,
            primaryResetAt: nil,
            buckets: [],
            tokens5h: 0,
            tokens24h: 0,
            tokens7d: 0,
            inputTokens7d: 0,
            outputTokens7d: 0,
            cacheTokens7d: 0,
            estimatedValueUsd7d: nil,
            extraMetrics: extraMetrics,
            models: [],
            notes: "gh CLI 키체인 인증 상태와 로컬 ~/.copilot 활동 로그를 감지합니다."
        )
    }

    private func formatCompact(_ n: Int64) -> String {
        if n >= 1_000_000_000 { return String(format: "%.2fB", Double(n) / 1e9) }
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1e6) }
        if n >= 1_000 { return String(format: "%.1fK", Double(n) / 1e3) }
        return "\(n)"
    }
}
