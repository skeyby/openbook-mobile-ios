import Foundation
import Testing
@testable import OpenBookCore

private final class HashtagProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            let (code, data, headers) = try reply()
            let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")))
    }

    private func reply() throws -> (Int, Data, [String: String]) {
        let parts = try #require(URLComponents(url: request.url!, resolvingAgainstBaseURL: false))
        let query = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        let mode = request.value(forHTTPHeaderField: "X-Hashtag-Test") ?? ""
        guard parts.host == "example.org", parts.scheme == "https",
              request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture" else { return (400, Data(), [:]) }
        if parts.path == "/rest/v1/search" {
            if mode == "exact" || mode == "recipient" {
                guard request.httpMethod == "GET" else { return (400, Data(), [:]) }
                var expected = ["q": "@alex@social.example"]
                if mode == "recipient" { expected["type"] = "profile" }
                if query == expected { return (200, Data(#"{"profiles":[]}"#.utf8), [:]) }
                expected["resolve"] = "true"
                guard query == expected else { return (400, Data(), [:]) }
                return (200, try fixture("search-profiles"), [:])
            }
            if mode == "legacy" {
                if query["type"] != nil {
                    return (422, Data(#"{"errors":{"type":["Unsupported type"]}}"#.utf8), [:])
                }
                guard query["q"] == "alex" else {
                    return (500, Data(), [:])
                }
                return (200, try fixture("search-profiles"), [:])
            }
            if mode == "validation" {
                if query["type"] == "hashtag" {
                    return (422, Data(#"{"errors":{"q":["Term too short"]}}"#.utf8), [:])
                }
                return (200, try fixture("search-discovery"), [:])
            }
            if query["q"] == "#é", query["type"] == "hashtag" {
                return (200, Data(#"{"hashtags":[{"hashtagName":"éclair","followStatus":"none"}]}"#.utf8), [:])
            }
            guard query["q"] == "alex", query["type"] == nil else { return (400, Data(), [:]) }
            return (200, try fixture("search-discovery"), [:])
        }
        if mode == "unsupported" { return (404, Data(), [:]) }
        if mode == "unavailable", !parts.path.hasSuffix("/follow") { return (503, Data(), [:]) }
        if parts.percentEncodedPath == "/rest/v1/hashtags/%23trending" {
            return (200, Data(#"{"hashtagName":"trending","followStatus":"none"}"#.utf8), [:])
        }
        if parts.path == "/rest/v1/hashtags/trending" { return (200, try fixture("hashtags-trending"), [:]) }
        if parts.path == "/rest/v1/hashtags/photography" { return (200, try fixture("hashtag-detail"), [:]) }
        if parts.path == "/rest/v1/hashtags/unknown" { return (404, Data(), [:]) }
        if parts.path.hasSuffix("/follow") {
            guard request.httpBody == nil else { return (400, Data(), [:]) }
            switch request.httpMethod {
            case "PUT":
                if ["write-failed", "confirmed-after-failure"].contains(mode) { return (503, Data(), [:]) }
                if mode == "invalid-follow" { return (201, Data(#"{"followStatus":"pending"}"#.utf8), [:]) }
                return (mode == "already-followed" ? 200 : 201, Data(#"{"followStatus":"accepted"}"#.utf8), [:])
            case "DELETE":
                return (mode == "delete-failed" ? 404 : 204, Data(), [:])
            default:
                if mode == "confirmed-after-failure" {
                    return (200, Data(#"{"followStatus":"accepted"}"#.utf8), [:])
                }
                return (200, Data(#"{"followStatus":"none"}"#.utf8), [:])
            }
        }
        if parts.path == "/rest/v1/me/hashtags" {
            guard query["sort"] == "hashtagName", query["direction"] == "asc", query["limit"] == "20" else {
                return (422, Data(), [:])
            }
            if mode == "unicode" {
                if query["after"] == "éclair" { return (200, Data("[]".utf8), [:]) }
                return (200, Data(#"[{"hashtagName":"éclair","followStatus":"accepted"}]"#.utf8),
                        ["Link": "<?limit=20&sort=hashtagName&direction=asc&after=%C3%A9clair>; rel=next"])
            }
            if query["after"] == "photography" {
                if mode == "invalid-anchor" { return (422, Data(), [:]) }
                if mode == "repeated-anchor" {
                    return (200, try fixture("hashtags-followed"),
                            ["Link": "<?limit=20&sort=hashtagName&direction=asc&after=photography>; rel=next"])
                }
                return (200, Data(#"[{"hashtagName":"éclair","followStatus":"accepted"}]"#.utf8), [:])
            }
            let target = mode == "wrong-origin" ? "https://other.example/rest/v1/me/hashtags" : ""
            let after = mode == "wrong-anchor" ? "unknown" : "photography"
            let direction = mode == "wrong-order" ? "desc" : "asc"
            return (200, try fixture("hashtags-followed"),
                    ["Link": "<\(target)?limit=20&sort=hashtagName&direction=\(direction)&after=\(after)>; rel=next"])
        }
        return (404, Data(), [:])
    }
}

@MainActor @Suite struct HashtagTests {
    private func setup(_ mode: String = "") throws -> (APIClient, Credentials) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HashtagProtocol.self]
        configuration.httpAdditionalHeaders = ["X-Hashtag-Test": mode]
        let token = try JSONDecoder().decode(TokenResponse.self, from: Data(#"{"access_token":"fixture","token_type":"Bearer","expires_in":3600}"#.utf8))
        return (APIClient(session: URLSession(configuration: configuration)),
                try Credentials(instance: Instance("https://example.org"), clientID: "test", token: token))
    }

    @Test func fullAddressLookupIsOptInForMixedAndRecipientSearch() async throws {
        let (api, auth) = try setup("exact")
        let (picker, _) = try setup("recipient")
        let term = " @alex@social.example "
        #expect(try await api.search(query: term, credentials: auth).profiles?.isEmpty == true)
        #expect(try await picker.searchProfiles(query: term, credentials: auth).isEmpty)
        let mixed = try await api.search(query: term, resolve: true, credentials: auth)
        let recipients = try await picker.searchProfiles(query: term, resolve: true, credentials: auth)
        #expect(mixed.profiles?.first?.handle == "@alex@social.example")
        #expect(recipients.first?.handle == "@alex@social.example")
    }

    @Test func combinedSearchAndHashtagFilterDecodeTheRightSections() async throws {
        let (api, auth) = try setup()
        let result = try await api.search(query: " alex ", credentials: auth)
        #expect(result.profiles?.first?.personName == "Alex Example")
        #expect(result.hashtags?.first?.id == "alexandra")
        let tags = try await api.search(query: "#é", credentials: auth)
        #expect(tags.profiles == nil)
        #expect(tags.hashtags?.map(\.id) == ["éclair"])
    }

    @Test func legacySearchRetainsProfilesAndDistinguishesUnavailableTags() async throws {
        let (api, auth) = try setup("legacy")
        let people = try await api.search(query: "alex", credentials: auth)
        #expect(people.profiles?.count == 1 && people.hashtags == nil)
        let tags = try await api.search(query: "#alex", credentials: auth)
        #expect(tags.profiles == nil && tags.hashtags == nil)
        let (strict, strictAuth) = try setup("validation")
        await #expect(throws: OpenBookError.self) {
            try await strict.search(query: "#x", credentials: strictAuth)
        }
    }

    @Test func detailUsesEscapedTrendingNameAndUsageCountsAreOptional() async throws {
        let (api, auth) = try setup()
        let tag = try #require(PostHashtag("#Trending"))
        let detail = try await api.hashtag(tag, credentials: auth)
        #expect(detail.tag == tag && detail.hashtagUsageCount == nil)
        let trends = try await api.trendingHashtags(credentials: auth)
        #expect(trends.first?.hashtagUsageCount == 23)
    }

    @Test func followedPagesFollowCanonicalAnchorAndStopWhenRepeated() async throws {
        let (api, auth) = try setup()
        let first = try await api.followedHashtags(credentials: auth)
        #expect(first.items.map(\.id) == ["photography"])
        let link = try #require(first.next)
        let second = try await api.followedHashtags(nextPage: link, credentials: auth)
        #expect(second.items.map(\.id) == ["éclair"] && second.next == nil)

        let (repeating, repeatedAuth) = try setup("repeated-anchor")
        let pages = CollectionPages<Hashtag>()
        #expect(await pages.load(reset: true) { try await repeating.followedHashtags(nextPage: $0, credentials: repeatedAuth) })
        #expect(await pages.load(reset: false) { try await repeating.followedHashtags(nextPage: $0, credentials: repeatedAuth) })
        #expect(pages.items.count == 1 && pages.next == nil)
    }

    @Test(arguments: ["wrong-origin", "wrong-anchor", "wrong-order"])
    func rejectsInvalidContinuation(mode: String) async throws {
        let (api, auth) = try setup(mode)
        await #expect(throws: OpenBookError.self) {
            try await api.followedHashtags(credentials: auth)
        }
        let malicious = try #require(URL(string: "https://other.example/rest/v1/me/hashtags?after=photography"))
        do {
            _ = try await api.followedHashtags(nextPage: malicious, credentials: auth)
            Issue.record("Foreign continuation was accepted")
        } catch OpenBookError.message(let message) {
            #expect(message == L10n.text("tags.wrongPage"))
        }
    }

    @Test(arguments: [
        "https://example.org/rest/v1/me/hashtags?after=photography&after=unknown",
        "https://example.org/rest/v1/me/hashtags?after=Photography",
        "https://example.org/rest/v1/me/hashtags?after=photography&afterAt=2026-01-01",
        "https://example.org/rest/v1/me/hashtags?after=photography#fragment",
        "https://example.org:8443/rest/v1/me/hashtags?after=photography",
        "https://example.org/rest/v1/hashtags/trending?after=photography"
    ])
    func rejectsMalformedContinuationBeforeRequest(url: String) async throws {
        let (api, auth) = try setup()
        let next = try #require(URL(string: url))
        do {
            _ = try await api.followedHashtags(nextPage: next, credentials: auth)
            Issue.record("Invalid continuation was accepted")
        } catch OpenBookError.message(let message) {
            #expect(message == L10n.text("tags.wrongPage"))
        }
    }

    @Test func preservesUnicodeContinuation() async throws {
        let (api, auth) = try setup("unicode")
        let first = try await api.followedHashtags(credentials: auth)
        let link = try #require(first.next)
        #expect(link.absoluteString.contains("after=%C3%A9clair"))
        let last = try await api.followedHashtags(nextPage: link, credentials: auth)
        #expect(last.items.isEmpty && last.next == nil)
    }

    @Test func invalidAnchorRequiresExplicitRestart() async throws {
        let (api, auth) = try setup("invalid-anchor")
        let pages = CollectionPages<Hashtag>()
        #expect(await pages.load(reset: true) { try await api.followedHashtags(nextPage: $0, credentials: auth) })
        #expect(!(await pages.load(reset: false) { try await api.followedHashtags(nextPage: $0, credentials: auth) }))
        #expect(pages.retryFromStart && pages.status == 422)
        #expect(!(await pages.load(reset: false) { try await api.followedHashtags(nextPage: $0, credentials: auth) }))
    }

    @Test func unknownTagCanBeFollowedAndUnfollowedWhileOldReadsCannotUndoWrites() async throws {
        let (api, auth) = try setup()
        let tag = try #require(PostHashtag("unknown"))
        let follows = HashtagFollows(api: api)
        await follows.load(tag, includeDetail: true) { auth }
        #expect(follows.states[tag] == HashtagFollowStatus.none)
        let before = follows.revision
        #expect(await follows.toggle(tag) { auth })
        #expect(follows.states[tag] == .accepted)
        let old = try JSONDecoder().decode(Hashtag.self, from: Data(#"{"hashtagName":"unknown","followStatus":"none"}"#.utf8))
        follows.ingest([old], ifRevision: before)
        #expect(follows.states[tag] == .accepted)
        #expect(await follows.toggle(tag) { auth })
        #expect(follows.states[tag] == HashtagFollowStatus.none && follows.mutationRevision == 2)
        follows.reset()
        follows.ingest([old], ifRevision: before)
        #expect(follows.states.isEmpty)
    }

    @Test func legacyUnavailableIsDistinctFromTemporaryFailure() async throws {
        let tag = try #require(PostHashtag("unknown"))
        let (legacy, auth) = try setup("unsupported")
        let follows = HashtagFollows(api: legacy)
        await follows.load(tag, includeDetail: true) { auth }
        #expect(follows.unavailable.contains(tag) && follows.states[tag] == nil)
        let (temporarily, tempAuth) = try setup("unavailable")
        let retry = HashtagFollows(api: temporarily)
        await retry.load(tag, includeDetail: true) { tempAuth }
        #expect(!retry.unavailable.contains(tag) && retry.errors[tag] != nil)
    }

    @Test(arguments: ["write-failed", "invalid-follow"])
    func failureRequiresReadBeforeAnotherWrite(mode: String) async throws {
        let (api, auth) = try setup(mode)
        let tag = try #require(PostHashtag("unknown"))
        let follows = HashtagFollows(api: api)
        await follows.load(tag) { auth }
        #expect(!(await follows.toggle(tag) { auth }))
        #expect(follows.states[tag] == nil && follows.errors[tag] != nil)
        #expect(!(await follows.toggle(tag) { auth }))
        await follows.load(tag) { auth }
        #expect(follows.states[tag] == HashtagFollowStatus.none && follows.mutationRevision == 0)
    }

    @Test func reconciliationRefreshesTimelineOnlyAfterAConfirmedChange() async throws {
        let (api, auth) = try setup("confirmed-after-failure")
        let tag = try #require(PostHashtag("unknown"))
        let follows = HashtagFollows(api: api)
        let original = try JSONDecoder().decode(Hashtag.self, from: Data(#"{"hashtagName":"unknown","followStatus":"none"}"#.utf8))
        follows.ingest([original], ifRevision: follows.revision)
        #expect(!(await follows.toggle(tag) { auth }))
        #expect(follows.mutationRevision == 0)
        let beforeReconciliation = follows.revision
        await follows.load(tag) { auth }
        #expect(follows.states[tag] == .accepted && follows.mutationRevision == 1)
        follows.ingest([original], ifRevision: beforeReconciliation)
        #expect(follows.states[tag] == .accepted)
    }

    @Test func concurrentToggleAndSessionResetRejectOldWork() async throws {
        let (api, auth) = try setup()
        let tag = try #require(PostHashtag("unknown"))
        let follows = HashtagFollows(api: api)
        await follows.load(tag) { auth }
        let (started, notifyStarted) = AsyncStream<Void>.makeStream()
        var release: CheckedContinuation<Credentials, Never>?
        let task = Task {
            await follows.toggle(tag) {
                await withCheckedContinuation {
                    release = $0
                    notifyStarted.finish()
                }
            }
        }
        for await _ in started {}
        #expect(follows.pending.contains(tag))
        #expect(!(await follows.toggle(tag) {
            Issue.record("Concurrent toggle requested credentials")
            return auth
        }))
        follows.reset()
        release?.resume(returning: auth)
        #expect(!(await task.value))
        #expect(follows.states.isEmpty && follows.pending.isEmpty && follows.mutationRevision == 0)
    }

    @Test func idempotentSuccessAndMissingDeleteAreHandledAccordingToContract() async throws {
        let tag = try #require(PostHashtag("unknown"))
        let (api, auth) = try setup("already-followed")
        #expect(try await api.setHashtagFollow(tag, following: true, credentials: auth) == .accepted)
        let (missing, missingAuth) = try setup("delete-failed")
        await #expect(throws: OpenBookError.self) {
            try await missing.setHashtagFollow(tag, following: false, credentials: missingAuth)
        }
    }
}
