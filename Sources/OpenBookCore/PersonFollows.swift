import Foundation
import Observation

public enum FollowStatus: String, Sendable { case none, pending, accepted }

public struct Follow: Decodable, Sendable {
    public let followStatus: String
    public var status: FollowStatus? { FollowStatus(rawValue: followStatus) }
}

/// Outgoing relationships only; shared across profile views in the current session.
@MainActor @Observable
public final class PersonFollows {
    public private(set) var states: [String: Follow] = [:]
    public private(set) var pending: Set<String> = []
    public private(set) var errors: [String: String] = [:]
    public private(set) var revision = 0
    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private var generation = 0

    public init(api: APIClient = APIClient()) { self.api = api }

    public func reset() {
        generation += 1
        revision += 1
        states = [:]; pending = []; errors = [:]
    }

    public func clearRelationship(_ id: String) {
        revision += 1
        states[id.lowercased()] = Follow(followStatus: FollowStatus.none.rawValue)
        errors[id.lowercased()] = nil
    }

    public func ingest(_ members: [CollectionPerson], ifRevision expected: Int) {
        guard expected == revision else { return }
        for member in members {
            let id = member.id.lowercased()
            guard !pending.contains(id) else { continue }
            states[id] = member.follow
            errors[id] = nil
        }
    }

    public func seed(_ value: Follow, for personID: String) {
        let id = personID.lowercased()
        guard states[id] == nil, errors[id] == nil, !pending.contains(id) else { return }
        states[id] = value
    }

    public func load(personID: String, credentials: () async throws -> Credentials) async {
        let id = personID.lowercased()
        guard !pending.contains(id) else { return }
        let session = generation
        pending.insert(id); errors[id] = nil
        revision += 1
        defer { finish(id, session: session) }
        do {
            let credentials = try await credentials()
            try Task.checkCancellation()
            guard session == generation else { return }
            let value = try await api.follow(id: id, credentials: credentials)
            try Task.checkCancellation()
            guard session == generation else { return }
            states[id] = value
        } catch {
            guard session == generation else { return }
            states[id] = nil
            if !Task.isCancelled { errors[id] = error.localizedDescription }
        }
    }

    @discardableResult
    public func toggle(personID: String, currentPersonID: String?, credentials: () async throws -> Credentials) async -> Bool {
        let id = personID.lowercased()
        guard let currentPersonID, id != currentPersonID.lowercased(), !pending.contains(id),
              let status = states[id]?.status else { return false }
        let session = generation
        pending.insert(id); errors[id] = nil
        revision += 1
        defer { finish(id, session: session) }
        do {
            let credentials = try await credentials()
            try Task.checkCancellation()
            guard session == generation else { return false }
            let value = try await api.setFollow(id: id, following: status == .none, credentials: credentials)
            guard session == generation else { return false }
            states[id] = value
            return true
        } catch {
            guard session == generation else { return false }
            // Reconcile with GET before allowing another write, especially a pending remote PUT.
            states[id] = nil
            errors[id] = L10n.text("error.refreshStatus", error.localizedDescription)
            return false
        }
    }

    private func finish(_ id: String, session: Int) {
        guard session == generation else { return }
        pending.remove(id)
        revision += 1
    }
}
