import SwiftUI

/// 浮窗的界面状态（和对话内容无关的部分）
@MainActor
@Observable
final class PanelUI {
    enum Popover: Equatable { case models, history, commands }
    enum Anchor: Hashable { case models, history, composer, settings }

    nonisolated static let stageSpace = "stage"
    static let headerHeight: CGFloat = 46
    static let minWidth: CGFloat = 400
    static let maxWidth: CGFloat = 720

    private(set) var popover: Popover?
    var isPinned = false
    /// 键盘选中的行（指令菜单、历史、模型共用）
    var selection = 0
    var historyQuery = ""
    /// 顶部轻提示
    private(set) var toast: String?
    /// 轻提示上的「撤销」
    private(set) var toastUndo: (() -> Void)?

    /// 内容宽度 = 面板宽度
    var width: CGFloat = 460
    /// 量出来的高度
    var footerHeight: CGFloat = 0
    var messagesHeight: CGFloat = 0

    /// 各控件在舞台里的位置，弹出层从这里长出来
    var anchors: [Anchor: CGRect] = [:]
    var attachmentFrames: [String: CGRect] = [:]
    /// 正在飞过来的截图，到位前附件位先空着
    var flying: Set<String> = []
    var isDropTarget = false
    /// 按住 ⌘ 时快捷指令上显示数字键
    var isCommandHeld = false
    /// 正在原地放大看的图
    private(set) var zoomed: ZoomedImage?
    private(set) var flights: [ImageFlight] = []
    /// 历史全文搜索的结果；nil = 没在搜
    var historyResults: [ConversationSummary]?
    /// 面板最高能到多少（屏幕可用高度的 72%）
    var maxHeight: CGFloat = 640

    /// 键盘还给输入框
    @ObservationIgnored var onPopoverClosed: (() -> Void)?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    func toggle(_ p: Popover) { popover == p ? closePopover() : open(p) }

    func open(_ p: Popover) {
        selection = 0
        historyQuery = ""
        withAnimation(Motion.resolve(Motion.popIn)) { popover = p }
    }

    func closePopover() {
        guard popover != nil else { return }
        withAnimation(Motion.isReduced ? Motion.reduced : Motion.popOut) { popover = nil }
        onPopoverClosed?()
    }

    // MARK: 图片

    func zoom(_ image: ImageAttachment, from rect: CGRect) {
        withAnimation(Motion.resolve(Motion.zoom)) { zoomed = ZoomedImage(image: image, from: rect) }
    }

    func closeZoom() {
        guard zoomed != nil else { return }
        withAnimation(Motion.resolve(Motion.zoomOut)) { zoomed = nil }
    }

    func fly(_ flight: ImageFlight) {
        flying.insert(flight.id)
        flights.append(flight)
    }

    func landed(_ id: String) {
        flying.remove(id)
        flights.removeAll { $0.id == id }
    }

    func show(toast text: String, undo: (() -> Void)? = nil) {
        withAnimation(Motion.resolve(Motion.popIn)) {
            toast = text
            toastUndo = undo
        }
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(undo == nil ? 1.6 : 5))
            guard !Task.isCancelled else { return }
            self?.dismissToast()
        }
    }

    /// 上一次用键盘移动选中项时鼠标在哪
    @ObservationIgnored var mouseAtKeyPress: CGPoint?

    func dismissToast() {
        toastTask?.cancel()
        withAnimation(Motion.popOut) {
            toast = nil
            toastUndo = nil
        }
    }
}

/// 点开放大的图，`from` 是缩略图在舞台里的位置
struct ZoomedImage: Equatable {
    var image: ImageAttachment
    var from: CGRect
}

/// 截图从屏幕原位置飞进附件位
struct ImageFlight: Identifiable, Equatable {
    var id: String
    var image: CGImage
    var from: CGRect
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
}

/// 浮窗里的按钮能触发的、超出对话本身的动作
@MainActor
struct PanelActions {
    var close: () -> Void = {}
    var togglePin: () -> Void = {}
    var openSettings: (MainPage) -> Void = { _ in }
    var startScreenshot: () -> Void = {}
    var pickImages: () -> Void = {}
    var focusInput: () -> Void = {}
    var dragBegan: () -> Void = {}
    var dragMoved: () -> Void = {}
    var dragEnded: () -> Void = {}
    /// 拖左右边 / 下角改宽度：哪一边、从按下起的横向位移
    var resizeWidth: (HorizontalEdge, CGFloat) -> Void = { _, _ in }
    var resizeEnded: () -> Void = {}
}

/// 一次注入，视图里用 `@Environment(PanelContext.self)`
@MainActor
@Observable
final class PanelContext {
    let session: ChatSession
    let ui: PanelUI
    let motion: PanelMotion
    let store: ConversationStore
    let config: ConfigStore
    @ObservationIgnored var actions = PanelActions()
    @ObservationIgnored weak var textView: DraftTextView?

    init(session: ChatSession, ui: PanelUI, motion: PanelMotion, store: ConversationStore, config: ConfigStore) {
        self.session = session
        self.ui = ui
        self.motion = motion
        self.store = store
        self.config = config
    }

    var textSize: Double { config.config.textSize }

    /// 指令菜单：草稿以 / 开头且还没打空格
    var slashQuery: String? {
        let d = session.draft
        guard d.hasPrefix("/"), !d.contains(where: \.isWhitespace) else { return nil }
        return String(d.dropFirst())
    }

    var slashMatches: [QuickCommand] {
        slashQuery.map { CommandMatcher.match($0, in: config.config.commands) } ?? []
    }

    func deleteConversation(_ row: ConversationSummary) {
        guard let backup = store.load(id: row.id) else { return }
        store.delete(id: row.id)
        ui.historyResults?.removeAll { $0.id == row.id }
        ui.selection = max(0, min(ui.selection, historyRows.count - 1))
        ui.show(toast: "已删除「\(row.title.isEmpty ? "未命名" : row.title)」") { [weak self] in
            self?.store.save(backup)
        }
    }

    func choose(_ command: QuickCommand) {
        ui.closePopover()
        if slashQuery != nil { session.setDraft("") }
        session.run(command)
        actions.focusInput()
    }
}
