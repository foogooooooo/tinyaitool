import Foundation
import Synchronization

/// 真正联网的对话引擎。每次请求互不相干，没有共用的可变状态。
///
/// 取消消费 `stream(_:)` 的 Task（或者丢掉这个流）就会断开网络连接。
final class AIClient: ChatStreaming {
    static let shared = AIClient()

    struct Tuning: Sendable {
        var limits = StreamWatchdog.Limits()
        /// 测试连接、列模型最多等多久（秒）
        var requestTimeout: TimeInterval = 20
        /// 限流或者太忙、且还没出字时，自动重试几次
        var maxRetries = 2
        /// 两次之间最多等多久（秒）
        var maxRetryDelay: Double = 8
        var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
        /// 0..<1 的随机数，用来错开重试时间
        var jitter: @Sendable () -> Double = { .random(in: 0..<1) }
    }

    private let session: URLSession
    private let auth: VertexAuth
    private let tuning: Tuning

    init(session: URLSession = AIClient.makeSession(), auth: VertexAuth = .shared, tuning: Tuning = Tuning()) {
        self.session = session
        self.auth = auth
        self.tuning = tuning
    }

    private static func makeSession() -> URLSession {
        // ephemeral：提问和回答不进系统的磁盘缓存
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.httpShouldSetCookies = false
        // 超时由 StreamWatchdog 管，这里只兜底，要比它长
        cfg.timeoutIntervalForRequest = 180
        cfg.timeoutIntervalForResource = 1800
        return URLSession(configuration: cfg)
    }

    // MARK: - 流式对话

