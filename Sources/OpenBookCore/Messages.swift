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
    public let messageShare: Share?

    public struct Share: Decodable, Sendable {
        public let shareType: String
        public let hashtagName: String?
    }

    public var attachmentLabel: String? {
        switch messageShare?.shareType {
        case "person": "Profilo condiviso"
        case "post": "Post condiviso"
        case "event": "Evento condiviso"
        case "hashtag": messageShare?.hashtagName.map { "#\($0)" } ?? "Hashtag condiviso"
        case nil: messageContent.isEmpty ? "Contenuto non disponibile" : nil
        default: "Contenuto condiviso"
        }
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
        case .invalidText: "Scrivi un messaggio di massimo 5.000 caratteri."
        case .uncertain: "Invio non confermato. Controlla la conversazione prima di riprovare per evitare duplicati."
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
