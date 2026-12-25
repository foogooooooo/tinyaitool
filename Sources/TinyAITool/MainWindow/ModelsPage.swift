import SwiftUI

struct ModelsPage: View {
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        SettingsPage(title: MainPage.models.title) {
            Button {
                PendingSaves.shared.flush()
                withAnimation(Motion.resolve(Motion.layout)) { model.isAddingProfile.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus").font(.system(size: 11.5, weight: .semibold)).rotationEffect(.degrees(model.isAddingProfile ? 45 : 0))
                    Text(model.isAddingProfile ? "取消" : "新增").contentTransition(.opacity)
                }
            }
            .buttonStyle(CapsuleButtonStyle(kind: .tinted))
            .help(model.isAddingProfile ? "取消新增" : "新增一个配置")
        } content: {
            ProfileStrip().staggerIn(0)
            ZStack(alignment: .top) {
                if model.isAddingProfile {
                    ProviderPicker(title: "加一个模型，先选服务商", current: nil) { preset in
                        withAnimation(Motion.resolve(Motion.layout)) { model.addProfile(preset) }
                    }
                    .contentBlock()
                    .transition(.quietFade)
                } else if let profile = model.editingProfile {
                    ProfileEditor(profile: profile)
                        .id(profile.id)
                        .transition(.quietFade)
                }
            }
            .staggerIn(1)
        }
        .onAppear { if model.editingProfileID == nil { model.editingProfileID = model.config.activeProfile?.id } }
    }
}

// MARK: - 一排配置

private struct ProfileStrip: View {
    @Environment(MainWindowModel.self) private var model
    @State private var frames: [String: CGRect] = [:]
    @State private var reorder = ReorderState<String>()
    @Namespace private var marks

    private let gap: CGFloat = 10

    var body: some View {
        let profiles = model.config.profiles
        let order = profiles.map(\.id)
        let editing = model.isAddingProfile ? nil : model.editingProfile?.id
        ScrollViewReader { scroller in
            ScrollView(.horizontal) {
                HStack(spacing: gap) {
                    ForEach(profiles) { p in
                        ProfileCard(profile: p, isEditing: p.id == editing, isActive: p.id == model.config.activeProfile?.id, marks: marks)
                            .modifier(Reorderable(id: p.id, order: order, axis: .horizontal, spacing: gap, state: reorder, frames: $frames) { from, to in
                                model.mutate { $0.profiles.reposition(from: from, to: to) }
                            })
                            .id(p.id)
                            .transition(.scale(scale: 0.9).combined(with: .opacity))
                    }
                }
                .coordinateSpace(.named("reorderHost"))
                .coordinateSpace(.named("reorder"))
                .padding(.vertical, 2)
                .animation(Motion.resolve(Motion.layout), value: order)
            }
            .scrollIndicators(.never)
            .scrollClipDisabled()
            .fadeScrolledEnds(bleed: Metrics.pagePadding)
            .onAppear { scroller.scrollTo(model.editingProfile?.id, anchor: .center) }
            .onChange(of: model.editingProfileID) { _, id in
                withAnimation(Motion.resolve(Motion.layout)) { scroller.scrollTo(id, anchor: .center) }
            }
        }
    }
}

private struct ProfileCard: View {
    let profile: APIProfile
    let isEditing: Bool
    let isActive: Bool
    let marks: Namespace.ID
    @Environment(MainWindowModel.self) private var model
    @State private var hovering = false
    @State private var frame: CGRect = .zero

