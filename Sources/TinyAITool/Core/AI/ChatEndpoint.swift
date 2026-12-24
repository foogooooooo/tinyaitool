import Foundation

/// 一个可以请求的接口：地址 + 怎么证明身份 + 流的格式
struct ChatEndpoint: Sendable {
    enum Auth: Equatable, Sendable {
        case none
        case googleKey(String)
        case bearer(String)
        /// 用本机 Google 登录换令牌
        case googleLogin(project: String)
    }

    enum Method: Sendable {
        case stream, once
    }

    var url: URL
    var auth: Auth
    var format: StreamFormat
    var context: AIErrorContext

    var usesGoogleLogin: Bool {
        if case .googleLogin = auth { return true }
        return false
    }

    /// 出现在错误说明里时要打码的东西
    var secrets: [String] {
        switch auth {
        case .googleKey(let key), .bearer(let key): [key]
        case .none, .googleLogin: []
        }
    }

    func request(body: Data?, googleToken: String?) -> URLRequest {
        var request = URLRequest(url: url)
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        switch auth {
        case .none:
            break
        case .googleKey(let key):
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        case .bearer(let key):
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case .googleLogin(let project):
            request.setValue("Bearer \(googleToken ?? "")", forHTTPHeaderField: "Authorization")
            request.setValue(project, forHTTPHeaderField: "x-goog-user-project")
        }
        return request
    }
}

// MARK: - 由配置得到接口

extension ChatEndpoint {
    static let defaultGeminiBase = "https://generativelanguage.googleapis.com/v1beta"

    /// 对话接口。`detectedProject` 只在 Vertex 没填项目时才会用到。
    static func chat(_ profile: APIProfile, method: Method, detectedProject: () -> String?) throws -> ChatEndpoint {
        let key = trimmed(profile.apiKey)
        if requiresKey(profile), key.isEmpty { throw AIError(.missingKey) }
        var model = trimmed(profile.model)
        if profile.provider != .openai, model.hasPrefix("models/") { model.removeFirst(7) }
        guard !model.isEmpty else { throw AIError(.missingModel) }
        let action = method == .stream ? "streamGenerateContent?alt=sse" : "generateContent"

        switch profile.provider {
        case .gemini:
            return try make(geminiBase(profile) + "/models/\(model):\(action)", .googleKey(key), .gemini, profile, model)

        case .vertex where usesVertexKey(profile):
            return try make("https://aiplatform.googleapis.com/v1/publishers/google/models/\(model):\(action)",
                            .googleKey(key), .gemini, profile, model)

        case .vertex:
            let explicit = trimmed(profile.vertexProject ?? "")
            let project = explicit.isEmpty ? trimmed(detectedProject() ?? "") : explicit
            guard !project.isEmpty else { throw AIError(.missingProject) }
            let region = trimmed(profile.vertexRegion ?? "").isEmpty ? "global" : trimmed(profile.vertexRegion ?? "")
            let host = region == "global" ? "aiplatform.googleapis.com" : "\(region)-aiplatform.googleapis.com"
            return try make("https://\(host)/v1/projects/\(project)/locations/\(region)/publishers/google/models/\(model):\(action)",
                            .googleLogin(project: project), .gemini, profile, model)

        case .openai:
            let base = strippedBase(profile.baseURL)
            return try make(base.hasSuffix(chatPath) ? base : base + chatPath,
                            key.isEmpty ? .none : .bearer(key), .openAI, profile, model)
        }
    }

    /// 列模型的接口。Vertex 没有，返回 nil。
    static func models(_ profile: APIProfile) throws -> ChatEndpoint? {
        let key = trimmed(profile.apiKey)
        switch profile.provider {
        case .vertex:
            return nil
        case .gemini:
            if key.isEmpty { throw AIError(.missingKey) }
            return try make(geminiBase(profile) + "/models?pageSize=1000", .googleKey(key), .gemini, profile, "")
        case .openai:
            if requiresKey(profile), key.isEmpty { throw AIError(.missingKey) }
            var base = strippedBase(profile.baseURL)
            if base.hasSuffix(chatPath) { base.removeLast(chatPath.count) }
            return try make(base.hasSuffix("/models") ? base : base + "/models",
                            key.isEmpty ? .none : .bearer(key), .openAI, profile, "")
        }
    }