    func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task(priority: .userInitiated) {
                do {
                    try await self.run(request) { continuation.yield($0) }
                    continuation.finish()
                } catch let error as AIError {
                    continuation.finish(throwing: error.failure)
                } catch {
                    // 正常只有取消会走到这里；万一是别的错误，也要让用户看到
                    continuation.finish(throwing: Task.isCancelled || error is CancellationError
                        ? CancellationError() : AIError(.networkOther, detail: String(describing: type(of: error))).failure)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(_ request: ChatRequest, emit: @escaping @Sendable (StreamEvent) -> Void) async throws {
        var endpoint = try ChatEndpoint.chat(request.profile, method: .stream) { auth.detectLocalADC().detectedProject }
        let turns = ChatHistory.turns(from: request.messages)
        guard turns.contains(where: { $0.role == .user }) else { throw AIError(.nothingToSend) }
        endpoint.context.hasImages = turns.contains { !$0.images.isEmpty }
        endpoint.context.webSearch = request.webSearch
        let body = try ChatPayload.body(format: endpoint.format, model: endpoint.context.model,
                                        systemPrompt: request.systemPrompt, turns: turns, webSearch: request.webSearch)

        let hasText = Atomic(false)
        try await withRetries(canRetry: { !hasText.load(ordering: .relaxed) }) {
            try await self.withFreshLogin(endpoint) { token in
                try await self.attempt(endpoint, body: body, googleToken: token) { event in
                    if case .delta = event { hasText.store(true, ordering: .relaxed) }
                    emit(event)
                }
            }
        }
    }

    /// 限流、太忙时等一等再试
    private func withRetries(canRetry: () -> Bool, _ work: () async throws -> Void) async throws {
        var retries = 0
        while true {
            do {
                return try await work()
            } catch let error as AIError where error.isTransient && canRetry() && retries < tuning.maxRetries {
                try Task.checkCancellation()
                try await tuning.sleep(.seconds(retryDelay(after: error, retries: retries)))
                retries += 1
            }
        }
    }

    /// 服务端说等多久就至少等多久；没说就 1 秒、2 秒地加。都带一点随机，封顶 8 秒。
    private func retryDelay(after error: AIError, retries: Int) -> Double {
        let base = error.retryAfter ?? pow(2, Double(retries))
        return min(tuning.maxRetryDelay, base + tuning.jitter() * 0.5)
    }

    /// 用 Google 登录时先拿令牌；令牌被拒绝就换一个新的再试一次
    private func withFreshLogin<T>(_ endpoint: ChatEndpoint, _ work: (String?) async throws -> T) async throws -> T {
        guard endpoint.usesGoogleLogin else { return try await work(nil) }
        let token = try await auth.accessToken()
        do {
            return try await work(token)
        } catch let error as AIError where error.isLoginRejected {
            try Task.checkCancellation()
            return try await work(auth.accessToken(rejected: token))
        }
    }

    private enum Finisher {
        case reader, watchdog
    }

    /// 发一次请求，边读边盯着超时
    private func attempt(
        _ endpoint: ChatEndpoint, body: Data, googleToken: String?, emit: @escaping @Sendable (StreamEvent) -> Void
    ) async throws {
        let watchdog = StreamWatchdog(limits: tuning.limits)
        let request = endpoint.request(body: body, googleToken: googleToken)
        do {
            try await withThrowingTaskGroup(of: Finisher.self) { group in
                group.addTask {
                    try await self.read(request, endpoint: endpoint, watchdog: watchdog, emit: emit)
                    return .reader
                }
                group.addTask {
                    try await watchdog.run()
                    return .watchdog
                }
                defer { group.cancelAll() }
                if try await group.next() == .watchdog {
                    // 回答已经写完，只是服务端不断开：断掉连接，等读取那边收尾
                    group.cancelAll()
                    _ = try await group.next()
                }
            }
        } catch let error as AIError {
            throw error.redacting(endpoint.secrets + [googleToken].compactMap(\.self))
        }
    }

    private func read(
        _ request: URLRequest, endpoint: ChatEndpoint, watchdog: StreamWatchdog, emit: @Sendable (StreamEvent) -> Void
    ) async throws {
        var assembler = AnswerAssembler(format: endpoint.format, context: endpoint.context)
        func deliver(_ events: [StreamEvent]) {
            for event in events { emit(event) }
            if assembler.hasText { watchdog.noteText() }
            // Gemini 有的模型每一段都带「结束」标记，后面可能还有字
            if assembler.finish != nil { watchdog.noteFinished(hangsUpSoon: endpoint.format == .openAI) }
        }

        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: RedirectGuard())
            // 不管怎么离开这里，连接都要断掉
            defer { bytes.task.cancel() }
            try await withTaskCancellationHandler {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200...299).contains(status) else {
                    let headers = (response as? HTTPURLResponse)?.allHeaderFields ?? [:]
                    throw ErrorClassifier.http(status: status, body: try await Self.errorBody(bytes, watchdog: watchdog),
                                               headers: headers, context: endpoint.context)
                }
                var unreported = 0
                for try await byte in bytes {
                    // 每个字节都记时间太贵，按行或者每 512 字节记一次
                    unreported += 1
                    if byte == 0x0A || unreported >= 512 {
                        unreported = 0
                        watchdog.touch()
                    }
                    let events = try assembler.feed(byte)
                    if !events.isEmpty || byte == 0x0A { deliver(events) }
                    if assembler.isDone { break }
                }
            } onCancel: {
                bytes.task.cancel()
            }
        } catch let error as AIError {
            throw error
        } catch {
            // 内容已经写完，之后的断线不影响结果
            if assembler.finish == nil {
                try Task.checkCancellation()
                throw ErrorClassifier.network(error, receivedText: assembler.hasText, context: endpoint.context)
            }
        }
        deliver(try assembler.end())
        try assembler.checkComplete()
    }

    private static func errorBody(_ bytes: URLSession.AsyncBytes, watchdog: StreamWatchdog) async throws -> Data {
        var body = Data()
        do {
            for try await byte in bytes {
                body.append(byte)
                if body.count % 512 == 0 { watchdog.touch() }
                if body.count >= 65_536 { break }
            }
        } catch {
            // 错误说明没读完也没关系，有状态码就够判断了
            try Task.checkCancellation()
        }
        return body
    }

    // MARK: - 测试连接

    func testConnection(profile: APIProfile) async -> (ok: Bool, latencyMs: Int, message: String) {
        let start = ContinuousClock.now
        func elapsed() -> Int { Int((ContinuousClock.now - start) / .milliseconds(1)) }
        do {
            let endpoint = try ChatEndpoint.chat(profile, method: .once) { auth.detectLocalADC().detectedProject }
            let answer: Any
            do {
                answer = try await fetchJSON(endpoint, body: ChatPayload.probe(format: endpoint.format, model: endpoint.context.model))
            } catch let error as AIError where error.kind == .rejected && error.detail?.contains("max_completion_tokens") == true {
                answer = try await fetchJSON(endpoint, body: ChatPayload.probe(
                    format: endpoint.format, model: endpoint.context.model, limitKey: "max_completion_tokens"))
            }
            let expected = endpoint.format == .gemini ? "candidates" : "choices"
            guard (answer as? [String: Any])?[expected] != nil else { throw AIError(.unreadableResponse) }
            let ms = elapsed()
            return (true, ms, profile.provider == .vertex ? "Vertex AI 连接成功 (\(ms) ms)" : "连接成功 (\(ms) ms)")
        } catch {
            return (false, elapsed(), Self.shortText(error))
        }
    }

    // MARK: - 可用模型

    private static let vertexModels = [
        "gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.5-flash-lite",
        "gemini-3.8-flash", "gemini-3.5-flash-lite", "gemini-2.0-flash"
    ]

    func fetchModels(profile: APIProfile) async -> (ok: Bool, models: [String], message: String) {
        do {
            guard let endpoint = try ChatEndpoint.models(profile) else { return vertexModelList(profile) }
            guard let object = try await fetchJSON(endpoint, body: nil) as? [String: Any] else { throw AIError(.unreadableResponse) }
            let models: [String]
            switch endpoint.format {
            case .gemini:
                guard let list = object["models"] as? [[String: Any]] else { throw AIError(.unreadableResponse) }
                models = list.compactMap { item in
                    guard (item["supportedGenerationMethods"] as? [String])?.contains("generateContent") == true,
                          let name = item["name"] as? String else { return nil }
                    return name.hasPrefix("models/") ? String(name.dropFirst(7)) : name
                }
            case .openAI:
                guard let list = object["data"] as? [[String: Any]] else { throw AIError(.unreadableResponse) }
                models = list.compactMap { $0["id"] as? String }
            }
            return (true, models.sorted(), "已获取 \(models.count) 个可用模型")
        } catch let error as AIError where error.kind == .missingKey {
            return (false, [], "请先填写 API Key 再拉取可用模型")
        } catch {
            return (false, [], Self.shortText(error))
        }
    }

    private func vertexModelList(_ profile: APIProfile) -> (ok: Bool, models: [String], message: String) {
        let models = Self.vertexModels
        if ChatEndpoint.usesVertexKey(profile) {
            return profile.apiKey.allSatisfy(\.isWhitespace)
                ? (false, models, "已列出常用 Vertex 模型（请填写 Vertex API Key）")
                : (true, models, "已列出 \(models.count) 个常用 Vertex AI 模型")
        }
        return auth.detectLocalADC().adcExists
            ? (true, models, "ADC 就绪，已列出 \(models.count) 个常用 Vertex AI 模型")
            : (false, models, "未检测到本机 ADC，已列出常用 Vertex AI 模型")
    }

    // MARK: - 普通请求

    /// 一问一答的请求，返回 JSON。`body` 为空就是 GET。
    private func fetchJSON(_ endpoint: ChatEndpoint, body: Data?) async throws -> Any {
        try await withFreshLogin(endpoint) { token in
            var request = endpoint.request(body: body, googleToken: token)
            request.timeoutInterval = tuning.requestTimeout
            let secrets = endpoint.secrets + [token].compactMap(\.self)
            let data: Data, response: URLResponse
            do {
                (data, response) = try await session.data(for: request, delegate: RedirectGuard())
            } catch {
                try Task.checkCancellation()
                throw ErrorClassifier.network(error, receivedText: false, context: endpoint.context).redacting(secrets)
            }
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            guard (200...299).contains(status) else {
                throw ErrorClassifier.http(status: status, body: data, headers: http?.allHeaderFields ?? [:],
                                           context: endpoint.context).redacting(secrets)
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) else {
                let isPage = data.first { !$0.isASCIIWhitespace } == UInt8(ascii: "<")
                throw AIError(isPage ? .badAddress : .unreadableResponse)
            }
            if let error = ServerErrorBody(json: json) {
                throw ErrorClassifier.embedded(error, context: endpoint.context).redacting(secrets)
            }
            return json
        }
    }

    /// 设置页只有一行地方。能说清楚的只给人话；说不清的把服务端原文带上。
    private static func shortText(_ error: Error) -> String {
        guard let error = error as? AIError else { return error is CancellationError ? "已取消" : AIError(.networkOther).message }
        switch error.kind {
        case .rejected, .networkOther, .noPermission, .serviceDisabled:
            return error.message + (error.detail.map { "（\($0.prefix(200))）" } ?? "")
        default:
            return error.message
        }
    }
}

private extension AIError {
    /// Google 令牌被拒绝，换一个可能就好
    var isLoginRejected: Bool {
        if case .googleLoginNeeded = kind { return true }
        return false
    }
}

private extension UInt8 {
    var isASCIIWhitespace: Bool { [0x20, 0x09, 0x0A, 0x0D].contains(self) }
}

/// 不跟着跳转到别的地址，免得把 Key 带过去；POST 被改成 GET 也没有意义。
/// 拦下后会拿到 3xx 响应，按「地址不对」处理。
final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let from = task.originalRequest, let old = from.url, let new = request.url else { return nil }
        let sameOrigin = old.scheme == new.scheme && old.host == new.host && old.port == new.port
        return sameOrigin && from.httpMethod == request.httpMethod ? request : nil
    }
}
