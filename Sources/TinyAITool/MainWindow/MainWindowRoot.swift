import SwiftUI

struct MainWindowRoot: View {
    @Environment(MainWindowModel.self) private var model
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            CanvasArtView(art: .named(model.config.canvasArt))
            HStack(spacing: 0) {
                Sidebar()
                    .frame(width: Metrics.sidebarWidth)
                    .padding(Metrics.sidebarInset)
                    .zIndex(1)
                ZStack {
                    PageSwitch(page: model.page)
                    ToastHost()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }
            ConfirmHost()
        }
        .coordinateSpace(.named(RootSpace.name))
        .ignoresSafeArea()
        .tint(Theme.accent)
        // 换明暗时文字、卡片和底图一起过渡，不然会有一瞬间黑字压在深底上
        .animation(Motion.resolve(Motion.themeFade), value: scheme)
    }
}

/// 换页：旧的很快让开，新的一块块原地淡入。
/// 看过的页留着不拆，再切回来只是切换显示；从头搭一页要三五十毫秒，选中块滑动时会明显顿一下。
private struct PageSwitch: View {
    let page: MainPage
    @Environment(MainWindowModel.self) private var model
    @State private var built: Set<MainPage> = []

    var body: some View {
        ZStack {
            ForEach(MainPage.allCases) { p in
                let on = p == page
                if on || built.contains(p) {
                    PageBody(page: p)
                        .environment(\.isPageActive, on)
                        .opacity(on ? 1 : 0)
                        // 出现时由各块自己淡入，只有让位的那页整体淡掉
                        .animation(on ? nil : Motion.pageOut, value: on)
                        .allowsHitTesting(on)
                        // 藏起来的页不能被 Tab 键走进去
                        .disabled(!on)
                        .accessibilityHidden(!on)
                        .zIndex(on ? 1 : 0)
                }
            }
        }
        .onChange(of: page, initial: true) { built.insert(page) }
        .task(id: model.isVisible) {
            // 打开窗口、开场动画放完以后，趁空把其余几页先备好
            guard model.isVisible, built.count < MainPage.allCases.count else { return }
            try? await Task.sleep(for: .seconds(1.1))
            for p in MainPage.allCases where !built.contains(p) {
                if Task.isCancelled { return }
                built.insert(p)
                try? await Task.sleep(for: .milliseconds(180))
            }
        }
    }
}

private struct PageBody: View {
    let page: MainPage

    var body: some View {
        switch page {
        case .start: StartPage()
        case .models: ModelsPage()
        case .shortcuts: ShortcutsPage()
        case .commands: CommandsPage()
        case .history: HistoryPage()
        case .appearance: AppearancePage()
        }
    }
}

extension EnvironmentValues {
    /// 这一页现在是不是正显示着
    @Entry var isPageActive = true
}

// MARK: - 侧栏

private struct Sidebar: View {
    @Environment(MainWindowModel.self) private var model
    @State private var frames: [MainPage: CGRect] = [:]
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 红绿灯的位置，也是拖动窗口的地方
            Color.clear.frame(height: 44).contentShape(.rect).gesture(WindowDragGesture())
            brand.padding(.horizontal, 10).padding(.bottom, 14)
            nav
            Spacer(minLength: 12)
            openPanel
        }
        .padding(10)
        .padding(.top, -6)
        .frame(maxHeight: .infinity)
        .panelGlass(in: RoundedRectangle(cornerRadius: Metrics.sidebarRadius, style: .continuous))
    }

    private var brand: some View {
        HStack(spacing: 9) {
            AppIconImage(size: 30)
                .shadow(color: Theme.shadow.opacity(0.6), radius: 3, x: 0.5, y: 1.5)
            VStack(alignment: .leading, spacing: 1) {
                Text("TinyAITool").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                Text(modelLine).font(.system(size: 10.5)).foregroundStyle(Theme.textMuted).lineLimit(1).truncationMode(.middle)
                    .contentTransition(.opacity)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var modelLine: String { model.config.activeProfile?.name ?? "还没有模型" }

    private var nav: some View {
        VStack(spacing: 2) {
            ForEach(MainPage.allCases) { page in
                NavItem(page: page, isOn: page == model.page) {
                    model.go(page)
                    focused = true
                }
                .modifier(SlotFrames(id: page, space: "nav", frames: $frames))
            }
        }
        .background(alignment: .topLeading) {
            SlidingLens(id: model.page, rect: frames[model.page]) {
                LensGlass(shape: RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous))
            }
        }
        .coordinateSpace(.named("nav"))
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onChange(of: model.sidebarFocusRequest) { focused = true }
        .onMoveCommand { dir in
            if dir == .up { model.step(-1) } else if dir == .down { model.step(1) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("页面")
    }

    private var openPanel: some View {
        Button { model.actions.openPanel() } label: {
            HStack(spacing: 7) {
                Image(systemName: "macwindow.on.rectangle").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accentInk)
                Text("打开浮窗").font(Theme.label).foregroundStyle(Theme.text)
                Spacer(minLength: 4)
                if model.config.quickAskHotkey.isAssigned { KeyCaps(display: model.config.quickAskHotkey.display) }
            }
            .padding(.horizontal, 11)
            .frame(height: 34)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(ThinGlassButtonStyle(shape: .rounded(Theme.radiusControl), restingFill: true))
        .help("从顶栏图标落下浮窗")
    }
}

private struct NavItem: View {
    let page: MainPage
    let isOn: Bool
    let action: () -> Void
    @Environment(MainWindowModel.self) private var model
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: page.symbol)
                    .symbolVariant(isOn ? .fill : .none)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isOn ? Theme.accentInk : Theme.textSecondary)
                    .frame(width: 20)
                Text(page.title)
                    .font(.system(size: 13, weight: isOn ? .semibold : .medium))
                    .foregroundStyle(isOn ? Theme.text : Theme.textSecondary)
                Spacer(minLength: 0)
                if model.commandHeld {
                    KeyCap(text: "⌘\(page.index + 1)").transition(.opacity)
                } else if page == .start, stepsLeft > 0 {
                    Text("\(stepsLeft)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.warning)
                        .frame(minWidth: 17, minHeight: 17)
                        .background(Theme.warning.opacity(0.16), in: .capsule)
                        .contentTransition(.numericText())
                        .transition(.opacity)
                        .accessibilityLabel("还差 \(stepsLeft) 步")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background {
                RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous)
                    .fill(Theme.thinGlass).opacity(hovering && !isOn ? 0.55 : 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(QuietPressStyle())
        .animation(hovering ? Motion.hoverIn : Motion.hoverOut, value: hovering)
        .animation(Motion.hoverIn, value: isOn)
        .animation(Motion.hoverIn, value: model.commandHeld)
        .onHover { hovering = $0 }
        .help("⌘\(page.index + 1)")
        .accessibilityLabel(page.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var stepsLeft: Int { page == .start ? SetupStep.remaining(model).count : 0 }
}
