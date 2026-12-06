import AppKit
import Foundation
import WebKit

// MARK: - Native Draggable WKWebView (fixes topbar window dragging synchronously!)
final class DraggableWebView: WKWebView {
    /// Height of the custom HTML topbar in points
    var dragHeaderHeight: CGFloat = 46
    /// Width of interactive controls on the right side of the topbar (reported by web UI)
    var rightInteractiveWidth: CGFloat = 460
    /// Left clearance for macOS traffic light buttons
    var leftTrafficLightWidth: CGFloat = 78

    override func mouseDown(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        // AppKit view coordinates have y=0 at bottom unless flipped; WKWebView is non-flipped
        let distFromTop = isFlipped ? loc.y : (bounds.height - loc.y)
        let inHeaderVertically = distFromTop >= 0 && distFromTop <= dragHeaderHeight
        let inDragHorizontally = loc.x >= leftTrafficLightWidth && loc.x <= (bounds.width - rightInteractiveWidth)

        if inHeaderVertically && inDragHorizontally {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
            return
        }
        super.mouseDown(with: event)
    }
}

// MARK: - Custom URL Scheme Handler (serves bundled web assets via quota://app/...)
final class BundledWebSchemeHandler: NSObject, WKURLSchemeHandler {
    let rootURL: URL

    init(rootURL: URL) {
        self.rootURL = rootURL
        super.init()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let reqURL = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(NSError(domain: "QuotaMeter", code: 400))
            return
        }

        var path = reqURL.path
        if path.isEmpty || path == "/" {
            path = "/index.html"
        }
        let cleanRel = path.hasPrefix("/") ? String(path.dropFirst()) : path
        var fileURL = rootURL.appendingPathComponent(cleanRel).standardizedFileURL

        if !fileURL.path.hasPrefix(rootURL.standardizedFileURL.path) {
            urlSchemeTask.didFailWithError(NSError(domain: "QuotaMeter", code: 403))
            return
        }

        if !FileManager.default.fileExists(atPath: fileURL.path) {
            fileURL = rootURL.appendingPathComponent("index.html")
        }

        guard let data = try? Data(contentsOf: fileURL) else {
            urlSchemeTask.didFailWithError(NSError(domain: "QuotaMeter", code: 404))
            return
        }

        let mime = Self.mimeType(for: fileURL.pathExtension.lowercased())
        let response = URLResponse(
            url: reqURL,
            mimeType: mime,
            expectedContentLength: data.count,
            textEncodingName: mime.hasPrefix("text/") || mime.contains("javascript") || mime.contains("json") || mime.contains("svg") ? "utf-8" : nil
        )
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    private static func mimeType(for ext: String) -> String {
        switch ext {
        case "html": return "text/html"
        case "js", "mjs": return "application/javascript"
        case "css": return "text/css"
        case "json": return "application/json"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "ttf": return "font/ttf"
        default: return "application/octet-stream"
        }
    }
}

