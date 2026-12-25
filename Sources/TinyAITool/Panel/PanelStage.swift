import SwiftUI

/// 浮窗的根视图。舞台是一块和屏幕一样大的透明画布，面板、液滴、弹出层、飞行中的截图都画在里面。
/// 透明的地方鼠标直接穿过去。
struct PanelStage: View {
    let panel: PanelContext

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ZStack(alignment: .topLeading) {
                ShellShadow(motion: panel.motion)
                ShellGlass(motion: panel.motion)
            }
            .modifier(BelowMenuBar(motion: panel.motion))
            ShellContent(motion: panel.motion) { PanelContent() }
            PopoverLayer()
            FlightLayer()
            ZoomLayer()
        }
        .coordinateSpace(.named(PanelUI.stageSpace))
        .ignoresSafeArea()
        .environment(panel)
        .tint(Theme.accent)
    }
}

// MARK: - 外壳

/// 水是从菜单栏下沿渗出来的：菜单栏以内一点都不画，图标始终原样露着
private struct BelowMenuBar: ViewModifier {
    let motion: PanelMotion

    func body(content: Content) -> some View {
        content.mask { Rectangle().padding(.top, motion.shell.barBottom ?? 0) }
    }
}

/// 玻璃外壳 + 挂在菜单栏下沿的那一点水。两块靠近时系统玻璃自己拉出液桥。
private struct ShellGlass: View {
    let motion: PanelMotion

    var body: some View {
        let s = motion.shell
        if Motion.isTransparencyReduced {
            RoundedRectangle(cornerRadius: s.radius, style: .continuous)
                .fill(Theme.panelSolid)
                .strokeBorder(Theme.line, lineWidth: 1)
                .placed(s.rect)
                .opacity(s.alpha)
        } else {
            GlassEffectContainer(spacing: 22) {
                ZStack(alignment: .topLeading) {
                    if let lip = s.lip {
                        Color.clear
                            .frame(width: lip.width, height: lip.height)
                            .glassEffect(.clear, in: .capsule)
                            .offset(x: lip.minX, y: lip.minY)
                    }
                    Color.clear
                        .frame(width: s.rect.width, height: s.rect.height)
                        .glassEffect(.clear, in: .rect(cornerRadius: s.radius, style: .continuous))
                        .offset(x: s.rect.minX, y: s.rect.minY)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .opacity(s.alpha)
            // 水滴时全透，透着身后的颜色，液桥的弧线里也不会露出一块灰；撑开的过程中灰才浮出来。铺满到边，压住系统玻璃自带的一圈亮边
            RoundedRectangle(cornerRadius: s.radius, style: .continuous)
                .fill(Theme.shellVeil)
                .placed(s.rect)
                .opacity(s.alpha * s.spread)
            ShellRim(radius: s.radius)
                .placed(s.rect)
                .opacity(s.alpha * s.spread)
        }
    }
}

/// 边缘的光：上沿往右绕过右上角，下沿往左绕过左下角；左右两侧和另外两个角不亮
private struct ShellRim: View {
    let radius: CGFloat

    var body: some View {
        GeometryReader { g in
            let band = min(radius, g.size.height / 2)
            // 光从暗的那个角之后开始，慢慢亮起来
            let dark = min(0.4, radius * 0.7 / max(1, g.size.width))
            let lit = min(0.8, dark + 70 / max(1, g.size.width))
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Theme.shellRim, lineWidth: 1.5)
                .mask {
                    VStack(spacing: 0) {
                        edge(dark, lit).frame(height: band)
                        Spacer(minLength: 0)
                        edge(dark, lit).frame(height: band).rotationEffect(.degrees(180))
                    }
                }
        }
        .allowsHitTesting(false)
    }

    /// 上沿那一条的蒙版；下沿转半圈就是
    private func edge(_ dark: CGFloat, _ lit: CGFloat) -> some View {
        LinearGradient(stops: [.init(color: .clear, location: dark), .init(color: .black, location: lit)], startPoint: .leading, endPoint: .trailing)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.35), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
    }
}

