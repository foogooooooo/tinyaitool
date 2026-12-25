import AppKit
import SwiftUI

/// 输入框本体。用 NSTextView 是为了：中文输入法选字时的回车不误发、能接图片粘贴、能精确控制按键。
final class DraftTextView: NSTextView {
    /// 宽度变了，换行可能跟着变，高度要重量。刚创建时宽度是 0，第一次有宽度也走这里
    var onWidthChange: (() -> Void)?

    override func setFrameSize(_ newSize: NSSize) {
        let changed = abs(newSize.width - frame.width) > 0.5
        super.setFrameSize(newSize)
        if changed { onWidthChange?() }
    }

    /// 返回 true 表示已处理
    var onCommand: ((Selector) -> Bool)?
    var onPasteImages: (([ImageAttachment]) -> Void)?

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.string] }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        let images = PasteboardImages.read(pb)
        // 同时有文字和图片（比如从网页、Office 复制）时以文字为准
        if !images.isEmpty, pb.string(forType: .string)?.trimmed.isEmpty ?? true || PasteboardImages.isFiles(pb) {
            onPasteImages?(images)
        } else {
            pasteAsPlainText(sender)
        }
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)) { return true }
        return super.validateUserInterfaceItem(item)
    }

    override func doCommand(by selector: Selector) {
        // 组字中的按键一律归输入法
        if !hasMarkedText(), onCommand?(selector) == true { return }
        super.doCommand(by: selector)
    }
}

enum PasteboardImages {
    static func isFiles(_ pb: NSPasteboard) -> Bool {
        pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    static func read(_ pb: NSPasteboard) -> [ImageAttachment] {
        let urls = pb.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: ["public.image"]
        ]) as? [URL] ?? []
        if !urls.isEmpty { return urls.compactMap(load) }
        if isFiles(pb) { return [] }
        guard let data = pb.data(forType: .png) ?? pb.data(forType: .tiff) else { return [] }
        return ImageAttachment(imageData: data, source: "剪贴板").map { [$0] } ?? []
    }

    static func load(_ url: URL) -> ImageAttachment? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return ImageAttachment(imageData: data, source: url.lastPathComponent)
    }
}

struct ComposerTextView: NSViewRepresentable {
    let panel: PanelContext
    var textSize: Double
    var maxHeight: CGFloat
    @Binding var height: CGFloat

    static func lineHeight(_ size: Double) -> CGFloat {
        ceil(NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: size)))
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = DraftTextView(usingTextLayoutManager: true)
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.setAccessibilityLabel("输入问题")

        let scroll = NSScrollView()
        scroll.documentView = view
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .none

        context.coordinator.textView = view
        view.onCommand = { [weak c = context.coordinator] in c?.handle($0) ?? false }
        view.onWidthChange = { [weak c = context.coordinator] in c?.measureSoon() }
        view.onPasteImages = { [weak panel] in panel?.session.addImages($0) }
        panel.textView = view
        context.coordinator.applyStyle(textSize)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        c.parent = self
        if c.textSize != textSize { c.applyStyle(textSize) }
        if c.revision != panel.session.draftRevision {
            c.revision = panel.session.draftRevision
            c.isUpdating = true
            c.replaceAll(with: panel.session.draft)
            c.isUpdating = false
        }
        c.measureSoon()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextView
        weak var textView: DraftTextView?
        var revision = 0
        var textSize = 0.0
        /// 正在 SwiftUI 的刷新过程里。这时写界面状态可能被直接丢掉，要等刷新完
        var isUpdating = false

        init(_ parent: ComposerTextView) { self.parent = parent }

        func applyStyle(_ size: Double) {
            guard let textView else { return }
            textSize = size
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 3
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor(Theme.text), .paragraphStyle: style
            ]
            textView.typingAttributes = attrs
            textView.defaultParagraphStyle = style
            textView.insertionPointColor = NSColor(Theme.accent)
            if let storage = textView.textStorage {
                storage.setAttributes(attrs, range: NSRange(location: 0, length: storage.length))
            }
            measureSoon()
        }

        func replaceAll(with text: String) {
            guard let textView, textView.string != text else { return }
            let all = NSRange(location: 0, length: (textView.string as NSString).length)
            // 走输入通道，⌘Z 能撤回带入的内容
            if textView.shouldChangeText(in: all, replacementString: text) {
                textView.textStorage?.replaceCharacters(in: all, with: NSAttributedString(string: text, attributes: textView.typingAttributes))
                textView.didChangeText()
            }
            let end = NSRange(location: (text as NSString).length, length: 0)
            textView.setSelectedRange(end)
            textView.scrollRangeToVisible(end)
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            let s = textView.string
            if parent.panel.session.draft != s { parent.panel.session.draft = s }
            if isUpdating {
                DispatchQueue.main.async { [weak self] in
                    self?.measure()
                    self?.parent.panel.draftChanged()
                }
                return
            }
            measure()
            parent.panel.draftChanged()
        }

        func measureSoon() { DispatchQueue.main.async { [weak self] in self?.measure() } }

        func measure() {
            guard let textView, let layout = textView.textLayoutManager, textView.bounds.width > 20 else { return }
            layout.ensureLayout(for: layout.documentRange)
            let h = min(parent.maxHeight, max(ComposerTextView.lineHeight(textSize), ceil(layout.usageBoundsForTextContainer.height)))
            if abs(h - parent.height) > 0.5 { parent.height = h }
        }

        func handle(_ selector: Selector) -> Bool {
            let panel = parent.panel
            let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                if panel.confirmPopover() { return true }
                if shift || panel.config.config.sendWithCommandEnter {
                    textView?.insertNewlineIgnoringFieldEditor(nil)
                    return true
                }
                panel.sendFromKeyboard()
                return true
            case #selector(NSResponder.insertTab(_:)):
                return panel.confirmPopover() || true
            case #selector(NSResponder.insertBacktab(_:)):
                return true
            case #selector(NSResponder.moveUp(_:)):
                return panel.moveSelection(-1) || panel.session.recallLastQuestion()
            case #selector(NSResponder.moveDown(_:)):
                return panel.moveSelection(1)
            case #selector(NSResponder.deleteBackward(_:)):
                guard textView?.string.isEmpty == true else { return false }
                if panel.session.armedCommand != nil {
                    panel.session.disarmCommand()
                    return true
                }
                if let last = panel.session.attachments.last {
                    panel.session.removeImage(id: last.id)
                    return true
                }
                return false
            case #selector(NSResponder.cancelOperation(_:)):
                panel.escape()
                return true
            default:
                return false
            }
        }
    }
}

