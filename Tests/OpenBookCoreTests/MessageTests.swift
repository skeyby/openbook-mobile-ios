import Foundation
import Observation
import Testing
@testable import OpenBookCore

private let chatID = UUID(uuidString: "01900000-0000-7000-8000-000000000005")!
private let messageID = "01900000-0000-7000-8000-000000000006"
private let chatPath = "/rest/v1/conversations/\(chatID.uuidString.lowercased())"

private func fixtureID(_ number: Int) -> String { String(format: "01900000-0000-7000-8000-%012d", number) }

private func sampleMessage(_ number: Int = 6) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: "message", withExtension: "json", subdirectory: "Fixtures"))
    let raw = try String(contentsOf: url, encoding: .utf8)
    return Data(raw.replacingOccurrences(of: messageID, with: fixtureID(number)).utf8)
}

private final class MessageTransport: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            let url = request.url!
            let mode = request.value(forHTTPHeaderField: "X-Test")
            guard url.host == "example.org", request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture" else {
                throw URLError(.badURL)
            }
            var headers = [String: String]()
            var status = 200
            let data: Data
            let message = try sampleMessage()
            if request.httpMethod == "POST" {
                guard [chatPath + "/messages", "/rest/v1/persons/\(messageID)/messages"].contains(url.path),
                      let payload = try body() else { throw URLError(.badURL) }
                var expected: [String: Any] = ["messageContent": "Ciao"]
                if mode == "tag" {
                    expected = ["messageShare": ["shareType": "hashtag", "hashtagName": "photography"]]
                } else if mode == "post" {
                    expected["messageShare"] = ["shareType": "post", "postId": messageID]
                } else if mode == "422" {
                    expected["messageShare"] = ["shareType": "person", "personId": messageID]
                }
                guard payload.isEqual(to: expected) else { throw URLError(.badURL) }
                status = Int(mode ?? "") ?? 201
                if mode == "422" {
                    data = Data(#"{"errors":{"messageShare":["The shared item is unavailable."]}}"#.utf8)
                } else {
                    data = mode == "empty" ? Data() : message
                }
            } else if url.path == chatPath || url.path == "/rest/v1/me/conversations" {
                if request.httpMethod == "PATCH" {
                    guard try body()?.isEqual(to: ["conversationLastReadMessageId": messageID]) == true else { throw URLError(.badURL) }
                }
                let object = try JSONSerialization.jsonObject(with: message) as! [String: Any]
                let actor = object["messageAuthor"] as! [String: Any]
                var me = actor
                me["personId"] = fixtureID(1)
                let chat: [String: Any] = [
                    "conversationId": chatID.uuidString, "conversationType": "individual",
                    "conversationParticipants": [actor, me], "conversationLastMessage": NSNull(),
                    "conversationCanSend": false, "conversationUnread": false, "conversationLastReadMessageId": messageID
                ]
                if mode == "legacy" { status = 404 }
                data = try JSONSerialization.data(withJSONObject: url.path == chatPath ? chat as Any : [chat])
            } else if url.path == chatPath + "/messages" {
                let key = url.query == nil ? "before" : "after"
                let host = mode == "foreign" ? "https://other.example" : ""
                headers["Link"] = "<\(host)\(url.path)?limit=20&\(key)=\(messageID)>; rel=\"next\""
                data = Data("[".utf8) + message + Data("]".utf8)
            } else { throw URLError(.badURL) }
            let reply = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
            client?.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }

    private func body() throws -> NSDictionary? {
        if let data = request.httpBody { return try JSONSerialization.jsonObject(with: data) as? NSDictionary }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        return try JSONSerialization.jsonObject(with: stream) as? NSDictionary
    }
}