    var body: some View {
        let preset = ProviderPreset.infer(profile)
        let shape = RoundedRectangle(cornerRadius: Theme.radiusBlock, style: .continuous)
        Button { withAnimation(Motion.resolve(Motion.layout)) { model.edit(profile.id) } } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Image(systemName: preset.symbol).font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isEditing ? Theme.accentInk : Theme.textSecondary)
                        .frame(height: 20)
                    Spacer(minLength: 6)
                    if isActive {
                        StatusTag(text: "正在使用", symbol: "checkmark").matchedGeometryEffect(id: "active", in: marks)
                    } else if hovering {
                        // 悬停才出现，点一下就改用它
                        Text("改用它").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.accentInk)
                            .padding(.horizontal, 8).frame(height: 20)
                            .background(Theme.slot, in: .capsule)
                            .contentShape(.capsule)
                            .onTapGesture { model.activate(profile.id) }
                            .transition(.opacity)
                    }
                }
                .frame(height: 20)
                Spacer(minLength: 8)
                Text(profile.name.isEmpty ? preset.label : profile.name)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(profile.model.isEmpty ? "还没选模型" : profile.model)
                    .font(.system(size: 11)).foregroundStyle(Theme.textMuted).lineLimit(1).truncationMode(.middle)
                    .padding(.top, 2)
            }
            .padding(12)
            .frame(width: 168, height: 88, alignment: .leading)
            .background { background(shape) }
            .contentShape(shape)
        }
        .buttonStyle(QuietPressStyle())
        .animation(hovering ? Motion.hoverIn : Motion.hoverOut, value: hovering)
        .animation(Motion.resolve(Motion.slide), value: isActive)
        .animation(Motion.hoverIn, value: isEditing)
        .onHover { hovering = $0 }
        .rootFrame($frame)
        .contextMenu { ProfileMenu(profile: profile, isActive: isActive, anchor: { frame }) }
        .accessibilityLabel("\(profile.name)，\(profile.model)\(isActive ? "，正在使用" : "")")
        .accessibilityAddTraits(isEditing ? .isSelected : [])
    }

    @ViewBuilder private func background(_ shape: RoundedRectangle) -> some View {
        ZStack {
            Color.clear.contentBlock()
            shape.fill(Theme.thinGlass).opacity(hovering && !isEditing ? 0.5 : 0)
            LensGlass(shape: shape, ring: true).opacity(isEditing ? 1 : 0)
        }
    }
}

/// 右键菜单和「⋯」共用
struct ProfileMenu: View {
    let profile: APIProfile
    let isActive: Bool
    let anchor: () -> CGRect
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        if !isActive { Button("改用它", systemImage: "checkmark.circle") { model.activate(profile.id) } }
        Button("复制一份", systemImage: "plus.square.on.square") { withAnimation(Motion.resolve(Motion.layout)) { model.duplicateProfile(profile.id) } }
        let i = model.config.profiles.firstIndex { $0.id == profile.id } ?? 0
        if i > 0 { Button("往前移", systemImage: "arrow.left") { move(i, i - 1) } }
        if i < model.config.profiles.count - 1 { Button("往后移", systemImage: "arrow.right") { move(i, i + 1) } }
        if model.config.profiles.count > 1 {
            Divider()
            Button("删除…", systemImage: "trash", role: .destructive) { model.askRemoveProfile(profile.id, anchor: anchor()) }
        }
    }

    private func move(_ from: Int, _ to: Int) { model.mutate { $0.profiles.reposition(from: from, to: to) } }
}

// MARK: - 选服务商

struct ProviderPicker: View {
    var title: String
    var current: String?
    /// 外面已经有「取消」时不用再给一个
    var cancel: (() -> Void)?
    var pick: (ProviderPreset) -> Void
    @State private var hovered: ProviderPreset?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                if let cancel { Button("取消", action: cancel).buttonStyle(CapsuleButtonStyle(height: 25)) }
            }
            .frame(minHeight: 25)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 124), spacing: 8)], spacing: 8) {
                ForEach(ProviderPreset.all) { preset in
                    ProviderTile(preset: preset, isOn: preset.id == current, hovered: $hovered) { pick(preset) }
                }
            }
            Text(note)
                .font(Theme.caption).foregroundStyle(Theme.textMuted).lineSpacing(1.5)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
                .contentTransition(.opacity)
                .animation(Motion.hoverIn, value: hovered)
        }
        .padding(.horizontal, Metrics.rowPadding)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    private var note: String { (hovered ?? ProviderPreset.all.first { $0.id == current })?.note ?? "选好后地址和推荐的模型会自动填上，只要再填一个 Key。" }
}

private struct ProviderTile: View {
    let preset: ProviderPreset
    let isOn: Bool
    @Binding var hovered: ProviderPreset?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: preset.symbol).font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isOn ? Theme.accentInk : Theme.textSecondary).frame(width: 18)
                Text(preset.label).font(Theme.label).foregroundStyle(isOn ? Theme.accentInk : Theme.text).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
        }
        .buttonStyle(ThinGlassButtonStyle(isOn: isOn, shape: .rounded(Theme.radiusControl), restingFill: true))
        .onHover { inside in
            if inside { hovered = preset } else if hovered == preset { hovered = nil }
        }
        .help(preset.note)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - 编辑一个配置

