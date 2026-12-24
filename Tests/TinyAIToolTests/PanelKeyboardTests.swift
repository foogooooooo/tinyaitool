import AppKit
import Testing
@testable import TinyAITool

private struct SilentEngine: ChatStreaming {
    func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> { AsyncThrowingStream { _ in } }
}

@MainActor @Suite struct PanelKeyboardTests {
    private let panel: PanelContext
    private let closed = Box()

    @MainActor final class Box { var closes = 0; var pins = 0; var pages: [MainPage] = [] }

    init() {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tinyai-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let config = ConfigStore(directory: dir), store = ConversationStore(directory: dir)
        panel = PanelContext(session: ChatSession(engine: SilentEngine(), store: store, config: config),
                             ui: PanelUI(), motion: PanelMotion(), store: store, config: config)
        let box = closed
        panel.actions = PanelActions(close: { box.closes += 1 }, togglePin: { box.pins += 1 }, openSettings: { box.pages.append($0) })
    }

    private func key(_ chars: String, code: UInt16 = 0, _ flags: NSEvent.ModifierFlags) -> Bool {
        panel.handleKeyEquivalent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                                   context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!)
    }

    private func input() -> (DraftTextView, ComposerTextView.Coordinator) {
        let view = ComposerTextView(panel: panel, textSize: 13.5, maxHeight: 168, height: .constant(20), isEmpty: .constant(true))
        let c = view.makeCoordinator()
        let text = DraftTextView(usingTextLayoutManager: true)
        text.frame = NSRect(x: 0, y: 0, width: 300, height: 40)
        text.delegate = c
        text.onCommand = { c.handle($0) }
        c.textView = text
        return (text, c)
    }

    /// 输入法组字时的回车是选字，绝不能发送
    @Test func returnWhileComposingDoesNotSend() {
        let (text, c) = input()
        text.setMarkedText("ni hao", selectedRange: NSRange(location: 6, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(text.hasMarkedText())
        text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(!panel.session.isBusy && panel.session.messages.isEmpty)
        withExtendedLifetime(c) {}
    }

    @Test func returnSends() {
        let (text, c) = input()
        text.insertText("你好", replacementRange: text.selectedRange())
        #expect(panel.session.draft == "你好")
        text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(panel.session.isBusy && panel.session.messages.first?.text == "你好")
        withExtendedLifetime(c) {}
    }

    @Test func returnInsertsNewlineWhenCommandEnterSends() {
        panel.config.mutate { $0.sendWithCommandEnter = true }
        let (text, c) = input()
        text.insertText("第一行", replacementRange: text.selectedRange())
        text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(text.string == "第一行\n" && !panel.session.isBusy)
        #expect(key("\r", code: 36, .command) && panel.session.isBusy)
        withExtendedLifetime(c) {}
    }

    @Test func escapeUnwindsOneLayerAtATime() {
        panel.session.setDraft("问题")
        panel.session.send()
        panel.ui.open(.models)
        panel.escape()
        #expect(panel.ui.popover == nil && panel.session.isBusy)
        panel.escape()
        #expect(!panel.session.isBusy && closed.closes == 0)
        panel.escape()
        #expect(closed.closes == 1)
    }

    @Test func slashOpensMenuAndEnterChooses() {
        panel.session.setDraft("/解释")
        panel.draftChanged()
        #expect(panel.ui.popover == .commands && panel.slashMatches.first?.id == "explain")
        #expect(panel.confirmPopover())
        #expect(panel.ui.popover == nil && panel.session.armedCommand?.id == "explain" && panel.session.draft.isEmpty)
    }

    /// 正文里的斜杠（路径、日期）不弹菜单
    @Test(arguments: ["/usr/bin/env foo", "2026/12/24", " /解释"]) func slashInTextDoesNothing(text: String) {
        panel.session.setDraft(text)
        panel.draftChanged()
        #expect(panel.ui.popover == nil)
    }

    @Test func arrowsWrapAround() {
        panel.ui.open(.models)
        let n = panel.config.config.profiles.count
        #expect(panel.moveSelection(-1) && panel.ui.selection == n - 1)
        #expect(panel.moveSelection(1) && panel.ui.selection == 0)
    }

    @Test func backspaceRemovesCommandThenImage() {
        let (text, c) = input()
        panel.session.addImages([ImageAttachment(data: Data([1]), mimeType: "image/png", pixelWidth: 1, pixelHeight: 1)])
        #expect(c.handle(#selector(NSResponder.deleteBackward(_:))) && panel.session.attachments.isEmpty)
        #expect(!c.handle(#selector(NSResponder.deleteBackward(_:))))
        withExtendedLifetime(text) {}
    }

    @Test func shortcuts() {
        #expect(key("p", .command) && closed.pins == 1)
        #expect(key(",", .command) && closed.pages == [.start])
        #expect(key("y", .command) && panel.ui.popover == .history)
        #expect(key("w", .command) && closed.closes == 1)
        #expect(!key("c", .command), "⌘C 要留给复制")
        #expect(!key("q", .command))
    }

    @Test func deletingFromHistoryCanBeUndone() {
        let c = Conversation(title: "旧对话", messages: [ChatMessage(role: .user, text: "问"), ChatMessage(role: .assistant, text: "答")])
        panel.store.save(c)
        panel.deleteConversation(panel.store.summaries[0])
        #expect(panel.store.summaries.isEmpty)
        panel.ui.toastUndo?()
        #expect(panel.store.load(id: c.id)?.messages.count == 2)
    }
}
