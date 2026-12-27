import Foundation
import Testing
@testable import OpenBookCore

// Intercept every URL. No real instance, credential, email or Keychain is used.
private final class DeletionTransport: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let send = url.path == "/rest/v1/me/delete/code"
        let mode = request.value(forHTTPHeaderField: "X-Fixture") ?? ""
        #expect(url.host == "deletion.invalid" && url.query == nil)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
        #expect(request.value(forHTTPHeaderField: "Accept-Language") == L10n.language)
        if send {
            #expect(request.httpBody == nil && request.httpBodyStream == nil)
        } else {
            #expect(url.path == "/rest/v1/me/delete")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            var data = request.httpBody ?? Data()
            if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var bytes = [UInt8](repeating: 0, count: 512)
                while stream.hasBytesAvailable {
                    let count = stream.read(&bytes, maxLength: bytes.count)
                    if count <= 0 { break }
                    data.append(contentsOf: bytes.prefix(count))
                }
            }
            let json = try? JSONDecoder().decode([String: String].self, from: data)
            #expect(json == ["confirmationCode": "01234567"])
            #expect(mode != "no-delete")
            if mode == "offline" {
                client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
                return
            }
        }
        let status = send ? (mode == "legacy" ? 404 : 204) : (mode == "admin" ? 422 : Int(mode) ?? 204)
        let reply = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)
        if status != 204 {
            let field = mode == "admin" ? "account" : "confirmationCode"
            client?.urlProtocol(self, didLoad: Data("{\"errors\":{\"\(field)\":[\"01234567\"]}}".utf8))
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor @Suite struct AccountDeletionTests {
    private func flow(_ mode: String = "204", now: @escaping () -> Date = Date.init) -> AccountDeletion {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DeletionTransport.self]
        config.httpAdditionalHeaders = ["X-Fixture": mode]
        return AccountDeletion(api: APIClient(session: URLSession(configuration: config)), now: now)
    }

    private func auth(_ token: String = "fixture") throws -> Credentials {
        let data = Data("{\"access_token\":\"\(token)\",\"token_type\":\"Bearer\",\"expires_in\":3600}".utf8)
        return try Credentials(instance: Instance("https://deletion.invalid"), clientID: "test",
                               token: JSONDecoder().decode(TokenResponse.self, from: data))
    }

    @Test func onlyCurrentChallengeCanConfirmOnce() async throws {
        let model = flow()
        await model.requestCode { try auth() }
        let old = try #require(model.challenge?.id)
        await model.requestCode { try auth() }
        let id = try #require(model.challenge?.id)
        #expect(old != id)
        #expect(await model.confirm(code: "01234567", challengeID: old) { try auth() } == false)
        for bad in ["1234567", "123456789", "1234567a", "١٢٣٤٥٦٧٨", "1234 567"] {
            #expect(await model.confirm(code: bad, challengeID: id) { try auth() } == false)
        }
        let deleted = await model.confirm(code: "01234567", challengeID: id) {
            #expect(await model.confirm(code: "01234567", challengeID: id) { try auth() } == false)
            return try auth()
        }
        #expect(deleted && model.challenge == nil)
        #expect(await model.confirm(code: "01234567", challengeID: id) { try auth() } == false)
    }

    @Test func countdownEndsBeforeTokenRotationAndExpiredCodeCannotTriggerRefresh() async throws {
        let credentials = try auth()
        var date = credentials.expiresAt.addingTimeInterval(-300)
        let model = flow("no-delete") { date }
        await model.requestCode { credentials }
        let challenge = try #require(model.challenge)
        #expect(challenge.expiresAt == credentials.expiresAt.addingTimeInterval(-60))
        date = challenge.expiresAt
        let deleted = await model.confirm(code: "01234567", challengeID: challenge.id) {
            Issue.record("Expired code triggered token renewal")
            return credentials
        }
        #expect(!deleted)
    }

    @Test func rejectedTokenCannotTriggerRepeatedCodeRequests() async throws {
        let model = flow("401")
        await model.requestCode { try auth() }
        let id = try #require(model.challenge?.id)
        #expect(await model.confirm(code: "01234567", challengeID: id) { try auth() } == false)
        await model.requestCode { Issue.record("Reused rejected session"); return try auth() }
        #expect(model.authenticationRejected && model.challenge == nil)
        model.reset()
        #expect(!model.authenticationRejected)
    }

    @Test func expiryRotationAndSessionResetPreventSubmission() async throws {
        var date = Date()
        let model = flow("no-delete") { date }
        await model.requestCode { try auth() }
        let first = try #require(model.challenge?.id)
        date.addTimeInterval(600)
        #expect(await model.confirm(code: "01234567", challengeID: first) { try auth() } == false)
        await model.requestCode { try auth() }
        let second = try #require(model.challenge?.id)
        #expect(await model.confirm(code: "01234567", challengeID: second) { try auth("rotated") } == false)
        #expect(model.challenge == nil)
        await model.requestCode { try auth() }
        let final = try #require(model.challenge?.id)
        let result = await model.confirm(code: "01234567", challengeID: final) {
            model.reset()
            return try auth()
        }
        #expect(!result && model.challenge == nil && model.message == nil)
    }

    @Test(arguments: ["offline", "200", "202", "503", "401", "403", "409", "422", "429", "admin"])
    func failureNeverConfirmsOrEchoesCode(mode: String) async throws {
        let model = flow(mode)
        await model.requestCode { try auth() }
        let id = try #require(model.challenge?.id)
        #expect(await model.confirm(code: "01234567", challengeID: id) { try auth() } == false)
        let message = try #require(model.message)
        #expect(!message.contains("01234567"))
        if mode == "admin" { #expect(message == L10n.text("deletion.admin")) }
        if ["offline", "200", "202", "503"].contains(mode) {
            #expect(model.uncertain && model.challenge == nil)
            #expect(await model.confirm(code: "01234567", challengeID: id) { try auth() } == false)
        }
    }

    @Test func renewalAndAuthenticationFailuresCannotSendTheOldCode() async throws {
        let model = flow("no-delete")
        await model.requestCode { try auth() }
        let first = try #require(model.challenge?.id)
        model.credentialsChanged()
        #expect(model.challenge == nil && model.message == L10n.text("deletion.renewed"))
        #expect(await model.confirm(code: "01234567", challengeID: first) { try auth() } == false)
        await model.requestCode { throw OAuthTokenError.reauthenticationRequired }
        #expect(model.message == L10n.text("deletion.auth") && !model.busy)
    }

    @Test func resetWhileRequestingCodeCannotInstallStaleChallenge() async {
        let model = flow()
        await model.requestCode {
            model.reset()
            return try auth()
        }
        #expect(model.challenge == nil && model.message == nil && !model.busy)
    }

    @Test func legacySupportIsScopedToCurrentSession() async {
        let model = flow("legacy")
        await model.requestCode { try auth() }
        #expect(model.unavailable && model.challenge == nil)
        model.reset()
        #expect(!model.unavailable && model.message == nil)
    }
}
