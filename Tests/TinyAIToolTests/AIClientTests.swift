import Foundation
import Synchronization
import Testing
@testable import TinyAITool

@Suite(.timeLimit(.minutes(1))) struct AIClientTests {
    // MARK: 请求格式

    @Test func geminiRequestShape() async throws {
        let server = StubServer { _, _ in [.send(Sample.gemini("好", finish: "STOP"))] }
        let messages = [
            ChatMessage(role: .user, text: "看图", images: [Sample.image("a")]),
            ChatMessage(role: .assistant, text: "看到了"),
            ChatMessage(role: .user, text: "继续")
        ]
        let out = await server.client().collect(Sample.request(Sample.profile(.gemini), messages, webSearch: true))
        #expect(out.text == "好" && out.failure == nil)

        let request = try #require(server.requests.first)
        #expect(request.url.absoluteString == "https://gemini.test/v1beta/models/m-1:streamGenerateContent?alt=sse")
        #expect(request.method == "POST")
        #expect(request.header("x-goog-api-key") == "test-key-123456")
        #expect(request.header("Content-Type") == "application/json")
        let base64 = Data(repeating: 7, count: 8).base64EncodedString()
        let expected: [String: Any] = [
            "contents": [
                ["role": "user", "parts": [["inlineData": ["mimeType": "image/png", "data": base64]], ["text": "看图"]] as [Any]],
                ["role": "model", "parts": [["text": "看到了"]]],
                ["role": "user", "parts": [["text": "继续"]]]
            ] as [Any],
            "systemInstruction": ["parts": [["text": "你是助手"]]],
            "tools": [["google_search": [String: Any]()]]
        ]
        #expect(Sample.json(request.json) == Sample.json(expected))
    }

    @Test func openAIRequestShape() async throws {
        let server = StubServer { _, _ in [.send(Sample.openAI("好", finish: "stop")), .send("data: [DONE]\n\n")] }
        let messages = [ChatMessage(role: .user, text: "看图", images: [Sample.image("a")]), ChatMessage(role: .assistant, text: "嗯"),
                        ChatMessage(role: .user, text: "继续")]
        let out = await server.client().collect(Sample.request(Sample.profile(.openai), messages))
        #expect(out.text == "好" && out.failure == nil)

        let request = try #require(server.requests.first)
        #expect(request.url.absoluteString == "https://openai.test/v1/chat/completions")
        #expect(request.header("Authorization") == "Bearer test-key-123456")
        let url = "data:image/png;base64," + Data(repeating: 7, count: 8).base64EncodedString()
        let expected: [String: Any] = [
            "model": "m-1", "stream": true,
            "messages": [
                ["role": "system", "content": "你是助手"],
                ["role": "user", "content": [["type": "text", "text": "看图"], ["type": "image_url", "image_url": ["url": url]]] as [Any]] as [String: Any],
                ["role": "assistant", "content": "嗯"],
                ["role": "user", "content": "继续"]
            ] as [Any]
        ]
        #expect(Sample.json(request.json) == Sample.json(expected))
    }

    @Test func fullCompletionURLIsUsedAsIsAndLocalServerNeedsNoKey() async {
        let server = StubServer { _, _ in [.send(Sample.openAI("好", finish: "stop"))] }
        let profile = Sample.profile(.openai, key: "", base: "http://127.0.0.1:11434/v1/chat/completions/")
        let out = await server.client().collect(Sample.request(profile))
        #expect(out.text == "好" && out.failure == nil)
        #expect(server.requests.first?.url.absoluteString == "http://127.0.0.1:11434/v1/chat/completions")
        #expect(server.requests.first?.header("Authorization") == nil)
    }

    /// 设置页说可以留空的接口，真的能不带 Key 发出去
    @Test(arguments: ["http://mac.local:11434/v1", "http://192.168.1.8:8000/v1"]) func customServerWorksWithoutKey(base: String) async {
        let server = StubServer { _, _ in [.send(Sample.openAI("好", finish: "stop"))] }
        let profile = Sample.profile(.openai, key: "", base: base)
        #expect(ProfileOps.missingField(profile, hasLocalLogin: false) == nil)
        let out = await server.client().collect(Sample.request(profile))
        #expect(out.text == "好" && out.failure == nil)
        #expect(server.requests.first?.header("Authorization") == nil)
    }

    @Test func vertexKeyModeUsesPublisherURL() async {
        let server = StubServer { _, _ in [.send(Sample.gemini("好", finish: "STOP"))] }
        var profile = Sample.profile(.vertex)
        profile.vertexAuthMode = "apikey"
        let out = await server.client().collect(Sample.request(profile))
        #expect(out.failure == nil)
        #expect(server.requests.first?.url.absoluteString
            == "https://aiplatform.googleapis.com/v1/publishers/google/models/m-1:streamGenerateContent?alt=sse")
        #expect(server.requests.first?.header("x-goog-api-key") == "test-key-123456")
    }

    // MARK: 不联网就能发现的问题

    @Test func problemsFoundBeforeSending() async {
        let server = StubServer { _, _ in [.finish] }
        let client = server.client()
        func failure(_ profile: APIProfile, _ messages: [ChatMessage] = [ChatMessage(role: .user, text: "你好")]) async -> ChatFailure? {
            await client.collect(Sample.request(profile, messages)).failure
        }
        #expect(await failure(Sample.profile(.gemini, key: "  "))?.recovery == .openModelSettings)
        #expect(await failure(Sample.profile(.openai, key: "", base: "https://api.openai.com/v1"))?.message == "还没填 API Key。")
        #expect(await failure(Sample.profile(.openai, model: " "))?.message == "还没选模型。")
        #expect(await failure(Sample.profile(.openai, base: "api.openai.com/v1"))?.recovery == .openModelSettings)
        #expect(await failure(Sample.profile(.openai, base: ""))?.recovery == .openModelSettings)
        #expect(await failure(Sample.profile(.openai), [ChatMessage(role: .user, text: "  ")])?.message == "没有可以发送的内容。")
        #expect(await failure(Sample.profile(.vertex, key: ""))?.message == "还没填 Google Cloud 项目 ID。")
        #expect(server.requests.isEmpty)
    }

    // MARK: 重试

    @Test(arguments: [429, 503]) func retriesTwiceThenGivesUp(status: Int) async {
        let server = StubServer { _, _ in [.status(status), .send(#"{"error":{"message":"slow down"}}"#)] }
        let delays = Delays()
        let out = await server.client(delays: delays).collect(Sample.request(Sample.profile(.openai)))
        #expect(server.requests.count == 3)
        #expect(delays.seconds == [1, 2])
        #expect(out.failure?.recovery == .retry)
        #expect(out.failure?.detail?.contains("HTTP \(status)") == true)
    }

    @Test func retrySucceedsAndHonorsRetryAfterUpToEightSeconds() async {
        let server = StubServer { _, i in
            switch i {
            case 0: [.status(429, ["Retry-After": "3"])]
            case 1: [.status(503, ["Retry-After": "120"])]
            default: [.send(Sample.openAI("好了", finish: "stop"))]
            }
        }
        let delays = Delays()
        let out = await server.client(delays: delays).collect(Sample.request(Sample.profile(.openai)))
        #expect(out.text == "好了" && out.failure == nil)
        #expect(delays.seconds == [3, 8])
    }

    @Test func noRetryAfterTextArrived() async {
        let server = StubServer { _, _ in
            [.send(Sample.openAI("半截")), .send("data: {\"error\":{\"code\":503,\"message\":\"overloaded\"}}\n\n")]
        }
        let out = await server.client().collect(Sample.request(Sample.profile(.openai)))
        #expect(server.requests.count == 1)
        #expect(out.text == "半截")
        #expect(out.failure?.message == "模型现在太忙，过一会儿再试。")
    }

    @Test func errorInsideStreamBeforeTextIsRetried() async {
        let server = StubServer { _, i in
            i == 0 ? [.send("data: {\"error\":{\"code\":429,\"message\":\"slow\"}}\n\n")] : [.send(Sample.openAI("好", finish: "stop"))]
        }
        let out = await server.client().collect(Sample.request(Sample.profile(.openai)))
        #expect(server.requests.count == 2 && out.text == "好" && out.failure == nil)
    }

    @Test(arguments: [
        (401, "{}"), (404, "{}"), (500, "{}"), (400, "{}"),
        (429, #"{"error":{"code":"insufficient_quota","message":"You exceeded your current quota"}}"#)
    ])
    func othersAreNotRetried(status: Int, body: String) async {
        let server = StubServer { _, _ in [.status(status), .send(body)] }
        let out = await server.client().collect(Sample.request(Sample.profile(.openai)))
        #expect(server.requests.count == 1)
        #expect(out.failure != nil)
    }

    @Test func cancellingDuringRetryWaitStops() async {
        let server = StubServer { _, _ in [.status(503)] }
        var tuning = AIClient.Tuning()
        let (waiting, signal) = AsyncStream<Void>.makeStream()
        tuning.sleep = { _ in
            signal.yield()
            try await Task.sleep(for: .seconds(600))
        }
        let client = AIClient(session: server.session(), auth: server.loginAuth(adc: URL(fileURLWithPath: "/nonexistent")), tuning: tuning)
        let task = Task { await client.collect(Sample.request(Sample.profile(.openai))) }
        for await _ in waiting { break }
        task.cancel()
        _ = await task.value
        #expect(server.requests.count == 1)
    }

    // MARK: 取消

    @Test func cancellingConsumerDisconnects() async {
        let server = StubServer { _, _ in [.send(Sample.openAI("第一段")), .hang] }
        let client = server.client()
        let (firstText, signal) = AsyncStream<Void>.makeStream()
        let task = Task {
            for try await _ in client.stream(Sample.request(Sample.profile(.openai))) { signal.yield() }
        }
        for await _ in firstText { break }
        #expect(server.abortedCount == 0)
        task.cancel()
        await server.waitForAbort()
        #expect(server.abortedCount == 1)
        _ = await task.result
    }

    @Test func cancellingBeforeFirstByteDisconnects() async {
        let (started, signal) = AsyncStream<Void>.makeStream()
        let server = StubServer { _, _ in
            signal.yield()
            return [.hang]
        }
        let client = server.client()
        let task = Task { await client.collect(Sample.request(Sample.profile(.gemini))) }
        for await _ in started { break }
        task.cancel()
        await server.waitForAbort()
        _ = await task.value
    }

    @Test func leavingTheLoopDisconnects() async throws {
        let server = StubServer { _, _ in [.send(Sample.openAI("第一段")), .hang] }
        let client = server.client()
        for try await _ in client.stream(Sample.request(Sample.profile(.openai))) { break }
        await server.waitForAbort()
    }

    @Test func requestsAreIndependent() async {
        let server = StubServer { request, _ in
            let text = ((request.json["messages"] as? [[String: Any]])?.last?["content"] as? String) ?? ""
            return text == "挂起" ? [.send(Sample.openAI("半")), .hang] : [.send(Sample.openAI("答：" + text, finish: "stop"))]
        }
        let client = server.client()
        let profile = Sample.profile(.openai)
        let hanging = Task { await client.collect(Sample.request(profile, [ChatMessage(role: .user, text: "挂起")])) }
        let answers = await withTaskGroup(of: String.self) { group in
            for i in 0..<12 {
                group.addTask { await client.collect(Sample.request(profile, [ChatMessage(role: .user, text: "\(i)")])).text }
            }
            return await group.reduce(into: Set<String>()) { $0.insert($1) }
        }
        #expect(answers == Set((0..<12).map { "答：\($0)" }))
        #expect(server.abortedCount == 0)
        hanging.cancel()
        _ = await hanging.value
    }

    // MARK: 超时

    @Test func firstByteTimeout() async {
        let server = StubServer { _, _ in [.status(200), .hang] }
        let limits = StreamWatchdog.Limits(firstByte: .milliseconds(60), idle: .seconds(60), afterFinish: .seconds(60))
        let out = await server.client(limits: limits).collect(Sample.request(Sample.profile(.openai)))
        #expect(out.failure?.message.contains("还没有回应") == true)
        #expect(out.failure?.recovery == .retry)
        await server.waitForAbort()
        #expect(server.requests.count == 1)
    }

    @Test func idleTimeoutKeepsText() async {
        let server = StubServer { _, _ in [.send(Sample.openAI("写到一半")), .hang] }
        let limits = StreamWatchdog.Limits(firstByte: .seconds(60), idle: .milliseconds(60), afterFinish: .seconds(60))
        let out = await server.client(limits: limits).collect(Sample.request(Sample.profile(.openai)))
        #expect(out.text == "写到一半")
        #expect(out.failure?.message.contains("停住了") == true)
        await server.waitForAbort()
    }

    @Test func finishedAnswerDoesNotWaitForServerToHangUp() async {
        let server = StubServer { _, _ in [.send(Sample.openAI("写完了", finish: "stop")), .hang] }
        let limits = StreamWatchdog.Limits(firstByte: .seconds(60), idle: .seconds(60), afterFinish: .milliseconds(40))
        let out = await server.client(limits: limits).collect(Sample.request(Sample.profile(.openai)))
        #expect(out.text == "写完了" && out.failure == nil)
        await server.waitForAbort()
    }

    @Test func finishedGeminiAnswerIsNotReportedAsStuck() async {
        let server = StubServer { _, _ in [.send(Sample.gemini("一", finish: "STOP")), .send(Sample.gemini("二", finish: "STOP")), .hang] }
        let limits = StreamWatchdog.Limits(firstByte: .seconds(60), idle: .milliseconds(40), afterFinish: .seconds(60))
        let out = await server.client(limits: limits).collect(Sample.request(Sample.profile(.gemini)))
        #expect(out.text == "一二" && out.failure == nil)
        await server.waitForAbort()
    }

    @Test func defaultLimitsMatchTheSpec() {
        let limits = StreamWatchdog.Limits()
        #expect(limits.firstByte == .seconds(120) && limits.idle == .seconds(30))
        #expect(AIError(.firstByteTimeout(seconds: 120)).message.contains("120 秒"))
        #expect(AIError(.idleTimeout(seconds: 30)).message.contains("30 秒"))
    }

    // MARK: 断线和奇怪的正文

    @Test func doneStopsReadingImmediately() async {
        let server = StubServer { _, _ in [.send(Sample.openAI("好")), .send("data: [DONE]\n\n"), .hang] }
        let out = await server.client().collect(Sample.request(Sample.profile(.openai)))
        #expect(out.text == "好" && out.failure == nil)
        await server.waitForAbort()
    }

    @Test func droppedConnectionKeepsTextAndExplains() async {
        let server = StubServer { _, _ in [.send(Sample.openAI("半截")), .fail(.networkConnectionLost)] }
        let out = await server.client().collect(Sample.request(Sample.profile(.openai)))
        #expect(out.failure?.message.hasPrefix("网络断开了") == true)
        #expect(out.failure?.recovery == .retry)
    }

    @Test func silentEndWithoutFinishMarkerCountsAsDropped() async {
        let server = StubServer { _, _ in [.send(Sample.openAI("半截")), .finish] }
        let out = await server.client().collect(Sample.request(Sample.profile(.openai)))
        #expect(out.text == "半截")
        #expect(out.failure?.message == "网络断开了，回答没有收完。")
    }

    @Test(arguments: [
        (URLError.Code.notConnectedToInternet, "没有网络"), (.cannotFindHost, "找不到服务器 openai.test"),
        (.cannotConnectToHost, "连不上服务器"), (.timedOut, "没有回应"), (.secureConnectionFailed, "安全连接")
    ])
    func networkFailures(code: URLError.Code, expected: String) async {
        let server = StubServer { _, _ in [.fail(code)] }
        let out = await server.client().collect(Sample.request(Sample.profile(.openai)))
        #expect(out.failure?.message.contains(expected) == true)
        #expect(out.failure?.recovery == .retry)
        #expect(server.requests.count == 1)
    }

    @Test func redirectResponseMeansWrongAddress() async {
        let server = StubServer { _, _ in [.status(301, ["Location": "https://evil.test/"])] }
        let out = await server.client().collect(Sample.request(Sample.profile(.openai)))
        #expect(out.failure?.recovery == .openModelSettings)
        #expect(out.failure?.message.contains("接口地址不对") == true)
    }

    // MARK: 密钥

    @Test(arguments: [APIProvider.openai, .gemini]) func keyNeverLeaksIntoDetailOrURL(provider: APIProvider) async {
        let key = "abcDEF1234567890xyz"
        let server = StubServer { _, _ in
            [.status(400), .send(#"{"error":{"message":"bad key abcDEF1234567890xyz in Bearer abcDEF1234567890xyz"}}"#)]
        }
        let out = await server.client().collect(Sample.request(Sample.profile(provider, key: key)))
        #expect(out.failure?.detail?.contains("bad key") == true)
        #expect(out.failure?.detail?.contains(key) == false)
        #expect(out.failure?.detail?.contains("••••") == true)
        #expect(server.requests.allSatisfy { !$0.url.absoluteString.contains(key) })
    }

    // MARK: 测试连接与模型列表

    @Test func testConnectionReportsSuccessAndFailure() async {
        let ok = StubServer { _, _ in [.send(#"{"choices":[{"message":{"content":"OK"}}]}"#)] }
        let good = await ok.client().testConnection(profile: Sample.profile(.openai))
        #expect(good.ok && good.message.hasPrefix("连接成功"))
        #expect(ok.requests.first?.json["max_tokens"] as? Int == 16)
        #expect(ok.requests.first?.json["stream"] as? Bool == false)
        #expect(await ok.client().testConnection(profile: Sample.profile(.openai, key: "", base: "https://api.openai.com/v1")).message.contains("API Key"))

        let gemini = StubServer { _, _ in [.send(#"{"candidates":[{"finishReason":"MAX_TOKENS"}]}"#)] }
        #expect(await gemini.client().testConnection(profile: Sample.profile(.gemini)).ok)
        #expect(gemini.requests.first?.url.absoluteString == "https://gemini.test/v1beta/models/m-1:generateContent")

        let bad = StubServer { _, _ in [.status(401), .send(#"{"error":{"message":"Incorrect API key provided: sk-ab***cd"}}"#)] }
        let result = await bad.client().testConnection(profile: Sample.profile(.openai))
        #expect(!result.ok && result.message.contains("API Key 不对"))

        let page = StubServer { _, _ in [.send("<!doctype html><html></html>")] }
        #expect(await page.client().testConnection(profile: Sample.profile(.openai)).message.contains("接口地址不对"))
    }

    @Test func testConnectionAdaptsToNewTokenLimitName() async {
        let server = StubServer { request, _ in
            request.json["max_tokens"] != nil
                ? [.status(400), .send(#"{"error":{"message":"Unsupported parameter: 'max_tokens'. Use 'max_completion_tokens' instead."}}"#)]
                : [.send(#"{"choices":[]}"#)]
        }
        #expect(await server.client().testConnection(profile: Sample.profile(.openai)).ok)
        #expect(server.requests.count == 2)
        #expect(server.requests.last?.json["max_completion_tokens"] as? Int == 16)
    }

    @Test func fetchModelsParsesBothFormats() async {
        let openAI = StubServer { _, _ in [.send(#"{"object":"list","data":[{"id":"b"},{"id":"a"}]}"#)] }
        let list = await openAI.client().fetchModels(profile: Sample.profile(.openai, base: "https://openai.test/v1/chat/completions"))
        #expect(list.ok && list.models == ["a", "b"] && list.message == "已获取 2 个可用模型")
        #expect(openAI.requests.first?.url.absoluteString == "https://openai.test/v1/models")
        #expect(openAI.requests.first?.method == "GET")

        let gemini = StubServer { _, _ in
            [.send(#"{"models":[{"name":"models/g-2","supportedGenerationMethods":["generateContent"]},{"name":"models/embed","supportedGenerationMethods":["embedContent"]}]}"#)]
        }
        #expect(await gemini.client().fetchModels(profile: Sample.profile(.gemini)).models == ["g-2"])

        let missing = await gemini.client().fetchModels(profile: Sample.profile(.gemini, key: ""))
        #expect(!missing.ok && missing.models.isEmpty && missing.message.contains("API Key"))
        let vertex = await gemini.client().fetchModels(profile: Sample.profile(.vertex, key: ""))
        #expect(!vertex.ok && vertex.models.contains("gemini-2.5-flash"))

        let denied = StubServer { _, _ in [.status(403), .send(#"{"error":{"message":"nope"}}"#)] }
        let failed = await denied.client().fetchModels(profile: Sample.profile(.openai))
        #expect(!failed.ok && failed.message.contains("没有权限"))
    }
}

@Suite struct RedirectGuardTests {
    @Test func onlySameOriginAndMethodIsAllowed() async throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        func follow(_ from: String, _ to: String, newMethod: String = "POST") async throws -> Bool {
            let source = try #require(URL(string: from))
            var original = URLRequest(url: source)
            original.httpMethod = "POST"
            var next = URLRequest(url: try #require(URL(string: to)))
            next.httpMethod = newMethod
            let response = try #require(HTTPURLResponse(url: source, statusCode: 307, httpVersion: nil, headerFields: nil))
            // 只创建不启动，不会联网
            let task = session.dataTask(with: original)
            return await RedirectGuard().urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: next) != nil
        }
        #expect(try await follow("https://a.test/v1", "https://a.test/v1/"))
        #expect(try await !follow("https://a.test/v1", "https://b.test/v1"))
        #expect(try await !follow("https://a.test/v1", "http://a.test/v1"))
        #expect(try await !follow("https://a.test/v1", "https://a.test/v1/", newMethod: "GET"))
    }
}
