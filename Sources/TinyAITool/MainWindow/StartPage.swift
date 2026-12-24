import SwiftUI

/// 用起来之前要做的四件事
enum SetupStep: String, CaseIterable, Identifiable {
    case model, accessibility, screenCapture, hotkey
    var id: String { rawValue }

    @MainActor
    func isDone(_ m: MainWindowModel) -> Bool {
        switch self {
        case .model:
            guard let p = m.config.activeProfile, m.isReady(p) else { return false }
            return m.probes.hasPassed(p)
        case .accessibility: return m.permissions.has(.accessibility)
        case .screenCapture: return m.permissions.has(.screenCapture)
        case .hotkey: return HotkeyAction.allCases.contains { m.config[keyPath: $0.keyPath].isAssigned }
        }
    }

    @MainActor static func remaining(_ m: MainWindowModel) -> [SetupStep] { allCases.filter { !$0.isDone(m) } }
}

struct StartPage: View {
    @Environment(MainWindowModel.self) private var model
    /// 还没弄好的人才需要看介绍；这次打开期间不中途撤掉，免得整页往上跳
    @State private var welcoming = false
    @Environment(\.isPageActive) private var isActive

    var body: some View {
        SettingsPage(title: MainPage.start.title) {
            if welcoming { WelcomeHero().staggerIn(0).transition(.quietFade) }
            SetupCard().staggerIn(1)
            HowToSection().staggerIn(2)
            LoginItemRow().staggerIn(3)
        }
        .settles(on: SetupStep.remaining(model))
        .settles(on: model.permissions.requested)
        .settles(on: model.config.activeProfile.flatMap { model.probes.test(for: $0) })
        .onChange(of: isActive, initial: true) { _, on in if on { welcoming = !SetupStep.remaining(model).isEmpty } }
    }
}

// MARK: - 还差几步

private struct SetupCard: View {
    @Environment(MainWindowModel.self) private var model
    /// 全部完成后收成一行；点一下还能展开看
    @State private var collapsed: Bool?
    @State private var reopened = false

    var body: some View {
        let left = SetupStep.remaining(model)
        let folded = (collapsed ?? left.isEmpty) && !reopened
        VStack(alignment: .leading, spacing: 8) {
            card(left: left, folded: folded)
            if !model.permissions.allGranted {
                Text("两个权限只在你提问的那一刻才用：按下快捷键、点右键或框选时。先不开也行，点顶栏图标直接打字就能问。")
                    .font(Theme.caption).foregroundStyle(Theme.textMuted).lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .transition(.quietFade)
            }
        }
        .onAppear { if collapsed == nil { collapsed = left.isEmpty } }
        .onChange(of: left.isEmpty) { _, allDone in
            guard allDone else {
                collapsed = false
                reopened = false
                return
            }
            // 等最后一个勾画完再收
            Task {
                try? await Task.sleep(for: .milliseconds(900))
                if SetupStep.remaining(model).isEmpty { withAnimation(Motion.resolve(Motion.layout)) { collapsed = true } }
            }
        }
    }

    private func card(left: [SetupStep], folded: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(left: left.count, folded: folded)
            if !folded {
                VStack(spacing: 0) {
                    ForEach(SetupStep.allCases) { step in
                        RowDivider(inset: 48)
                        StepRow(step: step, done: !left.contains(step))
                    }
                }
                .transition(.quietFade)
            }
        }
        .clipShape(.rect(cornerRadius: Theme.radiusBlock, style: .continuous))
        .contentBlock()
    }

    private func header(left: Int, folded: Bool) -> some View {
        HStack(spacing: 12) {
            if left == 0 {
                DrawnCheck(done: true, size: 22).transition(.opacity)
            } else {
                ProgressRing(done: SetupStep.allCases.count - left, total: SetupStep.allCases.count).transition(.opacity)
            }
            VStack(alignment: .leading, spacing: 2.5) {
                Text(left == 0 ? "都准备好了" : "还差 \(left) 步")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                    .contentTransition(.numericText(countsDown: true))
                Text(left == 0 ? readyLine : "做完下面几件事，随时都能问").font(Theme.caption).foregroundStyle(Theme.textMuted)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 12)
            if left == 0, collapsed == true {
                GlassIconButton(symbol: "chevron.down", help: folded ? "展开看看" : "收起", size: 26, symbolSize: 11) { withAnimation(Motion.resolve(Motion.layout)) { reopened.toggle() } }
                    .rotationEffect(.degrees(folded ? 0 : 180))
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, Metrics.rowPadding)
        .padding(.vertical, 12)
        .animation(Motion.resolve(Motion.content), value: left)
    }

    private var readyLine: String {
        let c = model.config
        if c.quickAskHotkey.isAssigned { return "按 \(c.quickAskHotkey.display)，或者点一下顶栏的图标就能问" }
        return "点一下顶栏的图标就能问"
    }
}

