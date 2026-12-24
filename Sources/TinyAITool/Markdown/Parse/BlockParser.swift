import Foundation

/// 逐行推进的块解析状态机。是值类型：流式时对「还没收完的最后一行」复制一份状态试着解析，不影响正式状态。
///
/// 和 CommonMark 不同的地方（都是为了 AI 回答）：
/// - 没有「缩进四格 = 代码」，列表缩进不齐也尽量认成嵌套；
/// - 段落里的单个换行按换行显示；
/// - 段落下面紧跟 `---` 是分隔线，不会把上一段变成标题。
struct BlockCore {
    private struct Container {
        enum Kind: Equatable { case quote, bullet(UInt8), ordered(UInt8) }
        var kind: Kind
        var id: Int
        /// 内容相对父容器的缩进列数
        var width = 0
        var markerIndent = 0
        var number = 0
        var first = 0
        var task: Bool?
        /// 已经产出过块（标记只画一次）
        var started = false
        var isItem: Bool { kind != .quote }
    }

    private enum Leaf {
        case none
        case paragraph([UInt8])
        case fence(ch: UInt8, count: Int, indent: Int, lang: String, lines: [[UInt16]])
        case table(aligns: [TableData.Align], rows: [[InlineText]])
        /// 收完的行、结束符、原文
        case math(lines: [String], close: [UInt8], raw: [UInt8])
    }

    private var containers: [Container] = []
    private var leaf: Leaf = .none
    private var nextID = 0
    /// 已经定稿、等外面取走的块
    var out: [MDBlock] = []

    // MARK: 光标

    private struct Cursor {
        let b: UnsafeBufferPointer<UInt8>
        var p: Int
        let end: Int
        var col = 0
        /// 上一个 tab 还剩几列没用掉
        var pending = 0

        init(b: UnsafeBufferPointer<UInt8>, p: Int, end: Int) {
            self.b = b
            self.p = p
            self.end = end
        }

        var peek: UInt8? { p < end ? b[p] : nil }

        var isBlank: Bool {
            var k = p
            while k < end { if b[k] != 0x20, b[k] != 0x09 { return false }; k += 1 }
            return true
        }

        /// 当前位置到第一个非空白的列数
        var indent: Int {
            var c = pending, k = p, col = self.col
            while k < end {
                if b[k] == 0x20 { c += 1; col += 1 } else if b[k] == 0x09 {
                    let w = 4 - col % 4
                    c += w
                    col += w
                } else { break }
                k += 1
            }
            return c
        }

        mutating func skip(cols: Int) {
            var left = cols
            let use = min(left, pending)
            pending -= use
            left -= use
            while left > 0, p < end {
                if b[p] == 0x20 { left -= 1; col += 1; p += 1 } else if b[p] == 0x09 {
                    let w = 4 - col % 4
                    col += w
                    p += 1
                    if w > left { pending = w - left }
                    left = max(0, left - w)
                } else { break }
            }
        }

        mutating func skipSpaces() { skip(cols: .max) }
        mutating func advance(_ n: Int = 1) { p += n; col += n }
        var rest: ArraySlice<UInt8> { ArraySlice(b[p..<end]) }
    }

    // MARK: 喂一行

