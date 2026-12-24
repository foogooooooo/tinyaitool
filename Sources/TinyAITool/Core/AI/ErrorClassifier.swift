import Foundation

/// 判断错误时需要知道的背景
struct AIErrorContext: Sendable {
    var provider: APIProvider
    var model: String = ""
    var host: String = ""
    var hasImages = false
    var webSearch = false
    /// 用本机的 Google 登录，而不是 Key
    var usesGoogleLogin = false

    var isLocal: Bool { LocalHost.contains(host) }
}

enum LocalHost {
    static func contains(_ host: String) -> Bool {
        ["localhost", "127.0.0.1", "::1", "0.0.0.0"].contains(host.lowercased())
    }
}

/// 服务端返回的错误，各家格式揉成一种
struct ServerErrorBody: Equatable {
    var code: String?
    var type: String?
    var message: String?
    /// Google 的额度编号，用来分清「每分钟」和「每天」
    var quotaIDs: [String] = []
    var retryDelay: Double?

    /// 不是错误就返回 nil
    init?(json: Any) {
        // Gemini 不走 SSE 时把错误包在数组里
        guard let object = (json as? [Any])?.first as? [String: Any] ?? json as? [String: Any] else { return nil }

        if let error = object["error"] as? [String: Any], !error.isEmpty {
            message = Self.string(error["message"]) ?? Self.string(error["msg"])
            code = Self.string(error["code"])
            type = Self.string(error["status"]) ?? Self.string(error["type"])
            for case let item as [String: Any] in (error["details"] as? [Any]) ?? [] {
                if let reason = item["reason"] as? String { type = [type, reason].compactMap(\.self).joined(separator: " ") }
                if let delay = item["retryDelay"] as? String, delay.hasSuffix("s") { retryDelay = Double(delay.dropLast()) }
                for case let violation as [String: Any] in (item["violations"] as? [Any]) ?? [] {
                    quotaIDs += [violation["quotaId"], violation["quotaMetric"]].compactMap { $0 as? String }
                }
            }
            return
        }
        if let text = object["error"] as? String, !text.isEmpty {
            message = Self.string(object["error_description"]) ?? Self.string(object["message"]) ?? text
            code = message == text ? nil : text
            return
        }
        // 有回答内容的就不是错误
        guard object["choices"] == nil, object["candidates"] == nil else { return nil }
        let topMessage = Self.string(object["message"]) ?? Self.string(object["msg"]) ?? Self.string(object["detail"])
        let topCode = Self.string(object["code"])
        if topCode == "0" || topCode == "200" { return nil }
        guard let topMessage, topCode != nil || object["object"] as? String == "error" || object["detail"] != nil || object.count <= 2
        else { return nil }
        message = topMessage
        code = topCode
        type = Self.string(object["type"])
    }

    /// `code` 有的是数字、有的是字符串
    var numericCode: Int? { code.flatMap(Int.init) }

    private static func string(_ value: Any?) -> String? {
        switch value {
        case let s as String: s.isEmpty ? nil : s
        case let n as NSNumber: n.stringValue
        default: nil
        }
    }
}

enum ErrorClassifier {
    // MARK: - 服务端错误

    /// HTTP 状态码不是 2xx
    static func http(status: Int, body: Data, headers: [AnyHashable: Any] = [:], context: AIErrorContext) -> AIError {
        let json = try? JSONSerialization.jsonObject(with: body)
        let parsed = json.flatMap(ServerErrorBody.init(json:))
        let text = parsed?.message ?? plainText(body)
        return classify(status: status, body: parsed, text: text, headerDelay: retryAfter(headers), context: context)
    }

    /// 200，但正文或者流里带着错误
    static func embedded(_ body: ServerErrorBody, context: AIErrorContext) -> AIError {
        let status = body.numericCode.flatMap { (400...599).contains($0) ? $0 : nil }
        return classify(status: status, body: body, text: body.message ?? "", headerDelay: nil, context: context)
    }

    private static func classify(
        status: Int?, body: ServerErrorBody?, text: String, headerDelay: Double?, context: AIErrorContext
    ) -> AIError {
        let labels = [body?.code, body?.type].compactMap(\.self).filter { $0 != status.map(String.init) }
        let detail = ([status.map { "HTTP \($0)" }] + labels.map(Optional.some) + [text.isEmpty ? nil : text])
            .compactMap(\.self).joined(separator: " · ")
        let delay = headerDelay ?? body?.retryDelay
        let kind = kind(status: status, body: body, labels: labels, text: text, context: context)
        return AIError(kind, detail: detail.isEmpty ? nil : String(detail.prefix(1200)), retryAfter: delay)
    }

