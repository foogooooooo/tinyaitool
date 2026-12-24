import Foundation

/// 一个服务商的现成设置：地址、推荐模型、说明。
struct ProviderPreset: Identifiable, Equatable, Sendable {
    var id: String
    var label: String
    var symbol: String
    var provider: APIProvider
    var baseURL: String
    var defaultModel: String
    var models: [String]
    var note: String

    /// 本机跑的模型不需要 Key，界面上也就不显示那一行
    var needsKey: Bool { id != "ollama" }
    /// 不填就肯定用不了。自定义接口可能不需要，所以不强求
    var requiresKey: Bool { needsKey && !needsOwnAddress }
    /// 自定义接口的地址必须自己填
    var needsOwnAddress: Bool { id == "custom" }
    /// 只有 Google 两家的接口能在回答时联网搜索
    var supportsWebSearch: Bool { provider != .openai }

    static let all: [ProviderPreset] = [
        ProviderPreset(
            id: "vertex", label: "Vertex AI", symbol: "cloud", provider: .vertex, baseURL: "",
            defaultModel: "gemini-2.5-flash",
            models: ["gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.5-flash-lite", "gemini-3.8-flash", "gemini-3.5-flash-lite"],
            note: "Google Cloud 直连：可以用本机登录免填 Key，也可以用 Vertex API Key，支持看图与 Google 联网搜索。"
        ),
        ProviderPreset(
            id: "gemini", label: "Gemini", symbol: "sparkle", provider: .gemini,
            baseURL: "https://generativelanguage.googleapis.com/v1beta",
            defaultModel: "gemini-2.5-flash",
            models: ["gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.5-flash-lite", "gemini-2.0-flash"],
            note: "Google AI Studio 官方接口，填入 API Key 即可使用，支持看图与 Google 联网。"
        ),
        ProviderPreset(
            id: "deepseek", label: "DeepSeek", symbol: "water.waves", provider: .openai,
            baseURL: "https://api.deepseek.com/v1",
            defaultModel: "deepseek-chat",
            models: ["deepseek-chat", "deepseek-reasoner"],
            note: "DeepSeek 官方接口：deepseek-chat 为 V3 对话模型，deepseek-reasoner 为 R1 推理模型。"
        ),
        ProviderPreset(
            id: "openai", label: "OpenAI", symbol: "circle.hexagongrid", provider: .openai,
            baseURL: "https://api.openai.com/v1",
            defaultModel: "gpt-4o-mini",
            models: ["gpt-4o-mini", "gpt-4o", "gpt-4.1-mini", "gpt-4.1", "o4-mini"],
            note: "OpenAI 官方接口，支持多模态看图。"
        ),
        ProviderPreset(
            id: "zhipu", label: "智谱 GLM", symbol: "brain", provider: .openai,
            baseURL: "https://open.bigmodel.cn/api/paas/v4",
            defaultModel: "glm-4-flash",
            models: ["glm-4-flash", "glm-4-plus", "glm-4v-flash"],
            note: "智谱开放平台：glm-4-flash 轻量极速，glm-4v-flash 支持看图。"
        ),
        ProviderPreset(
            id: "qwen", label: "通义千问", symbol: "text.bubble", provider: .openai,
            baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
            defaultModel: "qwen-plus",
            models: ["qwen-turbo", "qwen-plus", "qwen-max", "qwen-vl-max"],
            note: "阿里云百炼 OpenAI 兼容接口（qwen-vl-max 支持看图）。"
        ),
        ProviderPreset(
            id: "kimi", label: "Kimi", symbol: "moon", provider: .openai,
            baseURL: "https://api.moonshot.cn/v1",
            defaultModel: "moonshot-v1-8k",
            models: ["moonshot-v1-8k", "moonshot-v1-32k", "kimi-latest"],
            note: "月之暗面 Moonshot 官方 API。"
        ),
        ProviderPreset(
            id: "siliconflow", label: "硅基流动", symbol: "cpu", provider: .openai,
            baseURL: "https://api.siliconflow.cn/v1",
            defaultModel: "deepseek-ai/DeepSeek-V3",
            models: ["deepseek-ai/DeepSeek-V3", "deepseek-ai/DeepSeek-R1", "Qwen/Qwen2.5-72B-Instruct"],
            note: "硅基流动聚合接口，可点「获取可用模型」拉取完整列表。"
        ),
        ProviderPreset(
            id: "openrouter", label: "OpenRouter", symbol: "arrow.triangle.branch", provider: .openai,
            baseURL: "https://openrouter.ai/api/v1",
            defaultModel: "google/gemini-2.5-flash",
            models: ["google/gemini-2.5-flash", "anthropic/claude-sonnet-4", "openai/gpt-4o-mini", "deepseek/deepseek-chat"],
            note: "聚合全球主流闭源/开源模型。"
        ),
        ProviderPreset(
            id: "ollama", label: "本地 Ollama", symbol: "laptopcomputer", provider: .openai,
            baseURL: "http://127.0.0.1:11434/v1",
            defaultModel: "qwen2.5:7b",
            models: ["qwen2.5:7b", "llama3.2", "gemma3:4b"],
            note: "本机离线运行，无需 API Key，点「获取可用模型」读取本机已安装模型。"
        ),
        ProviderPreset(
            id: "custom", label: "自定义兼容", symbol: "link", provider: .openai, baseURL: "",
            defaultModel: "", models: [],
            note: "任意 OpenAI 兼容中转站或自建接口。"
        )
    ]

    static let vertexRegions = ["global", "us-central1", "asia-northeast1", "europe-west4"]

    static func find(_ id: String) -> ProviderPreset? { all.first { $0.id == id } }

    /// 旧配置里没记服务商时，按接口类型和地址猜
    static func infer(_ profile: APIProfile) -> ProviderPreset {
        if let id = profile.presetId, let exact = find(id) { return exact }
        switch profile.provider {
        case .vertex: return find("vertex")!
        case .gemini: return find("gemini")!
        case .openai:
            let base = profile.baseURL.lowercased()
            return all.first { preset in
                !preset.baseURL.isEmpty && preset.provider == .openai
                    && base.contains(preset.baseURL.lowercased().replacingOccurrences(of: "/v1", with: ""))
            } ?? find("custom")!
        }
    }
}
