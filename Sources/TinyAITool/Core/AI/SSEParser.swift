import Foundation

struct SSEEvent: Equatable, Sendable {
    var name: String?
    var data: String
}

/// Server-Sent Events 解析。逐字节喂入，和网络分片怎么切无关。
///
/// 处理：LF / CRLF / CR 换行、注释行、`data:` 后有没有空格、一个事件多行 data、开头的 BOM。
/// 另外容忍两种不规范的服务端：事件之间不空行；最后一个事件后面没有空行就断开。
struct SSEParser {
    private var line: [UInt8] = []
    private var lastWasCR = false
    private var isFirstLine = true
    private var name: String?
    private var dataLines: [String] = []

    /// 喂一个字节；凑成一个完整事件时返回它
    mutating func feed(_ byte: UInt8) -> SSEEvent? {
        switch byte {
        case 0x0A:
            // CRLF 的第二个字节：这一行在 CR 时已经结束了
            if lastWasCR {
                lastWasCR = false
                return nil
            }
            return endLine()
        case 0x0D:
            lastWasCR = true
            return endLine()
        default:
            lastWasCR = false
            line.append(byte)
            return nil
        }
    }

    /// 连接结束时调用，交出还没派发的事件（最多两个）
    mutating func finish() -> [SSEEvent] {
        var events: [SSEEvent] = []
        if !line.isEmpty, let event = endLine() { events.append(event) }
        if let event = dispatch() { events.append(event) }
        return events
    }

    private mutating func endLine() -> SSEEvent? {
        var bytes = line[...]
        if isFirstLine {
            isFirstLine = false
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        }
        let isBlank = bytes.isEmpty
        let isComment = bytes.first == UInt8(ascii: ":")
        let colon = bytes.firstIndex(of: UInt8(ascii: ":")) ?? bytes.endIndex
        let field = String(decoding: bytes[..<colon], as: UTF8.self)
        var valueBytes = colon < bytes.endIndex ? bytes[(colon + 1)...] : []
        if valueBytes.first == UInt8(ascii: " ") { valueBytes = valueBytes.dropFirst() }
        let value = String(decoding: valueBytes, as: UTF8.self)
        line.removeAll(keepingCapacity: true)

        if isBlank { return dispatch() }
        if isComment { return nil }
        switch field {
        case "data":
            let previous = startsNewPayload(value) ? dispatch() : nil
            dataLines.append(value)
            return previous
        case "event":
            name = value
        default:
            break
        }
        return nil
    }

    /// 事件之间没空行的服务端：上一行以 `}` 收尾、这一行又以 `{` 开头，在同一段合法 JSON 里不可能出现，
    /// 所以一定是新事件。`[DONE]` 同理。
    private func startsNewPayload(_ value: String) -> Bool {
        guard let last = dataLines.last, last.hasSuffix("}") else { return false }
        return value.hasPrefix("{") || value == "[DONE]"
    }

    private mutating func dispatch() -> SSEEvent? {
        defer {
            name = nil
            dataLines.removeAll()
        }
        guard !dataLines.isEmpty else { return nil }
        return SSEEvent(name: name, data: dataLines.joined(separator: "\n"))
    }
}
