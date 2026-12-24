import Foundation

final class AIClient: @unchecked Sendable {
    static let shared = AIClient()

    private var activeTask: Task<Void, Never>?
    private let session: URLSession

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 180
        self.session = URLSession(configuration: cfg)
    }

    func cancelActive() {
        activeTask?.cancel()
        activeTask = nil
    }

    func streamAsk(
        profile: APIProfile,
        systemPrompt: String,
        messages: [ChatMessage],
        enableWebSearch: Bool,
        onDelta: @escaping (String) -> Void,
        onSources: @escaping ([CitationSource]) -> Void,
        onDone: @escaping () -> Void,
        onError: @escaping (String) -> Void
    ) {
        cancelActive()

        let trimmedKey = profile.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if requiresAPIKey(profile: profile), trimmedKey.isEmpty {
            DispatchQueue.main.async {
                onError("尚未填写 API Key，请打开主界面「API 与模型」填写后再试。")
            }
            return
        }

        activeTask = Task {
            do {
                switch profile.provider {
                case .gemini:
                    try await streamGemini(
                        profile: profile,
                        apiKey: trimmedKey,
                        systemPrompt: systemPrompt,
                        messages: messages,
                        enableWebSearch: enableWebSearch,
                        onDelta: onDelta,
                        onSources: onSources
                    )
                case .vertex:
                    try await streamVertex(
                        profile: profile,
                        apiKey: trimmedKey,
                        systemPrompt: systemPrompt,
                        messages: messages,
                        enableWebSearch: enableWebSearch,
                        onDelta: onDelta,
                        onSources: onSources
                    )
                case .openai:
                    try await streamOpenAI(
                        profile: profile,
                        apiKey: trimmedKey,
                        systemPrompt: systemPrompt,
                        messages: messages,
                        onDelta: onDelta
                    )
                }
                if !Task.isCancelled {
                    await MainActor.run { onDone() }
                }
            } catch is CancellationError {
                // User cancelled intentionally
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                // User cancelled intentionally
            } catch {
                if !Task.isCancelled {
                    await MainActor.run { onError(error.localizedDescription) }
                }
            }
        }
    }

    func testConnection(profile: APIProfile) async -> (ok: Bool, latencyMs: Int, message: String) {
        let trimmedKey = profile.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if requiresAPIKey(profile: profile), trimmedKey.isEmpty {
            return (false, 0, "请先填写 API Key")
        }

        let start = Date()
        do {
            switch profile.provider {
            case .gemini:
                let base = profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let model = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let url = URL(string: "\(base)/models/\(model):generateContent") else {
                    return (false, 0, "Base URL 或模型名称格式无效")
                }
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue(trimmedKey, forHTTPHeaderField: "x-goog-api-key")
                let body: [String: Any] = [
                    "contents": [["role": "user", "parts": [["text": "Reply OK"]]]],
                    "generationConfig": ["maxOutputTokens": 16]
                ]
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
                let (data, resp) = try await session.data(for: req)
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                guard let http = resp as? HTTPURLResponse else {
                    return (false, ms, "无效响应")
                }
                if (200...299).contains(http.statusCode) {
                    return (true, ms, "连接成功 (\(ms) ms)")
                }
                let errMsg = extractErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
                return (false, ms, errMsg)

            case .vertex:
                let req = try await buildVertexRequest(
                    profile: profile,
                    apiKey: trimmedKey,
                    method: "generateContent",
                    query: "",
                    bodyDict: [
                        "contents": [["role": "user", "parts": [["text": "Reply OK"]]]],
                        "generationConfig": ["maxOutputTokens": 16]
                    ],
                    forceRefreshToken: false
                )
                var (data, resp) = try await session.data(for: req)
                if let http = resp as? HTTPURLResponse, http.statusCode == 401, (profile.vertexAuthMode ?? "adc") != "apikey" {
                    VertexAuth.shared.invalidateCache()
                    let retryReq = try await buildVertexRequest(
                        profile: profile,
                        apiKey: trimmedKey,
                        method: "generateContent",
                        query: "",
                        bodyDict: [
                            "contents": [["role": "user", "parts": [["text": "Reply OK"]]]],
                            "generationConfig": ["maxOutputTokens": 16]
                        ],
                        forceRefreshToken: true
                    )
                    (data, resp) = try await session.data(for: retryReq)
                }
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                guard let http = resp as? HTTPURLResponse else {
                    return (false, ms, "无效响应")
                }
                if (200...299).contains(http.statusCode) {
                    return (true, ms, "Vertex AI 连接成功 (\(ms) ms)")
                }
                let errMsg = extractErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
                return (false, ms, errMsg)

            case .openai:
                guard let url = buildOpenAIURL(baseURL: profile.baseURL) else {
                    return (false, 0, "Base URL 格式无效")
                }
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                if !trimmedKey.isEmpty {
                    req.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
                }
                let body: [String: Any] = [
                    "model": profile.model.trimmingCharacters(in: .whitespacesAndNewlines),
                    "messages": [["role": "user", "content": "Reply OK"]],
                    "max_tokens": 16,
                    "stream": false
                ]
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
                let (data, resp) = try await session.data(for: req)
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                guard let http = resp as? HTTPURLResponse else {
                    return (false, ms, "无效响应")
                }
                if (200...299).contains(http.statusCode) {
                    return (true, ms, "连接成功 (\(ms) ms)")
                }
                let errMsg = extractErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
                return (false, ms, errMsg)
            }
        } catch {
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            return (false, ms, error.localizedDescription)
        }
    }

    func fetchModels(profile: APIProfile) async -> (ok: Bool, models: [String], message: String) {
        let trimmedKey = profile.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        switch profile.provider {
        case .vertex:
            let curated = [
                "gemini-2.5-flash",
                "gemini-2.5-pro",
                "gemini-2.5-flash-lite",
                "gemini-3.8-flash",
                "gemini-3.5-flash-lite",
                "gemini-2.0-flash"
            ]
            if (profile.vertexAuthMode ?? "adc") == "apikey" {
                if trimmedKey.isEmpty {
                    return (false, curated, "已列出常用 Vertex 模型（请填写 Vertex API Key）")
                }
                return (true, curated, "已列出 \(curated.count) 个常用 Vertex AI 模型")
            }
            let status = VertexAuth.shared.detectLocalADC()
            if status.adcExists {
                return (true, curated, "ADC 就绪，已列出 \(curated.count) 个常用 Vertex AI 模型")
            }
            return (false, curated, "未检测到本机 ADC，已列出常用 Vertex AI 模型")

        case .gemini:
            if trimmedKey.isEmpty {
                return (false, [], "请先填写 Gemini API Key 再拉取可用模型")
            }
            let base = profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let url = URL(string: "\(base)/models?pageSize=100") else {
                return (false, [], "Base URL 格式无效")
            }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.setValue(trimmedKey, forHTTPHeaderField: "x-goog-api-key")
            do {
                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    return (false, [], extractErrorMessage(from: data) ?? "拉取失败 (HTTP \(code))")
                }
                guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let list = obj["models"] as? [[String: Any]]
                else {
                    return (false, [], "返回格式无法解析")
                }
                let models: [String] = list.compactMap { item in
                    let methods = (item["supportedGenerationMethods"] as? [String]) ?? []
                    guard methods.contains("generateContent") else { return nil }
                    guard let name = item["name"] as? String else { return nil }
                    return name.hasPrefix("models/") ? String(name.dropFirst(7)) : name
                }.sorted()
                return (true, models, "已获取 \(models.count) 个可用模型")
            } catch {
                return (false, [], error.localizedDescription)
            }

        case .openai:
            if requiresAPIKey(profile: profile), trimmedKey.isEmpty {
                return (false, [], "请先填写 API Key 再拉取可用模型")
            }
            guard let url = buildOpenAIModelsURL(baseURL: profile.baseURL) else {
                return (false, [], "Base URL 格式无效")
            }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            if !trimmedKey.isEmpty {
                req.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
            do {
                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    return (false, [], extractErrorMessage(from: data) ?? "拉取失败 (HTTP \(code))")
                }
                guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let list = obj["data"] as? [[String: Any]]
                else {
                    return (false, [], "返回格式无法解析")
                }
                let models = list.compactMap { $0["id"] as? String }.sorted()
                return (true, models, "已获取 \(models.count) 个可用模型")
            } catch {
                return (false, [], error.localizedDescription)
            }
        }
    }

    // MARK: - Gemini & Vertex Streaming

    private func streamGemini(
        profile: APIProfile,
        apiKey: String,
        systemPrompt: String,
        messages: [ChatMessage],
        enableWebSearch: Bool,
        onDelta: @escaping (String) -> Void,
        onSources: @escaping ([CitationSource]) -> Void
    ) async throws {
        let base = profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let model = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: "\(base)/models/\(model):streamGenerateContent?alt=sse") else {
            throw NSError(domain: "TinyAITool", code: -1, userInfo: [NSLocalizedDescriptionKey: "Gemini API URL 格式无效"])
        }

        let payload = buildGeminiPayload(systemPrompt: systemPrompt, messages: messages, enableWebSearch: enableWebSearch)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (bytes, response) = try await session.bytes(for: req)
        try await validateHTTPResponse(response: response, bytes: bytes)
        try await consumeGeminiSSE(bytes: bytes, onDelta: onDelta, onSources: onSources)
    }

    private func streamVertex(
        profile: APIProfile,
        apiKey: String,
        systemPrompt: String,
        messages: [ChatMessage],
        enableWebSearch: Bool,
        onDelta: @escaping (String) -> Void,
        onSources: @escaping ([CitationSource]) -> Void
    ) async throws {
        let payload = buildGeminiPayload(systemPrompt: systemPrompt, messages: messages, enableWebSearch: enableWebSearch)
        let req = try await buildVertexRequest(
            profile: profile,
            apiKey: apiKey,
            method: "streamGenerateContent",
            query: "?alt=sse",
            bodyDict: payload,
            forceRefreshToken: false
        )

        var (bytes, response) = try await session.bytes(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode == 401, (profile.vertexAuthMode ?? "adc") != "apikey" {
            VertexAuth.shared.invalidateCache()
            let retryReq = try await buildVertexRequest(
                profile: profile,
                apiKey: apiKey,
                method: "streamGenerateContent",
                query: "?alt=sse",
                bodyDict: payload,
                forceRefreshToken: true
            )
            (bytes, response) = try await session.bytes(for: retryReq)
        }

        try await validateHTTPResponse(response: response, bytes: bytes)
        try await consumeGeminiSSE(bytes: bytes, onDelta: onDelta, onSources: onSources)
    }

    private func buildVertexRequest(
        profile: APIProfile,
        apiKey: String,
        method: String,
        query: String,
        bodyDict: [String: Any],
        forceRefreshToken: Bool
    ) async throws -> URLRequest {
        let model = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw NSError(domain: "TinyAITool", code: -1, userInfo: [NSLocalizedDescriptionKey: "请填写 Vertex AI 模型名称"])
        }

        let authMode = profile.vertexAuthMode ?? "adc"
        if authMode == "apikey" {
            guard let url = URL(string: "https://aiplatform.googleapis.com/v1/publishers/google/models/\(model):\(method)\(query)") else {
                throw NSError(domain: "TinyAITool", code: -1, userInfo: [NSLocalizedDescriptionKey: "Vertex AI URL 格式无效"])
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            req.httpBody = try JSONSerialization.data(withJSONObject: bodyDict)
            return req
        }

        let explicitProj = (profile.vertexProject ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let project = !explicitProj.isEmpty ? explicitProj : (VertexAuth.shared.detectLocalADC().detectedProject ?? "")
        guard !project.isEmpty else {
            throw NSError(domain: "TinyAITool", code: -1, userInfo: [NSLocalizedDescriptionKey: "请填写 Vertex AI 的 Google Cloud Project ID"])
        }

        let rawRegion = (profile.vertexRegion ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let region = rawRegion.isEmpty ? "global" : rawRegion
        let host = (region == "global") ? "aiplatform.googleapis.com" : "\(region)-aiplatform.googleapis.com"

        guard let url = URL(string: "https://\(host)/v1/projects/\(project)/locations/\(region)/publishers/google/models/\(model):\(method)\(query)") else {
            throw NSError(domain: "TinyAITool", code: -1, userInfo: [NSLocalizedDescriptionKey: "Vertex AI URL 格式无效"])
        }

        let token = try await VertexAuth.shared.getAccessToken(forceRefresh: forceRefreshToken)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue(project, forHTTPHeaderField: "x-goog-user-project")
        req.httpBody = try JSONSerialization.data(withJSONObject: bodyDict)
        return req
    }

    private func buildGeminiPayload(
        systemPrompt: String,
        messages: [ChatMessage],
        enableWebSearch: Bool
    ) -> [String: Any] {
        var contents: [[String: Any]] = []
        for msg in messages {
            var parts: [[String: Any]] = []
            for img in msg.images {
                parts.append(["inlineData": ["mimeType": img.mimeType, "data": img.data.base64EncodedString()]])
            }
            if !msg.text.isEmpty {
                parts.append(["text": msg.text])
            }
            if !parts.isEmpty {
                contents.append([
                    "role": msg.role == .assistant ? "model" : "user",
                    "parts": parts
                ])
            }
        }

        var payload: [String: Any] = ["contents": contents]
        if !systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["systemInstruction"] = ["parts": [["text": systemPrompt]]]
        }
        if enableWebSearch {
            payload["tools"] = [["google_search": [:]]]
        }
        return payload
    }

    private func consumeGeminiSSE(
        bytes: URLSession.AsyncBytes,
        onDelta: @escaping (String) -> Void,
        onSources: @escaping ([CitationSource]) -> Void
    ) async throws {
        var collectedSources: [CitationSource] = []
        var seenURLs = Set<String>()

        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let jsonStr = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            guard !jsonStr.isEmpty, jsonStr != "[DONE]",
                  let data = jsonStr.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }

            if let candidates = obj["candidates"] as? [[String: Any]], let first = candidates.first {
                if let content = first["content"] as? [String: Any],
                   let parts = content["parts"] as? [[String: Any]] {
                    for part in parts {
                        if (part["thought"] as? Bool) == true { continue }
                        if let text = part["text"] as? String, !text.isEmpty {
                            await MainActor.run { onDelta(text) }
                        }
                    }
                }
                if let grounding = first["groundingMetadata"] as? [String: Any],
                   let chunks = grounding["groundingChunks"] as? [[String: Any]] {
                    var added = false
                    for chunk in chunks {
                        if let web = chunk["web"] as? [String: Any],
                           let uri = web["uri"] as? String,
                           !seenURLs.contains(uri) {
                            seenURLs.insert(uri)
                            let title = (web["title"] as? String) ?? uri
                            collectedSources.append(CitationSource(title: title, url: uri))
                            added = true
                        }
                    }
                    if added {
                        let snapshot = collectedSources
                        await MainActor.run { onSources(snapshot) }
                    }
                }
            }
        }
    }

    // MARK: - OpenAI-Compatible Streaming

    private func streamOpenAI(
        profile: APIProfile,
        apiKey: String,
        systemPrompt: String,
        messages: [ChatMessage],
        onDelta: @escaping (String) -> Void
    ) async throws {
        guard let url = buildOpenAIURL(baseURL: profile.baseURL) else {
            throw NSError(domain: "TinyAITool", code: -1, userInfo: [NSLocalizedDescriptionKey: "OpenAI 兼容接口 URL 格式无效"])
        }

        var apiMessages: [[String: Any]] = []
        if !systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            apiMessages.append(["role": "system", "content": systemPrompt])
        }

        for msg in messages {
            if msg.images.isEmpty {
                apiMessages.append(["role": msg.role.rawValue, "content": msg.text])
            } else {
                var contentParts: [[String: Any]] = []
                if !msg.text.isEmpty { contentParts.append(["type": "text", "text": msg.text]) }
                for img in msg.images {
                    contentParts.append(["type": "image_url", "image_url": ["url": "data:\(img.mimeType);base64,\(img.data.base64EncodedString())"]])
                }
                apiMessages.append(["role": msg.role.rawValue, "content": contentParts])
            }
        }

        let payload: [String: Any] = [
            "model": profile.model.trimmingCharacters(in: .whitespacesAndNewlines),
            "messages": apiMessages,
            "stream": true
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (bytes, response) = try await session.bytes(for: req)
        try await validateHTTPResponse(response: response, bytes: bytes)

        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let jsonStr = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if jsonStr == "[DONE]" { break }
            guard !jsonStr.isEmpty,
                  let data = jsonStr.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }

            if let choices = obj["choices"] as? [[String: Any]],
               let first = choices.first,
               let delta = first["delta"] as? [String: Any],
               let content = delta["content"] as? String,
               !content.isEmpty {
                await MainActor.run { onDelta(content) }
            }
        }
    }

    // MARK: - Helpers

    private func requiresAPIKey(profile: APIProfile) -> Bool {
        switch profile.provider {
        case .gemini:
            return true
        case .vertex:
            return (profile.vertexAuthMode ?? "adc") == "apikey"
        case .openai:
            if let host = URL(string: profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased(),
               host == "localhost" || host == "127.0.0.1" {
                return false
            }
            return true
        }
    }

    private func buildOpenAIURL(baseURL: String) -> URL? {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.hasSuffix("/chat/completions") {
            return URL(string: trimmed)
        }
        return URL(string: "\(trimmed)/chat/completions")
    }

    private func buildOpenAIModelsURL(baseURL: String) -> URL? {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.hasSuffix("/chat/completions") {
            trimmed = String(trimmed.dropLast("/chat/completions".count))
        }
        if trimmed.hasSuffix("/models") {
            return URL(string: trimmed)
        }
        return URL(string: "\(trimmed)/models")
    }

    private func validateHTTPResponse(response: URLResponse, bytes: URLSession.AsyncBytes) async throws {
        guard let http = response as? HTTPURLResponse else {
            throw NSError(domain: "TinyAITool", code: -1, userInfo: [NSLocalizedDescriptionKey: "无效的网络响应"])
        }
        guard (200...299).contains(http.statusCode) else {
            var errorBody = Data()
            for try await byte in bytes {
                errorBody.append(byte)
                if errorBody.count > 4096 { break }
            }
            let detail = extractErrorMessage(from: errorBody)
                ?? String(data: errorBody, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? ""
            let msg = detail.isEmpty ? "请求失败 (HTTP \(http.statusCode))" : "HTTP \(http.statusCode): \(detail)"
            throw NSError(domain: "TinyAITool", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    private func extractErrorMessage(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let err = obj["error"] as? [String: Any], let message = err["message"] as? String {
            return message
        }
        if let message = obj["message"] as? String {
            return message
        }
        return nil
    }
}


extension AIClient: ChatStreaming {
    func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            DispatchQueue.main.async {
                self.streamAsk(
                    profile: request.profile, systemPrompt: request.systemPrompt, messages: request.messages,
                    enableWebSearch: request.webSearch,
                    onDelta: { continuation.yield(.delta($0)) },
                    onSources: { continuation.yield(.sources($0)) },
                    onDone: { continuation.finish() },
                    onError: { continuation.finish(throwing: ChatFailure(message: $0, detail: nil, recovery: .retry)) }
                )
            }
            continuation.onTermination = { reason in
                if case .cancelled = reason { DispatchQueue.main.async { self.cancelActive() } }
            }
        }
    }
}
