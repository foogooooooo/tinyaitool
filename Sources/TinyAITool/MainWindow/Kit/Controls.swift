import SwiftUI

// MARK: - 开关

struct GlassToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: { Color.clear.frame(width: 42, height: 24) }
            .buttonStyle(Track(isOn: configuration.isOn))
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }

    private struct Track: ButtonStyle {
        let isOn: Bool
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            let pressed = configuration.isPressed
            let knob: CGFloat = pressed && !Motion.isReduced ? 28 : 24
            configuration.label
                .background {
                    Capsule().fill(Theme.slotStrong)
                        .overlay(Capsule().fill(Theme.accentFill).opacity(isOn ? 1 : 0))
                        .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))
                }
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Capsule().fill(Theme.knob)
                        .overlay(alignment: .top) {
                            Capsule().strokeBorder(LinearGradient(colors: [Theme.highlight, .clear], startPoint: .top, endPoint: .center), lineWidth: 1)
                        }
                        .shadow(color: Theme.shadow.opacity(0.7), radius: 2, x: 0.5, y: 1)
                        .frame(width: knob, height: 20)
                        .padding(2)
                }
                .contentShape(.capsule)
                .opacity(isEnabled ? 1 : 0.45)
                .animation(Motion.resolve(Motion.toggle), value: isOn)
                .animation(pressed ? Motion.press : Motion.resolve(Motion.release), value: pressed)
        }
    }
}

// MARK: - 分段选择

struct GlassSegmented<T: Hashable>: View {
    struct Item {
        var value: T
        var title: String
        var symbol: String?
        init(_ value: T, _ title: String, symbol: String? = nil) {
            self.value = value
            self.title = title
            self.symbol = symbol
        }
    }

    var label: String
    var items: [Item]
    var selection: T
    var onSelect: (T) -> Void

    @State private var frames: [T: CGRect] = [:]
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.value) { item in
                let on = item.value == selection
                Button { onSelect(item.value) } label: {
                    HStack(spacing: 5) {
                        if let symbol = item.symbol { Image(systemName: symbol).font(.system(size: 11, weight: .medium)) }
                        Text(item.title).font(Theme.label)
                    }
                    .foregroundStyle(on ? Theme.accentInk : Theme.textSecondary)
                    .padding(.horizontal, 12)
                    .frame(height: 24)
                    .contentShape(.capsule)
                }
                .buttonStyle(QuietPressStyle())
                .modifier(SlotFrames(id: item.value, space: "seg", frames: $frames))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .background(alignment: .topLeading) {
            SlidingLens(id: selection, rect: frames[selection]) { LensGlass(shape: Capsule()) }
        }
        .coordinateSpace(.named("seg"))
        .padding(2)
        .background(Theme.slot, in: .capsule)
        .overlay(Capsule().strokeBorder(focused ? Theme.accent : Theme.line, lineWidth: focused ? 1.5 : 0.5))
        .animation(Motion.hoverIn, value: selection)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onMoveCommand { dir in
            guard let i = items.firstIndex(where: { $0.value == selection }) else { return }
            let j = i + (dir == .right ? 1 : dir == .left ? -1 : 0)
            if items.indices.contains(j), i != j { onSelect(items[j].value) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .fixedSize()
    }
}

/// 只在按下时缩一点，不画底；底由外面的选中块负责
struct QuietPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !Motion.isReduced ? 0.96 : 1)
            .animation(configuration.isPressed ? Motion.press : Motion.resolve(Motion.release), value: configuration.isPressed)
    }
}

// MARK: - 滑杆

struct GlassSlider: View {
    var label: String
    var value: Double
    var range: ClosedRange<Double>
    var step: Double
    /// 拖动途中一直回调，`final` 为 true 时是松手
    var onChange: (Double, _ final: Bool) -> Void

    @State private var dragging = false
    @FocusState private var focused: Bool

    private let knob = CGSize(width: 26, height: 20)

