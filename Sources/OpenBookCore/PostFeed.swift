import Foundation
import Observation

public enum PostSource: Hashable, Sendable {
    case feed(PostEngine)
    case person(String)
    case mine
    case hashtag(PostHashtag)
    case collection(String)

    var path: String {
        switch self {
        case .feed: "/rest/v1/posts"
        case .mine: "/rest/v1/me/posts"
        case .person(let id): "/rest/v1/persons/\(id.lowercased())/posts"
        case .hashtag(let tag): "/rest/v1/hashtags/\(tag.name)/posts"
        case .collection(let id): "/rest/v1/collections/\(id.lowercased())/posts"
        }
    }
    var sort: String? {
        switch self {
        case .feed(let engine): engine.sort
        case .person: "postTimelineAt"
        case .mine, .hashtag: "postPublishedAt"
        case .collection: nil
        }
    }
    var query: [URLQueryItem] {
        var items: [URLQueryItem] = []
        if let sort { items = [.init(name: "sort", value: sort), .init(name: "direction", value: "desc")] }
        switch self {
        case .feed(let engine):
            items += [.init(name: "engine", value: engine.rawValue), .init(name: "limit", value: "20")]
        case .mine, .hashtag, .collection: items.append(.init(name: "limit", value: "20"))
        case .person: break
        }
        return items
    }
    var isCollectionOrHashtag: Bool {
        switch self {
        case .collection, .hashtag: true
        default: false
        }
    }

    func validate() throws {
        if case .person(let id) = self, UUID(uuidString: id) == nil {
            throw OpenBookError.message("Identificativo della persona non valido.")
        }
        if case .collection(let id) = self, UUID(uuidString: id) == nil {
            throw OpenBookError.message("Identificativo della collezione non valido.")
        }
    }
}

/// Shared loading and pagination for each post collection.
@MainActor @Observable
public final class PostFeed {
    public let source: PostSource
    public private(set) var timeline = PostTimeline()
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?
    public private(set) var needsRestart = false
    public private(set) var hashtagNotFound = false
    @ObservationIgnored private let api: APIClient

    public init(source: PostSource, api: APIClient = APIClient()) { self.source = source; self.api = api }

    @discardableResult
    public func load(reset: Bool, credentials: () async throws -> Credentials) async -> PostsPage? {
        guard !isLoading, reset || (timeline.hasNext && !needsRestart) else { return nil }
        isLoading = true
        hashtagNotFound = false
        if !needsRestart { errorMessage = nil }
        defer { isLoading = false }
        do {
            let credentials = try await credentials()
            try Task.checkCancellation()
            let page = try await api.posts(source: source, nextPage: reset ? nil : timeline.nextPage, credentials: credentials)
            try Task.checkCancellation()
            timeline.apply(page, replacing: reset)
            needsRestart = false
            errorMessage = nil
            return page
        } catch is CancellationError { }
        catch let error as URLError where error.code == .cancelled { }
        catch {
            if case OpenBookError.http(let status, _) = error {
                if [401, 403, 404].contains(status) { timeline.clear(); needsRestart = false }
                if case .feed = source, status == 503 {
                    errorMessage = "Il feed è temporaneamente indisponibile."
                    return nil
                }
                if source.isCollectionOrHashtag, status == 422, !reset {
                    needsRestart = true
                    errorMessage = "Il riferimento per continuare non è più disponibile. Ricarica dall’inizio."
                    return nil
                }
                if case .hashtag(let tag) = source, [404, 405, 410, 501].contains(status) {
                    timeline.clear()
                    hashtagNotFound = status == 404
                    errorMessage = "Il feed di \(tag.title) non è disponibile su questa istanza."
                    return nil
                }
            }
            errorMessage = error.localizedDescription
        }
        return nil
    }
}
