import AppKit
import Observation

/// 浮窗里的一段对话 + 正在写的草稿。界面只读它、只调它的方法。
@MainActor
@Observable
final class ChatSession {
    static let maxImages = 6
    /// 收起超过这么久、对话也结束了，再打开就是新对话
    static let staleAfter: TimeInterval = 10 * 60
    /// 收起后这段时间内，没发出去的草稿还能继续追加
    static let draftKeep: TimeInterval = 2 * 60

    enum Activity: Equatable { case idle, busy, unread }

    private(set) var conversation = Conversation()
    let live = LiveAnswer()

    /// 输入框文字。用户打字由输入框写回；程序改写用 `setDraft`，会带上光标到末尾
    var draft = ""
    private(set) var draftRevision = 0
    private(set) var attachments: [ImageAttachment] = []
    /// 选好了指令、等用户输入内容
    private(set) var armedCommand: QuickCommand?
    /// 正在改哪一条提问；发送时从那里重来
    private(set) var editingMessageID: String?
    /// 从别处带入内容时 +1，输入框亮一下
    private(set) var carryFlash = 0
    /// 输入区的一句话提示，自动消失
    private(set) var notice: String?

    var webSearch = false
    private(set) var isBusy = false
    private(set) var hasUnread = false

    @ObservationIgnored private let engine: ChatStreaming
    @ObservationIgnored private let store: ConversationStore
    @ObservationIgnored private let config: ConfigStore
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private var hiddenAt: Date?
    /// 重新生成、改提问会先删掉后面的消息。新回答一个字都没出来就停下时，靠它恢复原样
    @ObservationIgnored private var undo: Undo?
    @ObservationIgnored private(set) var isPanelVisible = false

    private struct Undo {
        var conversation: Conversation
        /// 正在改的那条提问；重新生成时为 nil
        var editingID: String?
    }

    /// 面板收起期间回答写完了
    @ObservationIgnored var onFinishedInBackground: (() -> Void)?

    init(engine: ChatStreaming, store: ConversationStore, config: ConfigStore) {
        self.engine = engine
        self.store = store
        self.config = config
        webSearch = config.config.activeProfile?.enableWebSearchByDefault ?? false
    }

    var messages: [ChatMessage] { conversation.messages }
    var activity: Activity { isBusy ? .busy : (hasUnread ? .unread : .idle) }
    var canSend: Bool { !isBusy && (!draft.trimmed.isEmpty || !attachments.isEmpty) }
    var hasDraft: Bool { !draft.trimmed.isEmpty || !attachments.isEmpty }
    var profile: APIProfile? { config.config.activeProfile }
    var supportsWebSearch: Bool { profile.map { $0.provider != .openai } ?? false }
    var lastAnswer: ChatMessage? { messages.last { $0.role == .assistant && !$0.text.isEmpty } }

    // MARK: - 面板开合

    func panelWillShow() {
        isPanelVisible = true
        live.isImmediate = false
        hasUnread = false
        if let hiddenAt, !isBusy, !messages.isEmpty, !hasDraft, Date().timeIntervalSince(hiddenAt) > Self.staleAfter {
            startNewConversation()
        }
    }

    func panelDidHide(at time: Date = Date()) {
        isPanelVisible = false
        hiddenAt = time
        live.isImmediate = true
        live.flush()
    }

    // MARK: - 草稿

    func setDraft(_ text: String) {
        draft = text
        draftRevision += 1
    }

    @discardableResult
    func addImages(_ images: [ImageAttachment]) -> Bool {
        guard !images.isEmpty else { return false }
        let room = Self.maxImages - attachments.count
        attachments.append(contentsOf: images.prefix(max(0, room)))
        if images.count > room { show(notice: "一次最多带 \(Self.maxImages) 张图") }
        return room > 0
    }

    func removeImage(id: String) { attachments.removeAll { $0.id == id } }

