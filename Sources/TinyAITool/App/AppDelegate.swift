import AppKit
import Observation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mainWindow: MainWindowController!
    private var panel: PanelController!
    private var session: ChatSession!
    private var statusItem: StatusItemController!
    private let servicesProvider = ServicesProvider()
    private let contextClickMonitor = ContextClickMonitor()

    func applicationDidFinishLaunching(_ notification: Notification) {
        if AppEnvironment.isDemo {
            registerPanelScenes()
            registerMainWindowScenes()
            registerMarkdownScenes()
            registerScreenshotScenes()
            DemoHarness.run(mainWindow: MainWindowController(actions: AppActions()))
            return
        }
        setupAppMenu()

        session = ChatSession(engine: AIClient.shared, store: .shared, config: .shared)
        panel = PanelController(session: session, store: .shared, config: .shared)
        statusItem = StatusItemController()
        mainWindow = MainWindowController(actions: AppActions(
            openPanel: { [weak self] in self?.panel.show(.icon) },
            openConversation: { [weak self] in self?.panel.openConversation(id: $0) },
            startScreenshot: { [weak self] in self?.startScreenshot() }
        ))

        wirePanel()
        wireStatusItem()
        setupHotkeys()
        setupServices()
        setupContextClick()
        ScreenshotController.shared.prewarm()
        ImagePreviewFiles.clear()
        greet()
    }

    /// 第一次运行这个版本：打开「开始」页（里面有权限和用法）；以后只在缺权限时提醒
    private func greet() {
        let key = "DidShowStartPage.1"
        if UserDefaults.standard.bool(forKey: key) {
            PermissionWindowController.shared.showOnLaunchIfNeeded()
        } else {
            UserDefaults.standard.set(true, forKey: key)
            mainWindow.show(page: .start)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard !AppEnvironment.isDemo else { return }
        session?.saveBeforeQuit()
        ImagePreviewFiles.clear()
        ConversationStore.shared.flush()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindow?.show()
        return true
    }

    // MARK: - 浮窗和图标

    private func wirePanel() {
        panel.iconFrame = { [weak self] in self?.statusItem.visibleFrame }
        panel.onOpenSettings = { [weak self] in self?.mainWindow.show(page: $0) }
        panel.onScreenshot = { [weak self] in self?.startScreenshot() }
        panel.onDrop = { [weak self] in self?.statusItem.bounce(up: false) }
        panel.onAbsorbed = { [weak self] in self?.statusItem.bounce(up: true) }
    }

    private func wireStatusItem() {
        statusItem.onClick = { [weak self] in self?.panel.toggleFromIcon() }
        statusItem.makeMenu = { [weak self] in self?.buildStatusMenu() ?? NSMenu() }
        observeActivity()
    }

    private func observeActivity() {
        let now = withObservationTracking { session.activity } onChange: { [weak self] in
            DispatchQueue.main.async { self?.observeActivity() }
        }
        statusItem.update(now)
    }

    private func buildStatusMenu() -> NSMenu {
        let config = ConfigStore.shared.config
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, _ hotkey: HotkeyConfig? = nil, _ action: @escaping () -> Void) {
            let item = ClosureMenuItem(title: title, symbol: symbol, handler: action)
            if let hotkey, hotkey.isAssigned { item.badge = NSMenuItemBadge(string: hotkey.display) }
            menu.addItem(item)
        }
        add("打开浮窗", "sparkles", config.quickAskHotkey) { [weak self] in self?.panel.show(.icon) }
        add("截图提问", "camera.viewfinder", config.screenshotHotkey) { [weak self] in self?.startScreenshot() }
        menu.addItem(.separator())
        PermissionCenter.shared.refresh()
        let missing = PermissionCenter.shared.missing.count
        add(missing > 0 ? "检查权限（缺 \(missing) 项）" : "检查权限", "checkmark.shield") { PermissionWindowController.shared.show() }
        add("设置", "gearshape") { [weak self] in self?.mainWindow.show() }
        menu.addItem(.separator())
        add("退出 TinyAITool", "power") { NSApp.terminate(nil) }
        return menu
    }

    // MARK: - 唤起

    private var hotkeyPlacement: PanelController.Placement {
        ConfigStore.shared.config.hotkeyPlacement == .menuBar ? .icon : .near(nil)
    }

    private func setupHotkeys() {
        HotkeyManager.shared.onTrigger = { [weak self] action in
            guard let self else { return }
            switch action {
            case .askSelection: self.askSelection()
            case .screenshot: self.startScreenshot()
            case .togglePanel: self.panel.toggleFromHotkey(self.hotkeyPlacement)
            }
        }
        HotkeyManager.shared.reload()
        ConfigStore.shared.observe { old, new in
            if HotkeyAction.allCases.contains(where: { old[keyPath: $0.keyPath] != new[keyPath: $0.keyPath] }) {
                HotkeyManager.shared.reload()
            }
        }
    }

    private func askSelection() {
        guard ensure(.accessibility, reason: "读取选中的文字需要「辅助功能」权限") else { return }
        SelectionCapture.shared.captureSelectedContext { [weak self] in self?.ask(with: $0) }
    }

    private func ask(with context: CapturedContext) {
        let placement: PanelController.Placement = ConfigStore.shared.config.hotkeyPlacement == .menuBar ? .icon : .near(context.anchorRect)
        panel.show(context, placement: placement)
    }

    private func setupServices() {
        servicesProvider.onReceiveContext = { [weak self] in self?.ask(with: $0) }
        NSApp.servicesProvider = servicesProvider
        NSUpdateDynamicServices()
    }

    private func setupContextClick() {
        contextClickMonitor.onAsk = { [weak self] context, commandId in
            var context = context
            context.autoCommandId = commandId
            self?.ask(with: context)
        }
        contextClickMonitor.onScreenshot = { [weak self] in self?.startScreenshot() }
        contextClickMonitor.start()
    }

    private func startScreenshot() {
        guard !ScreenshotController.shared.isActive,
              ensure(.screenCapture, reason: "截图提问需要「屏幕录制」权限") else { return }
        let wasOpen = panel.isVisible
        panel.setTemporarilyHidden(true)
        Task {
            let outcome = await ScreenshotController.shared.capture()
            switch outcome {
            case .captured(let shot):
                await panel.receive(shot)
            case .cancelled:
                if wasOpen { panel.setTemporarilyHidden(false) }
            case .failed(let reason):
                if wasOpen { panel.setTemporarilyHidden(false) } else { panel.show(hotkeyPlacement) }
                panel.context.ui.show(toast: reason)
            }
        }
    }

    private func ensure(_ kind: PermissionKind, reason: String) -> Bool {
        PermissionCenter.shared.refresh()
        if PermissionCenter.shared.has(kind) { return true }
        PermissionWindowController.shared.show(reason: reason, highlight: kind)
        return false
    }

    // MARK: - 应用菜单（主界面在前台时用）

    private func setupAppMenu() {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem()
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            item.submenu = menu
            main.addItem(item)
        }
        func system(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
            NSMenuItem(title: title, action: action, keyEquivalent: key)
        }
        submenu("TinyAITool", [
            ClosureMenuItem(title: "设置", key: ",") { [weak self] in self?.mainWindow.show() },
            .separator(),
            system("隐藏 TinyAITool", #selector(NSApplication.hide(_:)), "h"),
            system("退出 TinyAITool", #selector(NSApplication.terminate(_:)), "q")
        ])
        submenu("文件", [system("关闭窗口", #selector(NSWindow.performClose(_:)), "w")])
        submenu("编辑", [
            system("撤销", Selector(("undo:")), "z"),
            system("重做", Selector(("redo:")), "Z"),
            .separator(),
            system("剪切", #selector(NSText.cut(_:)), "x"),
            system("复制", #selector(NSText.copy(_:)), "c"),
            system("粘贴", #selector(NSText.paste(_:)), "v"),
            system("全选", #selector(NSText.selectAll(_:)), "a")
        ])
        submenu("窗口", [system("最小化", #selector(NSWindow.performMiniaturize(_:)), "m")])
        NSApp.mainMenu = main
    }
}
