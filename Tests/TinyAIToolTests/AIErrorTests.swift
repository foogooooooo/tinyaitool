import Foundation
import Testing
@testable import TinyAITool

@Suite struct ErrorClassifierTests {
    struct Case: Sendable, CustomTestStringConvertible {
        var status: Int
        var body: String
        var kind: AIError.Kind
        var recovery: ChatFailure.Recovery
        var images = false
        var web = false
        var login = false
        var testDescription: String { "\(status) \(body.prefix(60))" }

        init(_ status: Int, _ body: String, _ kind: AIError.Kind, _ recovery: ChatFailure.Recovery,
             images: Bool = false, web: Bool = false, login: Bool = false) {
            self.status = status
            self.body = body
            self.kind = kind
            self.recovery = recovery
            self.images = images
            self.web = web
            self.login = login
        }
    }

    static let cases: [Case] = [
        // Key 和权限
        Case(401, "", .badKey, .openModelSettings),
        Case(400, #"{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT","details":[{"reason":"API_KEY_INVALID"}]}}"#, .badKey, .openModelSettings),
        Case(403, #"{"error":{"message":"Your API key was reported as leaked."}}"#, .badKey, .openModelSettings),
        Case(403, "{}", .noPermission, .openModelSettings),
        Case(403, #"{"error":{"message":"Vertex AI API has not been used in project 1 before or it is disabled."}}"#, .serviceDisabled, .openModelSettings),
        Case(401, #"{"error":{"status":"UNAUTHENTICATED"}}"#, .googleLoginNeeded(VertexAuth.loginAgainText), .openModelSettings, login: true),
        // 模型和地址
        Case(404, #"{"error":{"message":"models/m-1 is not found for API version v1beta, or is not supported for generateContent."}}"#, .modelNotFound("m-1"), .openModelSettings),
        Case(404, #"{"error":{"code":"model_not_found","message":"The model `m-1` does not exist"}}"#, .modelNotFound("m-1"), .openModelSettings),
        Case(400, #"{"error":{"message":"Model Not Exist"}}"#, .modelNotFound("m-1"), .openModelSettings),
        Case(404, "404 page not found", .badAddress, .openModelSettings),
        Case(404, "<html><body>Not Found</body></html>", .badAddress, .openModelSettings),
        Case(405, "", .badAddress, .openModelSettings),
        // 限流和额度分得清
        Case(429, "", .rateLimited, .retry),
        Case(429, #"{"error":{"type":"rate_limit_reached_error","message":"max RPM: 3"}}"#, .rateLimited, .retry),
        Case(429, #"{"error":{"status":"RESOURCE_EXHAUSTED","message":"You exceeded your current quota, please check your plan and billing details.","details":[{"violations":[{"quotaId":"GenerateRequestsPerMinutePerProjectPerModel-FreeTier"}]},{"retryDelay":"34s"}]}}"#, .rateLimited, .retry),
        Case(429, #"{"error":{"status":"RESOURCE_EXHAUSTED","message":"You exceeded your current quota, please check your plan and billing details.","details":[{"violations":[{"quotaId":"GenerateRequestsPerDayPerProjectPerModel-FreeTier"}]},{"retryDelay":"34s"}]}}"#, .quotaExhausted, .retry),
        Case(429, #"{"error":{"code":"insufficient_quota","message":"You exceeded your current quota"}}"#, .quotaExhausted, .retry),
        Case(429, #"{"error":{"code":"1113","message":"您的账户已欠费，请充值后重试。"}}"#, .quotaExhausted, .retry),
        Case(402, #"{"error":{"message":"Insufficient Balance"}}"#, .quotaExhausted, .retry),
        // 服务端
        Case(500, "", .serverError, .retry), Case(502, "<html>Bad Gateway</html>", .serverError, .retry), Case(504, "", .serverError, .retry),
        Case(503, #"{"error":{"message":"The model is overloaded.","status":"UNAVAILABLE"}}"#, .busy, .retry), Case(529, "", .busy, .retry),
        Case(408, "", .requestTimeout, .retry),
        // 内容
        Case(400, #"{"error":{"code":"context_length_exceeded","message":"This model's maximum context length is 8192 tokens."}}"#, .contextTooLong, .none),
        Case(400, #"{"error":{"message":"The input token count (1200000) exceeds the maximum number of tokens allowed (1048576)."}}"#, .contextTooLong, .none),
        Case(400, #"{"error":{"message":"unknown variant `image_url`, expected `text`"}}"#, .imageUnsupported, .openModelSettings, images: true),
        Case(404, #"{"error":{"message":"No endpoints found that support image input"}}"#, .imageUnsupported, .openModelSettings, images: true),
        Case(400, #"{"error":{"message":"Unable to process input image."}}"#, .imageRejected, .none, images: true),
        Case(413, "", .requestTooLarge, .none),
        Case(400, #"{"error":{"message":"Request payload size exceeds the limit: 20971520 bytes."}}"#, .requestTooLarge, .none),
        Case(400, #"{"error":{"message":"Search Grounding is not supported."}}"#, .webSearchUnsupported, .none, web: true),
        Case(400, #"{"error":{"message":"Content Exists Risk"}}"#, .questionBlocked, .none),
        Case(400, #"{"error":{"code":"data_inspection_failed","message":"Input data may contain inappropriate content."}}"#, .questionBlocked, .none),
        Case(400, #"{"error":{"status":"FAILED_PRECONDITION","message":"User location is not supported for the API use."}}"#, .regionBlocked, .retry),
        Case(400, #"{"error":{"message":"something odd"}}"#, .rejected, .none)
    ]

    @Test(arguments: cases) func mapping(c: Case) {
        let context = AIErrorContext(provider: .openai, model: "m-1", host: "h", hasImages: c.images, webSearch: c.web, usesGoogleLogin: c.login)
        let error = ErrorClassifier.http(status: c.status, body: Data(c.body.utf8), context: context)
        #expect(error.kind == c.kind)
        #expect(error.failure.recovery == c.recovery)
        #expect(error.failure.detail?.hasPrefix("HTTP \(c.status)") == true)
    }

    /// 给用户看的话里没有状态码和接口黑话
    @Test func messagesAreHuman() {
        let kinds: [AIError.Kind] = Self.cases.map(\.kind) + [
            .missingKey, .missingModel, .missingProject, .insecureAddress, .firstByteTimeout(seconds: 45), .idleTimeout(seconds: 30),
            .offline, .dnsFailed(host: ""), .cannotConnect(isLocal: true), .cannotConnect(isLocal: false), .connectionLost(partial: true),
            .connectionLost(partial: false), .tlsFailed, .networkOther, .emptyAnswer, .thinkingOnly, .interrupted, .answerBlocked,
            .recitation, .truncated, .unreadableResponse, .nothingToSend
        ]
        for kind in kinds where kind != .googleLoginNeeded(VertexAuth.loginAgainText) {
            let message = AIError(kind).message.replacingOccurrences(of: "m-1", with: "")
                .replacing(#/API Key|Google Cloud|https?|/v1|AI|ID/#, with: "")
            #expect(!message.contains(#/[A-Za-z]|\d{3}/#), "\(message)")
            #expect(message.hasSuffix("。"), "\(message)")
        }
    }

    @Test func retryDelaySources() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(ErrorClassifier.retryAfter(["Retry-After": "2.5"], now: now) == 2.5)
        #expect(ErrorClassifier.retryAfter(["retry-after": "Tue, 14 Nov 2023 22:13:30 GMT"], now: now) == 10)
        #expect(ErrorClassifier.retryAfter(["Retry-After": "whenever"], now: now) == nil)
        let body = #"{"error":{"code":429,"details":[{"retryDelay":"34.5s"}]}}"#
        let error = ErrorClassifier.http(status: 429, body: Data(body.utf8), context: AIErrorContext(provider: .gemini))
        #expect(error.retryAfter == 34.5)
        #expect(error.message.contains("35 秒"))
    }

    @Test func networkCodes() {
        func kind(_ code: URLError.Code, received: Bool = false, host: String = "a.test") -> AIError.Kind {
            ErrorClassifier.network(URLError(code), receivedText: received, context: AIErrorContext(provider: .openai, host: host)).kind
        }
        #expect(kind(.dnsLookupFailed) == .dnsFailed(host: "a.test"))
        #expect(kind(.cannotConnectToHost, host: "127.0.0.1") == .cannotConnect(isLocal: true))
        #expect(kind(.networkConnectionLost, received: true) == .connectionLost(partial: true))
        #expect(kind(.appTransportSecurityRequiresSecureConnection) == .insecureAddress)
        #expect(kind(.serverCertificateUntrusted) == .tlsFailed)
        #expect(kind(.unsupportedURL) == .badAddress)
        let withURL = URLError(.timedOut, userInfo: [NSURLErrorFailingURLErrorKey: URL(fileURLWithPath: "/secret")])
        let detail = ErrorClassifier.network(withURL, receivedText: false, context: AIErrorContext(provider: .openai)).detail
        #expect(detail?.contains("-1001") == true && detail?.contains("secret") == false)
    }

    @Test func redaction() {
        func clean(_ s: String, _ secrets: [String] = []) -> String { SecretRedactor.redact(s, secrets: secrets) }
        #expect(clean("Incorrect API key provided: sk-proj-abcDEF123456. Find") == "Incorrect API key provided: ••••. Find")
        #expect(clean("key 1234****abcd bad") == "key •••• bad")
        #expect(clean("AIzaSyA1234567890abcdefg") == "••••")
        #expect(clean("https://x/y?key=abc123&alt=sse") == "https://x/y?key=••••&alt=sse")
        #expect(clean("my/odd+key== leaked my%2Fodd%2Bkey%3D%3D", ["my/odd+key=="]) == "•••• leaked ••••")
        #expect(clean("HTTP 429 · 额度用完 model gemini-2.5-flash") == "HTTP 429 · 额度用完 model gemini-2.5-flash")
    }
}

@Suite struct ChatHistoryTests {
    private func user(_ text: String, _ images: [ImageAttachment] = []) -> ChatMessage { ChatMessage(role: .user, text: text, images: images) }
    private func answer(_ text: String, _ status: MessageStatus = .complete) -> ChatMessage { ChatMessage(role: .assistant, text: text, status: status) }
    private let failure = ChatFailure(message: "x", detail: nil, recovery: .retry)

    @Test func emptyFailuresAreSkippedAndNeighboursMerged() {
        let turns = ChatHistory.turns(from: [
            user("一"), answer("", .failed(failure)), user("二"), answer("半截", .stopped), user("三"),
            answer("出错前的字", .failed(failure)), user("四"), answer("", .waiting)
        ])
        #expect(turns == [
            ChatTurn(role: .user, text: "一\n\n二", images: []), ChatTurn(role: .assistant, text: "半截", images: []),
            ChatTurn(role: .user, text: "三", images: []), ChatTurn(role: .assistant, text: "出错前的字", images: []),
            ChatTurn(role: .user, text: "四", images: [])
        ])
    }

    @Test func alwaysStartsWithUserAndAlternates() {
        let turns = ChatHistory.turns(from: [answer("开场"), answer("白"), user("a"), user("  "), user("b"), answer("c"), answer("d")])
        #expect(turns.map(\.role) == [.user, .assistant])
        #expect(turns.map(\.text) == ["a\n\nb", "c\n\nd"])
        #expect(ChatHistory.turns(from: [answer("只有回答")]).isEmpty)
    }

    @Test func onlyTheLatestSixImagesAreSent() {
        let old = user("旧", (0..<4).map { Sample.image("old\($0)") })
        let pictureOnly = user("", [Sample.image("lone")])
        let new = user("新", (0..<5).map { Sample.image("new\($0)") })
        let turns = ChatHistory.turns(from: [old, answer("嗯"), pictureOnly, answer("好"), new])
        #expect(turns[2].images.map(\.id) == ["lone"])
        #expect(turns[4].images.map(\.id) == (0..<5).map { "new\($0)" })
        #expect(turns[0].images.isEmpty)
        #expect(turns[0].text == "旧\n\n（这里原来有 4 张图片，已省略）")
    }

    @Test func hugeOldImagesAreDroppedButCurrentOnesNever() {
        let old = user("", [Sample.image("old", bytes: 5_000_000)])
        let now = user("看", (0..<3).map { Sample.image("n\($0)", bytes: 5_000_000) })
        let turns = ChatHistory.turns(from: [old, answer("嗯"), now])
        #expect(turns[0].text == "（这里原来有 1 张图片，已省略）")
        #expect(turns[2].images.count == 3)
    }
}
