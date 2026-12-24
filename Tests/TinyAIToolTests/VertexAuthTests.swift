import Foundation
import Testing
@testable import TinyAITool

@Suite(.timeLimit(.minutes(1))) struct VertexAuthTests {
    private func adcFile(_ json: String = #"{"type":"authorized_user","client_id":"cid","client_secret":"s3cret/+x","refresh_token":"1//refresh","quota_project_id":"proj-1"}"#) throws -> URL {
        let file = Sample.tempDirectory().appendingPathComponent("adc.json")
        try Data(json.utf8).write(to: file)
        return file
    }

    private static func isToken(_ r: StubServer.Received) -> Bool { r.url.host == "oauth2.googleapis.com" }

    /// 每次刷新给一个新令牌：token-1、token-2……
    private func server(answer: @escaping @Sendable (_ bearer: String) -> [StubServer.Step]) -> StubServer {
        let count = Counter()
        return StubServer { request, _ in
            if Self.isToken(request) { return [.send(#"{"access_token":"token-\#(count.next())","expires_in":3600}"#)] }
            return answer(request.header("Authorization") ?? "")
        }
    }

    private var profile: APIProfile {
        var p = Sample.profile(.vertex, key: "")
        p.vertexRegion = "us-central1"
        return p
    }

    @Test func usesTokenAndDetectedProject() async throws {
        let server = server { _ in [.send(Sample.gemini("好", finish: "STOP"))] }
        let out = await server.client(auth: server.loginAuth(adc: try adcFile())).collect(Sample.request(profile))
        #expect(out.text == "好" && out.failure == nil)

        let refresh = try #require(server.requests.first)
        #expect(String(decoding: refresh.body, as: UTF8.self)
            == "grant_type=refresh_token&client_id=cid&client_secret=s3cret%2F%2Bx&refresh_token=1%2F%2Frefresh")
        let call = try #require(server.requests.last)
        #expect(call.url.absoluteString == "https://us-central1-aiplatform.googleapis.com/v1/projects/proj-1/locations/us-central1/publishers/google/models/m-1:streamGenerateContent?alt=sse")
        #expect(call.header("Authorization") == "Bearer token-1")
        #expect(call.header("x-goog-user-project") == "proj-1")
    }

    @Test func rejectedTokenIsRefreshedExactlyOnce() async throws {
        let server = server { $0 == "Bearer token-1" ? [.status(401)] : [.send(Sample.gemini("好", finish: "STOP"))] }
        let out = await server.client(auth: server.loginAuth(adc: try adcFile())).collect(Sample.request(profile))
        #expect(out.text == "好" && out.failure == nil)
        #expect(server.requests.count(where: Self.isToken) == 2)

        let hopeless = self.server { _ in [.status(401)] }
        let failed = await hopeless.client(auth: hopeless.loginAuth(adc: try adcFile())).collect(Sample.request(profile))
        #expect(failed.failure?.recovery == .openModelSettings)
        #expect(failed.failure?.message.contains("Google Cloud 登录") == true)
        #expect(hopeless.requests.count(where: { !Self.isToken($0) }) == 2)
    }

    @Test func testConnectionAlsoRefreshes() async throws {
        let server = server { $0 == "Bearer token-1" ? [.status(401)] : [.send(#"{"candidates":[]}"#)] }
        let result = await server.client(auth: server.loginAuth(adc: try adcFile())).testConnection(profile: profile)
        #expect(result.ok && result.message.hasPrefix("Vertex AI 连接成功"))
    }

    @Test func manyRequestsShareOneRefresh() async throws {
        let server = server { _ in [.finish] }
        let auth = server.loginAuth(adc: try adcFile())
        let tokens = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<40 { group.addTask { try await auth.accessToken() } }
            return try await group.reduce(into: Set<String>()) { $0.insert($1) }
        }
        #expect(tokens == ["token-1"])
        #expect(server.requests.count == 1)

        // 大家手里的旧令牌同时被拒绝：也只换一次
        let renewed = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<40 { group.addTask { try await auth.accessToken(rejected: "token-1") } }
            return try await group.reduce(into: Set<String>()) { $0.insert($1) }
        }
        #expect(renewed == ["token-2"])
        #expect(server.requests.count == 2)
    }

    @Test func failedRefreshIsExplainedAndNotSticky() async throws {
        let server = StubServer { _, i in
            i == 0 ? [.status(400), .send(#"{"error":"invalid_grant","error_description":"Token has been revoked: 1//refresh"}"#)]
                : [.send(#"{"access_token":"fresh","expires_in":3600}"#)]
        }
        let auth = server.loginAuth(adc: try adcFile())
        let error = await #expect(throws: AIError.self) { try await auth.accessToken() }
        #expect(error?.kind == .googleLoginNeeded(VertexAuth.loginAgainText))
        #expect(error?.detail?.contains("invalid_grant") == true)
        #expect(error?.detail?.contains("1//refresh") == false)
        #expect(try await auth.accessToken() == "fresh")
    }

    @Test func cancelledWaiterReturnsButRefreshGoesOn() async throws {
        let gate = DispatchSemaphore(value: 0)
        let (started, signal) = AsyncStream<Void>.makeStream()
        let server = StubServer { _, _ in
            signal.yield()
            gate.wait()
            return [.send(#"{"access_token":"late","expires_in":3600}"#)]
        }
        let auth = server.loginAuth(adc: try adcFile())
        let impatient = Task { try await auth.accessToken() }
        for await _ in started { break }
        let patient = Task { try await auth.accessToken() }
        impatient.cancel()
        await #expect(throws: CancellationError.self) { try await impatient.value }
        gate.signal()
        #expect(try await patient.value == "late")
        #expect(server.requests.count == 1)
    }

    @Test func missingOrOddCredentials() async throws {
        let server = StubServer { _, _ in [.finish] }
        #expect(!server.loginAuth(adc: URL(fileURLWithPath: "/nonexistent")).detectLocalADC().adcExists)
        for json in ["坏的", #"{"type":"service_account"}"#, #"{"type":"authorized_user","client_id":""}"#] {
            let auth = server.loginAuth(adc: try adcFile(json))
            let error = await #expect(throws: AIError.self) { try await auth.accessToken() }
            #expect(error?.recovery == .openModelSettings)
        }
        #expect(server.requests.isEmpty)
        let status = server.loginAuth(adc: try adcFile()).detectLocalADC()
        #expect(status.adcExists && status.adcType == "authorized_user" && status.detectedProject == "proj-1")
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.withLock { value += 1; return value } }
}
