import Foundation

/// 由对话内容生成标题、摘要和导出文字。都是纯函数。
enum ConversationText {
    static let titleLimit = 24
    static let previewLimit = 120

    // MARK: - 标题

    /// 用第一条提问当标题
    static func title(for conversation: Conversation) -> String {
        guard let question = conversation.messages.first(where: { $0.role == .user }) else { return "新对话" }
        // 只看开头就够，提问可能是一整篇文章
        let lines = String((question.displayText ?? question.text).prefix(2000))
            .split(whereSeparator: \.isNewline)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            // 跳过代码围栏、分隔线这种没有字的行
            .filter { line in line.contains { $0.isLetter || $0.isNumber } && !line.hasPrefix("```") }
        if var first = lines.first {
            // 快捷指令的第一行只是指令名，都叫「翻译一下」就分不清了，把原文接上
            if first == question.commandLabel, lines.count > 1 { first += "：" + lines[1] }
            return clip(first, titleLimit)
        }
        if let label = question.commandLabel, !label.isEmpty { return clip(label, titleLimit) }
        return question.images.isEmpty ? "新对话" : "图片提问"
    }

    /// 用户自己起的名字：去掉换行和多余空白
    static func cleanTitle(_ raw: String) -> String {
        clip(raw.split(whereSeparator: \.isWhitespace).joined(separator: " "), 100)
    }

    // MARK: - 摘要

    static func summary(of conversation: Conversation) -> ConversationSummary {
        let answers = conversation.messages.reversed().lazy.filter { $0.role == .assistant }
        let preview: String
        if let answer = answers.first(where: { !$0.text.allSatisfy(\.isWhitespace) }) {
            preview = Self.preview(answer.text)
        } else if case .failed(let failure)? = answers.first?.status {
            preview = failure.message
        } else {
            preview = ""
        }
        return ConversationSummary(
            id: conversation.id,
            title: conversation.title,
            preview: preview,
            modelName: answers.compactMap(\.modelName).first,
            hasImage: conversation.messages.contains { !$0.images.isEmpty },
            isPinned: conversation.isPinned,
            messageCount: conversation.messages.count,
            createdAt: conversation.createdAt,
            updatedAt: conversation.updatedAt
        )
    }

    static func preview(_ markdown: String) -> String {
        String(plainText(markdown, limit: previewLimit).prefix(previewLimit))
    }

    /// 去掉 Markdown 符号，压成一行；凑够 `limit` 个字就停。
    ///
    /// 流式期间每次保存都要在主线程算一遍，所以逐字扫描，不用正则（实测差几十倍）。
    static func plainText(_ markdown: String, limit: Int = .max) -> String {
        var out: [Character] = []
        var rest = markdown[...]
        while !rest.isEmpty {
            let raw = rest.prefix { !$0.isNewline }
            rest = rest[raw.endIndex...].dropFirst()
            guard let content = MarkdownLine.content(raw) else { continue }
            for character in MarkdownLine.inline(content) {
                // 连续空白只留一个
                if character.isWhitespace {
                    if out.last != " ", !out.isEmpty { out.append(" ") }
                } else {
                    out.append(character)
                }
            }
            if out.last != " ", !out.isEmpty { out.append(" ") }
            if out.count > limit { break }
        }
        if out.last == " " { out.removeLast() }
        return String(out)
    }

    // MARK: - 导出