    /// 要不要 Key，设置页和发送都以这里为准。本机、局域网里的服务和自定义接口可以不填
    static func requiresKey(_ profile: APIProfile) -> Bool {
        switch profile.provider {
        case .gemini: true
        case .vertex: usesVertexKey(profile)
        case .openai:
            if let host = URL(string: trimmed(profile.baseURL))?.host?.lowercased(), LocalHost.contains(host) || host.hasSuffix(".local") {
                false
            } else {
                ProviderPreset.infer(profile).requiresKey
            }
        }
    }

    static func usesVertexKey(_ profile: APIProfile) -> Bool {
        (profile.vertexAuthMode ?? "adc") == "apikey"
    }

    private static let chatPath = "/chat/completions"

    private static func geminiBase(_ profile: APIProfile) -> String {
        let base = strippedBase(profile.baseURL)
        return base.isEmpty ? defaultGeminiBase : base
    }

    private static func make(
        _ address: String, _ auth: Auth, _ format: StreamFormat, _ profile: APIProfile, _ model: String
    ) throws -> ChatEndpoint {
        guard let url = URL(string: address), let host = url.host, !host.isEmpty,
              url.scheme?.lowercased() == "https" || url.scheme?.lowercased() == "http"
        else { throw AIError(.badAddress) }
        var context = AIErrorContext(provider: profile.provider, model: model, host: host)
        if case .googleLogin = auth { context.usesGoogleLogin = true }
        return ChatEndpoint(url: url, auth: auth, format: format, context: context)
    }

    private static func trimmed(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func strippedBase(_ s: String) -> String {
        trimmed(s).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}

// MARK: - 请求正文

enum ChatPayload {
    static func body(
        format: StreamFormat, model: String, systemPrompt: String, turns: [ChatTurn], webSearch: Bool
    ) throws -> Data {
        let json = switch format {
        case .gemini: gemini(systemPrompt: systemPrompt, turns: turns, webSearch: webSearch)
        case .openAI: openAI(model: model, systemPrompt: systemPrompt, turns: turns)
        }
        // base64 里有大量斜杠，不转义能省一点体积
        return try JSONSerialization.data(withJSONObject: json, options: .withoutEscapingSlashes)
    }

    static func gemini(systemPrompt: String, turns: [ChatTurn], webSearch: Bool) -> [String: Any] {
        var payload: [String: Any] = ["contents": turns.map { turn -> [String: Any] in
            var parts: [[String: Any]] = turn.images.map {
                ["inlineData": ["mimeType": $0.mimeType, "data": $0.data.base64EncodedString()]]
            }
            if !turn.text.isEmpty { parts.append(["text": turn.text]) }
            return ["role": turn.role == .assistant ? "model" : "user", "parts": parts]
        }]
        if hasContent(systemPrompt) { payload["systemInstruction"] = ["parts": [["text": systemPrompt]]] }
        if webSearch { payload["tools"] = [["google_search": [String: Any]()]] }
        return payload
    }

    static func openAI(model: String, systemPrompt: String, turns: [ChatTurn]) -> [String: Any] {
        var messages: [[String: Any]] = []
        if hasContent(systemPrompt) { messages.append(["role": "system", "content": systemPrompt]) }
        for turn in turns {
            guard !turn.images.isEmpty else {
                messages.append(["role": turn.role.rawValue, "content": turn.text])
                continue
            }
            var parts: [[String: Any]] = turn.text.isEmpty ? [] : [["type": "text", "text": turn.text]]
            parts += turn.images.map {
                ["type": "image_url", "image_url": ["url": "data:\($0.mimeType);base64,\($0.data.base64EncodedString())"]]
            }
            messages.append(["role": turn.role.rawValue, "content": parts])
        }
        return ["model": model, "messages": messages, "stream": true]
    }

    /// 测试连接用的最小请求。`limitKey`：新一点的 OpenAI 模型只认 `max_completion_tokens`。
    static func probe(format: StreamFormat, model: String, limitKey: String = "max_tokens") throws -> Data {
        let json: [String: Any] = switch format {
        case .gemini:
            ["contents": [["role": "user", "parts": [["text": "Reply OK"]]]], "generationConfig": ["maxOutputTokens": 16]]
        case .openAI:
            ["model": model, "messages": [["role": "user", "content": "Reply OK"]], limitKey: 16, "stream": false]
        }
        return try JSONSerialization.data(withJSONObject: json)
    }

    private static func hasContent(_ s: String) -> Bool {
        !s.allSatisfy(\.isWhitespace)
    }
}
