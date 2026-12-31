import Cocoa
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var window: NSWindow!
    private var webView: WKWebView!
    private var engineProc: Process?
    private var pollTimer: Timer?
    private var isArmed: Bool = false
    private var engineOnline: Bool = false
    private var port: Int = 8766
    private var projectRoot: String = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        projectRoot = resolveProjectRoot()
        port = readPort(root: projectRoot)
        setupEditMenu()
        setupStatusItem()
        setupWindow()
        ensureEngineRunning { [weak self] in
            DispatchQueue.main.async {
                self?.loadUI()
                self?.refreshStatus()
            }
        }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            self?.refreshStatus()
        }
    }

    private func restartMarkerPath() -> String {
        return projectRoot + "/state/restarting"
    }

    private func disconnectAllHooksFallback() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = [
            "python3", "-c",
            "import sys; sys.path.insert(0, sys.argv[1]); import engine; engine.disconnect_all_hooks(broadcast=False)",
            projectRoot
        ]
        p.currentDirectoryURL = URL(fileURLWithPath: projectRoot)
        var env = ProcessInfo.processInfo.environment
        let extraPaths = "/opt/homebrew/bin:/usr/local/bin:\(NSHomeDirectory())/.local/bin"
        env["PATH"] = extraPaths + ":" + (env["PATH"] ?? "/usr/bin:/bin")
        p.environment = env
        do {
            try p.run()
            p.waitUntilExit()
        } catch {}
    }

    func applicationWillTerminate(_ notification: Notification) {
        pollTimer?.invalidate()
        try? FileManager.default.removeItem(atPath: restartMarkerPath())

        // Safely disconnect ALL global hooks (claude, codex, agy) when app quits
        var disconnectedViaHttp = false
        if let url = URL(string: "http://127.0.0.1:\(port)/_mitm/hooks/disconnect_all") {
            let sem = DispatchSemaphore(value: 0)
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "content-type")
            req.httpBody = Data("{}".utf8)
            req.timeoutInterval = 1.5
            URLSession.shared.dataTask(with: req) { _, resp, _ in
                if let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                    disconnectedViaHttp = true
                }
                sem.signal()
            }.resume()
            _ = sem.wait(timeout: .now() + 1.5)
        }
        if let proc = engineProc, proc.isRunning {
            proc.terminate()
            engineProc = nil
        }
        let mitmCli = projectRoot + "/bin/mitm"
        if FileManager.default.isExecutableFile(atPath: mitmCli) {
            let stopProc = Process()
            stopProc.executableURL = URL(fileURLWithPath: mitmCli)
            stopProc.arguments = ["stop"]
            var env = ProcessInfo.processInfo.environment
            let extraPaths = "/opt/homebrew/bin:/usr/local/bin:\(NSHomeDirectory())/.local/bin"
            env["PATH"] = extraPaths + ":" + (env["PATH"] ?? "/usr/bin:/bin")
            stopProc.environment = env
            do {
                try stopProc.run()
                stopProc.waitUntilExit()
                return
            } catch {}
        }
        if !disconnectedViaHttp {
            disconnectAllHooksFallback()
        }
    }

    private func resolveProjectRoot() -> String {
        if let envRoot = ProcessInfo.processInfo.environment["MITM_PROJECT_ROOT"],
           FileManager.default.fileExists(atPath: envRoot + "/engine.py") {
            return envRoot
        }
        if let plistRoot = Bundle.main.object(forInfoDictionaryKey: "MITMProjectRoot") as? String,
           FileManager.default.fileExists(atPath: plistRoot + "/engine.py") {
            return plistRoot
        }
        // Walk up from .app bundle path (e.g. <root>/macos/AgentSearchMITM.app)
        var url = Bundle.main.bundleURL
        for _ in 0..<5 {
            url.deleteLastPathComponent()
            let candidate = url.path
            if FileManager.default.fileExists(atPath: candidate + "/engine.py") {
                return candidate
            }
        }
        return FileManager.default.currentDirectoryPath
    }

    private func readPort(root: String) -> Int {
        let cfgPath = root + "/config.json"
        if let data = FileManager.default.contents(atPath: cfgPath),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let p = obj["port"] as? Int {
            return p
        }
        return 8766
    }

    // Enable Cmd+C / Cmd+V / Cmd+A / Cmd+X / Cmd+Z inside WKWebView for LSUIElement apps
    private func setupEditMenu() {
        let mainMenu = NSMenu()
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(NSMenuItem.separator())
        let reloadItem = NSMenuItem(title: "Reload", action: #selector(reloadUI), keyEquivalent: "r")
        reloadItem.target = self
        editMenu.addItem(reloadItem)
        editMenuItem.submenu = editMenu
        NSApp.mainMenu = mainMenu
    }

    @objc private func reloadUI() {
        loadUI()
    }

    private func makeStatusDotImage(armed: Bool, online: Bool) -> NSImage {
        let size = NSSize(width: 12, height: 12)
        let img = NSImage(size: size)
        img.lockFocus()
        let rect = NSRect(x: 2, y: 2, width: 8, height: 8)
        let path = NSBezierPath(ovalIn: rect)
        if !online {
            NSColor.systemOrange.setFill()
        } else if armed {
            NSColor.systemGreen.setFill()
        } else {
            NSColor.secondaryLabelColor.setFill()
        }
        path.fill()
        img.unlockFocus()
        img.isTemplate = false
        return img
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = statusItem.button {
            btn.imagePosition = .imageLeading
            btn.target = self
            btn.action = #selector(onStatusBarClick(_:))
            btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
            updateStatusBarVisual()
        }
    }

    private func updateStatusBarVisual() {
        guard let btn = statusItem.button else { return }
        btn.image = makeStatusDotImage(armed: isArmed, online: engineOnline)
        btn.title = " MITM"
        let stateText = !engineOnline ? "Connecting" : (isArmed ? "ON (ARMED)" : "OFF (DISARMED)")
        btn.toolTip = "Agent MITM — \(stateText)\nLeft-click: Toggle window · Right-click: Menu"
    }

    private func setupWindow() {
        let rect = NSRect(x: 0, y: 0, width: 780, height: 680)
        window = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Agent MITM"
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.08, alpha: 1.0)
        window.minSize = NSSize(width: 480, height: 420)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()

        let cfg = WKWebViewConfiguration()
        webView = WKWebView(frame: window.contentView!.bounds, configuration: cfg)
        webView.autoresizingMask = [.width, .height]
        webView.setValue(false, forKey: "drawsBackground")
        window.contentView?.addSubview(webView)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        window.orderOut(nil)
        return false
    }

    private func loadUI() {
        if let url = URL(string: "http://127.0.0.1:\(port)/_mitm/ui") {
            webView.load(URLRequest(url: url))
        }
    }

    @objc private func onStatusBarClick(_ sender: AnyObject?) {
        guard let event = NSApp.currentEvent else {
            toggleWindow()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            toggleWindow()
        }
    }

    private func showContextMenu() {
        let menu = NSMenu()
        let openItem = NSMenuItem(title: window.isVisible ? "Hide Window" : "Open Window", action: #selector(toggleWindow), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let armTitle = isArmed ? "Disarm (Turn Off MITM)" : "Arm (Turn On MITM)"
        let armItem = NSMenuItem(title: armTitle, action: #selector(toggleArm), keyEquivalent: "")
        armItem.target = self
        menu.addItem(armItem)

        menu.addItem(NSMenuItem.separator())

        let browserItem = NSMenuItem(title: "Open in Browser", action: #selector(openInBrowser), keyEquivalent: "")
        browserItem.target = self
        menu.addItem(browserItem)

        let restartItem = NSMenuItem(title: "Restart Engine", action: #selector(restartEngine), keyEquivalent: "")
        restartItem.target = self
        menu.addItem(restartItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "Quit Agent MITM", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func toggleWindow() {
        if window.isVisible && NSApp.isActive {
            window.orderOut(nil)
        } else {
            if webView.url == nil {
                loadUI()
            }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc private func openInBrowser() {
        if let url = URL(string: "http://127.0.0.1:\(port)/_mitm/ui") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggleArm() {
        let endpoint = isArmed ? "disarm" : "arm"
        guard let url = URL(string: "http://127.0.0.1:\(port)/_mitm/\(endpoint)") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        URLSession.shared.dataTask(with: req) { [weak self] _, _, _ in
            self?.refreshStatus()
        }.resume()
    }

    @objc private func restartEngine() {
        let stateDir = projectRoot + "/state"
        try? FileManager.default.createDirectory(atPath: stateDir, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: restartMarkerPath(), contents: Data())

        if let proc = engineProc, proc.isRunning {
            proc.terminate()
            engineProc = nil
        }
        let mitmCli = projectRoot + "/bin/mitm"
        if FileManager.default.isExecutableFile(atPath: mitmCli) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: mitmCli)
            p.arguments = ["restart"]
            var env = ProcessInfo.processInfo.environment
            let extraPaths = "/opt/homebrew/bin:/usr/local/bin:\(NSHomeDirectory())/.local/bin"
            env["PATH"] = extraPaths + ":" + (env["PATH"] ?? "/usr/bin:/bin")
            p.environment = env
            p.terminationHandler = { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    self?.loadUI()
                    self?.refreshStatus()
                }
            }
            try? p.run()
        } else {
            startEngineProcess()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.loadUI()
                self?.refreshStatus()
            }
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func ensureEngineRunning(completion: @escaping () -> Void) {
        guard let url = URL(string: "http://127.0.0.1:\(port)/_mitm/status") else {
            completion()
            return
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.0
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, _ in
            if let http = resp as? HTTPURLResponse, http.statusCode == 200, data != nil {
                completion()
                return
            }
            self?.startEngineProcess()
            // Wait up to 3s for engine to bind
            self?.waitForEngine(retries: 30, completion: completion)
        }.resume()
    }

    private func waitForEngine(retries: Int, completion: @escaping () -> Void) {
        guard retries > 0, let url = URL(string: "http://127.0.0.1:\(port)/_mitm/status") else {
            completion()
            return
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 0.5
        URLSession.shared.dataTask(with: req) { [weak self] _, resp, _ in
            if let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                completion()
            } else {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) {
                    self?.waitForEngine(retries: retries - 1, completion: completion)
                }
            }
        }.resume()
    }

    private func startEngineProcess() {
        let enginePath = projectRoot + "/engine.py"
        guard FileManager.default.fileExists(atPath: enginePath) else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["python3", enginePath]
        p.currentDirectoryURL = URL(fileURLWithPath: projectRoot)
        var env = ProcessInfo.processInfo.environment
        let extraPaths = "/opt/homebrew/bin:/usr/local/bin:\(NSHomeDirectory())/.local/bin:\(NSHomeDirectory())/.nvm/versions/node/v24.13.0/bin"
        env["PATH"] = extraPaths + ":" + (env["PATH"] ?? "/usr/bin:/bin")
        p.environment = env
        try? p.run()
        engineProc = p
    }

    private func refreshStatus() {
        guard let url = URL(string: "http://127.0.0.1:\(port)/_mitm/status") else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.5
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, _ in
            guard let self = self else { return }
            var online = false
            var armedVal = false
            if let http = resp as? HTTPURLResponse, http.statusCode == 200,
               let data = data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                online = true
                armedVal = (obj["armed"] as? Bool) ?? false
            }
            DispatchQueue.main.async {
                let changed = (self.engineOnline != online) || (self.isArmed != armedVal)
                self.engineOnline = online
                self.isArmed = armedVal
                if changed {
                    self.updateStatusBarVisual()
                }
            }
        }.resume()
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
