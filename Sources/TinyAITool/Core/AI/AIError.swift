import Foundation

/// 引擎内部的错误：是什么问题 + 服务端原文。交给界面前用 `failure` 换成人话。
struct AIError: Error, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        // 要去改设置的
        case missingKey, badKey, noPermission, serviceDisabled
        case missingModel, modelNotFound(String), missingProject
        case badAddress, insecureAddress
        case googleLoginNeeded(String)
        case imageUnsupported

        // 过一会儿再试的
        case rateLimited, quotaExhausted, busy, serverError
        case firstByteTimeout(seconds: Int), idleTimeout(seconds: Int), requestTimeout
        case offline, dnsFailed(host: String), cannotConnect(isLocal: Bool), connectionLost(partial: Bool)
        case tlsFailed, networkOther, regionBlocked, emptyAnswer, thinkingOnly, interrupted

        // 重试也没用的
        case contextTooLong, requestTooLarge, imageRejected, webSearchUnsupported
        case questionBlocked, answerBlocked, recitation, truncated
        case rejected, unreadableResponse, nothingToSend
    }

    var kind: Kind
    var detail: String?
    /// 服务端要求等多久（秒）
    var retryAfter: Double?

    init(_ kind: Kind, detail: String? = nil, retryAfter: Double? = nil) {
        self.kind = kind
        self.detail = detail
        self.retryAfter = retryAfter
    }

    /// 等一会儿自己就可能好，可以替用户自动重试
    var isTransient: Bool { kind == .rateLimited || kind == .busy }

    func redacting(_ secrets: [String]) -> AIError {
        var copy = self
        copy.detail = detail.map { SecretRedactor.redact($0, secrets: secrets) }
        return copy
    }

    var failure: ChatFailure {
        ChatFailure(message: message, detail: detail, recovery: recovery)
    }

    var recovery: ChatFailure.Recovery {
        switch kind {
        case .missingKey, .badKey, .noPermission, .serviceDisabled, .missingModel, .modelNotFound, .missingProject,
             .badAddress, .insecureAddress, .googleLoginNeeded, .imageUnsupported, .unreadableResponse:
            .openModelSettings
        case .rateLimited, .quotaExhausted, .busy, .serverError, .firstByteTimeout, .idleTimeout, .requestTimeout,
             .offline, .dnsFailed, .cannotConnect, .connectionLost, .tlsFailed, .networkOther, .regionBlocked,
             .emptyAnswer, .thinkingOnly, .interrupted:
            .retry
        case .contextTooLong, .requestTooLarge, .imageRejected, .webSearchUnsupported, .questionBlocked,
             .answerBlocked, .recitation, .truncated, .rejected, .nothingToSend:
            .none
        }
    }

    var message: String {
        switch kind {
        case .missingKey: "还没填 API Key。"
        case .badKey: "API Key 不对或者已经失效，请重新填写。"
        case .noPermission: "这个账号没有权限用当前模型。"
        case .serviceDisabled: "这个账号的项目还没开通 AI 接口，开通后再试。"
        case .missingModel: "还没选模型。"
        case .modelNotFound(let name): name.isEmpty ? "找不到这个模型，请检查模型名。" : "找不到模型「\(name)」，请检查模型名。"
        case .missingProject: "还没填 Google Cloud 项目 ID。"
        case .badAddress: "接口地址不对，请检查有没有写错。多数服务的地址以 /v1 结尾。"
        case .insecureAddress: "接口地址以 http 开头，系统不允许这样连接，请换成 https 开头的地址。"
        case .googleLoginNeeded(let text): text
        case .imageUnsupported: "这个模型看不了图片，请换一个支持图片的模型。"

        case .rateLimited:
            if let retryAfter, retryAfter > 8 {
                "提问太频繁，被服务商限制了，约 \(Self.waitText(retryAfter))后再试。"
            } else {
                "提问太频繁，被服务商限制了，过一会儿再试。"
            }
        case .quotaExhausted: "账号的额度用完了，充值或者等额度恢复后再试。"
        case .busy: "模型现在太忙，过一会儿再试。"
        case .serverError: "服务商那边出了问题，过一会儿再试。"
        case .firstByteTimeout(let s): "等了 \(s) 秒还没有回应，可能是网络慢或者模型太忙。"
        case .idleTimeout(let s): "回答写到一半停住了，已经 \(s) 秒没有新内容。"
        case .requestTimeout: "等了很久没有回应，可能是网络慢或者模型太忙。"
        case .offline: "现在没有网络，连上网后再试。"
        case .dnsFailed(let host): host.isEmpty ? "找不到服务器，请检查网络。" : "找不到服务器 \(host)，请检查网络；地址是自己填的话，看看有没有写错。"
        case .cannotConnect(let isLocal): isLocal ? "连不上本机的模型服务，请确认它已经启动。" : "连不上服务器，请检查网络或者代理。"
        case .connectionLost(let partial): partial ? "网络断开了，回答没有收完。" : "网络断开了，没有收到回答。"
        case .tlsFailed: "没能和服务器建立安全连接，请检查代理和系统时间。"
        case .networkOther: "网络出了问题，请重试。"
        case .regionBlocked: "所在地区用不了这个服务，请检查代理后重试。"
        case .emptyAnswer: "模型这次什么都没回答，请再试一次。"
        case .thinkingOnly: "模型只想了想，没有写出回答，请再试一次。"
        case .interrupted: "模型中途出了问题，没有写完，请再试一次。"

        case .contextTooLong: "内容太长，超过了这个模型能读的长度。开一个新对话，或者删掉一些内容再试。"
        case .requestTooLarge: "图片或者内容太大，服务商不收。减少一些再试。"
        case .imageRejected: "服务商处理不了这张图片，换一张再试。"
        case .webSearchUnsupported: "这个模型不能联网，关掉联网开关再试。"
        case .questionBlocked: "这次提问被服务商的安全规则拦下了，换个说法再试。"
        case .answerBlocked: "回答碰到了服务商的安全规则，被中断了。"
        case .recitation: "回答和已有的公开内容太像，被服务商中断了，换个问法再试。"
        case .truncated: "回答太长，到了模型的长度上限，没有写完。"
        case .rejected: "服务商没有接受这次请求，原因见详情。"
        case .unreadableResponse: "服务器返回的内容看不懂，可能是接口地址不对。"
        case .nothingToSend: "没有可以发送的内容。"
        }
    }

    private static func waitText(_ seconds: Double) -> String {
        if seconds < 90 { return "\(Int(seconds.rounded(.up))) 秒" }
        if seconds < 5400 { return "\(Int((seconds / 60).rounded(.up))) 分钟" }
        return "\(Int((seconds / 3600).rounded(.up))) 小时"
    }
}