private struct ProgressRing: View {
    var done: Int
    var total: Int

    var body: some View {
        ZStack {
            Circle().stroke(Theme.slotStrong, lineWidth: 3)
            Circle().trim(from: 0, to: CGFloat(done) / CGFloat(max(total, 1)))
                .stroke(Theme.good, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 19, height: 19)
        .padding(1.5)
        .animation(Motion.resolve(Motion.layout), value: done)
        .accessibilityHidden(true)
    }
}

private struct StepRow: View {
    let step: SetupStep
    let done: Bool
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row
            if let kind = waitingFor {
                PermissionGuide(kind: kind)
                    .padding(.leading, 48)
                    .padding(.trailing, Metrics.rowPadding)
                    .padding(.bottom, 12)
                    .transition(.quietFade)
            }
        }
        // 展开到一半时，说明不能盖到下一行上
        .clipped()
    }

    /// 已经去过系统设置、还没打开成功的那个权限
    private var waitingFor: PermissionKind? {
        let kind: PermissionKind? = step == .accessibility ? .accessibility : step == .screenCapture ? .screenCapture : nil
        guard let kind, !done, model.permissions.requested.contains(kind) else { return nil }
        return kind
    }

    private var row: some View {
        HStack(spacing: 12) {
            DrawnCheck(done: done, size: 20).frame(width: 22)
            RowText(title: title, detail: detail.text, detailColor: detail.color)
            Spacer(minLength: 12)
            if !done { control.transition(.opacity.animation(Motion.hoverOut)) }
        }
        .padding(.leading, 14)
        .padding(.trailing, Metrics.rowPadding)
        .padding(.vertical, 9)
        .frame(minHeight: 52)
        .animation(Motion.resolve(Motion.content), value: detail.text)
        .accessibilityElement(children: .contain)
    }

    private var profile: APIProfile? { model.config.activeProfile }
    private var ready: Bool { profile.map(model.isReady) ?? false }
    private var test: ProfileProbeModel.Test? { profile.flatMap { model.probes.test(for: $0) } }

    private var title: String {
        switch step {
        case .model: "接上一个 AI 模型"
        case .accessibility: "打开「辅助功能」"
        case .screenCapture: "打开「屏幕录制」"
        case .hotkey: "设一个快捷键"
        }
    }

    private var detail: (text: String, color: Color) {
        let muted = Theme.textMuted
        switch step {
        case .model:
            guard let p = profile else { return ("先选一个服务商", muted) }
            if !ready { return ("\(p.name) \(ProfileOps.missingField(p, hasLocalLogin: model.localLogin.adcExists) ?? "")", muted) }
            if done { return ("\(p.name) · \(p.model)", muted) }
            switch test {
            case .failed(let why): return ("没连上：\(why)", Theme.bad)
            case .running: return ("正在连 \(p.name)…", muted)
            default: return ("\(p.name) 已经填好，试一下能不能连上", muted)
            }
        case .accessibility:
            if !done, model.permissions.requested.contains(.accessibility) { return ("等你在系统设置里打开开关…", Theme.accentInk) }
            return ("用来\(PermissionKind.accessibility.usage)", muted)
        case .screenCapture:
            if model.permissions.needsRelaunch(.screenCapture) { return ("开关打开后，重启一次才生效", Theme.accentInk) }
            return ("用来\(PermissionKind.screenCapture.usage)", muted)
        case .hotkey:
            guard let action = HotkeyAction.allCases.first(where: { model.config[keyPath: $0.keyPath].isAssigned }) else { return ("不用碰鼠标，随时都能问", muted) }
            return ("\(model.config[keyPath: action.keyPath].display) \(action.title)", muted)
        }
    }

    @ViewBuilder private var control: some View {
        switch step {
        case .model:
            if !ready {
                Button("去填写") { model.editingProfileID = profile?.id; model.go(.models) }.buttonStyle(CapsuleButtonStyle(kind: .tinted))
            } else if test == .running {
                Spinner().frame(width: 60, height: 27)
            } else {
                HStack(spacing: 8) {
                    if case .failed = test {
                        Button("去修改") { model.editingProfileID = profile?.id; model.go(.models) }.buttonStyle(CapsuleButtonStyle())
                    }
                    Button("试一下") { if let profile { model.probes.runTest(profile) } }.buttonStyle(CapsuleButtonStyle(kind: .tinted))
                }
            }
        case .accessibility: permissionButton(.accessibility)
        case .screenCapture: permissionButton(.screenCapture)
        case .hotkey:
            Button("去设置") { model.go(.shortcuts) }.buttonStyle(CapsuleButtonStyle(kind: .tinted))
        }
    }

    private func permissionButton(_ kind: PermissionKind) -> some View {
        HStack(spacing: 8) {
            Button(model.permissions.requested.contains(kind) ? "再去看看" : "去打开") { model.permissions.request(kind) }
                .buttonStyle(CapsuleButtonStyle(kind: model.permissions.needsRelaunch(kind) ? .plain : .tinted))
            if model.permissions.needsRelaunch(kind) {
                Button("重启生效") { model.permissions.relaunch(resumingStartPage: true) }.buttonStyle(CapsuleButtonStyle(kind: .tinted))
            }
        }
    }
}

