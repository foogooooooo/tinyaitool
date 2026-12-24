import Foundation

/// 收集联网搜索的来源：去重、清理标题、只留网页链接。
struct SourceCollector {
    private(set) var sources: [CitationSource] = []
    private var seen = Set<String>()

    /// 真的多了一条才返回 true
    mutating func add(url rawURL: String, title rawTitle: String?, domain: String? = nil) -> Bool {
        let url = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: url), let host = parts.host, !host.isEmpty,
              parts.scheme?.lowercased() == "https" || parts.scheme?.lowercased() == "http"
        else { return false }

        let title = Self.cleanTitle(rawTitle, domain: domain, host: host)
        guard seen.insert(Self.key(parts, title: title)).inserted else { return false }
        sources.append(CitationSource(title: title, url: url))
        return true
    }

    /// 同一个网页只算一条：忽略锚点、末尾斜杠、大小写和统计参数。
    /// Google 给的是一次性跳转链接，每次都不同，只能按标题认。
    private static func key(_ parts: URLComponents, title: String) -> String {
        let host = (parts.host ?? "").lowercased()
        if parts.path.contains("grounding-api-redirect") { return "title:" + title.lowercased() }
        let query = (parts.queryItems ?? [])
            .filter { !$0.name.lowercased().hasPrefix("utm_") }
            .map { "\($0.name)=\($0.value ?? "")" }
            .joined(separator: "&")
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        let bareHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return "\(bareHost)\(path)?\(query)"
    }

    static func cleanTitle(_ raw: String?, domain: String?, host: String) -> String {
        var title = decodeEntities(raw ?? "")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // 标题就是一串网址时，显示域名更好认
        if title.lowercased().hasPrefix("http"), let h = URLComponents(string: title)?.host { title = h }
        if title.isEmpty { title = domain?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        if title.isEmpty { title = host }
        if !title.contains(" "), title.lowercased().hasPrefix("www.") { title = String(title.dropFirst(4)) }
        return title.count > 80 ? title.prefix(79) + "…" : title
    }

    private static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        // &amp; 放最后，避免把 &amp;lt; 解两次
        let table = [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"),
                     ("&apos;", "'"), ("&nbsp;", " "), ("&amp;", "&")]
        return table.reduce(s) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .caseInsensitive) }
    }
}
