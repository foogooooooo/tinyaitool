import Foundation

final class AIClient {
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
        guard !trimmedKey.isEmpty else {
            DispatchQueue.main.async {
                onError("尚未填写 API Key，请点击右上角「设置」填写后再试。")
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
        guard !trimmedKey.isEmpty else {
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

            case .openai:
                guard let url = buildOpenAIURL(baseURL: profile.baseURL) else {
                    return (false, 0, "Base URL 格式无效")
                }
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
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

    // MARK: - Gemini Streaming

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

        var contents: [[String: Any]] = []
        for msg in messages {
            var parts: [[String: Any]] = []
            if let img = msg.imageBase64, !img.isEmpty {
                parts.append([
                    "inlineData": [
                        "mimeType": msg.imageMimeType ?? "image/png",
                        "data": img
                    ]
                ])
            }
            if !msg.text.isEmpty {
                parts.append(["text": msg.text])
            }
            if !parts.isEmpty {
                contents.append([
                    "role": msg.role == "assistant" ? "model" : "user",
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

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (bytes, response) = try await session.bytes(for: req)
        try await validateHTTPResponse(response: response, bytes: bytes)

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
            if let img = msg.imageBase64, !img.isEmpty {
                let mime = msg.imageMimeType ?? "image/png"
                var contentParts: [[String: Any]] = [
                    ["type": "image_url", "image_url": ["url": "data:\(mime);base64,\(img)"]]
                ]
                if !msg.text.isEmpty {
                    contentParts.insert(["type": "text", "text": msg.text], at: 0)
                }
                apiMessages.append(["role": msg.role, "content": contentParts])
            } else {
                apiMessages.append(["role": msg.role, "content": msg.text])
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
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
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

    private func buildOpenAIURL(baseURL: String) -> URL? {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.hasSuffix("/chat/completions") {
            return URL(string: trimmed)
        }
        return URL(string: "\(trimmed)/chat/completions")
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
