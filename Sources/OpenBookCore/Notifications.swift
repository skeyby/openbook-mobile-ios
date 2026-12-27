import Foundation
import Observation

public struct InboxNotification: Decodable, Identifiable, Sendable {
    public enum Destination: Decodable, Equatable, Sendable {
        case post(String, commentID: String?)
        case person(String)
        case message(conversation: UUID, message: UUID)

        private enum CodingKeys: String, CodingKey { case postId, commentId, personId, conversationId, messageId }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            let post = try values.decodeIfPresent(UUID.self, forKey: .postId)
            let comment = try values.decodeIfPresent(UUID.self, forKey: .commentId)
            let person = try values.decodeIfPresent(UUID.self, forKey: .personId)
            if values.contains(.conversationId) || values.contains(.messageId) {
                guard post == nil, person == nil, comment == nil else {
                    throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Ambiguous notification destination."))
                }
                self = .message(conversation: try values.decode(UUID.self, forKey: .conversationId),
                                message: try values.decode(UUID.self, forKey: .messageId))
            } else if let post, person == nil {
                self = .post(post.uuidString.lowercased(), commentID: comment?.uuidString.lowercased())
            } else if let person, post == nil, comment == nil {
                self = .person(person.uuidString.lowercased())
            } else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown notification destination."))
            }
        }
    }

    public var id: String { notificationId }
    public let notificationId: String
    public let notificationType: String
    public let notificationCreatedAt: String?
    public let notificationRead: Bool
    public let notificationMessage: String
    public let notificationActor: PersonReference?
    public let notificationTarget: Destination?

    // A direct-message notification can be reused for a newer message.
    fileprivate var readKey: String {
        if case .message(_, let message) = notificationTarget { return id + "/" + message.uuidString }
        return id
    }

    public var actorLabel: String? {
        guard let actor = notificationActor, !actor.isDeleted else { return nil }
        // Account moves can identify the sender by handle and name a second account.
        if notificationMessage.contains(actor.handle) { return actor.handle }
        let name = actor.personName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, notificationMessage.contains(name) else { return nil }
        return name
    }

    private enum CodingKeys: String, CodingKey {
        case notificationId, notificationType, notificationCreatedAt, notificationRead
        case notificationMessage, notificationActor, notificationTarget
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        notificationId = try values.decode(UUID.self, forKey: .notificationId).uuidString.lowercased()
        notificationType = try values.decode(String.self, forKey: .notificationType)
        notificationCreatedAt = try values.decodeIfPresent(String.self, forKey: .notificationCreatedAt)
        notificationRead = try values.decode(Bool.self, forKey: .notificationRead)
        notificationMessage = try values.decode(String.self, forKey: .notificationMessage)
        notificationActor = try? values.decodeIfPresent(PersonReference.self, forKey: .notificationActor)
        let target = try? values.decodeIfPresent(Destination.self, forKey: .notificationTarget)
        if case .person(let id) = target, let actor = notificationActor, actor.isDeleted, actor.id.lowercased() == id {
            notificationTarget = nil
        } else {
            notificationTarget = target
        }
    }
}

@MainActor @Observable
public final class NotificationInbox {
    public private(set) var pages = CollectionPages<InboxNotification>()
    public private(set) var unreadCount: Int?
    public private(set) var isMarkingRead = false
    public private(set) var writeError: String?
    private var confirmedRead: Set<String> = []
    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var readRevision = 0
    @ObservationIgnored private var countRequest: UUID?
    @ObservationIgnored private var lastCountAttempt: ContinuousClock.Instant?
    @ObservationIgnored private var countUnavailable = false

    public init(api: APIClient = APIClient()) { self.api = api }

    public func reset() {
        generation += 1
        readRevision = 0
        pages = CollectionPages()
        unreadCount = nil
        isMarkingRead = false
        writeError = nil
        confirmedRead = []
        countRequest = nil
        lastCountAttempt = nil
        countUnavailable = false
    }

