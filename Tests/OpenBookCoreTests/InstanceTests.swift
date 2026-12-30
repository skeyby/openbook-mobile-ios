import Foundation
import Testing
@testable import OpenBookCore

private final class InstanceProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let valid = request.httpMethod == "GET" && request.url?.absoluteString == "https://example.org/rest/v1/instance" &&
            request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token" &&
            request.value(forHTTPHeaderField: "If-None-Match") == nil && request.httpBody == nil
        let status = valid ? Int(request.value(forHTTPHeaderField: "X-Test-Status") ?? "200")! : 400
        let fixture = Bundle.module.url(forResource: "instance-configured", withExtension: "json", subdirectory: "Fixtures")!
        let data = status == 200 ? try! Data(contentsOf: fixture) : Data()
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["ETag": "\"instance-test\""])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { }
}

@Suite struct InstanceTests {
    private func setup(status: Int = 200) throws -> (APIClient, Credentials) {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [InstanceProtocol.self]
        config.httpAdditionalHeaders = ["X-Test-Status": String(status)]
        let token = try JSONDecoder().decode(TokenResponse.self, from: Data(#"{"access_token":"test-token","token_type":"Bearer","expires_in":3600}"#.utf8))
        return (APIClient(session: URLSession(configuration: config)), try Credentials(instance: Instance("https://example.org"), clientID: "client", token: token))
    }

    @Test func authenticatedInstanceUsesConfiguredOrigin() async throws {
        let (api, credentials) = try setup()
        let metadata = try await api.instanceMetadata(credentials: credentials)
        #expect(metadata.displayName == "Example Social")
        #expect(metadata.instanceRulesUrl?.absoluteString == "https://social.example/regole")
        #expect(metadata.instancePrivacyPolicyUrl?.absoluteString == "https://social.example/privacy")
        #expect(metadata.instanceContactEmail == "support@social.example")
        #expect(metadata.instanceContactPerson?.personUsername == "support")
        // The metadata's canonical URL may differ from the origin used for authentication.
        #expect(metadata.instanceUrl.host == "social.example")
        #expect(credentials.instance.origin.host == "example.org")
    }

    @Test func officialExamplesAndBlankNameFallback() throws {
        for name in ["configured", "withoutIcon"] {
            let url = Bundle.module.url(forResource: "instance-\(name)", withExtension: "json", subdirectory: "Fixtures")!
            let metadata = try JSONDecoder().decode(InstanceMetadata.self, from: Data(contentsOf: url))
            #expect(metadata.instanceName == "Example Social")
            #expect((metadata.instanceIcon == nil) == (name == "withoutIcon"))
            let limits = try #require(metadata.instanceUploadLimits)
            #expect(limits.maxRequestBytes == 67_108_864)
            #expect(limits.allowsVideo == (name == "configured"))
            if name == "withoutIcon" { #expect(metadata.instanceDescription.isEmpty) }
        }
        let empty = Data(#"{"instanceName":"  \n ","instanceDomain":"example.org","instanceUrl":"https://example.org","instanceDescription":"","futureField":true}"#.utf8)
        #expect(try JSONDecoder().decode(InstanceMetadata.self, from: empty).displayName == nil)
    }

    @Test(arguments: [401, 403, 404, 429, 500, 503, 304])
    func errorsAreNotMetadata(status: Int) async throws {
        let (api, credentials) = try setup(status: status)
        do {
            _ = try await api.instanceMetadata(credentials: credentials)
            Issue.record("Una risposta senza metadati non deve essere accettata.")
        } catch OpenBookError.http(let code, _) {
            #expect(code == status)
        }
    }
}

extension InstanceTests {
    @Test func optionalInstanceInformation() throws {
        let fixture = try #require(Bundle.module.url(forResource: "instance-configured", withExtension: "json", subdirectory: "Fixtures"))
        let data = try Data(contentsOf: fixture)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for field in ["instanceRulesUrl", "instanceContactEmail", "instanceContactPerson", "instancePrivacyPolicyUrl"] {
            object.removeValue(forKey: field)
        }
        let legacy = try decode()
        #expect(legacy.instanceRulesUrl == nil)
        #expect(legacy.instanceContactEmail == nil)
        #expect(legacy.instanceContactPerson == nil)
        #expect(legacy.instancePrivacyPolicyUrl == nil)

        let id = "01900000-0000-7000-8000-000000000001"
        object["instanceContactPerson"] = ["personId": id, "personUsername": "support", "personDomain": "social.example",
                                           "personName": "Support", "personStatus": "active"]
        object["instanceContactEmail"] = "support+app@social.example"
        object["instanceRulesUrl"] = "https://social.example/rules?lang=fi"
        object["instancePrivacyPolicyUrl"] = "http://localhost:8000/privacy"
        func decode() throws -> InstanceMetadata {
            try JSONDecoder().decode(InstanceMetadata.self, from: JSONSerialization.data(withJSONObject: object))
        }
        let current = try decode()
        #expect(current.instanceContactPerson?.id == id)
        #expect(current.instanceContactEmail == "support+app@social.example")
        #expect(current.instanceRulesUrl?.query == "lang=fi")
        #expect(current.instancePrivacyPolicyUrl?.path == "/privacy")

        for address in ["a..b@example.org", "foo@.", "a@b,c@d", "a@b%0Acc:other", "x@y\n"] {
            object["instanceContactEmail"] = address
            #expect(try decode().instanceContactEmail == nil)
        }
        object["instanceContactPerson"] = ["personId": id, "personStatus": "deleted"]
        object["instanceContactEmail"] = "foo@example.org?bcc=bar@example.org"
        object["instanceRulesUrl"] = "file:///etc/hosts"
        object["instancePrivacyPolicyUrl"] = "https://user:password@example.org/"
        object["instanceIcon"] = 42
        let invalid = try decode()
        #expect(invalid.instanceContactPerson == nil)
        #expect(invalid.instanceContactEmail == nil)
        #expect(invalid.instanceRulesUrl == nil)
        #expect(invalid.instancePrivacyPolicyUrl == nil)
        #expect(invalid.instanceIcon == nil)
        #expect(invalid.displayName == legacy.displayName)
        #expect(invalid.instanceUploadLimits?.maxAttachmentsPerPost == 4)
    }
}
