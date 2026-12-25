import SwiftUI

/// 消息区。没有消息时高度为 0；放不下时内部滚动，并自动跟随底部。
struct MessagesView: View {
    @Environment(PanelContext.self) private var panel
    @State private var position = ScrollPosition()
    @State private var isFollowing = true
    @State private var isUserScrolling = false
    /// 上下两头各藏着多少内容
    @State private var hidden = Hidden()
    /// 刚换了对话：直接停在底部，不要一路滚下去
    @State private var openedAt = Date()
    /// 离开底部之后又来了新内容
    @State private var hasNewBelow = false
    @State private var lastFollow = FollowClock()
    @State private var settle: Task<Void, Never>?

    var body: some View {
        let session = panel.session
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(session.messages) { message in
                    MessageRow(message: message, isLast: message.id == session.messages.last?.id)
                        .transition(Motion.isReduced ? .opacity : .offset(y: Motion.contentOffset).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 2)
            .padding(.bottom, session.messages.isEmpty ? 0 : 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(Motion.content, value: session.messages.count)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                let grew = height > panel.ui.messagesHeight
                panel.ui.messagesHeight = session.messages.isEmpty ? 0 : height
                if !isFollowing, grew, session.isBusy { hasNewBelow = true }
            }
        }
        .scrollPosition($position)
        .scrollBounceBehavior(.basedOnSize)
        .slimScroller()
        .onScrollPhaseChange { _, phase in
            isUserScrolling = phase == .interacting || phase == .tracking || phase == .decelerating
            // 手指停在底部时长出来的内容，松手后补上
            if phase == .idle, isFollowing, hidden.below > 0.5 { follow() }
        }
        .onScrollGeometryChange(for: Hidden.self) { g in
            Hidden(above: max(0, g.contentOffset.y), below: max(0, g.contentSize.height - g.contentOffset.y - g.containerSize.height),
                   content: g.contentSize.height)
        } action: { old, new in
            hidden = new
            let source: FollowRule.Source = if isUserScrolling || ScrollWheel.isRecent {
                .user
            } else if session.isBusy || lastFollow.isRecent {
                .layout
            } else {
                .idle
            }
            isFollowing = FollowRule.next(isFollowing: isFollowing, from: old, to: new, source: source)
            if isFollowing { hasNewBelow = false }
            if isFollowing, !isUserScrolling, abs(new.total - old.total) > 0.5 {
                // 内容变长、输入框长高、面板改大小，都会走到这里
                follow()
            }
        }
        .mask { EdgeFade(above: hidden.above, below: hidden.below) }
        .overlay(alignment: .bottom) { jumpButton }
        .onChange(of: panel.ui.messagesMaxHeight) { if isFollowing, !isUserScrolling { follow() } }
        .onDisappear { settle?.cancel() }
        .onChange(of: session.messages.last?.id) {
            // 自己发了新问题，一定回到底部
            isFollowing = true
            hasNewBelow = false
            follow()
        }
        .onChange(of: session.conversation.id) {
            isFollowing = true
            hasNewBelow = false
            openedAt = Date()
            follow()
        }
    }

    /// 滚到底。按距离滚，不用「滚到底边」：那个值前后一样，第二次起系统就当没变化。
    private func follow() {
        lastFollow.at = Date()
        let jump = Date().timeIntervalSince(openedAt) < 0.35 || DemoHarness.isSnapshotting
        let y = FollowRule.target(hidden, maxHeight: panel.ui.messagesMaxHeight)
        withAnimation(jump ? nil : Motion.resolve(Motion.layout)) { position.scrollTo(y: y) }
        settle?.cancel()
        // 面板停稳后没到预计的高度（比如屏幕下面不够），按实际剩下的补滚
        settle = Task {
            try? await Task.sleep(for: .seconds(0.7))
            guard !Task.isCancelled, isFollowing, !isUserScrolling, hidden.below > 1 else { return }
            withAnimation(Motion.resolve(Motion.layout)) { position.scrollTo(y: hidden.total) }
        }
    }

