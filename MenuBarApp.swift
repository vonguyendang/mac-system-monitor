import Cocoa
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var toggleItem: NSMenuItem!
    private var statusMenuItem: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var autoUpdateItem: NSMenuItem!
    private var intervalItems: [Int: NSMenuItem] = [:]
    private let intervals = [(60, "1 phút"), (180, "3 phút"), (300, "5 phút"), (600, "10 phút"), (900, "15 phút")]

    private let label = "com.mac.system.monitor"
    private let uid = getuid()
    private var plistPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist").path
    }
    private var resourcesDir: String {
        Bundle.main.resourcePath ?? Bundle.main.bundleURL.deletingLastPathComponent().path
    }
    private var dataDir: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MacSystemMonitor").path
    }
    private var monitorScriptPath: String { "\(resourcesDir)/monitor.sh" }
    private var configScriptPath: String { "\(resourcesDir)/config.sh" }
    private var envPath: String { "\(dataDir)/.env" }
    private var envExamplePath: String { "\(resourcesDir)/.env.example" }
    private var logPath: String { "\(dataDir)/logs/monitor.err.log" }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()

        statusMenuItem = NSMenuItem(title: "Trạng thái: ...", action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)
        menu.addItem(NSMenuItem.separator())

        toggleItem = NSMenuItem(title: "Bật giám sát", action: #selector(toggleMonitor), keyEquivalent: "t")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let runNowItem = NSMenuItem(title: "Kiểm tra ngay", action: #selector(runNow), keyEquivalent: "r")
        runNowItem.target = self
        menu.addItem(runNowItem)

        let testTgItem = NSMenuItem(title: "Gửi tin test Telegram", action: #selector(sendTestTelegram), keyEquivalent: "")
        testTgItem.target = self
        menu.addItem(testTgItem)

        let intervalMenuItem = NSMenuItem(title: "Chu kỳ kiểm tra", action: nil, keyEquivalent: "")
        let intervalSubmenu = NSMenu()
        for (sec, label) in intervals {
            let item = NSMenuItem(title: label, action: #selector(selectInterval(_:)), keyEquivalent: "")
            item.target = self
            item.tag = sec
            intervalSubmenu.addItem(item)
            intervalItems[sec] = item
        }
        intervalMenuItem.submenu = intervalSubmenu
        menu.addItem(intervalMenuItem)

        let openEnvItem = NSMenuItem(title: "Mở cấu hình (.env)", action: #selector(openEnv), keyEquivalent: ",")
        openEnvItem.target = self
        menu.addItem(openEnvItem)

        let openLogItem = NSMenuItem(title: "Xem log", action: #selector(openLog), keyEquivalent: "g")
        openLogItem.target = self
        menu.addItem(openLogItem)

        let helpItem = NSMenuItem(title: "Hướng dẫn (Help)", action: #selector(openHelp), keyEquivalent: "h")
        helpItem.target = self
        menu.addItem(helpItem)

        let updateItem = NSMenuItem(title: "Kiểm tra cập nhật", action: #selector(checkForUpdates), keyEquivalent: "u")
        updateItem.target = self
        menu.addItem(updateItem)

        autoUpdateItem = NSMenuItem(title: "Tự động cập nhật", action: #selector(toggleAutoUpdate), keyEquivalent: "")
        autoUpdateItem.target = self
        menu.addItem(autoUpdateItem)

        loginItem = NSMenuItem(title: "Khởi động cùng macOS", action: #selector(toggleLoginItem), keyEquivalent: "l")
        loginItem.target = self
        menu.addItem(loginItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "Thoát", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        refreshState()
        if UserDefaults.standard.bool(forKey: "autoUpdate") {
            checkForUpdatesInternal(silentIfLatest: true)
        }
    }

    private func isRunning() -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        task.arguments = ["print", "gui/\(uid)/\(label)"]
        task.standardOutput = Pipe()
        task.standardError = Pipe()
        try? task.run()
        task.waitUntilExit()
        return task.terminationStatus == 0
    }

    private func refreshState() {
        let active = isRunning()
        if let button = statusItem.button {
            if let icon = NSApp.applicationIconImage?.copy() as? NSImage {
                icon.size = NSSize(width: 18, height: 18)
                icon.isTemplate = false
                button.image = icon
                button.title = ""
            } else {
                button.title = active ? "🟢" : "⚪️"
            }
            button.alphaValue = active ? 1.0 : 0.4
            button.toolTip = active ? "Mac System Monitor: Đang chạy nền" : "Mac System Monitor: Đang tắt"
        }
        let ver = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1.0.1"
        statusMenuItem.title = (active ? "Trạng thái: Đang chạy nền" : "Trạng thái: Đang tắt") + " (v\(ver))"
        toggleItem.title = active ? "Tắt giám sát" : "Bật giám sát"
        if #available(macOS 13.0, *) {
            loginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        } else {
            loginItem.isHidden = true
        }
        let current = currentInterval()
        for (sec, item) in intervalItems {
            item.state = (sec == current) ? .on : .off
        }
        autoUpdateItem.state = UserDefaults.standard.bool(forKey: "autoUpdate") ? .on : .off
    }

    @objc private func toggleAutoUpdate() {
        let cur = UserDefaults.standard.bool(forKey: "autoUpdate")
        UserDefaults.standard.set(!cur, forKey: "autoUpdate")
        refreshState()
    }

    private func currentInterval() -> Int {
        guard let content = try? String(contentsOfFile: envPath, encoding: .utf8) else { return 300 }
        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("CHECK_INTERVAL=") {
                let val = trimmed.replacingOccurrences(of: "CHECK_INTERVAL=", with: "").replacingOccurrences(of: "\"", with: "")
                if let n = Int(val) { return n }
            }
        }
        return 300
    }

    @objc private func selectInterval(_ sender: NSMenuItem) {
        let sec = sender.tag
        if let content = try? String(contentsOfFile: envPath, encoding: .utf8) {
            var lines = content.components(separatedBy: .newlines)
            var found = false
            for i in 0..<lines.count {
                if lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("CHECK_INTERVAL=") {
                    lines[i] = "CHECK_INTERVAL=\(sec)"
                    found = true
                    break
                }
            }
            if !found { lines.append("CHECK_INTERVAL=\(sec)") }
            try? lines.joined(separator: "\n").write(toFile: envPath, atomically: true, encoding: .utf8)
        }
        if FileManager.default.fileExists(atPath: plistPath),
           let plist = NSMutableDictionary(contentsOfFile: plistPath) {
            plist["StartInterval"] = sec
            plist.write(toFile: plistPath, atomically: true)
            if isRunning() {
                let out = Process()
                out.executableURL = URL(fileURLWithPath: "/bin/launchctl")
                out.arguments = ["bootout", "gui/\(uid)/\(label)"]
                try? out.run(); out.waitUntilExit()
                let boot = Process()
                boot.executableURL = URL(fileURLWithPath: "/bin/launchctl")
                boot.arguments = ["bootstrap", "gui/\(uid)", plistPath]
                try? boot.run(); boot.waitUntilExit()
            }
        }
        refreshState()
    }

    @objc private func toggleLoginItem() {
        if #available(macOS 13.0, *) {
            do {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                } else {
                    try SMAppService.mainApp.register()
                }
            } catch {
                NSLog("LoginItem toggle error: \(error)")
            }
            refreshState()
        }
    }

    @objc private func toggleMonitor() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        if isRunning() {
            task.arguments = ["bootout", "gui/\(uid)/\(label)"]
        } else {
            ensurePlistExists()
            task.arguments = ["bootstrap", "gui/\(uid)", plistPath]
        }
        task.standardOutput = Pipe()
        task.standardError = Pipe()
        try? task.run()
        task.waitUntilExit()
        refreshState()
    }

    private func ensurePlistExists() {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: "\(dataDir)/logs", withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: (plistPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let interval = currentInterval()
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": ["/bin/bash", monitorScriptPath],
            "EnvironmentVariables": ["MAC_MONITOR_DATA_DIR": dataDir],
            "StartInterval": interval,
            "RunAtLoad": true,
            "ProcessType": "Background",
            "LowPriorityIO": true,
            "StandardOutPath": "\(dataDir)/logs/monitor.out.log",
            "StandardErrorPath": "\(dataDir)/logs/monitor.err.log"
        ]
        (plist as NSDictionary).write(toFile: plistPath, atomically: true)
    }

    @objc private func openEnv() {
        NSApp.activate(ignoringOtherApps: true)
        let fm = FileManager.default
        try? fm.createDirectory(atPath: dataDir, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: envPath), fm.fileExists(atPath: envExamplePath) {
            try? fm.copyItem(atPath: envExamplePath, toPath: envPath)
        }

        let current = readEnvDict()
        let alert = NSAlert()
        alert.messageText = "Cấu hình Mac System Monitor"
        alert.informativeText = "Nhập thông tin Telegram & ngưỡng cảnh báo:"

        let view = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 264))
        let fields: [(String, String, String)] = [
            ("TELEGRAM_BOT_TOKEN", "Bot Token:", current["TELEGRAM_BOT_TOKEN"] ?? ""),
            ("TOPIC_LINKS", "Topic Links:", current["TOPIC_LINKS"] ?? ""),
            ("WATCH_PROCESS", "Tiến trình:", current["WATCH_PROCESS"] ?? ""),
            ("BATTERY_LEVELS", "Mốc Pin (%):", current["BATTERY_LEVELS"] ?? "30,20,10"),
            ("RAM_LEVELS", "Mốc RAM (%):", current["RAM_LEVELS"] ?? "80,90,95"),
            ("CPU_LEVELS", "Mốc CPU (%):", current["CPU_LEVELS"] ?? "80,90,95"),
            ("SSD_THRESHOLD", "Ngưỡng SSD (%):", current["SSD_THRESHOLD"] ?? "95"),
            ("THERMAL_THRESHOLD", "Ngưỡng Nhiệt (°C):", current["THERMAL_THRESHOLD"] ?? "85"),
            ("DAILY_REPORT_HOUR", "Giờ báo cáo (0-23):", current["DAILY_REPORT_HOUR"] ?? "08")
        ]
        var inputs: [String: NSTextField] = [:]
        for (idx, (key, title, val)) in fields.enumerated() {
            let y = 234 - idx * 28
            let lbl = NSTextField(labelWithString: title)
            lbl.frame = NSRect(x: 0, y: y, width: 120, height: 22)
            let tf = NSTextField(string: val)
            tf.frame = NSRect(x: 125, y: y, width: 255, height: 22)
            view.addSubview(lbl)
            view.addSubview(tf)
            inputs[key] = tf
        }
        alert.accessoryView = view
        alert.addButton(withTitle: "Lưu")
        alert.addButton(withTitle: "Hủy")

        if alert.runModal() == .alertFirstButtonReturn {
            let lines = [
                "TELEGRAM_BOT_TOKEN=\"\(inputs["TELEGRAM_BOT_TOKEN"]?.stringValue ?? "")\"",
                "TOPIC_LINKS=\"\(inputs["TOPIC_LINKS"]?.stringValue ?? "")\"",
                "WATCH_PROCESS=\"\(inputs["WATCH_PROCESS"]?.stringValue ?? "")\"",
                "BATTERY_LEVELS=\"\(inputs["BATTERY_LEVELS"]?.stringValue ?? "30,20,10")\"",
                "RAM_LEVELS=\"\(inputs["RAM_LEVELS"]?.stringValue ?? "80,90,95")\"",
                "CPU_LEVELS=\"\(inputs["CPU_LEVELS"]?.stringValue ?? "80,90,95")\"",
                "SSD_THRESHOLD=\(inputs["SSD_THRESHOLD"]?.stringValue ?? "95")",
                "THERMAL_THRESHOLD=\(inputs["THERMAL_THRESHOLD"]?.stringValue ?? "85")",
                "DAILY_REPORT_HOUR=\"\(inputs["DAILY_REPORT_HOUR"]?.stringValue ?? "08")\"",
                "CHECK_INTERVAL=\(currentInterval())",
                "ALERT_COOLDOWN=300"
            ]
            try? lines.joined(separator: "\n").write(toFile: envPath, atomically: true, encoding: .utf8)
        }
    }

    private func readEnvDict() -> [String: String] {
        var dict: [String: String] = [:]
        guard let content = try? String(contentsOfFile: envPath, encoding: .utf8) else { return dict }
        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if let eq = trimmed.firstIndex(of: "=") {
                let k = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
                var v = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                if v.hasPrefix("\"") && v.hasSuffix("\"") && v.count >= 2 {
                    v = String(v.dropFirst().dropLast())
                }
                dict[k] = v
            }
        }
        return dict
    }

    @objc private func openLog() {
        let url = URL(fileURLWithPath: logPath)
        if FileManager.default.fileExists(atPath: logPath) {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openHelp() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Hướng dẫn Mac System Monitor"
        alert.informativeText = """
        1. Cấu hình (Mở cấu hình (.env)):
        • Bot Token: Token từ @BotFather (vd: 123456:ABC...)
        • Topic Links: Link Topic Telegram, cách nhau dấu phẩy
          (vd: https://t.me/c/1922137058/43952,https://t.me/c/3968219458/1)
        • Tiến trình: Tên tiến trình cần theo dõi, cách nhau dấu phẩy
          (vd: ZaloBotMenu,telegram-bot-api)
        • Mốc Pin (%): Các mốc báo khi xả pin (vd: 70,50,30,20,10; ≤10% nhắc mỗi 5p)
        • Mốc RAM / CPU (%): Các mốc báo khi vượt (vd: 80,90,95; ≥95% nhắc mỗi 5p)
        • Ngưỡng SSD (%): Cảnh báo đầy SSD (vd: 95 hoặc 97)
        • Ngưỡng Nhiệt (°C): Cảnh báo quá nhiệt (vd: 85)
        • Giờ báo cáo (0-23): Hỗ trợ giờ hoặc giờ:phút, cách nhau dấu phẩy
          (vd: 07:30,14,21 — để trống nếu muốn tắt)

        2. Cách tìm tên tiến trình:
        • Mở Terminal chạy: ps aux | grep -i <tên> | grep -v grep
        • Hoặc xem cột Process Name trong Activity Monitor.

        3. Kiểm tra nhanh:
        • Bấm "Gửi tin test Telegram" để thử kết nối tới các Topic.
        """
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Đóng")
        alert.runModal()
    }

    @objc private func checkForUpdates() {
        checkForUpdatesInternal(silentIfLatest: false)
    }

    private func checkForUpdatesInternal(silentIfLatest: Bool) {
        DispatchQueue.global(qos: .userInitiated).async {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
            task.arguments = [
                "-4", "-fsSL", "--max-time", "10",
                "-H", "Accept: application/vnd.github+json",
                "-H", "User-Agent: MacSystemMonitor",
                "https://api.github.com/repos/vonguyendang/mac-system-monitor/releases/latest"
            ]
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = Pipe()
            try? task.run()
            task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()

            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                let currentVer = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1.0.1"
                guard task.terminationStatus == 0,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tag = json["tag_name"] as? String else {
                    if !silentIfLatest {
                        let errAlert = NSAlert()
                        errAlert.messageText = "Không thể kiểm tra cập nhật"
                        errAlert.informativeText = "Vui lòng kiểm tra kết nối mạng và thử lại."
                        errAlert.runModal()
                    }
                    return
                }
                let latestVer = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
                if latestVer.compare(currentVer, options: .numeric) != .orderedDescending {
                    if !silentIfLatest {
                        let upToDate = NSAlert()
                        upToDate.messageText = "Bạn đang dùng bản mới nhất (v\(currentVer))"
                        upToDate.runModal()
                    }
                    return
                }
                let assets = json["assets"] as? [[String: Any]] ?? []
                let zipUrlStr = assets.first(where: { ($0["name"] as? String) == "MacSystemMonitor.app.zip" })?["browser_download_url"] as? String

                let prompt = NSAlert()
                prompt.messageText = "Có bản cập nhật mới: \(tag)"
                prompt.informativeText = "Phiên bản hiện tại: v\(currentVer)\nBạn có muốn tải và cập nhật ngay không?"
                prompt.addButton(withTitle: "Cập nhật ngay")
                prompt.addButton(withTitle: "Để sau")
                if prompt.runModal() == .alertFirstButtonReturn, let zipUrlStr = zipUrlStr {
                    self.performUpdate(from: zipUrlStr)
                }
            }
        }
    }

    private func performUpdate(from downloadUrl: String) {
        let appPath = Bundle.main.bundlePath
        let cmd = """
        curl -4 -fsSL "\(downloadUrl)" -o /tmp/MacSystemMonitorUpdate.zip && \
        rm -rf /tmp/MacSystemMonitorUpdate && \
        ditto -x -k /tmp/MacSystemMonitorUpdate.zip /tmp/MacSystemMonitorUpdate && \
        rm -rf "\(appPath)" && \
        cp -R /tmp/MacSystemMonitorUpdate/MacSystemMonitor.app "\(appPath)" && \
        rm -rf /tmp/MacSystemMonitorUpdate /tmp/MacSystemMonitorUpdate.zip && \
        open -n "\(appPath)"
        """
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        task.arguments = ["-c", cmd]
        try? task.run()
        NSApplication.shared.terminate(nil)
    }

    @objc private func runNow() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        task.environment = ["MAC_MONITOR_DATA_DIR": dataDir]
        task.arguments = [monitorScriptPath]
        try? task.run()
    }

    @objc private func sendTestTelegram() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        task.environment = ["MAC_MONITOR_DATA_DIR": dataDir]
        task.arguments = ["-c", "source \"\(configScriptPath)\" && send_telegram \"✅ <b>[Test]</b> Mac System Monitor kết nối Telegram thành công!\""]
        try? task.run()
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
