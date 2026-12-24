import Foundation

/// 发给模型的一轮。同一轮里的文字和图片已经合并好。
struct ChatTurn: Equatable, Sendable {
    var role: ChatRole
    var text: String
    var images: [ImageAttachment]
}

/// 把界面上的消息整理成模型能接受的历史
enum ChatHistory {
    /// 最多带几张图
    static let maxImages = 6
    /// 历史图片加起来的上限。Gemini 整个请求不能超过 20MB，base64 还会再大三分之一。
    static let maxImageBytes = 14_000_000

    /// - 没有内容的回答（失败、还在等首字）跳过；停下来的、出错但有半截的保留
    /// - 连续同角色合并，保证一问一答交替，并且从提问开始
    /// - 图片只带最近的，去掉的地方留一句说明，免得模型凭空猜
    static func turns(from messages: [ChatMessage]) -> [ChatTurn] {
        let kept = recentImages(in: messages)
        var turns: [ChatTurn] = []
        for message in messages {
            let images = message.images.filter { kept.contains($0.id) }
            var text = message.text
            let dropped = message.images.count - images.count
            if dropped > 0 {
                let note = "（这里原来有 \(dropped) 张图片，已省略）"
                text = isBlank(text) ? note : text + "\n\n" + note
            }
            if isBlank(text), images.isEmpty { continue }
            if message.role == .assistant, turns.isEmpty { continue }

            if var last = turns.last, last.role == message.role {
                last.text = [last.text, text].filter { !isBlank($0) }.joined(separator: "\n\n")
                last.images += images
                turns[turns.count - 1] = last
            } else {
                turns.append(ChatTurn(role: message.role, text: text, images: images))
            }
        }
        return turns
    }

    private static func recentImages(in messages: [ChatMessage]) -> Set<String> {
        var kept = Set<String>()
        var bytes = 0
        let current = messages.last { $0.role == .user }?.id
        for message in messages.reversed() {
            for image in message.images.reversed() {
                bytes += image.data.count
                // 这一次刚发的图不因为体积丢掉：真的太大时由服务端说明，好过悄悄少一张
                guard kept.count < maxImages, bytes <= maxImageBytes || message.id == current else { return kept }
                kept.insert(image.id)
            }
        }
        return kept
    }

    private static func isBlank(_ s: String) -> Bool {
        s.allSatisfy(\.isWhitespace)
    }
}