    var body: some View {
        GeometryReader { g in
            let span = g.size.width - knob.width
            let x = span * (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.slotStrong).frame(height: 5)
                Capsule().fill(Theme.accentFill).frame(width: x + knob.width / 2, height: 5)
                ForEach(ticks, id: \.self) { t in
                    Circle().fill(Theme.textMuted.opacity(0.5)).frame(width: 2.5, height: 2.5)
                        .offset(x: knob.width / 2 - 1.25 + span * (t - range.lowerBound) / (range.upperBound - range.lowerBound), y: 12)
                }
                Capsule().fill(Theme.knob)
                    .overlay(Capsule().strokeBorder(focused ? Theme.accent : Theme.line, lineWidth: focused ? 1.5 : 0.5))
                    .shadow(color: Theme.shadow.opacity(0.8), radius: 2.5, x: 0.5, y: 1.5)
                    .frame(width: knob.width, height: knob.height)
                    .scaleEffect(dragging && !Motion.isReduced ? 1.1 : 1)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    if !dragging { withAnimation(Motion.press) { dragging = true } }
                    set(from: d.location.x, span: span, final: false)
                }
                .onEnded { d in
                    withAnimation(Motion.resolve(Motion.release)) { dragging = false }
                    set(from: d.location.x, span: span, final: true)
                })
        }
        .frame(height: 28)
        .animation(Motion.resolve(Motion.toggle), value: value)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onMoveCommand { dir in
            if dir == .left || dir == .right { nudge(dir == .right ? step : -step) }
        }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { value }, set: { onChange($0, true) }), in: range, step: step) { Text(label) }
        }
    }

    private var ticks: [Double] { Array(stride(from: range.lowerBound, through: range.upperBound, by: 1)) }

    private func set(from x: CGFloat, span: CGFloat, final: Bool) {
        let raw = range.lowerBound + (range.upperBound - range.lowerBound) * Double((x - knob.width / 2) / max(span, 1))
        let v = min(range.upperBound, max(range.lowerBound, (raw / step).rounded() * step))
        if v != value || final { onChange(v, final) }
    }

    private func nudge(_ d: Double) {
        let v = min(range.upperBound, max(range.lowerBound, value + d))
        if v != value { onChange(v, true) }
    }
}

// MARK: - 键帽

/// 一个快捷键，拆成一颗颗键帽
struct KeyCaps: View {
    var display: String
    var large = false

    var body: some View {
        HStack(spacing: large ? 4 : 3) {
            ForEach(Array(HotkeyCheck.caps(display).enumerated()), id: \.offset) { _, cap in
                if large { BigKeyCap(text: cap) } else { KeyCap(text: cap) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(display)
    }
}

struct BigKeyCap: View {
    var text: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6.5, style: .continuous)
        Text(text)
            .font(.system(size: 13, weight: .medium, design: .rounded))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 6)
            .frame(minWidth: 25, minHeight: 24)
            .background {
                shape.fill(Theme.knobCap)
                    .overlay(shape.strokeBorder(Theme.line, lineWidth: 0.5))
                    .overlay(alignment: .top) {
                        shape.strokeBorder(LinearGradient(colors: [Theme.highlight, .clear], startPoint: .top, endPoint: .center), lineWidth: 1)
                    }
                    .shadow(color: Theme.shadow.opacity(0.6), radius: 1, x: 0.5, y: 1.5)
            }
    }
}

extension Theme {
    static let knobCap = dynamic(light: 0xFFFFFF, dark: 0x3A4760)
}

// MARK: - 小件

/// 一排放不下就换行
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.map(\.maxX).max() ?? 0, height: rows.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, r) in zip(subviews, arrange(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + r.minX, y: bounds.minY + r.minY), proposal: ProposedViewSize(r.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        return subviews.map { v in
            var size = v.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            defer {
                x += size.width + spacing
                rowHeight = max(rowHeight, size.height)
            }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}

/// 状态小标签：正在使用、已打开
struct StatusTag: View {
    var text: String
    var symbol: String?
    var color: Color = Theme.goodInk

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: 9.5, weight: .bold)) }
            Text(text).font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(color.opacity(0.11), in: .capsule)
        .fixedSize()
    }
}

/// 转圈，只在真的在等的时候出现
struct Spinner: View {
    var size: CGFloat = 12
    @State private var turning = false

    var body: some View {
        Circle().trim(from: 0.08, to: 0.78)
            .stroke(Theme.textMuted, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(.linear(duration: 0.8).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
            .accessibilityLabel("正在进行")
    }
}

/// 只有图标、悬停才亮的删除 / 清除类按钮，放在一行最右边
extension View {
    /// 记下自己在整窗里的位置，弹出层从这里长出来
    func rootFrame(_ frame: Binding<CGRect>) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named(RootSpace.name)) } action: { frame.wrappedValue = $0 }
    }
}

enum RootSpace { static let name = "mainWindowRoot" }

/// 能弹确认框的按钮：点下去时把自己的位置交出去
struct AnchoredButton<Label: View, S: ButtonStyle>: View {
    var style: S
    var action: (CGRect) -> Void
    @ViewBuilder var label: Label
    @State private var frame: CGRect = .zero

    var body: some View {
        Button { action(frame) } label: { label }
            .buttonStyle(style)
            .rootFrame($frame)
    }
}
