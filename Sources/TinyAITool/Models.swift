import Foundation

enum APIProvider: String, Codable {
    case gemini
    case vertex
    case openai
}

struct APIProfile: Codable, Identifiable, Equatable {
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

struct VertexADCStatus: Codable {
    var adcExists: Bool
    var adcType: String?
    var detectedProject: String?
    var adcPath: String
}

struct QuickCommand: Codable, Identifiable, Equatable {
    var id: String
    var label: String
    var prompt: String
    var autoWebSearch: Bool
}

struct HotkeyConfig: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var display: String

    static let unassigned = HotkeyConfig(keyCode: 0, modifiers: 0, display: "")

    var isAssigned: Bool {
        modifiers != 0 && !display.isEmpty
    }
}

struct AppConfig: Codable, Equatable {
    var profiles: [APIProfile]
    var activeProfileId: String
    var commands: [QuickCommand]
    var theme: String
    var canvasArt: String
    var systemPrompt: String
    var askHotkey: HotkeyConfig
    var screenshotHotkey: HotkeyConfig
    var quickAskHotkey: HotkeyConfig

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

struct ChatMessage: Codable {
    var role: String // "user" | "assistant"
    var text: String
    var imageBase64: String?
    var imageMimeType: String?
}

struct CapturedContext: Codable {
    var text: String?
    var imageBase64: String?
    var imageMimeType: String?
    var sourceApp: String?
    var autoCommandId: String?

    var isEmpty: Bool {
        let hasText = !(text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasImage = !(imageBase64?.isEmpty ?? true)
        return !hasText && !hasImage
    }
}

struct CitationSource: Codable {
    var title: String
    var url: String
}

struct PermissionStatus: Codable {
    var accessibility: Bool
    var screenCapture: Bool
}

struct HistoryItem: Codable, Identifiable {
    var id: String
    var createdAt: Double
    var question: String
    var answer: String
    var contextPreview: String?
    var hasImage: Bool
    var modelName: String
}
