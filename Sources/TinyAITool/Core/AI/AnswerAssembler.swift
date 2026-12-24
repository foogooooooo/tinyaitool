import Foundation

enum StreamFormat: Sendable {
    case gemini, openAI
}

/// 服务端说的「为什么停下来」
enum FinishReason: Equatable, Sendable {
    case stop, length
    case questionBlocked(String), answerBlocked(String), recitation(String)
    /// 模型或服务端自己出了岔子
    case failed(String)
}

/// 一段流式数据里和我们有关的部分
struct DecodedChunk {
    var text = ""
    var hasReasoning = false
    var finish: FinishReason?
    var sources: [(url: String, title: String?, domain: String?)] = []

    init(_ object: [String: Any], format: StreamFormat) {
        switch format {
        case .gemini: readGemini(object)
        case .openAI: readOpenAI(object)
        }
    }

    private mutating func readGemini(_ object: [String: Any]) {
        if let reason = (object["promptFeedback"] as? [String: Any])?["blockReason"] as? String {
            finish = .questionBlocked(reason)
        }
        guard let candidate = (object["candidates"] as? [[String: Any]])?.first else { return }
        for part in ((candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]]) ?? [] {
            if part["thought"] as? Bool == true {
                hasReasoning = true
            } else {
                text += part["text"] as? String ?? ""
            }
        }
        for chunk in ((candidate["groundingMetadata"] as? [String: Any])?["groundingChunks"] as? [[String: Any]]) ?? [] {
            guard let web = chunk["web"] as? [String: Any], let uri = web["uri"] as? String else { continue }
            sources.append((uri, web["title"] as? String, web["domain"] as? String))
        }
        if let reason = candidate["finishReason"] as? String {
            finish = switch reason {
            case "FINISH_REASON_UNSPECIFIED", "": nil
            case "STOP": .stop
            case "MAX_TOKENS": .length
            case "RECITATION", "IMAGE_RECITATION": .recitation(reason)
            case "SAFETY", "BLOCKLIST", "PROHIBITED_CONTENT", "SPII", "LANGUAGE", "MODEL_ARMOR",
                 "IMAGE_SAFETY", "IMAGE_PROHIBITED_CONTENT": .answerBlocked(reason)
            default: .failed(reason)
            }
        }
    }

    private mutating func readOpenAI(_ object: [String: Any]) {
        guard let choice = (object["choices"] as? [[String: Any]])?.first else { return }
        // 流式是 delta；有的服务端不理会 stream，直接给完整的 message
        let delta = choice["delta"] as? [String: Any] ?? choice["message"] as? [String: Any] ?? [:]
        switch delta["content"] {
        case let content as String:
            text = content
        case let parts as [[String: Any]]:
            for part in parts {
                if part["type"] as? String == "text" { text += part["text"] as? String ?? "" } else { hasReasoning = true }
            }
        default:
            break
        }
        for key in ["reasoning_content", "reasoning"] where (delta[key] as? String)?.isEmpty == false { hasReasoning = true }
        if let reason = choice["finish_reason"] as? String, !reason.isEmpty {
            finish = switch reason {
            case "length", "max_tokens": .length
            case "content_filter", "sensitive": .answerBlocked(reason)
            case "error", "network_error", "insufficient_system_resource", "abort": .failed(reason)
            // 各家自己加的说法很多，没见过的当作正常结束，不要平白报错
            default: .stop
            }
        }
    }
}

/// 把响应正文的字节流拼成回答。纯逻辑，不碰网络。
///
/// 正文可能是 SSE，也可能是一整个 JSON（报错，或者服务端不支持流式），还可能是网页（地址填错了）。
struct AnswerAssembler {
    private enum Mode {
        case undetermined, sse, json, html
    }

    private let format: StreamFormat
    private let context: AIErrorContext
    private var mode = Mode.undetermined
    private var parser = SSEParser()
    private var raw = Data()
    private var thinkFilter = ThinkTagFilter()
    private var collector = SourceCollector()
    private var sawReasoning = false
    /// 看不懂的数据，留一段用来说明问题
    private var unreadable: String?
    /// 收尾时才发现的错误。先把前面的文字交出去，再由 `checkComplete()` 抛出
    private var lateError: Error?

    /// 已经给出过看得见的文字
    private(set) var hasText = false
    private(set) var finish: FinishReason?
    /// 服务端明确说结束了，后面不用再读
    private(set) var isDone = false

    init(format: StreamFormat, context: AIErrorContext) {
        self.format = format
        self.context = context
    }