private struct ProfileEditor: View {
    let profile: APIProfile
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        let preset = ProviderPreset.infer(profile)
        VStack(alignment: .leading, spacing: Metrics.sectionGap) {
            VStack(spacing: 0) {
                EditorHeader(profile: profile)
                RowDivider()
                if model.isSwitchingProvider {
                    ProviderPicker(title: "换一个服务商", current: preset.id,
                                   cancel: { withAnimation(Motion.resolve(Motion.layout)) { model.isSwitchingProvider = false } }) { next in
                        withAnimation(Motion.resolve(Motion.layout)) { model.switchProvider(profile.id, to: next) }
                    }
                    .transition(.quietFade)
                } else {
                    ProviderRow(preset: preset)
                    if profile.provider == .vertex { VertexRows(profile: profile) }
                    if showsKey(preset) {
                        RowDivider()
                        KeyRow(profile: profile)
                    }
                    if profile.provider != .vertex {
                        RowDivider()
                        AddressRow(profile: profile, preset: preset)
                    }
                    if preset.supportsWebSearch {
                        RowDivider()
                        SettingsRow("默认联网", detail: "每次提问都先上网查一查，浮窗里可以随时关") {
                            Toggle("默认联网", isOn: Binding(
                                get: { profile.enableWebSearchByDefault },
                                set: { on in model.updateProfile(profile.id) { $0.enableWebSearchByDefault = on } }
                            ))
                            .labelsHidden()
                            .toggleStyle(GlassToggleStyle())
                        }
                    }
                }
            }
            .contentBlock()

            if !model.isSwitchingProvider {
                ModelSection(profile: profile, preset: preset).transition(.quietFade)
                TestRow(profile: profile).transition(.quietFade)
            }
        }
        .settles(on: preset.id)
        .settles(on: profile.vertexAuthMode)
        .settles(on: model.localLogin.adcExists)
        .settles(on: model.probes.fetch(for: profile))
    }

    private func showsKey(_ preset: ProviderPreset) -> Bool {
        profile.provider == .vertex ? profile.vertexAuthMode == "apikey" : preset.needsKey
    }
}

private struct EditorHeader: View {
    let profile: APIProfile
    @Environment(MainWindowModel.self) private var model
    @State private var menuFrame: CGRect = .zero

    var body: some View {
        let isActive = model.config.activeProfile?.id == profile.id
        HStack(spacing: 10) {
            AutoSaveField(label: "名字", placeholder: "给它起个名字", value: profile.name, font: .system(size: 14, weight: .semibold)) { new in
                let name = new.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return false }
                return model.updateProfile(profile.id) { $0.name = name }
            }
            .frame(maxWidth: 250)
            Spacer(minLength: 8)
            if !isActive {
                Button("改用它") { model.activate(profile.id) }.buttonStyle(CapsuleButtonStyle(kind: .prominent)).transition(.opacity)
            }
            Menu { ProfileMenu(profile: profile, isActive: isActive, anchor: { menuFrame }) } label: {
                Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textSecondary).frame(width: 28, height: 28)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(ThinGlassButtonStyle(shape: .circle))
            .fixedSize()
            .help("复制、移动、删除")
            .accessibilityLabel("更多操作")
            .rootFrame($menuFrame)
        }
        .padding(.leading, 10)
        .padding(.trailing, 12)
        .padding(.vertical, 10)
        .animation(Motion.resolve(Motion.content), value: isActive)
    }
}

private struct ProviderRow: View {
    let preset: ProviderPreset
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        SettingsRow("服务商", detail: preset.note) {
            Button {
                PendingSaves.shared.flush()
                withAnimation(Motion.resolve(Motion.layout)) { model.isSwitchingProvider = true }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: preset.symbol).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.accentInk)
                    Text(preset.label)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8.5, weight: .bold)).foregroundStyle(Theme.textMuted)
                }
            }
            .buttonStyle(CapsuleButtonStyle())
            .help("换一个服务商，已经填好的 Key 会留着")
        }
    }
}

private struct KeyRow: View {
    let profile: APIProfile
    @Environment(MainWindowModel.self) private var model
    @State private var shown = false
    @State private var pasted = 0

    var body: some View {
        FieldRow("API Key", detail: ProviderPreset.infer(profile).needsOwnAddress ? "只存在这台 Mac 上；接口不需要就留空" : "只存在这台 Mac 上") {
            AutoSaveField(label: "API Key", placeholder: "粘贴你的 API Key", value: profile.apiKey, font: Theme.mono(12), isSecure: !shown,
                          autofocus: model.focusKeyOf == profile.id) { new in
                model.updateProfile(profile.id) { $0.apiKey = new.trimmingCharacters(in: .whitespacesAndNewlines) }
            } accessory: {
                FieldIcon(symbol: shown ? "eye.slash" : "eye", help: shown ? "遮住" : "显示") { shown.toggle() }
                FieldIcon(symbol: "doc.on.clipboard", help: "粘贴剪贴板里的 Key", action: paste)
            }
            .id(pasted)
        }
    }