/// 只画在外壳外面的投影。系统玻璃自带的投影太浅，压不住杂乱的桌面；
/// 但投影不能垫在玻璃底下，否则玻璃会发灰。
private struct ShellShadow: NSViewRepresentable {
    let motion: PanelMotion

    func makeNSView(context: Context) -> ShadowView { ShadowView() }

    func updateNSView(_ view: ShadowView, context: Context) {
        let s = motion.shell
        view.update(rect: s.rect, radius: s.radius, alpha: s.alpha)
    }

    final class ShadowView: NSView {
        private let halo = CALayer()
        private let hole = CAShapeLayer()

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            halo.shadowOpacity = 1
            halo.shadowRadius = 26
            halo.shadowOffset = CGSize(width: 2, height: 14)
            hole.fillRule = .evenOdd
            halo.mask = hole
            layer?.addSublayer(halo)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func update(rect: CGRect, radius: CGFloat, alpha: Double) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            guard rect.width > 4, rect.height > 4 else {
                halo.isHidden = true
                return
            }
            halo.isHidden = false
            halo.frame = bounds
            let body = Path(roundedRect: rect, cornerRadius: radius, style: .continuous).cgPath
            halo.shadowPath = body
            effectiveAppearance.performAsCurrentDrawingAppearance {
                halo.shadowColor = NSColor(Theme.shadow).cgColor
            }
            // 小水滴时投影要淡，不然像一团墨
            halo.opacity = Float(alpha * min(1, max(0.25, (rect.width - 40) / 240)))
            let outside = CGMutablePath()
            outside.addRect(rect.insetBy(dx: -90, dy: -90))
            outside.addPath(body)
            hole.frame = bounds
            hole.path = outside
        }
    }
}

/// 内容层：布局固定在终点位置，用外壳形状做遮罩露出来。
private struct ShellContent<Content: View>: View {
    let motion: PanelMotion
    @ViewBuilder var content: Content

    var body: some View {
        let s = motion.shell
        content
            .frame(width: max(1, s.content.width), height: max(1, s.content.height), alignment: .top)
            .offset(x: s.content.minX, y: s.content.minY)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .mask(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: s.radius, style: .continuous)
                    .frame(width: s.rect.width, height: s.rect.height)
                    .offset(x: s.rect.minX, y: s.rect.minY)
            }
            .opacity(s.alpha)
            .allowsHitTesting(motion.phase == .open)
    }
}

private extension View {
    func placed(_ rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
    }
}

/// 面板里每一块按次序出场：淡入 + 8pt 上移 + 一点失焦。收起时反着走。
private struct RevealModifier: ViewModifier {
    @Environment(PanelContext.self) private var panel
    let index: Int

    func body(content: Content) -> some View {
        let p = panel.motion.shell.reveal(index)
        content
            .opacity(p)
            .blur(radius: Motion.isReduced ? 0 : (1 - p) * 5)
            .offset(y: Motion.isReduced ? 0 : (1 - p) * Motion.contentOffset)
    }
}

extension View {
    func reveal(_ index: Int) -> some View { modifier(RevealModifier(index: index)) }

    /// 把自己在舞台里的位置报给界面状态，弹出层和飞行动画用
    func anchor(_ id: PanelUI.Anchor) -> some View { modifier(AnchorModifier(id: id)) }
}

private struct AnchorModifier: ViewModifier {
    @Environment(PanelContext.self) private var panel
    let id: PanelUI.Anchor

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PanelUI.stageSpace)) } action: {
            panel.ui.anchors[id] = $0
        }
    }
}

// MARK: - 面板内容

