import Foundation

final class VertexAuth {
    static let shared = VertexAuth()

    private let lock = NSLock()
    private var cachedToken: String?
    private var expiresAt: Date = .distantPast

    private init() {}

    var adcFileURL: URL {
        if let envPath = ProcessInfo.processInfo.environment["GOOGLE_APPLICATION_CREDENTIALS"],
           !envPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: envPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/gcloud/application_default_credentials.json")
    }

    func detectLocalADC() -> VertexADCStatus {
        let url = adcFileURL
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return VertexADCStatus(
                adcExists: false,
                adcType: nil,
                detectedProject: readGcloudDefaultProject(),
                adcPath: url.path
            )
        }

        let type = json["type"] as? String
        let quotaProject = (json["quota_project_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let project = (quotaProject?.isEmpty == false) ? quotaProject : readGcloudDefaultProject()

        return VertexADCStatus(
            adcExists: true,
            adcType: type,
            detectedProject: project,
            adcPath: url.path
        )
    }

    func invalidateCache() {
        lock.lock()
        cachedToken = nil
        expiresAt = .distantPast
        lock.unlock()
    }

    func getAccessToken(forceRefresh: Bool = false) async throws -> String {
        if !forceRefresh {
            lock.lock()
            let token = cachedToken
            let exp = expiresAt
            lock.unlock()
            if let token, exp.timeIntervalSinceNow > 300 {
                return token
            }
        }

        let url = adcFileURL
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw NSError(
                domain: "TinyAITool",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "未找到本机 Google Cloud ADC 凭证 (~/.config/gcloud/application_default_credentials.json)，请先运行 gcloud auth application-default login 或切换为 Vertex API Key 模式。"]
            )
        }

        let credType = (json["type"] as? String) ?? ""
        guard credType == "authorized_user" else {
            throw NSError(
                domain: "TinyAITool",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "当前 ADC 类型（\(credType.isEmpty ? "未知" : credType)）暂不支持自动刷新，请使用 gcloud auth application-default login 或切换为 Vertex API Key 模式。"]
            )
        }

        guard let clientId = json["client_id"] as? String,
              let clientSecret = json["client_secret"] as? String,
              let refreshToken = json["refresh_token"] as? String,
              !clientId.isEmpty, !clientSecret.isEmpty, !refreshToken.isEmpty
        else {
            throw NSError(
                domain: "TinyAITool",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "ADC 凭证文件缺少必要的 OAuth 字段，请重新运行 gcloud auth application-default login。"]
            )
        }

        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "client_secret", value: clientSecret),
            URLQueryItem(name: "refresh_token", value: refreshToken)
        ]
        let formBody = components.percentEncodedQuery ?? ""

        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = formBody.data(using: .utf8)

        let (respData, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw NSError(domain: "TinyAITool", code: -1, userInfo: [NSLocalizedDescriptionKey: "OAuth2 Token 刷新响应无效"])
        }
        guard (200...299).contains(http.statusCode),
              let respJSON = try? JSONSerialization.jsonObject(with: respData) as? [String: Any],
              let accessToken = respJSON["access_token"] as? String,
              !accessToken.isEmpty
        else {
            let errDetail = (try? JSONSerialization.jsonObject(with: respData) as? [String: Any])?["error_description"] as? String
                ?? (try? JSONSerialization.jsonObject(with: respData) as? [String: Any])?["error"] as? String
                ?? "HTTP \(http.statusCode)"
            throw NSError(
                domain: "TinyAITool",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "Vertex AI 凭证刷新失败：\(errDetail)"]
            )
        }

        let expiresIn = (respJSON["expires_in"] as? Double) ?? 3600
        lock.lock()
        cachedToken = accessToken
        expiresAt = Date().addingTimeInterval(expiresIn)
        lock.unlock()

        return accessToken
    }

    private func readGcloudDefaultProject() -> String? {
        let cfgURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/gcloud/configurations/config_default")
        guard let content = try? String(contentsOf: cfgURL, encoding: .utf8) else { return nil }
        var inCore = false
        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") { continue }
            if line.hasPrefix("[") && line.hasSuffix("]") {
                inCore = (line.lowercased() == "[core]")
                continue
            }
            if inCore {
                let parts = line.split(separator: "=", maxSplits: 1)
                if parts.count == 2 && parts[0].trimmingCharacters(in: .whitespaces) == "project" {
                    let val = parts[1].trimmingCharacters(in: .whitespaces)
                    if !val.isEmpty { return val }
                }
            }
        }
        return nil
    }
}
