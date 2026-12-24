import AppKit
import Testing
@testable import TinyAITool

/// 直接调视图的鼠标 / 键盘方法，不发系统事件、不碰用户剪贴板
@MainActor
@Suite(.serialized) struct MarkdownSelectionTests {
    nonisolated static let text = """
    第一段有 **加粗** 和 [链接](https://example.com/a?b=1)。

    1. 列表一
    2. 列表二
       - 嵌套

    | 名称 | 价格 |
    |---|---|
    | 苹果 | ¥5 |

    ```swift
    let a = 1
    let b = 2
    ```

    最后一段 $E = mc^2$。
    """

    private func rig(_ s: String = MarkdownSelectionTests.text) -> StreamRig {
        let r = StreamRig()
        r.send(s, streaming: false)
        r.view.openLink = { _ in Issue.record("不该打开链接") }
        return r
    }

    /// 某段文字里第 i 个字左侧稍往右的点（视图坐标）
    private func point(_ r: StreamRig, _ needle: String, at offset: Int = 0) -> CGPoint {
        for block in r.view.document.blocks {
            for unit in block.units {
                let found = unit.string.range(of: needle)
                guard found.location != NSNotFound else { continue }
                let i = found.location + offset
                let line = unit.lines.first { i >= $0.start && i < $0.end } ?? unit.lines.last!
                return CGPoint(x: block.viewport.minX + unit.origin.x + line.frame.minX + line.x(at: i) + 1,
                               y: block.top + block.viewport.minY + unit.origin.y + line.frame.midY)
            }
        }
        Issue.record("找不到 \(needle)")
        return .zero
    }