    /// partial = 这一行还没收到换行符。看不出是什么的开头先不处理，画面保持原样。
    mutating func feed(_ b: UnsafeBufferPointer<UInt8>, _ lo: Int, _ hi: Int, partial: Bool) {
        var c = Cursor(b: b, p: lo, end: hi)
        if partial, c.isBlank { return }

        // 1. 对上已经打开的容器
        var matched = 0
        let inFence: Bool = if case .fence = leaf { true } else { false }
        matching: for box in containers {
            if box.kind == .quote {
                var probe = c
                probe.skipSpaces()
                guard probe.peek == 0x3E else { break }
                probe.advance()
                if probe.indent > 0 { probe.skip(cols: 1) }
                c = probe
            } else if !c.isBlank {
                let ind = c.indent
                if ind >= box.width {
                    c.skip(cols: box.width)
                } else if inFence {
                    c.skip(cols: ind) // 列表里的代码块，内容没跟着缩进也算在里面
                } else if ind >= box.markerIndent + 2, !isSibling(c, of: box) {
                    c.skip(cols: ind)
                } else {
                    break matching
                }
            }
            matched += 1
        }

        // 2. 正在收的代码块 / 公式块
        if matched == containers.count {
            switch leaf {
            case .fence(let ch, let count, let indent, let lang, var lines):
                var probe = c
                probe.skipSpaces()
                let rest = trimmedEnd(probe)
                let run = rest.prefix { $0 == ch }.count
                if run > 0, run == rest.count {
                    if partial { return } // 可能正在收结束的围栏
                    if run >= count {
                        closeLeaf()
                        return
                    }
                }
                c.skip(cols: min(indent, c.indent))
                leaf = .none
                var line = Array(repeating: UInt16(0x20), count: c.pending)
                line.append(contentsOf: String(decoding: c.rest, as: UTF8.self).utf16)
                lines.append(line)
                leaf = .fence(ch: ch, count: count, indent: indent, lang: lang, lines: lines)
                return
            case .math(var lines, let close, var raw) where !c.isBlank:
                if partial { return }
                let text = trimmedEnd(c)
                raw.append(contentsOf: text)
                raw.append(0x0A)
                if let r = find(close, in: text) {
                    let body = text[text.startIndex..<r]
                    if !body.allSatisfy({ $0 == 0x20 || $0 == 0x09 }) { lines.append(String(decoding: body, as: UTF8.self)) }
                    leaf = .math(lines: lines, close: close, raw: raw)
                    closeLeaf(complete: true)
                    let after = text[(r + close.count)...]
                    if after.contains(where: { $0 != 0x20 && $0 != 0x2E }) { leaf = .paragraph(Array(after)) }
                    return
                }
                lines.append(String(decoding: text, as: UTF8.self))
                leaf = .math(lines: lines, close: close, raw: raw)
                return
            default:
                break
            }
        } else if inFence {
            closeUnmatched(matched)
        }

        // 3. 空行
        if c.isBlank {
            closeLeaf()
            if let q = containers[matched...].firstIndex(where: { $0.kind == .quote }) { closeUnmatched(q) }
            return
        }

        // 4. 新块开头，可能一行开好几层：`> - ## 标题`
        while true {
            let ind = c.indent
            var t = c
            t.skipSpaces()
            guard let ch = t.peek else { return } // `- ` 后面没有内容：空列表项
            if partial, isAmbiguous(t) { return }

            if ch == 0x3E {
                closeUnmatched(matched)
                closeLeaf()
                t.advance()
                if t.indent > 0 { t.skip(cols: 1) }
                push(.quote)
                matched = containers.count
                c = t
                continue
            }
            if isRule(t) {
                if partial { return }
                closeUnmatched(matched)
                closeLeaf()
                emit(.rule)
                return
            }
            if let m = marker(t) {
                if partial, taskFollows(t, m) { return }
                openItem(m, indent: ind, matched: matched, cursor: &t)
                matched = containers.count
                c = t
                readTask(&c)
                continue
            }
            if startLeaf(t, matched: matched, partial: partial) { return }
            break
        }

        // 5. 普通文字
        var t = c
        t.skipSpaces()
        let text = Array(t.rest)
        if case .paragraph(var body) = leaf {
            // 续行（引用、列表里没跟上缩进的也算「懒续行」）
            if matched == containers.count, !partial {
                if let align = delimiterRow(text), let split = tableHeader(body, columns: align.count) {
                    leaf = split.before.isEmpty ? .none : .paragraph(split.before)
                    closeLeaf()
                    leaf = .table(aligns: split.aligns(align), rows: [split.cells])
                    return
                }
                if text.count >= 2, text.allSatisfy({ $0 == 0x3D }), !body.contains(0x0A) {
                    leaf = .none
                    emit(.heading(1, inline(body, open: false)))
                    return
                }
            }
            leaf = .none
            body.append(0x0A)
            body.append(contentsOf: text)
            leaf = .paragraph(body)
            return
        }
        if case .table(let aligns, var rows) = leaf, matched == containers.count {
            if text.contains(0x7C) {
                let cells = splitRow(text, columns: aligns.count, open: partial)
                if partial, cells.allSatisfy(\.isEmpty) { return }
                leaf = .none
                rows.append(cells)
                leaf = .table(aligns: aligns, rows: rows)
                return
            }
            if partial { return }
        }
        closeUnmatched(matched)
        closeLeaf()
        leaf = .paragraph(text)
    }

