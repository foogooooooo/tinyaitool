import AppKit
import Foundation
import WebKit

final class FloatingPanel: NSPanel, NSWindowDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    private let effectView: NSVisualEffectView
    private let webView: WKWebView
    private var isWebReady = false
    private var pendingContext: CapturedContext?

    var isPinned = false
    var onConfigSaved: ((AppConfig) -> Void)?
    var onRequestScreenshot: (() -> Void)?
    var onOpenMainWindow: ((String?) -> Void)?
    var onHistoryAppended: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init() {
        let initialRect = NSRect(x: 0, y: 0, width: 480, height: 320)
        self.effectView = NSVisualEffectView(frame: initialRect)

        let userContentController = WKUserContentController()
        let webConfig = WKWebViewConfiguration()
        webConfig.userContentController = userContentController
        webConfig.preferences.setValue(true, forKey: "developerExtrasEnabled")
        self.webView = WKWebView(frame: initialRect, configuration: webConfig)

        super.init(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.isFloatingPanel = true
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isMovableByWindowBackground = false
        self.delegate = self

        effectView.autoresizingMask = [.width, .height]
        effectView.blendingMode = .behindWindow
        effectView.material = .hudWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 16
        effectView.layer?.masksToBounds = true

        webView.autoresizingMask = [.width, .height]
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = self
        userContentController.add(self, name: "bridge")

        effectView.addSubview(webView)
        self.contentView = effectView

        applyTheme(ConfigStore.shared.config.theme)
        loadWebUI()
    }

    private func loadWebUI() {
        if let webDir = Bundle.main.resourceURL?.appendingPathComponent("WebUI", isDirectory: true),
           FileManager.default.fileExists(atPath: webDir.appendingPathComponent("index.html").path) {
            let indexURL = webDir.appendingPathComponent("index.html")
            webView.loadFileURL(indexURL, allowingReadAccessTo: webDir)
            return
        }

        // Dev fallback when running via `swift run` without .app bundle
        let cwdWeb = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/WebUI", isDirectory: true)
        let cwdIndex = cwdWeb.appendingPathComponent("index.html")
        if FileManager.default.fileExists(atPath: cwdIndex.path) {
            webView.loadFileURL(cwdIndex, allowingReadAccessTo: cwdWeb)
        }
    }

    func applyTheme(_ theme: String) {
        switch theme {
        case "light":
            self.appearance = NSAppearance(named: .aqua)
            effectView.material = .popover
        case "dark":
            self.appearance = NSAppearance(named: .darkAqua)
            effectView.material = .hudWindow
        default:
            self.appearance = nil
            effectView.material = .hudWindow
        }
    }

    /// append = true：浮窗本来就开着（或截图前开着），新内容追加进当前对话框而不是重开
    func showNearCursor(context: CapturedContext? = nil, openSettings: Bool = false, append: Bool = false) {
        let appendToCurrent = append || self.isVisible
        if let context {
            if isWebReady {
                var dict = (encodeToDict(context) as? [String: Any]) ?? [:]
                dict["append"] = appendToCurrent
                sendRawEvent(name: "setContext", jsonDict: dict)
            } else {
                pendingContext = context
            }
        }
        if openSettings && isWebReady {
            sendEvent(name: "openSettings", payload: ["open": true])
        }

        if !appendToCurrent {
            positionNearMouseIfNotPinned()
        }
        NSApp.activate(ignoringOtherApps: true)
        self.makeKeyAndOrderFront(nil)
        if isWebReady {
            sendEvent(name: "panelShown", payload: ["openSettings": openSettings])
        }
    }

    func togglePanel() {
        if self.isVisible {
            hidePanel()
        } else {
            showNearCursor(context: nil)
        }
    }

    func hidePanel() {
        guard self.isVisible else { return }
        self.orderOut(nil)
        if isWebReady {
            sendRawEvent(name: "panelHidden", jsonDict: [:])
        }
    }

    func deliverScreenshot(_ context: CapturedContext, append: Bool) {
        showNearCursor(context: context, append: append)
    }

    func syncConfig(_ cfg: AppConfig) {
        applyTheme(cfg.theme)
        guard isWebReady else { return }
        sendEvent(name: "configUpdated", payload: cfg)
    }

    private func positionNearMouseIfNotPinned() {
        if isPinned && self.isVisible { return }

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)

        let w = self.frame.width
        let h = self.frame.height
        let margin: CGFloat = 16

        var x = mouse.x - w * 0.25
        var y = mouse.y - h - 18

        if x + w > visible.maxX - margin {
            x = visible.maxX - w - margin
        }
        if x < visible.minX + margin {
            x = visible.minX + margin
        }
        if y < visible.minY + margin {
            // Place above cursor if not enough room below
            y = min(visible.maxY - h - margin, mouse.y + 18)
        }
        if y + h > visible.maxY - margin {
            y = visible.maxY - h - margin
        }

        self.setFrameOrigin(NSPoint(x: round(x), y: round(y)))
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        guard !isPinned else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self, !self.isPinned, !self.isKeyWindow else { return }
            self.hidePanel()
        }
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
        guard message.name == "bridge",
              let body = message.body as? [String: Any],
              let type = body["type"] as? String
        else { return }

        let payload = body["payload"] as? [String: Any] ?? [:]

        switch type {
        case "ready":
            isWebReady = true
            pushInitialState()
            if let pending = pendingContext {
                pendingContext = nil
                sendEvent(name: "setContext", payload: pending)
            }

        case "ask":
            handleAsk(payload)

        case "stopGeneration":
            AIClient.shared.cancelActive()

        case "captureScreenshot":
            onRequestScreenshot?()

        case "saveConfig":
            handleSaveConfig(payload)

        case "testProfile":
            handleTestProfile(payload)

        case "setPinned":
            isPinned = (payload["pinned"] as? Bool) ?? false

        case "resizeHeight":
            if let h = payload["height"] as? Double {
                resizePanelHeight(CGFloat(h))
            }

        case "startWindowDrag":
            if let event = NSApp.currentEvent,
               event.type == .leftMouseDown || event.type == .leftMouseDragged {
                self.performDrag(with: event)
            }

        case "copyText":
            if let text = payload["text"] as? String {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }

        case "closePanel":
            hidePanel()

        case "openPermission":
            if let kind = payload["kind"] as? String {
                SelectionCapture.shared.openSystemSettings(for: kind)
            }

        case "checkPermissions":
            sendEvent(name: "permissions", payload: SelectionCapture.shared.permissionStatus())

        case "openExternalURL":
            if let urlStr = payload["url"] as? String, let url = URL(string: urlStr) {
                NSWorkspace.shared.open(url)
            }

        case "openMainWindow":
            let tab = payload["tab"] as? String
            if !isPinned {
                hidePanel()
            }
            onOpenMainWindow?(tab)

        case "saveHistory":
            if let data = try? JSONSerialization.data(withJSONObject: payload),
               let item = try? JSONDecoder().decode(HistoryItem.self, from: data) {
                HistoryStore.shared.append(item)
                onHistoryAppended?()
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
            "permissions": encodeToDict(perms) ?? [:]
        ])
    }

    private func handleAsk(_ payload: [String: Any]) {
        guard let jsonData = try? JSONSerialization.data(withJSONObject: payload) else { return }
        struct AskReq: Codable {
            var profileId: String?
            var enableWebSearch: Bool?
            var messages: [ChatMessage]
        }
        guard let req = try? JSONDecoder().decode(AskReq.self, from: jsonData) else { return }

        let cfg = ConfigStore.shared.config
        let profile = cfg.profiles.first(where: { $0.id == req.profileId }) ?? cfg.activeProfile
        guard let profile else {
            sendRawEvent(name: "streamError", jsonDict: ["message": "未找到可用的 API 配置"])
            return
        }

        let useSearch = req.enableWebSearch ?? profile.enableWebSearchByDefault

        AIClient.shared.streamAsk(
            profile: profile,
            systemPrompt: cfg.systemPrompt,
            messages: req.messages,
            enableWebSearch: useSearch,
            onDelta: { [weak self] delta in
                self?.sendRawEvent(name: "streamDelta", jsonDict: ["delta": delta])
            },
            onSources: { [weak self] sources in
                self?.sendEvent(name: "streamSources", payload: sources)
            },
            onDone: { [weak self] in
                self?.sendRawEvent(name: "streamDone", jsonDict: [:])
            },
            onError: { [weak self] errMsg in
                self?.sendRawEvent(name: "streamError", jsonDict: ["message": errMsg])
            }
        )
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

    private func resizePanelHeight(_ targetHeight: CGFloat) {
        let clamped = min(max(round(targetHeight), 200), 620)
        var frame = self.frame
        if abs(frame.height - clamped) < 2 { return }
        let topY = frame.maxY
        frame.size.height = clamped
        frame.origin.y = topY - clamped

        if let screen = self.screen ?? NSScreen.main {
            let minY = screen.visibleFrame.minY + 12
            if frame.origin.y < minY {
                frame.origin.y = minY
            }
        }
        self.setFrame(frame, display: true, animate: false)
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
        let js = "window.__tinyai && window.__tinyai.receive(\(jsonStringLiteral(name)), \(jsonLiteral));"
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
