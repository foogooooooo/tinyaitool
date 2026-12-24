import AppKit
import SwiftUI

/// 整篇文档里的一个位置：第几块、块里第几段文字、第几个字
struct TextPosition: Comparable {
    var block: Int
    var unit: Int
    var offset: Int

    static func < (a: TextPosition, b: TextPosition) -> Bool {
        (a.block, a.unit, a.offset) < (b.block, b.unit, b.offset)
    }
}

/// 自绘的回答正文。
///
/// 为什么不用 SwiftUI Text / NSTextView：Text 每段只能单独选中，NSTextView 里代码块和表格没法横向滚动，也没法只重画一行。
/// 这里用 CoreText 排版、每行一个图层、自己管选区，三件事都能做到：跨段落连续选中、逐字淡入、旧行不重画。
@MainActor
final class MarkdownDocumentView: NSView {
    let document = MarkdownDocument()
    private let context = RenderContext()
    private var views: [Int: BlockView] = [:]
    private var timeline = RevealTimeline()
    private var link: CADisplayLink?
    private var scrollObservers: [NSObjectProtocol] = []
    private var isStreaming = false
    /// 第一次给内容之前为 false
    private var hasContent = false

    /// 测试用：不靠屏幕刷新，自己推时间
    var clock: () -> Double = CACurrentMediaTime
    var manualClock = false
    var reducesMotion: () -> Bool = { Motion.isReduced }
    var openLink: (URL) -> Void = { NSWorkspace.shared.open($0) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer!.masksToBounds = false
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInActiveApp, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    isolated deinit {
        link?.invalidate()
        autoscroll?.invalidate()
        for o in scrollObservers { NotificationCenter.default.removeObserver(o) }
    }

    override var isFlipped: Bool { true }
    /// 在正文上拖是选字，不是拖窗口
    override var mouseDownCanMoveWindow: Bool { false }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}

    // MARK: 内容与高度

    /// 换内容。同样的参数重复调用没有开销。
    func apply(text: String, isStreaming streaming: Bool, textSize: Double) {
        let style = MDStyle.of(textSize)
        if style !== document.style, document.width > 0 {
            document.setWidth(document.width, textSize: textSize)
            rebuild()
        }
        context.style = style
        pendingTextSize = textSize
        isStreaming = streaming
        let old = document.blocks.map { b in b.units.map(\.length) }
        let wasEmpty = !hasContent
        let continued = text.hasPrefix(document.text)
        let from = document.setText(text, isOpen: streaming)
        guard document.width > 0 else { return } // 还没量过宽度，等 fit
        guard from < document.blocks.count || from < old.count else { return }
        hasContent = true
        changed(from: from, old: old, fresh: wasEmpty, continued: continued)
    }

    private var pendingTextSize = 13.5

    /// 这个宽度下有多高。SwiftUI 量尺寸和真正布局都走这里，所以两边永远一致。
    func fit(width: CGFloat) -> CGFloat {
        let w = width.rounded(.down)
        guard w >= 40, w != document.width || document.style !== MDStyle.of(pendingTextSize) else { return document.height }
        let first = document.width == 0
        document.setWidth(w, textSize: pendingTextSize)
        if first, !document.blocks.isEmpty {
            hasContent = true
            changed(from: 0, old: [], fresh: true, continued: false)
        } else {
            rebuild()
        }
        return document.height
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if newSize.width >= 40 { _ = fit(width: newSize.width) }
        syncVisible()
    }

    /// 宽度或字号变了：行全换了，已经排好的淡入时间按字算，仍然有效
    private func rebuild() {
        clampSelection()
        syncVisible(rebind: 0)
    }

    private func changed(from: Int, old: [[Int]], fresh: Bool, continued: Bool) {
        let now = advance()
        if !continued, !fresh { timeline.removeAll() }
        if isStreaming, !reducesMotion() {
            // 视图是中途才出现的（重新打开面板）：已有的字直接显示，只让后来的淡入
            let takeover = fresh && document.text.utf16.count > 160
            if !takeover { schedule(from: fresh ? 0 : from, old: fresh ? [] : old, now: now) }
        } else if fresh {
            inherit(now)
        } else if !timeline.isEmpty, !reducesMotion() {
            // 流式刚结束：最后补出来的几个字也淡入
            schedule(from: from, old: old, now: now)
        }
        clampSelection()
        context.glidesColumns = isStreaming && continued && !fresh && !reducesMotion()
        syncVisible(rebind: max(0, from - 1))
        context.glidesColumns = false
        if isStreaming { Self.lastStream = LastStream(text: document.text, timeline: timeline, lengths: document.blocks.map { $0.units.map(\.length) }) }
        startLink()
        accessibilityCache = nil
    }

