import AppKit
import ApplicationServices
import Foundation

/// 全局监听「⌃ + 鼠标右键」：吞掉这次右键（不弹系统菜单），读取当前选中文字，
/// 然后在光标处弹出 TinyAITool 自己的小菜单（问 AI / 快捷指令 / 截图提问）。
/// 普通右键完全不受影响。需要「辅助功能」权限才能创建 event tap。
final class ContextClickMonitor {
    /// 用户在小菜单里选了「问 AI」(commandId == nil) 或某个快捷指令
    var onAsk: ((CapturedContext, String?) -> Void)?
    var onScreenshot: (() -> Void)?

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var retryTimer: Timer?
    private var swallowNextRightUp = false

    var isActive: Bool { tap != nil }

    func start() {
        guard tap == nil else { return }
        if !installTap() {
            // 还没授权辅助功能：每 3 秒重试一次，授权后自动生效，无需重启 App
            retryTimer?.invalidate()
            retryTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                if self.installTap() {
                    timer.invalidate()
                    self.retryTimer = nil
                }
            }
        }
    }

    private func installTap() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let mask = (1 << CGEventType.rightMouseDown.rawValue) | (1 << CGEventType.rightMouseUp.rawValue)
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, userInfo -> Unmanaged<CGEvent>? in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<ContextClickMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                return monitor.handle(type: type, event: event)
            },
            userInfo: selfPtr
        ) else { return false }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.runLoopSource = source
        return true
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)

        case .rightMouseDown:
            let flags = event.flags
            let onlyControl = flags.contains(.maskControl)
                && !flags.contains(.maskCommand)
                && !flags.contains(.maskAlternate)
            guard onlyControl else { return Unmanaged.passUnretained(event) }
            swallowNextRightUp = true
            DispatchQueue.main.async { [weak self] in self?.trigger() }
            return nil

        case .rightMouseUp:
            if swallowNextRightUp {
                swallowNextRightUp = false
                return nil
            }
            return Unmanaged.passUnretained(event)

        default:
            return Unmanaged.passUnretained(event)
        }
    }

    // MARK: - Menu

    private func trigger() {
        let mouse = NSEvent.mouseLocation
        SelectionCapture.shared.captureSelectedContext { [weak self] ctx in
            self?.showMenu(context: ctx, at: mouse)
        }
    }

    private func showMenu(context: CapturedContext, at point: NSPoint) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let hasText = !(context.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

        let askTitle = hasText ? "问 AI" : "问 AI（未读到选中文字）"
        let ask = ClosureMenuItem(title: askTitle) { [weak self] in
            self?.onAsk?(context, nil)
        }
        menu.addItem(ask)

        let commands = ConfigStore.shared.config.commands
        if hasText && !commands.isEmpty {
            menu.addItem(.separator())
            for cmd in commands {
                let item = ClosureMenuItem(title: cmd.label) { [weak self] in
                    self?.onAsk?(context, cmd.id)
                }
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "截图提问") { [weak self] in
            self?.onScreenshot?()
        })

        menu.popUp(positioning: nil, at: point, in: nil)
    }
}

/// 不需要 target/selector 样板的 NSMenuItem
private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        self.target = self
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func fire() {
        handler()
    }
}
