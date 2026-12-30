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
        public let resolve: Bool
    }

    public private(set) var query = ""
    public private(set) var state: State = .idle
    public private(set) var request: Request?
    private let debounce: Duration
    private var submittedAddress = false

    public var canResolve: Bool {
        !submittedAddress && Self.isAddress(term)
    }

    nonisolated static func isAddress(_ term: String) -> Bool {
        guard term.utf8.count <= 2048,
              let match = term.wholeMatch(of: #/@?[^@\s/:?#]+@([A-Za-z0-9.-]+)/#) else { return false }
        let domain = match.1
        guard domain.count <= 253, domain.contains(".") || domain.lowercased() == "localhost" else { return false }
        return domain.split(separator: ".", omittingEmptySubsequences: false).allSatisfy {
            (1...63).contains($0.count) && $0.first != "-" && $0.last != "-"
        }
    }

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
        submittedAddress = false
        request = Request(term: term, delay: debounce, resolve: false)
    }

    public func submit() {
        guard !term.isEmpty, request?.resolve != true else { return }
        let resolve = Self.isAddress(term)
        switch state {
        case .loading, .results:
            guard resolve && !submittedAddress else { return }
        default: break
        }
        submittedAddress = resolve
        startImmediateSearch()
    }

    public func retry() {
        switch state {
        case .failure, .unavailable: startImmediateSearch()
        default: break
        }
    }

    private func startImmediateSearch() {
        state = .idle
        request = Request(term: term, delay: .zero, resolve: submittedAddress)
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