// MARK: - 怎么用

private struct HowToSection: View {
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        let c = model.config
        SettingsSection(title: "怎么用") {
            row(.menuBar, "点顶栏的图标", "浮窗从图标落下来，问完点别处就收起", keys: c.quickAskHotkey) {
                Button("试一下") { model.actions.openPanel() }.buttonStyle(CapsuleButtonStyle())
            }
            RowDivider(inset: 118)
            row(.selection, "选中文字，右键「问 AI」", "选中的内容直接带进浮窗，图片也可以", keys: c.askHotkey) { EmptyView() }
            RowDivider(inset: 118)
            row(.controlClick, "按住 ⌃ 点右键", "就地选一个快捷指令，比如「\(c.commands.first?.label ?? "翻译一下")」", keys: nil, needs: .accessibility) { EmptyView() }
            RowDivider(inset: 118)
            row(.screenshot, "框一块屏幕来问", "看不懂的图、复制不了的字，截下来直接问", keys: c.screenshotHotkey, needs: .screenCapture) {
                Button("试一下") { model.actions.startScreenshot() }.buttonStyle(CapsuleButtonStyle())
            }
        }
    }

    private func row<B: View>(_ sketch: HowToSketch.Kind, _ title: String, _ detail: String, keys: HotkeyConfig?, needs: PermissionKind? = nil,
                              @ViewBuilder button: () -> B) -> some View {
        HowToRow(kind: sketch, title: title, detail: detail, keys: keys, missing: needs.flatMap { model.permissions.has($0) ? nil : $0 },
                 setHotkey: { model.go(.shortcuts) }, trailing: button())
    }
}

private struct HowToRow<Trailing: View>: View {
    let kind: HowToSketch.Kind
    let title: String
    let detail: String
    let keys: HotkeyConfig?
    /// 还没打开的权限：先不给按钮，说清要先做哪一步
    let missing: PermissionKind?
    let setHotkey: () -> Void
    let trailing: Trailing
    @State private var playing = false

    var body: some View {
        HStack(spacing: 14) {
            HowToSketch(kind: kind, playing: playing)
            RowText(title: title, detail: detail)
            Spacer(minLength: 12)
            if let missing {
                StatusTag(text: "先打开「\(missing.title)」", symbol: "lock.fill", color: Theme.warning).transition(.opacity)
            } else {
                HStack(spacing: 12) {
                    if let keys {
                        if keys.isAssigned { KeyCaps(display: keys.display) } else { EmptyKeySlot(action: setHotkey) }
                    }
                    trailing
                }
                .transition(.opacity)
            }
        }
        .animation(Motion.resolve(Motion.content), value: missing)
        .padding(.leading, 12)
        .padding(.trailing, Metrics.rowPadding)
        .padding(.vertical, 10)
        .contentShape(.rect)
        .onHover { playing = $0 }
    }
}

// MARK: - 开机启动

private struct LoginItemRow: View {
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        let item = model.loginItem
        SettingsSection {
            VStack(spacing: 0) {
                SettingsRow("开机时自动启动", detail: "登录后安静地待在顶栏，不弹窗口") {
                    Toggle("开机时自动启动", isOn: Binding(get: { item.state != .off }, set: { item.set($0) }))
                        .labelsHidden()
                        .toggleStyle(GlassToggleStyle())
                }
                if let note {
                    HStack {
                        InlineNote(text: note, symbol: "exclamationmark.triangle", color: Theme.warning)
                        Spacer(minLength: 12)
                        Button("打开登录项设置") { item.openSettings() }.buttonStyle(CapsuleButtonStyle(height: 24))
                    }
                    .padding(.horizontal, Metrics.rowPadding)
                    .padding(.bottom, 11)
                    .transition(.quietFade)
                }
            }
            .animation(Motion.resolve(Motion.layout), value: note)
        }
    }

    private var note: String? {
        if model.loginItem.state == .needsApproval { return "还要在系统的「登录项」里允许一下才会生效" }
        return model.loginItem.problem
    }
}
