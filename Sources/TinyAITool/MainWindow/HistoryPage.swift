import ImageIO
import QuickLook
import SwiftUI

struct HistoryPage: View {
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        @Bindable var history = model.history
        VStack(spacing: 0) {
            PageHeader(title: MainPage.history.title) {
                if history.total > 0 {
                    SearchField(placeholder: "搜标题、问题和回答", text: $history.query, onDown: {
                        history.listHasKeys = true
                        history.move(history.selectedID == nil ? 1 : 0)
                    }, wantsFocus: $history.wantsSearchFocus)
                    .frame(maxWidth: 230)
                    AnchoredButton(style: ThinGlassButtonStyle(shape: .circle), action: model.askRemoveAllConversations(anchor:)) {
                        Image(systemName: "trash").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.textSecondary).frame(width: 28, height: 28)
                    }
                    .help("清空全部对话")
                    .accessibilityLabel("清空全部对话")
                }
            }
            .padding(.horizontal, Metrics.pagePadding)
            content.padding(.horizontal, 12).padding(.bottom, 10)
        }
        .onChange(of: history.selectedSummary) { history.followStore() }
    }

    @ViewBuilder private var content: some View {
        if model.history.total == 0 {
            EmptyHint(symbol: "bubble.left.and.bubble.right", title: "还没有对话", detail: "问过的都会留在这里，随时翻出来接着问。") {
                Button("打开浮窗问一句") { model.actions.openPanel() }.buttonStyle(CapsuleButtonStyle(kind: .tinted))
            }
            .contentBlock()
            .padding(.horizontal, Metrics.pagePadding - 12)
            .padding(.bottom, 12)
            .staggerIn(0)
        } else {
            HStack(spacing: 10) {
                ConversationList().frame(minWidth: 186, idealWidth: 232, maxWidth: 232).staggerIn(0)
                ConversationDetail().frame(maxWidth: .infinity, maxHeight: .infinity).staggerIn(1)
            }
        }
    }
}

// MARK: - 左边列表

private struct ConversationList: View {
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        let history = model.history
        let groups = history.groups
        if groups.isEmpty {
            EmptyHint(symbol: "magnifyingglass", title: "没找到", detail: "换个词试试，标题、问题和回答里的字都能搜。") {
                Button("清空搜索") { history.query = "" }.buttonStyle(CapsuleButtonStyle(kind: .tinted))
            }
        } else {
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(groups) { group in
                            HStack(spacing: 4) {
                                if group.kind == .pinned { Image(systemName: "pin.fill").font(.system(size: 8.5)) }
                                Text(group.kind.rawValue)
                            }
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textMuted)
                            .padding(.leading, 11)
                            .padding(.top, group.id == groups.first?.id ? 2 : 12)
                            .padding(.bottom, 3)
                            .accessibilityAddTraits(.isHeader)
                            ForEach(group.items) { item in
                                ConversationRow(item: item, isOn: item.id == history.selectedID, hasKeys: history.listHasKeys, query: history.results == nil ? "" : history.query)
                                    .id(item.id)
                                    .transition(.opacity)
                            }
                        }
                    }
                    .padding(.horizontal, 3)
                    .padding(.bottom, 12)
                    .animation(Motion.resolve(Motion.layout), value: groups)
                }
                .slimScroller()
                .fadeEdges(top: (0, 6), bottom: 18)
                .onChange(of: history.selectedID) { _, id in
                    if history.listHasKeys, let id { withAnimation(Motion.hoverIn) { scroller.scrollTo(id) } }
                }
            }
        }
    }
}

private struct ConversationRow: View {
    let item: ConversationSummary
    let isOn: Bool
    let hasKeys: Bool
    let query: String
    @Environment(MainWindowModel.self) private var model
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous)
        Button {
            model.history.listHasKeys = true
            model.history.select(item.id)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(marked(item.title.isEmpty ? "没有标题的对话" : item.title)).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                    Spacer(minLength: 4)
                    if item.hasImage { Image(systemName: "photo").font(.system(size: 9.5, weight: .medium)).foregroundStyle(Theme.textMuted).accessibilityLabel("有图片") }
                    Text(HistoryGroup.timeLabel(item.updatedAt)).font(.system(size: 10.5)).monospacedDigit().foregroundStyle(Theme.textMuted).fixedSize()
                }
                Text(marked(item.preview.replacingOccurrences(of: "\n", with: " "))).font(.system(size: 11)).foregroundStyle(Theme.textMuted).lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(height: 48)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    shape.fill(Theme.thinGlass).opacity(hovering && !isOn ? 0.5 : 0)
                    LensGlass(shape: shape, ring: hasKeys).opacity(isOn ? 1 : 0)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(QuietPressStyle())
        .animation(hovering ? Motion.hoverIn : Motion.hoverOut, value: hovering)
        .animation(Motion.hoverIn, value: isOn)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("在浮窗里继续", systemImage: "arrow.up.forward.app") { model.continueInPanel(item.id) }
            Button(item.isPinned ? "取消钉住" : "钉住", systemImage: item.isPinned ? "pin.slash" : "pin") { model.history.setPinned(!item.isPinned, item.id) }
            Button("改名", systemImage: "pencil") {
                model.history.select(item.id)
                model.history.isRenaming = true
            }
            Divider()
            Button("删除", systemImage: "trash", role: .destructive) { model.removeConversation(item.id) }
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// 搜到的字用蓝色标出来
    private func marked(_ s: String) -> AttributedString {
        var a = AttributedString(s)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return a }
        var from = a.startIndex
        while from < a.endIndex, let r = a[from...].range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) {
            a[r].foregroundColor = Theme.accentInk
            a[r].font = .system(size: 12, weight: .semibold)
            from = r.upperBound
        }
        return a
    }
}

