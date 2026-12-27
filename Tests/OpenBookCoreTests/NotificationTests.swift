import Foundation
import Testing
@testable import OpenBookCore

private let notificationID = "01900000-0000-7000-8000-000000000001"
private let notificationPost = "01900000-0000-7000-8000-000000000002"
private let notificationComment = "01900000-0000-7000-8000-000000000003"
private let inboxPath = "/rest/v1/me/notifications"

private final class NotificationProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        #expect(request.value(forHTTPHeaderField: "Accept-Language") == L10n.bundle.preferredLocalizations.first)
        do {
            let (status, data, headers) = try response()
            let reply = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
            client?.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }

    private func response() throws -> (Int, Data, [String: String]) {
        let url = request.url!
        let credential = request.value(forHTTPHeaderField: "Authorization")
        let mode = request.value(forHTTPHeaderField: "X-Notification-Test")
        guard url.host == "example.org", ["Bearer fixture", "Bearer stale", "Bearer upgraded"].contains(credential) else {
            return (401, Data(), [:])
        }
        if request.httpMethod == "PATCH", [inboxPath, "\(inboxPath)/\(notificationID)"].contains(url.path) {
            guard request.value(forHTTPHeaderField: "Content-Type") == "application/json",
                  try patchBody() == #"{"notificationRead":true}"# else { return (422, Data(), [:]) }
            return (mode == "missing" ? 404 : 204, Data(), [:])
        }
        if url.path == inboxPath + "/unread-count" {
            if credential != "Bearer upgraded", let mode, let status = Int(mode) {
                return (status, Data(#"{"title":"Unavailable"}"#.utf8), [:])
            }
            let count = credential == "Bearer stale" ? 9 : 2
            return (200, Data("{\"notificationUnreadCount\":\(count)}".utf8), [:])
        }
        if url.path == "/rest/v1/posts" {
            if mode == "503" {
                return (503, Data(#"{"title":"Service Unavailable","status":503}"#.utf8), [:])
            }
            let fixture = Bundle.module.url(forResource: "posts-timeline", withExtension: "json", subdirectory: "Fixtures")!
            var posts = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as! [[String: Any]]
            for index in posts.indices {
                if var interactions = posts[index]["postMyInteractions"] as? [String: Any] {
                    interactions.removeValue(forKey: "postBookmarked")
                    posts[index]["postMyInteractions"] = interactions
                }
            }
            return (200, try JSONSerialization.data(withJSONObject: posts), [:])
        }
        if url.path == inboxPath {
            if let mode, let status = Int(mode), status >= 400, credential != "Bearer upgraded" {
                return (status, Data(), [:])
            }
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard query.contains(.init(name: "limit", value: "20")) else { return (422, Data(), [:]) }
            if query.contains(.init(name: "after", value: notificationID)) {
                return (mode == "expired" ? 422 : 200, Data("[]".utf8), [:])
            }
            let fixture = Bundle.module.url(forResource: "notifications", withExtension: "json", subdirectory: "Fixtures")!
            let path = mode == "foreign" ? "https://elsewhere.example\(inboxPath)" : ""
            let examples = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as! [Any]
            var page = Array(examples.prefix(1))
            var headers = ["Link": "<\(path)?limit=20&after=\(notificationID)>; rel=\"next\""]
            if mode == "localized", var item = page.first as? [String: Any] {
                headers["Content-Language"] = "fi"
                headers["Vary"] = "Authorization, Accept-Language"
                item["notificationMessage"] = "Alex kommentoi julkaisuasi."
                page[0] = item
            }
            return (200, try JSONSerialization.data(withJSONObject: page), headers)
        }
        return (404, Data(), [:])
    }

    private func patchBody() throws -> String {
        if let data = request.httpBody { return String(decoding: data, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        let decoded = try JSONSerialization.jsonObject(with: stream)
        return String(decoding: try JSONSerialization.data(withJSONObject: decoded, options: [.sortedKeys]), as: UTF8.self)
    }
}

@MainActor @Suite struct NotificationTests {
    private func credentials(token value: String = "fixture") throws -> Credentials {
        let token = try JSONDecoder().decode(TokenResponse.self, from: Data("{\"access_token\":\"\(value)\",\"token_type\":\"Bearer\",\"expires_in\":3600}".utf8))
        return try Credentials(instance: Instance("https://example.org"), clientID: "test", token: token)
    }

    private func api(_ mode: String = "normal") -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NotificationProtocol.self]
        configuration.httpAdditionalHeaders = ["X-Notification-Test": mode]
        return APIClient(session: URLSession(configuration: configuration))
    }

    @Test func listFollowsServerLinkAndDecodesTheExactCommentDestination() async throws {
        let auth = try credentials()
        let api = api()
        let first = try await api.notifications(credentials: auth)
        let item = try #require(first.items.first)
        #expect(item.id == notificationID && !item.notificationRead)
        #expect(item.notificationTarget == .post(notificationPost, commentID: notificationComment))
        let next = try #require(first.next)
        let last = try await api.notifications(next: next, credentials: auth)
        #expect(last.items.isEmpty && last.next == nil)
    }

    @Test func serverLanguageDoesNotOverrideAppLanguageOrPagination() async throws {
        let auth = try credentials()
        let client = api("localized")
        let first = try await client.notifications(credentials: auth)
        #expect(first.items.first?.notificationMessage == "Alex kommentoi julkaisuasi.")
        let next = try #require(first.next)
        let last = try await client.notifications(next: next, credentials: auth)
        #expect(last.items.isEmpty && last.next == nil)
    }

    @Test func deletedActorLosesOnlyItsProfileLink() throws {
        let payload = #"""
        {
          "notificationId": "\#(notificationID)", "notificationType": "newFollower",
          "notificationRead": false, "notificationMessage": "Utente cancellato",
          "notificationActor": {"personId": "\#(notificationPost)", "personStatus": "deleted",
            "personName": "Deleted user", "personUsername": "", "personDomain": ""},
          "notificationTarget": {"personId": "\#(notificationPost)"}
        }
        """#
        let item = try JSONDecoder().decode(InboxNotification.self, from: Data(payload.utf8))
        #expect(item.notificationActor?.isDeleted == true)
        #expect(item.actorLabel == nil && item.notificationTarget == nil)
        let other = payload.replacingOccurrences(of: #""notificationTarget": {"personId""#, with: #""notificationTarget": {"postId""#)
        let post = try JSONDecoder().decode(InboxNotification.self, from: Data(other.utf8))
        #expect(post.notificationTarget == .post(notificationPost, commentID: nil))
    }

    @Test func privateShareIsNeverRoutedAsAPost() throws {
        let fixture = try #require(Bundle.module.url(forResource: "notifications", withExtension: "json", subdirectory: "Fixtures"))
        let items = try JSONDecoder().decode([InboxNotification].self, from: Data(contentsOf: fixture))
        let share = try #require(items.first { $0.notificationType == "contentShared" })
        let chat = try #require(UUID(uuidString: "01900000-0000-7000-8000-000000000005"))
        let message = try #require(UUID(uuidString: "01900000-0000-7000-8000-000000000006"))
        #expect(share.notificationTarget == .message(conversation: chat, message: message))
        #expect(!share.notificationMessage.isEmpty)
    }

    @Test func reusedNotificationIDDoesNotHideNewMessages() async throws {
        func notification(_ message: String) throws -> InboxNotification {
            let json = #"{"notificationId":"\#(notificationID)","notificationType":"directMessage","notificationRead":false,"notificationMessage":"Ciao","notificationTarget":{"conversationId":"\#(notificationPost)","messageId":"\#(message)"}}"#
            return try JSONDecoder().decode(InboxNotification.self, from: Data(json.utf8))
        }
        let inbox = NotificationInbox(api: api())
        let auth = try credentials()
        let first = try notification(notificationComment)
        await inbox.markRead(first) { auth }
        #expect(inbox.isRead(first))
        let second = try notification("01900000-0000-7000-8000-000000000009")
        #expect(!inbox.isRead(second))
        #expect(try notification("bad").notificationTarget == nil)
    }

    @Test func unknownDestinationPreservesMessageAndMissingTimestamp() throws {
        let item = try JSONDecoder().decode(InboxNotification.self, from: Data(#"{"notificationId":"01900000-0000-7000-8000-000000000001","notificationType":"futureEvent","notificationCreatedAt":null,"notificationRead":false,"notificationMessage":"Aggiornamento","notificationTarget":{"futureId":"123"}}"#.utf8))
        #expect(item.notificationMessage == "Aggiornamento")
        #expect(item.notificationType == "futureEvent")
        #expect(item.notificationTarget == nil && item.notificationCreatedAt == nil)
    }

    @Test func incompleteActorFallsBackWithoutDroppingTheNotification() throws {
        let payload = #"""
        [
          {"notificationId":"01900000-0000-7000-8000-000000000001","notificationType":"like","notificationCreatedAt":null,
           "notificationRead":false,"notificationMessage":"Ti hanno messo un mi piace.","notificationActor":{"personName":"Alex"}},
          {"notificationId":"01900000-0000-7000-8000-000000000004","notificationType":"like","notificationCreatedAt":null,
           "notificationRead":true,"notificationMessage":"A Sam piace un tuo post.",
           "notificationActor":{"personId":"01900000-0000-7000-8000-000000000005","personName":"Sam",
           "personUsername":"sam","personDomain":"example.org","personAvatar":"https://example.org/sam.png"}}
        ]
        """#
        let items = try JSONDecoder().decode([InboxNotification].self, from: Data(payload.utf8))
        try #require(items.count == 2)
        #expect(items[0].notificationActor == nil)
        #expect(items[0].actorLabel == nil)
        #expect(items[1].actorLabel == "Sam")
        let moved = payload.replacingOccurrences(of: "A Sam piace un tuo post.", with: "@sam@example.org si è trasferito su @sam@elsewhere.org.")
        let movedItems = try JSONDecoder().decode([InboxNotification].self, from: Data(moved.utf8))
        #expect(movedItems[1].actorLabel == "@sam@example.org")
        #expect(!items[0].notificationRead && items[0].notificationMessage == "Ti hanno messo un mi piace.")
        #expect(items[1].notificationActor?.personAvatar?.absoluteString == "https://example.org/sam.png")
    }

    @Test func rejectsForeignNextLinkAndRequiresRestartForExpiredCursor() async throws {
        let auth = try credentials()
        await #expect(throws: OpenBookError.self) { try await api("foreign").notifications(credentials: auth) }
        let inbox = NotificationInbox(api: api("expired"))
        await inbox.load(reset: true) { auth }
        await inbox.load(reset: false) { auth }
        #expect(inbox.pages.status == 422 && inbox.pages.retryFromStart)
        #expect(inbox.pages.items.map(\.id) == [notificationID])
        await inbox.load(reset: true) { auth }
        #expect(inbox.pages.status == nil)
    }

    @Test func invalidatingAfterBlockPreservesReadAcknowledgements() async throws {
        let auth = try credentials()
        let inbox = NotificationInbox(api: api())
        await inbox.load(reset: true) { auth }
        let item = try #require(inbox.pages.items.first)
        await inbox.markRead(item) { auth }
        inbox.invalidateAfterBlock()
        #expect(!inbox.pages.hasLoaded && inbox.unreadCount == nil)
        #expect(inbox.isRead(item))
    }

    @Test func acknowledgedWriteChangesReadStateAndRereadsCount() async throws {
        let auth = try credentials()
        let inbox = NotificationInbox(api: api())
        await inbox.load(reset: true) { auth }
        let item = try #require(inbox.pages.items.first)
        #expect(!inbox.isRead(item) && inbox.unreadCount == nil)
        await inbox.markRead(item) { auth }
        #expect(inbox.isRead(item) && inbox.unreadCount == 2)
        await inbox.load(reset: true) { auth }
        #expect(inbox.pages.items.allSatisfy(inbox.isRead))
        inbox.reset()
        #expect(inbox.pages.items.isEmpty && inbox.unreadCount == nil)
    }

    @Test func markAllUsesTheCollectionPathAndFailedWriteLeavesItemsUnread() async throws {
        let auth = try credentials()
        let inbox = NotificationInbox(api: api())
        await inbox.load(reset: true) { auth }
        await inbox.markAllRead { auth }
        #expect(inbox.pages.items.allSatisfy(inbox.isRead) && inbox.writeError == nil)

        let missing = NotificationInbox(api: api("missing"))
        await missing.load(reset: true) { auth }
        let item = try #require(missing.pages.items.first)
        await missing.markRead(item) { auth }
        #expect(!missing.isRead(item) && missing.writeError != nil)
    }

    @Test func priorBadgeReadCannotOverwriteTheCountAfterAcknowledgement() async throws {
        let auth = try credentials()
        let stale = try credentials(token: "stale")
        let inbox = NotificationInbox(api: api())
        let (started, ready) = AsyncStream<Void>.makeStream()
        let (mayFinish, resume) = AsyncStream<Void>.makeStream()
        let previous = Task {
            await inbox.refreshCount {
                ready.yield(())
                for await _ in mayFinish { break }
                return stale
            }
        }
        for await _ in started { break }
        await inbox.markAllRead { auth }
        resume.yield(())
        await previous.value
        #expect(inbox.unreadCount == 2)
    }

    @Test(arguments: [404, 405, 410, 501, 200])
    func unavailableOrIncompatibleCountDoesNotBlockALegacyTimeline(status: Int) async throws {
        let auth = try credentials()
        let api = api(String(status))
        let inbox = NotificationInbox(api: api)
        let feed = PostFeed(source: .feed(.timeline), api: api)
        await inbox.refreshCount { auth }
        #expect(inbox.unreadCount == nil)
        #expect(inbox.writeError == nil)
        let posts = try #require(await feed.load(reset: true) { auth })
        #expect(!posts.posts.isEmpty && feed.errorMessage == nil)
        #expect(posts.posts.allSatisfy { $0.postMyInteractions.postBookmarked == nil })

        let upgraded = try credentials(token: "upgraded")
        await inbox.refreshCount { upgraded }
        #expect(inbox.unreadCount == 2)
    }

    @Test func aTemporarilyUnavailableFeedStaysDistinctFromAnEmptyFeed() async throws {
        let auth = try credentials()
        let api = api("503")
        let inbox = NotificationInbox(api: api)
        let feed = PostFeed(source: .feed(.timeline), api: api)
        await inbox.refreshCount { auth }
        #expect(inbox.unreadCount == nil && inbox.writeError == nil)
        #expect(await feed.load(reset: true) { auth } == nil)
        #expect(!feed.timeline.hasLoaded)
        #expect(feed.errorMessage == L10n.text("feed.unavailable"))
    }

    @Test func inboxOpenedBeforeAnEndpointDisappearsCanRecoverAfterUpgrade() async throws {
        let auth = try credentials()
        let upgraded = try credentials(token: "upgraded")
        let inbox = NotificationInbox(api: api("404"))
        await inbox.refreshCount { upgraded }
        await inbox.load(reset: true) { upgraded }
        #expect(inbox.unreadCount == 2 && inbox.pages.items.count == 1)

        await inbox.refreshCount { auth }
        await inbox.load(reset: true) { auth }
        #expect(inbox.unreadCount == nil && inbox.writeError == nil)
        #expect(inbox.pages.status == 404 && inbox.pages.items.isEmpty && !inbox.pages.hasLoaded)

        await inbox.load(reset: true) { upgraded }
        #expect(inbox.pages.items.count == 1 && inbox.pages.status == nil)
        #expect(inbox.unreadCount == 2)
    }
}