    private var jumpButton: some View {
        let show = !isFollowing && hidden.below > 40
        return ZStack {
            if show {
                Button {
                    isFollowing = true
                    hasNewBelow = false
                    follow()
                } label: {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .frame(width: 32, height: 32)
                        .floatingGlass(in: Circle(), interactive: true)
                        .overlay(alignment: .topTrailing) {
                            Circle().fill(Theme.accent).frame(width: 8, height: 8)
                                .scaleEffect(hasNewBelow ? 1 : 0.01)
                                .opacity(hasNewBelow ? 1 : 0)
                                .animation(Motion.resolve(Motion.popIn), value: hasNewBelow)
                        }
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .help("回到底部")
                .accessibilityLabel("回到底部")
                .padding(.bottom, 8)
                .transition(Motion.isReduced ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .animation(Motion.resolve(Motion.popIn), value: show)
    }
}

/// 该不该继续跟着底部。
/// 只看位置往上走不够：回答变长时布局自己也会回跳十几个点，会被当成用户在往上翻，从此不再跟随。
enum FollowRule {
    enum Source {
        /// 滚轮、触控板
        case user
        /// 正在回答，或刚自动滚过：位置变化是布局带来的，不算数
        case layout
        /// 什么都没在动时的位置变化，比如旁白或键盘翻页
        case idle
    }

    /// 跟到底要滚到哪。内容一下就变长，面板要过一会儿才长到位；这中间「放不下」是暂时的，
    /// 照着滚，上面的字就会先跳上去再落回来。所以按面板长完以后算：长得下就一点都不滚。
    static func target(_ hidden: Hidden, maxHeight: CGFloat) -> CGFloat {
        min(hidden.total, max(0, hidden.content - maxHeight))
    }

    static func next(isFollowing: Bool, from old: Hidden, to new: Hidden, source: Source) -> Bool {
        guard source != .layout else { return isFollowing }
        // 内容变短也会让位置变小，那不是往上翻
        if new.above < old.above - 0.01, new.total > old.total - 0.5 { return new.below < 2 }
        return isFollowing || (source == .user && new.below < 24)
    }
}

/// 上次自动滚动的时间。放在引用里，改它不用重画
@MainActor private final class FollowClock {
    var at = Date.distantPast
    var isRecent: Bool { Date().timeIntervalSince(at) < 0.6 }
}

/// 滚动区上下两头各藏着多少内容
struct Hidden: Equatable {
    var above: CGFloat = 0
    var below: CGFloat = 0
    /// 内容总高
    var content: CGFloat = 0
    /// 滚到底时的位置
    var total: CGFloat { above + below }
}

extension PanelUI {
    /// 消息区最多能有多高
    var messagesMaxHeight: CGFloat { max(120, maxHeight - Self.headerHeight - footerHeight) }
}

// MARK: - 一条消息

private struct MessageRow: View {
    let message: ChatMessage
    let isLast: Bool

    var body: some View {
        switch message.role {
        case .user: QuestionBubble(message: message)
        case .assistant: AnswerBlock(message: message, isLast: isLast)
        }
    }
}

private struct QuestionBubble: View {
    @Environment(PanelContext.self) private var panel
    let message: ChatMessage
    @State private var hovering = false
    @State private var expanded = false

    private var text: String { message.displayText ?? message.text }
    private var isLong: Bool { text.count > 420 || text.count(where: \.isNewline) > 9 }

    var body: some View {
        let editing = panel.session.editingMessageID == message.id
        VStack(alignment: .trailing, spacing: 6) {
            if !message.images.isEmpty {
                HStack(spacing: 6) {
                    ForEach(message.images) { SentImage(image: $0) }
                }
            }
            if !text.isEmpty || message.commandLabel != nil {
                VStack(alignment: .leading, spacing: 5) {
                    if let label = message.commandLabel {
                        Text(label).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.accent)
                    }
                    if !text.isEmpty {
                        Text(text)
                            .font(Theme.body(panel.textSize))
                            .lineSpacing(3)
                            .foregroundStyle(Theme.text)
                            .lineLimit(isLong && !expanded ? 6 : nil)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if isLong {
                        Button(expanded ? "收起" : "展开全部") {
                            withAnimation(Motion.resolve(Motion.layout)) { expanded.toggle() }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Theme.slot, in: .rect(cornerRadius: Theme.radiusBlock, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.radiusBlock, style: .continuous)
                        .strokeBorder(Theme.accent, lineWidth: 1.5)
                        .opacity(editing ? 1 : 0)
                }
                .overlay(alignment: .bottomLeading) {
                    HStack(spacing: 0) {
                        CopyButton(text: text, size: 24)
                        GlassIconButton(symbol: "pencil", help: "改一下重新问", size: 24, symbolSize: 11) {
                            panel.session.beginEditing(message)
                            panel.actions.focusInput()
                        }
                        .disabled(panel.session.isBusy)
                    }
                    .fixedSize()
                    .offset(x: -52)
                    .opacity(hovering ? 1 : 0)
                    .animation(hovering ? Motion.hoverIn : Motion.hoverOut, value: hovering)
                }
            }
        }
        .padding(.leading, 56)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .animation(Motion.hoverIn, value: editing)
    }
}

private struct SentImage: View {
    @Environment(PanelContext.self) private var panel
    let image: ImageAttachment
    @State private var frame = CGRect.zero

    var body: some View {
        let ratio = CGFloat(image.pixelWidth) / CGFloat(max(1, image.pixelHeight))
        let h: CGFloat = 92
        let w = min(190, max(52, h * ratio))
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        ImageThumb(image: image, maxPixel: 520)
            .frame(width: w, height: h)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.line, lineWidth: 0.5))
            .opacity(panel.ui.zoomed?.image.id == image.id ? 0 : 1)
            .contentShape(shape)
            .onTapGesture { panel.ui.zoom(image, from: frame) }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PanelUI.stageSpace)) } action: { frame = $0 }
            .help("点击放大")
            .accessibilityLabel("提问里的图片")
    }
}

private struct AnswerBlock: View {
    @Environment(PanelContext.self) private var panel
    let message: ChatMessage
    let isLast: Bool
    @State private var hovering = false
    @State private var showsSources = false

