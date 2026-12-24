import Foundation

enum APIProvider: String, Codable, Sendable {
    case gemini
    case vertex
    case openai
}

struct APIProfile: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var provider: APIProvider
    var baseURL: String
    var apiKey: String
    var model: String
    var enableWebSearchByDefault: Bool
    var presetId: String?
    var vertexProject: String?
    var vertexRegion: String?
    var vertexAuthMode: String? // "adc" | "apikey"

    init(
        id: String,
        name: String,
        provider: APIProvider,
        baseURL: String,
        apiKey: String,
        model: String,
        enableWebSearchByDefault: Bool,
        presetId: String? = nil,
        vertexProject: String? = nil,
        vertexRegion: String? = nil,
        vertexAuthMode: String? = nil
    ) {
        self.id = id
        self.name = name
        self.provider = provider
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.enableWebSearchByDefault = enableWebSearchByDefault
        self.presetId = presetId
        self.vertexProject = vertexProject
        self.vertexRegion = vertexRegion
        self.vertexAuthMode = vertexAuthMode
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.provider = try c.decode(APIProvider.self, forKey: .provider)
        self.baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? ""
        self.apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        self.model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        self.enableWebSearchByDefault = try c.decodeIfPresent(Bool.self, forKey: .enableWebSearchByDefault) ?? false
        self.presetId = try c.decodeIfPresent(String.self, forKey: .presetId)
        self.vertexProject = try c.decodeIfPresent(String.self, forKey: .vertexProject)
        self.vertexRegion = try c.decodeIfPresent(String.self, forKey: .vertexRegion)
        self.vertexAuthMode = try c.decodeIfPresent(String.self, forKey: .vertexAuthMode)
    }
}

struct VertexADCStatus: Codable, Equatable, Sendable {
    var adcExists: Bool
    var adcType: String?
    var detectedProject: String?
    var adcPath: String
}

struct QuickCommand: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var label: String
    var prompt: String
    var autoWebSearch: Bool
}

struct HotkeyConfig: Codable, Equatable, Sendable {
    var keyCode: UInt32
    var modifiers: UInt32
    var display: String

    static let unassigned = HotkeyConfig(keyCode: 0, modifiers: 0, display: "")

    var isAssigned: Bool {
        modifiers != 0 && !display.isEmpty
    }
}

/// 快捷键 / 右键唤起时浮窗出现的位置
enum PanelPlacement: String, Codable, CaseIterable, Sendable {
    case cursor
    case menuBar
}

struct AppConfig: Codable, Equatable, Sendable {
    var profiles: [APIProfile]
    var activeProfileId: String
    var commands: [QuickCommand]
    var theme: String
    var canvasArt: String
    var systemPrompt: String
    var askHotkey: HotkeyConfig
    var screenshotHotkey: HotkeyConfig
    var quickAskHotkey: HotkeyConfig
    /// 快捷键唤起时浮窗出现在哪（点图标永远从图标落下）
    var hotkeyPlacement: PanelPlacement = .cursor
    /// true = ⌘Enter 发送、Enter 换行
    var sendWithCommandEnter: Bool = false
    /// 正文字号，12–17
    var textSize: Double = 13.5
    /// 用户拖过的浮窗宽度
    var panelWidth: Double = 460

    init(
        profiles: [APIProfile],
        activeProfileId: String,
        commands: [QuickCommand],
        theme: String,
        canvasArt: String,
        systemPrompt: String,
        askHotkey: HotkeyConfig,
        screenshotHotkey: HotkeyConfig,
        quickAskHotkey: HotkeyConfig
    ) {
        self.profiles = profiles
        self.activeProfileId = activeProfileId
        self.commands = commands
        self.theme = theme
        self.canvasArt = canvasArt
        self.systemPrompt = systemPrompt
        self.askHotkey = askHotkey
        self.screenshotHotkey = screenshotHotkey
        self.quickAskHotkey = quickAskHotkey
    }

