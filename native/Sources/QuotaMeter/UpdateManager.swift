import AppKit
import Foundation
import UserNotifications

struct UpdateStatus: Codable {
    let currentVersion: String
    let latestVersion: String?
    let updateAvailable: Bool
    let state: String       // "idle" | "checking" | "available" | "up_to_date" | "downloading" | "installing" | "error"
    let message: String?
    let releaseNotes: String?
    let releaseUrl: String?
    let downloadUrl: String?
    let checkedAt: String?
}

final class UpdateManager {
    static let githubRepo = "Canine89/oh-my-ai-quota"
    static let expectedTeamID = "M7NU9F8CZN"

    private(set) var currentStatus: UpdateStatus
    private var notifiedVersion: String?
    var onStatusChange: ((UpdateStatus) -> Void)?

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    init() {
        let ver = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
        self.currentStatus = UpdateStatus(
            currentVersion: ver,
            latestVersion: nil,
            updateAvailable: false,
            state: "idle",
            message: nil,
            releaseNotes: nil,
            releaseUrl: "https://github.com/\(Self.githubRepo)/releases",
            downloadUrl: nil,
            checkedAt: nil
        )
        requestNotificationPermissionIfBundled()
    }

    private func requestNotificationPermissionIfBundled() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private func emit(_ status: UpdateStatus) {
        self.currentStatus = status
        DispatchQueue.main.async { [weak self] in
            self?.onStatusChange?(status)
        }
    }

