import Foundation
import Testing
@testable import TinyAITool

/// 可以手动控制的引擎：测试决定什么时候出字、什么时候结束
private final class ScriptedEngine: ChatStreaming, @unchecked Sendable {
    var requests: [ChatRequest] = []
    var continuation: AsyncThrowingStream<StreamEvent, Error>.Continuation?
    var cancelled = 0

    func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        requests.append(request)
        return AsyncThrowingStream { c in
            self.continuation = c
            c.onTermination = { [weak self] reason in if case .cancelled = reason { self?.cancelled += 1 } }
        }
    }
}

@MainActor @Suite struct ChatSessionTests {
    private let engine = ScriptedEngine()
    private let store: ConversationStore
    private let config: ConfigStore
    private let session: ChatSession

    init() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tinyai-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = ConversationStore(directory: dir)
        config = ConfigStore(directory: dir)
        session = ChatSession(engine: engine, store: store, config: config)
        session.live.isImmediate = true
    }

    private func eventually(_ condition: () -> Bool, _ line: SourceLocation = #_sourceLocation) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(condition(), sourceLocation: line)
    }

    private func image() -> ImageAttachment { ImageAttachment(data: Data([1]), mimeType: "image/png", pixelWidth: 1, pixelHeight: 1) }

    private func ask(_ text: String, answer: String) async {
        session.setDraft(text)
        session.send()
        engine.continuation?.yield(.delta(answer))
        engine.continuation?.finish()
        await eventually { !session.isBusy }
    }

    @Test func sendStreamsAndCompletes() async {
        session.setDraft("  你好 ")
        #expect(session.canSend)
        session.send()
        #expect(session.isBusy && session.draft.isEmpty && session.activity == .busy)
        #expect(session.messages.map(\.role) == [.user, .assistant])
        #expect(session.messages[0].text == "你好" && session.messages[1].status == .waiting)
        #expect(engine.requests[0].messages.count == 1)
        engine.continuation?.yield(.delta("你"))
        engine.continuation?.yield(.delta("好呀"))
        await eventually { session.live.fullText == "你好呀" }
        #expect(session.messages[1].status == .streaming)
        engine.continuation?.finish()
        await eventually { !session.isBusy }
        #expect(session.messages[1].text == "你好呀" && session.messages[1].status == .complete)
        #expect(store.load(id: session.conversation.id)?.messages.last?.text == "你好呀")
    }

    /// 生成途中在别处删掉这段对话：写完也不能自己冒出来；接着提问才重新存
    @Test func deletedWhileAnsweringStaysDeleted() async {
        session.setDraft("问题")
        session.send()
        let id = session.conversation.id
        engine.continuation?.yield(.delta("一半"))
        await eventually { session.live.fullText == "一半" }
        store.delete(id: id)
        engine.continuation?.yield(.delta("另一半"))
        engine.continuation?.finish()
        await eventually { !session.isBusy }
        #expect(store.summaries.isEmpty)
        #expect(session.messages.last?.text == "一半另一半")
        await ask("再问", answer: "好")
        #expect(store.summaries.map(\.id) == [id])
    }

    /// 正在生成时退出：已经出来的文字要留下，下次打开算已停止
    @Test func quittingMidAnswerKeepsPartialText() async {
        session.setDraft("问题")
        session.send()
        engine.continuation?.yield(.delta("开头"))
        await eventually { session.live.fullText == "开头" }
        engine.continuation?.yield(.delta("，接着"))
        await eventually { session.live.fullText == "开头，接着" }
        session.saveBeforeQuit()
        let saved = store.load(id: session.conversation.id)?.messages.last
        #expect(saved?.text == "开头，接着" && saved?.status == .stopped)
    }

    /// 停止时一个字都没有：提问还给输入框，不留空回答
    @Test func stopBeforeFirstTokenReturnsQuestion() {
        session.addImages([image()])
        session.setDraft("问题")
        session.send()
        session.stop()
        #expect(!session.isBusy && session.messages.isEmpty)
        #expect(session.draft == "问题" && session.attachments.count == 1)
        #expect(store.load(id: session.conversation.id) == nil)
    }

    /// 重新生成后还没出字就停：原来的回答要回来，对话也不能从历史里消失
    @Test func stopRightAfterRegenerateKeepsOldAnswer() async {
        await ask("问题", answer: "旧回答")
        let before = session.conversation
        session.regenerate()
        session.stop()
        #expect(session.conversation == before && session.draft.isEmpty && !session.isBusy)
        #expect(store.load(id: before.id)?.messages.map(\.text) == ["问题", "旧回答"])
    }

    @Test func leavingRightAfterRegenerateKeepsOldAnswer() async {
        await ask("问题", answer: "旧回答")
        let id = session.conversation.id
        session.regenerate()
        session.saveBeforeQuit()
        #expect(store.load(id: id)?.messages.map(\.text) == ["问题", "旧回答"])
        session.newConversation()
        #expect(session.messages.isEmpty && !session.isBusy)
        #expect(store.load(id: id)?.messages.map(\.text) == ["问题", "旧回答"])
    }

    /// 改了提问重发，没出字就停：原来的问答都回来，改过的字留在输入框里继续改
    @Test func stopRightAfterEditKeepsOldMessages() async {
        await ask("一", answer: "1")
        await ask("二", answer: "2")
        session.beginEditing(session.messages[0])
        session.setDraft("改过的一")
        session.send()
        session.stop()
        #expect(session.messages.map(\.text) == ["一", "1", "二", "2"])
        #expect(session.draft == "改过的一" && session.editingMessageID == session.messages[0].id)
        #expect(store.load(id: session.conversation.id)?.messages.count == 4)
    }

    /// 出过字以后再停，就算新回答，不再退回旧的
    @Test func stopAfterFirstTokenKeepsNewAnswer() async {
        await ask("问题", answer: "旧回答")
        session.regenerate()
        engine.continuation?.yield(.delta("新"))
        await eventually { session.live.fullText == "新" }
        session.stop()
        #expect(session.messages.map(\.text) == ["问题", "新"])
    }

    /// 等首字时写好的下一句，停止后不能被上一条提问盖掉
    @Test func stopDoesNotOverwriteNewDraft() {
        session.setDraft("A")
        session.send()
        session.addImages([image()])
        session.setDraft("B")
        session.stop()
        #expect(session.draft == "B" && session.attachments.count == 1)
        #expect(session.messages.map(\.text) == ["A"])
        #expect(store.load(id: session.conversation.id)?.messages.count == 1)
    }

    /// 浮窗收起很久以后，从历史里点名打开的对话不能被当成过期换掉
    @Test(arguments: [true, false]) func openingFromHistoryNeverExpires(sameConversation: Bool) async {
        await ask("旧问题", answer: "旧回答")
        let id = session.conversation.id
        if !sameConversation { session.newConversation(); await ask("别的", answer: "别的") }
        session.panelWillShow()
        session.panelDidHide(at: Date().addingTimeInterval(-11 * 60))
        session.openConversation(id: id)
        session.panelWillShow()
        #expect(session.conversation.id == id && session.messages.first?.text == "旧问题")
    }

    @Test func staleConversationIsReplacedOnPlainOpen() async {
        await ask("旧问题", answer: "旧回答")
        session.panelWillShow()
        session.panelDidHide(at: Date().addingTimeInterval(-11 * 60))
        session.panelWillShow()
        #expect(session.messages.isEmpty)
    }

    @Test func stopKeepsPartialAnswer() async {
        session.setDraft("问题")
        session.send()
        engine.continuation?.yield(.delta("半截"))
        await eventually { session.live.fullText == "半截" }
        session.stop()
        #expect(session.messages.last?.text == "半截" && session.messages.last?.status == .stopped)
        await eventually { engine.cancelled == 1 }
    }

    @Test func failureKeepsPartialAnswerAndCanRetry() async {
        session.setDraft("问题")
        session.send()
        engine.continuation?.yield(.delta("半截"))
        engine.continuation?.finish(throwing: ChatFailure(message: "断网了", detail: nil, recovery: .retry))
        await eventually { !session.isBusy }
        #expect(session.messages.last?.text == "半截")
        #expect(session.messages.last?.status == .failed(ChatFailure(message: "断网了", detail: nil, recovery: .retry)))
        session.regenerate()
        #expect(session.messages.count == 2 && engine.requests.last?.messages.map(\.text) == ["问题"])
    }

    @Test func emptyAnswerIsAFailure() async {
        await ask("问题", answer: "")
        guard case .failed = session.messages.last?.status else { Issue.record("应当算失败"); return }
    }

    /// 选中文字：面板开着就追加，关着就开新对话
    @Test func capturedTextAppendsOnlyWhenOpen() async {
        session.apply(CapturedContext(text: "第一段\n"), panelWasOpen: false)
        #expect(session.draft == "第一段" && session.carryFlash == 1)
        session.apply(CapturedContext(text: "第二段"), panelWasOpen: true)
        #expect(session.draft == "第一段\n\n第二段")
        await ask("旧问题", answer: "旧回答")
        session.apply(CapturedContext(text: "新内容"), panelWasOpen: false)
        #expect(session.messages.isEmpty && session.draft == "新内容")
    }

    @Test func recentUnsentDraftIsKept() {
        session.panelWillShow()
        session.setDraft("写了一半")
        session.panelDidHide()
        session.apply(CapturedContext(text: "又选了一段"), panelWasOpen: false)
        #expect(session.draft == "写了一半\n\n又选了一段")
    }

    @Test func attachmentsAreCapped() {
        session.addImages((0..<8).map { _ in image() })
        #expect(session.attachments.count == 6 && session.notice != nil)
    }

    @Test func commandWithoutContentArmsThenSends() {
        let command = config.config.commands[0]
        session.run(command)
        #expect(session.armedCommand == command && session.messages.isEmpty)
        session.setDraft("hello")
        session.send()
        #expect(session.messages[0].text == command.prompt + "\n\n---\nhello")
        #expect(session.messages[0].displayText == "hello" && session.messages[0].commandLabel == command.label)
        #expect(session.armedCommand == nil)
    }

    @Test func commandActsOnLastAnswer() async {
        await ask("问题", answer: "一大段回答")
        session.run(config.config.commands[3])
        #expect(engine.requests.last?.messages.last?.text.hasSuffix("一大段回答") == true)
    }

    @Test func editingReplacesEverythingAfter() async {
        await ask("一", answer: "1")
        await ask("二", answer: "2")
        session.beginEditing(session.messages[0])
        #expect(session.draft == "一")
        session.setDraft("改过的一")
        session.send()
        #expect(session.messages.map(\.text) == ["改过的一", ""])
    }

    @Test func finishingWhileHiddenMarksUnread() async {
        session.panelWillShow()
        session.setDraft("问题")
        session.send()
        session.panelDidHide()
        engine.continuation?.yield(.delta("好"))
        engine.continuation?.finish()
        await eventually { !session.isBusy }
        #expect(session.activity == .unread)
        session.panelWillShow()
        #expect(session.activity == .idle && session.messages.count == 2)
    }

    /// 回答途中开新对话：旧对话保留已出来的部分，迟到的字不会写进新对话
    @Test func newConversationMidAnswer() async {
        session.setDraft("问题")
        session.send()
        let old = session.conversation.id
        engine.continuation?.yield(.delta("半截"))
        await eventually { session.live.fullText == "半截" }
        session.newConversation()
        engine.continuation?.yield(.delta("迟到"))
        try? await Task.sleep(for: .milliseconds(30))
        #expect(session.messages.isEmpty && !session.isBusy)
        #expect(store.load(id: old)?.messages.last?.text == "半截")
    }

    @Test func recallLastQuestionOnlyWhenEmpty() async {
        await ask("上一个问题", answer: "答")
        #expect(session.recallLastQuestion() && session.draft == "上一个问题")
        #expect(!session.recallLastQuestion())
    }
}

@MainActor @Suite struct LiveAnswerTests {
    @Test func releasesEverythingInOrder() async {
        let live = LiveAnswer()
        live.begin(messageID: "a")
        let text = String(repeating: "一段中文 and English 👨‍👩‍👧 ", count: 20)
        for chunk in DemoChatEngine.chunks(text) { live.append(chunk) }
        #expect(live.text.count < text.count && live.fullText == text)
        await live.finish()
        #expect(live.text == text)
    }

    @Test func resetReleasesWaiters() async {
        let live = LiveAnswer()
        live.begin(messageID: "a")
        live.append(String(repeating: "字", count: 5000))
        let waiting = Task { await live.finish() }
        await Task.yield()
        live.reset()
        await waiting.value
        #expect(live.text.isEmpty)
    }
}
