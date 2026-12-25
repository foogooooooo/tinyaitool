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
                .foregroundStyle(isOn ? Theme.onText : Theme.textSecondary)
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
            .foregroundStyle(isOn ? Theme.onText : Theme.text)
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
            .overlay(RimLight(shape: Capsule(), color: .white.opacity(0.5)))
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

        private var radius: CGFloat? { if case .rounded(let r) = kind { r } else { nil } }

        private var lit: Bool { (hovering || configuration.isPressed || isOn) && isEnabled }

        var body: some View {
            configuration.label
                .background {
                    ZStack {
                        if restingFill { shape.fill(Theme.slot) }
                        shape.fill(isOn ? Theme.onFill : Theme.thinGlass)
                            .overlay(RimLight(shape: shape, radius: radius))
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

// MARK: - 光

/// 全局唯一的边缘光：上沿往右绕过右上角，下沿往左绕过左下角；左右两侧和另外两个角不亮。
/// 玻璃、内容块、按钮、选中块都用它，不要另写高光描边。
struct RimLight<S: Shape>: View {
    var shape: S
    /// 圆角；nil = 胶囊或圆
    var radius: CGFloat?
    var color: Color = Theme.highlight
    var lineWidth: CGFloat = 1

    var body: some View {
        GeometryReader { g in
            let r = min(radius ?? .infinity, min(g.size.width, g.size.height) / 2)
            // 光从暗的那个角之后开始，慢慢亮起来
            let dark = min(0.4, r * 0.7 / max(1, g.size.width))
            let lit = min(0.8, dark + 70 / max(1, g.size.width))
            // 描两倍宽再裁掉外面一半，等于只往里描
            shape.stroke(color, lineWidth: lineWidth * 2)
                .clipShape(shape)
                .mask {
                    VStack(spacing: 0) {
                        edge(dark, lit).frame(height: r)
                        Spacer(minLength: 0)
                        edge(dark, lit).frame(height: r).rotationEffect(.degrees(180))
                    }
                }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 上沿那一条的蒙版；下沿转半圈就是
    private func edge(_ dark: CGFloat, _ lit: CGFloat) -> some View {
        LinearGradient(stops: [.init(color: .clear, location: dark), .init(color: .black, location: lit)], startPoint: .leading, endPoint: .trailing)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.35), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
    }
}

// MARK: - 面

extension View {
    /// 磨砂实心内容块
    func contentBlock(radius: CGFloat = Theme.radiusBlock) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background {
            shape.fill(Theme.block)
                .overlay(shape.strokeBorder(Theme.edge, lineWidth: 0.5))
                .overlay(RimLight(shape: shape, radius: radius))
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
            // 玻璃垫在后面，不把内容包进去：系统会把玻璃里的内容标成 vibrantDark，
            // 主窗口的深色就会错取浮窗那一档颜色（见 `Theme.glassAppearance`）。跟手的玻璃必须包住，只在浮窗里用
            Group {
                if interactive {
                    background(Theme.panelVeil, in: shape).glassEffect(.regular.tint(Theme.panelTint).interactive(), in: shape)
                } else {
                    background {
                        ZStack {
                            Color.clear.glassEffect(.regular.tint(Theme.panelTint), in: shape)
                            shape.fill(Theme.panelVeil)
                        }
                    }
                }
            }
                .overlay(RimLight(shape: shape, radius: (shape as? RoundedRectangle)?.cornerSize.width))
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

// MARK: - 滚动条

extension View {
    /// 插着鼠标时系统会换成又粗又带底槽、还占一列位置的滚动条，在玻璃上很扎眼。
    /// 这里自己画一条悬浮的细条，滚动时才出现。用户在系统设置里明确选了「始终显示」就用系统的。
    /// `fadesEdges`：藏着内容的那一头渐隐；`topInset`：上面被标题盖住的高度，滑块从它下面开始
    func slimScroller(fadesEdges: Bool = false, topInset: CGFloat = 0) -> some View {
        modifier(SlimScroller(fadesEdges: fadesEdges, topInset: topInset))
    }
}

/// 上下边缘渐隐：藏着内容的那一头才淡，刚开始滚时慢慢出现
struct EdgeFade: View {
    var above: CGFloat
    var below: CGFloat
    static let height: CGFloat = 18

    var body: some View {
        VStack(spacing: 0) {
            edge(above, .top)
            Color.black
            edge(below, .bottom)
        }
    }

    private func edge(_ hidden: CGFloat, _ side: UnitPoint) -> some View {
        LinearGradient(colors: [.black.opacity(1 - min(1, hidden / Self.height)), .black],
                       startPoint: side, endPoint: side == .top ? .bottom : .top)
            .frame(height: Self.height)
    }
}

struct SlimScrollerMetrics: Equatable {
    var offset: CGFloat = 0
    var content: CGFloat = 0
    var container: CGFloat = 0
    /// 滑轨上面让开多少
    var topInset: CGFloat = 0

    static let inset: CGFloat = 4
    static let minThumb: CGFloat = 26

    /// 滑块的上沿和长度；内容放得下时没有滑块。拉过头时滑块压短，和系统一样
    var thumb: (y: CGFloat, height: CGFloat)? {
        guard container > 40, content > container + 1 else { return nil }
        let track = container - topInset - Self.inset * 2
        let full = max(Self.minThumb, track * container / content)
        let range = content - container
        let over = max(0, -offset) + max(0, offset - range)
        let height = max(8, full - over)
        let y = (track - height) * min(1, max(0, offset / range))
        return (topInset + Self.inset + y, height)
    }
}

/// 刚才有没有人在滚：触控板、滚轮、惯性都算。
/// 滚动阶段分不清「人在滚」和「跟着回答自动往下走」，只能直接看事件
@MainActor enum ScrollWheel {
    private(set) static var last = Date.distantPast
    private static var monitor: Any?
    static var isActive: Bool { Date().timeIntervalSince(last) < 0.25 }
    /// 滚轮停了以后，系统的平滑滚动还会走一小段
    static var isRecent: Bool { Date().timeIntervalSince(last) < 0.6 }

    static func watch() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            last = Date()
            return event
        }
    }
}

private struct SlimScroller: ViewModifier {
    /// 每帧都在变，只让滑块自己重画，不牵动列表
    @MainActor @Observable final class State {
        var metrics = SlimScrollerMetrics()
        var isShown = false
        @ObservationIgnored var hide: Task<Void, Never>?

        func moved(_ new: SlimScrollerMetrics, byUser: Bool) {
            let moved = new.offset != metrics.offset
            metrics = new
            guard byUser, moved else { return }
            isShown = true
            hide?.cancel()
            hide = Task { [weak self] in
                try? await Task.sleep(for: .seconds(0.8))
                if !Task.isCancelled { self?.isShown = false }
            }
        }
    }

    let fadesEdges: Bool
    let topInset: CGFloat
    private let usesSystem = UserDefaults.standard.string(forKey: "AppleShowScrollBars") == "Always"
    @SwiftUI.State private var state = State()

    func body(content: Content) -> some View {
        content
            .scrollIndicators(usesSystem ? .visible : .never)
            .onAppear { ScrollWheel.watch() }
            .onScrollGeometryChange(for: SlimScrollerMetrics.self) {
                SlimScrollerMetrics(offset: $0.contentOffset.y + $0.contentInsets.top,
                                    content: $0.contentSize.height + $0.contentInsets.top + $0.contentInsets.bottom,
                                    container: $0.containerSize.height,
                                    topInset: topInset)
            } action: { _, new in
                state.moved(new, byUser: ScrollWheel.isActive)
            }
            .mask { Fade(state: state, isOn: fadesEdges) }
            .overlay(alignment: .topTrailing) { if !usesSystem { Thumb(state: state) } }
    }

    private struct Fade: View {
        let state: State
        let isOn: Bool
        var body: some View {
            if isOn {
                EdgeFade(above: max(0, state.metrics.offset),
                         below: max(0, state.metrics.content - state.metrics.offset - state.metrics.container))
            } else {
                Color.black
            }
        }
    }

    private struct Thumb: View {
        let state: State
        var body: some View {
            if let t = state.metrics.thumb {
                Capsule()
                    .fill(Theme.textMuted.opacity(0.55))
                    .frame(width: 4, height: t.height)
                    .offset(x: -2, y: t.y)
                    .opacity(state.isShown ? 1 : 0)
                    .animation(state.isShown ? Motion.hoverIn : .easeOut(duration: 0.3), value: state.isShown)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}
