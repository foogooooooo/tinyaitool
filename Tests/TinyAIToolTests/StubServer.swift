import Foundation
import Synchronization
import Testing
@testable import TinyAITool

/// 用 URLProtocol 假装的服务端。每个测试一台，互不影响；没有登记的请求一律报错，绝不会真的联网。
final class StubServer: Sendable {
    enum Step: Sendable {
        case status(Int, [String: String] = [:])
        case send(String)
        case bytes(Data)
        case fail(URLError.Code)
        case finish
        /// 不再动，等客户端自己断开
        case hang
    }

    struct Received: Sendable {
        var url: URL
        var method: String
        var headers: [String: String]
        var body: Data

        var json: [String: Any] { (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:] }
        func header(_ name: String) -> String? { headers.first { $0.key.lowercased() == name.lowercased() }?.value }
    }

    typealias Handler = @Sendable (_ request: Received, _ index: Int) -> [Step]

    private struct State {
        var requests: [Received] = []
        var aborted = 0
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let id = UUID().uuidString
    private let handler: Handler
    private let state = Mutex(State())

    init(_ handler: @escaping Handler) {
        self.handler = handler
        StubProtocol.servers.withLock { $0[id] = self }
    }

    var requests: [Received] { state.withLock(\.requests) }

    /// 客户端在服务端没说完时断开了几次
    var abortedCount: Int { state.withLock(\.aborted) }

    /// 等到客户端主动断开
    func waitForAbort() async {
        await withCheckedContinuation { continuation in
            let already = state.withLock { state in
                if state.aborted > 0 { return true }
                state.waiters.append(continuation)
                return false
            }
            if already { continuation.resume() }
        }
    }

    func session() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubProtocol.self]
        cfg.httpAdditionalHeaders = [StubProtocol.header: id]
        return URLSession(configuration: cfg)
    }

    /// 默认没有本机 Google 登录，绝不读真实的凭证文件
    func client(limits: StreamWatchdog.Limits = .init(), delays: Delays = Delays(), auth: VertexAuth? = nil) -> AIClient {
        var tuning = AIClient.Tuning()
        tuning.limits = limits
        tuning.sleep = { delays.add($0) }
        tuning.jitter = { 0 }
        return AIClient(session: session(), auth: auth ?? loginAuth(adc: URL(fileURLWithPath: "/nonexistent/adc.json")), tuning: tuning)
    }

    func loginAuth(adc: URL) -> VertexAuth {
        VertexAuth(session: session(), adcFile: adc, home: URL(fileURLWithPath: "/nonexistent"))
    }

    fileprivate func receive(_ request: Received) -> [Step] {
        let index = state.withLock { state in
            state.requests.append(request)
            return state.requests.count - 1
        }
        return handler(request, index)
    }

    fileprivate func noteAbort() {
        let waiters = state.withLock { state in
            state.aborted += 1
            defer { state.waiters = [] }
            return state.waiters
        }
        waiters.forEach { $0.resume() }
    }
}

/// 记下重试之间「等了多久」，测试里不真的等
final class Delays: Sendable {
    private let list = Mutex<[Double]>([])
    func add(_ d: Duration) { list.withLock { $0.append(d / .seconds(1)) } }
    var seconds: [Double] { list.withLock(\.self) }
}

final class StubProtocol: URLProtocol, @unchecked Sendable {
    static let header = "X-Stub-Server"
    static let servers = Mutex<[String: StubServer]>([:])

    private let ended = Mutex(false)
    private var server: StubServer?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let id = request.value(forHTTPHeaderField: Self.header) ?? ""
        guard let server = Self.servers.withLock({ $0[id] }), let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        self.server = server
        let steps = server.receive(.init(url: url, method: request.httpMethod ?? "", headers: request.allHTTPHeaderFields ?? [:],
                                         body: Self.body(of: request)))
        var responded = false
        func respond(_ status: Int = 200, _ headers: [String: String] = [:]) {
            guard !responded else { return }
            responded = true
            // 没写类型时系统会攒够 512 字节猜类型，数据就不是马上到了
            let fields = ["Content-Type": "text/event-stream"].merging(headers) { $1 }
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        for step in steps {
            switch step {
            case .status(let code, let headers):
                respond(code, headers)
            case .send(let text):
                respond()
                client?.urlProtocol(self, didLoad: Data(text.utf8))
            case .bytes(let data):
                respond()
                client?.urlProtocol(self, didLoad: data)
            case .fail(let code):
                end()
                client?.urlProtocol(self, didFailWithError: URLError(code))
                return
            case .finish:
                break
            case .hang:
                return
            }
        }
        respond()
        end()
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        if !ended.withLock(\.self) { server?.noteAbort() }
    }

    private func end() { ended.withLock { $0 = true } }

    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let n = stream.read(&buffer, maxLength: buffer.count)
            guard n > 0 else { return data }
            data.append(contentsOf: buffer[..<n])
        }
    }
}

// MARK: - 常用数据

enum Sample {
    static func profile(_ provider: APIProvider, key: String = "test-key-123456", model: String = "m-1", base: String? = nil) -> APIProfile {
        let defaultBase = switch provider {
        case .gemini: "https://gemini.test/v1beta"
        case .openai: "https://openai.test/v1"
        case .vertex: ""
        }
        return APIProfile(id: "p", name: "测试", provider: provider, baseURL: base ?? defaultBase, apiKey: key, model: model,
                          enableWebSearchByDefault: false)
    }

    static func request(_ profile: APIProfile, _ messages: [ChatMessage] = [ChatMessage(role: .user, text: "你好")],
                        webSearch: Bool = false) -> ChatRequest {
        ChatRequest(profile: profile, systemPrompt: "你是助手", messages: messages, webSearch: webSearch)
    }

    static func image(_ id: String, bytes: Int = 8) -> ImageAttachment {
        ImageAttachment(id: id, data: Data(repeating: 7, count: bytes), mimeType: "image/png", pixelWidth: 4, pixelHeight: 3, source: "截图")
    }

    static func openAI(_ text: String, finish: String? = nil) -> String {
        let choice: [String: Any] = ["delta": ["content": text], "finish_reason": finish as Any? ?? NSNull()]
        return "data: " + json(["choices": [choice]]) + "\n\n"
    }

    static func gemini(_ text: String?, finish: String? = nil, thought: Bool = false, extra: [String: Any] = [:]) -> String {
        var candidate = extra
        if let text { candidate["content"] = ["role": "model", "parts": [["text": text, "thought": thought] as [String: Any]]] }
        if let finish { candidate["finishReason"] = finish }
        return "data: " + json(["candidates": [candidate]]) + "\r\n\r\n"
    }

    static func json(_ object: Any) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
    }

    static func tempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tinyai-test-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

struct Outcome: Sendable {
    var text = ""
    var deltas: [String] = []
    var sources: [CitationSource] = []
    var failure: ChatFailure?
    var otherError: String?
}

extension AIClient {
    /// 收完一次回答
    func collect(_ request: ChatRequest) async -> Outcome {
        var out = Outcome()
        do {
            for try await event in stream(request) {
                switch event {
                case .delta(let s):
                    out.text += s
                    out.deltas.append(s)
                case .sources(let list):
                    out.sources = list
                }
            }
        } catch let failure as ChatFailure {
            out.failure = failure
        } catch {
            out.otherError = String(describing: error)
        }
        return out
    }
}
