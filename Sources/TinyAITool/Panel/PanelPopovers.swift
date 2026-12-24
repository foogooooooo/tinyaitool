import SwiftUI

/// 模型、历史、指令三个弹出层。都从触发它的地方长出来，浮在面板上面，可以超出面板边缘。
struct PopoverLayer: View {
    @Environment(PanelContext.self) private var panel

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                // 点面板其他地方先关弹出层；只盖住面板，不挡桌面
                if panel.ui.popover != nil, panel.ui.popover != .commands {
                    let r = panel.motion.shell.rect
                    Color.clear.contentShape(.rect)
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                        .onTapGesture { panel.ui.closePopover() }
                }
                switch panel.ui.popover {
                case .models:
                    let a = panel.ui.anchors[.models] ?? .zero
                    ModelsPopover()
                        .frame(width: 280)
                        .popoverPlacement(x: a.minX - 6, y: a.maxY + 5, stage: g.size, width: 280, grow: UnitPoint(x: 0.18, y: 0))
                case .history:
                    let a = panel.ui.anchors[.history] ?? .zero
                    HistoryPopover()
                        .frame(width: 330)
                        .popoverPlacement(x: a.midX - 250, y: a.maxY + 5, stage: g.size, width: 330, grow: UnitPoint(x: 250 / 330, y: 0))
                case .commands:
                    let a = panel.ui.anchors[.composer] ?? .zero
                    CommandsPopover()
                        .frame(width: min(340, a.width))
                        .fixedSize(horizontal: false, vertical: true)
                        .modifier(AboveAnchor(anchor: a, estimated: CommandsPopover.listHeight(panel.config.config.commands.count) + 12))
                case nil:
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

private extension View {
    func popoverPlacement(x: CGFloat, y: CGFloat, stage: CGSize, width: CGFloat, grow: UnitPoint) -> some View {
        let cx = min(max(10, x), stage.width - width - 10)
        return transition(.popover(grow)).offset(x: cx, y: y)
    }
}

/// 从输入框上沿往上长；上面放不下（面板贴着菜单栏）就从下沿往下长
private struct AboveAnchor: ViewModifier {
    let anchor: CGRect
    /// 估算值先用上，第一帧就在对的那一侧
    var estimated: CGFloat
    @State private var measured: CGFloat = 0
    private var height: CGFloat { measured > 0 ? measured : estimated }
    private var fitsAbove: Bool { anchor.minY - max(height, estimated) - 7 > 40 }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured = $0 }
            .transition(.popover(UnitPoint(x: 0.1, y: fitsAbove ? 1 : 0)))
            .offset(x: anchor.minX, y: fitsAbove ? anchor.minY - height - 7 : anchor.maxY + 7)
    }
}

extension AnyTransition {
    @MainActor static func popover(_ anchor: UnitPoint) -> AnyTransition {
        Motion.isReduced ? .opacity : .scale(scale: 0.7, anchor: anchor).combined(with: .opacity)
    }
}

/// 弹出层的外框
private struct PopoverBox<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(6)
            .background(Theme.panelTint.opacity(0.55), in: .rect(cornerRadius: 18, style: .continuous))
            .floatingGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Theme.shadow.opacity(0.8), radius: 20, x: 1, y: 9)
    }
}

/// 一行：悬停和键盘选中共用同一块高亮，滑过去而不是闪过去
private struct PopoverRow<Content: View>: View {
    @Environment(PanelContext.self) private var panel
    let index: Int
    let space: Namespace.ID
    var height: CGFloat = 34
    let action: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        let selected = panel.ui.selection == index
        Button(action: action) {
            content
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.thinGlass)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.highlight, lineWidth: 0.5))
                    .shadow(color: Theme.shadow.opacity(0.3), radius: 3, x: 0.5, y: 1.5)
                    .matchedGeometryEffect(id: "selection", in: space)
            }
        }
        .onHover {
            // 键盘选择带着列表滚动时，行会从停着的鼠标下面经过，这不算鼠标在选
            if $0, NSEvent.mouseLocation != panel.ui.mouseAtKeyPress { panel.ui.selection = index }
        }
    }
}

private extension View {
    func slidingSelection(_ value: Int) -> some View {
        animation(Motion.isReduced ? nil : .spring(duration: 0.24, bounce: 0.12), value: value)
    }
}

private struct ModelsPopover: View {
    @Environment(PanelContext.self) private var panel
    @Namespace private var space

    var body: some View {
        let profiles = panel.config.config.profiles
        PopoverBox {
            VStack(spacing: 1) {
                ForEach(Array(profiles.enumerated()), id: \.element.id) { i, profile in
                    PopoverRow(index: i, space: space, height: 42) {
                        panel.session.selectProfile(id: profile.id)
                        panel.ui.closePopover()
                        panel.actions.focusInput()
                    } content: {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(profile.name).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                                Text(profile.model.shortModelName).font(.system(size: 11)).foregroundStyle(Theme.textMuted)
                            }
                            .lineLimit(1)
                            Spacer(minLength: 6)
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Theme.accent)
                                .opacity(profile.id == panel.session.profile?.id ? 1 : 0)
                        }
                    }
                }
                Divider().padding(.horizontal, 8).padding(.vertical, 4)
                PopoverRow(index: profiles.count, space: space, height: 30) {
                    panel.ui.closePopover()
                    panel.actions.openSettings(.models)
                } content: {
                    Text("管理模型").font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary)
                }
            }
            .slidingSelection(panel.ui.selection)
        }
        .onAppear { panel.ui.selection = profiles.firstIndex { $0.id == panel.session.profile?.id } ?? 0 }
    }
}

