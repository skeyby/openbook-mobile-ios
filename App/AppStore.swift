import AuthenticationServices
import Combine
import Foundation
import OpenBookCore

@MainActor
final class AppStore: ObservableObject {
    @Published private(set) var credentials: Credentials?
    @Published private(set) var isConnecting = false
    @Published private(set) var requiresReauthentication = false
    @Published var errorMessage: String?
    let api = APIClient()
    let likes = PostLikes()
    let announces = PostAnnounces()
    let management = PostManagement()
    let comments = CommentManagement()
    let publications = PostPublications()
    let follows = PersonFollows()
    let blocks: PersonBlocks
    let deletion: AccountDeletion
    let hashtagFollows = HashtagFollows()
    let incomingFollowRequests = IncomingFollowRequests()
    let collectionMembership = CollectionMembership()
    let notificationInbox = NotificationInbox()
    @Published private(set) var account: (id: String, avatar: URL?, name: String, handle: String)?
    var currentPersonID: String? { account?.id }
    var currentPersonAvatar: URL? { account?.avatar }
    @Published private(set) var identityError: String?
    @Published private(set) var instanceMetadata: InstanceMetadata?
    @Published private(set) var instanceMetadataError: String?
    private var instanceMetadataRevision = 0
    private var isLoadingInstance = false
    @Published private(set) var conversations = CollectionPages<Conversation>()
    private var chatIDs: [UUID: UUID] = [:]

    func rememberConversation(_ id: UUID, with person: UUID) {
        chatIDs[person] = id
    }

    func knownConversation(with person: UUID) -> UUID? {
        guard let account = currentPersonID else { return nil }
        return conversations.items.first {
            $0.recipient(for: account)?.id.lowercased() == person.uuidString.lowercased()
        }?.conversationId ?? chatIDs[person]
    }

    private var messageDrafts: [MessageRecipient: MessageDraft] = [:]

    func messageDraft(for id: MessageRecipient) -> MessageDraft {
        if let existing = messageDrafts[id] { return existing }
        let draft = MessageDraft()
        messageDrafts[id] = draft
        return draft
    }

    private var pendingReports: Set<UUID> = []
    private var sessionGeneration = 0
    var sessionRevision: Int { sessionGeneration }
    private let keychain = KeychainStore()
    private static let cleanupPending = "deletedAccountKeychainCleanup"
    private let browser = BrowserAuthentication()
    private let renewal = CredentialRenewal()

    init() {
        blocks = PersonBlocks(api: api)
        deletion = AccountDeletion(api: api)
        do {
            if UserDefaults.standard.bool(forKey: Self.cleanupPending) {
                try clearDeletedCredentials()
            } else {
                credentials = try keychain.load()
            }
        } catch { errorMessage = error.localizedDescription }
    }

    func connect(to input: String) async {
        guard !isConnecting else { return }
        isConnecting = true
        defer { isConnecting = false }
        do {
            if UserDefaults.standard.bool(forKey: Self.cleanupPending) { try clearDeletedCredentials() }
            let instance = try Instance(input)
            UserDefaults.standard.set(instance.origin.absoluteString, forKey: "lastInstance")
            let key = "oauth.client.\(instance.origin.absoluteString)"
            let clientID: String
            if let stored = UserDefaults.standard.string(forKey: key) { clientID = stored }
            else {
                clientID = try await api.register(instance: instance).client_id
                guard !clientID.isEmpty else { throw OpenBookError.message(L10n.text("auth.invalidClient")) }
                UserDefaults.standard.set(clientID, forKey: key)
            }
            let verifier = try OAuth.randomValue()
            let state = try OAuth.randomValue()
            let callback = try await browser.authenticate(url: OAuth.authorizationURL(instance: instance, clientID: clientID, verifier: verifier, state: state))
            let code = try OAuth.authorizationCode(from: callback, expectedState: state)
            let token = try await api.token(instance: instance, fields: [
                "grant_type": "authorization_code", "client_id": clientID, "redirect_uri": OAuth.redirectURI,
                "code": code, "code_verifier": verifier
            ])
            let credentials = try Credentials(instance: instance, clientID: clientID, token: token)
            try keychain.save(credentials)
            resetSession()
            self.credentials = credentials
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            // Closing the browser is a normal cancellation.
        } catch { errorMessage = error.localizedDescription }
    }

    private func resetSession() {
        deletion.reset()
        renewal.reset()
        requiresReauthentication = false
        likes.reset()
        announces.reset()
        management.reset()
        comments.reset()
        publications.reset()
        follows.reset()
        blocks.reset()
        hashtagFollows.reset()
        incomingFollowRequests.reset()
        collectionMembership.reset()
        notificationInbox.reset()
        messageDrafts.removeAll()
        chatIDs.removeAll()
        conversations = CollectionPages()
        pendingReports.removeAll()
        sessionGeneration += 1
        instanceMetadata = nil
        instanceMetadataError = nil
        isLoadingInstance = false
        account = nil
        identityError = nil
    }

    func disconnect() {
        guard !deletion.busy else { return }
        do {
            try keychain.clear()
            resetSession()
            credentials = nil
        } catch { errorMessage = error.localizedDescription }
    }

    func confirmDeletion(code: String, challengeID: UUID, session: Int) async {
        guard session == sessionGeneration, account != nil else { return }
        let deleted = await deletion.confirm(code: code, challengeID: challengeID) {
            try await self.authorizedCredentials()
        }
        guard deleted, session == sessionGeneration else { return }
        // The server has already deleted the account even if local cleanup fails.
        resetSession()
        credentials = nil
        UserDefaults.standard.set(true, forKey: Self.cleanupPending)
        URLCache.shared.removeAllCachedResponses()
        do {
            try clearDeletedCredentials()
            errorMessage = L10n.text("deletion.done")
        } catch {
            errorMessage = L10n.text("deletion.cleanup")
        }
    }