    /// Restart pagination and polling without discarding acknowledged or in-flight reads.
    public func invalidateAfterBlock() {
        readRevision += 1
        pages = CollectionPages()
        unreadCount = nil
        countRequest = nil
        lastCountAttempt = nil
    }

    public func isRead(_ notification: InboxNotification) -> Bool {
        notification.notificationRead || confirmedRead.contains(notification.readKey)
    }

    public func load(reset: Bool, credentials: () async throws -> Credentials) async {
        guard !isMarkingRead else { return }
        let session = generation
        let revision = readRevision
        let loaded = await pages.load(reset: reset) { next in
            let auth = try await credentials()
            try check(session)
            let page = try await api.notifications(next: next, credentials: auth)
            try check(session)
            guard revision == readRevision else { throw CancellationError() }
            return page
        }
        // Opening the inbox can detect an instance upgrade even after polling found no endpoint.
        if loaded, session == generation, countUnavailable {
            countUnavailable = false
            lastCountAttempt = nil
            await refreshCount(credentials: credentials)
        }
    }

    public func poll(credentials: () async throws -> Credentials) async {
        let session = generation
        var firstProbe = true
        while !Task.isCancelled, session == generation {
            if firstProbe || !countUnavailable {
                if let lastCountAttempt {
                    let elapsed = lastCountAttempt.duration(to: .now)
                    if elapsed < .seconds(60) {
                        do { try await Task.sleep(for: .seconds(60) - elapsed) } catch { return }
                        continue
                    }
                }
                firstProbe = false
                await refreshCount(credentials: credentials)
            }
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
        }
    }

    public func refreshCount(replacing: Bool = false, credentials: () async throws -> Credentials) async {
        guard replacing || countRequest == nil else { return }
        let session = generation
        let request = UUID()
        countRequest = request
        lastCountAttempt = .now
        defer { if countRequest == request { countRequest = nil } }
        do {
            let auth = try await credentials()
            try check(session)
            guard countRequest == request else { return }
            let count = try await api.unreadNotificationCount(credentials: auth)
            try check(session)
            guard countRequest == request else { return }
            unreadCount = count
            countUnavailable = false
        } catch {
            guard countRequest == request, !Task.isCancelled else { return }
            if case OpenBookError.http(let status, _) = error {
                countUnavailable = [404, 405, 410, 501].contains(status)
                if countUnavailable || status == 401 || status == 403 { unreadCount = nil }
            }
        }
    }

    public func markRead(_ notification: InboxNotification, credentials: () async throws -> Credentials) async {
        guard !isRead(notification) else { return }
        await markRead(notification: notification, credentials: credentials)
    }

    public func markAllRead(credentials: () async throws -> Credentials) async {
        await markRead(notification: nil, credentials: credentials)
    }

    private func markRead(notification: InboxNotification?, credentials: () async throws -> Credentials) async {
        let session = generation
        guard await acknowledgeRead(notification: notification, credentials: credentials), session == generation else { return }
        await refreshCount(replacing: true, credentials: credentials)
    }

    private func acknowledgeRead(notification: InboxNotification?, credentials: () async throws -> Credentials) async -> Bool {
        guard !isMarkingRead else { return false }
        let session = generation
        isMarkingRead = true
        writeError = nil
        defer { if session == generation { isMarkingRead = false } }
        do {
            let auth = try await credentials()
            try check(session)
            try await api.markNotificationsRead(id: notification?.id, credentials: auth)
            guard session == generation else { return false }
            if let notification { confirmedRead.insert(notification.readKey) }
            else {
                readRevision += 1
                confirmedRead.formUnion(pages.items.map(\.readKey))
                unreadCount = 0
            }
            return true
        } catch is CancellationError { }
        catch {
            if session == generation { writeError = L10n.text("notifications.readFailed", error.localizedDescription) }
        }
        return false
    }

    private func check(_ session: Int) throws {
        try Task.checkCancellation()
        guard session == generation else { throw CancellationError() }
    }
}