    private func schedule(from: Int, old: [[Int]], now: Double) {
        var list: [RevealTimeline.Pending] = []
        for k in from..<max(from, document.blocks.count) {
            let b = document.blocks[k]
            if b.hasAdornment { list.append(.init(key: .init(block: k, unit: -1), length: 1, known: k < old.count ? 1 : 0)) }
            for (u, unit) in b.units.enumerated() {
                let known = k < old.count && u < old[k].count ? old[k][u] : 0
                list.append(.init(key: .init(block: k, unit: u), length: unit.length, known: known))
            }
        }
        timeline.schedule(list, from: from, tail: trailingWord(), now: now)
    }

    /// 结尾半个英文单词有几个字；太长的不等
    private func trailingWord() -> Int {
        guard isStreaming, let s = document.blocks.last?.units.last(where: { $0.length > 0 })?.string else { return 0 }
        var n = 0
        while n < s.length, n < 15 {
            let c = s.character(at: s.length - 1 - n)
            guard CharClass.isASCIIAlnum(c) || c == 0x5F || c == 0x27 else { break }
            n += 1
        }
        return n >= 15 ? 0 : n
    }

    // MARK: 流式 → 完成 换视图时接着淡入

    /// 外面常常在流式结束时换一个新的 MarkdownView。新视图接着用旧视图的时间线，最后几个字不会突然跳出来。
    private struct LastStream {
        var text: String
        var timeline: RevealTimeline
        var lengths: [[Int]]
    }

    private static var lastStream: LastStream?

    private func inherit(_ now: Double) {
        guard let last = Self.lastStream, document.text.hasPrefix(last.text) else { return }
        Self.lastStream = nil
        guard last.timeline.finish > now, !reducesMotion() else { return }
        timeline = last.timeline
        schedule(from: 0, old: last.lengths, now: now)
    }

    // MARK: 时间

    @discardableResult
    private func advance() -> Double {
        // 屏幕刷新给的是「这一帧将要显示的时刻」，会比现在早一点点；时间不能倒退，否则字会暗一下
        context.now = max(context.now, clock())
        return context.now
    }

    private func startLink() {
        guard !timeline.isEmpty else { return stopLink() }
        settleLater()
        guard window != nil, !manualClock, link == nil else { return }
        let l = displayLink(target: self, selector: #selector(step(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }

    private var isSettling = false

    /// 窗口被完全盖住、屏幕休眠时 display link 不走，字会停在半透明。到该结束的时刻补一次，只补一次，不循环。
    private func settleLater() {
        guard !manualClock, !isSettling else { return }
        isSettling = true
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, timeline.finish - clock()) + 0.03) { [weak self] in
            guard let self else { return }
            isSettling = false
            guard !timeline.isEmpty else { return }
            tick(at: clock())
            if !timeline.isEmpty { settleLater() } // 这期间又来了新字
        }
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    @objc private func step(_ l: CADisplayLink) { tick(at: max(l.targetTimestamp, CACurrentMediaTime())) }

    func tick(at time: Double) {
        context.now = max(context.now, time)
        for v in views.values { v.tick() }
        timeline.prune(context.now)
        if timeline.isEmpty { stopLink() }
    }

    /// 还有没有在动的东西（验收「结束后没有残留循环」用）
    var isAnimating: Bool { link != nil || !timeline.isEmpty }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        context.scale = window?.backingScaleFactor ?? context.scale
        observeScroll()
        if window == nil {
            stopLink()
            timeline.removeAll()
        }
        refreshAppearance()
        syncVisible(rebind: 0)
        startLink()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(focusChanged), name: NSWindow.didBecomeKeyNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(focusChanged), name: NSWindow.didResignKeyNotification, object: window)
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        guard let s = window?.backingScaleFactor, s != context.scale else { return }
        context.scale = s
        for v in views.values { v.redraw() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private func refreshAppearance() {
        context.isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        context.palette = ResolvedPalette(effectiveAppearance)
        for v in views.values { v.redraw() }
    }

    // MARK: 只画看得见的块

    private func observeScroll() {
        for o in scrollObservers { NotificationCenter.default.removeObserver(o) }
        scrollObservers = []
        guard let scroll = enclosingScrollView else { return }
        // 滚动、滚动区变高、上面的消息变高把这条往下推，三种情况可见区都会变
        let clip = scroll.contentView
        clip.postsBoundsChangedNotifications = true
        clip.postsFrameChangedNotifications = true
        var sources: [(Notification.Name, NSView)] = [(NSView.boundsDidChangeNotification, clip), (NSView.frameDidChangeNotification, clip)]
        if let doc = scroll.documentView {
            doc.postsFrameChangedNotifications = true
            sources.append((NSView.frameDidChangeNotification, doc))
        }
        scrollObservers = sources.map { name, view in
            NotificationCenter.default.addObserver(forName: name, object: view, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncVisible() }
            }
        }
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        syncVisible()
    }