    init(from decoder: Decoder) throws {
        let defaults = AppConfig.makeDefault()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.profiles = try c.decodeIfPresent([APIProfile].self, forKey: .profiles) ?? defaults.profiles
        self.activeProfileId = try c.decodeIfPresent(String.self, forKey: .activeProfileId) ?? defaults.activeProfileId
        self.commands = try c.decodeIfPresent([QuickCommand].self, forKey: .commands) ?? defaults.commands
        self.theme = try c.decodeIfPresent(String.self, forKey: .theme) ?? defaults.theme
        self.canvasArt = try c.decodeIfPresent(String.self, forKey: .canvasArt) ?? defaults.canvasArt
        self.systemPrompt = try c.decodeIfPresent(String.self, forKey: .systemPrompt) ?? defaults.systemPrompt
        self.askHotkey = try c.decodeIfPresent(HotkeyConfig.self, forKey: .askHotkey) ?? defaults.askHotkey
        self.screenshotHotkey = try c.decodeIfPresent(HotkeyConfig.self, forKey: .screenshotHotkey) ?? defaults.screenshotHotkey
        self.quickAskHotkey = try c.decodeIfPresent(HotkeyConfig.self, forKey: .quickAskHotkey) ?? defaults.quickAskHotkey
        self.hotkeyPlacement = (try? c.decodeIfPresent(PanelPlacement.self, forKey: .hotkeyPlacement)) ?? defaults.hotkeyPlacement
        self.sendWithCommandEnter = try c.decodeIfPresent(Bool.self, forKey: .sendWithCommandEnter) ?? defaults.sendWithCommandEnter
        self.textSize = min(17, max(12, try c.decodeIfPresent(Double.self, forKey: .textSize) ?? defaults.textSize))
        self.panelWidth = min(720, max(400, try c.decodeIfPresent(Double.self, forKey: .panelWidth) ?? defaults.panelWidth))
    }

    static func makeDefault() -> AppConfig {
        let geminiProfile = APIProfile(
            id: "gemini-default",
            name: "Gemini",
            provider: .gemini,
            baseURL: "https://generativelanguage.googleapis.com/v1beta",
            apiKey: "",
            model: "gemini-2.5-flash",
            enableWebSearchByDefault: false,
            presetId: "gemini"
        )
        let vertexProfile = APIProfile(
            id: "vertex-default",
            name: "Vertex AI",
            provider: .vertex,
            baseURL: "",
            apiKey: "",
            model: "gemini-2.5-flash",
            enableWebSearchByDefault: false,
            presetId: "vertex",
            vertexProject: "",
            vertexRegion: "global",
            vertexAuthMode: "adc"
        )
        let deepseekProfile = APIProfile(
            id: "deepseek-default",
            name: "DeepSeek",
            provider: .openai,
            baseURL: "https://api.deepseek.com/v1",
            apiKey: "",
            model: "deepseek-chat",
            enableWebSearchByDefault: false,
            presetId: "deepseek"
        )
        return AppConfig(
            profiles: [geminiProfile, vertexProfile, deepseekProfile],
            activeProfileId: geminiProfile.id,
            commands: [
                QuickCommand(
                    id: "translate",
                    label: "翻译一下",
                    prompt: "请将以下内容自然准确地翻译成中文（如果本身是中文则翻译成地道的英文），直接给出译文，必要时简短补充关键术语。",
                    autoWebSearch: false
                ),
                QuickCommand(
                    id: "explain",
                    label: "解释一下",
                    prompt: "请用清晰、通俗、精炼的中文解释以下内容的核心含义与背景。",
                    autoWebSearch: false
                ),
                QuickCommand(
                    id: "what-is-this",
                    label: "这是什么",
                    prompt: "请识别并简明说明这是什么、有什么用途或关键特点。",
                    autoWebSearch: false
                ),
                QuickCommand(
                    id: "summarize",
                    label: "总结要点",
                    prompt: "请提炼以下内容的核心要点，用简洁的列表输出。",
                    autoWebSearch: false
                ),
                QuickCommand(
                    id: "latest",
                    label: "查最新动态",
                    prompt: "请检索并说明相关项目的最新状态、版本或更新时间，注明信息来源时间。",
                    autoWebSearch: true
                )
            ],
            theme: "system",
            canvasArt: "mint",
            systemPrompt: "你是 TinyAITool，一个轻量、精准、高密度的桌面 AI 助手。请默认用简洁清晰的中文直接回答问题，避免空泛寒暄；涉及代码或命令行时给出可直接使用的示例。",
            askHotkey: .unassigned,
            screenshotHotkey: HotkeyConfig(keyCode: 1, modifiers: 4096 | 256, display: "⌃⌘S"),
            quickAskHotkey: .unassigned
        )
    }

