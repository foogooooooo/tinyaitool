import Foundation
import Testing
@testable import TinyAITool

@Suite struct SSEParserTests {
    private func parse(_ bytes: some Sequence<UInt8>) -> [SSEEvent] {
        var parser = SSEParser()
        var events: [SSEEvent] = []
        for byte in bytes { if let e = parser.feed(byte) { events.append(e) } }
        return events + parser.finish()
    }
    private func parse(_ text: String) -> [SSEEvent] { parse(Array(text.utf8)) }

    @Test func spaceAfterColonIsOptionalAndOnlyOneIsRemoved() {
        #expect(parse("data:a\n\ndata: b\n\ndata:  c\n\n").map(\.data) == ["a", "b", " c"])
    }

    @Test(arguments: ["\n", "\r\n", "\r"]) func anyLineEnding(eol: String) {
        let text = ["event: note", "data: 一", "data: 二", "", ": 注释", "data: 三", "", ""].joined(separator: eol)
        #expect(parse(text) == [SSEEvent(name: "note", data: "一\n二"), SSEEvent(name: nil, data: "三")])
    }

    @Test func commentsUnknownFieldsAndBlankLinesProduceNothing() {
        #expect(parse(": ping\n\n\n\nid: 3\nretry: 100\n\nevent: x\n\n").isEmpty)
        #expect(parse("data\n\n") == [SSEEvent(name: nil, data: "")])
    }

    @Test func bomAndMissingFinalNewline() {
        #expect(parse([0xEF, 0xBB, 0xBF] + Array("data: a".utf8)).map(\.data) == ["a"])
        #expect(parse("data: a\n").map(\.data) == ["a"])
    }

    @Test func eventsWithoutBlankLinesAreSeparatedImmediately() {
        var parser = SSEParser()
        var live: [String] = []
        for byte in Array("data: {\"a\":1}\ndata: {\"a\":2}\ndata: [DONE]\n".utf8) {
            if let e = parser.feed(byte) { live.append(e.data) }
        }
        #expect(live == ["{\"a\":1}", "{\"a\":2}"])
        #expect(parser.finish().map(\.data) == ["[DONE]"])
    }

    @Test func prettyPrintedJSONOverSeveralDataLinesStaysTogether() {
        let events = parse("data: {\ndata: \"a\": {\ndata: \"b\": 1}\ndata: }\n\n")
        #expect(events.map(\.data) == ["{\n\"a\": {\n\"b\": 1}\n}"])
    }
}

@Suite struct ThinkTagFilterTests {
    /// 按给定长度切开喂进去
    private func run(_ text: String, chunk: Int) -> String {
        var filter = ThinkTagFilter()
        var out = ""
        var rest = Substring(text)
        while !rest.isEmpty {
            out += filter.feed(String(rest.prefix(chunk)))
            rest = rest.dropFirst(chunk)
        }
        return out + filter.finish()
    }

    @Test(arguments: 1...30) func strippedNoMatterHowItIsSplit(chunk: Int) {
        #expect(run("<think>先想想 <b> </thin 还没完</think>\n\n答案 a<b", chunk: chunk) == "答案 a<b")
        #expect(run("\n <THINK>x</Think>答案", chunk: chunk) == "答案")
        #expect(run("<think>\n\n</think>\n\n<thinking>y</thinking> 答案", chunk: chunk) == "答案")
        #expect(run("<thin 不是标签", chunk: chunk) == "<thin 不是标签")
        #expect(run("  缩进保留 <think>正文里的标签</think>", chunk: chunk) == "  缩进保留 <think>正文里的标签</think>")
    }

    @Test func undecidedTextIsHeldButNeverLost() {
        var filter = ThinkTagFilter()
        #expect(filter.feed("<th") == "")
        #expect(filter.finish() == "<th")
        #expect(run("<think>一直没说完", chunk: 3) == "")
    }
}

@Suite struct AnswerAssemblerTests {
    private struct Result {
        var text = ""
        var sources: [CitationSource] = []
        var error: AIError?
    }

