import AppKit

/// 顶栏图标：平时安静；生成时轻轻呼吸；写完跳一下并留个小圆点；水滴掉下 / 吸回时弹一下。
@MainActor
final class StatusItemController: NSObject {
    static let symbol = "sparkles"

    private let item = NSStatusBar.system.statusItem(withLength: 30)
    private let icon = NSImageView()
    private let dot = NSView()
    private var activity: ChatSession.Activity = .idle

    var onClick: (() -> Void)?
    var makeMenu: (() -> NSMenu)?

    override init() {
        super.init()
        guard let button = item.button else { return }
        let config = NSImage.SymbolConfiguration(pointSize: 14.5, weight: .medium)
        let image = NSImage(systemSymbolName: Self.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        image?.isTemplate = true
        icon.image = image
        icon.imageScaling = .scaleNone
        icon.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(icon)

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 2.5
        dot.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.isHidden = true
        button.addSubview(dot)

        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 5),
            dot.heightAnchor.constraint(equalToConstant: 5),
            dot.centerXAnchor.constraint(equalTo: icon.centerXAnchor, constant: 9.5),
            dot.centerYAnchor.constraint(equalTo: icon.centerYAnchor, constant: -6)
        ])
        button.target = self
        button.action = #selector(clicked)
        // 按下就响应，和系统菜单一样快
        button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        button.setAccessibilityLabel("TinyAITool")
        button.toolTip = "TinyAITool"
    }

    /// 图标在屏幕上的位置；被刘海挡住、全屏隐藏时为 nil
    var visibleFrame: CGRect? {
        guard let window = item.button?.window, window.isVisible, let screen = window.screen else { return nil }
        let f = window.frame
        guard f.width > 1, f.maxY >= screen.frame.maxY - 2, screen.frame.contains(CGPoint(x: f.midX, y: f.midY)) else { return nil }
        // 菜单栏自动隐藏（含全屏）时窗口还在，但看不见
        if screen.visibleFrame.maxY >= screen.frame.maxY - 1 { return nil }
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
           f.midX > left.maxX, f.midX < right.minX { return nil }
        return f
    }

    @objc private func clicked() {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseDown || event.modifierFlags.contains(.control) {
            guard let menu = makeMenu?() else { return }
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
        } else {
            onClick?()
        }
    }

    func update(_ new: ChatSession.Activity) {
        guard new != activity else { return }
        let old = activity
        activity = new
        icon.removeAllSymbolEffects(animated: true)
        switch new {
        case .busy:
            if !Motion.isReduced { icon.addSymbolEffect(.breathe.pulse.byLayer, options: .repeating) }
        case .unread:
            if old == .busy { bounce(up: true) }
        case .idle:
            break
        }
        setDot(new == .unread)
        let label = switch new {
        case .busy: "TinyAITool，正在回答"
        case .unread: "TinyAITool，回答写好了"
        case .idle: "TinyAITool"
        }
        item.button?.setAccessibilityLabel(label)
    }

    func bounce(up: Bool) {
        guard !Motion.isReduced else { return }
        icon.addSymbolEffect(up ? .bounce.up.byLayer : .bounce.down.wholeSymbol, options: .nonRepeating.speed(1.3))
    }

    private func setDot(_ on: Bool) {
        guard dot.isHidden == on else { return }
        dot.isHidden = !on
        guard on, !Motion.isReduced, let layer = dot.layer else { return }
        let a = CASpringAnimation(perceptualDuration: 0.36, bounce: 0.4)
        a.keyPath = "transform.scale"
        a.fromValue = 0.01
        a.toValue = 1
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.position = CGPoint(x: dot.frame.midX, y: dot.frame.midY)
        layer.add(a, forKey: "pop")
    }
}