// MARK: - 键盘

extension PanelContext {
    func draftChanged() {
        if slashQuery != nil, !slashMatches.isEmpty {
            if ui.popover != .commands { ui.open(.commands) }
            ui.selection = min(ui.selection, max(0, slashMatches.count - 1))
        } else if ui.popover == .commands {
            ui.closePopover()
        }
    }

    func sendFromKeyboard() {
        if session.canSend { session.send() }
    }

    /// 依次：关弹出层 → 取消编辑 → 停止生成 → 收起
    func escape() {
        if ui.zoomed != nil {
            ui.closeZoom()
        } else if ui.popover != nil {
            ui.closePopover()
        } else if session.editingMessageID != nil {
            session.cancelEditing()
        } else if session.isBusy {
            session.stop()
        } else {
            actions.close()
        }
    }

    func moveSelection(_ delta: Int) -> Bool {
        guard ui.popover != nil else { return false }
        let count = popoverCount
        guard count > 0 else { return true }
        ui.mouseAtKeyPress = NSEvent.mouseLocation
        ui.selection = (ui.selection + delta + count) % count
        return true
    }

    private var popoverCount: Int {
        switch ui.popover {
        case .commands: slashMatches.count
        case .models: config.config.profiles.count
        case .history: historyRows.count
        case nil: 0
        }
    }

    func confirmPopover() -> Bool {
        switch ui.popover {
        case nil:
            return false
        case .commands:
            if slashMatches.indices.contains(ui.selection) { choose(slashMatches[ui.selection]) }
        case .models:
            let list = config.config.profiles
            if list.indices.contains(ui.selection) { session.selectProfile(id: list[ui.selection].id) }
            ui.closePopover()
        case .history:
            if historyRows.indices.contains(ui.selection) { openHistory(historyRows[ui.selection].id) }
        }
        return true
    }

    var historyRows: [ConversationSummary] {
        let q = ui.historyQuery.trimmed
        guard !q.isEmpty else { return store.summaries }
        if let found = ui.historyResults { return found }
        return store.summaries.filter { $0.title.localizedStandardContains(q) || $0.preview.localizedStandardContains(q) }
    }

    func openHistory(_ id: String) {
        ui.closePopover()
        session.openConversation(id: id)
        actions.focusInput()
    }

    /// 面板里的 ⌘ 组合键。返回 true 表示已处理
    func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command {
            if event.keyCode == 36 || event.keyCode == 76 { // ⌘Enter 永远能发
                sendFromKeyboard()
                return true
            }
            switch key {
            case "n", "k":
                ui.closePopover()
                session.newConversation()
                actions.focusInput()
            case "r": session.regenerate()
            case "y": ui.toggle(.history)
            case "p": actions.togglePin()
            case ",": actions.openSettings(.start)
            case ".": session.stop()
            case "w": actions.close()
            case "1", "2", "3", "4", "5":
                let i = Int(key)! - 1
                guard config.config.commands.indices.contains(i) else { return true }
                choose(config.config.commands[i])
            default: return false
            }
            return true
        }
        if flags == [.command, .shift], key == "c" {
            if session.copyLastAnswer() { ui.show(toast: "已复制回答") }
            return true
        }
        return false
    }
}