    private func run(_ body: String, _ format: StreamFormat = .openAI, images: Bool = false) -> Result {
        var assembler = AnswerAssembler(format: format, context: AIErrorContext(provider: .openai, model: "m-1", host: "h", hasImages: images))
        var result = Result()
        func take(_ events: [StreamEvent]) {
            for event in events {
                switch event {
                case .delta(let s): result.text += s
                case .sources(let list): result.sources = list
                }
            }
        }
        do {
            take(try assembler.feed(Data(body.utf8)))
            take(try assembler.end())
            try assembler.checkComplete()
        } catch {
            result.error = error as? AIError
        }
        return result
    }

    @Test func openAIStream() {
        let r = run(": keep-alive\n\n" + Sample.openAI("") + Sample.openAI("你") + Sample.openAI("好") + Sample.openAI("", finish: "stop")
            + "data: {\"choices\":[],\"usage\":{\"total_tokens\":3}}\n\ndata: [DONE]\n\n" + Sample.openAI("后面的不要"))
        #expect(r.text == "你好" && r.error == nil)
    }

    @Test func reasoningIsNotShown() {
        let r = run(#"data: {"choices":[{"delta":{"reasoning_content":"想","content":null}}]}"# + "\n\n" + Sample.openAI("<think>再想</think>答", finish: "stop"))
        #expect(r.text == "答" && r.error == nil)
        #expect(run(#"data: {"choices":[{"delta":{"reasoning_content":"想"},"finish_reason":"stop"}]}"# + "\n\n").error?.kind == .thinkingOnly)
        #expect(run(Sample.openAI("<think>只想</think>", finish: "stop")).error?.kind == .thinkingOnly)
        #expect(run(Sample.openAI("", finish: "stop")).error?.kind == .emptyAnswer)
    }

    @Test func contentPartsAndPlainJSONAnswer() {
        let parts = #"data: {"choices":[{"delta":{"content":[{"type":"thinking","thinking":"x"},{"type":"text","text":"答"}]},"finish_reason":"stop"}]}"#
        #expect(run(parts).text == "答")
        let whole = run(#"{"choices":[{"message":{"role":"assistant","content":"整段"},"finish_reason":"stop"}]}"#)
        #expect(whole.text == "整段" && whole.error == nil)
    }

    @Test func geminiSkipsThoughtsAndCollectsSources() {
        let grounding: (String, String) -> [String: Any] = { uri, title in
            ["groundingMetadata": ["groundingChunks": [["web": ["uri": uri, "title": title]]]]]
        }
        let r = run(
            Sample.gemini("内心戏", thought: true)
                + Sample.gemini("答", extra: grounding("https://a.com/x/?utm_source=g#top", "  A &amp; B\n 官网 "))
                + Sample.gemini("案", extra: grounding("https://www.A.com/x", "重复"))
                + Sample.gemini(nil, finish: "STOP", extra: grounding("https://vertexaisearch.cloud.google.com/grounding-api-redirect/AAA", "apple.com"))
                + Sample.gemini(nil, extra: grounding("https://vertexaisearch.cloud.google.com/grounding-api-redirect/BBB", "apple.com"))
                + Sample.gemini(nil, extra: grounding("javascript:alert(1)", "坏链接")),
            .gemini)
        #expect(r.text == "答案" && r.error == nil)
        #expect(r.sources == [
            CitationSource(title: "A & B 官网", url: "https://a.com/x/?utm_source=g#top"),
            CitationSource(title: "apple.com", url: "https://vertexaisearch.cloud.google.com/grounding-api-redirect/AAA")
        ])
    }

    @Test func sourceTitleFallbacks() {
        #expect(SourceCollector.cleanTitle(nil, domain: "swift.org", host: "h.com") == "swift.org")
        #expect(SourceCollector.cleanTitle(" ", domain: nil, host: "www.h.com") == "h.com")
        #expect(SourceCollector.cleanTitle("https://docs.swift.org/a/b", domain: nil, host: "h") == "docs.swift.org")
        #expect(SourceCollector.cleanTitle(String(repeating: "长", count: 200), domain: nil, host: "h").count == 80)
    }