    static func markdown(_ conversation: Conversation, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"

        var blocks = ["# \(conversation.title)", "> \(formatter.string(from: conversation.createdAt)) · TinyAITool"]
        for message in conversation.messages {
            switch message.role {
            case .user:
                blocks.append("## 提问" + (message.commandLabel.map { "（\($0)）" } ?? ""))
                blocks += message.images.map { "（图片：\($0.source ?? "未命名")，\($0.pixelWidth) × \($0.pixelHeight)）" }
                blocks.append(message.displayText ?? message.text)
            case .assistant:
                blocks.append("## 回答" + (message.modelName.map { "（\($0)）" } ?? ""))
                blocks.append(message.text)
                if case .failed(let failure) = message.status { blocks.append("> 没有完成：\(failure.message)") }
                if message.status == .stopped { blocks.append("> 到这里被手动停止。") }
                if !message.sources.isEmpty {
                    let list = message.sources.enumerated().map { "\($0 + 1). [\(escapeLinkText($1.title))](\($1.url))" }
                    blocks.append("来源：\n\n" + list.joined(separator: "\n"))
                }
            }
        }
        return blocks.map { $0.trimmingCharacters(in: .newlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n") + "\n"
    }

    private static func escapeLinkText(_ s: String) -> String {
        s.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
    }

    private static func clip(_ s: String, _ limit: Int) -> String {
        s.count > limit ? s.prefix(limit - 1) + "…" : s
    }
}

/// 一行 Markdown 里去掉符号后的文字。只求摘要读着顺，不是完整的解析器。
private enum MarkdownLine {
    /// 去掉行首的标题、列表、引用符号。代码围栏、分隔线、表格的 `|---|` 行没有内容，返回 nil。
    static func content(_ raw: Substring) -> ArraySlice<Character>? {
        // 摘要只要一百多字，超长的一行不用全看
        var line = Array(raw.prefix(2000))[...]
        func trimStart() { line = line.drop(while: \.isWhitespace) }
        trimStart()
        if line.starts(with: "```") || line.starts(with: "~~~") { return nil }
        if line.allSatisfy({ "-*_=|:".contains($0) || $0.isWhitespace }) { return nil }

        while line.first == ">" {
            line = line.dropFirst()
            trimStart()
        }
        let hashes = line.prefix { $0 == "#" }.count
        if (1...6).contains(hashes), line.dropFirst(hashes).first?.isWhitespace == true {
            line = line.dropFirst(hashes)
        } else if let mark = line.first, "-*+".contains(mark), line.dropFirst().first?.isWhitespace == true {
            line = line.dropFirst()
            trimStart()
            if line.starts(with: "[ ] ") || line.starts(with: "[x] ") || line.starts(with: "[X] ") { line = line.dropFirst(4) }
        } else {
            let digits = line.prefix { $0.isASCII && $0.isNumber }.count
            let rest = line.dropFirst(digits)
            if (1...4).contains(digits), rest.first == "." || rest.first == ")", rest.dropFirst().first?.isWhitespace == true {
                line = rest.dropFirst()
            }
        }
        let isTable = line.first == "|" || line.last { !$0.isWhitespace } == "|"
        return isTable ? line.map { $0 == "|" ? " " : $0 }[...] : line
    }

    /// 去掉加粗、斜体、删除线、行内代码的符号，链接和图片只留文字
    static func inline(_ text: ArraySlice<Character>) -> [Character] {
        var out: [Character] = []
        var i = text.startIndex
        // 已经打开、等着收尾的单个 * 和 _
        var openStar = false, openUnderscore = false
        func isWord(_ c: Character?) -> Bool { c.map { $0.isLetter || $0.isNumber } ?? false }

        while i < text.endIndex {
            let c = text[i]
            let previous = i > text.startIndex ? text[i - 1] : nil
            let run = "*_~".contains(c) ? text[i...].prefix { $0 == c }.count : 1
            let next = i + run < text.endIndex ? text[i + run] : nil
            switch c {
            case "`":
                break
            case "*", "~":
                if run == 1 {
                    let closes = openStar && previous?.isWhitespace == false
                    let opens = c == "*" && next?.isWhitespace == false && text[(i + 1)...].dropFirst().contains("*")
                    if closes { openStar = false } else if opens { openStar = true } else { out.append(c) }
                }
            case "_":
                let closes = openUnderscore && !isWord(next)
                let opens = !isWord(previous) && next?.isWhitespace == false && text[(i + run)...].contains("_")
                if closes {
                    openUnderscore = false
                } else if opens {
                    openUnderscore = true
                } else {
                    out += Array(repeating: c, count: run)
                }
            case "!" where next == "[" && link(in: text, at: i + 1) != nil:
                break
            case "[":
                if let (label, end) = link(in: text, at: i) {
                    out += inline(label)
                    i = end
                    continue
                }
                out.append(c)
            default:
                out.append(c)
            }
            i += run
        }
        return out
    }

    /// `[文字](地址)`：返回文字和整段结束的位置
    private static func link(in text: ArraySlice<Character>, at start: Int) -> (label: ArraySlice<Character>, end: Int)? {
        guard let close = text[start...].firstIndex(of: "]"), close + 1 < text.endIndex, text[close + 1] == "(",
              let end = text[close...].firstIndex(of: ")") else { return nil }
        return (text[(start + 1)..<close], end + 1)
    }
}
