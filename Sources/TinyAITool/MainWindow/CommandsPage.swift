import SwiftUI

struct CommandsPage: View {
    @Environment(MainWindowModel.self) private var model
    @State private var frames: [String: CGRect] = [:]
    @State private var reorder = ReorderState<String>()

    private let gap: CGFloat = 8

    var body: some View {
        let commands = model.config.commands
        let order = commands.map(\.id)
        SettingsPage(title: MainPage.commands.title) {
            Button { model.resetCommands() } label: { Text("恢复默认") }.buttonStyle(CapsuleButtonStyle())
            Button { model.addCommand() } label: { Label("新增", systemImage: "plus") }.buttonStyle(CapsuleButtonStyle(kind: .tinted))
        } content: {
            Text("在浮窗里点一下就发送。前五个可以直接按 ⌘1–⌘5，拖动可以换位置。")
                .font(.system(size: 12)).foregroundStyle(Theme.textMuted)
                .padding(.leading, 4)
                .padding(.bottom, -8)
                .staggerIn(0)

            if commands.isEmpty {
                EmptyHint(symbol: "text.badge.star", title: "还没有快捷指令", detail: "把常说的话存成一个按钮，比如「翻译一下」。") {
                    Button("新增一个") { model.addCommand() }.buttonStyle(CapsuleButtonStyle(kind: .tinted))
                }
                .frame(minHeight: 260)
                .contentBlock()
                .staggerIn(1)
            } else {
                VStack(spacing: gap) {
                    ForEach(Array(commands.enumerated()), id: \.element.id) { i, cmd in
                        let open = model.expandedCommandID == cmd.id
                        CommandCard(command: cmd, index: i, isOpen: open)
                            .modifier(Reorderable(id: cmd.id, order: order, axis: .vertical, spacing: gap, state: reorder, frames: $frames, isEnabled: !open) { from, to in
                                model.mutate { $0.commands.reposition(from: from, to: to) }
                            })
                            .transition(.opacity)
                            .staggerIn(min(i + 1, 8))
                    }
                }
                .coordinateSpace(.named("reorderHost"))
                .coordinateSpace(.named("reorder"))
            }
        }
    }
}

private struct CommandCard: View {
    let command: QuickCommand
    let index: Int
    let isOpen: Bool
    @Environment(MainWindowModel.self) private var model
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 0) {
            Button { toggle() } label: { header }
                .buttonStyle(QuietPressStyle())
                .accessibilityLabel(command.label)
                .accessibilityHint(isOpen ? "收起" : "展开编辑")
                .accessibilityAction(named: "往上移") { move(-1) }
                .accessibilityAction(named: "往下移") { move(1) }
            if isOpen { editor.transition(.quietFade) }
        }
        .background { RoundedRectangle(cornerRadius: Theme.radiusBlock, style: .continuous).fill(Theme.thinGlass).opacity(hovering && !isOpen ? 0.6 : 0) }
        .clipShape(.rect(cornerRadius: Theme.radiusBlock, style: .continuous))
        .contentBlock()
        .animation(hovering ? Motion.hoverIn : Motion.hoverOut, value: hovering)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("复制一份", systemImage: "plus.square.on.square") { model.duplicateCommand(command.id) }
            if index > 0 { Button("往上移", systemImage: "arrow.up") { move(-1) } }
            if index < model.config.commands.count - 1 { Button("往下移", systemImage: "arrow.down") { move(1) } }
            Divider()
            Button("删除", systemImage: "trash", role: .destructive) { model.removeCommand(command.id) }
        }
    }

    private func toggle() {
        PendingSaves.shared.flush()
        withAnimation(Motion.resolve(Motion.layout)) { model.expandedCommandID = isOpen ? nil : command.id }
    }

    private func move(_ d: Int) {
        withAnimation(Motion.resolve(Motion.layout)) { _ = model.mutate { $0.commands.reposition(from: index, to: index + d) } }
    }

    private var header: some View {
        HStack(spacing: 11) {
            Image(systemName: "line.3.horizontal").font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.textMuted.opacity(hovering ? 0.9 : 0.45))
                .frame(width: 14)
            ZStack {
                if index < 5 { KeyCap(text: "⌘\(index + 1)") } else { Circle().fill(Theme.slotStrong).frame(width: 5, height: 5) }
            }
            .frame(width: 30)
            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text(command.label.isEmpty ? "没有名字" : command.label).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                    if command.autoWebSearch {
                        Image(systemName: "globe").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.accentInk).help("自动联网").accessibilityLabel("自动联网")
                    }
                }
                if !isOpen {
                    Text(command.prompt.replacingOccurrences(of: "\n", with: " ")).font(Theme.caption).foregroundStyle(Theme.textMuted).lineLimit(1)
                        .transition(.quietFade)
                }
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textMuted)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
        .contentShape(.rect)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("名字").font(Theme.caption).foregroundStyle(Theme.textSecondary)
                AutoSaveField(label: "名字", placeholder: "按钮上显示的字，短一点好认", value: command.label, autofocus: model.focusCommandID == command.id) { new in
                    let label = new.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !label.isEmpty else { return false }
                    return model.updateCommand(command.id) { $0.label = label }
                }
                .frame(maxWidth: 280)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("要对 AI 说的话").font(Theme.caption).foregroundStyle(Theme.textSecondary)
                AutoSaveEditor(label: "提示词", placeholder: "比如：请把下面的内容翻译成中文", value: command.prompt) { new in
                    model.updateCommand(command.id) { $0.prompt = new }
                }
            }
            HStack(spacing: 10) {
                Toggle("自动联网", isOn: Binding(get: { command.autoWebSearch }, set: { on in _ = model.updateCommand(command.id) { $0.autoWebSearch = on } }))
                    .labelsHidden()
                    .toggleStyle(GlassToggleStyle())
                RowText(title: "自动联网", detail: "用这个指令时先上网查一查")
                Spacer(minLength: 12)
                Button { model.duplicateCommand(command.id) } label: { Label("复制一份", systemImage: "plus.square.on.square") }.buttonStyle(CapsuleButtonStyle())
                Button { model.removeCommand(command.id) } label: { Label("删除", systemImage: "trash").foregroundStyle(Theme.bad) }.buttonStyle(CapsuleButtonStyle())
            }
        }
        .padding(.leading, 80)
        .padding(.trailing, 16)
        .padding(.bottom, 16)
        .onAppear { if model.focusCommandID == command.id { DispatchQueue.main.async { model.focusCommandID = nil } } }
    }
}

/// 空状态：一个图标、一句话、最多一个按钮
struct EmptyHint<Action: View>: View {
    var symbol: String
    var title: String
    var detail: String
    @ViewBuilder var action: Action

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 26, weight: .light)).foregroundStyle(Theme.textMuted)
                .frame(width: 60, height: 60)
                .background { LensGlass(shape: Circle()) }
                .padding(.bottom, 6)
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
            Text(detail).font(.system(size: 12)).foregroundStyle(Theme.textMuted).multilineTextAlignment(.center).lineSpacing(2)
                .frame(maxWidth: 280)
            action.padding(.top, 8)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension EmptyHint where Action == EmptyView {
    init(symbol: String, title: String, detail: String) {
        self.init(symbol: symbol, title: title, detail: detail) { EmptyView() }
    }
}