    @Test func blockedByGemini() {
        let blocked = run(#"data: {"promptFeedback":{"blockReason":"PROHIBITED_CONTENT"}}"# + "\n\n", .gemini)
        #expect(blocked.error == AIError(.questionBlocked, detail: "PROHIBITED_CONTENT"))
        let safety = run(Sample.gemini("写了一点", finish: "SAFETY"), .gemini)
        #expect(safety.text == "写了一点")
        #expect(safety.error == AIError(.answerBlocked, detail: "SAFETY"))
        #expect(run(Sample.gemini(nil, finish: "RECITATION"), .gemini).error?.kind == .recitation)
        #expect(run(Sample.gemini("半", finish: "MAX_TOKENS"), .gemini).error?.kind == .truncated)
        #expect(run(Sample.gemini(nil, finish: "MALFORMED_FUNCTION_CALL"), .gemini).error?.kind == .interrupted)
        for kind in [AIError.Kind.questionBlocked, .answerBlocked, .recitation] {
            #expect(AIError(kind).message.contains("服务商"))
            #expect(AIError(kind).recovery == .none)
        }
    }

    @Test func errorsHiddenBehind200() {
        #expect(run("data: {\"error\":{\"message\":\"Overloaded\",\"code\":503}}\n\n").error?.kind == .busy)
        #expect(run("event: error\ndata: {\"reason\":\"boom\"}\n\n").error?.kind == .interrupted)
        #expect(run(#"{"error":{"message":"Incorrect API key provided","code":"invalid_api_key"}}"#).error?.kind == .badKey)
        #expect(run(#"{"code":20012,"message":"Model does not exist. Please check it carefully.","data":null}"#).error?.kind == .modelNotFound("m-1"))
        #expect(run(#"[{"error":{"code":429,"status":"RESOURCE_EXHAUSTED","message":"slow"}}]"#, .gemini).error?.kind == .rateLimited)
        #expect(run("<!DOCTYPE html><html><head><title>首页</title><style>a{}</style></head></html>").error == AIError(.badAddress, detail: "首页"))
        #expect(run("{ 坏的 json").error?.kind == .unreadableResponse)
        #expect(run("data: 看不懂\n\n").error == AIError(.unreadableResponse, detail: "看不懂"))
        #expect(run("").error?.kind == .emptyAnswer)
    }

    @Test func textBeforeATrailingErrorIsKept() {
        let r = run("data: {\"choices\":[{\"delta\":{\"content\":\"半截\"}}]}\ndata: {\"error\":{\"code\":500,\"message\":\"x\"}}")
        #expect(r.text == "半截")
        #expect(r.error?.kind == .serverError)
    }

    @Test func cutOffMidEvent() {
        let half = String(Sample.openAI("第二段").dropLast(12))
        let r = run(Sample.openAI("第一段") + half)
        #expect(r.text == "第一段")
        #expect(r.error?.kind == .connectionLost(partial: true))
    }

    /// 同一份数据按各种大小切开、换行换成 CRLF，结果都一样
    @Test func multibyteAcrossChunksDoesNotMatter() throws {
        let body = (Sample.openAI("中文🙂") + Sample.openAI("结束", finish: "stop")).replacingOccurrences(of: "\n", with: "\r\n")
        for size in [1, 2, 3, 7, 64] {
            var assembler = AnswerAssembler(format: .openAI, context: AIErrorContext(provider: .openai))
            var text = ""
            var rest = Data(body.utf8)[...]
            while !rest.isEmpty {
                for case .delta(let s) in try assembler.feed(Data(rest.prefix(size))) { text += s }
                rest = rest.dropFirst(size)
            }
            #expect(text == "中文🙂结束")
        }
    }
}
