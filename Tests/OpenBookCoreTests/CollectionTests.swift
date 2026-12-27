import Foundation
import Testing
@testable import OpenBookCore

private let firstCollection = "01900000-0000-7000-8000-000000000001"
private let secondCollection = "01900000-0000-7000-8000-000000000009"
private let collectionPost = "01900000-0000-7000-8000-000000000002"

private final class CollectionProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            let (status, data, headers) = try response()
            let reply = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
            client?.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private func response() throws -> (Int, Data, [String: String]) {
        let url = request.url!
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture",
              !query.contains(where: { ["page", "cursor", "afterAt", "sort"].contains($0.name) }) else {
            return (400, Data(), [:])
        }
        let mode = request.value(forHTTPHeaderField: "X-Collection-Fixture")
        var collection = try object("collection")
        let path = "/rest/v1/collections/\(firstCollection)"
        if url.path == "/rest/v1/me/blocks" {
            if mode == "legacy" { return (404, Data(), [:]) }
            guard request.httpMethod == "GET", query.contains(.init(name: "limit", value: "20")) else {
                return (400, Data(), [:])
            }
            var owner = collection["collectionOwner"] as! [String: Any]
            let last = query.contains(.init(name: "after", value: firstCollection))
            owner["personId"] = last ? secondCollection : firstCollection
            let link = last ? [:] : ["Link": "<?limit=20&after=\(firstCollection)>; rel=\"next\""]
            return (200, try JSONSerialization.data(withJSONObject: [owner]), link)
        }
        if url.path == "/rest/v1/persons/\(firstCollection)/block" {
            guard request.httpBody == nil, request.httpBodyStream == nil,
                  ["PUT", "DELETE", "GET"].contains(request.httpMethod ?? "") else { return (400, Data(), [:]) }
            if mode == "missing" { return (404, Data(), [:]) }
            let state = ["blocking": request.httpMethod == "PUT" && mode != "mismatch", "blockedBy": mode == "mutual"]
            return (200, try JSONSerialization.data(withJSONObject: state), [:])
        }
        if url.path == "/rest/v1/me/collections" {
            guard query.contains(.init(name: "postId", value: collectionPost)),
                  query.contains(.init(name: "limit", value: "20")) else { return (400, Data(), [:]) }
            if query.contains(.init(name: "after", value: firstCollection)) {
                if mode == "invalid-anchor" { return (422, Data(), [:]) }
                collection["collectionId"] = secondCollection
                collection["collectionContainsItem"] = false
                return (200, try JSONSerialization.data(withJSONObject: [collection]), [:])
            }
            collection["collectionContainsItem"] = true
            let filter = mode == "wrong-filter" ? secondCollection : collectionPost
            let after = mode == "wrong-anchor" ? secondCollection : firstCollection
            let target = mode == "wrong-origin" ? "https://different.example/rest/v1/me/collections" : ""
            let extra = mode == "old-page-parameter" ? "&page=2" : ""
            return (200, try JSONSerialization.data(withJSONObject: [collection]),
                    ["Link": "<\(target)?limit=20&postId=\(filter)&after=\(after)\(extra)>; rel=\"next\""])
        }
        if url.path == "/rest/v1/collections", request.httpMethod == "POST" {
            let fields = try body()
            guard fields["collectionName"] as? String == "Da leggere",
                  fields["collectionVisibility"] as? String == "private",
                  fields["postId"] as? String == collectionPost, fields.count == 3 else { return (422, Data(), [:]) }
            if mode == "created-unreadable" { return (201, Data(), [:]) }
            return (201, try JSONSerialization.data(withJSONObject: collection), [:])
        }
        if url.path == path, request.httpMethod == "PATCH" {
            let fields = try body()
            guard fields["collectionDescription"] is NSNull, fields.count == 1 else { return (422, Data(), [:]) }
            collection["collectionDescription"] = NSNull()
            return (200, try JSONSerialization.data(withJSONObject: collection), [:])
        }
        if url.path == path + "/persons" {
            var person = collection["collectionOwner"] as! [String: Any]
            person["followStatus"] = mode == "new-follow" ? "accepted" : "pending"
            return (200, try JSONSerialization.data(withJSONObject: [person]), [:])
        }
        if url.path.hasSuffix("/follow"), request.httpMethod == "DELETE" {
            return (204, Data(), [:])
        }
        if url.path == path + "/posts/\(collectionPost)", ["PUT", "DELETE"].contains(request.httpMethod ?? "") {
            if mode == "write-unconfirmed" { return (503, Data(), [:]) }
            return (mode == "missing-entry" ? 404 : 204, Data(), [:])
        }
        if url.path == path + "/posts" {
            guard query.contains(.init(name: "limit", value: "20")) else { return (422, Data(), [:]) }
            if mode == "invalid-anchor", query.contains(.init(name: "after", value: collectionPost)) {
                return (422, Data(), [:])
            }
            let post = try savedPost()
            return (200, try JSONSerialization.data(withJSONObject: [post]),
                    ["Link": "<?limit=20&after=\(collectionPost)>; rel=\"next\""])
        }
        if url.path == "/rest/v1/posts/\(collectionPost)" {
            return (200, try JSONSerialization.data(withJSONObject: savedPost()), [:])
        }
        return (404, Data(), [:])
    }

    private func savedPost() throws -> [String: Any] {
        var post = try object("created-post")
        post["postId"] = collectionPost
        var interactions = post["postMyInteractions"] as! [String: Any]
        interactions["postBookmarked"] = true
        post["postMyInteractions"] = interactions
        return post
    }

    private func object(_ name: String) throws -> [String: Any] {
        let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")!
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }

    private func body() throws -> [String: Any] {
        if let data = request.httpBody { return try JSONSerialization.jsonObject(with: data) as! [String: Any] }
        guard let stream = request.httpBodyStream else { return [:] }
        stream.open()
        defer { stream.close() }
        return try JSONSerialization.jsonObject(with: stream) as! [String: Any]
    }
}