    /// 收尾。open = 还会有后续：未闭合的都按正在进行显示；否则全部定稿。
    mutating func finish(open: Bool) {
        if open { closeLeaf(open: true) } else { closeUnmatched(0) }
    }

    // MARK: 流式时「还看不出是什么」的行首

    private func isAmbiguous(_ c: Cursor) -> Bool {
        let r = c.rest
        guard let f = r.first else { return true }
        func only(_ set: [UInt8]) -> Bool { r.allSatisfy { set.contains($0) } }
        switch f {
        case 0x23, 0x3E: return only([f, 0x20]) // # >
        case 0x2D, 0x2B, 0x2A, 0x5F, 0x3D: return only([f, 0x20]) // - + * _ =
        case 0x60: // `
            let run = r.prefix { $0 == 0x60 }.count
            return run == r.count || (run >= 3 && !r.dropFirst(run).contains(0x60))
        case 0x7E:
            let run = r.prefix { $0 == 0x7E }.count
            return run == r.count || run >= 3
        case 0x24: return r.count < 2 || (r[r.startIndex + 1] == 0x24 && find([0x24, 0x24], in: r.dropFirst(2)) == nil)
        case 0x5C: return r.count < 2 || (r[r.startIndex + 1] == 0x5B && find([0x5C, 0x5D], in: r.dropFirst(2)) == nil)
        case 0x7C: // | 表头等分隔行到了再说
            if case .table = leaf { return false }
            return true
        case 0x30...0x39:
            let digits = r.prefix { $0 >= 0x30 && $0 <= 0x39 }.count
            let rest = r.dropFirst(digits)
            guard digits <= 9, let d = rest.first else { return digits <= 9 }
            return (d == 0x2E || d == 0x29) && rest.dropFirst().allSatisfy { $0 == 0x20 }
        default: return false
        }
    }

    /// 列表标记后面是 `[`、`[x`、`[x]`：可能是任务框，等它收完
    private func taskFollows(_ c: Cursor, _ m: MarkerInfo) -> Bool {
        let a = Array(c.rest.dropFirst(m.length).drop { $0 == 0x20 })
        guard a.first == 0x5B, a.count <= 4 else { return false }
        if a.count >= 2, ![0x20, 0x78, 0x58].contains(a[1]) { return false }
        if a.count >= 3, a[2] != 0x5D { return false }
        return a.count < 4 || a[3] == 0x20
    }

    // MARK: 列表

    private struct MarkerInfo {
        var kind: Container.Kind
        var number: Int
        /// 标记本身占几个字节
        var length: Int
    }

    private func marker(_ c: Cursor) -> MarkerInfo? {
        guard let f = c.peek else { return nil }
        func gap(_ k: Int) -> Bool { k >= c.end || c.b[k] == 0x20 || c.b[k] == 0x09 }
        let interrupts: Bool = if case .paragraph = leaf { true } else { false }
        if f == 0x2D || f == 0x2B || f == 0x2A {
            guard gap(c.p + 1) else { return nil }
            if interrupts, c.p + 1 >= c.end { return nil }
            return MarkerInfo(kind: .bullet(f), number: 0, length: 1)
        }
        guard f >= 0x30, f <= 0x39 else { return nil }
        var k = c.p, v = 0
        while k < c.end, c.b[k] >= 0x30, c.b[k] <= 0x39, k - c.p < 9 { v = v * 10 + Int(c.b[k] - 0x30); k += 1 }
        guard k < c.end, c.b[k] == 0x2E || c.b[k] == 0x29, gap(k + 1) else { return nil }
        if interrupts, k + 1 >= c.end || v > 999 { return nil }
        return MarkerInfo(kind: .ordered(c.b[k]), number: v, length: k + 1 - c.p)
    }