/// 把密钥从要展示的文字里抹掉
enum SecretRedactor {
    private static let mask = "••••"

    /// 常见密钥的样子。服务端回显时可能只剩头尾、中间是星号，也一起抹掉。
    nonisolated(unsafe) private static let patterns: [Regex<Substring>] = [
        #/AIza[0-9A-Za-z_\-*]{8,}/#,
        #/ya29\.[0-9A-Za-z_\-.*]{8,}/#,
        #/\b(?:sk|pk|rk|ak|gsk|xai)-[0-9A-Za-z_\-*]{6,}/#,
        #/\beyJ[0-9A-Za-z_\-]{8,}\.[0-9A-Za-z_\-.]{8,}/#,
        #/[0-9A-Za-z_\-]*\*{3,}[0-9A-Za-z_\-*]*/#
    ]

    static func redact(_ text: String, secrets: [String]) -> String {
        var out = text
        for secret in secrets where secret.count >= 6 {
            out = out.replacingOccurrences(of: secret, with: mask)
            // 地址里的密钥可能被转义过
            if let encoded = secret.addingPercentEncoding(withAllowedCharacters: .alphanumerics), encoded != secret {
                out = out.replacingOccurrences(of: encoded, with: mask)
            }
        }
        for pattern in patterns { out = out.replacing(pattern, with: mask) }
        out = out.replacing(#/(?i)\b(bearer\s+)[0-9A-Za-z_\-.=+/]{8,}/#) { "\($0.output.1)\(mask)" }
        out = out.replacing(#/(?i)([?&](?:key|api_key|apikey|access_token|token)=)[^&\s"']+/#) { "\($0.output.1)\(mask)" }
        return out
    }
}