    private func paste() {
        guard !AppEnvironment.isDemo else { return }
        let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty, !text.contains(where: \.isNewline), text.count < 600 else {
            model.show(ToastItem(text: "剪贴板里没有像 Key 的文字", symbol: "info.circle", tone: .plain))
            return
        }
        PendingSaves.shared.flush()
        if model.updateProfile(profile.id, { $0.apiKey = text }) {
            pasted += 1
            model.toast("已粘贴并存好", symbol: "key")
        }
    }
}

/// 输入框里的小图标按钮
private struct FieldIcon: View {
    var symbol: String
    var help: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.textSecondary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 24, height: 22)
        }
        .buttonStyle(ThinGlassButtonStyle(shape: .rounded(6)))
        .help(help)
        .accessibilityLabel(help)
    }
}

/// 右边是输入框的一行：窗口窄时输入框占大头
private struct FieldRow<Field: View>: View {
    let title: String
    let detail: String?
    let field: Field

    init(_ title: String, detail: String? = nil, @ViewBuilder field: () -> Field) {
        self.title = title
        self.detail = detail
        self.field = field()
    }

    var body: some View {
        HStack(spacing: 16) {
            // 窗口再窄，左边的说明也留够两行以内的宽度
            RowText(title: title, detail: detail).frame(minWidth: 162, alignment: .leading)
            Spacer(minLength: 0)
            field.frame(minWidth: 220, idealWidth: 372, maxWidth: 372).layoutPriority(1)
        }
        .padding(.horizontal, Metrics.rowPadding)
        .padding(.vertical, 9)
        .frame(minHeight: 48)
    }
}

private struct AddressRow: View {
    let profile: APIProfile
    let preset: ProviderPreset
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        let changed = !preset.baseURL.isEmpty && profile.baseURL != preset.baseURL
        FieldRow("接口地址", detail: preset.needsOwnAddress ? "一般以 /v1 结尾" : changed ? "已改成你自己的地址" : "已经填好，用中转站时才要改") {
            AutoSaveField(label: "接口地址", placeholder: "https://api.example.com/v1", value: profile.baseURL, font: Theme.mono(12)) { new in
                model.updateProfile(profile.id) { $0.baseURL = new.trimmingCharacters(in: .whitespacesAndNewlines) }
            } accessory: {
                if changed {
                    FieldIcon(symbol: "arrow.counterclockwise", help: "恢复成官方地址") {
                        PendingSaves.shared.flush()
                        model.updateProfile(profile.id) { $0.baseURL = preset.baseURL }
                    }
                }
            }
        }
    }
}

// MARK: Vertex

private struct VertexRows: View {
    let profile: APIProfile
    @Environment(MainWindowModel.self) private var model

    private var usesLocalLogin: Bool { profile.vertexAuthMode != "apikey" }

    var body: some View {
        RowDivider()
        SettingsRow("登录方式", detail: usesLocalLogin ? "用这台 Mac 上已经登录的 Google Cloud 账号，不用填 Key" : "用 Vertex 的 API Key") {
            GlassSegmented(label: "登录方式", items: [.init("adc", "本机登录"), .init("apikey", "API Key")], selection: usesLocalLogin ? "adc" : "apikey") { mode in
                model.updateProfile(profile.id) { $0.vertexAuthMode = mode }
            }
        }
        if usesLocalLogin {
            RowDivider()
            LocalLoginRow()
            RowDivider()
            project
            RowDivider()
            region
        }
    }

    private var project: some View {
        let detected = model.localLogin.detectedProject
        return FieldRow("项目", detail: "Google Cloud 里的项目 ID") {
            AutoSaveField(label: "项目", placeholder: "比如 my-gcp-project", value: profile.vertexProject ?? "", font: Theme.mono(12)) { new in
                model.updateProfile(profile.id) { $0.vertexProject = new.trimmingCharacters(in: .whitespacesAndNewlines) }
            } accessory: {
                if let detected, detected != profile.vertexProject {
                    Button("用本机的") {
                        PendingSaves.shared.flush()
                        model.updateProfile(profile.id) { $0.vertexProject = detected }
                    }
                    .buttonStyle(CapsuleButtonStyle(kind: .tinted, height: 22))
                    .help("填入 \(detected)")
                }
            }
        }
    }