    private func isSibling(_ c: Cursor, of box: Container) -> Bool {
        var t = c
        t.skipSpaces()
        guard let m = marker(t), !isRule(t) else { return false }
        switch (m.kind, box.kind) {
        case (.bullet, .bullet): return c.indent < box.markerIndent + 2
        case (.ordered, .ordered): return true
        default: return false
        }
    }

    private mutating func openItem(_ m: MarkerInfo, indent: Int, matched: Int, cursor t: inout Cursor) {
        var number = m.number, first = m.number
        if matched < containers.count, containers[matched].kind == m.kind {
            // 同一个列表的下一项。全写成 1. 的也按顺序往下数。
            let prev = containers[matched]
            first = prev.first
            if m.number == prev.first { number = prev.number + 1 }
        }
        closeUnmatched(matched)
        closeLeaf()
        t.advance(m.length)
        let gap = t.indent
        let use = t.isBlank || gap >= 5 ? 1 : gap
        t.skip(cols: use)
        push(m.kind)
        let k = containers.count - 1
        containers[k].width = indent + m.length + max(1, use)
        containers[k].markerIndent = indent
        containers[k].number = number
        containers[k].first = first
    }

    private mutating func readTask(_ c: inout Cursor) {
        var t = c
        t.skipSpaces()
        let r = Array(t.rest.prefix(4))
        guard r.count >= 3, r[0] == 0x5B, r[2] == 0x5D, r.count == 3 || r[3] == 0x20 || r[3] == 0x09,
              r[1] == 0x20 || r[1] == 0x78 || r[1] == 0x58 else { return }
        containers[containers.count - 1].task = r[1] != 0x20
        t.advance(3)
        t.skipSpaces()
        c = t
    }

    private mutating func push(_ kind: Container.Kind) {
        containers.append(Container(kind: kind, id: nextID))
        nextID += 1
    }

    // MARK: 标题、代码、公式、分隔线

    private func isRule(_ c: Cursor) -> Bool {
        guard let f = c.peek, f == 0x2D || f == 0x2A || f == 0x5F else { return false }
        var n = 0
        for x in c.rest {
            if x == f { n += 1 } else if x != 0x20, x != 0x09 { return false }
        }
        return n >= 3
    }

