import AppKit
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var panel: FloatingPanel!
    private var mainWindow: MainWindow!
    private let hotkeyManager = HotkeyManager()
    private let servicesProvider = ServicesProvider()
    private let contextClickMonitor = ContextClickMonitor()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupAppMenu()

        panel = FloatingPanel()
        mainWindow = MainWindow()

        panel.onConfigSaved = { [weak self] newConfig in
            guard let self else { return }
            let failed = self.hotkeyManager.reload(config: newConfig)
            self.mainWindow.pushConfig(newConfig)
            self.mainWindow.pushHotkeyStatus(failedFields: failed)
        }
        panel.onRequestScreenshot = { [weak self] in
            self?.triggerScreenshotFlow()
        }
        panel.onOpenMainWindow = { [weak self] tab in
            self?.mainWindow.showWindow(tab: tab)
        }
        panel.onHistoryAppended = { [weak self] in
            self?.mainWindow.pushHistory()
        }

        mainWindow.onConfigSaved = { [weak self] newConfig in
            guard let self else { return }
            let failed = self.hotkeyManager.reload(config: newConfig)
            self.panel.syncConfig(newConfig)
            self.mainWindow.pushHotkeyStatus(failedFields: failed)
        }
        mainWindow.hotkeyFailuresProvider = { [weak self] in
            self?.hotkeyManager.failedFields ?? []
        }
        mainWindow.onHotkeyRecordingChanged = { [weak self] recording in
            if recording {
                self?.hotkeyManager.suspend()
            } else {
                self?.hotkeyManager.resume()
            }
        }
        mainWindow.onTriggerFloatingAsk = { [weak self] in
            self?.panel.showNearCursor(context: nil)
        }
        mainWindow.onTriggerScreenshot = { [weak self] in
            self?.triggerScreenshotFlow()
        }

        setupStatusItem()
        setupHotkeys()
        setupServices()
        setupContextClick()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindow.showWindow()
        return true
    }

    private func setupAppMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "TinyAITool")
        let settingsItem = NSMenuItem(title: "打开主界面 / 设置…", action: #selector(menuMainWindow), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(NSMenuItem.separator())
        let quitItem = NSMenuItem(title: "退出 TinyAITool", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // File Menu (for ⌘W closing Main Window)
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // Edit Menu (ensures ⌘C/⌘V/⌘A/⌘X/⌘Z work in WKWebView inputs)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            if let img = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "TinyAITool") {
                img.isTemplate = true
                button.image = img
            } else {
                button.title = "AI"
            }
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            let menu = buildStatusMenu()
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            panel.togglePanel()
        }
    }

    private func buildStatusMenu() -> NSMenu {
        let menu = NSMenu()
        let cfg = ConfigStore.shared.config

        let askTitle = cfg.askHotkey.isAssigned ? "唤起轻浮窗 (\(cfg.askHotkey.display))" : "唤起轻浮窗"
        let askItem = NSMenuItem(title: askTitle, action: #selector(menuAsk), keyEquivalent: "")
        askItem.target = self
        menu.addItem(askItem)

        let shotTitle = cfg.screenshotHotkey.isAssigned ? "框选截图提问 (\(cfg.screenshotHotkey.display))" : "框选截图提问"
        let shotItem = NSMenuItem(title: shotTitle, action: #selector(menuScreenshot), keyEquivalent: "")
        shotItem.target = self
        menu.addItem(shotItem)

        menu.addItem(NSMenuItem.separator())

        let mainItem = NSMenuItem(title: "打开主界面 / 设置…", action: #selector(menuMainWindow), keyEquivalent: "")
        mainItem.target = self
        menu.addItem(mainItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "退出 TinyAITool", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    @objc private func menuAsk() {
        panel.showNearCursor(context: nil)
    }

    @objc private func menuScreenshot() {
        triggerScreenshotFlow()
    }

    @objc private func menuMainWindow() {
        mainWindow.showWindow()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    private func setupHotkeys() {
        hotkeyManager.onTrigger = { [weak self] action in
            guard let self else { return }
            switch action {
            case .askSelection:
                SelectionCapture.shared.captureSelectedContext { ctx in
                    self.panel.showNearCursor(context: ctx)
                }
            case .screenshot:
                self.triggerScreenshotFlow()
            case .quickAsk:
                self.panel.togglePanel()
            }
        }
        hotkeyManager.reload(config: ConfigStore.shared.config)
    }

    private func setupServices() {
        servicesProvider.onReceiveContext = { [weak self] ctx in
            self?.panel.showNearCursor(context: ctx)
        }
        NSApp.servicesProvider = servicesProvider
        NSUpdateDynamicServices()
    }

    private func setupContextClick() {
        contextClickMonitor.onAsk = { [weak self] ctx, commandId in
            var ctx = ctx
            ctx.autoCommandId = commandId
            self?.panel.showNearCursor(context: ctx)
        }
        contextClickMonitor.onScreenshot = { [weak self] in
            self?.triggerScreenshotFlow()
        }
        contextClickMonitor.start()
    }

    private func triggerScreenshotFlow() {
        SelectionCapture.shared.captureScreenshot(beforeCapture: {
            self.panel.hidePanel()
        }, completion: { [weak self] ctx in
            guard let self else { return }
            if let ctx {
                self.panel.deliverScreenshot(ctx)
            }
        })
    }
}