// MARK: - Main macOS AppDelegate (Menu Bar + Frameless Dashboard Window + Auto-Update)
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    private let collector = TelemetryCollector()
    private let updater = UpdateManager()
    private var statusItem: NSStatusItem!
    private var window: NSWindow!
    private var webView: DraggableWebView!
    private var refreshTimer: Timer?
    private var updateTimer: Timer?
    private var latestSnapshot: TelemetrySnapshot?
    private var latestJSONString: String?
    private var isWebLoaded = false
    private var isRefreshing = false
    private var autoRefreshEnabled = true

    private var cacheFileURL: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/oh-my-ai-quota")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("snapshot.json")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        loadCachedSnapshotIfAvailable()
        setupMainMenu()
        setupStatusBar()
        setupWindow()

        updater.onStatusChange = { [weak self] _ in
            guard let self = self else { return }
            self.updateStatusBarTitle()
            self.rebuildStatusMenu()
            self.pushUpdateStatusToWeb()
        }

        updateStatusBarTitle()
        rebuildStatusMenu()
        triggerRefresh()
        startTimers()
        showDashboard()

        // Check GitHub Releases shortly after launch
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            self?.updater.checkForUpdates(manual: false)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showDashboard()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    private func loadCachedSnapshotIfAvailable() {
        guard let data = try? Data(contentsOf: cacheFileURL),
              let snap = try? JSONDecoder().decode(TelemetrySnapshot.self, from: data),
              let str = String(data: data, encoding: .utf8) else { return }
        latestSnapshot = snap
        latestJSONString = str
    }

    private func resolveWebRoot() -> URL {
        if let res = Bundle.main.resourceURL {
            let bundled = res.appendingPathComponent("web")
            if FileManager.default.fileExists(atPath: bundled.appendingPathComponent("index.html").path) {
                return bundled
            }
        }
        let exeDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let candidates = [
            exeDir.appendingPathComponent("../../../web/dist").standardizedFileURL,
            URL(fileURLWithPath: FileManager.default.homeDirectoryForCurrentUser.path)
                .appendingPathComponent("Desktop/oh-my-ai-quota/web/dist")
        ]
        for c in candidates {
            if FileManager.default.fileExists(atPath: c.appendingPathComponent("index.html").path) {
                return c
            }
        }
        return candidates[1]
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Oh My AI Quota 정보", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let updItem = NSMenuItem(title: "업데이트 확인…", action: #selector(manualCheckUpdates), keyEquivalent: "u")
        updItem.target = self
        appMenu.addItem(updItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "대시보드 보기", action: #selector(showDashboard), keyEquivalent: "o")
        appMenu.addItem(withTitle: "지금 새로고침", action: #selector(manualRefresh), keyEquivalent: "r")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Oh My AI Quota 종료", action: #selector(quitApp), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "편집")
        editMenu.addItem(withTitle: "복사", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "모두 선택", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        let winItem = NSMenuItem()
        mainMenu.addItem(winItem)
        let winMenu = NSMenu(title: "윈도우")
        winMenu.addItem(withTitle: "메뉴 막대로 숨기기", action: #selector(hideWindow), keyEquivalent: "w")
        winMenu.addItem(withTitle: "최소화", action: #selector(NSWindow.miniaturize(_:)), keyEquivalent: "m")
        winItem.submenu = winMenu

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = statusItem.button {
            btn.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            btn.title = "QM ···"
        }
        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        let menu = NSMenu()
        let upd = updater.currentStatus

        let header = NSMenuItem(title: "OH MY AI QUOTA v\(upd.currentVersion)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        if upd.updateAvailable, let latest = upd.latestVersion {
            let installItem = NSMenuItem(title: "↑ 새 버전 v\(latest) 자동 업데이트…", action: #selector(triggerInstallUpdate), keyEquivalent: "")
            installItem.target = self
            menu.addItem(installItem)
        }

        menu.addItem(.separator())

        if let snap = latestSnapshot {
            for ag in snap.agents where ag.installed {
                let statusStr: String
                if let rem = ag.primaryRemainingPercent {
                    let pctStr = String(format: "%.0f%% 남음", rem)
                    if let matched = ag.buckets.first(where: { $0.label == ag.primaryWindowLabel || $0.remainingPercent == rem }),
                       let rh = matched.resetHuman {
                        statusStr = "\(ag.name)  —  \(pctStr) (\(rh))"
                    } else {
                        statusStr = "\(ag.name)  —  \(pctStr)"
                    }
                } else if ag.tokens7d > 0 {
                    statusStr = "\(ag.name)  —  7일 \(formatCompact(ag.tokens7d)) tok"
                } else if ag.loggedIn {
                    statusStr = "\(ag.name)  —  로그인됨 (\(ag.plan ?? "ACTIVE"))"
                } else {
                    statusStr = "\(ag.name)  —  미로그인"
                }
                let item = NSMenuItem(title: statusStr, action: #selector(showDashboard), keyEquivalent: "")
                item.target = self
                menu.addItem(item)
            }
            menu.addItem(.separator())
            let syncLabel = NSMenuItem(title: "마지막 동기화: \(snap.refreshDurationMs)ms", action: nil, keyEquivalent: "")
            syncLabel.isEnabled = false
            menu.addItem(syncLabel)
        } else {
            let loading = NSMenuItem(title: "에이전트 쿼터 수집 중...", action: nil, keyEquivalent: "")
            loading.isEnabled = false
            menu.addItem(loading)
        }

        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "대시보드 열기", action: #selector(showDashboard), keyEquivalent: "o")
        openItem.target = self
        menu.addItem(openItem)

        let refreshItem = NSMenuItem(title: "지금 새로고침", action: #selector(manualRefresh), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let checkUpdItem = NSMenuItem(title: "업데이트 확인 (GitHub)", action: #selector(manualCheckUpdates), keyEquivalent: "")
        checkUpdItem.target = self
        menu.addItem(checkUpdItem)

        let autoItem = NSMenuItem(title: autoRefreshEnabled ? "✓ 60초 자동 갱신 켜짐" : "60초 자동 갱신 꺼짐", action: #selector(toggleAutoRefresh), keyEquivalent: "")
        autoItem.target = self
        menu.addItem(autoItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "종료", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    private func updateStatusBarTitle() {
        guard let btn = statusItem.button else { return }
        let prefix = updater.currentStatus.updateAvailable ? "↑ " : ""
        guard let snap = latestSnapshot else {
            btn.title = "\(prefix)QM ···"
            return
        }
        var parts: [String] = []
        for ag in snap.agents {
            if let rem = ag.primaryRemainingPercent {
                let code: String
                switch ag.id {
                case "antigravity": code = "AG"
                case "codex": code = "CX"
                case "claude": code = "CL"
                default: code = String(ag.name.prefix(2)).uppercased()
                }
                parts.append(String(format: "%@ %.0f%%", code, rem))
            }
        }
        if parts.isEmpty {
            btn.title = "\(prefix)QM \(snap.summary.loggedInCount) ON"
        } else {
            btn.title = prefix + parts.prefix(3).joined(separator: " · ")
        }
    }

    private func setupWindow() {
        let contentRect = NSRect(x: 0, y: 0, width: 1260, height: 860)
        window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Oh My AI Quota"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 960, height: 640)
        window.backgroundColor = NSColor(calibratedRed: 0.949, green: 0.941, blue: 0.922, alpha: 1.0)
        window.delegate = self
        window.center()

        let config = WKWebViewConfiguration()
        let contentController = WKUserContentController()
        contentController.add(self, name: "quota")
        config.userContentController = contentController

        let webRoot = resolveWebRoot()
        let schemeHandler = BundledWebSchemeHandler(rootURL: webRoot)
        config.setURLSchemeHandler(schemeHandler, forURLScheme: "quota")

        webView = DraggableWebView(frame: window.contentView!.bounds, configuration: config)
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")

        window.contentView?.addSubview(webView)
        if let url = URL(string: "quota://app/index.html") {
            webView.load(URLRequest(url: url))
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isWebLoaded = true
        pushSnapshotToWeb()
        pushUpdateStatusToWeb()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "quota",
              let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }

        switch type {
        case "ready":
            isWebLoaded = true
            pushSnapshotToWeb()
            pushUpdateStatusToWeb()
        case "refresh":
            triggerRefresh()
        case "checkUpdate":
            updater.checkForUpdates(manual: true)
        case "installUpdate":
            updater.installLatestUpdate()
        case "openURL":
            if let str = body["url"] as? String, let u = URL(string: str) {
                NSWorkspace.shared.open(u)
            }
        case "setNoDragWidth":
            if let w = body["width"] as? Double {
                webView.rightInteractiveWidth = CGFloat(w) + 28
            }
        case "setTheme":
            if let theme = body["theme"] as? String {
                if theme == "graphite" {
                    window.backgroundColor = NSColor(calibratedRed: 0.067, green: 0.067, blue: 0.063, alpha: 1.0)
                    window.appearance = NSAppearance(named: .darkAqua)
                } else {
                    window.backgroundColor = NSColor(calibratedRed: 0.949, green: 0.941, blue: 0.922, alpha: 1.0)
                    window.appearance = NSAppearance(named: .aqua)
                }
            }
        case "copyText":
            if let text = body["text"] as? String {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        default:
            break
        }
    }

    private func startTimers() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
            guard let self = self, self.autoRefreshEnabled else { return }
            self.triggerRefresh()
        }

        // Check GitHub Releases automatically every 2 hours
        updateTimer?.invalidate()
        updateTimer = Timer.scheduledTimer(withTimeInterval: 7200.0, repeats: true) { [weak self] _ in
            self?.updater.checkForUpdates(manual: false)
        }
    }

    private func triggerRefresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        if isWebLoaded {
            webView.evaluateJavaScript("window.__QUOTA_LOADING__ && window.__QUOTA_LOADING__(true)", completionHandler: nil)
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let snapshot = self.collector.collect()
            let encoder = JSONEncoder()
            let jsonData = try? encoder.encode(snapshot)
            if let data = jsonData {
                try? data.write(to: self.cacheFileURL, options: .atomic)
            }
            let jsonStr = jsonData.flatMap { String(data: $0, encoding: .utf8) }

            DispatchQueue.main.async {
                self.latestSnapshot = snapshot
                self.latestJSONString = jsonStr
                self.isRefreshing = false
                self.updateStatusBarTitle()
                self.rebuildStatusMenu()
                self.pushSnapshotToWeb()
                if self.isWebLoaded {
                    self.webView.evaluateJavaScript("window.__QUOTA_LOADING__ && window.__QUOTA_LOADING__(false)", completionHandler: nil)
                }
            }
        }
    }

    private func pushSnapshotToWeb() {
        guard isWebLoaded, let json = latestJSONString else { return }
        let js = "window.__QUOTA_RECEIVE__ && window.__QUOTA_RECEIVE__(\(json));"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    private func pushUpdateStatusToWeb() {
        guard isWebLoaded else { return }
        guard let data = try? JSONEncoder().encode(updater.currentStatus),
              let json = String(data: data, encoding: .utf8) else { return }
        let js = "window.__QUOTA_UPDATE__ && window.__QUOTA_UPDATE__(\(json));"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    @objc private func showDashboard() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func hideWindow() {
        window.orderOut(nil)
    }

    @objc private func manualRefresh() {
        triggerRefresh()
    }

    @objc private func manualCheckUpdates() {
        showDashboard()
        updater.checkForUpdates(manual: true)
    }

    @objc private func triggerInstallUpdate() {
        showDashboard()
        updater.installLatestUpdate()
    }

    @objc private func toggleAutoRefresh() {
        autoRefreshEnabled.toggle()
        rebuildStatusMenu()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func formatCompact(_ n: Int64) -> String {
        if n >= 1_000_000_000 { return String(format: "%.2fB", Double(n) / 1e9) }
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1e6) }
        if n >= 1_000 { return String(format: "%.1fK", Double(n) / 1e3) }
        return "\(n)"
    }
}

// MARK: - Entry Point
if CommandLine.arguments.contains("--dump-json") {
    let collector = TelemetryCollector()
    let snap = collector.collect()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? encoder.encode(snap), let text = String(data: data, encoding: .utf8) {
        print(text)
    }
    exit(0)
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
