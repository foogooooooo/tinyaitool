import AppKit
import SwiftUI

/// 代码配色。浅色、深色各一套，和代码块底色的对比度都在 4.5:1 以上（见测试）。
enum CodePalette {
    static let keyword = Theme.dynamic(light: 0x9A2A96, dark: 0xEDA0E8, glass: 0xF7BDF3)
    static let type = Theme.dynamic(light: 0x0A6A7A, dark: 0x82DDEA, glass: 0xA6EAF3)
    static let string = Theme.dynamic(light: 0x24713A, dark: 0x95DDA2, glass: 0xB4ECBE)
    static let comment = Theme.dynamic(light: 0x636A73, dark: 0x9DA9BC, glass: 0xC6CDD8)
    static let number = Theme.dynamic(light: 0x94520A, dark: 0xF3C07C, glass: 0xF8D29E)
    static let function = Theme.dynamic(light: 0x2458C4, dark: 0x93BEFF, glass: 0xB8D6FF)
    static let attribute = Theme.dynamic(light: 0x7443BE, dark: 0xCBB0FF, glass: 0xDDCBFF)
    static let property = Theme.dynamic(light: 0x1D5C97, dark: 0xA6CFFA, glass: 0xBFDDFB)
    static let tag = Theme.dynamic(light: 0xB02A2A, dark: 0xFFA49E, glass: 0xFFC4C0)

    static func color(_ role: ColorRole) -> Color {
        switch role {
        case .text: Theme.text
        case .secondary: Theme.textSecondary
        case .muted: Theme.textMuted
        case .accent: Theme.accent
        case .bad, .deleted: Theme.bad
        case .inserted: Theme.good
        case .keyword: keyword
        case .type: type
        case .string: string
        case .comment: comment
        case .number: number
        case .function: function
        case .attribute: attribute
        case .property: property
        case .tag: tag
        }
    }
}

/// 按当前外观取好的颜色，画的时候直接用
struct ResolvedPalette {
    private var roles: [CGColor] = []
    let slot: CGColor
    let line: CGColor
    let lineStrong: CGColor
    let quoteBar: CGColor
    let marker: CGColor
    let selection: CGColor
    let selectionInactive: CGColor

    @MainActor
    init(_ appearance: NSAppearance) {
        var out: [CGColor] = []
        var extra: [CGColor] = []
        appearance.performAsCurrentDrawingAppearance {
            var k = 0
            while let r = ColorRole(rawValue: k) {
                out.append(NSColor(CodePalette.color(r)).cgColor)
                k += 1
            }
            extra = [
                NSColor(Theme.slot).cgColor, NSColor(Theme.line).cgColor,
                NSColor(Theme.textMuted).withAlphaComponent(0.42).cgColor,
                NSColor(Theme.accent).withAlphaComponent(0.45).cgColor,
                NSColor(Theme.textSecondary).cgColor,
                NSColor.selectedTextBackgroundColor.withAlphaComponent(0.85).cgColor,
                NSColor.unemphasizedSelectedTextBackgroundColor.withAlphaComponent(0.85).cgColor,
            ]
        }
        roles = out
        slot = extra[0]
        line = extra[1]
        lineStrong = extra[2]
        quoteBar = extra[3]
        marker = extra[4]
        selection = extra[5]
        selectionInactive = extra[6]
    }

    subscript(_ r: ColorRole) -> CGColor { roles[r.rawValue] }
}

/// 一篇文档里所有图层共用的绘制环境
@MainActor
final class RenderContext {
    var palette = ResolvedPalette(NSAppearance(named: .aqua)!)
    var isDark = false
    var scale: CGFloat = 2
    /// 当前这一帧的时间。同一帧里所有图层看到的是同一个时刻。
    var now: Double = 0
    var selectionIsActive = true
    /// 流式时表格列变宽，已显示的字平滑让开，不跳
    var glidesColumns = false
    var style = MDStyle.of(13.5)
}

/// 自己加的图层不要系统的隐式动画
class QuietLayer: CALayer {
    override func action(forKey event: String) -> CAAction? { nil }

    /// 从旧位置滑到新位置。用叠加动画：连着变几次时各段自然相加，不会停顿或倒退。
    func glide(from a: CGRect, to b: CGRect) {
        glide("position.x", a.minX - b.minX)
        glide("position.y", a.minY - b.minY)
    }

    /// 左端不动，宽度长过去
    func glideWidth(from a: CGFloat, to b: CGFloat) {
        glide("bounds.size.width", a - b)
        glide("position.x", (a - b) / 2)
    }

    nonisolated(unsafe) private static var glides = 0

    private func glide(_ key: String, _ delta: CGFloat) {
        guard abs(delta) > 0.3 else { return }
        let m = CABasicAnimation(keyPath: key)
        m.fromValue = delta
        m.toValue = 0
        m.isAdditive = true
        m.duration = 0.22
        m.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.7, 0.3, 1)
        Self.glides &+= 1
        add(m, forKey: "glide\(Self.glides)") // 每段一个名字才会叠加，同名会互相顶掉
    }
}

final class QuietShapeLayer: CAShapeLayer {
    override func action(forKey event: String) -> CAAction? { nil }
}