// MARK: - 右边详情

private struct ConversationDetail: View {
    @Environment(MainWindowModel.self) private var model

    var body: some View {
        ZStack {
            Color.clear.contentBlock()
            if let c = model.history.conversation {
                VStack(spacing: 0) {
                    DetailHeader(conversation: c)
                    Rectangle().fill(Theme.line).frame(height: 0.5)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            ForEach(c.messages) { MessageView(message: $0, textSize: model.config.textSize) }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .slimScroller()
                    .id(c.id)
                    .transition(.asymmetric(insertion: .opacity.animation(Motion.resolve(Motion.content)), removal: .identity))
                }
                .clipShape(.rect(cornerRadius: Theme.radiusBlock, style: .continuous))
            } else if !model.history.groups.isEmpty {
                // 什么都没搜到时左边已经说了，这里留空
                EmptyHint(symbol: "text.bubble", title: "选一段对话", detail: "左边点一段，这里显示完整内容。")
            }
        }
    }
}

private struct DetailHeader: View {
    let conversation: Conversation
    @Environment(MainWindowModel.self) private var model
    @FocusState private var naming: Bool

    var body: some View {
        @Bindable var history = model.history
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                if history.isRenaming {
                    TextField("标题", text: $history.newTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .semibold))
                        .focused($naming)
                        .onSubmit { history.commitRename() }
                        .onExitCommand { history.isRenaming = false }
                        .padding(.horizontal, 7)
                        .frame(height: 27)
                        .modifier(FieldChrome(focused: naming, radius: 7))
                        .padding(.leading, -7)
                        .onAppear { naming = true }
                        .onChange(of: naming) { _, on in if !on { history.commitRename() } }
                } else {
                    Text(conversation.displayTitle).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                        .frame(height: 27)
                        .onTapGesture(count: 2) { history.isRenaming = true }
                        .help("连点两下改名")
                }
                Spacer(minLength: 8)
                Button("接着问") { model.continueInPanel(conversation.id) }
                    .buttonStyle(CapsuleButtonStyle(kind: .prominent))
                    .help("在浮窗里继续这段对话")
            }
            HStack(spacing: 2) {
                // 窄了先省掉模型名，不把一句话拦腰截断
                ViewThatFits(in: .horizontal) {
                    ForEach(metaChoices, id: \.self) { Text($0).lineLimit(1) }
                }
                .font(.system(size: 11)).foregroundStyle(Theme.textMuted)
                Spacer(minLength: 10)
                GlassIconButton(symbol: conversation.isPinned ? "pin.fill" : "pin", help: conversation.isPinned ? "取消钉住" : "钉住，一直排在最前面", isOn: conversation.isPinned, size: 26, symbolSize: 12) {
                    history.setPinned(!conversation.isPinned, conversation.id)
                }
                GlassIconButton(symbol: "pencil", help: "改名", size: 26, symbolSize: 12) { history.isRenaming = true }
                GlassIconButton(symbol: "doc.on.doc", help: "复制全部", size: 26, symbolSize: 12) { model.copy(conversation.transcript, note: "已复制整段对话") }
                GlassIconButton(symbol: "trash", help: "删除", size: 26, symbolSize: 12) { model.removeConversation(conversation.id) }
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .padding(.top, 11)
        .padding(.bottom, 8)
    }

    private var metaChoices: [String] {
        let asked = conversation.messages.filter { $0.role == .user }.count
        let time = HistoryGroup.timeLabel(conversation.updatedAt)
        let short = "\(time) · \(asked) 个问题"
        guard let name = conversation.messages.compactMap(\.modelName).last else { return [short, time] }
        return ["\(short) · \(name)", short, time]
    }
}

private struct MessageView: View {
    let message: ChatMessage
    let textSize: Double
    @Environment(\.openURL) private var openURL