@MainActor @Suite struct MessageTests {
    private func api(_ mode: String = "") -> APIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MessageTransport.self]
        config.httpAdditionalHeaders = ["X-Test": mode]
        return APIClient(session: URLSession(configuration: config))
    }

    private func credentials() throws -> Credentials {
        let token = try JSONDecoder().decode(TokenResponse.self, from: Data(#"{"access_token":"fixture","token_type":"Bearer","expires_in":3600}"#.utf8))
        return try Credentials(instance: Instance("https://example.org"), clientID: "test", token: token)
    }

    @Test(arguments: ["deleted", "inactive", "active", "future", ""])
    func participantStatusPreservesConversation(status: String) throws {
        var actor = ["personId": fixtureID(2), "personUsername": "old", "personDomain": "example.org",
                     "personName": "Old", "personAvatar": "https://example.org/avatar.png"]
        let me = actor.merging(["personId": fixtureID(1)]) { _, new in new }
        if !status.isEmpty { actor["personStatus"] = status }
        let json: [String: Any] = ["conversationId": chatID.uuidString, "conversationType": "individual",
                                   "conversationParticipants": [me, actor], "conversationLastMessage": NSNull(),
                                   "conversationCanSend": status != "inactive", "conversationUnread": false]
        let chat = try JSONDecoder().decode(Conversation.self, from: JSONSerialization.data(withJSONObject: json))
        let person = try #require(chat.recipient(for: fixtureID(1)))
        #expect(person.personStatus == (status.isEmpty ? nil : status))
        #expect(chat.canSend == (status != "deleted" && status != "inactive"))
        #expect(chat.conversationLastMessage == nil)
        if status == "deleted" {
            #expect(person.personName == L10n.text("account.deleted") && person.handle.isEmpty && person.personAvatar == nil)
            #expect(person.personUsername.isEmpty && person.personDomain.isEmpty)
        } else {
            #expect(person.handle == "@old@example.org")
        }
    }

    @MainActor @Test func unblockingInvalidatesCachedPermissionsButKeepsDraftDestination() async throws {
        let pages = CollectionPages<Conversation>()
        let page = try await api().conversations(next: nil, credentials: credentials())
        await pages.load(reset: true) { _ in page }
        var ids: [UUID: UUID] = [:]
        #expect(pages.items.first?.canSend == false)
        let fresh = pages.afterBlockChange(personID: fixtureID(7), viewer: fixtureID(1), chatIDs: &ids)
        #expect(!fresh.hasLoaded && fresh.items.isEmpty)
        let contact = try #require(UUID(uuidString: fixtureID(7)))
        #expect(ids[contact] == chatID)
    }

    @Test func listDetailAndReadPosition() async throws {
        let auth = try credentials()
        let client = api()
        let list = try await client.conversations(next: nil, credentials: auth)
        let chat = try #require(list.items.first)
        #expect(chat.recipient(for: fixtureID(1))?.personName == "Alex")
        #expect(chat.recipient(for: fixtureID(9)) == nil)
        #expect(chat.conversationLastMessage == nil)
        let detail = try await client.conversation(chatID, credentials: auth)
        #expect(!detail.conversationCanSend)
        let read = try await client.conversation(chatID, readThrough: UUID(uuidString: messageID), credentials: auth)
        #expect(read.conversationLastReadMessageId == UUID(uuidString: messageID))
        await #expect(throws: OpenBookError.self) { try await api("legacy").conversations(next: nil, credentials: auth) }
    }

    @Test func validatesDirectionAndOrigin() async throws {
        let auth = try credentials()
        let client = api()
        let page = try await client.messages(chatID, page: .latest, credentials: auth)
        #expect(page.items.first?.attachmentLabel == "#photography")
        let older = try #require(page.next)
        #expect(older.query?.contains("before=") == true)
        await #expect(throws: OpenBookError.self) { try await client.messages(chatID, page: .continuation(older), credentials: auth) }
        await #expect(throws: OpenBookError.self) { try await api("foreign").messages(chatID, page: .latest, credentials: auth) }
        let newer = try await client.messages(chatID, page: .newer(chatID), credentials: auth)
        #expect(newer.next?.query?.contains("after=") == true)
    }

    @Test func sharedPreviewHonorsContentWarning() throws {
        let url = try #require(Bundle.module.url(forResource: "created-post", withExtension: "json", subdirectory: "Fixtures"))
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json["postAttachments"] = [["mediaId": messageID, "mediaUrl": "https://example.org/full",
                                    "mediaPreviewUrl": "https://example.org/thumb.webp", "mediaMimeType": "image/avif"]]
        json["postContent"] = "[Foto](https://example.org) #gatti"
        func preview() throws -> SharedPostPreview {
            SharedPostPreview(try JSONDecoder().decode(Post.self, from: JSONSerialization.data(withJSONObject: json)))
        }
        guard case let .content(_, text, _, image, _) = try preview().body else {
            Issue.record("Missing preview")
            return
        }
        #expect(image?.mediaPreviewUrl.absoluteString == "https://example.org/thumb.webp")
        #expect(String(text.characters) == "Foto #gatti")
        #expect(text.runs.allSatisfy { $0.link == nil })
        json["postCW"] = true
        json["postCWText"] = "Spoiler"
        guard case .warning("Spoiler") = try preview().body else {
            Issue.record("Protected post exposed in preview")
            return
        }
    }

    @Test func sharesWithAndWithoutText() async throws {
        let auth = try credentials()
        let id = try #require(UUID(uuidString: messageID))
        let tag = try #require(PostHashtag("#Photography"))
        let sent = try await api("tag").sendMessage("  ", to: .person(id), share: .hashtag(tag), credentials: auth)
        #expect(sent?.messageShare == .hashtag(tag))
        _ = try await api("post").sendMessage(" Ciao ", to: .conversation(chatID), share: .post(id), credentials: auth)
        for share in [MessageShare.person(id), .post(id), .event(id)] {
            let data = try JSONEncoder().encode(share)
            #expect(try JSONDecoder().decode(MessageShare.self, from: data) == share)
        }
    }

    @Test func rejectedProfileShareIsDefinitive() async throws {
        let id = try #require(UUID(uuidString: messageID))
        do {
            _ = try await api("422").sendMessage("Ciao", to: .conversation(chatID), share: .person(id), credentials: credentials())
            Issue.record("Rejected share reported as delivered")
        } catch OpenBookError.http(422, let reason) {
            #expect(reason == L10n.text("share.rejected"))
        }
    }

    @Test func unusableSharesPreserveMessage() throws {
        var json = try #require(JSONSerialization.jsonObject(with: sampleMessage()) as? [String: Any])
        json["messageContent"] = "Leggi qui"
        for value in ["future", "post", "person", "hashtag"] {
            json["messageShare"] = ["shareType": value, "hashtagName": "invalid tag"]
            let message = try JSONDecoder().decode(PrivateMessage.self, from: JSONSerialization.data(withJSONObject: json))
            #expect(message.messageShare == .unavailable)
            #expect(message.messageContent == "Leggi qui")
        }
        json.removeValue(forKey: "messageShare")
        let plain = try JSONDecoder().decode(PrivateMessage.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(plain.attachmentLabel == nil)
        json["messageContent"] = ""
        let removed = try JSONDecoder().decode(PrivateMessage.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(removed.attachmentLabel == L10n.text("content.unavailable"))
        #expect(throws: OpenBookError.self) { try JSONEncoder().encode(MessageShare.unavailable) }
    }

    @Test func sendOutcomes() async throws {
        let auth = try credentials()
        let recipient = MessageRecipient.conversation(chatID)
        let sent = try await api().sendMessage(" Ciao ", to: .person(UUID(uuidString: messageID)!), credentials: auth)
        #expect(sent?.messageConversationId == chatID)
        let empty = try await api("empty").sendMessage("Ciao", to: recipient, credentials: auth)
        #expect(empty == nil)
        await #expect(throws: OpenBookError.self) { try await api("403").sendMessage("Ciao", to: recipient, credentials: auth) }
        await #expect(throws: MessageSendError.uncertain) { try await api("503").sendMessage("Ciao", to: recipient, credentials: auth) }
        for invalid in ["  ", String(repeating: "a", count: 5001)] {
            await #expect(throws: MessageSendError.invalidText) { try await api().sendMessage(invalid, to: recipient, credentials: auth) }
        }
    }

    @Test func silentPollSkipsEmptyAndDuplicateBatches() async throws {
        let history = MessageHistory()
        let first = try JSONDecoder().decode(PrivateMessage.self, from: sampleMessage(1))
        await history.load { _ in CollectionPage(items: [first], next: nil) }
        await confirmation("Un controllo senza novità non invalida la vista", expectedCount: 0) { changed in
            withObservationTracking {
                _ = history.messages
                _ = history.loading
                _ = history.error
                _ = history.daySeparator(for: first)
            } onChange: {
                changed()
            }
            for batch in [[], [first]] {
                await history.load(silent: true) { page in
                    guard case .newer(let anchor) = page else { throw URLError(.badURL) }
                    #expect(anchor == first.messageId)
                    return CollectionPage(items: batch, next: nil)
                }
            }
        }
        #expect(history.messages.map(\.id) == [first.id])
    }

    @Test func clearingDeletedParticipantDiscardsInvalidCursor() async throws {
        let history = MessageHistory()
        let row = try JSONDecoder().decode(PrivateMessage.self, from: sampleMessage())
        await history.load { _ in CollectionPage(items: [row], next: nil) }
        await history.load(silent: true) { _ in throw OpenBookError.http(422, "Cursore scaduto") }
        #expect(history.needsRestart)
        history.clear()
        #expect(history.error == nil && !history.needsRestart && history.messages.isEmpty)
        await history.load(silent: true) { page in
            guard case .latest = page else { throw URLError(.badURL) }
            return CollectionPage(items: [row], next: nil)
        }
        #expect(history.messages.first?.id == row.id)
    }

    @Test func clearedHistoryRejectsAnOlderResponse() async throws {
        let history = MessageHistory()
        let row = try JSONDecoder().decode(PrivateMessage.self, from: sampleMessage())
        await history.load { _ in
            history.clear()
            return CollectionPage(items: [row], next: nil)
        }
        #expect(history.messages.isEmpty)
    }

    @Test func historyMergesBothDirectionsAndRestarts() async throws {
        let history = MessageHistory()
        let link = URL(string: "https://example.org/older")!
        let rows = try (1...5).map { try JSONDecoder().decode(PrivateMessage.self, from: sampleMessage($0)) }
        await history.load { _ in CollectionPage(items: [rows[1], rows[2]], next: link) }
        await history.load(previous: true) { _ in CollectionPage(items: [rows[0], rows[1]], next: link) }
        #expect(history.older == nil)
        #expect(history.advancesReadPosition(to: rows[2].messageId, after: rows[1].messageId, account: fixtureID(1)))
        #expect(!history.advancesReadPosition(to: rows[1].messageId, after: rows[2].messageId, account: fixtureID(1)))
        #expect(!history.advancesReadPosition(to: rows[2].messageId, after: nil, account: rows[2].messageAuthor.id))
        #expect(history.daySeparator(for: rows[0]) != nil)
        #expect(history.daySeparator(for: rows[1]) == nil)
        await history.load(silent: true) { page in
            if case .newer = page { return CollectionPage(items: [rows[3]], next: link) }
            return CollectionPage(items: [rows[3], rows[4]], next: link)
        }
        #expect(history.messages.map(\.id) == rows.map(\.id))
        await history.load { _ in throw OpenBookError.http(422, "Cursore scaduto") }
        #expect(history.needsRestart && history.messages.count == 5)
        await history.load(restart: true) { _ in CollectionPage(items: [], next: nil) }
        #expect(!history.needsRestart && history.messages.isEmpty)
    }
}
