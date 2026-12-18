import AppKit
import Foundation
import WebKit

final class MainWindow: NSWindow, NSWindowDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    private let webView: WKWebView
    private var isWebReady = false
    private var pendingTab: String?
    private var hasCentered = false

    var onConfigSaved: ((AppConfig) -> Void)?
    var onTriggerFloatingAsk: (() -> Void)?
    var onTriggerScreenshot: (() -> Void)?
    /// true = 开始录制（需暂停全局热键），false = 结束录制
    var onHotkeyRecordingChanged: ((Bool) -> Void)?
    var hotkeyFailuresProvider: (() -> [String])?

    private var recordMonitor: Any?
    private var recordingField: String?

    init() {
        let rect = NSRect(x: 0, y: 0, width: 860, height: 600)
        let userContentController = WKUserContentController()
        let webConfig = WKWebViewConfiguration()
        webConfig.userContentController = userContentController
        webConfig.preferences.setValue(true, forKey: "developerExtrasEnabled")

        self.webView = WKWebView(frame: rect, configuration: webConfig)

        super.init(
            contentRect: rect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        self.title = "TinyAITool"
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.isMovableByWindowBackground = true
        self.minSize = NSSize(width: 720, height: 500)
        self.isReleasedWhenClosed = false
        self.delegate = self

        webView.autoresizingMask = [.width, .height]
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = self
        userContentController.add(self, name: "mainBridge")

        self.contentView = webView
        applyTheme(ConfigStore.shared.config.theme)
        loadWebUI()
    }

    private func loadWebUI() {
        if let webDir = Bundle.main.resourceURL?.appendingPathComponent("WebUI", isDirectory: true),
           FileManager.default.fileExists(atPath: webDir.appendingPathComponent("main.html").path) {
            let mainURL = webDir.appendingPathComponent("main.html")
            webView.loadFileURL(mainURL, allowingReadAccessTo: webDir)
            return
        }

        let cwdWeb = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/WebUI", isDirectory: true)
        let cwdMain = cwdWeb.appendingPathComponent("main.html")
        if FileManager.default.fileExists(atPath: cwdMain.path) {
            webView.loadFileURL(cwdMain, allowingReadAccessTo: cwdWeb)
        }
    }

    func applyTheme(_ theme: String) {
        switch theme {
        case "light":
            self.appearance = NSAppearance(named: .aqua)
        case "dark":
            self.appearance = NSAppearance(named: .darkAqua)
        default:
            self.appearance = nil
        }
    }

    func showWindow(tab: String? = nil) {
        NSApp.setActivationPolicy(.regular)
        if !hasCentered {
            self.center()
            hasCentered = true
        }
        self.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        if isWebReady {
            sendRawEvent(name: "mainShown", jsonDict: [
                "tab": tab as Any,
                "permissions": encodeToDict(SelectionCapture.shared.permissionStatus()) ?? [:],
                "history": encodeToDict(HistoryStore.shared.items) ?? [],
                "isInstalledInApplications": Bundle.main.bundlePath.hasPrefix("/Applications/"),
                "vertexADC": encodeToDict(VertexAuth.shared.detectLocalADC()) ?? [:]
            ])
        } else if let tab {
            pendingTab = tab
        }
    }

    func pushConfig(_ cfg: AppConfig) {
        applyTheme(cfg.theme)
        guard isWebReady else { return }
        sendEvent(name: "configUpdated", payload: cfg)
    }

    func pushHotkeyStatus(failedFields: [String]) {
        guard isWebReady else { return }
        sendRawEvent(name: "hotkeyStatus", jsonDict: ["failed": failedFields])
    }

    // MARK: - Native Hotkey Recording

    private func startHotkeyRecording(field: String) {
        stopHotkeyRecording(notifyJS: false)
        recordingField = field
        onHotkeyRecordingChanged?(true)
        recordMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, let field = self.recordingField else { return event }
            if event.keyCode == 53 { // Esc
                self.stopHotkeyRecording(notifyJS: true)
                return nil
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            var mods: UInt32 = 0
            var display = ""
            if flags.contains(.control) { mods |= 4096; display += "⌃" }
            if flags.contains(.option) { mods |= 2048; display += "⌥" }
            if flags.contains(.shift) { mods |= 512; display += "⇧" }
            if flags.contains(.command) { mods |= 256; display += "⌘" }
            // 没有修饰键：吞掉，继续等
            guard mods != 0 else { return nil }
            display += Self.keyLabel(for: event.keyCode)

            self.stopHotkeyRecording(notifyJS: false)
            self.sendRawEvent(name: "hotkeyRecorded", jsonDict: [
                "field": field,
                "keyCode": Int(event.keyCode),
                "modifiers": Int(mods),
                "display": display
            ])
            return nil
        }
    }

    private func stopHotkeyRecording(notifyJS: Bool) {
        if let monitor = recordMonitor {
            NSEvent.removeMonitor(monitor)
            recordMonitor = nil
        }
        guard recordingField != nil else { return }
        recordingField = nil
        onHotkeyRecordingChanged?(false)
        if notifyJS {
            sendRawEvent(name: "hotkeyRecordCancelled", jsonDict: [:])
        }
    }

    private static let keyLabels: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
        27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
        37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N",
        46: "M", 47: ".", 50: "`",
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]

    private static func keyLabel(for keyCode: UInt16) -> String {
        keyLabels[keyCode] ?? "Key\(keyCode)"
    }

    func pushHistory() {
        guard isWebReady else { return }
        sendEvent(name: "historyUpdated", payload: HistoryStore.shared.items)
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        stopHotkeyRecording(notifyJS: true)
        self.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
        return false
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if let url = navigationAction.request.url,
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "mainBridge",
              let body = message.body as? [String: Any],
              let type = body["type"] as? String
        else { return }

        let payload = body["payload"] as? [String: Any] ?? [:]

        switch type {
        case "ready":
            isWebReady = true
            pushInitialState()
            if let pending = pendingTab {
                pendingTab = nil
                sendRawEvent(name: "mainShown", jsonDict: ["tab": pending])
            }

        case "saveConfig":
            handleSaveConfig(payload)

        case "testProfile":
            handleTestProfile(payload)

        case "fetchModels":
            handleFetchModels(payload)

        case "detectVertexADC":
            sendEvent(name: "vertexADCStatus", payload: VertexAuth.shared.detectLocalADC())

        case "openPermission":
            switch payload["kind"] as? String {
            case "accessibility": PermissionGuide.shared.requestAndOpen(.accessibility)
            case "screen": PermissionGuide.shared.requestAndOpen(.screenCapture)
            case let kind?: SelectionCapture.shared.openSystemSettings(for: kind)
            case nil: break
            }

        case "checkPermissions":
            sendEvent(name: "permissions", payload: SelectionCapture.shared.permissionStatus())

        case "refreshServices":
            NSUpdateDynamicServices()
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/System/Library/CoreServices/pbs")
                proc.arguments = ["-update"]
                try? proc.run()
                proc.waitUntilExit()
                DispatchQueue.main.async {
                    self?.sendRawEvent(name: "servicesRefreshed", jsonDict: ["ok": true])
                }
            }

        case "triggerFloatingAsk":
            onTriggerFloatingAsk?()

        case "startHotkeyRecording":
            if let field = payload["field"] as? String {
                startHotkeyRecording(field: field)
            }

        case "stopHotkeyRecording":
            stopHotkeyRecording(notifyJS: false)

        case "triggerScreenshot":
            onTriggerScreenshot?()

        case "deleteHistory":
            if let id = payload["id"] as? String {
                HistoryStore.shared.delete(id: id)
                sendEvent(name: "historyUpdated", payload: HistoryStore.shared.items)
            }

        case "clearHistory":
            HistoryStore.shared.clear()
            sendEvent(name: "historyUpdated", payload: HistoryStore.shared.items)

        case "copyText":
            if let text = payload["text"] as? String {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }

        case "openExternalURL":
            if let urlStr = payload["url"] as? String, let url = URL(string: urlStr) {
                NSWorkspace.shared.open(url)
            }

        default:
            break
        }
    }

    private func pushInitialState() {
        let cfg = ConfigStore.shared.config
        let perms = SelectionCapture.shared.permissionStatus()
        sendRawEvent(name: "init", jsonDict: [
            "config": encodeToDict(cfg) ?? [:],
            "permissions": encodeToDict(perms) ?? [:],
            "history": encodeToDict(HistoryStore.shared.items) ?? [],
            "isInstalledInApplications": Bundle.main.bundlePath.hasPrefix("/Applications/"),
            "vertexADC": encodeToDict(VertexAuth.shared.detectLocalADC()) ?? [:],
            "hotkeyFailed": hotkeyFailuresProvider?() ?? []
        ])
    }

    private func handleSaveConfig(_ payload: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let cfg = try? JSONDecoder().decode(AppConfig.self, from: data)
        else { return }
        ConfigStore.shared.update(cfg)
        applyTheme(cfg.theme)
        onConfigSaved?(cfg)
        sendRawEvent(name: "configSaved", jsonDict: ["ok": true])
    }

    private func handleTestProfile(_ payload: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let profile = try? JSONDecoder().decode(APIProfile.self, from: data)
        else { return }
        Task {
            let result = await AIClient.shared.testConnection(profile: profile)
            await MainActor.run { [weak self] in
                self?.sendRawEvent(name: "testResult", jsonDict: [
                    "profileId": profile.id,
                    "ok": result.ok,
                    "latencyMs": result.latencyMs,
                    "message": result.message
                ])
            }
        }
    }

    private func handleFetchModels(_ payload: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let profile = try? JSONDecoder().decode(APIProfile.self, from: data)
        else { return }
        Task {
            let result = await AIClient.shared.fetchModels(profile: profile)
            await MainActor.run { [weak self] in
                self?.sendRawEvent(name: "modelsFetched", jsonDict: [
                    "profileId": profile.id,
                    "ok": result.ok,
                    "models": result.models,
                    "message": result.message
                ])
            }
        }
    }

    // MARK: - JS Event Helpers

    private func sendEvent<T: Encodable>(name: String, payload: T) {
        guard let data = try? JSONEncoder().encode(payload),
              let json = String(data: data, encoding: .utf8)
        else { return }
        evaluateEvent(name: name, jsonLiteral: json)
    }

    private func sendRawEvent(name: String, jsonDict: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: jsonDict),
              let json = String(data: data, encoding: .utf8)
        else { return }
        evaluateEvent(name: name, jsonLiteral: json)
    }

    private func evaluateEvent(name: String, jsonLiteral: String) {
        guard isWebReady else { return }
        let js = "window.__tinyaiMain && window.__tinyaiMain.receive(\(jsonStringLiteral(name)), \(jsonLiteral));"
        DispatchQueue.main.async {
            self.webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    private func jsonStringLiteral(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let str = String(data: data, encoding: .utf8)
        else { return "\"\"" }
        return str
    }

    private func encodeToDict<T: Encodable>(_ value: T) -> Any? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }
}
