import Foundation
import Synchronization

/// 用本机的 Google Cloud 登录（ADC）换访问令牌。令牌只放在内存里。
final class VertexAuth: Sendable {
    static let shared = VertexAuth()

    static let loginAgainText = "本机的 Google Cloud 登录已经失效。请在终端运行 gcloud auth application-default login 重新登录。"

    private struct State {
        var token: String?
        var expiresAt = Date.distantPast
        /// 正在进行的刷新。同时来的请求都等这一个。
        var refresh: (id: UUID, task: Task<String, Error>)?
    }

    private let state = Mutex(State())
    private let session: URLSession
    private let customADCFile: URL?
    private let home: URL

    /// 参数只给测试用
    init(session: URLSession = VertexAuth.makeSession(), adcFile: URL? = nil,
         home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.session = session
        self.customADCFile = adcFile
        self.home = home
    }

    static func makeSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 30
        return URLSession(configuration: cfg)
    }

    // MARK: - 令牌

    /// - Parameter rejected: 刚被服务端拒绝的令牌。缓存里还是它才真的刷新；别的请求已经换过新的就直接用新的。
    func accessToken(rejected: String? = nil) async throws -> String {
        enum Step {
            case ready(String)
            case wait(Task<String, Error>)
        }
        let step: Step = state.withLock { state in
            if let token = state.token, token != rejected, state.expiresAt.timeIntervalSinceNow > 300 { return .ready(token) }
            if let running = state.refresh { return .wait(running.task) }
            let id = UUID()
            let task = Task { [self] in
                do {
                    let fresh = try await fetchToken()
                    finishRefresh(id, token: fresh)
                    return fresh.value
                } catch {
                    finishRefresh(id, token: nil)
                    throw error
                }
            }
            state.refresh = (id, task)
            return .wait(task)
        }
        switch step {
        case .ready(let token): return token
        case .wait(let task): return try await Self.wait(for: task)
        }
    }

    func getAccessToken(forceRefresh: Bool = false) async throws -> String {
        try await accessToken(rejected: forceRefresh ? state.withLock(\.token) : nil)
    }

    func invalidateCache() {
        state.withLock {
            $0.token = nil
            $0.expiresAt = .distantPast
        }
    }

    private func finishRefresh(_ id: UUID, token: FreshToken?) {
        state.withLock { state in
            if state.refresh?.id == id { state.refresh = nil }
            if let token {
                state.token = token.value
                state.expiresAt = token.expiresAt
            }
        }
    }

    /// 等别人的刷新结果。自己被取消时马上返回，但不打断刷新，因为可能还有别的请求在等。
    private static func wait(for task: Task<String, Error>) async throws -> String {
        let results = AsyncThrowingStream<String, Error> { continuation in
            let relay = Task {
                do {
                    continuation.yield(try await task.value)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in relay.cancel() }
        }
        for try await token in results { return token }
        throw CancellationError()
    }

    // MARK: - 刷新

    private struct FreshToken {
        var value: String
        var expiresAt: Date
    }

    private func fetchToken() async throws -> FreshToken {
        guard let json = readADC() else {
            throw AIError(.googleLoginNeeded("没有找到本机的 Google Cloud 登录。请在终端运行 gcloud auth application-default login，或者改用 API Key。"),
                          detail: "没有这个文件或读不出来：\(adcFileURL.path)")
        }
        let type = json["type"] as? String ?? ""
        guard type == "authorized_user" else {
            throw AIError(.googleLoginNeeded("本机的 Google Cloud 登录方式不支持自动续期。请在终端运行 gcloud auth application-default login，或者改用 API Key。"),
                          detail: "凭证类型：\(type.isEmpty ? "未知" : type)")
        }
        guard let clientID = json["client_id"] as? String, let clientSecret = json["client_secret"] as? String,
              let refreshToken = json["refresh_token"] as? String,
              !clientID.isEmpty, !clientSecret.isEmpty, !refreshToken.isEmpty
        else {
            throw AIError(.googleLoginNeeded("本机的 Google Cloud 登录信息不完整。请在终端重新运行 gcloud auth application-default login。"))
        }

        var request = URLRequest(url: Self.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.form([
            ("grant_type", "refresh_token"), ("client_id", clientID),
            ("client_secret", clientSecret), ("refresh_token", refreshToken)
        ])

        let context = AIErrorContext(provider: .vertex, host: Self.tokenURL.host ?? "", usesGoogleLogin: true)
        let secrets = [clientSecret, refreshToken]
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: RedirectGuard())
        } catch {
            throw ErrorClassifier.network(error, receivedText: false, context: context).redacting(secrets)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if (200...299).contains(status), let token = body?["access_token"] as? String, !token.isEmpty {
            let lifetime = (body?["expires_in"] as? NSNumber)?.doubleValue ?? 3600
            return FreshToken(value: token, expiresAt: Date().addingTimeInterval(lifetime))
        }
        var error = ErrorClassifier.http(status: status, body: data, context: context)
        // 限流和服务端故障照实说，其余（invalid_grant 等）都是要重新登录
        if ![.rateLimited, .busy, .serverError].contains(error.kind) { error.kind = .googleLoginNeeded(Self.loginAgainText) }
        throw error.redacting(secrets)
    }

    private static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!

    private static func form(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return Data(fields.map { name, value in
            "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
        }.joined(separator: "&").utf8)
    }

    // MARK: - 本机登录信息

    var adcFileURL: URL {
        if let customADCFile { return customADCFile }
        if let path = ProcessInfo.processInfo.environment["GOOGLE_APPLICATION_CREDENTIALS"],
           !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: path)
        }
        return home.appendingPathComponent(".config/gcloud/application_default_credentials.json")
    }

    func detectLocalADC() -> VertexADCStatus {
        let json = readADC()
        let quotaProject = (json?["quota_project_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return VertexADCStatus(
            adcExists: json != nil,
            adcType: json?["type"] as? String,
            detectedProject: quotaProject?.isEmpty == false ? quotaProject : readGcloudDefaultProject(),
            adcPath: adcFileURL.path
        )
    }

    private func readADC() -> [String: Any]? {
        guard let data = try? Data(contentsOf: adcFileURL) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func readGcloudDefaultProject() -> String? {
        let file = home.appendingPathComponent(".config/gcloud/configurations/config_default")
        guard let content = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        var inCore = false
        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                inCore = line.lowercased() == "[core]"
                continue
            }
            guard inCore else { continue }
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0] == "project", !parts[1].isEmpty { return parts[1] }
        }
        return nil
    }
}
