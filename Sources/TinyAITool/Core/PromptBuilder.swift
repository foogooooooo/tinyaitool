import Foundation

/// 把快捷指令和用户的内容拼成发给模型的文字
enum PromptBuilder {
    static func compose(command: QuickCommand, body: String) -> String {
        let content = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return content.isEmpty ? command.prompt : command.prompt + "\n\n---\n" + content
    }
}
