import SwiftUI

/// 选中块、滑块用的一小块玻璃：薄玻璃 + 上下沿的细亮边 + 往右下落的影子
struct LensGlass<S: InsettableShape>: View {
    var shape: S
    /// 选中时边上带一点蓝（底图、主题这类图片式的选项）
    var ring = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // 深色下玻璃太亮会把上面的字冲淡，压低一半，靠亮边显出形状
        shape.fill(Motion.isTransparencyReduced ? Theme.panelSolid : Theme.thinGlass.opacity(scheme == .dark ? 0.5 : 1))
            .overlay {
                shape.fill(LinearGradient(stops: [
                    .init(color: Theme.highlight.opacity(0.34), location: 0),
                    .init(color: Theme.highlight.opacity(0), location: 0.45),
                    .init(color: Theme.highlight.opacity(0.16), location: 1)
                ], startPoint: .top, endPoint: .bottom))
            }
            .overlay {
                shape.strokeBorder(LinearGradient(stops: [
                    .init(color: Theme.highlight, location: 0),
                    .init(color: Theme.highlight.opacity(0.15), location: 0.5),
                    .init(color: Theme.highlight.opacity(0.7), location: 1)
                ], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .overlay { shape.strokeBorder(ring ? Theme.accent : Theme.line, lineWidth: ring ? 1.5 : 0.5) }
            .compositingGroup()
            .shadow(color: Theme.shadow.opacity(0.45), radius: 5, x: 1, y: 2.5)
    }
}

extension View {
    /// 侧栏、提示、确认框的玻璃底。离屏出图时系统玻璃画不出来，换成实色。
    @ViewBuilder
    func panelGlass<S: Shape>(in shape: S) -> some View {
        if DemoHarness.isSnapshotting {
            background(Theme.panelSolid.opacity(0.7), in: shape).overlay(shape.stroke(Theme.line, lineWidth: 0.5))
        } else {
            floatingGlass(in: shape)
        }
    }
}

/// 会流动的选中块。四条边各用一根弹簧：朝着目标的那条先到，后面那条跟上，所以移动时自然拉长、到位后收回。
/// 半路换目标也接得上，不会跳。
struct SlidingLens<ID: Hashable, Block: View>: View {
    var id: ID?
    /// 当前选中项在容器里的位置；还没量到时为 nil
    var rect: CGRect?
    @ViewBuilder var block: Block

    @State private var leading: CGFloat = 0
    @State private var trailing: CGFloat = 0
    @State private var top: CGFloat = 0
    @State private var bottom: CGFloat = 0
    @State private var placed = false
    /// 每条边这一次用的弹簧；nil = 直接到位
    @State private var springs = Springs()
    @State private var settling: Task<Void, Never>?

    private struct Springs {
        var leading: Animation?
        var trailing: Animation?
        var top: Animation?
        var bottom: Animation?
    }

    private struct Target: Equatable {
        var id: ID?
        var rect: CGRect?
    }

    var body: some View {
        GeometryReader { g in
            if placed {
                block
                    .visualEffect { content, proxy in
                        // 拉得越长，另一个方向收得越窄一点点，像一团水
                        content.scaleEffect(squash(proxy.size))
                    }
                    // 四条边必须各自挂动画：写成几个 withAnimation 会被并成同一根弹簧，就拉不长了
                    .modifier(LensEdge(edge: .leading, inset: leading)).animation(springs.leading, value: leading)
                    .modifier(LensEdge(edge: .top, inset: top)).animation(springs.top, value: top)
                    .modifier(LensEdge(edge: .trailing, inset: g.size.width - trailing)).animation(springs.trailing, value: trailing)
                    .modifier(LensEdge(edge: .bottom, inset: g.size.height - bottom)).animation(springs.bottom, value: bottom)
            }
        }
        .onAppear { snap(rect) }
        .onChange(of: Target(id: id, rect: rect)) { old, new in
            guard let to = new.rect else { return }
            if !placed || old.id == new.id || old.rect == nil { snap(to) } else { flow(from: old.rect ?? to, to: to) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private nonisolated func squash(_ size: CGSize) -> CGSize {
        guard let rect, rect.width > 0, rect.height > 0 else { return CGSize(width: 1, height: 1) }
        let tall = max(0, size.height / rect.height - 1), wide = max(0, size.width / rect.width - 1)
        return CGSize(width: 1 - min(0.05, tall * 0.045), height: 1 - min(0.14, wide * 0.12))
    }

    private func snap(_ r: CGRect?) {
        guard let r else { return }
        settling?.cancel()
        springs = Springs()
        (leading, trailing, top, bottom) = (r.minX, r.maxX, r.minY, r.maxY)
        placed = true
    }

    private func flow(from a: CGRect, to b: CGRect) {
        let lead = Motion.resolve(Motion.slideLead), tail = Motion.resolve(Motion.slideTail)
        springs = Springs(leading: b.minX < a.minX ? lead : tail, trailing: b.maxX >= a.maxX ? lead : tail,
                          top: b.minY < a.minY ? lead : tail, bottom: b.maxY >= a.maxY ? lead : tail)
        (leading, trailing, top, bottom) = (b.minX, b.maxX, b.minY, b.maxY)
        // 停稳后摘掉弹簧，否则改窗口大小时选中块会慢半拍
        settling?.cancel()
        settling = Task {
            try? await Task.sleep(for: .seconds(0.8))
            if !Task.isCancelled { springs = Springs() }
        }
    }
}

/// 选中块的一条边
private struct LensEdge: ViewModifier, Animatable {
    let edge: Edge.Set
    var inset: CGFloat
    nonisolated var animatableData: CGFloat { get { inset } set { inset = newValue } }
    func body(content: Content) -> some View { content.padding(edge, inset) }
}

/// 量出每一项在容器里的位置，配合 `SlidingLens` 用
struct SlotFrames<ID: Hashable>: ViewModifier {
    var id: ID
    var space: String
    @Binding var frames: [ID: CGRect]

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { frames[id] = $0 }
    }
}

/// 一笔画出来的勾：圆先填上，勾再从左到右画
struct DrawnCheck: View {
    var done: Bool
    var size: CGFloat = 20
    @State private var drawn: CGFloat

    init(done: Bool, size: CGFloat = 20) {
        self.done = done
        self.size = size
        _drawn = State(initialValue: done ? 1 : 0)
    }

    var body: some View {
        ZStack {
            Circle().strokeBorder(Theme.textMuted.opacity(0.55), lineWidth: 1.5).opacity(done ? 0 : 1)
            Circle().fill(Theme.good).scaleEffect(done || Motion.isReduced ? 1 : 0.5).opacity(done ? 1 : 0)
            CheckShape().trim(from: 0, to: drawn)
                .stroke(Theme.checkInk, style: StrokeStyle(lineWidth: size * 0.105, lineCap: .round, lineJoin: .round))
                .padding(size * 0.28)
        }
        .frame(width: size, height: size)
        .animation(Motion.resolve(Motion.release), value: done)
        .onChange(of: done) { _, now in
            if now { withAnimation(Motion.resolve(Motion.drawCheck)) { drawn = 1 } } else { drawn = 0 }
        }
        .accessibilityLabel(done ? "已完成" : "未完成")
    }
}

struct CheckShape: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.minX + r.width * 0.04, y: r.minY + r.height * 0.56))
            p.addLine(to: CGPoint(x: r.minX + r.width * 0.36, y: r.minY + r.height * 0.86))
            p.addLine(to: CGPoint(x: r.minX + r.width * 0.96, y: r.minY + r.height * 0.16))
        }
    }
}

extension Theme {
    /// 蓝色小字、小图标：比 `accent` 深（深色下更亮）一点，压在凹槽和选中块上也有 4.5:1
    static let accentInk = dynamic(light: 0x235DD6, dark: 0x8DBCFF)
    /// 绿色小字，同上
    static let goodInk = dynamic(light: 0x19702F, dark: 0x6BD689)
    /// 画在绿底上的勾：浅色下白，深色下底更亮、换成近黑
    static let checkInk = dynamic(light: 0xFFFFFF, dark: 0x10261A)
    /// 开关滑块、滑杆旋钮
    static let knob = dynamic(light: 0xFFFFFF, dark: 0xF2F5FA)
    /// 小示意图里「别的窗口」的实底
    static let sketch = dynamic(light: 0xFFFFFF, lightAlpha: 0.92, dark: 0x2E3A50)
}
