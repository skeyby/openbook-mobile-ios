import Foundation
import Observation

public enum HashtagFollowStatus: String, Decodable, Sendable {
    case none, accepted
}

public struct Hashtag: Decodable, Identifiable, Sendable {
    public let tag: PostHashtag
    public let followStatus: HashtagFollowStatus
    public let hashtagUsageCount: Int?
    public var id: String { tag.name }

    private enum CodingKeys: String, CodingKey {
        case hashtagName, followStatus, hashtagUsageCount
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let name = try values.decode(String.self, forKey: .hashtagName)
        guard let tag = PostHashtag(name), tag.name == name else {
            throw DecodingError.dataCorruptedError(forKey: .hashtagName, in: values, debugDescription: "Invalid canonical hashtag")
        }
        self.tag = tag
        followStatus = try values.decode(HashtagFollowStatus.self, forKey: .followStatus)
        hashtagUsageCount = try values.decodeIfPresent(Int.self, forKey: .hashtagUsageCount)
        if let hashtagUsageCount, hashtagUsageCount < 1 {
            throw DecodingError.dataCorruptedError(forKey: .hashtagUsageCount, in: values, debugDescription: "Invalid usage count")
        }
    }
}

/// Follow state is shared by search, the catalogue and tag details within one session.
@MainActor @Observable
public final class HashtagFollows {
    public private(set) var states: [PostHashtag: HashtagFollowStatus] = [:]
    public private(set) var pending: Set<PostHashtag> = []
    public private(set) var unavailable: Set<PostHashtag> = []
    public private(set) var errors: [PostHashtag: String] = [:]
    public private(set) var revision = 0
    public private(set) var mutationRevision = 0
    @ObservationIgnored private var lastChange: [PostHashtag: Int] = [:]
    @ObservationIgnored private var unconfirmed: [PostHashtag: HashtagFollowStatus] = [:]
    @ObservationIgnored private var resetRevision = 0
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let api: APIClient

    public init(api: APIClient = APIClient()) { self.api = api }

    public func reset() {
        generation += 1
        revision += 1
        resetRevision = revision
        mutationRevision = 0
        states = [:]
        pending = []
        unavailable = []
        errors = [:]
        lastChange = [:]
        unconfirmed = [:]
    }

    public func ingest(_ hashtags: [Hashtag], ifRevision expected: Int) {
        guard expected >= resetRevision else { return }
        for item in hashtags {
            let tag = item.tag
            guard !pending.contains(tag), (lastChange[tag] ?? 0) <= expected else { continue }
            confirm(item.followStatus, for: tag)
        }
    }

    public func load(_ tag: PostHashtag, includeDetail: Bool = false,
                     credentials: () async throws -> Credentials) async {
        guard !pending.contains(tag) else { return }
        let session = generation
        begin(tag)
        defer { finish(tag, session: session) }
        do {
            let auth = try await credentials()
            try Task.checkCancellation()
            guard session == generation else { return }
            let status: HashtagFollowStatus
            if includeDetail {
                do {
                    status = try await api.hashtag(tag, credentials: auth).followStatus
                } catch let OpenBookError.http(code, _) where [404, 405, 410, 501].contains(code) {
                    // Unknown tags and servers with only the follow endpoints both need this read.
                    try Task.checkCancellation()
                    guard session == generation else { return }
                    status = try await api.hashtagFollow(tag, credentials: auth)
                }
            } else {
                status = try await api.hashtagFollow(tag, credentials: auth)
            }
            try Task.checkCancellation()
            guard session == generation else { return }
            confirm(status, for: tag)
        } catch {
            guard session == generation, !Task.isCancelled, !(error is CancellationError) else { return }
            states[tag] = nil
            if case OpenBookError.http(let code, _) = error, [404, 405, 410, 501].contains(code) {
                unavailable.insert(tag)
            } else {
                unavailable.remove(tag)
                errors[tag] = error.localizedDescription
            }
        }
    }

    @discardableResult
    public func toggle(_ tag: PostHashtag, credentials: () async throws -> Credentials) async -> Bool {
        guard !pending.contains(tag), let status = states[tag] else { return false }
        let session = generation
        begin(tag)
        defer { finish(tag, session: session) }
        do {
            let auth = try await credentials()
            try Task.checkCancellation()
            guard session == generation else { return false }
            let value = try await api.setHashtagFollow(tag, following: status == .none, credentials: auth)
            guard session == generation else { return false }
            states[tag] = value
            unavailable.remove(tag)
            unconfirmed.removeValue(forKey: tag)
            mutationRevision += 1
            return true
        } catch {
            guard session == generation else { return false }
            states[tag] = nil
            unconfirmed[tag] = status
            errors[tag] = "\(error.localizedDescription) Aggiorna lo stato prima di riprovare."
            return false
        }
    }

    private func begin(_ tag: PostHashtag) {
        pending.insert(tag)
        errors[tag] = nil
        revision += 1
        lastChange[tag] = revision
    }

    private func confirm(_ status: HashtagFollowStatus, for tag: PostHashtag) {
        states[tag] = status
        unavailable.remove(tag)
        errors[tag] = nil
        if let previous = unconfirmed.removeValue(forKey: tag) {
            revision += 1
            lastChange[tag] = revision
            if previous != status { mutationRevision += 1 }
        }
    }

    private func finish(_ tag: PostHashtag, session: Int) {
        guard session == generation else { return }
        pending.remove(tag)
        revision += 1
        lastChange[tag] = revision
    }
}
