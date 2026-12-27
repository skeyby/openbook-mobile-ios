import Foundation
import Testing
@testable import OpenBookCore

private final class CreationBackend: @unchecked Sendable {
    static let shared = CreationBackend()
    struct State {
        var requests = 0
        var valid = true
        var content: String?
        var visibility: String?
        var warning: Bool?
        var reason: String?
        var quote: String?
        var generator: [String: String]?
        var fields: Set<String> = []
        var location: PostCoordinates?
    }
    private let lock = NSLock()
    private var states: [String: State] = [:]

    func state(_ key: String) -> State {
        lock.lock(); defer { lock.unlock() }
        return states[key] ?? State()
    }
    func record(_ request: URLRequest) -> State {
        let key = request.value(forHTTPHeaderField: "X-Test-Session")!
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let count = stream.read(&bytes, maxLength: bytes.count)
                if count <= 0 { break }
                data.append(contentsOf: bytes.prefix(count))
            }
        }
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let attributes = body?["postAttributes"] as? [String: Any]
        let location = attributes?["postLocation"] as? [String: Any]
        lock.lock(); defer { lock.unlock() }
        var value = states[key] ?? State()
        value.requests += 1
        value.valid = value.valid && request.url?.path == "/rest/v1/posts" && request.httpMethod == "POST"
            && request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token"
            && request.value(forHTTPHeaderField: "Content-Type") == "application/json"
        value.fields = Set(body?.keys.map { $0 } ?? [])
        value.quote = body?["postQuotedPostId"] as? String
        value.generator = body?["postGenerator"] as? [String: String]
        value.warning = body?["postCW"] as? Bool
        value.reason = body?["postCWText"] as? String
        value.content = body?["postContent"] as? String
        value.visibility = body?["postVisibility"] as? String
        if let latitude = location?["locationLatitude"] as? Double, let longitude = location?["locationLongitude"] as? Double {
            value.location = PostCoordinates(latitude: latitude, longitude: longitude)
        } else { value.location = nil }
        states[key] = value
        return value
    }
}

