import SwiftUI

// MARK: - 确认框

/// 整窗最上面一层：从按钮里长出来的确认框
struct ConfirmHost: View {
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        ZStack {
            if let request = model.confirm {
                Color.clear.contentShape(.rect)
                    .onTapGesture { model.confirm = nil }
                    .accessibilityHidden(true)
                AnchoredLayout(anchor: request.anchor) {
                    ConfirmCard(request: request) { model.confirm = nil }
                }
                .id(request.id)
            }
        }
    }
}

/// 放在锚点下面（放不下就上面），左右不出窗
private struct AnchoredLayout: Layout {
    var anchor: CGRect
    private let gap: CGFloat = 8, margin: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let v = subviews.first else { return }
        let size = v.sizeThatFits(.unspecified)
        let x = min(max(anchor.midX - size.width / 2, margin), max(margin, b.width - size.width - margin))
        let below = anchor.maxY + gap
        let y = below + size.height + margin <= b.height ? below : max(margin, anchor.minY - gap - size.height)
        v.place(at: CGPoint(x: b.minX + x, y: b.minY + y), proposal: ProposedViewSize(size))
    }
}

private struct ConfirmCard: View {
    let request: ConfirmRequest
    let close: () -> Void
    @State private var shown = false
    @State private var origin: UnitPoint = .top

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(request.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
            Text(request.message).font(Theme.caption).foregroundStyle(Theme.textSecondary).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button("取消", action: close)
                    .buttonStyle(CapsuleButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(request.confirmTitle) {
                    close()
                    request.action()
                }
                .buttonStyle(CapsuleButtonStyle(kind: .destructive))
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 6)
        }
        .padding(16)
        .frame(width: 264)
        .panelGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(RootSpace.name)) } action: { f in
            origin = UnitPoint(x: min(1, max(0, (request.anchor.midX - f.minX) / max(f.width, 1))), y: request.anchor.midY < f.midY ? 0 : 1)
        }
        .scaleEffect(shown || Motion.isReduced ? 1 : 0.7, anchor: origin)
        .opacity(shown ? 1 : 0)
        .onAppear { withAnimation(Motion.resolve(Motion.popIn)) { shown = true } }
        .transition(.asymmetric(insertion: .identity, removal: .scale(scale: Motion.isReduced ? 1 : 0.8, anchor: origin).combined(with: .opacity).animation(Motion.resolve(Motion.popOut))))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

// MARK: - 提示

struct ToastHost: View {
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        VStack {
            if let toast = model.toast {
                ToastView(item: toast)
                    .transition(.asymmetric(
                        insertion: Motion.isReduced ? .opacity : .offset(y: -44).combined(with: .scale(scale: 0.86, anchor: .top)).combined(with: .opacity),
                        removal: Motion.isReduced ? .opacity : .offset(y: -30).combined(with: .scale(scale: 0.92, anchor: .top)).combined(with: .opacity)
                    ))
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 12)
        .frame(maxWidth: .infinity)
    }
}

/// 玻璃胶囊留在原处，换下一条时只是宽度变、字换掉
private struct ToastView: View {
    let item: ToastItem
    @Environment(MainWindowModel.self) private var model

    private var color: Color {
        switch item.tone {
        case .good: Theme.good
        case .plain: Theme.textSecondary
        case .bad: Theme.bad
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: item.symbol).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(color)
                .contentTransition(.symbolEffect(.replace.downUp.wholeSymbol, options: .speed(1.7)))
            Text(item.text).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                .id(item.id)
                .transition(.opacity.animation(Motion.hoverIn))
            if let title = item.actionTitle {
                Button(title) {
                    model.dismissToast()
                    item.action?()
                }
                .buttonStyle(CapsuleButtonStyle(kind: .tinted, height: 24))
                .padding(.leading, 5)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, item.actionTitle == nil ? 16 : 6)
        .frame(height: 36)
        .panelGlass(in: Capsule())
        .onHover { model.holdToast($0) }
        .accessibilityElement(children: .contain)
        .onAppear { announce() }
        .onChange(of: item.id) { announce() }
    }

    private func announce() { AccessibilityNotification.Announcement(item.text).post() }
}

// MARK: - 按钮样子

/// 卡片里的胶囊按钮：普通 / 蓝字 / 主按钮 / 危险
struct CapsuleButtonStyle: ButtonStyle {
    enum Kind { case plain, tinted, prominent, destructive }
    var kind: Kind = .plain
    var height: CGFloat = 27

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, kind: kind, height: height)
    }

    private struct Face: View {
        let configuration: Configuration
        let kind: Kind
        let height: CGFloat
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        private var ink: Color {
            switch kind {
            case .plain: Theme.text
            case .tinted: Theme.accentInk
            case .prominent, .destructive: .white
            }
        }

        var body: some View {
            let lit = hovering && isEnabled
            configuration.label
                .font(Theme.label)
                .lineLimit(1)
                .foregroundStyle(ink)
                .padding(.horizontal, height < 26 ? 10 : 12)
                .frame(height: height)
                .background { fill(lit) }
                .contentShape(.capsule)
                .brightness(configuration.isPressed ? -0.04 : 0)
                .scaleEffect(configuration.isPressed && !Motion.isReduced ? 0.96 : 1)
                .opacity(isEnabled ? 1 : 0.45)
                .animation(configuration.isPressed ? Motion.press : Motion.resolve(Motion.release), value: configuration.isPressed)
                .animation(lit ? Motion.hoverIn : Motion.hoverOut, value: lit)
                .onHover { hovering = $0 }
                .fixedSize()
        }

        @ViewBuilder private func fill(_ lit: Bool) -> some View {
            switch kind {
            case .plain, .tinted:
                ZStack {
                    Capsule().fill(Theme.slot)
                    Capsule().fill(Theme.thinGlass)
                        .overlay(Capsule().strokeBorder(Theme.highlight, lineWidth: 0.5))
                        .shadow(color: Theme.shadow.opacity(0.35), radius: 3, x: 0.5, y: 1.5)
                        .opacity(lit ? 1 : 0)
                    Capsule().strokeBorder(Theme.line, lineWidth: 0.5)
                }
            case .prominent, .destructive:
                Capsule().fill(kind == .prominent ? Theme.accentFill : Theme.dangerFill)
                    .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
                    .brightness(lit ? 0.05 : 0)
            }
        }
    }
}

extension Theme {
    /// 删除类实色按钮的底，上面放白字
    static let dangerFill = dynamic(light: 0xC23636, dark: 0xC24545)
}
