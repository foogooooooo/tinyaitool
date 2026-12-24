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
        // 流式期间每次保存都会算，只处理开头一段
        String(plainText(String(markdown.prefix(1200))).prefix(previewLimit))
    }

    /// 去掉 Markdown 符号，压成一行
    static func plainText(_ markdown: String) -> String {
        let lines = markdown.split(whereSeparator: \.isNewline).compactMap { raw -> String? in
            var line = raw.trimmingCharacters(in: .whitespaces)
            // 代码围栏、分隔线、表格的 |---| 行
            if line.hasPrefix("```") || line.hasPrefix("~~~") || line.wholeMatch(of: #/[-*_=|:\s]+/#) != nil { return nil }
            line = line.replacing(#/^(?:>\s*)+/#, with: "")
                .replacing(#/^(?:#{1,6}\s+|[-*+]\s+(?:\[[ xX]\]\s+)?|\d+[.)]\s+)/#, with: "")
            if line.hasPrefix("|") || line.hasSuffix("|") { line = line.replacingOccurrences(of: "|", with: " ") }
            return line
                .replacing(#/!?\[([^\]]*)\]\([^)\s]*(?:\s+"[^"]*")?\)/#) { $0.output.1 }
                .replacing(#/\*\*|__|~~|`/#, with: "")
                // 单个星号 / 下划线：只去掉成对包着字的，2 * 3 和 snake_case 不动
                .replacing(#/\*(\S(?:[^*]*\S)?)\*/#) { $0.output.1 }
                .replacing(#/(^|[\s（(，。])_(\S(?:[^_]*\S)?)_(?=$|[\s）)，。])/#) { "\($0.output.1)\($0.output.2)" }
        }
        return lines.joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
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
                blocks.append("## 提问")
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