    /// 单行就能确定的块。返回 true = 这一行处理完了。
    private mutating func startLeaf(_ c: Cursor, matched: Int, partial: Bool) -> Bool {
        let r = c.rest
        guard let f = r.first else { return false }
        switch f {
        case 0x23:
            let level = r.prefix { $0 == 0x23 }.count
            guard level <= 6 else { return false }
            var text = r.dropFirst(level)
            // 「##标题」少个空格的写法，中文回答里很常见
            let glued = level >= 2 && (text.first ?? 0) >= 0xE3
            guard text.isEmpty || text.first == 0x20 || text.first == 0x09 || glued else { return false }
            text = text.drop { $0 == 0x20 || $0 == 0x09 }
            while let l = text.last, l == 0x20 || l == 0x09 { text.removeLast() }
            let hashes = text.reversed().prefix { $0 == 0x23 }.count
            if hashes > 0 {
                var cut = text.dropLast(hashes)
                if partial || cut.isEmpty || cut.last == 0x20 {
                    while cut.last == 0x20 { cut.removeLast() }
                    text = cut
                }
            }
            if partial, text.isEmpty { return true }
            closeUnmatched(matched)
            closeLeaf()
            let t = inline(Array(text), open: partial)
            if !t.isEmpty { emit(.heading(level, t)) }
            return true
        case 0x60, 0x7E:
            let run = r.prefix { $0 == f }.count
            guard run >= 3 else { return false }
            let info = r.dropFirst(run)
            if f == 0x60, info.contains(0x60) { return false }
            if partial { return true }
            closeUnmatched(matched)
            closeLeaf()
            let lang = String(decoding: info, as: UTF8.self).trimmingCharacters(in: .whitespaces)
            leaf = .fence(ch: f, count: run, indent: c.indent, lang: String(lang.prefix { !" {,:".contains($0) }), lines: [])
            return true
        case 0x24, 0x5C:
            let open: [UInt8] = f == 0x24 ? [0x24, 0x24] : [0x5C, 0x5B]
            let close: [UInt8] = f == 0x24 ? [0x24, 0x24] : [0x5C, 0x5D]
            guard r.starts(with: open) else { return false }
            let body = r.dropFirst(2)
            if let e = find(close, in: body) {
                // 后面还有正文就是行内用法，交给段落
                guard body[(e + 2)...].allSatisfy({ $0 == 0x20 || $0 == 0x2E || $0 == 0x2C }) else { return false }
                let src = String(decoding: body[body.startIndex..<e], as: UTF8.self).trimmingCharacters(in: .whitespaces)
                guard !src.isEmpty else { return false }
                // `\[注意\]` 只是转义的方括号
                if f == 0x5C, !src.utf8.contains(where: { CharClass.isASCIIAlnum(UInt16($0)) }) { return false }
                closeUnmatched(matched)
                closeLeaf()
                emit(.math(src))
                return true
            }
            if partial { return true }
            closeUnmatched(matched)
            closeLeaf()
            let first = String(decoding: body, as: UTF8.self).trimmingCharacters(in: .whitespaces)
            leaf = .math(lines: first.isEmpty ? [] : [first], close: close, raw: Array(r) + [0x0A])
            return true
        default:
            return false
        }
    }

    private func find(_ needle: [UInt8], in hay: ArraySlice<UInt8>) -> Int? {
        var i = hay.startIndex
        while i + needle.count <= hay.endIndex {
            if hay[i] == needle[0], hay[i..<(i + needle.count)].elementsEqual(needle) { return i }
            i += 1
        }
        return nil
    }

    private func trimmedEnd(_ c: Cursor) -> ArraySlice<UInt8> {
        var r = c.rest
        while let l = r.last, l == 0x20 || l == 0x09 { r.removeLast() }
        return r
    }

    // MARK: 表格

    /// `|---|:--:|` → 每列对齐方式
    private func delimiterRow(_ t: [UInt8]) -> [TableData.Align]? {
        guard t.contains(0x2D), t.contains(0x7C),
              t.allSatisfy({ $0 == 0x7C || $0 == 0x2D || $0 == 0x3A || $0 == 0x20 || $0 == 0x09 }) else { return nil }
        var out: [TableData.Align] = []
        for cell in rawCells(t) {
            let c = cell.filter { $0 != 0x20 && $0 != 0x09 }
            guard c.contains(0x2D) else { return nil }
            out.append(c.first == 0x3A && c.last == 0x3A ? .center : c.last == 0x3A ? .right : .left)
        }
        return out.isEmpty ? nil : out
    }

    private struct HeaderSplit {
        var before: [UInt8]
        var cells: [InlineText]
        func aligns(_ a: [TableData.Align]) -> [TableData.Align] {
            (0..<cells.count).map { $0 < a.count ? a[$0] : .left }
        }
    }

    /// 段落的最后一行就是表头
    private func tableHeader(_ body: [UInt8], columns: Int) -> HeaderSplit? {
        let cut = body.lastIndex(of: 0x0A)
        let line = Array(body[(cut.map { $0 + 1 } ?? 0)...])
        guard line.contains(0x7C) else { return nil }
        let count = rawCells(line).count
        guard count == columns || line.first == 0x7C else { return nil }
        return HeaderSplit(before: cut.map { Array(body[..<$0]) } ?? [], cells: splitRow(line, columns: count, open: false))
    }

