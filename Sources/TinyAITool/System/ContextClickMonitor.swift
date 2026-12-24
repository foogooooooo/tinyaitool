import AppKit
import ApplicationServices
import Foundation

/// 全局监听「⌃ + 鼠标右键」：吞掉这次右键（不弹系统菜单），读取当前选中文字，
/// 然后在光标处弹出 TinyAITool 自己的小菜单（问 AI / 快捷指令 / 截图提问）。
/// 普通右键完全不受影响。需要「辅助功能」权限才能创建 event tap。
@MainActor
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
                MainActor.assumeIsolated {
                    guard let self, !self.installTap() else {
                        timer.invalidate()
                        return
                    }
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
                // tap 挂在主 runloop 上，回调一定在主线程
                return MainActor.assumeIsolated {
                    Unmanaged<ContextClickMonitor>.fromOpaque(userInfo).takeUnretainedValue().handle(type: type, event: event)
                }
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

        menu.addItem(ClosureMenuItem(title: context.isEmpty ? "问 AI（没读到选中文字）" : "问 AI", symbol: "sparkles") { [weak self] in
            self?.onAsk?(context, nil)
        })
        let commands = ConfigStore.shared.config.commands
        if !context.isEmpty && !commands.isEmpty {
            menu.addItem(.separator())
            for cmd in commands {
                menu.addItem(ClosureMenuItem(title: cmd.label, symbol: nil) { [weak self] in
                    self?.onAsk?(context, cmd.id)
                })
            }
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "截图提问", symbol: "camera.viewfinder") { [weak self] in
            self?.onScreenshot?()
        })
        menu.popUp(positioning: nil, at: point, in: nil)
    }
}

/// 不需要 target/selector 样板的 NSMenuItem
@MainActor
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, symbol: String? = nil, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func fire() { handler() }
}
