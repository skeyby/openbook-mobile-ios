import Foundation
import Observation

public struct PersonBlock: Decodable, Equatable, Sendable {
    public let blocking: Bool
    public let blockedBy: Bool
    public var restricted: Bool { blocking || blockedBy }
}

/// Only the per-person endpoint can establish the incoming direction.
@MainActor @Observable
public final class PersonBlocks {
    public private(set) var pages = CollectionPages<PersonReference>()
    public private(set) var unsupported = false
    public private(set) var pending: Set<String> = []
    public private(set) var revision = 0
    private var incoming: Set<String> = []
    // A profile may be refreshed while the outgoing list is still being paged.
    @ObservationIgnored private var checkedSinceFirstPage: Set<String> = []
    private var outgoing: Set<String> = []
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var reads: [String: UUID] = [:]
    @ObservationIgnored private let api: APIClient

    public init(api: APIClient = APIClient()) { self.api = api }

    public func reset() {
        generation += 1
        revision += 1
        pages = CollectionPages()
        pending = []
        reads = [:]
        incoming = []
        checkedSinceFirstPage = []
        outgoing = []
        unsupported = false
    }

    public func blocking(_ id: String) -> Bool {
        outgoing.contains(id.lowercased())
    }

    public func restricted(_ id: String) -> Bool {
        blocking(id) || incoming.contains(id.lowercased())
    }

    public func canInteract(_ id: String) -> Bool {
        !restricted(id) && !pending.contains(id.lowercased())
    }

    public func load(reset: Bool, credentials: () async throws -> Credentials) async {
        let list = pages
        let session = generation
        guard !list.isLoading else { return }
        if reset { checkedSinceFirstPage.removeAll() }
        let loaded = await list.load(reset: reset) { next in
            let auth = try await credentials()
            try Task.checkCancellation()
            guard self.pages === list, session == self.generation else { throw CancellationError() }
            return try await self.api.blockedPeople(next: next, credentials: auth)
        }
        guard pages === list, session == generation, !Task.isCancelled else { return }
        guard loaded else {
            // A missing individual person or an expired cursor says nothing about server support.
            if reset, let status = list.status, [404, 405, 501].contains(status) { unsupported = true }
            return
        }
        unsupported = false
        let ids = Set(list.items.map { $0.id.lowercased() })
        // Preserve both newly blocked and newly unblocked accounts from individual reads.
        let listed = ids.subtracting(checkedSinceFirstPage)
        if list.next == nil {
            outgoing.formIntersection(checkedSinceFirstPage)
            checkedSinceFirstPage.removeAll()
        }
        outgoing.formUnion(listed)
    }

    public func refresh(id: String, credentials: () async throws -> Credentials) async {
        let key = id.lowercased()
        guard !unsupported, !pending.contains(key), UUID(uuidString: key) != nil else { return }
        let token = UUID()
        reads[key] = token
        defer { if reads[key] == token { reads[key] = nil } }
        do {
            let auth = try await credentials()
            try Task.checkCancellation()
            guard reads[key] == token else { return }
            let state = try await api.blockStatus(id: key, credentials: auth)
            guard !Task.isCancelled, reads[key] == token else { return }
            apply(state, to: key)
        } catch {
            // Status is optional on older instances. Never clear a known block on failure.
        }
    }

    public func set(_ blocking: Bool, id: String, viewerID: String?,
                    credentials: () async throws -> Credentials) async throws {
        let key = id.lowercased()
        guard let viewerID, let viewer = UUID(uuidString: viewerID),
              let target = UUID(uuidString: key), viewer != target, !unsupported,
              pending.insert(key).inserted else { throw OpenBookError.message(L10n.text("block.unavailable")) }
        let session = generation
        reads[key] = nil
        defer { if generation == session { pending.remove(key) } }
        let auth = try await credentials()
        try Task.checkCancellation()
        guard session == generation else { throw CancellationError() }
        let state = try await api.setBlock(id: key, blocking: blocking, credentials: auth)
        guard session == generation else { throw CancellationError() }
        apply(state, to: key)
        // Removing the page anchor invalidates the server cursor. Restart on next display.
        pages = CollectionPages()
        revision += 1
    }

    private func apply(_ value: PersonBlock, to key: String) {
        if pages.isLoading || pages.next != nil { checkedSinceFirstPage.insert(key) }
        if value.blockedBy { incoming.insert(key) } else { incoming.remove(key) }
        if value.blocking { outgoing.insert(key) } else { outgoing.remove(key) }
    }
}