    /// 按 `|` 切开。反引号里的 `|` 不算，`\|` 是字面竖线。
    private func rawCells(_ t: [UInt8], respectCode: Bool = true, open: Bool = false) -> [[UInt8]] {
        var cells: [[UInt8]] = [[]]
        var i = 0
        var code = 0
        func run(at k: Int) -> Int {
            var e = k
            while e < t.count, t[e] == 0x60 { e += 1 }
            return e - k
        }
        while i < t.count {
            let c = t[i]
            if c == 0x5C, i + 1 < t.count, t[i + 1] == 0x7C {
                cells[cells.count - 1].append(0x7C)
                i += 2
                continue
            }
            if c == 0x60, respectCode {
                let len = run(at: i)
                if code == len { code = 0 } else if code == 0 {
                    // 后面还有同样长的反引号才算代码的开头；流式时当它会来
                    if open { code = len }
                    var k = i + len
                    while k < t.count {
                        let other = run(at: k)
                        if other == len { code = len; break }
                        k += max(1, other)
                    }
                }
                cells[cells.count - 1].append(contentsOf: t[i..<(i + len)])
                i += len
                continue
            }
            if c == 0x7C, code == 0 { cells.append([]) } else { cells[cells.count - 1].append(c) }
            i += 1
        }
        func blank(_ c: [UInt8]) -> Bool { c.allSatisfy { $0 == 0x20 || $0 == 0x09 } }
        if cells.count > 1, t.first == 0x7C || blank(cells[0]) { cells.removeFirst() }
        if cells.count > 1, blank(cells[cells.count - 1]) { cells.removeLast() }
        return cells
    }

    private func splitRow(_ t: [UInt8], columns: Int, open: Bool) -> [InlineText] {
        var raw = rawCells(t, open: open)
        if raw.count < columns, !open {
            let strict = rawCells(t, respectCode: false)
            if strict.count == columns { raw = strict }
        }
        let endsInCell = open && (t.last != 0x7C || raw.last?.last == 0x7C)
        return (0..<columns).map { k in
            guard k < raw.count else { return InlineText() }
            var cell = raw[k][...]
            while let f = cell.first, f == 0x20 || f == 0x09 { cell.removeFirst() }
            while let l = cell.last, l == 0x20 || l == 0x09 { cell.removeLast() }
            return inline(Array(cell), open: endsInCell && k == raw.count - 1)
        }
    }

    // MARK: 收叶子、收容器

    private func inline(_ b: [UInt8], open: Bool) -> InlineText {
        InlineParser.parse(Array(String(decoding: b, as: UTF8.self).utf16), isOpen: open)
    }

    private mutating func closeLeaf(open: Bool = false, complete: Bool = false) {
        let l = leaf
        if !open { leaf = .none }
        switch l {
        case .none:
            break
        case .paragraph(var body):
            if open { // 最后一行像表头：等分隔行到了再决定，免得先露出一排竖线
                let cut = body.lastIndex(of: 0x0A)
                let start = cut.map { $0 + 1 } ?? 0
                if start < body.count, body[start] == 0x7C { body.removeSubrange((cut ?? 0)...) }
            }
            let t = inline(body, open: open)
            if !t.isEmpty { emit(.paragraph(t)) }
        case .fence(_, _, _, let lang, var lines):
            // 结尾的空行先不占高度，后面真有代码再补上
            while let last = lines.last, last.allSatisfy({ $0 == 0x20 || $0 == 0x09 }) { lines.removeLast() }
            emit(.code(CodeData(language: lang, lines: lines)))
        case .table(let aligns, let rows):
            emit(.table(TableData(aligns: aligns, rows: rows)))
        case .math(let lines, _, let raw):
            if complete || open {
                if !lines.isEmpty { emit(.math(lines.joined(separator: "\n"))) }
            } else { // 始终没闭合：原文放出来，不吞内容
                let units = Array(String(decoding: raw.dropLast(), as: UTF8.self).utf16)
                emit(.paragraph(InlineText(units: units, runs: [InlineRun(start: 0, end: units.count)])))
            }
        }
    }

