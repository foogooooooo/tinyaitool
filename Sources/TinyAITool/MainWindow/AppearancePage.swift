import SwiftUI

struct AppearancePage: View {
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        SettingsPage(title: MainPage.appearance.title) {
            SettingsSection(title: "明暗") { ThemePicker() }.staggerIn(0)
            SettingsSection(title: "底图") { ArtPicker() }.staggerIn(1)
            TextSizeSection().staggerIn(2)
            SystemPromptSection().staggerIn(3)
        }
    }
}

// MARK: - 明暗

private struct ThemePicker: View {
    @Environment(MainWindowModel.self) private var model
    @State private var frames: [AppTheme: CGRect] = [:]

    var body: some View {
        let current = AppTheme(rawValue: model.config.theme) ?? .system
        HStack(spacing: 8) {
            ForEach(AppTheme.allCases, id: \.self) { theme in
                let on = theme == current
                Button { model.mutate { $0.theme = theme.rawValue } } label: {
                    VStack(spacing: 8) {
                        ThemeSketch(theme: theme, art: .named(model.config.canvasArt)).frame(height: 74)
                        HStack(spacing: 6) {
                            RadioDot(isOn: on)
                            Text(name(theme)).font(Theme.label).foregroundStyle(on ? Theme.accentInk : Theme.text)
                        }
                    }
                    .padding(8)
                    .padding(.bottom, 2)
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect(cornerRadius: 12))
                }
                .buttonStyle(QuietPressStyle())
                .modifier(SlotFrames(id: theme, space: "themes", frames: $frames))
                .accessibilityLabel(name(theme))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .background(alignment: .topLeading) {
            SlidingLens(id: current, rect: frames[current]) { LensGlass(shape: RoundedRectangle(cornerRadius: 12, style: .continuous), ring: true) }
        }
        .coordinateSpace(.named("themes"))
        .padding(8)
    }

    private func name(_ t: AppTheme) -> String {
        switch t {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }
}

/// 一张小窗：跟随系统时斜着一半浅一半深
private struct ThemeSketch: View {
    let theme: AppTheme
    let art: CanvasArt

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        ZStack {
            if theme != .dark { mini.environment(\.colorScheme, .light) }
            if theme != .light {
                mini.environment(\.colorScheme, .dark)
                    .mask { if theme == .system { DiagonalHalf() } else { Rectangle() } }
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.line, lineWidth: 0.5))
        .accessibilityHidden(true)
    }

    private var mini: some View {
        ZStack {
            CanvasArtView(art: art)
            HStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(0..<4) { i in Capsule().fill(i == 0 ? Theme.accent : Theme.textMuted.opacity(0.4)).frame(width: i == 0 ? 20 : 16, height: 3) }
                    Spacer(minLength: 0)
                }
                .padding(6)
                .frame(maxHeight: .infinity)
                .frame(width: 34)
                .background(Theme.block, in: .rect(cornerRadius: 5))
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().fill(Theme.text.opacity(0.75)).frame(width: 26, height: 4)
                    ForEach(0..<2) { _ in RoundedRectangle(cornerRadius: 4).fill(Theme.block).frame(maxHeight: .infinity) }
                }
                .padding(.top, 2)
            }
            .padding(6)
        }
    }
}

private struct DiagonalHalf: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.midX + r.width * 0.12, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.midX - r.width * 0.12, y: r.maxY))
            p.closeSubpath()
        }
    }
}

// MARK: - 底图

private struct ArtPicker: View {
    @Environment(MainWindowModel.self) private var model
    @State private var frames: [CanvasArt: CGRect] = [:]

    var body: some View {
        let current = CanvasArt.named(model.config.canvasArt)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
            ForEach(CanvasArt.allCases) { art in
                let on = art == current
                Button { model.mutate { $0.canvasArt = art.rawValue } } label: {
                    VStack(spacing: 6) {
                        CanvasArtView(art: art)
                            .frame(height: 52)
                            .clipShape(.rect(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
                        Text(art.title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(on ? Theme.accentInk : Theme.textSecondary)
                    }
                    .padding(6)
                    .contentShape(.rect(cornerRadius: 12))
                }
                .buttonStyle(QuietPressStyle())
                .modifier(SlotFrames(id: art, space: "arts", frames: $frames))
                .accessibilityLabel(art.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .background(alignment: .topLeading) {
            SlidingLens(id: current, rect: frames[current]) { LensGlass(shape: RoundedRectangle(cornerRadius: 12, style: .continuous), ring: true) }
        }
        .coordinateSpace(.named("arts"))
        .padding(8)
    }
}

// MARK: - 字号

private struct TextSizeSection: View {
    @Environment(MainWindowModel.self) private var model
    /// 拖动途中只改预览，松手才存
    @State private var draft: Double?

    var body: some View {
        let size = draft ?? model.config.textSize
        SettingsSection(title: "正文字号") {
            VStack(spacing: 14) {
                HStack(spacing: 12) {
                    Text("小").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    GlassSlider(label: "正文字号", value: size, range: 12...17, step: 0.5) { v, final in
                        // 预览多出一行时，下面的内容跟着一起往下让
                        withAnimation(Motion.resolve(Motion.layout)) { draft = final ? nil : v }
                        if final { model.mutate { $0.textSize = v } }
                    }
                    Text("大").font(.system(size: 17)).foregroundStyle(Theme.textSecondary)
                    Text(size.formatted(.number.precision(.fractionLength(0...1))))
                        .font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(Theme.text)
                        .frame(width: 34, height: 22)
                        .background(Theme.slot, in: .capsule)
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Spacer()
                        Text("「举重若轻」是什么意思？")
                            .font(Theme.body(size)).foregroundStyle(Theme.text)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Theme.slot, in: .rect(cornerRadius: 14, style: .continuous))
                    }
                    Text("举起很重的东西，看着却像很轻。常用来夸一个人本事大：难事到他手里，做得从容又漂亮。")
                        .font(Theme.body(size)).foregroundStyle(Theme.text).lineSpacing(size * 0.32)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .background(Theme.slot.opacity(0.6), in: .rect(cornerRadius: Theme.radiusControl, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("预览")
            }
            .padding(Metrics.rowPadding)
        }
    }
}

// MARK: - 固定要求

private struct SystemPromptSection: View {
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        let fallback = AppConfig.makeDefault().systemPrompt
        SettingsSection(title: "给 AI 的固定要求", note: "每次提问都会带上，比如用什么语气、要多详细。") {
            if model.config.systemPrompt != fallback {
                Button("恢复默认") {
                    PendingSaves.shared.flush()
                    let old = model.config.systemPrompt
                    guard model.mutate({ $0.systemPrompt = fallback }) else { return }
                    model.toastWithUndo("已恢复默认的要求", symbol: "arrow.counterclockwise") { [model] in model.mutate { $0.systemPrompt = old } }
                }
                .buttonStyle(CapsuleButtonStyle(height: 22))
                .transition(.opacity)
            }
        } content: {
            AutoSaveEditor(label: "给 AI 的固定要求", placeholder: "可以留空", value: model.config.systemPrompt, minHeight: 84) { new in
                model.mutate { $0.systemPrompt = new }
            }
            .padding(10)
        }
        .animation(Motion.resolve(Motion.content), value: model.config.systemPrompt == fallback)
    }
}
