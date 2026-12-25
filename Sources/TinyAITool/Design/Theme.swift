import AppKit
import SwiftUI

/// 颜色、圆角、字体。取值延续「艾宾浩斯」的液态玻璃主题。视图里不要写散落的色值。
enum Theme {
    // MARK: 文字
    static let text = dynamic(light: 0x1F1F1F, dark: 0xEEF2F8, glass: 0xFFFFFF)
    static let textSecondary = dynamic(light: 0x4F4F4F, dark: 0xBAC6D9, glass: 0xFFFFFF, glassAlpha: 0.92)
    /// 说明小字，保证在底图和玻璃上 ≥ 4.5:1，不要再调浅
    static let textMuted = dynamic(light: 0x595959, dark: 0xA3B0C6, glass: 0xFFFFFF, glassAlpha: 0.88)

    // MARK: 意义色
    static let accent = dynamic(light: 0x2F6FED, dark: 0x73ADFF, glass: 0xC2DCFF)
    /// 实色主按钮的底；上面放白字
    static let accentFill = dynamic(light: 0x2F6FED, dark: 0x3F7DEB, glass: 0x2F6FED)
    static let good = dynamic(light: 0x1E7F37, dark: 0x52C972, glass: 0xA6F0B8)
    static let warning = dynamic(light: 0x8A6100, dark: 0xEAB338, glass: 0xFFD97A)
    static let bad = dynamic(light: 0xC23636, dark: 0xF58A8A, glass: 0xFFC2BD)

    // MARK: 面
    /// 磨砂实心内容块（消息、输入框、设置卡片）
    static let block = dynamic(light: 0xFFFFFF, lightAlpha: 0.80, dark: 0x1F293A, darkAlpha: 0.78, glass: 0x000000, glassAlpha: 0.32)
    static let blockHover = dynamic(light: 0xFFFFFF, lightAlpha: 0.94, dark: 0x2A364B, darkAlpha: 0.86, glass: 0x000000, glassAlpha: 0.28)
    /// 凹槽：代码底、提问气泡、分段控件底
    static let slot = dynamic(light: 0x1F1F1F, lightAlpha: 0.055, dark: 0xFFFFFF, darkAlpha: 0.09, glass: 0x000000, glassAlpha: 0.20)
    static let slotStrong = dynamic(light: 0x1F1F1F, lightAlpha: 0.095, dark: 0xFFFFFF, darkAlpha: 0.15, glass: 0x000000, glassAlpha: 0.32)
    /// 薄玻璃：玻璃面板里按钮悬停时亮起的底
    static let thinGlass = dynamic(light: 0xFFFFFF, lightAlpha: 0.72, dark: 0xFFFFFF, darkAlpha: 0.13, glass: 0xFFFFFF, glassAlpha: 0.16)
    static let line = dynamic(light: 0x1F1F1F, lightAlpha: 0.09, dark: 0xFFFFFF, darkAlpha: 0.12, glass: 0xFFFFFF, glassAlpha: 0.14)
    /// 实心块的细描边。浮窗里不要，否则左右两侧看着也在发光
    static let edge = dynamic(light: 0x1F1F1F, lightAlpha: 0.09, dark: 0xFFFFFF, darkAlpha: 0.12, glass: 0xFFFFFF, glassAlpha: 0)
    static let highlight = dynamic(light: 0xFFFFFF, lightAlpha: 0.9, dark: 0xFFFFFF, darkAlpha: 0.2, glass: 0xFFFFFF, glassAlpha: 0.50)
    /// 玻璃外壳的染色，保证读字
    static let panelTint = dynamic(light: 0xFCFBF8, lightAlpha: 0.62, dark: 0x161E2C, darkAlpha: 0.62, glass: 0x4A4A4C, glassAlpha: 0.60)
    /// 叠在玻璃上的一层薄纱。系统会把染色拉平（深色压在浅色桌面上时发灰、和内容块不是一个色调），只能自己补
    static let panelVeil = dynamic(light: 0xFCFBF8, lightAlpha: 0.36, dark: 0x161E2C, darkAlpha: 0.60, glass: 0x4A4A4C, glassAlpha: 0.62)
    /// 「降低透明度」时的实色外壳
    static let panelSolid = dynamic(light: 0xFCFBF8, dark: 0x1C2434, glass: 0x5A5A5C)
    static let shadow = dynamic(light: 0x28200F, lightAlpha: 0.20, dark: 0x000000, darkAlpha: 0.50, glass: 0x000000, glassAlpha: 0.30)

    // MARK: 浮窗（控制中心那种灰玻璃）
    /// 浮窗外壳的玻璃。那一点点染色看不出来，但不能去掉：完全不染色的 `.clear` 玻璃不会登记可点区域，
    /// 面板大部分地方会点穿到后面的窗口。改这里之后跑一遍 `panel-hitscan` 自检
    static let shellGlass = Glass.clear.tint(Color(white: 0.5).opacity(0.05))
    /// 压在全透玻璃上的中性灰。白桌面上要压得住白字，黑桌面上又要亮起来，所以用灰而不是黑
    static let shellVeil = Color(nsColor: NSColor(hex: 0x606062, alpha: 0.54))
    /// 外壳边缘的光，全场最亮；里面的块和按钮用 `highlight`，弱一档。画法见 `RimLight`
    static let shellRim = Color.white.opacity(0.92)
    /// 开着的开关：浮窗里是白底蓝图标，其他地方是薄玻璃加强调色
    static let onFill = dynamic(light: 0xFFFFFF, lightAlpha: 0.72, dark: 0xFFFFFF, darkAlpha: 0.13, glass: 0xFFFFFF, glassAlpha: 0.96)
    static let onText = dynamic(light: 0x2F6FED, dark: 0x73ADFF, glass: 0x1F66E5)

    // MARK: 圆角
    static let radiusPanel: CGFloat = 26
    static let radiusBlock: CGFloat = 14
    static let radiusControl: CGFloat = 10
    static let radiusSmall: CGFloat = 7

    // MARK: 字体
    static func body(_ size: Double = 13.5) -> Font { .system(size: size) }
    static let label = Font.system(size: 12.5, weight: .medium)
    static let caption = Font.system(size: 11.5)
    static let shortcut = Font.system(size: 10.5, weight: .medium, design: .rounded)
    static func mono(_ size: Double = 12) -> Font { .system(size: size, design: .monospaced) }

    /// 浮窗的外观。系统当它是深色；取色时靠名字认出来，换用 `glass` 那一档，主窗口不受影响
    static let glassAppearance = NSAppearance(named: .vibrantDark)

    /// 不写 `glass` 就和深色一样
    static func dynamic(light: UInt32, lightAlpha: Double = 1, dark: UInt32, darkAlpha: Double = 1,
                        glass: UInt32? = nil, glassAlpha: Double = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            if let glass, appearance.name == .vibrantDark { return NSColor(hex: glass, alpha: glassAlpha) }
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return isDark ? NSColor(hex: dark, alpha: darkAlpha) : NSColor(hex: light, alpha: lightAlpha)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

/// 主题设置 → 主窗口外观。nil = 跟随系统。浮窗固定用 `Theme.glassAppearance`
enum AppTheme: String, CaseIterable {
    case system, light, dark

    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}
