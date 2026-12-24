import Foundation

/// 磁盘上的一段对话。和界面用的 `Conversation` 分开，图片只存引用。
/// 除了必需的几项都是可选的：以后加字段、旧文件缺字段都能读。
struct StoredConversation: Codable {
    var version: Int?
    var id: String
    var title: String
    /// 用户自己改过名字，不再自动生成
    var hasCustomTitle: Bool?
    var createdAt: Date
    var updatedAt: Date
    var isPinned: Bool?
    var messages: [StoredMessage]
}

struct StoredMessage: Codable {
    var id: String
    var role: ChatRole
    var text: String
    var displayText: String?
    var commandLabel: String?
    var images: [StoredImage]?
    var sources: [CitationSource]?
    var modelName: String?
    var createdAt: Date
    var status: StoredStatus?
}

struct StoredImage: Codable, Hashable {
    var id: String
    /// `images` 目录里的文件名
    var file: String
    var mimeType: String
    var pixelWidth: Int
    var pixelHeight: Int
    var source: String?
}

struct StoredStatus: Codable {
    /// complete / stopped / failed / unfinished（保存时还在生成）
    var kind: String
    var message: String?
    var detail: String?
    var recovery: String?
}

// MARK: - 互相转换

extension StoredConversation {
    init(_ conversation: Conversation, hasCustomTitle: Bool) {
        self.init(
            version: 1, id: conversation.id, title: conversation.title, hasCustomTitle: hasCustomTitle ? true : nil,
            createdAt: conversation.createdAt, updatedAt: conversation.updatedAt, isPinned: conversation.isPinned ? true : nil,
            messages: conversation.messages.map(StoredMessage.init)
        )
    }

    /// `image` 返回 nil 的图片（文件丢了）会被略过
    func conversation(image: (StoredImage) -> Data?) -> Conversation {
        Conversation(
            id: id, title: title, createdAt: createdAt, updatedAt: updatedAt, isPinned: isPinned ?? false,
            messages: messages.map { $0.message(image: image) }
        )
    }

    var imageFiles: Set<String> { Set(messages.flatMap { $0.images ?? [] }.map(\.file)) }
}

extension StoredMessage {
    init(_ m: ChatMessage) {
        self.init(
            id: m.id, role: m.role, text: m.text, displayText: m.displayText, commandLabel: m.commandLabel,
            images: m.images.isEmpty ? nil : m.images.map(StoredImage.init),
            sources: m.sources.isEmpty ? nil : m.sources, modelName: m.modelName, createdAt: m.createdAt,
            status: StoredStatus(m.status)
        )
    }

    func message(image: (StoredImage) -> Data?) -> ChatMessage {
        ChatMessage(
            id: id, role: role, text: text, displayText: displayText, commandLabel: commandLabel,
            images: (images ?? []).compactMap { stored in
                image(stored).map {
                    ImageAttachment(id: stored.id, data: $0, mimeType: stored.mimeType, pixelWidth: stored.pixelWidth,
                                    pixelHeight: stored.pixelHeight, source: stored.source)
                }
            },
            sources: sources ?? [], modelName: modelName, createdAt: createdAt,
            status: status?.status(hasText: !text.isEmpty) ?? .complete
        )
    }
}

extension StoredImage {
    init(_ image: ImageAttachment) {
        self.init(
            id: image.id, file: SafeFileName.make(image.id) + (image.mimeType == "image/jpeg" ? ".jpg" : ".png"),
            mimeType: image.mimeType, pixelWidth: image.pixelWidth, pixelHeight: image.pixelHeight, source: image.source
        )
    }
}

extension StoredStatus {
    init?(_ status: MessageStatus) {
        switch status {
        case .complete: return nil
        case .stopped: self.init(kind: "stopped")
        case .waiting, .streaming: self.init(kind: "unfinished")
        case .failed(let f): self.init(kind: "failed", message: f.message, detail: f.detail, recovery: f.recovery.rawValue)
        }
    }

    func status(hasText: Bool) -> MessageStatus {
        switch kind {
        case "stopped":
            .stopped
        case "failed":
            .failed(ChatFailure(message: message ?? "上次没有成功。", detail: detail,
                                recovery: recovery.flatMap(ChatFailure.Recovery.init) ?? .retry))
        case "unfinished":
            // 生成到一半 App 就退出了：不能再显示成「正在生成」
            hasText ? .stopped : .failed(ChatFailure(message: "上次还没收到回答就退出了。", detail: nil, recovery: .retry))
        default:
            .complete
        }
    }
}

/// id 直接当文件名用；里面有奇怪字符时换成编码，避免写到别的目录去
enum SafeFileName {
    static func make(_ id: String) -> String {
        let isPlain = !id.isEmpty && id.count <= 100
            && id.unicodeScalars.allSatisfy { $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil || $0 == "-" || $0 == "_") }
        if isPlain { return id }
        // FNV-1a 两遍拼成 128 位，只求稳定、不重名
        func hash(_ seed: UInt64) -> String {
            let value = id.utf8.reduce(seed) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
            return String(value, radix: 16)
        }
        return "x-\(hash(0xcbf29ce484222325))-\(hash(0x84222325cbf29ce4))"
    }
}