    var activeProfile: APIProfile? {
        profiles.first(where: { $0.id == activeProfileId }) ?? profiles.first
    }
}

/// 一张随消息发送的图片。`data` 是 PNG/JPEG 原始字节（Codable 时自动转 base64）。
struct ImageAttachment: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var data: Data
    var mimeType: String
    var pixelWidth: Int
    var pixelHeight: Int
    /// 来源：App 名、「截图」、「剪贴板」、文件名
    var source: String?

    init(id: String = UUID().uuidString, data: Data, mimeType: String, pixelWidth: Int, pixelHeight: Int, source: String? = nil) {
        self.id = id
        self.data = data
        self.mimeType = mimeType
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.source = source
    }
}

enum ChatRole: String, Codable, Sendable {
    case user
    case assistant
}

enum MessageStatus: Codable, Equatable, Sendable {
    /// 等首字
    case waiting
    case streaming
    case complete
    /// 用户手动停止，保留半截
    case stopped
    case failed(ChatFailure)
}

/// 给用户看的失败说明：人话 + 能做什么
struct ChatFailure: Codable, Equatable, Error, Sendable {
    enum Recovery: String, Codable, Sendable {
        case retry
        /// 去「模型」页改 Key / 地址 / 模型名
        case openModelSettings
        case none
    }

    var message: String
    /// 服务端原文，折叠显示
    var detail: String?
    var recovery: Recovery
}

struct ChatMessage: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var role: ChatRole
    /// 真正发给模型的文字
    var text: String
    /// 用户气泡里显示的文字；快捷指令时是「指令名 + 原文」，nil 则显示 text
    var displayText: String?
    /// 由哪个快捷指令发出（显示为小标签）
    var commandLabel: String?
    var images: [ImageAttachment]
    var sources: [CitationSource]
    var modelName: String?
    var createdAt: Date
    var status: MessageStatus

    init(
        id: String = UUID().uuidString,
        role: ChatRole,
        text: String,
        displayText: String? = nil,
        commandLabel: String? = nil,
        images: [ImageAttachment] = [],
        sources: [CitationSource] = [],
        modelName: String? = nil,
        createdAt: Date = Date(),
        status: MessageStatus = .complete
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.displayText = displayText
        self.commandLabel = commandLabel
        self.images = images
        self.sources = sources
        self.modelName = modelName
        self.createdAt = createdAt
        self.status = status
    }
}

struct Conversation: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var isPinned: Bool
    var messages: [ChatMessage]

    init(
        id: String = UUID().uuidString,
        title: String = "",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isPinned: Bool = false,
        messages: [ChatMessage] = []
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isPinned = isPinned
        self.messages = messages
    }
}

/// 列表里用的摘要，不含图片和全文
struct ConversationSummary: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    /// 最后一条回答的开头，去掉 Markdown 符号
    var preview: String
    var modelName: String?
    var hasImage: Bool
    var isPinned: Bool
    var messageCount: Int
    var createdAt: Date
    var updatedAt: Date
}

/// 从别的 App 带进来的内容
struct CapturedContext: Equatable, Sendable {
    var text: String?
    var images: [ImageAttachment] = []
    var sourceApp: String?
    var autoCommandId: String?
    /// 选中文字在屏幕上的位置（Cocoa 全局坐标），浮窗从这里绽开
    var anchorRect: CGRect?

    var isEmpty: Bool {
        let hasText = !(text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return !hasText && images.isEmpty
    }
}

struct CitationSource: Codable, Equatable, Hashable, Sendable {
    var title: String
    var url: String

    /// 地址来自服务端，只打开网页，不碰本地文件和别的 App
    var webURL: URL? {
        guard let u = URL(string: url), ["http", "https"].contains(u.scheme?.lowercased()) else { return nil }
        return u
    }
}

struct PermissionStatus: Codable, Equatable, Sendable {
    var accessibility: Bool
    var screenCapture: Bool
}

/// 旧版 history.json 的格式，只用于迁移
struct HistoryItem: Codable, Identifiable {
    var id: String
    var createdAt: Double
    var question: String
    var answer: String
    var contextPreview: String?
    var hasImage: Bool
    var modelName: String
}
