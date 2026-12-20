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

    private func reference() throws -> PersonReference {
        let url = try #require(Bundle.module.url(forResource: "search-profiles", withExtension: "json", subdirectory: "Fixtures"))
        let result = try JSONDecoder().decode(DiscoveryResults.self, from: Data(contentsOf: url))
        return try #require(result.profiles?.first)
    }
}
