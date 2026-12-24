import SwiftUI

/// 顶栏：左边模型胶囊，右边四个图标，其余地方都能拖动面板。
struct PanelHeader: View {
    @Environment(PanelContext.self) private var panel
    @State private var isDragging = false

    var body: some View {
        HStack(spacing: 2) {
            ModelCapsule()
            Spacer(minLength: 8)
            GlassIconButton(symbol: "clock.arrow.circlepath", help: "历史对话（⌘Y）", isOn: panel.ui.popover == .history) {
                panel.ui.toggle(.history)
            }
            .anchor(.history)
            GlassIconButton(symbol: "square.and.pencil", help: "新对话（⌘N）") {
                panel.ui.closePopover()
                panel.session.newConversation()
                panel.actions.focusInput()
            }
            .disabled(panel.session.messages.isEmpty && !panel.session.hasDraft)
            GlassIconButton(symbol: panel.ui.isPinned ? "pin.fill" : "pin",
                            help: panel.ui.isPinned ? "取消固定（⌘P）" : "固定在屏幕上（⌘P）",
                            isOn: panel.ui.isPinned) {
                panel.actions.togglePin()
            }
            .symbolEffect(.bounce, options: .speed(1.4), value: panel.ui.isPinned)
            GlassIconButton(symbol: "gearshape", help: "设置（⌘,）") { panel.actions.openSettings(.start) }
        }
        .padding(.leading, 10)
        .padding(.trailing, 9)
        .frame(height: PanelUI.headerHeight)
        .background {
            Color.clear.contentShape(.rect).gesture(drag)
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(PanelUI.stageSpace))
            .onChanged {
                if !isDragging {
                    isDragging = true
                    panel.actions.dragBegan()
                }
                panel.actions.dragMoved($0.translation)
            }
            .onEnded { _ in
                isDragging = false
                panel.actions.dragEnded()
            }
    }
}

private struct ModelCapsule: View {
    @Environment(PanelContext.self) private var panel

    private var isOpen: Bool { panel.ui.popover == .models }

    var body: some View {
        Button { panel.ui.toggle(.models) } label: {
            HStack(spacing: 5) {
                Text(panel.session.profile?.model.shortModelName ?? "选一个模型")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .contentTransition(.opacity)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.textMuted)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
        }
        .buttonStyle(ThinGlassButtonStyle(isOn: isOpen, shape: .capsule))
        .frame(maxWidth: 230, alignment: .leading)
        .animation(Motion.resolve(Motion.slide), value: isOpen)
        .animation(Motion.content, value: panel.session.profile?.model)
        .help("换模型")
        .accessibilityLabel("模型：\(panel.session.profile?.model ?? "未选择")")
        .anchor(.models)
    }
}

extension String {
    /// `google/gemini-2.5-flash` → `gemini-2.5-flash`
    var shortModelName: String {
        let s = split(separator: "/").last.map(String.init) ?? self
        return s.isEmpty ? "没填模型" : s
    }
}

// MARK: - 快捷指令

struct CommandChips: View {
    @Environment(PanelContext.self) private var panel

    var body: some View {
        let commands = panel.config.config.commands
        if !commands.isEmpty {
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(Array(commands.prefix(8).enumerated()), id: \.element.id) { i, command in
                    CommandChip(command: command, number: i < 5 ? i + 1 : nil)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .transition(.opacity)
        }
    }
}

private struct CommandChip: View {
    @Environment(PanelContext.self) private var panel
    let command: QuickCommand
    let number: Int?

    var body: some View {
        let showsKey = panel.ui.isCommandHeld && number != nil
        Button { panel.choose(command) } label: {
            Text(command.label)
                .font(Theme.label)
                .foregroundStyle(panel.session.armedCommand?.id == command.id ? Theme.accent : Theme.text)
                .padding(.horizontal, 11)
                .frame(height: 27)
        }
        .buttonStyle(ThinGlassButtonStyle(isOn: panel.session.armedCommand?.id == command.id, shape: .capsule, restingFill: true))
        .overlay(alignment: .topTrailing) {
            if showsKey, let number {
                Text("\(number)")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 17, height: 17)
                    .background(Theme.accentFill, in: .circle)
                    .overlay(Circle().strokeBorder(.white.opacity(0.3), lineWidth: 0.5))
                    .offset(x: 4, y: -6)
                    .transition(Motion.isReduced ? .opacity : .scale(scale: 0.3).combined(with: .opacity))
                    .accessibilityHidden(true)
            }
        }
        .animation(Motion.resolve(Motion.popIn), value: showsKey)
        .help(number.map { "\(command.label)（⌘\($0)）" } ?? command.label)
    }
}

/// 一行放不下就换行
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(width: bounds.width, subviews)
        for (view, p) in zip(subviews, result.points) {
            view.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        var points: [CGPoint] = []
        for view in subviews {
            let s = view.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width {
                x = 0
                y += line + lineSpacing
                line = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += s.width + spacing
            line = max(line, s.height)
            widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + line), points)
    }
}
