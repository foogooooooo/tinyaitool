import SwiftUI

struct ShortcutsPage: View {
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        let c = model.config
        SettingsPage(title: MainPage.shortcuts.title) {
            SettingsSection(title: "随时叫出来", note: "点右边的格子，再按下想用的组合键；按 Esc 不改。") {
                ForEach(HotkeyAction.allCases) { action in
                    if action != HotkeyAction.allCases.first { RowDivider() }
                    HotkeyRow(action: action)
                }
            }
            .staggerIn(0)

            SettingsSection(title: "按快捷键时，浮窗出现在哪") {
                HStack(spacing: 12) {
                    PlacementCard(placement: .cursor, isOn: c.hotkeyPlacement == .cursor)
                    PlacementCard(placement: .menuBar, isOn: c.hotkeyPlacement == .menuBar)
                }
                .padding(12)
            }
            .staggerIn(1)

            SettingsSection(title: "输入") {
                SettingsRow("发送", detail: c.sendWithCommandEnter ? "↩ 用来换行" : "⇧↩ 用来换行") {
                    GlassSegmented(label: "发送", items: [.init(false, "↩ 发送"), .init(true, "⌘↩ 发送")], selection: c.sendWithCommandEnter) { on in
                        model.mutate { $0.sendWithCommandEnter = on }
                    }
                }
            }
            .staggerIn(2)

            ContextMenuSection().staggerIn(3)
        }
        .settles(on: model.hotkeyProblem?.text)
        .settles(on: model.failedHotkeys)
    }
}

// MARK: - 录制

private struct HotkeyRow: View {
    let action: HotkeyAction
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(action.title, detail: action.usage, symbol: action.symbol) { HotkeyField(action: action) }
            if let problem {
                InlineNote(text: problem, symbol: "exclamationmark.triangle", color: Theme.bad)
                    .padding(.leading, Metrics.rowPadding + 32)
                    .padding(.trailing, Metrics.rowPadding)
                    .padding(.bottom, 11)
                    .transition(.quietFade)
            }
        }
        .clipped()
    }

    private var problem: String? {
        if let p = model.hotkeyProblem, p.action == action { return p.text }
        let hotkey = model.config[keyPath: action.keyPath]
        if hotkey.isAssigned, model.failedHotkeys.contains(action) { return "\(hotkey.display) 被别的 App 占用了，按了没反应，换一个组合" }
        return nil
    }
}

private struct HotkeyField: View {
    let action: HotkeyAction
    @Environment(MainWindowModel.self) private var model
    @State private var hovering = false

    var body: some View {
        let hotkey = model.config[keyPath: action.keyPath]
        let recording = model.recordingHotkey == action
        HStack(spacing: 6) {
            Button { model.record(action) } label: {
                ZStack {
                    if recording {
                        RecordingHint(live: model.liveModifiers).transition(.opacity)
                    } else if hotkey.isAssigned {
                        LandingCaps(display: hotkey.display, token: landedToken).transition(.opacity)
                    } else {
                        Text("点一下录入").font(Theme.label).foregroundStyle(Theme.textMuted).transition(.opacity)
                    }
                }
                .frame(width: 148, height: 34)
                .background {
                    let shape = RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous)
                    ZStack {
                        shape.fill(Theme.slot)
                        shape.fill(Theme.thinGlass).opacity(hovering || recording ? 1 : 0)
                        shape.strokeBorder(recording ? Theme.accent : Theme.line, lineWidth: recording ? 1.5 : 0.5)
                        shape.inset(by: -3).strokeBorder(Theme.accent.opacity(recording ? 0.2 : 0), lineWidth: 3)
                    }
                }
                .contentShape(.rect(cornerRadius: Theme.radiusControl))
            }
            .buttonStyle(QuietPressStyle())
            .onHover { hovering = $0 }
            .help(recording ? "按 Esc 取消" : "点一下，再按下组合键")
            .accessibilityLabel("\(action.title)的快捷键")
            .accessibilityValue(recording ? "正在录入" : hotkey.isAssigned ? hotkey.display : "没有设置")

            // 位置一直留着，三行的格子才对得齐
            Button { model.clearHotkey(action) } label: {
                Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Theme.textMuted).frame(width: 24, height: 24)
            }
            .buttonStyle(ThinGlassButtonStyle(shape: .circle))
            .help("清除这个快捷键")
            .accessibilityLabel("清除「\(action.title)」的快捷键")
            .opacity(hotkey.isAssigned && !recording ? 1 : 0)
            .allowsHitTesting(hotkey.isAssigned && !recording)
            .accessibilityHidden(!hotkey.isAssigned || recording)
        }
        .animation(Motion.resolve(Motion.content), value: recording)
        .animation(Motion.resolve(Motion.content), value: hotkey)
        .animation(hovering ? Motion.hoverIn : Motion.hoverOut, value: hovering)
    }

    private var landedToken: Int { model.hotkeyLanded?.action == action ? model.hotkeyLanded?.token ?? 0 : 0 }
}