    mutating func feed(_ byte: UInt8) throws -> [StreamEvent] {
        switch mode {
        case .undetermined:
            // BOM 和空白看不出是什么，先跳过
            if [0xEF, 0xBB, 0xBF, 0x20, 0x09, 0x0A, 0x0D].contains(byte) { return [] }
            mode = switch byte {
            case UInt8(ascii: "{"), UInt8(ascii: "["): .json
            case UInt8(ascii: "<"): .html
            default: .sse
            }
            return try feed(byte)
        case .sse:
            guard let event = parser.feed(byte) else { return [] }
            return try handle(event)
        case .json, .html:
            if raw.count < 8_000_000 { raw.append(byte) }
            return []
        }
    }

    mutating func feed(_ data: Data) throws -> [StreamEvent] {
        var events: [StreamEvent] = []
        for byte in data where !isDone { events += try feed(byte) }
        return events
    }

    /// 正文读完了，交出还攒着的内容。之后要再调 `checkComplete()`。
    mutating func end() throws -> [StreamEvent] {
        var events: [StreamEvent] = []
        switch mode {
        case .undetermined:
            break
        case .sse:
            do {
                for event in parser.finish() where !isDone { events += try handle(event) }
            } catch {
                lateError = error
            }
        case .html:
            throw AIError(.badAddress, detail: ErrorClassifier.plainText(raw))
        case .json:
            guard let json = try? JSONSerialization.jsonObject(with: raw) else {
                throw AIError(.unreadableResponse, detail: ErrorClassifier.plainText(raw))
            }
            for object in json as? [Any] ?? [json] { events += try handle(object, eventName: nil) }
        }
        events += show(thinkFilter.finish())
        return events
    }

    /// 回答是不是完整地收到了；不完整就抛出原因
    func checkComplete() throws {
        if let lateError { throw lateError }
        switch finish {
        case .questionBlocked(let reason): throw AIError(.questionBlocked, detail: reason)
        case .answerBlocked(let reason): throw AIError(.answerBlocked, detail: reason)
        case .recitation(let reason): throw AIError(.recitation, detail: reason)
        case .length where hasText: throw AIError(.truncated)
        case .failed(let reason): throw AIError(.interrupted, detail: reason)
        case .stop, .length, nil: break
        }
        if finish == nil, !isDone, mode == .sse {
            if !hasText, let unreadable { throw AIError(.unreadableResponse, detail: unreadable) }
            throw AIError(.connectionLost(partial: hasText))
        }
        guard hasText else {
            throw AIError(sawReasoning || thinkFilter.sawThinking ? .thinkingOnly : .emptyAnswer)
        }
    }

    // MARK: - 逐个事件

    private mutating func handle(_ event: SSEEvent) throws -> [StreamEvent] {
        let payload = event.data.trimmingCharacters(in: .whitespacesAndNewlines)
        if payload.isEmpty { return [] }
        if payload == "[DONE]" {
            isDone = true
            return []
        }
        if let json = Self.parse(payload) { return try handle(json, eventName: event.name) }
        // 几段 JSON 挤在一个事件里
        var events: [StreamEvent] = []
        for line in payload.split(separator: "\n") {
            if line == "[DONE]" {
                isDone = true
            } else if let json = Self.parse(String(line)) {
                events += try handle(json, eventName: event.name)
            } else {
                unreadable = String(payload.prefix(300))
            }
        }
        return events
    }

    private mutating func handle(_ json: Any, eventName: String?) throws -> [StreamEvent] {
        if let error = ServerErrorBody(json: json) { throw ErrorClassifier.embedded(error, context: context) }
        guard let object = json as? [String: Any] else { return [] }
        if eventName == "error" {
            throw AIError(.interrupted, detail: String(describing: object["message"] ?? object).prefix(300).description)
        }

        let chunk = DecodedChunk(object, format: format)
        sawReasoning = sawReasoning || chunk.hasReasoning
        if let reason = chunk.finish { finish = reason }
        var events = chunk.text.isEmpty ? [] : show(thinkFilter.feed(chunk.text))
        var added = false
        for source in chunk.sources where collector.add(url: source.url, title: source.title, domain: source.domain) { added = true }
        if added { events.append(.sources(collector.sources)) }
        return events
    }

    private mutating func show(_ text: String) -> [StreamEvent] {
        guard !text.isEmpty else { return [] }
        if !hasText { hasText = !text.allSatisfy(\.isWhitespace) }
        return [.delta(text)]
    }

    private static func parse(_ text: String) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8))
    }
}
