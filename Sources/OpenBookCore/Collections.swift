import Foundation
import Observation

public enum CollectionVisibility: String, Codable, CaseIterable, Identifiable, Sendable {
    case `private`, `public`
    public var id: String { rawValue }
    public var title: String { self == .private ? L10n.text("visibility.private") : L10n.text("collection.public") }
}

public enum CollectionItem: Hashable, Sendable {
    case post(String), person(String)

    var id: String {
        switch self {
        case .post(let id), .person(let id): id.lowercased()
        }
    }
    var resource: String {
        switch self {
        case .post: "posts"
        case .person: "persons"
        }
    }
    var parameter: URLQueryItem {
        .init(name: resource == "posts" ? "postId" : "personId", value: id)
    }
    public var postID: String? {
        if case .post = self { return id }
        return nil
    }
}

public enum CollectionSource: Hashable, Sendable {
    case mine(CollectionItem? = nil)
    case person(String)
}

public struct SavedCollection: Decodable, Identifiable, Sendable {
    public var id: String { collectionId }
    public let collectionId: String
    public let collectionName: String
    public let collectionDescription: String?
    public let collectionVisibility: String
    public let collectionOwner: PersonReference
    public internal(set) var collectionContainsItem: Bool?

    public func isOwned(by personID: String?) -> Bool {
        collectionOwner.id.lowercased() == personID?.lowercased()
    }
}

/// The server sends followStatus in the same object as PersonReference.
public struct CollectionPerson: Decodable, Identifiable, Sendable {
    public var id: String { person.id }
    public let person: PersonReference
    public let follow: Follow

    public init(from decoder: Decoder) throws {
        person = try PersonReference(from: decoder)
        follow = try Follow(from: decoder)
    }
}

public struct CollectionPage<Item: Identifiable & Sendable>: Sendable where Item.ID == String {
    public let items: [Item]
    public let next: URL?

    public init(items: [Item], next: URL?) {
        self.items = items
        self.next = next
    }
}

@MainActor @Observable
public final class CollectionPages<Item: Identifiable & Sendable> where Item.ID == String {
    public private(set) var items: [Item] = []
    public private(set) var next: URL?
    public private(set) var isLoading = false
    public private(set) var hasLoaded = false
    public private(set) var errorMessage: String?
    public private(set) var status: Int?
    public private(set) var retryFromStart = false
    @ObservationIgnored private var seenCursors: Set<String> = []

    public init() {}

    public func replaceIfPresent(_ item: Item) {
        if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item }
    }

    @discardableResult
    public func load(reset: Bool, fetch: (URL?) async throws -> CollectionPage<Item>) async -> Bool {
        guard !isLoading, reset || (next != nil && !retryFromStart) else { return false }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await fetch(reset ? nil : next)
            try Task.checkCancellation()
            if reset { items = []; seenCursors = [] }
            var ids = Set(items.map { $0.id.lowercased() })
            items.append(contentsOf: page.items.filter { ids.insert($0.id.lowercased()).inserted })
            next = nil
            if let link = page.next, let last = page.items.last, seenCursors.insert(last.id.lowercased()).inserted {
                next = link
            }
            hasLoaded = true
            errorMessage = nil
            status = nil
            retryFromStart = false
            return true
        } catch is CancellationError { }
        catch let error as URLError where error.code == .cancelled { }
        catch {
            guard !Task.isCancelled else { return false }
            status = nil
            if case OpenBookError.http(let code, _) = error {
                status = code
                if [401, 403, 404].contains(code) { items = []; next = nil; hasLoaded = false; seenCursors = [] }
            }
            errorMessage = error.localizedDescription
            retryFromStart = reset || !hasLoaded || status == 422
        }
        return false
    }

    public func confirmMembership(id: String, saved: Bool) where Item == SavedCollection {
        if let index = items.firstIndex(where: { $0.id == id }) { items[index].collectionContainsItem = saved }
    }
}

@MainActor @Observable
public final class CollectionMembership {
    private struct Bookmark {
        let value: Bool?
    }

    private var bookmarks: [String: Bookmark] = [:]
    private var removedPosts: [String: Set<String>] = [:]
    public private(set) var revision = 0
    public private(set) var pending: Set<CollectionItem> = []
    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var editing: Set<String> = []

    public init(api: APIClient = APIClient()) { self.api = api }

    public func reset() {
        generation += 1; revision += 1
        bookmarks = [:]; removedPosts = [:]; pending = []; editing = []
    }

    public func bookmark(for post: Post) -> Bool? {
        if let bookmark = bookmarks[post.id.lowercased()] { return bookmark.value }
        return post.postMyInteractions.postBookmarked
    }