    private mutating func closeUnmatched(_ matched: Int) {
        guard matched < containers.count else {
            if matched == 0 { closeLeaf() }
            return
        }
        closeLeaf()
        while containers.count > matched {
            if let last = containers.last, last.isItem, !last.started { emit(.paragraph(InlineText())) }
            containers.removeLast()
        }
    }

    private mutating func emit(_ kind: MDBlock.Kind) {
        var nest: [Nest] = []
        nest.reserveCapacity(containers.count)
        var depth = 0
        for k in containers.indices {
            let c = containers[k]
            guard c.isItem else {
                nest.append(Nest(kind: .quote, id: c.id))
                continue
            }
            var item = Nest(kind: .bullet, id: c.id)
            var marker = Marker.bullet(depth: depth)
            if case .ordered(let d) = c.kind {
                item.kind = .ordered
                item.digits = String(c.number).count
                marker = .number(c.number, paren: d == 0x29)
            }
            if let done = c.task {
                item.kind = .task
                marker = .task(done: done)
            }
            if !c.started { item.marker = marker }
            depth += 1
            containers[k].started = true
            nest.append(item)
        }
        out.append(MDBlock(kind: kind, nest: nest))
    }
}

/// 整篇文档的增量解析。每次给完整文字，只处理新增的部分。
struct MDParser {
    /// 已定稿，之后不会再变
    private(set) var closed: [MDBlock] = []
    /// 最后还在变的几块
    private(set) var tail: [MDBlock] = []

    private var core = BlockCore()
    private var lastText = ""
    private var buffer: [UInt8] = []
    private var lineStart = 0
    private var scanned = 0
    private var sawCR = false
    private var lastOpen = false

    var count: Int { closed.count + tail.count }
    subscript(i: Int) -> MDBlock { i < closed.count ? closed[i] : tail[i - closed.count] }

    /// 返回从第几块开始可能有变化
    @discardableResult
    mutating func update(_ newText: String, isOpen: Bool) -> Int {
        var text = newText
        text.makeContiguousUTF8()
        let old = lastText.utf8.count
        let grew = Self.hasPrefix(text, lastText)
        if grew, text.utf8.count == old, isOpen == lastOpen { return count }
        if !grew { self = MDParser() }
        let from = closed.count
        append(text, from: grew ? old : 0)
        lastText = text
        lastOpen = isOpen

        buffer.withUnsafeBufferPointer { b in
            while scanned < b.count {
                if b[scanned] == 0x0A {
                    core.feed(b, lineStart, scanned, partial: false)
                    lineStart = scanned + 1
                }
                scanned += 1
            }
        }
        closed.append(contentsOf: core.out)
        core.out.removeAll(keepingCapacity: true)
        if lineStart > 65536 { // 用掉的行不再需要
            buffer.removeFirst(lineStart)
            scanned -= lineStart
            lineStart = 0
        }

        var probe = core
        buffer.withUnsafeBufferPointer { b in
            if lineStart < b.count { probe.feed(b, lineStart, b.count, partial: isOpen) }
        }
        probe.finish(open: isOpen)
        tail = probe.out
        return from
    }

    private static func hasPrefix(_ a: String, _ b: String) -> Bool {
        let n = b.utf8.count
        if n == 0 { return true }
        if a.utf8.count < n { return false }
        return a.utf8.withContiguousStorageIfAvailable { x in
            b.utf8.withContiguousStorageIfAvailable { y in memcmp(x.baseAddress!, y.baseAddress!, n) == 0 } ?? false
        } ?? false
    }

    /// 统一换行符；空字符换成替换符
    private mutating func append(_ text: String, from start: Int) {
        text.utf8.withContiguousStorageIfAvailable { u in
            for k in start..<u.count {
                let c = u[k]
                if c == 0x0A, sawCR { sawCR = false; continue }
                sawCR = c == 0x0D
                if c == 0 { buffer.append(contentsOf: [0xEF, 0xBF, 0xBD]) } else { buffer.append(c == 0x0D ? 0x0A : c) }
            }
        }
    }
}