    private var region: some View {
        FieldRow("区域", detail: "不确定就用 global") {
            AutoSaveField(label: "区域", placeholder: "global", value: profile.vertexRegion ?? "global", font: Theme.mono(12)) { new in
                model.updateProfile(profile.id) { $0.vertexRegion = new.trimmingCharacters(in: .whitespacesAndNewlines) }
            } accessory: {
                Menu {
                    ForEach(ProviderPreset.vertexRegions, id: \.self) { r in
                        Button(r) {
                            PendingSaves.shared.flush()
                            model.updateProfile(profile.id) { $0.vertexRegion = r }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.textSecondary).frame(width: 24, height: 22)
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(ThinGlassButtonStyle(shape: .rounded(6)))
                .fixedSize()
                .help("常用区域")
                .accessibilityLabel("常用区域")
            }
        }
    }
}

private struct LocalLoginRow: View {
    @Environment(MainWindowModel.self) private var model
    private let command = "gcloud auth application-default login"

    var body: some View {
        let ok = model.localLogin.adcExists
        SettingsRow(ok ? "已经登录" : "还没有登录", detail: ok ? "这台 Mac 上有可用的 Google Cloud 登录" : "在「终端」里运行 \(command)，登录后点「再查一次」") {
            HStack(spacing: 8) {
                if ok {
                    DrawnCheck(done: true, size: 18)
                } else {
                    Button("复制命令") { model.copy(command, note: "已复制，粘贴到「终端」里运行") }.buttonStyle(CapsuleButtonStyle())
                    Button("再查一次") {
                        model.refreshLocalLogin()
                        if !model.localLogin.adcExists { model.show(ToastItem(text: "还是没查到登录", symbol: "info.circle", tone: .plain)) }
                    }
                    .buttonStyle(CapsuleButtonStyle(kind: .tinted))
                }
            }
        }
    }
}

// MARK: 模型

private struct ModelSection: View {
    let profile: APIProfile
    let preset: ProviderPreset
    @Environment(MainWindowModel.self) private var model
    @State private var filter = ""

    var body: some View {
        let fetch = model.probes.fetch(for: profile)
        VStack(alignment: .leading, spacing: 0) {
            let hasChoices = !preset.models.isEmpty || !listed(fetch).isEmpty
            FieldRow("用哪个模型", detail: hasChoices ? "可以直接输入，也可以从下面选" : "直接输入名称，或者先获取再选") {
                AutoSaveField(label: "模型", placeholder: "模型名称", value: profile.model, font: Theme.mono(12)) { store($0) }
            }
            VStack(alignment: .leading, spacing: 10) {
                if !preset.models.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(preset.models, id: \.self) { ModelChip(name: $0, isOn: $0 == profile.model, pick: pick) }
                    }
                }
                HStack(spacing: 10) {
                    Button {
                        // 刚粘贴的 Key 可能还没存下
                        PendingSaves.shared.flush()
                        if let fresh = model.config.profiles.first(where: { $0.id == profile.id }) { model.probes.runFetch(fresh) }
                    } label: {
                        HStack(spacing: 6) {
                            if fetch == .running { Spinner(size: 10) } else { Image(systemName: "arrow.down.circle").font(.system(size: 11.5, weight: .medium)) }
                            Text(fetch == .running ? "正在获取…" : listed(fetch).isEmpty ? "获取可用模型" : "重新获取")
                        }
                    }
                    .buttonStyle(CapsuleButtonStyle())
                    .disabled(fetch == .running)
                    if case .failed(let why, _) = fetch { InlineNote(text: why, symbol: "exclamationmark.triangle", color: Theme.bad).transition(.opacity) }
                    Spacer(minLength: 0)
                }
                if !listed(fetch).isEmpty { list(listed(fetch)).transition(.quietFade) }
            }
            .padding(.horizontal, Metrics.rowPadding)
            .padding(.bottom, 14)
            .padding(.top, 2)
        }
        .contentBlock()
        .animation(Motion.resolve(Motion.layout), value: fetch)
    }

    private func listed(_ fetch: ProfileProbeModel.Fetch?) -> [String] {
        switch fetch {
        case .done(let all): all
        case .failed(_, let fallback): fallback
        default: []
        }
    }