    func show(notice text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.4))
            if !Task.isCancelled { self?.notice = nil }
        }
    }

    /// 带入选中文字 / 截图。面板开着，或刚收起且草稿没发 → 追加；否则开新对话。
    func apply(_ context: CapturedContext, panelWasOpen: Bool) {
        let recentDraft = messages.isEmpty && hasDraft
            && (hiddenAt.map { Date().timeIntervalSince($0) < Self.draftKeep } ?? false)
        if !panelWasOpen && !recentDraft && !context.isEmpty {
            startNewConversation()
            clearDraft()
        }
        if let text = context.text?.trimmed, !text.isEmpty {
            let existing = draft.trimmingTrailingWhitespace
            setDraft(existing.isEmpty ? text : existing + "\n\n" + text)
            carryFlash += 1
        }
        addImages(context.images)
        if let id = context.autoCommandId, let command = config.config.commands.first(where: { $0.id == id }) {
            run(command)
        }
    }

    /// 输入框为空时按 ↑
    func recallLastQuestion() -> Bool {
        guard draft.isEmpty, attachments.isEmpty else { return false }
        let own = messages.last { $0.role == .user }
        guard let last = own ?? store.summaries.first.flatMap({ store.load(id: $0.id) })?.messages.last(where: { $0.role == .user })
        else { return false }
        setDraft(last.displayText ?? last.text)
        return true
    }

    private func clearDraft() {
        setDraft("")
        attachments = []
        armedCommand = nil
        editingMessageID = nil
    }

    // MARK: - 指令

    /// 有内容就直接发；没内容时，对话里有回答就作用在回答上，否则先「装上」等输入。
    func run(_ command: QuickCommand) {
        guard !isBusy else { return }
        let body = draft.trimmed
        if body.isEmpty && attachments.isEmpty {
            if let answer = lastAnswer {
                submit(text: PromptBuilder.compose(command: command, body: answer.text), display: "上一条回答", command: command)
            } else {
                armedCommand = armedCommand?.id == command.id ? nil : command
            }
            return
        }
        submit(text: PromptBuilder.compose(command: command, body: body), display: body, command: command)
    }

    func disarmCommand() { armedCommand = nil }

    // MARK: - 发送

    func send() {
        guard canSend else { return }
        if let armedCommand {
            run(armedCommand)
            return
        }
        let text = draft.trimmed
        submit(text: text.isEmpty ? "请解释或分析这张图。" : text, display: text, command: nil)
    }

    private func submit(text: String, display: String, command: QuickCommand?) {
        guard let profile else {
            show(notice: "还没有可用的模型，先去设置里选一个")
            return
        }
        undo = nil
        if let editingMessageID, let i = messages.firstIndex(where: { $0.id == editingMessageID }) {
            undo = Undo(conversation: conversation, editingID: editingMessageID)
            conversation.messages.removeSubrange(i...)
        }
        conversation.messages.append(ChatMessage(
            role: .user, text: text, displayText: display == text ? nil : display,
            commandLabel: command?.label, images: attachments
        ))
        clearDraft()
        ask(profile: profile, webSearch: supportsWebSearch && (webSearch || command?.autoWebSearch == true))
    }

    private func ask(profile: APIProfile, webSearch: Bool) {
        let history = conversation.messages
        let answer = ChatMessage(role: .assistant, text: "", modelName: profile.model, status: .waiting)
        conversation.messages.append(answer)
        conversation.updatedAt = Date()
        isBusy = true
        hasUnread = false
        live.begin(messageID: answer.id)
        store.save(conversation)

        let request = ChatRequest(profile: profile, systemPrompt: config.config.systemPrompt, messages: history, webSearch: webSearch)
        let stream = engine.stream(request)
        task = Task { [weak self] in
            var failure: ChatFailure?
            do {
                for try await event in stream {
                    guard let self, !Task.isCancelled else { return }
                    self.receive(event, for: answer.id)
                }
            } catch is CancellationError {
                return
            } catch let error as ChatFailure {
                failure = error
            } catch {
                failure = ChatFailure(message: "没有收到完整的回答。", detail: error.localizedDescription, recovery: .retry)
            }
            guard !Task.isCancelled, let self else { return }
            await self.live.finish()
            guard !Task.isCancelled else { return }
            if failure == nil && self.live.fullText.trimmed.isEmpty {
                failure = ChatFailure(message: "模型没有返回内容。", detail: nil, recovery: .retry)
            }
            self.complete(answer.id, status: failure.map { .failed($0) } ?? .complete)
        }
    }

    private func receive(_ event: StreamEvent, for id: String) {
        switch event {
        case .delta(let text):
            live.append(text)
            update(id) { if $0.status == .waiting { $0.status = .streaming } }
            if Date().timeIntervalSince(lastSave) > 1.5 { checkpoint(id) }
        case .sources(let sources):
            update(id) { $0.sources = sources }
        }
    }

    /// 流式途中存一次，崩溃也不丢
    private func checkpoint(_ id: String) {
        lastSave = Date()
        var copy = conversation
        if let i = copy.messages.firstIndex(where: { $0.id == id }) {
            copy.messages[i].text = live.fullText
            copy.messages[i].status = .stopped
        }
        saveUnlessDeleted(copy)
    }

    /// 退出时正在生成：把已经出来的部分记下
    func saveBeforeQuit() {
        guard isBusy, let id = live.messageID else { return }
        if let undo, live.fullText.trimmed.isEmpty { saveUnlessDeleted(undo.conversation) } else { checkpoint(id) }
    }

    /// 生成途中对话可能在别处被删了。这时不能写回去，否则删掉的对话会自己冒出来；
    /// 用户在这段对话里继续提问时才重新存。
    private func saveUnlessDeleted(_ conversation: Conversation) {
        guard store.summaries.contains(where: { $0.id == conversation.id }) else { return }
        store.save(conversation)
    }

    private func complete(_ id: String, status: MessageStatus) {
        let text = live.fullText
        update(id) {
            $0.text = text
            $0.status = status
        }
        live.reset()
        task = nil
        undo = nil
        isBusy = false
        conversation.updatedAt = Date()
        saveUnlessDeleted(conversation)
        // 存储层会补标题，拿回来保持一致
        if conversation.title.isEmpty, let title = store.summaries.first(where: { $0.id == conversation.id })?.title {
            conversation.title = title
        }
        if !isPanelVisible {
            hasUnread = true
            onFinishedInBackground?()
        }
    }

    private func update(_ id: String, _ change: (inout ChatMessage) -> Void) {
        guard let i = conversation.messages.lastIndex(where: { $0.id == id }) else { return }
        var m = conversation.messages[i]
        change(&m)
        if m != conversation.messages[i] { conversation.messages[i] = m }
    }

    // MARK: - 对话操作

    func stop() {
        guard isBusy, let id = live.messageID else { return }
        task?.cancel()
        live.flush()
        if live.text.trimmed.isEmpty {
            // 一个字都没出来：撤掉空回答，把提问还给输入框。
            // 等的时候输入框里已经写了别的，就不动它，提问留在对话里
            conversation.messages.removeAll { $0.id == id }
            let question = conversation.messages.last.flatMap { $0.role == .user ? $0 : nil }
            if let undo {
                conversation = undo.conversation
                if let editing = undo.editingID, let question, !hasDraft {
                    restore(question)
                    editingMessageID = editing
                }
            } else if let question, !hasDraft {
                conversation.messages.removeLast()
                restore(question)
            }
            live.reset()
            task = nil
            undo = nil
            isBusy = false
            if conversation.messages.isEmpty { store.delete(id: conversation.id) } else { saveUnlessDeleted(conversation) }
        } else {
            complete(id, status: .stopped)
        }
    }

    func regenerate() {
        guard !isBusy, let profile, let i = messages.lastIndex(where: { $0.role == .user }) else { return }
        undo = Undo(conversation: conversation)
        conversation.messages.removeSubrange((i + 1)...)
        let auto = messages[i].commandLabel.flatMap { label in config.config.commands.first { $0.label == label } }?.autoWebSearch == true
        ask(profile: profile, webSearch: supportsWebSearch && (webSearch || auto))
    }

    func beginEditing(_ message: ChatMessage) {
        guard !isBusy, message.role == .user else { return }
        restore(message)
        editingMessageID = message.id
    }

    func cancelEditing() {
        guard editingMessageID != nil else { return }
        clearDraft()
    }

    private func restore(_ message: ChatMessage) {
        attachments = message.images
        armedCommand = message.commandLabel.flatMap { label in config.config.commands.first { $0.label == label } }
        setDraft(message.displayText ?? message.text)
    }

    /// ⌘N：有对话就开新的（草稿留着）；已经是空对话就清空草稿
    func newConversation() {
        if messages.isEmpty { clearDraft() } else { startNewConversation() }
    }

    /// 丢下正在生成的回答去做别的：保留已出来的部分，不动输入框
    private func abandon() {
        guard isBusy, let id = live.messageID else { return }
        task?.cancel()
        live.flush()
        if let undo, live.text.trimmed.isEmpty {
            conversation = undo.conversation
            live.reset()
            task = nil
            self.undo = nil
            isBusy = false
            saveUnlessDeleted(conversation)
        } else {
            complete(id, status: .stopped)
        }
        hasUnread = false
    }

    private func startNewConversation() {
        abandon()
        editingMessageID = nil
        conversation = Conversation()
        hasUnread = false
    }

    func openConversation(id: String) {
        // 用户点名要这一段，不管浮窗收起多久都不能再换成新对话
        if id == conversation.id { hiddenAt = nil }
        guard id != conversation.id, let loaded = store.load(id: id) else { return }
        hiddenAt = nil
        abandon()
        editingMessageID = nil
        conversation = loaded
        // 上次异常退出留下的「进行中」当作已停止
        for i in conversation.messages.indices where [.waiting, .streaming].contains(conversation.messages[i].status) {
            conversation.messages[i].status = .stopped
        }
    }

    func selectProfile(id: String) {
        guard config.config.activeProfileId != id else { return }
        config.mutate { $0.activeProfileId = id }
        webSearch = profile?.enableWebSearchByDefault ?? false
    }

    func copyLastAnswer() -> Bool {
        guard let answer = lastAnswer else { return false }
        Self.copy(answer.text)
        return true
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmingTrailingWhitespace: String {
        var s = self
        while let c = s.last, c.isWhitespace { s.removeLast() }
        return s
    }
}