private struct PanelContent: View {
    @Environment(PanelContext.self) private var panel

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader().reveal(0)
            MessagesView().reveal(1)
            VStack(spacing: 9) {
                if panel.session.messages.isEmpty { CommandChips().reveal(2) }
                Composer().reveal(3)
            }
            .padding(.horizontal, 12)
            .padding(.top, panel.session.messages.isEmpty ? 2 : 8)
            .padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panel.ui.footerHeight = $0 }
        }
        .frame(width: panel.ui.width)
        .overlay(alignment: .top) { ToastView().padding(.top, PanelUI.headerHeight - 2) }
        .overlay { ResizeHandles() }
        .overlay { DropHint() }
    }
}

private struct ToastView: View {
    @Environment(PanelContext.self) private var panel

    var body: some View {
        ZStack {
            if let text = panel.ui.toast ?? panel.session.notice {
                HStack(spacing: 10) {
                    Text(text).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                    if let undo = panel.ui.toastUndo {
                        Button("撤销") {
                            undo()
                            panel.ui.dismissToast()
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.accent)
                    }
                }
                    .font(Theme.label)
                    .padding(.horizontal, 13)
                    .frame(height: 30)
                    .frame(maxWidth: 320)
                    .fixedSize()
                    .background(Theme.panelSolid.opacity(0.55), in: Capsule())
                    .floatingGlass(in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.75))
                    .shadow(color: Theme.shadow, radius: 10, y: 4)
                    .transition(Motion.isReduced ? .opacity : .offset(y: -10).combined(with: .scale(scale: 0.9)).combined(with: .opacity))
                    .id(text)
            }
        }
        .animation(Motion.resolve(Motion.popIn), value: panel.session.notice)
        .allowsHitTesting(panel.ui.toastUndo != nil)
    }
}

/// 拖图片进来时的提示
private struct DropHint: View {
    @Environment(PanelContext.self) private var panel

    var body: some View {
        let on = panel.ui.isDropTarget
        RoundedRectangle(cornerRadius: Theme.radiusPanel - 6, style: .continuous)
            .fill(Theme.panelSolid.opacity(0.86))
            .fill(Theme.accent.opacity(0.10))
            .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            .overlay {
                Label("松手放进来", systemImage: "photo.badge.plus")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
            .padding(6)
            .opacity(on ? 1 : 0)
            .scaleEffect(on || Motion.isReduced ? 1 : 0.98)
            .animation(on ? Motion.hoverIn : Motion.hoverOut, value: on)
            .allowsHitTesting(false)
    }
}

/// 左右两边和下面两个角：拖动改宽度
private struct ResizeHandles: View {
    @Environment(PanelContext.self) private var panel

    var body: some View {
        ZStack {
            handle(.leading, width: 7).frame(maxWidth: .infinity, alignment: .leading)
            handle(.trailing, width: 7).frame(maxWidth: .infinity, alignment: .trailing)
            handle(.leading, width: 18).frame(height: 18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            handle(.trailing, width: 18).frame(height: 18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
    }

    private func handle(_ edge: HorizontalEdge, width: CGFloat) -> some View {
        Color.clear
            .contentShape(.rect)
            .frame(width: width)
            .padding(.vertical, width > 10 ? 0 : 24)
            .pointerStyle(.frameResize(position: edge == .leading ? .leading : .trailing))
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(PanelUI.stageSpace))
                    .onChanged { panel.actions.resizeWidth(edge, $0.translation.width) }
                    .onEnded { _ in panel.actions.resizeEnded() }
            )
            .accessibilityHidden(true)
    }
}

// MARK: - 截图飞入

private struct FlightLayer: View {
    @Environment(PanelContext.self) private var panel

    var body: some View {
        ForEach(panel.ui.flights) { flight in
            FlightView(flight: flight)
        }
        .allowsHitTesting(false)
    }
}

private struct FlightView: View {
    @Environment(PanelContext.self) private var panel
    let flight: ImageFlight
    @State private var progress = 0.0
    @State private var started = false

