import SwiftUI

// MARK: - 按钮

/// 玻璃面板里的图标按钮：平时只有图标，悬停浮出薄玻璃，按下缩一点。
struct GlassIconButton: View {
    var symbol: String
    var help: String
    var isOn: Bool = false
    var size: CGFloat = 28
    var symbolSize: CGFloat = 13
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: symbolSize, weight: .medium))
                .contentTransition(.symbolEffect(.replace.downUp))
                .foregroundStyle(isOn ? Theme.accent : Theme.textSecondary)
                .frame(width: size, height: size)
        }
        .buttonStyle(ThinGlassButtonStyle(isOn: isOn, shape: .circle))
        .help(help)
        .accessibilityLabel(help)
    }
}

/// 胶囊按钮：快捷指令、次要操作
struct GlassPillButton: View {
    var title: String
    var symbol: String?
    var shortcut: String?
    var isOn: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 11.5, weight: .medium)) }
                Text(title).font(Theme.label)
                if let shortcut {
                    Text(shortcut).font(Theme.shortcut).foregroundStyle(Theme.textMuted)
                }
            }
            .foregroundStyle(isOn ? Theme.accent : Theme.text)
            .padding(.horizontal, 11)
            .frame(height: 27)
        }
        .buttonStyle(ThinGlassButtonStyle(isOn: isOn, shape: .capsule, restingFill: true))
    }
}

/// 实色主按钮：一个界面最多一个
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(Theme.accentFill, in: .capsule)
            .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
            .brightness(configuration.isPressed ? -0.06 : 0)
            .scaleEffect(configuration.isPressed && !Motion.isReduced ? 0.96 : 1)
            .opacity(isEnabled ? 1 : 0.45)
            .animation(configuration.isPressed ? Motion.press : Motion.resolve(Motion.release), value: configuration.isPressed)
    }
}

struct ThinGlassButtonStyle: ButtonStyle {
    enum Kind { case circle, capsule, rounded(CGFloat) }

    var isOn: Bool = false
    var shape: Kind = .capsule
    /// 平时就有一层很淡的底（胶囊按钮），否则只在悬停时出现
    var restingFill: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        ThinGlassBody(configuration: configuration, isOn: isOn, kind: shape, restingFill: restingFill)
    }

    private struct ThinGlassBody: View {
        let configuration: Configuration
        let isOn: Bool
        let kind: Kind
        let restingFill: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        private var shape: AnyShape {
            switch kind {
            case .circle: AnyShape(Circle())
            case .capsule: AnyShape(Capsule())
            case .rounded(let r): AnyShape(RoundedRectangle(cornerRadius: r, style: .continuous))
            }
        }

        private var lit: Bool { (hovering || configuration.isPressed || isOn) && isEnabled }

        var body: some View {
            configuration.label
                .background {
                    ZStack {
                        if restingFill { shape.fill(Theme.slot) }
                        shape.fill(Theme.thinGlass)
                            .overlay(shape.stroke(Theme.highlight, lineWidth: 0.5))
                            .shadow(color: Theme.shadow.opacity(0.35), radius: 3, x: 0.5, y: 1.5)
                            .opacity(lit ? 1 : 0)
                    }
                }
                .contentShape(shape)
                .scaleEffect(configuration.isPressed && !Motion.isReduced ? 0.96 : 1)
                .opacity(isEnabled ? 1 : 0.4)
                .animation(configuration.isPressed ? Motion.press : Motion.resolve(Motion.release), value: configuration.isPressed)
                .animation(lit ? Motion.hoverIn : Motion.hoverOut, value: lit)
                .onHover { hovering = $0 }
        }
    }
}

// MARK: - 面

extension View {
    /// 磨砂实心内容块
    func contentBlock(radius: CGFloat = Theme.radiusBlock) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background {
            shape.fill(Theme.block)
                .overlay(shape.strokeBorder(Theme.line, lineWidth: 0.5))
                .overlay(alignment: .top) {
                    shape.strokeBorder(
                        LinearGradient(colors: [Theme.highlight, .clear], startPoint: .top, endPoint: .center),
                        lineWidth: 0.75
                    )
                }
        }
    }

    /// 浮在面板之上的系统玻璃（菜单、弹出层、浮动按钮）。「降低透明度」时退回实色。
    @ViewBuilder
    func floatingGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        if Motion.isTransparencyReduced {
            background(Theme.panelSolid, in: shape)
                .overlay(shape.stroke(Theme.line, lineWidth: 0.5))
                .shadow(color: Theme.shadow, radius: 14, y: 6)
        } else {
            glassEffect(interactive ? .regular.tint(Theme.panelTint).interactive() : .regular.tint(Theme.panelTint), in: shape)
        }
    }
}

/// 键帽
struct KeyCap: View {
    var text: String
    var body: some View {
        Text(text)
            .font(Theme.shortcut)
            .foregroundStyle(Theme.textMuted)
            .fixedSize()
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 17)
            .background(Theme.slot, in: .rect(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.line, lineWidth: 0.5))
    }
}
