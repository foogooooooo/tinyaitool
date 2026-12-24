import AppKit
import SwiftUI

/// 主界面窗口。平时不占 Dock，打开时才像普通 App 一样出现，关掉就退回顶栏。
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    let model: MainWindowModel
    private var window: MainWindow?
    /// 打开主界面前用户正在用的 App，关掉后把焦点还给它
    private var previousApp: NSRunningApplication?

    init(actions: AppActions) {
        model = MainWindowModel(actions: actions, permissions: .shared)
        super.init()
        ConfigStore.shared.observe { [weak self] old, new in
            if old.theme != new.theme { self?.applyTheme(new.theme) }
        }
        resumeIfNeeded()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PendingSaves.shared.flush() }
        }
    }

    /// 为了让屏幕录制生效而重启的：回到「开始」页接着做
    private func resumeIfNeeded() {
        guard !AppEnvironment.isDemo, !AppEnvironment.isRunningTests, UserDefaults.standard.bool(forKey: PermissionModel.resumeKey) else { return }
        UserDefaults.standard.removeObject(forKey: PermissionModel.resumeKey)
        DispatchQueue.main.async { [weak self] in self?.show(page: .start) }
    }

    func show(page: MainPage? = nil) {
        let window = window ?? makeWindow()
        self.window = window
        if let page { model.go(page) }
        // 「开始」页自己会讲权限，不用小窗再弹一次
        PermissionWindowController.shared.isCoveredByStartPage = { [weak self] in self?.window?.isVisible == true && self?.model.page == .start }
        if !window.isVisible {
            model.windowShown()
            model.focusSidebar()
        }

        guard !AppEnvironment.isDemo else {
            DemoHarness.present(window)
            return
        }
        if !NSApp.isActive { previousApp = NSWorkspace.shared.frontmostApplication }
        MainMenu.installIfMissing()
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// 演示用：改大小
    var demoWindow: NSWindow? { window }

    private func makeWindow() -> MainWindow {
        let window = MainWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.title = "TinyAITool"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 760, height: 540)
        window.collectionBehavior = [.fullScreenPrimary]
        window.model = model
        window.delegate = self
        // 空工具栏只为让红绿灯往里收、窗口圆角变大，和侧栏对齐
        let toolbar = NSToolbar(identifier: "main")
        window.toolbar = toolbar
        window.toolbarStyle = .unified

        let host = NSHostingView(rootView: MainWindowRoot().environment(model))
        host.sizingOptions = []
        host.safeAreaRegions = []
        window.contentView = host
        window.appearance = AppTheme(rawValue: ConfigStore.shared.config.theme)?.appearance
        window.center()
        if !AppEnvironment.isDemo { window.setFrameAutosaveName("TinyAITool.MainWindow") }
        return window
    }

    private func applyTheme(_ raw: String) {
        guard let window else { return }
        window.appearance = AppTheme(rawValue: raw)?.appearance
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        window?.makeFirstResponder(nil)
        model.windowHidden()
        guard !AppEnvironment.isDemo else { return }
        NSApp.setActivationPolicy(.accessory)
        // 自己没有别的窗口在用时，把焦点还给原来的 App
        let others = NSApp.windows.contains { $0 !== window && $0.isVisible && $0.canBecomeKey }
        if NSApp.isActive, !others, let previousApp, !previousApp.isTerminated {
            NSApp.yieldActivation(to: previousApp)
            previousApp.activate(from: .current)
        }
        previousApp = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        PendingSaves.shared.flush()
        HotkeyRecorder.shared.cancel()
        model.commandHeld = false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model.loginItem.refresh()
        model.refreshLocalLogin()
    }

    func windowDidMiniaturize(_ notification: Notification) { model.windowHidden() }
    func windowDidDeminiaturize(_ notification: Notification) { model.windowShown() }
}

/// 只多管几个按键：⌘1–⌘6 换页、⌘F 搜索、没人要的方向键和 Esc
final class MainWindow: NSWindow {
    weak var model: MainWindowModel?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if HotkeyRecorder.shared.recording == nil, event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command, let model {
            if let n = Int(event.charactersIgnoringModifiers ?? ""), MainPage.allCases.indices.contains(n - 1) {
                model.go(MainPage.allCases[n - 1])
                return true
            }
            if event.charactersIgnoringModifiers == "f" {
                model.history.wantsSearchFocus = true
                model.go(.history)
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if model?.handleKey(event) == true { return }
        super.keyDown(with: event)
    }

    override func flagsChanged(with event: NSEvent) {
        let held = event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command
        if let model, model.commandHeld != held { model.commandHeld = held }
        super.flagsChanged(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if model?.confirm != nil { model?.confirm = nil }
    }
}

/// 没有菜单栏菜单时，输入框里的 ⌘C / ⌘V / ⌘Z 都不起作用，所以补一份最小的
@MainActor
enum MainMenu {
    static func installIfMissing() {
        guard NSApp.mainMenu == nil else { return }
        let main = NSMenu()

        let app = NSMenu(title: "TinyAITool")
        app.addItem(withTitle: "隐藏 TinyAITool", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
        app.addItem(withTitle: "退出 TinyAITool", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let win = NSMenu(title: "窗口")
        win.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        for menu in [app, edit, win] {
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        NSApp.mainMenu = main
        NSApp.windowsMenu = win
    }
}