/// 录制中：按住的修饰键马上变成键帽，后面留一个虚线空位等最后一个键
private struct RecordingHint: View {
    let live: String

    var body: some View {
        HStack(spacing: 4) {
            if live.isEmpty {
                Text("按下组合键").font(Theme.label).foregroundStyle(Theme.accentInk)
            } else {
                ForEach(live.map(String.init), id: \.self) { BigKeyCap(text: $0).transition(.scale(scale: 0.8).combined(with: .opacity)) }
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .strokeBorder(Theme.accent.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 2.5]))
                    .frame(width: 25, height: 24)
            }
        }
        .animation(Motion.resolve(Motion.release), value: live)
    }
}

/// 刚录好时键帽一颗颗落下来
private struct LandingCaps: View {
    let display: String
    let token: Int
    @State private var landed = true

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(HotkeyCheck.caps(display).enumerated()), id: \.offset) { i, cap in
                BigKeyCap(text: cap)
                    .offset(y: landed ? 0 : -9)
                    .opacity(landed ? 1 : 0)
                    .animation(landed ? Motion.capDrop.delay(Double(i) * 0.045) : nil, value: landed)
            }
        }
        .onAppear { if token > 0 { drop() } }
        .onChange(of: token) { if token > 0 { drop() } }
    }

    private func drop() {
        guard !Motion.isReduced else { return }
        landed = false
        DispatchQueue.main.async { landed = true }
    }
}

// MARK: - 出现的位置

