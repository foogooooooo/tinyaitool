import AppKit
import SwiftUI

/// 颜色、圆角、字体。取值延续「艾宾浩斯」的液态玻璃主题。视图里不要写散落的色值。
enum Theme {
    // MARK: 文字
    static let text = dynamic(light: 0x1F1F1F, dark: 0xEEF2F8)
    static let textSecondary = dynamic(light: 0x4F4F4F, dark: 0xBAC6D9)
    /// 说明小字，保证在底图和玻璃上 ≥ 4.5:1，不要再调浅
    static let textMuted = dynamic(light: 0x595959, dark: 0xA3B0C6)

    // MARK: 意义色
    static let accent = dynamic(light: 0x2F6FED, dark: 0x73ADFF)
    /// 实色主按钮的底；上面放白字
    static let accentFill = dynamic(light: 0x2F6FED, dark: 0x3F7DEB)
    static let good = dynamic(light: 0x1E7F37, dark: 0x52C972)
    static let warning = dynamic(light: 0x8A6100, dark: 0xEAB338)
    static let bad = dynamic(light: 0xC23636, dark: 0xF58A8A)

    // MARK: 面
    /// 磨砂实心内容块（消息、输入框、设置卡片）
    static let block = dynamic(light: 0xFFFFFF, lightAlpha: 0.80, dark: 0x1F293A, darkAlpha: 0.78)
    static let blockHover = dynamic(light: 0xFFFFFF, lightAlpha: 0.94, dark: 0x2A364B, darkAlpha: 0.86)
    /// 凹槽：代码底、提问气泡、分段控件底
    static let slot = dynamic(light: 0x1F1F1F, lightAlpha: 0.055, dark: 0xFFFFFF, darkAlpha: 0.09)
    static let slotStrong = dynamic(light: 0x1F1F1F, lightAlpha: 0.095, dark: 0xFFFFFF, darkAlpha: 0.15)
    /// 薄玻璃：玻璃面板里按钮悬停时亮起的底
    static let thinGlass = dynamic(light: 0xFFFFFF, lightAlpha: 0.72, dark: 0xFFFFFF, darkAlpha: 0.13)
    static let line = dynamic(light: 0x1F1F1F, lightAlpha: 0.09, dark: 0xFFFFFF, darkAlpha: 0.12)
    static let highlight = dynamic(light: 0xFFFFFF, lightAlpha: 0.9, dark: 0xFFFFFF, darkAlpha: 0.2)
    /// 玻璃外壳的染色，保证读字
    static let panelTint = dynamic(light: 0xFCFBF8, lightAlpha: 0.62, dark: 0x161E2C, darkAlpha: 0.62)
    /// 叠在玻璃上的一层薄纱。系统会把染色拉平（深色压在浅色桌面上时发灰、和内容块不是一个色调），只能自己补
    static let panelVeil = dynamic(light: 0xFCFBF8, lightAlpha: 0.36, dark: 0x161E2C, darkAlpha: 0.60)
    /// 「降低透明度」时的实色外壳
    static let panelSolid = dynamic(light: 0xFCFBF8, dark: 0x1C2434)
    static let shadow = dynamic(light: 0x28200F, lightAlpha: 0.20, dark: 0x000000, darkAlpha: 0.50)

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

    static func dynamic(light: UInt32, lightAlpha: Double = 1, dark: UInt32, darkAlpha: Double = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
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

/// 主题设置 → 窗口外观。nil = 跟随系统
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
