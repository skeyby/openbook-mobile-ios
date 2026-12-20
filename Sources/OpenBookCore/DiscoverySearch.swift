import Foundation
import Observation

public struct DiscoveryResults: Decodable, Sendable {
    public let profiles: [PersonReference]?
    public let hashtags: [Hashtag]?

    public init(profiles: [PersonReference]?, hashtags: [Hashtag]?) {
        self.profiles = profiles
        self.hashtags = hashtags
    }

    private enum CodingKeys: String, CodingKey { case profiles, hashtags }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        profiles = try values.decodeIfPresent([PersonReference].self, forKey: .profiles)
        hashtags = try values.decodeIfPresent([Hashtag].self, forKey: .hashtags)
        guard profiles != nil || hashtags != nil else {
            throw DecodingError.dataCorruptedError(forKey: .profiles, in: values, debugDescription: "Missing search results")
        }
    }
}

@MainActor @Observable
public final class DiscoverySearch {
    public enum State {
        case idle, loading, results(DiscoveryResults), unavailable, failure(String)
    }

    public struct Request: Equatable, Sendable {
        fileprivate let id = UUID()
        fileprivate let term: String
        fileprivate let delay: Duration
    }

    public private(set) var query = ""
    public private(set) var state: State = .idle
    public private(set) var request: Request?
    private let debounce: Duration

    public init(debounce: Duration = .milliseconds(300)) {
        self.debounce = debounce
    }

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    public func updateQuery(_ query: String) {
        let previousTerm = term
        self.query = query
        guard term != previousTerm else { return }
        request = nil
        state = .idle
        resume()
    }

    public func resume() {
        guard case .idle = state, request == nil, term.count >= 2 else { return }
        request = Request(term: term, delay: debounce)
    }

    public func submit() {
        guard !term.isEmpty else { return }
        switch state {
        case .loading, .results: return
        case .idle, .unavailable, .failure:
            state = .idle
            request = Request(term: term, delay: .zero)
        }
    }

    public func cancelPending() {
        guard request != nil else { return }
        request = nil
        state = .idle
    }

    public func load(_ request: Request, lookup: (String) async throws -> DiscoveryResults) async {
        guard self.request == request else { return }
        defer { if self.request == request { self.request = nil } }
        do {
            try await Task.sleep(for: request.delay)
            try Task.checkCancellation()
            guard self.request == request else { return }
            state = .loading
            let results = try await lookup(request.term)
            try Task.checkCancellation()
            guard self.request == request else { return }
            if results.profiles == nil && results.hashtags == nil {
                state = .unavailable
            } else {
                state = .results(results)
            }
        } catch {
            guard self.request == request else { return }
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                state = .idle
            } else if case OpenBookError.http(let status, _) = error, [404, 405, 410, 501].contains(status) {
                state = .unavailable
            } else {
                state = .failure(error.localizedDescription)
            }
        }
    }
}
