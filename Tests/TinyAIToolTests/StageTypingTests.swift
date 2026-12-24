import AppKit
import Testing
@testable import TinyAITool

/// 在回答里选过字以后，不点输入框也能接着打字
@MainActor
struct StageTypingTests {
    private func key(_ characters: String, _ flags: NSEvent.ModifierFlags = [], code: UInt16 = 0) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                         characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }

    @Test func onlyTypingGoesBackToTheInput() {
        for c in ["a", "中", "1", " ", "？"] { #expect(StageWindow.isTyping(key(c))) }
        #expect(StageWindow.isTyping(key("A", .shift)))
        #expect(!StageWindow.isTyping(key("c", .command)))
        #expect(!StageWindow.isTyping(key("\u{01}", .control)))
        for c in ["\r", "\t", "\u{7F}", "\u{F700}", "\u{F704}"] { #expect(!StageWindow.isTyping(key(c))) }
    }

    @Test func typingAfterSelectingAnAnswerMovesFocus() {
        let window = StageWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let input = NSTextView(frame: CGRect(x: 0, y: 0, width: 400, height: 40))
        let answer = MarkdownDocumentView(frame: CGRect(x: 0, y: 60, width: 400, height: 200))
        window.contentView!.addSubview(input)
        window.contentView!.addSubview(answer)
        window.typingTarget = { input }
        var cancelled = false
        window.onCancel = { cancelled = true }

        window.makeFirstResponder(answer)
        window.keyDown(with: key("\u{F700}", code: 126))
        #expect(window.firstResponder === answer)
        window.keyDown(with: key("\u{1B}", code: 53))
        #expect(cancelled)
        #expect(window.firstResponder === answer)
        window.keyDown(with: key("a"))
        #expect(window.firstResponder === input)
    }
}