    private var isRunning: Bool { message.status == .waiting || message.status == .streaming }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            VStack(alignment: .leading, spacing: 10) {
                AnswerText(message: message, live: panel.session.live, isRunning: isRunning, textSize: panel.textSize)
                if case .failed(let failure) = message.status {
                    FailureView(failure: failure, isLast: isLast)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentBlock(radius: 16)

            if !isRunning, !message.text.isEmpty {
                footer
                    .padding(.bottom, isLast ? 0 : -7)
                    .opacity(isLast || hovering || showsSources ? 1 : 0)
                    .animation(hovering ? Motion.hoverIn : Motion.hoverOut, value: hovering)
                if showsSources { SourceList(sources: message.sources).transition(.opacity) }
            }
        }
        .contentShape(.rect)
        .onHover { hovering = $0 }
    }

    private var footer: some View {
        HStack(spacing: 0) {
            CopyButton(text: message.text, size: 25)
            if isLast {
                GlassIconButton(symbol: "arrow.clockwise", help: "重新生成（⌘R）", size: 25, symbolSize: 11.5) { panel.session.regenerate() }
                    .disabled(panel.session.isBusy)
            }
            if !message.sources.isEmpty {
                Button {
                    withAnimation(Motion.resolve(Motion.layout)) { showsSources.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "link").font(.system(size: 10.5, weight: .semibold))
                        Text("\(message.sources.count) 个来源").font(Theme.caption)
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).rotationEffect(.degrees(showsSources ? 180 : 0))
                    }
                    .foregroundStyle(showsSources ? Theme.onText : Theme.textSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: 25)
                }
                .buttonStyle(ThinGlassButtonStyle(isOn: showsSources))
            }
            Spacer(minLength: 8)
            if message.status == .stopped {
                Text("已停止").font(Theme.caption).foregroundStyle(Theme.textSecondary).padding(.trailing, 4)
            }
            if let model = message.modelName {
                Text(model.shortModelName).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.textSecondary).lineLimit(1).padding(.trailing, 4)
            }
        }
        .padding(.leading, 3)
    }
}