    /// 祖先移动导致可见区变化时系统会调用
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        syncVisible()
    }

    override func layout() {
        super.layout()
        syncVisible()
    }

    /// 上下各多备半屏，快速滚动时不会露白
    private static let margin: CGFloat = 320

    /// 不在滚动区里就全画；否则只画露出来的部分
    private var visibleArea: CGRect {
        enclosingScrollView == nil ? CGRect(x: 0, y: 0, width: max(bounds.width, document.width), height: document.height) : visibleRect
    }

    private func syncVisible(rebind from: Int = .max) {
        // 还没放进窗口时不建视图：长回答先量高度，露出来的部分才画
        guard document.width > 0, window != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let blocks = document.blocks
        let area = visibleArea.insetBy(dx: 0, dy: -Self.margin)
        var range = 0..<0
        if !blocks.isEmpty, let a = document.blockIndex(atY: area.minY) {
            var b = a
            while b < blocks.count, blocks[b].top <= area.maxY { b += 1 }
            range = a..<b
        }
        for (k, v) in views where !range.contains(k) || !v.accepts(blocks[k]) {
            v.removeFromSuperview()
            views[k] = nil
        }
        for k in range {
            let l = blocks[k]
            let v: BlockView
            if let have = views[k] {
                v = have
                if k >= from || have.layout !== l { have.update(l, index: k) }
            } else {
                v = BlockView(l, index: k, context: context) { [unowned self] b, u in self.timeline.units[.init(block: b, unit: u)] }
                views[k] = v
                addSubview(v)
                v.canvas.select(ranges(in: k))
            }
            let f = CGRect(x: 0, y: l.top, width: max(document.width, bounds.width), height: l.height)
            if v.frame != f { v.frame = f }
            v.setVisible(CGRect(x: 0, y: area.minY - l.top, width: f.width, height: area.height))
        }
    }

    // MARK: 选区

    private(set) var anchor: TextPosition?
    private(set) var head: TextPosition?
    /// 按词 / 按段拖选时，最初选中的那一截
    private var origin: (TextPosition, TextPosition)?
    private enum Granularity { case character, word, paragraph }
    private var granularity = Granularity.character
    private static weak var selected: MarkdownDocumentView?

    var selectedRange: (TextPosition, TextPosition)? {
        guard let anchor, let head, anchor != head else { return nil }
        return anchor < head ? (anchor, head) : (head, anchor)
    }

    private func ranges(in k: Int) -> [Int: Range<Int>] {
        guard let (a, b) = selectedRange, k >= a.block, k <= b.block, k < document.blocks.count else { return [:] }
        var out: [Int: Range<Int>] = [:]
        for u in document.blocks[k].units.indices {
            let lo = k == a.block ? (u < a.unit ? nil : u == a.unit ? a.offset : 0) : 0
            // 上界用 Int.max 表示「选区还在往后走」，行尾会多亮一截
            let hi = k == b.block ? (u > b.unit ? nil : u == b.unit ? b.offset : Int.max) : Int.max
            if let lo, let hi, hi > lo { out[u] = lo..<hi }
        }
        return out
    }

    func setSelection(_ a: TextPosition?, _ b: TextPosition?) {
        anchor = a
        head = b
        if selectedRange != nil {
            if Self.selected !== self { Self.selected?.setSelection(nil, nil) }
            Self.selected = self
        }
        refreshSelection()
    }

    private func refreshSelection() {
        for (k, v) in views { v.canvas.select(ranges(in: k)) }
        NSAccessibility.post(element: self, notification: .selectedTextChanged)
    }

    private func clampSelection() {
        guard let a = anchor, let h = head else { return }
        func fix(_ p: TextPosition) -> TextPosition? {
            guard p.block < document.blocks.count, p.unit < document.blocks[p.block].units.count else { return nil }
            return TextPosition(block: p.block, unit: p.unit, offset: min(p.offset, document.blocks[p.block].units[p.unit].length))
        }
        guard let x = fix(a), let y = fix(h) else {
            anchor = nil
            head = nil
            return
        }
        anchor = x
        head = y
    }

    func position(at p: CGPoint) -> TextPosition? {
        guard var k = document.blockIndex(atY: p.y) else { return nil }
        // 分隔线没有文字，往前找
        while k > 0, document.blocks[k].units.isEmpty { k -= 1 }
        let b = document.blocks[k]
        guard let (u, o) = b.locate(CGPoint(x: p.x, y: p.y - b.top), scroll: views[k]?.scrollX ?? 0) else { return nil }
        return TextPosition(block: k, unit: u, offset: o)
    }

    /// 点中的那个字。双击、三击、右键、查词用它。
    private func character(at p: CGPoint) -> TextPosition? {
        guard let at = position(at: p) else { return nil }
        let b = document.blocks[at.block]
        guard let (u, i) = b.character(CGPoint(x: p.x, y: p.y - b.top), scroll: views[at.block]?.scrollX ?? 0) else { return at }
        return TextPosition(block: at.block, unit: u, offset: i)
    }

    /// 双击选词，三击选段（代码选行）
    private func expand(_ p: TextPosition, _ g: Granularity) -> (TextPosition, TextPosition) {
        let unit = document.blocks[p.block].units[p.unit]
        let n = unit.length
        guard g != .character, n > 0 else { return (p, p) }
        let at = min(p.offset, n - 1)
        let line = unit.string.lineRange(for: NSRange(location: at, length: 0))
        var r = NSRange(location: 0, length: n)
        if g == .word { // 只看当前这一行，长代码不用整段分词
            r = Self.word(in: unit.string.substring(with: line), at: at - line.location)
            r.location += line.location
        } else if case .code = document.blocks[p.block].body {
            r = line
        }
        return (TextPosition(block: p.block, unit: p.unit, offset: r.location), TextPosition(block: p.block, unit: p.unit, offset: r.location + r.length))
    }

    /// 系统有两套中文分词，各有切得太碎的时候（“链|接”“加|粗”），取更长的那个
    private static func word(in s: String, at i: Int) -> NSRange {
        let a = NSAttributedString(string: s).doubleClick(at: i)
        let t = CFStringTokenizerCreate(nil, s as CFString, CFRange(location: 0, length: s.utf16.count), kCFStringTokenizerUnitWordBoundary, nil)
        guard CFStringTokenizerGoToTokenAtIndex(t, i) != [] else { return a }
        let b = CFStringTokenizerGetCurrentTokenRange(t)
        return b.length > a.length ? NSRange(location: b.location, length: b.length) : a
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    override func becomeFirstResponder() -> Bool {
        focusChanged()
        return true
    }

    override func resignFirstResponder() -> Bool {
        DispatchQueue.main.async { [weak self] in self?.focusChanged() }
        return true
    }

    @objc private func focusChanged() {
        let active = window?.isKeyWindow == true && window?.firstResponder === self
        guard active != context.selectionIsActive else { return }
        context.selectionIsActive = active
        for v in views.values { v.canvas.recolorSelection() }
    }

    private var pressedLink: URL?
    private var pressPoint = CGPoint.zero
    private var pressedInSelection = false
    private var autoscroll: Timer?

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let at = position(at: p) else { return super.mouseDown(with: event) }
        window?.makeFirstResponder(self)
        pressPoint = p
        pressedLink = link(at: p)?.url
        pressedInSelection = false
        granularity = event.clickCount >= 3 ? .paragraph : event.clickCount == 2 ? .word : .character
        if event.modifierFlags.contains(.shift), anchor != nil {
            head = at
            setSelection(anchor, head)
            return
        }
        if event.clickCount == 1, contains(at, p) { // 按在选中的文字上：可能要拖走
            pressedInSelection = true
            return
        }
        let (a, b) = expand(granularity == .character ? at : character(at: p) ?? at, granularity)
        origin = (a, b)
        setSelection(a, b)
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if hypot(p.x - pressPoint.x, p.y - pressPoint.y) > 3 { pressedLink = nil }
        if pressedInSelection {
            if hypot(p.x - pressPoint.x, p.y - pressPoint.y) > 4 { dragSelection(event) }
            return
        }
        extend(to: p)
        updateAutoscroll(event)
    }

    override func mouseUp(with event: NSEvent) {
        stopAutoscroll()
        let p = convert(event.locationInWindow, from: nil)
        if pressedInSelection {
            pressedInSelection = false
            setSelection(nil, nil)
        }
        if let pressedLink, event.clickCount == 1, link(at: p)?.url == pressedLink { openLink(pressedLink) }
        pressedLink = nil
    }

    private func extend(to p: CGPoint) {
        guard let at = position(at: p), let origin else { return }
        if granularity == .character { return setSelection(origin.0, at) }
        let (a, b) = expand(character(at: p) ?? at, granularity)
        if a < origin.0 { setSelection(origin.1, a) } else { setSelection(origin.0, max(b, origin.1)) }
    }

    /// 拖到可见区外面时自动滚
    private func updateAutoscroll(_ event: NSEvent) {
        guard let clip = enclosingScrollView?.contentView else { return }
        let inside = clip.bounds.contains(clip.convert(event.locationInWindow, from: nil))
        guard !inside else { return stopAutoscroll() }
        guard self.autoscroll == nil else { return }
        let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let window = self.window, NSEvent.pressedMouseButtons & 1 == 1 else { self?.stopAutoscroll(); return }
                let where_ = window.mouseLocationOutsideOfEventStream
                if let e = NSEvent.mouseEvent(with: .leftMouseDragged, location: where_, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    _ = self.autoscroll(with: e)
                    self.extend(to: self.convert(where_, from: nil))
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        autoscroll = t
    }

    private func stopAutoscroll() {
        autoscroll?.invalidate()
        autoscroll = nil
    }

    private func contains(_ at: TextPosition, _ p: CGPoint) -> Bool {
        guard let (a, b) = selectedRange, at >= a, at <= b else { return false }
        let block = document.blocks[at.block]
        let local = CGPoint(x: p.x - block.viewport.minX + (views[at.block]?.scrollX ?? 0), y: p.y - block.top - block.viewport.minY)
        return ranges(in: at.block).contains { u, r in BlockLayout.rects(block.units[u], r).contains { $0.contains(local) } }
    }

    // MARK: 链接与光标

    private func link(at p: CGPoint) -> (url: URL, block: Int, unit: Int, index: Int)? {
        guard let k = document.blockIndex(atY: p.y), k < document.blocks.count else { return nil }
        let b = document.blocks[k]
        let q = CGPoint(x: p.x - b.viewport.minX + (views[k]?.scrollX ?? 0), y: p.y - b.top - b.viewport.minY)
        for (u, unit) in b.units.enumerated() where !unit.links.isEmpty {
            let y = q.y - unit.origin.y
            guard let l = unit.lineIndex(atY: y) else { continue }
            let line = unit.lines[l]
            guard y >= line.frame.minY, y < line.frame.maxY else { continue }
            let x = q.x - unit.origin.x - line.frame.minX
            if let r = line.runs.first(where: { $0.link >= 0 && x >= $0.x && x < $0.x + $0.width }), let url = URL(string: unit.links[r.link]) {
                return (url, k, u, r.link)
            }
        }
        return nil
    }

    private var hovered: (block: Int, unit: Int, index: Int)?

    override func mouseMoved(with event: NSEvent) { updateHover(event) }
    override func mouseEntered(with event: NSEvent) { updateHover(event) }
    override func cursorUpdate(with event: NSEvent) { updateHover(event) }

    override func mouseExited(with event: NSEvent) {
        setHover(nil)
        toolTip = nil
    }

    private func updateHover(_ event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let hit = window?.contentView?.hitTest(window!.contentView!.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow)
        // 复制按钮上用普通箭头
        if let hit, hit !== self, hit.isDescendant(of: self), hit.enclosingScrollView === enclosingScrollView {
            setHover(nil)
            NSCursor.arrow.set()
            return
        }
        let l = link(at: p)
        setHover(l)
        if l != nil { NSCursor.pointingHand.set() } else if isOverText(p) { NSCursor.iBeam.set() } else { NSCursor.arrow.set() }
    }

    private func isOverText(_ p: CGPoint) -> Bool {
        guard let k = document.blockIndex(atY: p.y) else { return false }
        let b = document.blocks[k]
        return !b.units.isEmpty && b.viewport.insetBy(dx: -2, dy: -3).contains(CGPoint(x: p.x, y: p.y - b.top))
    }

    private func setHover(_ l: (url: URL, block: Int, unit: Int, index: Int)?) {
        if hovered?.block == l?.block, hovered?.unit == l?.unit, hovered?.index == l?.index { return }
        if let h = hovered { views[h.block]?.canvas.hover(unit: nil, link: -1) }
        hovered = l.map { ($0.block, $0.unit, $0.index) }
        if let h = hovered { views[h.block]?.canvas.hover(unit: h.unit, link: h.index) }
        // 点之前先看得到完整地址
        toolTip = l?.url.absoluteString
    }

    // MARK: 复制

    var selectedText: String {
        guard let (a, b) = selectedRange else { return "" }
        var out = ""
        for k in a.block...b.block where k < document.blocks.count {
            let block = document.blocks[k]
            let picked = ranges(in: k)
            var piece = ""
            if case .table(let t) = block.body {
                let columns = t.widths.count
                var row = -1
                for u in picked.keys.sorted() {
                    if u / columns != row { if row >= 0 { piece += "\n" }; row = u / columns } else { piece += "\t" }
                    piece += block.units[u].text(in: picked[u]!)
                }
            } else if case .rule = block.body {
                piece = k > a.block && k < b.block ? "———" : ""
            } else if let r = picked[0] {
                piece = block.units[0].text(in: r)
                if r.lowerBound == 0 { piece = Self.prefix(block) + piece }
            }
            if piece.isEmpty { continue }
            if !out.isEmpty {
                let tight = block.columns.contains { $0.nest.kind != .quote } && document.blocks[k - 1].columns.contains { $0.nest.kind != .quote }
                out += tight ? "\n" : "\n\n"
            }
            out += piece
        }
        return out
    }

    private static func prefix(_ b: BlockLayout) -> String {
        let items = b.columns.filter { $0.nest.kind != .quote }
        guard !items.isEmpty else { return "" }
        var s = String(repeating: "    ", count: items.count - 1)
        switch items.last?.nest.marker {
        case .bullet: s += "• "
        case .number(let n, let paren): s += "\(n)\(paren ? ")" : ".") "
        case .task(let done): s += done ? "☑ " : "☐ "
        case nil: s += "  "
        }
        return s
    }

    /// 带样式的版本：粘贴到备忘录、Word 里保留粗体、代码和链接。不带颜色，免得深色模式贴出白字。
    private func selectedRTF() -> Data? {
        guard let (a, b) = selectedRange else { return nil }
        let out = NSMutableAttributedString()
        for k in a.block...b.block where k < document.blocks.count {
            let block = document.blocks[k]
            for (u, r) in ranges(in: k).sorted(by: { $0.key < $1.key }) {
                let unit = block.units[u]
                let range = r.clamped(to: 0..<unit.length)
                if out.length > 0 {
                    var sep = "\n"
                    if case .table(let t) = block.body, u % t.widths.count != 0 { sep = "\t" }
                    out.append(NSAttributedString(string: sep))
                }
                if u == 0, range.lowerBound == 0 { out.append(NSAttributedString(string: Self.prefix(block), attributes: [.font: NSFont.systemFont(ofSize: 13)])) }
                for line in unit.lines {
                    for run in line.runs {
                        let lo = max(run.start, range.lowerBound), hi = min(run.end, range.upperBound)
                        guard hi > lo else { continue }
                        var attrs: [NSAttributedString.Key: Any] = [:]
                        let f = (CTRunGetAttributes(run.run) as NSDictionary)[kCTFontAttributeName] as! CTFont
                        let traits = CTFontGetSymbolicTraits(f)
                        var isMono = run.style.contains(.code)
                        if case .code = block.body { isMono = true }
                        let weight: NSFont.Weight = traits.contains(.traitBold) || run.style.contains(.bold) ? .semibold : .regular
                        attrs[.font] = isMono ? NSFont.monospacedSystemFont(ofSize: CTFontGetSize(f), weight: weight) : NSFont.systemFont(ofSize: CTFontGetSize(f), weight: weight)
                        if run.link >= 0, let url = URL(string: unit.links[run.link]) { attrs[.link] = url }
                        if run.style.contains(.strike) { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                        out.append(NSAttributedString(string: unit.text(in: lo..<hi), attributes: attrs))
                    }
                    if line.end < range.upperBound, line.end < unit.length, unit.string.character(at: line.end) == 0x0A { out.append(NSAttributedString(string: "\n")) }
                }
            }
        }
        return try? out.data(from: NSRange(location: 0, length: out.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }

    @discardableResult
    private func write(to board: NSPasteboard) -> Bool {
        let text = selectedText
        guard !text.isEmpty else { return false }
        board.clearContents()
        board.setString(text, forType: .string)
        if let rtf = selectedRTF() { board.setData(rtf, forType: .rtf) }
        return true
    }

    @objc func copy(_ sender: Any?) { write(to: MarkdownPasteboard.current) }

    override func selectAll(_ sender: Any?) {
        guard let last = document.blocks.lastIndex(where: { !$0.units.isEmpty }), let first = document.blocks.firstIndex(where: { !$0.units.isEmpty }) else { return }
        let units = document.blocks[last].units
        setSelection(TextPosition(block: first, unit: 0, offset: 0), TextPosition(block: last, unit: units.count - 1, offset: units.last!.length))
    }

    /// 应用没有「编辑」菜单也能用 ⌘C / ⌘A
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers {
        case "c" where selectedRange != nil:
            copy(nil)
            return true
        case "a":
            selectAll(nil)
            return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let p = convert(event.locationInWindow, from: nil)
        let at = character(at: p)
        if let at, !contains(at, p) { // 在没选中的地方右键：先选中那个词
            let (a, b) = expand(at, .word)
            setSelection(a, b)
        }
        window?.makeFirstResponder(self)
        let menu = NSMenu()
        let text = selectedText
        if !text.isEmpty {
            let short = text.count > 12 ? text.prefix(12) + "…" : text[...]
            if !text.contains("\n") { menu.addItem(withTitle: "查询“\(short)”", action: #selector(lookUp(_:)), keyEquivalent: "").target = self }
            menu.addItem(withTitle: "拷贝", action: #selector(copy(_:)), keyEquivalent: "").target = self
        }
        if let at, let latex = document.blocks[at.block].units[at.unit].formulas[at.offset] {
            let item = menu.addItem(withTitle: "拷贝 LaTeX", action: #selector(copyString(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = latex
        }
        if let l = link(at: p) {
            let item = menu.addItem(withTitle: "拷贝链接", action: #selector(copyString(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = l.url.absoluteString
        }
        menu.addItem(withTitle: "全选", action: #selector(selectAll(_:)), keyEquivalent: "").target = self
        return menu
    }

    @objc private func copyString(_ sender: NSMenuItem) {
        guard let s = sender.representedObject as? String else { return }
        let board = MarkdownPasteboard.current
        board.clearContents()
        board.setString(s, forType: .string)
    }

    @objc private func lookUp(_ sender: Any?) {
        guard let (a, _) = selectedRange else { return }
        let b = document.blocks[a.block], u = b.units[a.unit]
        guard let l = u.lineIndex(atY: u.lines.first(where: { $0.end > a.offset })?.frame.midY ?? 0) else { return }
        let line = u.lines[l]
        let p = CGPoint(x: b.viewport.minX + u.origin.x + line.frame.minX + line.x(at: a.offset) - (views[a.block]?.scrollX ?? 0),
                        y: b.top + b.viewport.minY + u.origin.y + line.frame.minY + line.baseline)
        showDefinition(for: NSAttributedString(string: selectedText, attributes: [.font: NSFont.systemFont(ofSize: context.style.textSize)]), at: p)
    }

    /// 三指轻点 / 用力点按查词
    override func quickLook(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let at = character(at: p) else { return }
        let (a, b) = expand(at, .word)
        setSelection(a, b)
        lookUp(nil)
    }

    // MARK: 系统「服务」菜单

    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        if sendType == .string, returnType == nil, selectedRange != nil { return self }
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    @objc func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool { write(to: pboard) }

    // MARK: 拖走选中的文字

    private func dragSelection(_ event: NSEvent) {
        pressedInSelection = false
        let text = selectedText
        guard !text.isEmpty else { return }
        let item = NSDraggingItem(pasteboardWriter: text as NSString)
        let label = NSAttributedString(string: String(text.prefix(80)), attributes: [.font: NSFont.systemFont(ofSize: 12.5), .foregroundColor: NSColor(Theme.text)])
        let size = CGSize(width: min(260, label.size().width + 16), height: 26)
        let image = NSImage(size: size, flipped: false) { r in
            NSColor(Theme.panelSolid).withAlphaComponent(0.92).setFill()
            NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
            label.draw(with: r.insetBy(dx: 8, dy: 5), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            return true
        }
        let p = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(CGRect(x: p.x - 12, y: p.y - 13, width: size.width, height: size.height), contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    // MARK: 无障碍

    private var accessibilityCache: [Any]?

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "回答" }
    override func accessibilitySelectedText() -> String? { selectedText }

    override func accessibilityChildren() -> [Any]? {
        if let accessibilityCache { return accessibilityCache }
        var out: [Any] = []
        for (k, b) in document.blocks.enumerated() {
            for (u, unit) in b.units.enumerated() where unit.length > 0 {
                let e = BlockAccessibility()
                e.setAccessibilityParent(self)
                e.setAccessibilityRole(.staticText)
                if case .heading = b.block.kind { e.setAccessibilityRole(NSAccessibility.Role(rawValue: "AXHeading")) }
                let r = CGRect(x: b.viewport.minX + unit.origin.x, y: b.top + b.viewport.minY + unit.origin.y, width: min(unit.size.width, b.viewport.width), height: unit.size.height)
                e.setAccessibilityFrameInParentSpace(CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height))
                var text = unit.text(in: 0..<unit.length)
                if case .math(let s) = b.block.kind { text = "公式：" + LaTeXParser.parse(s).unicode }
                e.setAccessibilityValue(u == 0 ? Self.prefix(b).trimmingCharacters(in: .whitespaces) + (Self.prefix(b).isEmpty ? "" : " ") + text : text)
                if case .code(let c) = b.body { e.setAccessibilityLabel("\(c.title) 代码") }
                out.append(e)
                for (i, s) in unit.links.enumerated() {
                    guard let url = URL(string: s) else { continue }
                    let a = BlockAccessibility()
                    a.setAccessibilityParent(self)
                    a.setAccessibilityRole(.link)
                    let name = unit.lines.flatMap(\.runs).filter { $0.link == i }.map { unit.text(in: $0.start..<$0.end) }.joined()
                    a.setAccessibilityLabel(name)
                    a.setAccessibilityURL(url)
                    a.setAccessibilityFrameInParentSpace(CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height))
                    a.press = { [weak self] in self?.openLink(url) }
                    out.append(a)
                }
            }
            if let c = views[k]?.copyControl { out.append(c) }
        }
        accessibilityCache = out
        return out
    }

    // MARK: 验收用

    var blockViews: [Int: BlockView] { views }
    var renderContext: RenderContext { context }
    var revealTimeline: RevealTimeline { timeline }
}

extension MarkdownDocumentView: NSDraggingSource, @preconcurrency NSServicesMenuRequestor {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}

private final class BlockAccessibility: NSAccessibilityElement {
    var press: (() -> Void)?
    override func accessibilityPerformPress() -> Bool {
        guard let press else { return false }
        press()
        return true
    }
}