private final class CreationProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let recorded = CreationBackend.shared.record(request)
        let mode = request.value(forHTTPHeaderField: "X-Test-Mode") ?? "ok"
        if mode == "timeout" {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut)); return
        }
        let status: Int
        let data: Data
        switch mode {
        case "restricted-quote" where recorded.quote != nil:
            status = 422
            data = Data(#"{"errors":{"postQuotedPostId":["Originale non disponibile."]}}"#.utf8)
        case "invalid-generator" where recorded.requests == 1:
            status = 422
            data = Data(#"{"errors":{"postGenerator.version":["Versione non valida."]}}"#.utf8)
        case "legacy-location" where recorded.fields.contains("postAttributes"):
            status = 422; data = Data(#"{"title":"Unprocessable Content","errors":{"postAttributes":["This field is not supported."]}}"#.utf8)
        case "mixed-location-validation":
            status = 422
            data = Data(#"{"errors":{"postAttributes.postLocation.locationLatitude":["Latitudine non valida."],"postContent":["Il testo supera il limite dell’istanza."]}}"#.utf8)
        case "validation": status = 422; data = Data(#"{"title":"Unprocessable Content","errors":{"postContent":["Il testo supera il limite dell’istanza."]}}"#.utf8)
        case "server": status = 500; data = Data(#"{"title":"Internal Server Error"}"#.utf8)
        case "bad201": status = 201; data = Data("not JSON".utf8)
        default:
            status = 201
            let fixture = Bundle.module.url(forResource: "created-post", withExtension: "json", subdirectory: "Fixtures")!
            data = try! Data(contentsOf: fixture)
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { }
}

@MainActor @Suite struct ComposerTests {
    private func setup(mode: String = "ok") throws -> (String, APIClient, Credentials) {
        let key = UUID().uuidString
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CreationProtocol.self]
        config.httpAdditionalHeaders = ["X-Test-Session": key, "X-Test-Mode": mode]
        let token = try JSONDecoder().decode(TokenResponse.self, from: Data(#"{"access_token":"test-token","token_type":"Bearer","expires_in":3600}"#.utf8))
        return (key, APIClient(session: URLSession(configuration: config)), try Credentials(instance: Instance("https://example.org"), clientID: "client", token: token))
    }

    @Test func rejectsEmptyDraftsWithoutRequestingCredentials() async throws {
        let (key, api, _) = try setup()
        let composer = PostComposer(api: api)
        for text in ["", " \n\t "] {
            composer.content = text
            #expect(!composer.canSubmit)
            #expect(throws: (any Error).self) { try NewPost(content: text, visibility: .public) }
            let result = await composer.submit { Issue.record("Empty post requested credentials"); throw OpenBookError.message("unexpected") }
            #expect(result == nil)
        }
        #expect(CreationBackend.shared.state(key).requests == 0)
    }

    @Test(arguments: ["", "  ", "  Finale 🍿  "])
    func sensitiveDraftWithOptionalReason(reason: String) async throws {
        let (key, api, credentials) = try setup(mode: "validation")
        let composer = PostComposer(api: api)
        composer.warning = PostWarning(enabled: true, reason: reason)
        #expect(composer.hasDraft && !composer.canSubmit)
        composer.content = "Testo"
        #expect(await composer.submit { credentials } == nil)
        let request = CreationBackend.shared.state(key)
        #expect(request.warning == true && request.requests == 1)
        #expect(request.reason == (reason.contains("🍿") ? "Finale 🍿" : nil))
        #expect(composer.warning.enabled && composer.warning.reason == reason)
        composer.reset()
        #expect(!composer.hasDraft && !composer.warning.enabled && composer.warning.reason.isEmpty)
    }

    @Test func warningLengthAndDisabledReason() async throws {
        let (key, api, credentials) = try setup()
        let composer = PostComposer(api: api)
        composer.content = "Testo"
        composer.warning = PostWarning(enabled: true, reason: String(repeating: "🍿", count: 255))
        #expect(composer.canSubmit)
        composer.warning.reason += "a"
        #expect(!composer.canSubmit)
        #expect(await composer.submit { credentials } == nil)
        #expect(CreationBackend.shared.state(key).requests == 0)
        composer.warning.enabled = false
        #expect(await composer.submit { credentials } != nil)
        #expect(CreationBackend.shared.state(key).fields == ["postContent", "postVisibility"])
    }

    @Test(arguments: PostVisibility.allCases) func sendsOnlyTextAndExplicitAudience(visibility: PostVisibility) async throws {
        let (key, api, credentials) = try setup()
        let text = "  **Ciao** 👋\n\n#OpenBook @alex@example.org  "
        let result = try await api.createPost(NewPost(content: text, visibility: visibility), credentials: credentials)
        #expect(result.post?.id == "01900000-0000-7000-8000-000000000002")
        let recorded = CreationBackend.shared.state(key)
        #expect(recorded.valid)
        #expect(recorded.fields == ["postContent", "postVisibility"])
        #expect(recorded.content == text)
        #expect(recorded.visibility == visibility.rawValue)
        #expect(recorded.requests == 1)
    }

    private func postJSON() throws -> [String: Any] {
        let url = try #require(Bundle.module.url(forResource: "created-post", withExtension: "json", subdirectory: "Fixtures"))
        return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func decodePost(_ json: [String: Any]) throws -> Post {
        try JSONDecoder().decode(Post.self, from: JSONSerialization.data(withJSONObject: json))
    }

    @Test func revealTracksContentEvenWithoutEditTimestamp() throws {
        var post = try postJSON()
        post["postCW"] = true
        let original = WarningVersion(try decodePost(post))
        var counts = try #require(post["postCounters"] as? [String: Int])
        counts["postLikesCount"] = 42
        post["postCounters"] = counts
        #expect(try WarningVersion(decodePost(post)) == original)
        post["postName"] = "Nuovo titolo"
        #expect(try WarningVersion(decodePost(post)) != original)
        post["postName"] = nil
        var media = ["mediaId": UUID().uuidString, "mediaUrl": "https://example.org/a.jpg",
                     "mediaMimeType": "image/jpeg", "mediaPreviewUrl": "https://example.org/preview.jpg"]
        post["postAttachments"] = [media]
        let withMedia = WarningVersion(try decodePost(post))
        #expect(withMedia != original)
        media["mediaUrl"] = "https://example.org/b.jpg"
        post["postAttachments"] = [media]
        #expect(try WarningVersion(decodePost(post)) != withMedia)
    }

    @Test func onlyImmediateVisibleQuoteIsExposed() throws {
        var parent = try postJSON()
        var child = parent
        child["postId"] = UUID().uuidString
        child["postVisibility"] = "unlisted"
        child["postCW"] = true
        child["postQuotedPost"] = parent
        parent["postQuotedPost"] = child
        let outer = try decodePost(parent)
        let quoted = try #require(outer.quotedPost)
        #expect(quoted.quotedPost == nil)
        if case .warning = SharedPostPreview(quoted).body {} else { Issue.record("Protected preview") }
        child["postVisibility"] = "followers"
        parent["postQuotedPost"] = child
        #expect(try decodePost(parent).quotedPost == nil)
        #expect(try !decodePost(child).canQuote)
        parent["postQuotedPost"] = ["invalid": true]
        #expect(try decodePost(parent).quotedPost == nil)
    }

    @Test func legacyCreationWithoutEmbeddedQuoteIsStillFinal() async throws {
        let (key, api, credentials) = try setup()
        var source = try postJSON()
        source["postId"] = UUID().uuidString.lowercased()
        let composer = PostComposer(api: api)
        composer.setQuote(try decodePost(source))
        composer.content = "Testo"
        let result = await composer.submit { credentials }
        #expect(result?.post != nil && result?.post?.quotedPost == nil)
        #expect(!composer.canSubmit && !composer.uncertain)
        #expect(await composer.submit { credentials } == nil)
        #expect(CreationBackend.shared.state(key).requests == 1)
    }

    @Test func quoteRejectionKeepsDraftAndRequiresExplicitRemoval() async throws {
        let (key, api, credentials) = try setup(mode: "restricted-quote")
        let original = try decodePost(postJSON())
        let composer = PostComposer(api: api)
        composer.setQuote(original)
        #expect(composer.hasDraft && !composer.canSubmit)
        composer.content = "Commento"
        #expect(await composer.submit { credentials } == nil)
        let request = CreationBackend.shared.state(key)
        #expect(request.requests == 1 && request.quote == original.id)
        #expect(request.fields == ["postContent", "postVisibility", "postQuotedPostId"])
        #expect(composer.quotedPost?.id == original.id && composer.content == "Commento" && !composer.uncertain)
        composer.setQuote(nil)
        #expect(await composer.submit { credentials } != nil)
        #expect(CreationBackend.shared.state(key).quote == nil)
        composer.reset()
        composer.setQuote(original)
        composer.reset()
        #expect(!composer.hasDraft && composer.quotedPost == nil)
    }

    @Test func generatorWithLegacyResponse() async throws {
        let (key, api, credentials) = try setup()
        let generator = PostGenerator(name: "OpenBook Mobile", platform: "iOS", version: "0.1.0")
        let composer = PostComposer(api: api, generator: generator)
        composer.content = "Test"
        let result = await composer.submit { credentials }
        let recorded = CreationBackend.shared.state(key)
        #expect(recorded.generator == ["name": "OpenBook Mobile", "platform": "iOS", "version": "0.1.0"])
        #expect(recorded.requests == 1 && result?.post != nil && result?.post?.postGenerator == nil)
    }

    @Test func validationFailureKeepsGeneratorForNextSubmission() async throws {
        let (key, api, credentials) = try setup(mode: "invalid-generator")
        let generator = PostGenerator(name: "OpenBook Mobile", platform: "macOS", version: "0.1.0")
        let composer = PostComposer(api: api, generator: generator)
        composer.content = "Bozza"
        #expect(await composer.submit { credentials } == nil)
        let first = CreationBackend.shared.state(key)
        #expect(first.requests == 1 && first.generator != nil)
        #expect(composer.canSubmit && composer.content == "Bozza" && !composer.uncertain)
        #expect(composer.errorMessage?.contains("Versione non valida.") == true)
        #expect(await composer.submit { credentials } != nil)
        let second = CreationBackend.shared.state(key)
        #expect(second.requests == 2 && second.generator == first.generator)
    }

    @Test func generatorLimitsApplyAfterTrimmingAndOmitOnlyInvalidFields() throws {
        let name = String(repeating: "📚", count: 64)
        let platform = String(repeating: "é", count: 32)
        let version = String(repeating: "1", count: 32)
        let valid = PostGenerator(name: " \(name) ", platform: platform, version: version)
        #expect(valid.name == name && valid.platform == platform && valid.version == version)

        let partial = PostGenerator(name: name, platform: platform + "x", version: version + "1")
        let data = try JSONEncoder().encode(partial)
        #expect(try JSONDecoder().decode([String: String].self, from: data) == ["name": name])
        #expect(PostGenerator(name: name + "x", platform: platform).label == nil)
    }

    @Test func generatorLabelMatchesWebAndIgnoresVersion() throws {
        let url = try #require(Bundle.module.url(forResource: "created-post", withExtension: "json", subdirectory: "Fixtures"))
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        func decode(_ value: Any) throws -> PostGenerator? {
            json["postGenerator"] = value
            return try JSONDecoder().decode(Post.self, from: JSONSerialization.data(withJSONObject: json)).postGenerator
        }
        let decoded = try decode(["name": " App ", "platform": " iOS ", "version": "private"])
        let generator = try #require(decoded)
        #expect(generator.label == "App (iOS)")
        #expect(generator.version == nil)
        #expect(try decode(["name": "Web", "platform": " "])?.label == "Web")
        #expect(try decode(["platform": "macOS"])?.label == nil)
        #expect(try decode(["name": " ", "platform": "iOS"])?.label == nil)
        #expect(try decode(["name": "Test", "platform": 4])?.label == "Test")
        #expect(try decode(NSNull()) == nil)
        #expect(try decode("invalid")?.label == nil)
    }

    @Test func locationAcceptsCoordinatesWithinBounds() {
        #expect(PostCoordinates(latitude: -90, longitude: 180) != nil)
        #expect(PostCoordinates(latitude: 90.01, longitude: 0) == nil)
        #expect(PostCoordinates(latitude: 0, longitude: -180.01) == nil)
        #expect(PostCoordinates(latitude: .nan, longitude: 0) == nil)
        #expect(PostCoordinates(latitude: 0, longitude: .infinity) == nil)
    }

    @Test func explicitRetryWithoutLocationWorksOnOlderServers() async throws {
        let (key, api, credentials) = try setup(mode: "legacy-location")
        let composer = PostComposer(api: api)
        #expect(composer.location == nil)
        let location = try #require(PostCoordinates(latitude: 60.1708, longitude: 24.9375))
        composer.setLocation(location)
        #expect(!composer.canSubmit)
        composer.content = "Bozza con località"
        #expect(await composer.submit { credentials } == nil)
        let rejected = CreationBackend.shared.state(key)
        #expect(rejected.valid && rejected.location == location)
        #expect(rejected.fields == ["postContent", "postVisibility", "postAttributes"])
        #expect(rejected.requests == 1)
        #expect(!composer.uncertain && composer.location == location)
        #expect(composer.errorMessage?.contains(L10n.text("location.rejected")) == true)
        composer.setLocation(nil)
        #expect(await composer.submit { credentials } != nil)
        let retried = CreationBackend.shared.state(key)
        #expect(retried.requests == 2 && retried.content == "Bozza con località")
        #expect(retried.fields == ["postContent", "postVisibility"])
        composer.reset()
        #expect(!composer.hasDraft && composer.location == nil)
    }

    @Test func locationValidationDoesNotHideOtherRejectedFields() async throws {
        let (key, api, credentials) = try setup(mode: "mixed-location-validation")
        let composer = PostComposer(api: api)
        composer.content = "Bozza con località"
        let location = try #require(PostCoordinates(latitude: 60.1708, longitude: 24.9375))
        composer.setLocation(location)
        #expect(await composer.submit { credentials } == nil)
        #expect(composer.errorMessage?.contains("Il testo supera il limite dell’istanza.") == true)
        #expect(composer.errorMessage?.contains(L10n.text("location.rejected")) == false)
        #expect(composer.hasDraft && !composer.uncertain)
        #expect(CreationBackend.shared.state(key).requests == 1)
    }

    @Test func preventsConcurrentAndRepeatedSubmissionAfterSuccess() async throws {
        let (key, api, credentials) = try setup()
        let composer = PostComposer(api: api)
        composer.content = "La mia bozza"
        var release: CheckedContinuation<Credentials, Never>?
        let first = Task { await composer.submit { await withCheckedContinuation { release = $0 } } }
        while release == nil { await Task.yield() }
        #expect(composer.isSubmitting)
        #expect(await composer.submit { Issue.record("Duplicate requested credentials"); return credentials } == nil)
        release?.resume(returning: credentials)
        #expect(await first.value != nil)
        #expect(!composer.canSubmit)
        #expect(await composer.submit { credentials } == nil)
        #expect(CreationBackend.shared.state(key).requests == 1)
        composer.reset()
        #expect(!composer.hasDraft)
        #expect(composer.publication == nil)
    }

    @Test func validationErrorsPreserveDraftAndExplainInstanceLimit() async throws {
        let (key, api, credentials) = try setup(mode: "validation")
        let composer = PostComposer(api: api)
        composer.content = "Testo da correggere"
        composer.visibility = .followers
        #expect(await composer.submit { credentials } == nil)
        #expect(composer.content == "Testo da correggere")
        #expect(composer.visibility == .followers)
        #expect(composer.errorMessage?.contains("limite dell’istanza") == true)
        #expect(composer.canSubmit)
        #expect(!composer.uncertain)
        #expect(CreationBackend.shared.state(key).requests == 1)
    }

    @Test(arguments: ["server", "timeout"]) func uncertainOutcomeRequiresExplicitRetry(mode: String) async throws {
        let (key, api, credentials) = try setup(mode: mode)
        let composer = PostComposer(api: api)
        composer.content = "Da conservare"
        #expect(await composer.submit { credentials } == nil)
        #expect(composer.content == "Da conservare")
        #expect(composer.uncertain)
        #expect(!composer.canSubmit)
        #expect(await composer.submit { credentials } == nil)
        #expect(CreationBackend.shared.state(key).requests == 1)
        composer.allowAnotherAttempt()
        #expect(composer.errorMessage == nil)
        #expect(composer.canSubmit)
    }

    @Test func publication201WithInvalidRepresentationMustNotBeResent() async throws {
        let (key, api, credentials) = try setup(mode: "bad201")
        let composer = PostComposer(api: api)
        composer.content = "Pubblicato"
        let result = await composer.submit { credentials }
        #expect(result != nil)
        #expect(result?.post == nil)
        #expect(!composer.canSubmit)
        #expect(!composer.uncertain)
        #expect(composer.errorMessage == nil)
        #expect(CreationBackend.shared.state(key).requests == 1)
    }

    @Test func credentialFailurePreservesDraftWithoutSending() async throws {
        let (key, api, _) = try setup()
        let composer = PostComposer(api: api)
        composer.content = "Bozza locale"
        #expect(await composer.submit { throw OpenBookError.message("Accedi di nuovo") } == nil)
        #expect(composer.content == "Bozza locale")
        #expect(composer.canSubmit)
        #expect(!composer.uncertain)
        #expect(CreationBackend.shared.state(key).requests == 0)
    }
}