@MainActor @Suite struct CollectionTests {
    private func setup(_ mode: String = "normal") throws -> (APIClient, Credentials) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CollectionProtocol.self]
        configuration.httpAdditionalHeaders = ["X-Collection-Fixture": mode]
        let token = try JSONDecoder().decode(TokenResponse.self, from: Data(#"{"access_token":"fixture","token_type":"Bearer","expires_in":3600}"#.utf8))
        let credentials = try Credentials(instance: Instance("https://example.org"), clientID: "client", token: token)
        return (APIClient(session: URLSession(configuration: configuration)), credentials)
    }

    @Test func blockedPeopleFollowLinkAndResetWithSession() async throws {
        let (api, auth) = try setup()
        let blocks = PersonBlocks(api: api)
        await blocks.load(reset: true) { auth }
        #expect(blocks.blocking(firstCollection))
        #expect(!blocks.blocking(secondCollection))
        await blocks.load(reset: false) { auth }
        #expect(blocks.pages.items.map(\.id) == [firstCollection, secondCollection])
        #expect(blocks.blocking(secondCollection))
        blocks.reset()
        #expect(blocks.canInteract(firstCollection))
        #expect(blocks.pages.items.isEmpty)
    }

    @Test func unblockingDoesNotClearIncomingRestriction() async throws {
        let (api, auth) = try setup("mutual")
        let blocks = PersonBlocks(api: api)
        await blocks.refresh(id: firstCollection) { auth }
        #expect(!blocks.blocking(firstCollection) && blocks.restricted(firstCollection))
        try await blocks.set(true, id: firstCollection, viewerID: secondCollection) { auth }
        #expect(blocks.blocking(firstCollection))
        try await blocks.set(false, id: firstCollection, viewerID: secondCollection) { auth }
        #expect(!blocks.blocking(firstCollection))
        #expect(!blocks.canInteract(firstCollection))
    }

    @Test func missingPersonAndContradictoryResponseDoNotConfirmBlock() async throws {
        for mode in ["missing", "mismatch"] {
            let (api, auth) = try setup(mode)
            let blocks = PersonBlocks(api: api)
            do {
                try await blocks.set(true, id: firstCollection, viewerID: secondCollection) { auth }
                Issue.record("Unexpected block success")
            } catch {
                #expect(!blocks.unsupported && blocks.canInteract(firstCollection))
                #expect(blocks.revision == 0)
            }
        }
    }

    @Test func oldInstanceDisablesBlocksWithoutDisablingInteractions() async throws {
        let (api, auth) = try setup("legacy")
        let blocks = PersonBlocks(api: api)
        await blocks.load(reset: true) { auth }
        #expect(blocks.unsupported && blocks.canInteract(firstCollection))
        await blocks.refresh(id: firstCollection) { Issue.record("Unexpected status probe"); return auth }
        blocks.reset()
        #expect(!blocks.unsupported)
    }

    @Test func sessionChangeInvalidatesSuspendedBlock() async throws {
        let (api, auth) = try setup()
        let blocks = PersonBlocks(api: api)
        do {
            try await blocks.set(true, id: firstCollection, viewerID: secondCollection) {
                blocks.reset()
                return auth
            }
            Issue.record("Stale write accepted")
        } catch is CancellationError {
            #expect(blocks.canInteract(firstCollection))
        }
    }

    @Test func paginatedListCannotUndoNewerProfileStatus() async throws {
        let (api, auth) = try setup()
        let blocks = PersonBlocks(api: api)
        await blocks.load(reset: true) { auth }
        #expect(blocks.blocking(firstCollection))
        await blocks.refresh(id: firstCollection) { auth }
        #expect(!blocks.blocking(firstCollection))
        await blocks.load(reset: false) { auth }
        #expect(blocks.canInteract(firstCollection))
        #expect(blocks.blocking(secondCollection))
    }

    @Test func staleStatusCannotUndoConfirmedBlock() async throws {
        let (api, auth) = try setup()
        let blocks = PersonBlocks(api: api)
        await blocks.refresh(id: firstCollection) {
            try await blocks.set(true, id: firstCollection, viewerID: secondCollection) { auth }
            return auth
        }
        #expect(blocks.blocking(firstCollection))
        #expect(blocks.revision == 1)
    }

    @Test func pickerUsesNextLinkAndPreservesFilterAndMembership() async throws {
        let (api, auth) = try setup()
        let source = CollectionSource.mine(.post(collectionPost))
        let first = try await api.collections(source: source, credentials: auth)
        #expect(first.items.map(\.id) == [firstCollection])
        #expect(first.items.first?.collectionContainsItem == true)
        let next = try #require(first.next)
        let final = try await api.collections(source: source, next: next, credentials: auth)
        #expect(final.items.map(\.id) == [secondCollection])
        #expect(final.items.first?.collectionContainsItem == false)
        #expect(final.next == nil)
    }

    @Test func paginationRejectsLinksThatChangeTheSourceOrCursorContract() async throws {
        for variant in ["wrong-filter", "wrong-anchor", "wrong-origin", "old-page-parameter"] {
            let (api, auth) = try setup(variant)
            await #expect(throws: OpenBookError.self) {
                try await api.collections(source: .mine(.post(collectionPost)), credentials: auth)
            }
        }
    }

    @Test func rejectedCursorKeepsPreviousRowsUntilExplicitRestart() async throws {
        let (api, auth) = try setup("invalid-anchor")
        let state = CollectionPages<SavedCollection>()
        await state.load(reset: true) { try await api.collections(source: .mine(.post(collectionPost)), next: $0, credentials: auth) }
        await state.load(reset: false) { try await api.collections(source: .mine(.post(collectionPost)), next: $0, credentials: auth) }
        #expect(state.status == 422)
        #expect(state.items.map(\.id) == [firstCollection])
        await state.load(reset: true) { try await api.collections(source: .mine(.post(collectionPost)), next: $0, credentials: auth) }
        #expect(state.status == nil)
        #expect(state.items.map(\.id) == [firstCollection])
    }

    @Test func postsUseCollectionCursorAndProfilesCarryFollowStatus() async throws {
        let (api, auth) = try setup()
        let source = PostSource.collection(firstCollection)
        let posts = try await api.posts(source: source, credentials: auth)
        #expect(posts.posts.map(\.id) == [collectionPost])
        #expect(posts.nextPage?.query?.contains("after=\(collectionPost)") == true)
        let members = try await api.collectionPeople(id: firstCollection, credentials: auth)
        #expect(members.items.first?.follow.status == .pending)
    }

    @Test func collectionPostsRequireRestartAfterRejectedCursor() async throws {
        let (api, auth) = try setup("invalid-anchor")
        let feed = PostFeed(source: .collection(firstCollection), api: api)
        #expect(await feed.load(reset: true) { auth } != nil)
        #expect(await feed.load(reset: false) { auth } == nil)
        #expect(feed.needsRestart)
        #expect(feed.timeline.posts.map(\.id) == [collectionPost])
        #expect(await feed.load(reset: true) { auth } != nil)
        #expect(!feed.needsRestart)
        #expect(feed.errorMessage == nil)
    }

    @Test func removalFromOneCollectionPreservesBookmarkInAnother() async throws {
        let (api, auth) = try setup()
        let state = CollectionMembership(api: api)
        let original = try await api.post(id: collectionPost, credentials: auth)
        #expect(try await state.set(false, item: .post(collectionPost), collectionID: firstCollection) { auth })
        #expect(state.bookmark(for: original) == true)
        #expect(state.wasRemoved(postID: collectionPost, from: firstCollection))
        #expect(!state.wasRemoved(postID: collectionPost, from: secondCollection))
        #expect(try await state.set(true, item: .post(collectionPost), collectionID: firstCollection) { auth })
        #expect(!state.wasRemoved(postID: collectionPost, from: firstCollection))
    }

    @Test func uncertainMembershipCanRecoverTheBookmarkWithARead() async throws {
        let (api, auth) = try setup("write-unconfirmed")
        let state = CollectionMembership(api: api)
        let original = try await api.post(id: collectionPost, credentials: auth)
        await #expect(throws: OpenBookError.self) {
            try await state.set(false, item: .post(collectionPost), collectionID: firstCollection) { auth }
        }
        #expect(state.bookmark(for: original) == nil)
        #expect(await state.refreshBookmark(postID: collectionPost) { auth })
        #expect(state.bookmark(for: original) == true)
    }

    @Test func freshMemberReadsUpdateFollowButOlderReadsCannotUndoAWrite() async throws {
        let (api, auth) = try setup()
        let state = PersonFollows(api: api)
        let pending = try await api.collectionPeople(id: firstCollection, credentials: auth)
        let id = try #require(pending.items.first?.id).lowercased()
        state.ingest(pending.items, ifRevision: state.revision)
        #expect(state.states[id]?.status == .pending)

        let (updatedAPI, _) = try setup("new-follow")
        let accepted = try await updatedAPI.collectionPeople(id: firstCollection, credentials: auth)
        let revision = state.revision
        state.ingest(accepted.items, ifRevision: revision)
        #expect(state.states[id]?.status == .accepted)

        #expect(await state.toggle(personID: id, currentPersonID: secondCollection) { auth })
        state.ingest(accepted.items, ifRevision: revision)
        #expect(state.states[id]?.status == FollowStatus.none)
    }

    @Test func creationWithFirstItemAndExplicitNullEdit() async throws {
        let (api, auth) = try setup()
        let created = try await api.createCollection(name: "Da leggere", visibility: .private, item: .post(collectionPost), credentials: auth)
        #expect(created?.id == firstCollection)
        let updated = try await api.updateCollection(id: firstCollection, description: nil, descriptionChanged: true,
                                                     visibility: nil, credentials: auth)
        #expect(updated.collectionDescription == nil)
        let (unreadable, _) = try setup("created-unreadable")
        #expect(try await unreadable.createCollection(name: "Da leggere", visibility: .private, item: .post(collectionPost), credentials: auth) == nil)
    }
}