    var body: some View {
        if message.role == .user { question } else { answer }
    }

    private var question: some View {
        HStack {
            Spacer(minLength: 40)
            VStack(alignment: .trailing, spacing: 7) {
                if !message.images.isEmpty {
                    HStack(spacing: 6) { ForEach(message.images) { Thumbnail(image: $0) } }
                }
                let text = message.displayText ?? message.text
                if !text.isEmpty || message.commandLabel != nil {
                    VStack(alignment: .leading, spacing: 5) {
                        if let label = message.commandLabel {
                            Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accentInk)
                        }
                        if !text.isEmpty, text != message.commandLabel {
                            Text(text).font(Theme.body(textSize)).foregroundStyle(Theme.text).lineSpacing(3).textSelection(.enabled)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Theme.slot, in: .rect(cornerRadius: 14, style: .continuous))
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("提问")
    }

    private var answer: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !message.text.isEmpty { MarkdownView(text: message.text, textSize: textSize).foregroundStyle(Theme.text) }
            switch message.status {
            case .stopped: Text("回答到这里被停下了").font(Theme.caption).foregroundStyle(Theme.textMuted)
            case .failed(let f): InlineNote(text: f.message, symbol: "exclamationmark.triangle", color: Theme.bad)
            default: EmptyView()
            }
            if !message.sources.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(Array(message.sources.enumerated()), id: \.offset) { i, s in
                        Button { if let url = s.webURL, !AppEnvironment.isDemo { openURL(url) } } label: {
                            HStack(spacing: 5) {
                                Text("\(i + 1)").font(.system(size: 9.5, weight: .bold, design: .rounded)).foregroundStyle(Theme.textMuted)
                                Text(s.title.isEmpty ? s.url : s.title).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                            }
                            .padding(.horizontal, 9)
                            .frame(maxWidth: 220)
                            .frame(height: 23)
                            .fixedSize(horizontal: true, vertical: false)
                        }
                        .buttonStyle(ThinGlassButtonStyle(shape: .capsule, restingFill: true))
                        .help(s.url)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("回答")
    }
}

/// 图片缩略图：后台解码，点开用快速查看放大
private struct Thumbnail: View {
    let image: ImageAttachment
    @State private var picture: CGImage?
    @State private var preview: URL?

    var body: some View {
        let ratio = CGFloat(image.pixelWidth) / CGFloat(max(image.pixelHeight, 1))
        let height: CGFloat = 104
        let width = min(max(height * ratio, 60), 210)
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        Button(action: open) {
            ZStack {
                shape.fill(Theme.slot)
                if let picture {
                    Image(decorative: picture, scale: 2).resizable().aspectRatio(contentMode: .fill).transition(.opacity)
                }
            }
            .frame(width: width, height: height)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.line, lineWidth: 0.5))
            .contentShape(shape)
        }
        .buttonStyle(QuietPressStyle())
        .help("点开放大")
        .accessibilityLabel(image.source.map { "图片，来自\($0)" } ?? "图片")
        .quickLookPreview($preview)
        .onChange(of: preview) { old, new in
            // 看完就删，不在临时目录里留副本
            if new == nil, let old { try? FileManager.default.removeItem(at: old) }
        }
        .task(id: image.id) {
            if let hit = ThumbnailCache.shared.get(image.id) { picture = hit; return }
            let data = image.data
            let made = await Task.detached(priority: .userInitiated) { ThumbnailCache.make(data) }.value
            guard let made else { return }
            ThumbnailCache.shared.set(image.id, made)
            withAnimation(Motion.content) { picture = made }
        }
    }

    private func open() {
        guard !AppEnvironment.isDemo else { return }
        let ext = image.mimeType == "image/jpeg" ? "jpg" : "png"
        do {
            let url = try ImagePreviewFiles.make(name: "\(image.id).\(ext)")
            if !FileManager.default.fileExists(atPath: url.path) { try image.data.write(to: url) }
            preview = url
        } catch { NSLog("TinyAITool: 放大图片失败 \(error)") }
    }
}

/// 快速查看只认文件，所以放大时要写一份临时副本。关掉预览、删除对话、下次启动时都会清掉
enum ImagePreviewFiles {
    static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TinyAITool-previews", isDirectory: true)

    static func make(name: String) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return directory.appendingPathComponent(name)
    }

    static func clear() { try? FileManager.default.removeItem(at: directory) }
}

@MainActor
private final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, CGImage>()
    init() { cache.countLimit = 80 }

    func get(_ id: String) -> CGImage? { cache.object(forKey: id as NSString) }
    func set(_ id: String, _ image: CGImage) { cache.setObject(image, forKey: id as NSString) }

    nonisolated static func make(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 480
        ] as CFDictionary)
    }
}