    private func event(_ r: StreamRig, _ type: NSEvent.EventType, _ p: CGPoint, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: r.view.convert(p, to: nil), modifierFlags: flags, timestamp: 0, windowNumber: r.window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    private func drag(_ r: StreamRig, _ a: CGPoint, _ b: CGPoint) {
        r.view.mouseDown(with: event(r, .leftMouseDown, a))
        r.view.mouseDragged(with: event(r, .leftMouseDragged, b))
        r.view.mouseUp(with: event(r, .leftMouseUp, b))
    }

    @Test func dragAcrossEverything() {
        let r = rig()
        drag(r, point(r, "加粗"), point(r, "最后一段", at: 4))
        #expect(r.view.selectedText == """
        加粗 和 链接。

        1. 列表一
        2. 列表二
            • 嵌套

        名称\t价格
        苹果\t¥5

        let a = 1
        let b = 2

        最后一段
        """)
        // 从下往上拖，结果一样
        let down = r.view.selectedText
        r.view.setSelection(nil, nil)
        drag(r, point(r, "最后一段", at: 4), point(r, "加粗"))
        #expect(r.view.selectedText == down)
    }

    @Test func clicksSelectWordsAndParagraphs() {
        let r = rig("我们今天去北京大学参观 hello_world test。\n\n第二段")
        r.view.mouseDown(with: event(r, .leftMouseDown, point(r, "hello", at: 2), clicks: 2))
        #expect(r.view.selectedText == "hello_world")
        r.view.mouseDown(with: event(r, .leftMouseDown, point(r, "今天"), clicks: 2))
        #expect(r.view.selectedText == "今天")
        r.view.mouseDown(with: event(r, .leftMouseDown, point(r, "今天"), clicks: 3))
        #expect(r.view.selectedText == "我们今天去北京大学参观 hello_world test。")
        // 单击取消
        r.view.mouseDown(with: event(r, .leftMouseDown, point(r, "第二段")))
        r.view.mouseUp(with: event(r, .leftMouseUp, point(r, "第二段")))
        #expect(r.view.selectedText.isEmpty)
        // Shift 扩展
        r.view.mouseDown(with: event(r, .leftMouseDown, point(r, "我们")))
        r.view.mouseUp(with: event(r, .leftMouseUp, point(r, "我们")))
        r.view.mouseDown(with: event(r, .leftMouseDown, point(r, "北京"), flags: .shift))
        #expect(r.view.selectedText == "我们今天去")
        // 按词拖
        r.view.mouseDown(with: event(r, .leftMouseDown, point(r, "今天"), clicks: 2))
        r.view.mouseDragged(with: event(r, .leftMouseDragged, point(r, "hello", at: 1)))
        #expect(r.view.selectedText == "今天去北京大学参观 hello_world")
    }

    @Test func copyWritesPlainAndRichText() throws {
        #expect(MarkdownPasteboard.isPrivate)
        let r = rig()
        r.window.makeFirstResponder(r.view)
        let before = NSPasteboard.general.changeCount
        func key(_ c: String) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: r.window.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: 0)!
        }
        #expect(r.view.performKeyEquivalent(with: key("a")))
        #expect(r.view.performKeyEquivalent(with: key("c")))
        let board = MarkdownPasteboard.current
        let plain = try #require(board.string(forType: .string))
        #expect(plain.hasPrefix("第一段有 加粗 和 链接。"))
        #expect(plain.hasSuffix("最后一段 E = mc²。"))
        let rtf = try #require(board.data(forType: .rtf))
        let rich = try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        let bold = (rich.string as NSString).range(of: "加粗")
        let font = try #require(rich.attribute(.font, at: bold.location, effectiveRange: nil) as? NSFont)
        #expect(NSFontManager.shared.weight(of: font) > 5)
        #expect(rich.attribute(.foregroundColor, at: bold.location, effectiveRange: nil) == nil)
        let link = (rich.string as NSString).range(of: "链接")
        #expect((rich.attribute(.link, at: link.location, effectiveRange: nil) as? URL)?.absoluteString == "https://example.com/a?b=1")
        #expect(NSPasteboard.general.changeCount == before, "碰了用户的剪贴板")
    }

    @Test func linksOpenOnClickOnly() {
        let r = rig()
        var opened: [String] = []
        r.view.openLink = { opened.append($0.absoluteString) }
        let p = point(r, "链接", at: 1)
        r.view.mouseMoved(with: event(r, .mouseMoved, p))
        #expect(r.view.toolTip == "https://example.com/a?b=1")
        r.view.mouseDown(with: event(r, .leftMouseDown, p))
        r.view.mouseUp(with: event(r, .leftMouseUp, p))
        #expect(opened == ["https://example.com/a?b=1"])
        // 从链接上开始拖选，不打开
        drag(r, p, point(r, "列表二"))
        #expect(opened.count == 1)
        #expect(!r.view.selectedText.isEmpty)
        r.view.mouseMoved(with: event(r, .mouseMoved, point(r, "第一段")))
        #expect(r.view.toolTip == nil)
    }

    @Test func menuAndServices() {
        let r = rig()
        let menu = r.view.menu(for: event(r, .rightMouseDown, point(r, "链接", at: 1)))!
        #expect(menu.items.map(\.title) == ["查询“链接”", "拷贝", "拷贝链接", "全选"])
        #expect(r.view.selectedText == "链接")
        r.view.setSelection(nil, nil)
        // 点在字的右半边也选中这个词，不会选到后面去
        var right = point(r, "加粗", at: 1)
        right.x += 11
        #expect(r.view.menu(for: event(r, .rightMouseDown, right))!.items[0].title == "查询“加粗”")
        let formula = r.view.menu(for: event(r, .rightMouseDown, point(r, "\u{FFFC}")))!
        #expect(formula.items.compactMap { $0.representedObject as? String } == ["E = mc^2"])
        #expect(r.view.validRequestor(forSendType: .string, returnType: nil) as AnyObject === r.view)
    }

    /// 面板允许拖背景移动窗口时，正文、代码、表格上都不能触发；复制按钮以外的点击都交给整篇处理
    @Test func neverDragsTheWindow() {
        let r = rig()
        for needle in ["第一段", "苹果", "let b", "列表二"] {
            let hit = r.window.contentView!.hitTest(r.view.convert(point(r, needle), to: nil))
            var v = hit
            while let u = v, u !== r.window.contentView { #expect(!u.mouseDownCanMoveWindow, "\(type(of: u))"); v = u.superview }
            #expect(hit?.isDescendant(of: r.view) == true)
        }
        r.view.mouseDown(with: event(r, .leftMouseDown, point(r, "苹果"), clicks: 2))
        #expect(r.view.selectedText == "苹果")
    }

    /// 同时只有一处选中
    @Test func newSelectionClearsTheOther() {
        let a = rig("第一条回答"), b = rig("第二条回答")
        a.view.selectAll(nil)
        b.view.selectAll(nil)
        #expect(a.view.selectedText.isEmpty)
        #expect(b.view.selectedText == "第二条回答")
    }

    /// 选中以后继续流式、变窄，选区还在原来的字上
    @Test func selectionSurvivesUpdates() {
        let r = StreamRig()
        r.send("前面这一句先选中，")
        r.view.mouseDown(with: event(r, .leftMouseDown, point(r, "前面"), clicks: 2))
        let s = r.view.selectedText
        #expect(!s.isEmpty)
        r.send("前面这一句先选中，后面的字还在来。\n\n新的一段")
        #expect(r.view.selectedText == s)
        _ = r.view.fit(width: 120)
        #expect(r.view.selectedText == s)
        r.send("短")
        #expect(r.view.selectedText.count <= 1)
    }

    @Test func accessibility() throws {
        let r = rig("# 标题\n\n看 [文档](https://a.com)\n\n- 项目\n\n$$\nx^2\n$$")
        let kids = try #require(r.view.accessibilityChildren() as? [NSAccessibilityElement])
        #expect(kids.map { $0.accessibilityRole()?.rawValue } == ["AXHeading", "AXStaticText", "AXLink", "AXStaticText", "AXStaticText"])
        #expect(kids[1].accessibilityValue() as? String == "看 文档")
        #expect(kids[2].accessibilityLabel() == "文档")
        #expect(kids[3].accessibilityValue() as? String == "• 项目")
        #expect((kids[4].accessibilityValue() as? String)?.contains("x²") == true)
    }

    @Test func emptyAndWhitespace() {
        for s in ["", "   ", "\n\n\n", "\r\n \t"] {
            let r = rig(s)
            #expect(r.view.document.height == 0)
            r.view.selectAll(nil)
            #expect(r.view.selectedText.isEmpty)
            r.view.mouseDown(with: event(r, .leftMouseDown, CGPoint(x: 5, y: 5)))
            r.view.mouseMoved(with: event(r, .mouseMoved, CGPoint(x: 5, y: 5)))
        }
    }
}