    private func pick(_ name: String) {
        PendingSaves.shared.flush()
        _ = store(name)
    }

    private func store(_ name: String) -> Bool {
        model.updateProfile(profile.id) { $0.model = name.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private func list(_ all: [String]) -> some View {
        let q = filter.trimmingCharacters(in: .whitespaces)
        let hits = q.isEmpty ? all : all.filter { $0.localizedCaseInsensitiveContains(q) }
        return VStack(spacing: 0) {
            SearchField(placeholder: "在 \(all.count) 个模型里找", text: $filter.animation(Motion.resolve(Motion.layout))).padding(8)
            Rectangle().fill(Theme.line).frame(height: 0.5)
            if hits.isEmpty {
                Text("没有名字里带「\(q)」的模型").font(Theme.caption).foregroundStyle(Theme.textMuted).frame(maxWidth: .infinity, minHeight: 60)
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(hits, id: \.self) { ModelListRow(name: $0, isOn: $0 == profile.model, pick: pick) }
                    }
                    .padding(5)
                }
                .slimScroller(fadesEdges: true)
                .frame(height: min(CGFloat(hits.count) * 29 + 10, 214))
            }
        }
        .background(Theme.slot, in: .rect(cornerRadius: Theme.radiusControl, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        .clipShape(.rect(cornerRadius: Theme.radiusControl, style: .continuous))
    }
}

private struct ModelChip: View {
    let name: String
    let isOn: Bool
    let pick: (String) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button { pick(name) } label: {
            // 深色下选中的底偏亮，蓝字压上去不清楚，改用白字
            Text(name).font(Theme.mono(11)).foregroundStyle(isOn && scheme == .light ? Theme.accentInk : Theme.text).padding(.horizontal, 10).frame(height: 25)
                // 白卡片上的白玻璃看不出形状，选中的再铺一层淡蓝
                .background {
                    Capsule().fill(Theme.accent.opacity(0.13))
                        .overlay { Capsule().strokeBorder(Theme.accent.opacity(0.45), lineWidth: 1) }
                        .opacity(isOn ? 1 : 0)
                }
        }
        .buttonStyle(ThinGlassButtonStyle(isOn: isOn, shape: .capsule, restingFill: true))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct ModelListRow: View {
    let name: String
    let isOn: Bool
    let pick: (String) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button { pick(name) } label: {
            HStack {
                Text(name).font(Theme.mono(12)).foregroundStyle(isOn && scheme == .light ? Theme.accentInk : Theme.text).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if isOn { Image(systemName: "checkmark").font(.system(size: 10.5, weight: .bold)).foregroundStyle(Theme.accentInk) }
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
        }
        .buttonStyle(ThinGlassButtonStyle(isOn: isOn, shape: .rounded(Theme.radiusSmall)))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: 测试连接

private struct TestRow: View {
    let profile: APIProfile
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        let state = model.probes.test(for: profile)
        let missing = ProfileOps.missingField(profile, hasLocalLogin: model.localLogin.adcExists)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2.5) {
                Text("测试连接").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                Group {
                    switch state {
                    case .ok(let ms): InlineNote(text: "连上了，用时 \(ms) 毫秒", symbol: "checkmark", color: Theme.goodInk)
                    case .failed(let why): InlineNote(text: why, symbol: "exclamationmark.triangle", color: Theme.bad)
                    case .running: Text("正在等它回一句话…").font(Theme.caption).foregroundStyle(Theme.textMuted)
                    case nil: Text(missing ?? "发一句很短的话，看它回不回").font(Theme.caption).foregroundStyle(Theme.textMuted)
                    }
                }
                .transition(.opacity)
            }
            Spacer(minLength: 12)
            Button {
                PendingSaves.shared.flush()
                if let fresh = model.config.profiles.first(where: { $0.id == profile.id }) { model.probes.runTest(fresh) }
            } label: {
                ZStack {
                    Text("测一下").opacity(state == .running ? 0 : 1)
                    if state == .running { Spinner(size: 11).transition(.opacity) }
                }
                .frame(minWidth: 40)
            }
            .buttonStyle(CapsuleButtonStyle(kind: missing == nil ? .tinted : .plain))
            .disabled(state == .running || missing != nil)
        }
        .padding(.horizontal, Metrics.rowPadding)
        .padding(.vertical, 11)
        .frame(minHeight: 52)
        .contentBlock()
        .animation(Motion.resolve(Motion.content), value: state)
    }
}
