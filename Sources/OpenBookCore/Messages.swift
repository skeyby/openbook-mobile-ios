import Foundation
import Observation

public struct Conversation: Decodable, Identifiable, Sendable {
    public let conversationId: UUID
    public var id: String { conversationId.uuidString.lowercased() }
    public let conversationType: String
    public let conversationParticipants: [PersonReference]
    public let conversationUnread: Bool
    public let conversationLastReadMessageId: UUID?
    public let conversationCanSend: Bool
    public let conversationLastMessage: PrivateMessage?

    public var canSend: Bool {
        conversationCanSend && !conversationParticipants.contains(where: \.isDeleted)
    }

    public func recipient(for account: String) -> PersonReference? {
        guard conversationType == "individual", conversationParticipants.count == 2,
              conversationParticipants.contains(where: { $0.id.lowercased() == account.lowercased() }) else { return nil }
        return conversationParticipants.first { $0.id.lowercased() != account.lowercased() }
    }
}

public struct PrivateMessage: Decodable, Identifiable, Sendable {
    public let messageId: UUID
    public var id: String { messageId.uuidString.lowercased() }
    public let messageConversationId: UUID
    public let messageAuthor: PersonReference
    public let messageContent: String
    public let messagePublishedAt: String
    public let messageReceivedAt: String
    public let messageShare: MessageShare?

    public var attachmentLabel: String? {
        messageShare?.title ?? (messageContent.isEmpty ? L10n.text("content.unavailable") : nil)
    }
}

public enum MessageShare: Codable, Hashable, Sendable {
    case person(UUID), post(UUID), event(UUID), hashtag(PostHashtag), unavailable

    public var title: String {
        switch self {
        case .person: L10n.text("share.profile")
        case .post: L10n.text("share.post")
        case .event: L10n.text("share.event")
        case .hashtag(let tag): tag.title
        case .unavailable: L10n.text("content.unavailable")
        }
    }

    private enum Key: CodingKey { case shareType, personId, postId, eventId, hashtagName }

    public init(from decoder: Decoder) throws {
        self = .unavailable
        guard let fields = try? decoder.container(keyedBy: Key.self) else { return }
        switch try? fields.decode(String.self, forKey: .shareType) {
        case "person":
            if let id = try? fields.decode(UUID.self, forKey: .personId) { self = .person(id) }
        case "post":
            if let id = try? fields.decode(UUID.self, forKey: .postId) { self = .post(id) }
        case "event":
            if let id = try? fields.decode(UUID.self, forKey: .eventId) { self = .event(id) }
        case "hashtag":
            if let name = try? fields.decode(String.self, forKey: .hashtagName),
               let tag = PostHashtag(name), tag.name == name { self = .hashtag(tag) }
        default: break
        }
    }

    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: Key.self)
        let pair: (String, Key, String)
        switch self {
        case .person(let id): pair = ("person", .personId, id.uuidString.lowercased())
        case .post(let id): pair = ("post", .postId, id.uuidString.lowercased())
        case .event(let id): pair = ("event", .eventId, id.uuidString.lowercased())
        case .hashtag(let tag): pair = ("hashtag", .hashtagName, tag.name)
        case .unavailable: throw OpenBookError.message(L10n.text("share.unavailable"))
        }
        try fields.encode(pair.0, forKey: .shareType)
        try fields.encode(pair.2, forKey: pair.1)
    }
}

/// Keep protected content and its media out of the preview entirely.
public struct SharedPostPreview: Sendable {
    public let author: PersonReference
    public let published: Date?
    public let language: String?
    public let body: Body

    public enum Body: Sendable {
        case warning(String)
        case content(title: String?, excerpt: AttributedString, emojis: [String: URL]?, image: Media?, attachments: Int)
    }

    public init(_ post: Post) {
        author = post.postAuthor
        published = PostTimestamp.date(from: post.postPublishedAt)
        language = post.postLanguage
        if post.postCW {
            let warning = post.postCWText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            body = .warning(warning.isEmpty ? L10n.text("warning.title") : warning)
            return
        }
        let media = post.postAttachments ?? []
        body = .content(title: post.postName, excerpt: Self.excerpt(post.postContent),
                        emojis: post.postCustomEmojis,
                        image: media.first { $0.mediaMimeType.hasPrefix("image/") }, attachments: media.count)
    }

    /// The entire card is one navigation target, including inline links.
    public static func excerpt(_ source: String) -> AttributedString {
        var result = AttributedString()
        for block in PostMarkdown(String(source.prefix(600))).blocks.prefix(4) {
            if !result.characters.isEmpty { result.append(AttributedString("\n")) }
            result.append(block.text)
        }
        result.link = nil
        return result
    }
}

public enum MessagePage: Sendable {
    case latest
    case older(URL)
    case newer(UUID)
    case continuation(URL)
}

public enum MessageRecipient: Hashable, Sendable {
    case person(UUID)
    case conversation(UUID)
}

public enum MessageSendError: LocalizedError {
    case invalidText, uncertain

    public var errorDescription: String? {
        switch self {
        case .invalidText: L10n.text("messages.length")
        case .uncertain: L10n.text("messages.unconfirmed")
        }
    }
}

