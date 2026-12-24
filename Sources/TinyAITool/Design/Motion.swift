import AppKit
import SwiftUI

/// 全部动效参数。原则：弹性只给玻璃，不给字；操作永远不等动画。
enum Motion {
    // MARK: 控件
    static let press = Animation.easeOut(duration: 0.09)
    static let release = Animation.spring(duration: 0.28, bounce: 0.35)
    static let hoverIn = Animation.easeOut(duration: 0.14)
    static let hoverOut = Animation.easeOut(duration: 0.22)
    /// 选中块滑到新位置
    static let slide = Animation.spring(duration: 0.34, bounce: 0.18)

    // MARK: 弹出层（菜单、历史）
    static let popIn = Animation.spring(duration: 0.36, bounce: 0.22)
    static let popOut = Animation.easeIn(duration: 0.16)

    // MARK: 内容（文字、图片、列表）：只淡入 + 短距离滑动，不回弹
    static let content = Animation.easeOut(duration: 0.22)
    static let contentStagger = 0.035
    static let contentOffset: CGFloat = 8
    /// 布局跟随（列表增删、高度变化），无过冲
    static let layout = Animation.spring(duration: 0.34, bounce: 0)

    // MARK: 图片
    /// 截图飞进附件位
    static let flight = 0.56
    static let zoom = Animation.spring(duration: 0.4, bounce: 0.12)
    static let zoomOut = Animation.spring(duration: 0.3, bounce: 0)

    static let reduced = Animation.easeOut(duration: 0.15)

    static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var isTransparencyReduced: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency || DemoHarness.isSnapshotting
    }

    /// 「减弱动态效果」时自动换成短淡入
    static func resolve(_ animation: Animation) -> Animation { isReduced ? reduced : animation }
}

/// 一根弹簧：值 + 速度，每帧推进。改 target 不会丢速度，所以动画随时能打断、反向。
struct SpringValue: Equatable {
    var value: Double
    var velocity: Double = 0
    var target: Double
    var spring: Spring

    init(_ value: Double, spring: Spring = Spring(duration: 0.4, bounce: 0)) {
        self.value = value
        self.target = value
        self.spring = spring
    }

    var isSettled: Bool { abs(value - target) < 0.05 && abs(velocity) < 1 }

    mutating func step(_ dt: Double) {
        guard !isSettled else {
            value = target
            velocity = 0
            return
        }
        spring.update(value: &value, velocity: &velocity, target: target, deltaTime: dt)
    }

    mutating func snap(to v: Double) {
        value = v
        target = v
        velocity = 0
    }
}