    func checkForUpdates(manual: Bool = false) {
        let cur = currentStatus.currentVersion
        emit(UpdateStatus(
            currentVersion: cur,
            latestVersion: currentStatus.latestVersion,
            updateAvailable: currentStatus.updateAvailable,
            state: "checking",
            message: "GitHub 최신 릴리스 확인 중...",
            releaseNotes: currentStatus.releaseNotes,
            releaseUrl: currentStatus.releaseUrl,
            downloadUrl: currentStatus.downloadUrl,
            checkedAt: currentStatus.checkedAt
        ))

        guard let url = URL(string: "https://api.github.com/repos/\(Self.githubRepo)/releases/latest") else { return }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("oh-my-ai-quota/\(cur)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            guard let self = self else { return }
            let nowISO = Self.isoFormatter.string(from: Date())

            if let error = error {
                self.emit(UpdateStatus(
                    currentVersion: cur,
                    latestVersion: nil,
                    updateAvailable: false,
                    state: manual ? "error" : "idle",
                    message: manual ? "업데이트 확인 실패: \(error.localizedDescription)" : nil,
                    releaseNotes: nil,
                    releaseUrl: "https://github.com/\(Self.githubRepo)/releases",
                    downloadUrl: nil,
                    checkedAt: nowISO
                ))
                return
            }

            if let http = response as? HTTPURLResponse, http.statusCode == 404 {
                self.emit(UpdateStatus(
                    currentVersion: cur,
                    latestVersion: cur,
                    updateAvailable: false,
                    state: "up_to_date",
                    message: "현재 최신 버전(v\(cur))을 사용 중입니다.",
                    releaseNotes: nil,
                    releaseUrl: "https://github.com/\(Self.githubRepo)/releases",
                    downloadUrl: nil,
                    checkedAt: nowISO
                ))
                return
            }

            guard let data = data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tagName = obj["tag_name"] as? String else {
                self.emit(UpdateStatus(
                    currentVersion: cur,
                    latestVersion: nil,
                    updateAvailable: false,
                    state: manual ? "error" : "idle",
                    message: manual ? "릴리스 정보를 해석하지 못했습니다." : nil,
                    releaseNotes: nil,
                    releaseUrl: "https://github.com/\(Self.githubRepo)/releases",
                    downloadUrl: nil,
                    checkedAt: nowISO
                ))
                return
            }

            let latest = tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName
            let htmlUrl = (obj["html_url"] as? String) ?? "https://github.com/\(Self.githubRepo)/releases/latest"
            let body = (obj["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

            var zipDownload: String? = nil
            var dmgDownload: String? = nil
            if let assets = obj["assets"] as? [[String: Any]] {
                for asset in assets {
                    let name = (asset["name"] as? String ?? "").lowercased()
                    let dl = asset["browser_download_url"] as? String
                    if name.hasSuffix(".zip") && zipDownload == nil {
                        zipDownload = dl
                    } else if name.hasSuffix(".dmg") && dmgDownload == nil {
                        dmgDownload = dl
                    }
                }
            }

            let isNewer = Self.isVersion(latest, newerThan: cur)
            let status = UpdateStatus(
                currentVersion: cur,
                latestVersion: latest,
                updateAvailable: isNewer,
                state: isNewer ? "available" : "up_to_date",
                message: isNewer
                    ? "새 버전 v\(latest) 업데이트가 준비되었습니다."
                    : "현재 최신 버전(v\(cur))입니다.",
                releaseNotes: body,
                releaseUrl: htmlUrl,
                downloadUrl: zipDownload ?? dmgDownload ?? htmlUrl,
                checkedAt: nowISO
            )
            self.emit(status)

            if isNewer && self.notifiedVersion != latest {
                self.notifiedVersion = latest
                self.sendSystemNotification(version: latest)
            }
        }.resume()
    }

    private func sendSystemNotification(version: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = "Oh My AI Quota 업데이트 알림"
        content.body = "새 버전 v\(version)이 GitHub에 게시되었습니다. 대시보드에서 원클릭 자동 업데이트가 가능합니다."
        content.sound = .default
        let req = UNNotificationRequest(identifier: "quota-update-\(version)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    func installLatestUpdate() {
        let st = currentStatus
        guard st.updateAvailable, let dlStr = st.downloadUrl, let dlUrl = URL(string: dlStr) else { return }

        // If asset is not a ZIP or app is running outside a writable .app bundle (e.g. inside a read-only DMG), open browser release page
        let bundleURL = Bundle.main.bundleURL
        let isAppBundle = bundleURL.pathExtension == "app"
        let parentWritable = FileManager.default.isWritableFile(atPath: bundleURL.deletingLastPathComponent().path)
        let isInsideDMG = bundleURL.path.hasPrefix("/Volumes/")

        if !dlStr.lowercased().hasSuffix(".zip") || !isAppBundle || !parentWritable || isInsideDMG {
            if let fallback = URL(string: st.releaseUrl ?? dlStr) {
                NSWorkspace.shared.open(fallback)
            }
            emit(UpdateStatus(
                currentVersion: st.currentVersion,
                latestVersion: st.latestVersion,
                updateAvailable: true,
                state: "available",
                message: "브라우저에서 최신 공증 설치 파일(DMG)을 열었습니다.",
                releaseNotes: st.releaseNotes,
                releaseUrl: st.releaseUrl,
                downloadUrl: st.downloadUrl,
                checkedAt: st.checkedAt
            ))
            return
        }

        emit(UpdateStatus(
            currentVersion: st.currentVersion,
            latestVersion: st.latestVersion,
            updateAvailable: true,
            state: "downloading",
            message: "v\(st.latestVersion ?? "") 공증 패키지 다운로드 중...",
            releaseNotes: st.releaseNotes,
            releaseUrl: st.releaseUrl,
            downloadUrl: st.downloadUrl,
            checkedAt: st.checkedAt
        ))

        URLSession.shared.downloadTask(with: dlUrl) { [weak self] tempFile, response, error in
            guard let self = self else { return }
            if let error = error {
                self.emitError("다운로드 실패: \(error.localizedDescription)")
                return
            }
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                self.emitError("다운로드 HTTP 오류 (\(http.statusCode))")
                return
            }
            guard let tempFile = tempFile else {
                self.emitError("다운로드 파일을 찾을 수 없습니다.")
                return
            }

            self.emit(UpdateStatus(
                currentVersion: st.currentVersion,
                latestVersion: st.latestVersion,
                updateAvailable: true,
                state: "installing",
                message: "Apple Developer ID 서명 검증 및 설치 중...",
                releaseNotes: st.releaseNotes,
                releaseUrl: st.releaseUrl,
                downloadUrl: st.downloadUrl,
                checkedAt: st.checkedAt
            ))

            let workDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("oh-my-ai-quota-update-\(UUID().uuidString)")
            do {
                try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
                let zipCopy = workDir.appendingPathComponent("update.zip")
                try FileManager.default.copyItem(at: tempFile, to: zipCopy)

                let extractDir = workDir.appendingPathComponent("extracted")
                try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

                guard Self.runProc("/usr/bin/ditto", ["-xk", zipCopy.path, extractDir.path]) == 0 else {
                    self.emitError("압축 해제에 실패했습니다.")
                    return
                }

                // Find extracted .app bundle
                let contents = try FileManager.default.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: nil)
                guard let newApp = contents.first(where: { $0.pathExtension == "app" }) else {
                    self.emitError("업데이트 패키지 안에서 .app 번들을 찾지 못했습니다.")
                    return
                }

                // Strictly verify Apple Developer ID signature & Team ID before swapping!
                let (verifyCode, verifyOut) = Self.runProcOutput("/usr/bin/codesign", ["--verify", "--deep", "--strict", "--verbose=2", newApp.path])
                if verifyCode != 0 {
                    self.emitError("코드 서명 검증 실패로 업데이트를 중단했습니다.")
                    return
                }
                let (_, infoOut) = Self.runProcOutput("/usr/bin/codesign", ["-dv", "--verbose=4", newApp.path])
                if !infoOut.contains("TeamIdentifier=\(Self.expectedTeamID)") && !verifyOut.contains(Self.expectedTeamID) {
                    self.emitError("신뢰할 수 있는 Developer ID 팀 서명이 확인되지 않았습니다.")
                    return
                }

                // Atomic swap script executed right after current process exits
                let pid = ProcessInfo.processInfo.processIdentifier
                let targetPath = bundleURL.path
                let backupPath = "\(targetPath).backup-\(pid)"
                let scriptURL = workDir.appendingPathComponent("apply_update.sh")
                let script = """
                #!/usr/bin/env bash
                set -e
                for i in {1..40}; do
                  kill -0 \(pid) 2>/dev/null || break
                  sleep 0.15
                done
                rm -rf "\(backupPath)"
                mv "\(targetPath)" "\(backupPath)"
                if mv "\(newApp.path)" "\(targetPath)"; then
                  rm -rf "\(backupPath)"
                  open -n "\(targetPath)"
                else
                  mv "\(backupPath)" "\(targetPath)"
                  open -n "\(targetPath)"
                fi
                rm -rf "\(workDir.path)"
                """
                try script.write(to: scriptURL, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

                let helper = Process()
                helper.executableURL = URL(fileURLWithPath: "/bin/bash")
                helper.arguments = [scriptURL.path]
                try helper.run()

                DispatchQueue.main.async {
                    NSApp.terminate(nil)
                }
            } catch {
                self.emitError("업데이트 적용 오류: \(error.localizedDescription)")
            }
        }.resume()
    }

    private func emitError(_ msg: String) {
        let st = currentStatus
        emit(UpdateStatus(
            currentVersion: st.currentVersion,
            latestVersion: st.latestVersion,
            updateAvailable: st.updateAvailable,
            state: "error",
            message: msg,
            releaseNotes: st.releaseNotes,
            releaseUrl: st.releaseUrl,
            downloadUrl: st.downloadUrl,
            checkedAt: st.checkedAt
        ))
    }

    static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        let b = current.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        let maxLen = max(a.count, b.count)
        for i in 0..<maxLen {
            let va = i < a.count ? a[i] : 0
            let vb = i < b.count ? b[i] : 0
            if va != vb { return va > vb }
        }
        return false
    }

    private static func runProc(_ path: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        try? p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }

    private static func runProcOutput(_ path: String, _ args: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try? p.run()
        p.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }
}