@MainActor @Observable
public final class MessageHistory {
    public private(set) var messages: [PrivateMessage] = []
    public private(set) var older: URL?
    @ObservationIgnored public private(set) var fetching = false
    public private(set) var loading = false
    public private(set) var error: String?
    public private(set) var needsRestart = false
    public private(set) var accessLost = false
    private var revision = 0
    private var seenOlder = Set<URL>()
    private var dayStarts: [UUID: Date] = [:]

    public init() {}

    public func load(previous: Bool = false, restart: Bool = false, silent: Bool = false,
                     fetch: (MessagePage) async throws -> CollectionPage<PrivateMessage>) async {
        guard !fetching, !needsRestart || restart else { return }
        let request: MessagePage
        if previous {
            guard let older else { return }
            request = .older(older)
        } else if !restart, let last = messages.last {
            request = .newer(last.messageId)
        } else {
            request = .latest
        }
        let loadRevision = revision
        fetching = true
        if !silent { loading = true }
        defer {
            fetching = false
            if !silent { loading = false }
        }
        do {
            let firstBeforeLoad = messages.first
            var page = try await fetch(request)
            try Task.checkCancellation()
            guard loadRevision == revision else { return }
            if !restart, !previous, page.items.isEmpty, error == nil { return }
            var ids = restart ? Set<UUID>() : Set(messages.map(\.messageId))
            var batch = page.items.filter { ids.insert($0.messageId).inserted }
            if case .newer = request {
                var visited = Set<URL>()
                while let link = page.next, !page.items.isEmpty, visited.insert(link).inserted {
                    page = try await fetch(.continuation(link))
                    try Task.checkCancellation()
                    guard loadRevision == revision else { return }
                    let added = page.items.filter { ids.insert($0.messageId).inserted }
                    if added.isEmpty { break }
                    batch += added
                }
                if !batch.isEmpty {
                    updateDays(batch, following: messages.last)
                    messages.append(contentsOf: batch)
                }
            } else {
                if !previous {
                    messages = []
                    dayStarts = [:]
                    seenOlder = []
                }
                if previous, let firstBeforeLoad {
                    updateDays(batch + [firstBeforeLoad], following: nil)
                } else {
                    updateDays(batch, following: nil)
                }
                messages.insert(contentsOf: batch, at: 0)
                older = nil
                if !batch.isEmpty, let next = page.next, seenOlder.insert(next).inserted { older = next }
            }
            if error != nil { error = nil }
            if needsRestart { needsRestart = false }
            if accessLost { accessLost = false }
        } catch is CancellationError { }
        catch let failure as URLError where failure.code == .cancelled { }
        catch {
            guard loadRevision == revision, !Task.isCancelled else { return }
            if case OpenBookError.http(let status, _) = error {
                needsRestart = status == 422
                if [401, 403, 404, 410].contains(status) {
                    clear()
                    accessLost = true
                }
            }
            self.error = error.localizedDescription
        }
    }

    public func advancesReadPosition(to id: UUID, after position: UUID?, account: String) -> Bool {
        guard let index = messages.firstIndex(where: { $0.messageId == id }),
              messages[index].messageAuthor.id.lowercased() != account.lowercased() else { return false }
        guard let position, let previous = messages.firstIndex(where: { $0.messageId == position }) else { return true }
        return index > previous
    }

    private func updateDays(_ batch: [PrivateMessage], following previous: PrivateMessage?) {
        guard !batch.isEmpty else { return }
        var previousDate = previous.flatMap { PostTimestamp.date(from: $0.messageReceivedAt) }
        for message in batch {
            guard let date = PostTimestamp.date(from: message.messageReceivedAt) else { continue }
            let sameDay = previousDate.map { Calendar.current.isDate(date, inSameDayAs: $0) } ?? false
            dayStarts[message.messageId] = sameDay ? nil : date
            previousDate = date
        }
    }

    public func daySeparator(for message: PrivateMessage) -> Date? {
        dayStarts[message.messageId]
    }

    public func clear() {
        revision += 1
        needsRestart = false
        error = nil
        accessLost = false
        dayStarts = [:]
        messages = []
        older = nil
        seenOlder = []
    }
}

extension CollectionPage where Item == Conversation {
    @MainActor public func mergingOlderConversations(from pages: CollectionPages<Conversation>) -> Self {
        guard next != nil, let boundary = items.last,
              let index = pages.items.firstIndex(where: { $0.id == boundary.id }) else { return self }
        let older = pages.items.dropFirst(index + 1)
        return CollectionPage(items: items + older, next: pages.next)
    }
}

extension CollectionPages where Item == Conversation {
    /// Discard stale send permissions and in-flight reads. Preserve chat IDs for existing drafts.
    public func afterBlockChange(personID: String, viewer: String, chatIDs: inout [UUID: UUID]) -> CollectionPages<Conversation> {
        guard isLoading || items.contains(where: {
            $0.recipient(for: viewer)?.id.lowercased() == personID.lowercased()
        }) else { return self }
        for chat in items {
            if let person = chat.recipient(for: viewer), let id = UUID(uuidString: person.id) {
                chatIDs[id] = chat.conversationId
            }
        }
        return CollectionPages()
    }
}