private struct PlacementCard: View {
    let placement: PanelPlacement
    let isOn: Bool
    @Environment(MainWindowModel.self) private var model
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        Button { model.mutate { $0.hotkeyPlacement = placement } } label: {
            VStack(spacing: 9) {
                PlacementSketch(placement: placement, active: hovering)
                HStack(spacing: 6) {
                    RadioDot(isOn: isOn)
                    Text(placement == .cursor ? "光标旁边" : "从顶栏图标落下").font(Theme.label).foregroundStyle(isOn ? Theme.accentInk : Theme.text)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background {
                ZStack {
                    shape.fill(Theme.slot)
                    shape.fill(Theme.thinGlass).opacity(hovering && !isOn ? 0.6 : 0)
                    LensGlass(shape: shape, ring: true).opacity(isOn ? 1 : 0)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(QuietPressStyle())
        .animation(Motion.resolve(Motion.content), value: isOn)
        .animation(hovering ? Motion.hoverIn : Motion.hoverOut, value: hovering)
        .onHover { hovering = $0 }
        .accessibilityLabel(placement == .cursor ? "光标旁边" : "从顶栏图标落下")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct RadioDot: View {
    let isOn: Bool
    var body: some View {
        Circle().strokeBorder(isOn ? Theme.accentFill : Theme.textMuted.opacity(0.6), lineWidth: isOn ? 4 : 1.25)
            .frame(width: 13, height: 13)
            .animation(Motion.resolve(Motion.release), value: isOn)
            .accessibilityHidden(true)
    }
}

private struct PlacementSketch: View {
    let placement: PanelPlacement
    let active: Bool

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let icon = CGPoint(x: w * 0.72, y: 6)
            let pointer = CGPoint(x: w * 0.30, y: 38)
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Theme.accent.opacity(0.10), Theme.accent.opacity(0.22)], startPoint: .top, endPoint: .bottom)
                Rectangle().fill(Theme.sketch).frame(height: 12)
                Image(systemName: "sparkles").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.accentInk).compositingGroup().position(icon)
                Capsule().fill(Theme.textMuted.opacity(0.3)).frame(width: 14, height: 3).position(x: icon.x + 20, y: 6)
                Capsule().fill(Theme.textMuted.opacity(0.3)).frame(width: 20, height: 3).position(x: icon.x + 42, y: 6)
                miniPanel
                    .scaleEffect(active && !Motion.isReduced ? 1.06 : 1, anchor: placement == .cursor ? .topLeading : .top)
                    .offset(x: placement == .cursor ? pointer.x + 8 : icon.x - 36, y: placement == .cursor ? pointer.y + 2 : 18)
                    .animation(Motion.resolve(Motion.popIn), value: active)
                Image(systemName: "cursorarrow").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text).position(pointer)
            }
        }
        .frame(height: 92)
        .clipShape(.rect(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
    }

    private var miniPanel: some View {
        VStack(alignment: .leading, spacing: 5) {
            Capsule().fill(Theme.textMuted.opacity(0.35)).frame(width: 40, height: 3)
            Capsule().fill(Theme.textMuted.opacity(0.25)).frame(width: 52, height: 3)
            HStack {
                Spacer()
                Circle().fill(Theme.accentFill).frame(width: 7, height: 7)
            }
            .padding(2.5)
            .background(Theme.slotStrong, in: .rect(cornerRadius: 4))
        }
        .padding(6)
        .frame(width: 72)
        .background(Theme.sketch, in: .rect(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line, lineWidth: 0.5))
        .shadow(color: Theme.shadow.opacity(0.8), radius: 5, x: 1, y: 3)
    }
}

// MARK: - 右键菜单

private struct ContextMenuSection: View {
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        SettingsSection(title: "右键菜单") {
            SettingsRow("选中内容，右键「问 AI」", detail: serviceNote) {
                Button { model.refreshServices() } label: {
                    HStack(spacing: 6) {
                        switch model.servicesState {
                        case .idle: Text("重新登记")
                        case .running:
                            Spinner(size: 10)
                            Text("正在登记…")
                        case .done:
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                            Text("登记好了")
                        }
                    }
                }
                .buttonStyle(CapsuleButtonStyle(kind: model.servicesState == .done ? .tinted : .plain))
                .disabled(model.servicesState == .running)
                .animation(Motion.resolve(Motion.content), value: model.servicesState)
                .help("右键菜单里看不到「问 AI」时点一下")
            }
            RowDivider()
            SettingsRow("还是看不到？", detail: "到系统的「键盘快捷键 → 服务」里勾上「问 AI」；再关掉几个不用的，它就会排到最外层") {
                Button("去看看") { openKeyboardSettings() }.buttonStyle(CapsuleButtonStyle())
            }
            RowDivider()
            SettingsRow("按住 ⌃ 点右键", detail: model.permissions.has(.accessibility) ? "直接选快捷指令或截图；平时的右键不受影响" : "直接选快捷指令或截图；要先打开「辅助功能」") {
                if model.permissions.has(.accessibility) {
                    StatusTag(text: "可以用", symbol: "checkmark")
                } else {
                    Button("去打开") { model.permissions.request(.accessibility) }.buttonStyle(CapsuleButtonStyle(kind: .tinted))
                }
            }
        }
    }

    private var serviceNote: String {
        if AppEnvironment.isDemo || Bundle.main.bundlePath.hasPrefix("/Applications/") { return "没直接看到的话，它在右键菜单的「服务」里面" }
        return "要先把 TinyAITool 放进「应用程序」文件夹，右键菜单里才会出现"
    }

    private func openKeyboardSettings() {
        guard !AppEnvironment.isDemo, let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }
}
