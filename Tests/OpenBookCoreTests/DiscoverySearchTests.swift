import Foundation
import Testing
@testable import OpenBookCore

@MainActor @Suite struct DiscoverySearchTests {
    @Test func rapidEditsSupersedeQueuedTermsAndIgnoreBoundaryWhitespace() async throws {
        let search = DiscoverySearch(debounce: .milliseconds(15))
        search.updateQuery("al")
        let queued = try #require(search.request)
        search.updateQuery(" al ")
        #expect(search.request == queued)
        search.updateQuery("alex")
        let latest = try #require(search.request)
        #expect(latest != queued)

        var lookups: [String] = []
        await search.load(queued) { lookups.append($0); return DiscoveryResults(profiles: [], hashtags: []) }
        await search.load(latest) { lookups.append($0); return DiscoveryResults(profiles: [], hashtags: []) }
        #expect(lookups == ["alex"])
        #expect(search.request == nil)
    }

    @Test func sameTermCanResumeAfterCloseWithoutAcceptingOldResponse() async throws {
        let search = DiscoverySearch(debounce: .zero)
        search.updateQuery("alex")
        let first = try #require(search.request)
        let (started, notifyStarted) = AsyncStream<Void>.makeStream()
        var release: CheckedContinuation<DiscoveryResults, Never>?
        let oldTask = Task {
            await search.load(first) { _ in
                await withCheckedContinuation {
                    release = $0
                    notifyStarted.finish()
                }
            }
        }
        for await _ in started { }

        search.cancelPending()
        #expect(search.query == "alex")
        #expect(search.request == nil)
        search.resume()
        let current = try #require(search.request)
        #expect(current != first)
        let profile = try reference()
        await search.load(current) { _ in DiscoveryResults(profiles: [profile], hashtags: []) }
        release?.resume(returning: DiscoveryResults(profiles: [], hashtags: []))
        await oldTask.value

        search.cancelPending()
        search.resume()
        #expect(search.request == nil)
        if case .results(let result) = search.state {
            #expect(result.profiles?.map(\.id) == [profile.id])
        } else {
            Issue.record("Expected the completed results to survive navigation.")
        }
    }

    @Test func explicitSearchAllowsOneCharacterAndErrorsRequireRetry() async throws {
        let search = DiscoverySearch()
        search.updateQuery(" a ")
        #expect(search.request == nil)
        search.submit()
        let invalid = try #require(search.request)
        await search.load(invalid) { term in
            #expect(term == "a")
            throw OpenBookError.http(422, "Termine troppo breve.")
        }
        search.resume()
        #expect(search.request == nil)
        if case .failure(let message) = search.state {
            #expect(message == "Termine troppo breve. (HTTP 422)")
        } else {
            Issue.record("Expected a validation error.")
        }
        search.submit()
        let retry = try #require(search.request)
        await search.load(retry) { _ in throw OpenBookError.http(404, "Risorsa non trovata.") }
        if case .unavailable = search.state {} else { Issue.record("Expected an unavailable endpoint.") }
    }

    @Test func unavailableHashtagSearchCanBeRetriedAfterServerUpgrade() async throws {
        let search = DiscoverySearch(debounce: .zero)
        search.updateQuery("#foto")
        let old = try #require(search.request)
        await search.load(old) { _ in DiscoveryResults(profiles: nil, hashtags: nil) }
        if case .unavailable = search.state {} else { Issue.record("Expected unavailable hashtag search.") }
        search.submit()
        let retry = try #require(search.request)
        await search.load(retry) { _ in DiscoveryResults(profiles: nil, hashtags: []) }
        if case .results(let result) = search.state {
            #expect(result.hashtags?.isEmpty == true)
        } else {
            Issue.record("An available empty hashtag search must be a result.")
        }
    }

    @Test(arguments: ["alex@social.example", " @alex@social.example ", "@alex@localhost", "@alex@node-1.social.example"])
    func submitAfterEmptySuggestionsResolvesOnlyOnce(_ handle: String) async throws {
        let search = DiscoverySearch(debounce: .zero)
        search.updateQuery(handle)
        let local = try #require(search.request)
        #expect(!local.resolve)
        await search.load(local) { _ in DiscoveryResults(profiles: [], hashtags: []) }
        #expect(search.canResolve)
        search.submit()
        let exact = try #require(search.request)
        #expect(exact.resolve)
        search.submit()
        #expect(search.request == exact)
        await search.load(exact) { term in
            #expect(term == handle.trimmingCharacters(in: .whitespaces))
            return DiscoveryResults(profiles: [], hashtags: [])
        }
        #expect(!search.canResolve)
        search.updateQuery("other@social.example")
        #expect(search.request?.resolve == false)
    }

    @Test func reopeningCancelledLookupOnlyResumesLocalSuggestions() async throws {
        let search = DiscoverySearch(debounce: .zero)
        search.updateQuery("@alex@social.example")
        let queued = try #require(search.request)
        search.submit()
        let submitted = try #require(search.request)
        #expect(submitted.resolve)
        search.cancelPending()
        search.resume()
        #expect(search.request?.resolve == false)
        for stale in [queued, submitted] {
            await search.load(stale) { _ in
                Issue.record("Cancelled search must not reach the server")
                return DiscoveryResults(profiles: [], hashtags: nil)
            }
        }
        #expect(search.canResolve)
    }

    @Test func submitSupersedesRunningSuggestions() async throws {
        let search = DiscoverySearch(debounce: .zero)
        search.updateQuery("@alex@social.example")
        let local = try #require(search.request)
        let profile = try reference()
        await search.load(local) { _ in
            search.submit()
            let exact = try #require(search.request)
            #expect(exact.resolve)
            await search.load(exact) { _ in DiscoveryResults(profiles: [profile], hashtags: nil) }
            return DiscoveryResults(profiles: [], hashtags: nil)
        }
        guard case .results(let results) = search.state else {
            Issue.record("Missing exact result")
            return
        }
        #expect(results.profiles?.first?.id == profile.id)
    }

    @Test(arguments: [true, false])
    func retryKeepsOriginalLookupMode(_ resolve: Bool) async throws {
        let search = DiscoverySearch(debounce: .zero)
        search.updateQuery("alex@social.example")
        if resolve { search.submit() }
        let first = try #require(search.request)
        #expect(first.resolve == resolve)
        await search.load(first) { _ in throw URLError(.timedOut) }
        search.retry()
        #expect(search.request?.resolve == resolve)
    }

    @Test(arguments: [
        "alex", "#tag", "@alex", "alex@", "@a@b@c", "a b@c.org", "https://example.org/@name", "#a@b.org",
        "@alex@social", "alex@social.", "alex@social..example", "alex@-social.example", "alex@social.example,"
    ])
    func ordinarySearchStaysLocal(_ term: String) {
        let search = DiscoverySearch()
        search.updateQuery(term)
        search.submit()
        #expect(search.request?.resolve == false)
    }

    private func reference() throws -> PersonReference {
        let url = try #require(Bundle.module.url(forResource: "search-profiles", withExtension: "json", subdirectory: "Fixtures"))
        let result = try JSONDecoder().decode(DiscoveryResults.self, from: Data(contentsOf: url))
        return try #require(result.profiles?.first)
    }
}
