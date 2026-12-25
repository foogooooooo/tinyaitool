import AppKit
import Observation
import SwiftUI

/// 权限小窗：屏幕中上方一张玻璃卡片，说清缺什么、去哪开；都开好了自己收起。
@MainActor
final class PermissionWindowController: NSObject {
    static let shared = PermissionWindowController()

    /// 沿用旧版的键，用户以前关掉的提醒继续有效
    static let suppressKey = "PermissionGuide.suppressLaunchCheck"

    let state = PermissionCardState()
    /// 主界面正开在「开始」页时，启动提醒就不重复弹了
    var isCoveredByStartPage: () -> Bool = { false }
    private var panel: PermissionPanel?
    var demoPanel: NSPanel? { AppEnvironment.isDemo ? panel : nil }
    private var closing: Task<Void, Never>?

    /// 启动时：缺权限且用户没关掉提醒就显示
    func showOnLaunchIfNeeded() {
        guard !AppEnvironment.isDemo, !AppEnvironment.isRunningTests else { return }
        PermissionCenter.shared.refresh()
        guard !PermissionModel.shared.allGranted, !UserDefaults.standard.bool(forKey: Self.suppressKey) else { return }
        // 等顶栏图标就位再出来
        Task {
            try? await Task.sleep(for: .seconds(0.8))
            guard !PermissionModel.shared.allGranted, !state.isShown, !isCoveredByStartPage() else { return }
            present(reason: nil, highlight: nil, offersSuppress: true)
        }
    }

    /// `reason`：因为哪个操作缺权限而弹出，显示在标题下；nil = 用户主动检查
    func show(reason: String? = nil, highlight: PermissionKind? = nil) {
        guard !AppEnvironment.isRunningTests else { return }
        if !AppEnvironment.isDemo { PermissionCenter.shared.refresh() }
        present(reason: reason, highlight: highlight, offersSuppress: false)
    }

    private func present(reason: String?, highlight: PermissionKind?, offersSuppress: Bool) {
        closing?.cancel()
        state.reason = reason
        state.offersSuppress = offersSuppress
        state.suppress = false
        state.openedComplete = PermissionModel.shared.allGranted
        let panel = panel ?? makePanel()
        self.panel = panel
        place(panel)
        PermissionModel.shared.setWatching(true, by: "permission")

        if AppEnvironment.isDemo {
            DemoHarness.present(panel)
        } else {
            panel.level = .floating
            panel.orderFrontRegardless()
            panel.makeKey()
        }
        // 先上屏再起动画，否则第一帧已经是落定的样子
        DispatchQueue.main.async { [state] in
            withAnimation(Motion.resolve(Motion.popIn)) { state.isShown = true }
            if let highlight {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { state.flash = (highlight, (state.flash?.token ?? 0) + 1) }
            }
        }
        if state.openedComplete { closeSoon(after: 2.4) }
    }

    /// 全部打开了：停一下让人看清，再自己收起
    func allGranted() {
        closeSoon(after: 1.2)
    }

    private func closeSoon(after seconds: Double) {
        closing?.cancel()
        closing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.close() }
        }
    }

    func close() {
        closing?.cancel()
        guard state.isShown else { return }
        if state.suppress, !AppEnvironment.isDemo { UserDefaults.standard.set(true, forKey: Self.suppressKey) }
        PermissionModel.shared.setWatching(false, by: "permission")
        withAnimation(Motion.resolve(Motion.popOut)) { state.isShown = false }
        closing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            self?.panel?.orderOut(nil)
        }
    }

    private func makePanel() -> PermissionPanel {
        let size = PermissionCard.windowSize
        let panel = PermissionPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.appearance = AppTheme(rawValue: ConfigStore.shared.config.theme)?.appearance
        panel.onCancel = { [weak self] in self?.close() }
        let host = NSHostingView(rootView: PermissionCard(state: state, permissions: .shared, close: { [weak self] in self?.close() }, done: { [weak self] in self?.allGranted() }))
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.contentView = host
        return panel
    }

    /// 光标所在屏幕的中上方
    private func place(_ panel: NSPanel) {
        panel.appearance = AppTheme(rawValue: ConfigStore.shared.config.theme)?.appearance
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame, size = PermissionCard.windowSize
        panel.setFrame(NSRect(x: (area.midX - size.width / 2).rounded(), y: (area.maxY - area.height * 0.10 - size.height).rounded(), width: size.width, height: size.height), display: false)
    }
}

private final class PermissionPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

@MainActor
@Observable
final class PermissionCardState {
    var isShown = false
    var reason: String?
    var offersSuppress = false
    var suppress = false
    /// 打开时就已经全部授权（用户主动来检查）
    var openedComplete = false
    var flash: (kind: PermissionKind, token: Int)?
}

struct PermissionCard: View {
    @Bindable var state: PermissionCardState
    let permissions: PermissionModel
    let close: () -> Void
    let done: () -> Void

    /// 窗口比卡片大一圈，留给投影和下落
    static let width: CGFloat = 400
    static let windowSize = CGSize(width: 480, height: 420)