    public func wasRemoved(postID: String, from collectionID: String) -> Bool {
        removedPosts[collectionID.lowercased()]?.contains(postID.lowercased()) == true
    }

    public func ingest(_ posts: [Post], collectionID: String? = nil, ifRevision expected: Int) {
        guard expected == revision else { return }
        for post in posts {
            let id = post.id.lowercased()
            guard !pending.contains(.post(id)) else { continue }
            if let collectionID { removedPosts[collectionID.lowercased()]?.remove(id) }
            if bookmarks[id] != nil, let value = post.postMyInteractions.postBookmarked {
                bookmarks[id] = Bookmark(value: value)
            }
        }
    }

    /// Reread the aggregate without repeating a membership write that may already have succeeded.
    public func refreshBookmark(postID: String, credentials: () async throws -> Credentials) async -> Bool {
        let id = postID.lowercased()
        let expected = revision
        let session = generation
        guard !pending.contains(.post(id)) else { return false }
        do {
            let auth = try await credentials()
            try check(session)
            let post = try await api.post(id: id, credentials: auth)
            try check(session)
            guard revision == expected, let value = post.postMyInteractions.postBookmarked else { return false }
            bookmarks[id] = Bookmark(value: value)
            revision += 1
            return true
        } catch { return false }
    }

    /// Returns false when removal succeeded but the aggregate bookmark could not be reread.
    public func set(_ saved: Bool, item: CollectionItem, collectionID: String,
                    credentials: () async throws -> Credentials) async throws -> Bool {
        let session = try begin(item)
        defer { end(item, session: session) }
        let auth = try await credentials()
        try check(session)
        do {
            try await api.setCollectionMembership(saved, item: item, collectionID: collectionID, credentials: auth)
        } catch {
            guard generation == session else { throw CancellationError() }
            if let id = item.postID {
                if case OpenBookError.http(let code, _) = error, (400..<500).contains(code) {
                    // A rejected write leaves the last confirmed state available.
                } else {
                    bookmarks[id] = Bookmark(value: nil)
                    revision += 1
                }
            }
            throw error
        }
        guard generation == session else { throw CancellationError() }
        guard let id = item.postID else { return true }
        let collectionID = collectionID.lowercased()
        if saved { removedPosts[collectionID]?.remove(id) }
        else { removedPosts[collectionID, default: []].insert(id) }
        bookmarks[id] = Bookmark(value: saved ? true : nil)
        revision += 1
        if saved { return true }
        let post = try? await api.post(id: id, credentials: auth)
        guard generation == session else { throw CancellationError() }
        if let value = post?.postMyInteractions.postBookmarked {
            bookmarks[id] = Bookmark(value: value)
            return true
        }
        return false
    }

    public func create(name: String, visibility: CollectionVisibility, item: CollectionItem?,
                       credentials: () async throws -> Credentials) async throws -> SavedCollection? {
        let session = try item.map(begin) ?? generation
        defer { if let item { end(item, session: session) } }
        let auth = try await credentials()
        try check(session)
        let created = try await api.createCollection(name: name, visibility: visibility, item: item, credentials: auth)
        guard generation == session else { throw CancellationError() }
        if let id = item?.postID { bookmarks[id] = Bookmark(value: true); revision += 1 }
        return created
    }

    public func update(_ collection: SavedCollection, description: String?, descriptionChanged: Bool,
                       visibility: CollectionVisibility?, personID: String?,
                       credentials: () async throws -> Credentials) async throws -> SavedCollection {
        let id = collection.id.lowercased()
        guard collection.isOwned(by: personID), editing.insert(id).inserted else {
            throw OpenBookError.message(L10n.text("collection.editDisabled"))
        }
        let session = generation
        defer { if session == generation { editing.remove(id) } }
        let auth = try await credentials()
        try check(session)
        let updated = try await api.updateCollection(id: id, description: description, descriptionChanged: descriptionChanged,
                                                     visibility: visibility, credentials: auth)
        guard session == generation else { throw CancellationError() }
        return updated
    }

    private func begin(_ item: CollectionItem) throws -> Int {
        guard pending.insert(item).inserted else { throw OpenBookError.message(L10n.text("edit.busy")) }
        revision += 1
        return generation
    }

    private func end(_ item: CollectionItem, session: Int) {
        if session == generation { pending.remove(item); revision += 1 }
    }

    private func check(_ session: Int) throws {
        try Task.checkCancellation()
        guard session == generation else { throw CancellationError() }
    }
}