    private static func kind(
        status: Int?, body: ServerErrorBody?, labels: [String], text: String, context: AIErrorContext
    ) -> AIError.Kind {
        let hay = (labels + [text]).joined(separator: " ").lowercased()
        func has(_ needles: String...) -> Bool { needles.contains { hay.contains($0) } }
        let code = body?.code ?? ""

        // 限流和额度最容易混：先看明确的欠费 / 用完，再看是不是按分钟限的
        if status == 402 || has("insufficient_quota", "insufficient balance", "insufficient credit", "balance is insufficient",
                                "exceeded_current_quota", "arrearage", "billing_hard_limit", "欠费", "余额不足", "额度不足")
            || code == "1113" || code == "30001" {
            return .quotaExhausted
        }
        if status == 429 || has("rate_limit", "rate limit", "too many requests", "resource_exhausted", "throttling") {
            let quota = body?.quotaIDs.joined(separator: " ").lowercased() ?? ""
            if quota.contains("perday") { return .quotaExhausted }
            if quota.contains("perminute") || body?.retryDelay != nil { return .rateLimited }
            if has("check your plan and billing", "daily limit", "per day", "quota exceeded for quota metric") { return .quotaExhausted }
            return .rateLimited
        }

        if has("data_inspection_failed", "content_filter", "content management policy", "content exists risk",
               "considered high risk", "inappropriate content", "content_policy", "prohibited_content", "敏感内容", "不安全或敏感")
            || code == "1301" {
            return .questionBlocked
        }
        if has("user location is not supported", "unsupported_country", "not available in your country", "region is not supported") {
            return .regionBlocked
        }
        if has("context_length_exceeded", "maximum context length", "context window", "context length",
               "maximum number of tokens", "too many tokens", "prompt is too long", "model token limit", "max_prompt_tokens",
               "range of input length", "reduce the length", "输入过长", "超长", "超出最大长度") {
            return .contextTooLong
        }
        if status == 413 || has("payload size exceeds", "request entity too large", "request too large", "image too large",
                                "image size exceed", "exceeds the maximum allowed size") {
            return .requestTooLarge
        }

        let is4xx = status.map { (400...499).contains($0) } ?? true
        if is4xx, status != 401 {
            if has("unable to process input image", "could not process image", "invalid image", "invalid_image", "image_parse_error") {
                return .imageRejected
            }
            if context.hasImages, has("image", " vision", "multimodal", "multi-modal", "图片", "图像") {
                return .imageUnsupported
            }
            if context.webSearch, has("google_search", "google search", "search grounding", "search as tool", "grounding is not supported") {
                return .webSearchUnsupported
            }
        }

        if has("api_key_invalid", "api key not valid", "invalid_api_key", "invalid api key", "incorrect api key", "api key expired",
               "reported as leaked", "authentication_error", "authentication fails", "unauthenticated", "身份验证失败", "令牌") {
            return context.usesGoogleLogin ? .googleLoginNeeded(VertexAuth.loginAgainText) : .badKey
        }
        if has("service_disabled", "has not been used in project", "it is disabled") { return .serviceDisabled }
        if has("model_not_found", "model not found", "model_not_exist", "model does not exist", "model not exist", "no such model",
               "模型不存在", "is not a valid model", "unknown model", "no endpoints found")
            || (has("model") && has("not found", "not_found", "does not exist", "not supported for generatecontent")) {
            return .modelNotFound(context.model)
        }

        switch status {
        case 401: return context.usesGoogleLogin ? .googleLoginNeeded(VertexAuth.loginAgainText) : .badKey
        case 403: return .noPermission
        case 404, 405: return .badAddress
        case 408: return .requestTimeout
        case 503, 529: return .busy
        case .some(300...399): return .badAddress
        case .some(500...599): return .serverError
        default: break
        }
        if has("overloaded", "unavailable", "server_busy", "server is busy", "high demand") { return .busy }
        if has("internal", "server_error", "server error", "upstream", "timeout") { return .serverError }
        return .rejected
    }

    // MARK: - 网络错误

    static func network(_ error: Error, receivedText: Bool, context: AIErrorContext) -> AIError {
        if let known = error as? AIError { return known }
        let ns = error as NSError
        // 只取系统的说明和代码；userInfo 里有完整地址，不带出来
        let detail = "\(ns.localizedDescription) (\(ns.domain) \(ns.code))"
        guard ns.domain == NSURLErrorDomain else { return AIError(.networkOther, detail: detail) }
        let kind: AIError.Kind = switch ns.code {
        case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff: .offline
        case NSURLErrorTimedOut: .requestTimeout
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: .dnsFailed(host: context.host)
        case NSURLErrorCannotConnectToHost: .cannotConnect(isLocal: context.isLocal)
        case NSURLErrorNetworkConnectionLost, NSURLErrorCancelled: .connectionLost(partial: receivedText)
        case NSURLErrorAppTransportSecurityRequiresSecureConnection: .insecureAddress
        case NSURLErrorBadURL, NSURLErrorUnsupportedURL: .badAddress
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid,
             NSURLErrorClientCertificateRejected, NSURLErrorClientCertificateRequired: .tlsFailed
        case NSURLErrorBadServerResponse, NSURLErrorCannotDecodeRawData, NSURLErrorCannotDecodeContentData,
             NSURLErrorCannotParseResponse: receivedText ? .connectionLost(partial: true) : .unreadableResponse
        default: .networkOther
        }
        return AIError(kind, detail: detail)
    }

    // MARK: - 小工具

    /// `Retry-After` 可能是秒数，也可能是一个日期
    static func retryAfter(_ headers: [AnyHashable: Any], now: Date = Date()) -> Double? {
        let value = headers.first { ($0.key as? String)?.lowercased() == "retry-after" }?.value
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespaces) else { return nil }
        if let seconds = Double(text) { return max(0, seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: text).map { max(0, $0.timeIntervalSince(now)) }
    }

    /// 不是 JSON 的错误页：去掉标签，只留开头
    static func plainText(_ data: Data) -> String {
        String(decoding: data.prefix(4096), as: UTF8.self)
            .replacing(#/(?is)<(script|style)\b.*?</\1>/#, with: " ")
            .replacing(#/<[^>]*>/#, with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .prefix(300).description
    }
}