    var body: some View {
        let complete = permissions.allGranted
        VStack(spacing: 0) {
            card(complete: complete)
                .offset(y: state.isShown || Motion.isReduced ? 0 : -22)
                .scaleEffect(state.isShown || Motion.isReduced ? 1 : 0.97, anchor: .top)
                .opacity(state.isShown ? 1 : 0)
            Spacer(minLength: 0)
        }
        .padding(.top, 34)
        .frame(width: Self.windowSize.width, height: Self.windowSize.height)
        .animation(Motion.resolve(Motion.layout), value: complete)
        .onChange(of: complete) { _, now in if now { done() } }
    }

    private func card(complete: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(complete)
            VStack(spacing: 0) {
                ForEach(PermissionKind.allCases) { kind in
                    if kind != PermissionKind.allCases.first { RowDivider(inset: 50) }
                    PermissionRow(kind: kind, permissions: permissions, flash: state.flash?.kind == kind ? state.flash?.token ?? 0 : 0)
                }
            }
            .contentBlock()
            .padding(.top, 14)
            if !complete {
                Text("开关看着已经打开却不生效？在列表里选中 TinyAITool，点「−」删掉，再重新加一次。")
                    .font(.system(size: 11)).foregroundStyle(Theme.textMuted).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .padding(.top, 11)
                    .transition(.quietFade)
                if state.offersSuppress {
                    HStack(spacing: 8) {
                        Toggle("启动时不再提醒", isOn: $state.suppress).labelsHidden().toggleStyle(GlassToggleStyle())
                        Text("启动时不再提醒").font(.system(size: 12)).foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
                        Spacer()
                        Button("先不管", action: close).buttonStyle(CapsuleButtonStyle())
                    }
                    .padding(.top, 12)
                    .transition(.quietFade)
                }
            }
        }
        .padding(18)
        .frame(width: Self.width)
        .panelGlass(in: RoundedRectangle(cornerRadius: Theme.radiusPanel, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("权限")
    }

    private func header(_ complete: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                if complete {
                    DrawnCheckOnAppear(size: 30).transition(.opacity)
                } else {
                    Image(systemName: "hand.raised.fill").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.accentInk)
                        .frame(width: 30, height: 30)
                        .background { LensGlass(shape: RoundedRectangle(cornerRadius: 9, style: .continuous)) }
                        .transition(.opacity)
                }
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(complete ? "都好了" : "还缺 \(PermissionKind.allCases.count - permissions.granted.count) 个权限")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                    .contentTransition(.opacity)
                Text(complete ? "需要的权限都已经打开" : state.reason ?? "打开后，TinyAITool 才能读到你选中的内容")
                    .font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 0)
            // 不进 Tab 顺序：开着「键盘导航」时，小窗一出来焦点框会落在它身上，像是催人关掉。用键盘关按 Esc
            GlassIconButton(symbol: "xmark", help: "关闭", size: 24, symbolSize: 10.5, action: close)
                .focusable(false)
        }
    }
}

/// 出现时才把勾画出来
private struct DrawnCheckOnAppear: View {
    let size: CGFloat
    @State private var done = false
    var body: some View { DrawnCheck(done: done, size: size).onAppear { done = true } }
}

private struct PermissionRow: View {
    let kind: PermissionKind
    let permissions: PermissionModel
    let flash: Int
    @State private var glow = 0.0

    var body: some View {
        let granted = permissions.has(kind)
        HStack(spacing: 12) {
            Image(systemName: kind.symbol).font(.system(size: 14, weight: .medium))
                .foregroundStyle(granted ? Theme.goodInk : Theme.textSecondary)
                .frame(width: 24)
            RowText(title: kind.title, detail: hint(granted), detailColor: waiting(granted) ? Theme.accentInk : Theme.textMuted)
            Spacer(minLength: 8)
            ZStack(alignment: .trailing) {
                if granted {
                    DrawnCheckOnAppear(size: 21).transition(.opacity)
                } else {
                    HStack(spacing: 6) {
                        Button(permissions.requested.contains(kind) ? "再去看看" : "去打开") { permissions.request(kind) }
                            .buttonStyle(CapsuleButtonStyle(kind: permissions.needsRelaunch(kind) ? .plain : .tinted))
                        if permissions.needsRelaunch(kind) {
                            Button("重启生效") { permissions.relaunch() }.buttonStyle(CapsuleButtonStyle(kind: .tinted))
                        }
                    }
                    .transition(.opacity)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(minHeight: 56)
        .background {
            RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous).fill(Theme.accent.opacity(0.20 * glow)).padding(4)
        }
        .animation(Motion.resolve(Motion.content), value: granted)
        .animation(Motion.resolve(Motion.content), value: permissions.requested)
        .onChange(of: flash) {
            withAnimation(Motion.hoverIn) { glow = 1 } completion: { withAnimation(.easeOut(duration: 0.8)) { glow = 0 } }
        }
        .accessibilityElement(children: .contain)
    }

    private func waiting(_ granted: Bool) -> Bool { !granted && permissions.requested.contains(kind) }

    private func hint(_ granted: Bool) -> String {
        guard waiting(granted) else { return kind.usage }
        return permissions.needsRelaunch(kind) ? "打开开关后，要重启" : "打开它的开关，这里自动打勾"
    }
}