private struct CommandsPopover: View {
    /// 最多完整露出 7 条；更多时多露半条，看得出下面还有
    static func listHeight(_ count: Int) -> CGFloat {
        count > 7 ? 7.5 * 43 : max(0, CGFloat(count) * 43 - 1)
    }

    @Environment(PanelContext.self) private var panel
    @Namespace private var space

    var body: some View {
        let matches = panel.slashMatches
        PopoverBox {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(Array(matches.enumerated()), id: \.element.id) { i, command in
                            PopoverRow(index: i, space: space, height: 42) {
                                panel.choose(command)
                            } content: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(command.label).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                                    Text(command.prompt).font(.system(size: 11)).foregroundStyle(Theme.textMuted)
                                }
                                .lineLimit(1)
                            }
                            .id(command.id)
                        }
                    }
                    .slidingSelection(panel.ui.selection)
                }
                .scrollIndicators(.automatic)
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: Self.listHeight(matches.count))
                .onChange(of: panel.ui.selection) { _, i in
                    if matches.indices.contains(i) { proxy.scrollTo(matches[i].id) }
                }
            }
        }
    }
}

private struct HistoryPopover: View {
    @Environment(PanelContext.self) private var panel
    @Namespace private var space
    @FocusState private var focused: Bool
    /// 列表滚到哪了
    @State private var offset: CGFloat = 0
    /// 一行 48，间隔 1
    private static let rowStep: CGFloat = 49

    var body: some View {
        @Bindable var ui = panel.ui
        let rows = panel.historyRows
        let listHeight = min(CGFloat(rows.count) * Self.rowStep, 6 * Self.rowStep)
        PopoverBox {
            VStack(spacing: 5) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textMuted)
                    TextField("搜索历史", text: $ui.historyQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .focused($focused)
                        .onKeyPress(.downArrow) { _ = panel.moveSelection(1); return .handled }
                        .onKeyPress(.upArrow) { _ = panel.moveSelection(-1); return .handled }
                        .onKeyPress(.escape) { panel.escape(); return .handled }
                        .onSubmit { _ = panel.confirmPopover() }
                    if !ui.historyQuery.isEmpty {
                        Button { ui.historyQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.textMuted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清空搜索")
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Theme.slot, in: .rect(cornerRadius: 12, style: .continuous))

                if rows.isEmpty {
                    Text(ui.historyQuery.trimmed.isEmpty ? "还没有对话" : "没有找到")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.textMuted)
                        .frame(maxWidth: .infinity, minHeight: 74)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 1) {
                                ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                                    HistoryRow(index: i, row: row, space: space)
                                }
                            }
                            .slidingSelection(ui.selection)
                        }
                        .scrollIndicators(.automatic)
                        .scrollEdgeEffectStyle(.soft, for: .vertical)
                        .frame(height: listHeight)
                        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { offset = $1 }
                        .onChange(of: ui.selection) { _, i in
                            guard rows.indices.contains(i) else { return }
                            // 看得见就不滚：交给系统判断时，按需加载的列表会多滚一行
                            let top = CGFloat(i) * Self.rowStep
                            if top < offset - 1 {
                                proxy.scrollTo(rows[i].id, anchor: .top)
                            } else if top + Self.rowStep > offset + listHeight + 2 {
                                proxy.scrollTo(rows[i].id, anchor: .bottom)
                            }
                        }
                    }
                }
                Button {
                    ui.closePopover()
                    panel.actions.openSettings(.history)
                } label: {
                    Text("查看全部").font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(ThinGlassButtonStyle(shape: .rounded(12)))
            }
        }
        .onAppear { focused = !AppEnvironment.isDemo }
        .task(id: ui.historyQuery) {
            let q = ui.historyQuery.trimmed
            ui.selection = 0
            guard !q.isEmpty else { ui.historyResults = nil; return }
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let found = await panel.store.search(q)
            if !Task.isCancelled { ui.historyResults = found }
        }
    }
}

private struct HistoryRow: View {
    @Environment(PanelContext.self) private var panel
    let index: Int
    let row: ConversationSummary
    let space: Namespace.ID

    var body: some View {
        PopoverRow(index: index, space: space, height: 48) {
            panel.openHistory(row.id)
        } content: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if row.isPinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(Theme.accent) }
                        Text(row.title.isEmpty ? "未命名" : row.title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                    }
                    Text(row.preview.isEmpty ? "没有回答" : row.preview).font(.system(size: 11)).foregroundStyle(Theme.textMuted)
                }
                .lineLimit(1)
                Spacer(minLength: 4)
                if panel.ui.selection == index {
                    Button { panel.deleteConversation(row) } label: {
                        Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(Theme.textSecondary).frame(width: 24, height: 24)
                    }
                    .buttonStyle(ThinGlassButtonStyle(shape: .circle))
                    .help("删除")
                } else {
                    Text(row.updatedAt.shortRelative).font(.system(size: 10.5)).foregroundStyle(Theme.textMuted)
                }
            }
        }
        .id(row.id)
    }
}

extension Date {
    /// 刚刚 / 5 分钟前 / 今天 14:20 / 昨天 / 3月4日
    var shortRelative: String {
        let now = Date()
        let seconds = now.timeIntervalSince(self)
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟前" }
        let cal = Calendar.current
        if cal.isDateInToday(self) { return formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute()) }
        if cal.isDateInYesterday(self) { return "昨天" }
        let c = cal.dateComponents([.year, .month, .day], from: self)
        let sameYear = cal.component(.year, from: now) == c.year
        return sameYear ? "\(c.month!)月\(c.day!)日" : "\(c.year!)年\(c.month!)月"
    }
}