    var body: some View {
        let target = panel.ui.attachmentFrames[flight.id]
        Image(decorative: flight.image, scale: 2)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .modifier(FlightEffect(progress: progress, from: flight.from, to: target ?? flight.from))
            .onChange(of: target != nil, initial: true) { _, ready in
                guard ready, !started else { return }
                started = true
                withAnimation(.timingCurve(0.5, 0, 0.12, 1, duration: Motion.flight)) { progress = 1 } completion: {
                    panel.ui.landed(flight.id)
                }
            }
    }
}

/// 沿一条向上拱的弧线缩小过去，圆角和投影跟着变
private struct FlightEffect: ViewModifier, Animatable {
    var progress: Double
    var from: CGRect
    var to: CGRect
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let t = progress
        let w = from.width + (to.width - from.width) * t
        let h = from.height + (to.height - from.height) * t
        let distance = hypot(to.midX - from.midX, to.midY - from.midY)
        let lift = sin(t * .pi) * min(70, distance * 0.14)
        let x = from.midX + (to.midX - from.midX) * t
        let y = from.midY + (to.midY - from.midY) * t - lift
        let shape = RoundedRectangle(cornerRadius: 2 + (AttachmentTray.radius - 2) * t, style: .continuous)
        content
            .frame(width: max(1, w), height: max(1, h))
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.7), lineWidth: 1))
            .shadow(color: .black.opacity(0.32 * sin(min(1, t + 0.12) * .pi)), radius: 22, y: 12)
            .position(x: x, y: y)
    }
}

// MARK: - 图片原地放大

private struct ZoomLayer: View {
    @Environment(PanelContext.self) private var panel
    @State private var decoded: NSImage?

    var body: some View {
        GeometryReader { g in
            // 外层一直在，两块各自进出：套在同一个 if 里时，里层的过渡不会执行，只剩整体淡入
            ZStack(alignment: .topLeading) {
                if panel.ui.zoomed != nil {
                    Color.black.opacity(0.45)
                        .contentShape(.rect)
                        .onTapGesture { panel.ui.closeZoom() }
                        .transition(.opacity)
                }
                if let z = panel.ui.zoomed {
                    ZoomedImageView(zoomed: z, stage: g.size)
                        .transition(Motion.isReduced ? .opacity : .modifier(
                            active: ZoomEffect(progress: 0, zoomed: z, stage: g.size),
                            identity: ZoomEffect(progress: 1, zoomed: z, stage: g.size)
                        ))
                        // 收回时两块都在退场，不指定层级遮罩会跑到图上面，图先暗一下
                        .zIndex(1)
                }
            }
        }
    }
}

private struct ZoomedImageView: View {
    @Environment(PanelContext.self) private var panel
    let zoomed: ZoomedImage
    let stage: CGSize

    var body: some View {
        if let image = NSImage(data: zoomed.image.data) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .accessibilityLabel("放大的图片，按 Esc 关闭")
                .onTapGesture { panel.ui.closeZoom() }
        }
    }
}

private struct ZoomEffect: ViewModifier, Animatable {
    var progress: Double
    var zoomed: ZoomedImage
    var stage: CGSize
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let iw = CGFloat(zoomed.image.pixelWidth), ih = CGFloat(zoomed.image.pixelHeight)
        // 尽量放大，但一个像素最多占一个点，再大就糊了
        let k = min(stage.width * 0.82 / iw, stage.height * 0.8 / ih, 1)
        let full = CGSize(width: iw * k, height: ih * k)
        let w = zoomed.from.width + (full.width - zoomed.from.width) * progress
        let h = zoomed.from.height + (full.height - zoomed.from.height) * progress
        let x = zoomed.from.midX + (stage.width / 2 - zoomed.from.midX) * progress
        let y = zoomed.from.midY + (stage.height / 2 - zoomed.from.midY) * progress
        content
            .aspectRatio(iw / ih, contentMode: .fill)
            .frame(width: max(1, w), height: max(1, h))
            .clipShape(.rect(cornerRadius: 9 + 3 * progress, style: .continuous))
            .shadow(color: .black.opacity(0.35 * progress), radius: 30, y: 14)
            .position(x: x, y: y)
    }
}