    private func clearDeletedCredentials() throws {
        try keychain.clear()
        UserDefaults.standard.removeObject(forKey: Self.cleanupPending)
    }

    func loadInstanceMetadata() async {
        guard !isLoadingInstance else { return }
        isLoadingInstance = true
        let generation = sessionGeneration
        defer { if generation == sessionGeneration { isLoadingInstance = false } }
        do { _ = try await fetchInstanceMetadata() }
        catch { /* The shared reader records current-session errors. */ }
    }

    func refreshUploadLimits() async throws -> InstanceUploadLimits? {
        do { return try await fetchInstanceMetadata().instanceUploadLimits }
        catch is CancellationError { throw CancellationError() }
        catch {
            try Task.checkCancellation()
            throw OpenBookError.message(L10n.text("attachments.refreshFailed", error.localizedDescription))
        }
    }

    /// A slower branding read must not replace a newer upload-policy response.
    private func fetchInstanceMetadata() async throws -> InstanceMetadata {
        let session = sessionGeneration
        instanceMetadataRevision += 1
        let revision = instanceMetadataRevision
        do {
            let auth = try await authorizedCredentials()
            try Task.checkCancellation()
            guard session == sessionGeneration, revision == instanceMetadataRevision else { throw CancellationError() }
            let metadata = try await api.instanceMetadata(credentials: auth)
            try Task.checkCancellation()
            guard session == sessionGeneration, revision == instanceMetadataRevision else { throw CancellationError() }
            instanceMetadata = metadata
            instanceMetadataError = nil
            return metadata
        } catch {
            if session == sessionGeneration, revision == instanceMetadataRevision, !Task.isCancelled,
               !(error is CancellationError) { instanceMetadataError = error.localizedDescription }
            throw error
        }
    }

    func updateAccount(_ person: Person) {
        account = (person.id, person.personProfile.personAvatar, person.personProfile.personName, person.handle)
        identityError = nil
    }

    func loadCurrentPerson() async {
        guard currentPersonID == nil else { return }
        let generation = sessionGeneration
        do {
            let credentials = try await authorizedCredentials()
            let person = try await api.me(credentials: credentials).myPerson
            try Task.checkCancellation()
            guard generation == sessionGeneration else { return }
            guard account == nil else { return }
            updateAccount(person)
        } catch {
            if generation == sessionGeneration, currentPersonID == nil, !Task.isCancelled {
                identityError = error.localizedDescription
            }
        }
    }

    func loadBlocks(reset: Bool) async {
        await blocks.load(reset: reset) { try await self.authorizedCredentials() }
    }

    func changeBlock(_ request: BlockRequest) async {
        guard request.session == sessionGeneration else { return }
        if currentPersonID == nil { await loadCurrentPerson() }
        guard request.session == sessionGeneration,
              !follows.pending.contains(request.id), incomingFollowRequests.changingID != request.id else { return }
        do {
            try await blocks.set(request.blocking, id: request.id, viewerID: currentPersonID) {
                try await self.authorizedCredentials()
            }
            guard request.session == sessionGeneration else { return }
            follows.clearRelationship(request.id)
            incomingFollowRequests.invalidateAfterBlock(personID: request.id)
            notificationInbox.invalidateAfterBlock()
            if let viewer = currentPersonID {
                conversations = conversations.afterBlockChange(personID: request.id, viewer: viewer, chatIDs: &chatIDs)
            }
        } catch {
            guard request.session == sessionGeneration else { return }
            if case OpenBookError.http(let status, _) = error, [404, 405, 422, 501].contains(status) {
                errorMessage = L10n.text("block.unavailable")
            } else {
                errorMessage = L10n.text("block.unconfirmed")
            }
        }
    }

    func submitReport(_ target: ReportTarget, draft: NewReport, session: Int) async throws {
        let id = target.commentID ?? target.postID
        guard session == sessionGeneration, currentPersonID.flatMap(UUID.init(uuidString:)) == target.viewerID else {
            throw CancellationError()
        }
        guard pendingReports.insert(id).inserted else { throw OpenBookError.message(L10n.text("report.pending")) }
        defer { if session == sessionGeneration { pendingReports.remove(id) } }
        let auth = try await authorizedCredentials()
        try Task.checkCancellation()
        guard session == sessionGeneration else { throw CancellationError() }
        try await api.report(target, draft: draft, credentials: auth)
        guard session == sessionGeneration else { throw CancellationError() }
    }

    func authorizedCredentials(minimumValidity: TimeInterval = 0) async throws -> Credentials {
        guard let current = credentials else { throw OpenBookError.message(L10n.text("auth.connectFirst")) }
        return try await renewal.authorized(current: current, minimumValidity: minimumValidity, refresh: { current in
            guard let refreshToken = current.refreshToken else { throw OAuthTokenError.reauthenticationRequired }
            let token = try await self.api.token(instance: current.instance, fields: [
                "grant_type": "refresh_token", "client_id": current.clientID, "refresh_token": refreshToken
            ])
            return try Credentials(instance: current.instance, clientID: current.clientID, token: token,
                                   previousRefreshToken: current.refreshToken)
        }, save: { renewed in
            try self.keychain.save(renewed)
            if current.accessToken != renewed.accessToken { self.deletion.credentialsChanged() }
            self.credentials = renewed
        }, invalidate: { reason in
            self.deletion.credentialsChanged()
            self.requiresReauthentication = true
            try self.keychain.clear()
            if case .invalidClient = reason {
                UserDefaults.standard.removeObject(forKey: "oauth.client.\(current.instance.origin.absoluteString)")
            }
        })
    }
}