/// 流式期间只有它读 `live.text`，别的行不会跟着重绘。
/// 生成中和写完后是同一个 MarkdownView：写完那一刻不换视图，已经选中的文字还在，最后几个字照常淡入。
private struct AnswerText: View {
    let message: ChatMessage
    let live: LiveAnswer
    let isRunning: Bool
    let textSize: Double

    var body: some View {
        let text = isRunning ? live.text : message.text
        if !text.isEmpty {
            MarkdownView(text: text, isStreaming: isRunning, textSize: textSize)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if isRunning {
            ThinkingLabel(textSize: textSize)
        }
    }
}

/// 「正在思考」：一道柔光慢慢扫过文字
private struct ThinkingLabel: View {
    let textSize: Double

    var body: some View {
        let label = Text("正在思考").font(Theme.body(textSize))
        if Motion.isReduced {
            label.foregroundStyle(Theme.textMuted)
        } else {
            TimelineView(.animation(minimumInterval: 1 / 60)) { context in
                let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.9) / 1.9
                let c = -0.35 + 1.7 * t
                label.foregroundStyle(Theme.textMuted.opacity(0.75)).overlay {
                    label.foregroundStyle(Theme.text).mask {
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.5),
                            .init(color: .clear, location: 1)
                        ], startPoint: UnitPoint(x: c - 0.32, y: 0.4), endPoint: UnitPoint(x: c + 0.32, y: 0.6))
                    }
                }
            }
        }
    }
}

private struct FailureView: View {
    @Environment(PanelContext.self) private var panel
    let failure: ChatFailure
    let isLast: Bool
    @State private var showsDetail = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "exclamationmark.circle.fill").font(.system(size: 13)).foregroundStyle(Theme.bad)
                Text(failure.message)
                    .font(Theme.body(panel.textSize))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                if failure.recovery == .openModelSettings {
                    GlassPillButton(title: "去设置", symbol: "slider.horizontal.3") { panel.actions.openSettings(.models) }
                }
                if isLast, failure.recovery != .none {
                    GlassPillButton(title: "重试", symbol: "arrow.clockwise") { panel.session.regenerate() }
                }
                if failure.detail != nil {
                    Button(showsDetail ? "收起详情" : "看详情") {
                        withAnimation(Motion.resolve(Motion.layout)) { showsDetail.toggle() }
                    }
                    .buttonStyle(.plain)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.textMuted)
                    .padding(.leading, 5)
                }
            }
            if showsDetail, let detail = failure.detail {
                Text(detail)
                    .font(Theme.mono(11))
                    .foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.slot, in: .rect(cornerRadius: Theme.radiusSmall, style: .continuous))
                    .transition(.opacity)
            }
        }
    }
}

private struct SourceList: View {
    let sources: [CitationSource]

    private static func site(_ url: URL) -> String {
        let host = url.host() ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(sources.enumerated()), id: \.offset) { i, source in
                if let url = source.webURL {
                    Link(destination: url) {
                        HStack(spacing: 8) {
                            Text("\(i + 1)").font(Theme.shortcut).foregroundStyle(Theme.textMuted).frame(width: 14)
                            Text(source.title).font(.system(size: 12)).foregroundStyle(Theme.text).lineLimit(1)
                            Spacer(minLength: 6)
                            Text(Self.site(url)).font(.system(size: 10.5)).foregroundStyle(Theme.textMuted).lineLimit(1)
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                    }
                    .buttonStyle(ThinGlassButtonStyle(shape: .rounded(8)))
                    .help(source.url)
                }
            }
        }
        .padding(.horizontal, 3)
    }
}

/// 复制，图标变成对勾 1.2 秒
struct CopyButton: View {
    let text: String
    var size: CGFloat = 26
    @State private var done = false
    @State private var reset: Task<Void, Never>?

    var body: some View {
        GlassIconButton(symbol: done ? "checkmark" : "doc.on.doc", help: done ? "已复制" : "复制", isOn: done, size: size, symbolSize: 11) {
            ChatSession.copy(text)
            withAnimation(Motion.resolve(Motion.slide)) { done = true }
            reset?.cancel()
            reset = Task {
                try? await Task.sleep(for: .seconds(1.2))
                if !Task.isCancelled { withAnimation(Motion.resolve(Motion.slide)) { done = false } }
            }
        }
    }
}
