import AppKit
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var panel: FloatingPanel!
    private let hotkeyManager = HotkeyManager()
    private let servicesProvider = ServicesProvider()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupEditMenu()

        panel = FloatingPanel()
        panel.onConfigSaved = { [weak self] newConfig in
            self?.hotkeyManager.reload(config: newConfig)
        }
        panel.onRequestScreenshot = { [weak self] in
            self?.triggerScreenshotFlow()
        }

        setupStatusItem()
        setupHotkeys()
        setupServices()
    }

    private func setupEditMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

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

        let askTitle = cfg.askHotkey.isAssigned ? "唤起 TinyAITool (\(cfg.askHotkey.display))" : "唤起 TinyAITool"
        let askItem = NSMenuItem(title: askTitle, action: #selector(menuAsk), keyEquivalent: "")
        askItem.target = self
        menu.addItem(askItem)

        let shotTitle = cfg.screenshotHotkey.isAssigned ? "框选截图提问 (\(cfg.screenshotHotkey.display))" : "框选截图提问"
        let shotItem = NSMenuItem(title: shotTitle, action: #selector(menuScreenshot), keyEquivalent: "")
        shotItem.target = self
        menu.addItem(shotItem)

        menu.addItem(NSMenuItem.separator())

        let settingsItem = NSMenuItem(title: "设置 API 与快捷键…", action: #selector(menuSettings), keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(settingsItem)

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

    @objc private func menuSettings() {
        panel.showNearCursor(context: nil, openSettings: true)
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
