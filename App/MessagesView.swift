import SwiftUI
import OpenBookCore
import Observation

struct ConversationsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.scenePhase) private var phase
    private var pages: CollectionPages<Conversation> { store.conversations }

    private var active: Bool {
        phase == .active && navigation.path.last == .messages && !store.requiresReauthentication
    }

    var body: some View {
        List {
            if pages.messagingUnavailable {
                ContentUnavailableView(L10n.text("messages.unavailable"), systemImage: "envelope",
                                       description: Text(L10n.text("messages.unsupported")))
            } else if let account = store.currentPersonID {
                ForEach(pages.items) { conversation in
                    if let person = conversation.recipient(for: account) {
                        Button {
                            navigation.path.append(.conversation(conversation.conversationId))
                        } label: {
                            ConversationRow(person: person, conversation: conversation, account: account)
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 3, leading: 12, bottom: 3, trailing: 12))
                        .listRowSeparator(.hidden)
                    } else {
                        Text(L10n.text("conversation.unavailable")).foregroundStyle(.secondary)
                    }
                }
                if pages.hasLoaded && pages.items.isEmpty && pages.errorMessage == nil {
                    ContentUnavailableView(L10n.text("conversations.empty"), systemImage: "envelope.open")
                }
                if pages.next != nil && pages.errorMessage == nil && !pages.isLoading {
                    ProgressView().onAppear { Task { await load(false) } }
                } else {
                    CollectionPagingControls(pages: pages, load: { await load($0) })
                }
            } else if let error = store.identityError {
                Text(error)
                Button(L10n.text("action.retry")) { Task { await load(true) } }
            } else {
                ProgressView()
            }
        }
        .listStyle(.plain)
        .frame(maxWidth: FeedLayout.columnWidth)
        .frame(maxWidth: .infinity)
        .navigationTitle(L10n.text("messages.title"))
        .modifier(BackNavigation())
        .toolbar {
            if pages.hasLoaded && !pages.messagingUnavailable {
                Button(L10n.text("messages.new"), systemImage: "square.and.pencil") {
                    navigation.path.append(.messageSearch)
                }
            }
            PostRefreshButton(isDisabled: pages.isLoading) { await load(true) }
        }
        .refreshable { await load(true) }
        .task(id: active) {
            guard active else { return }
            while !Task.isCancelled {
                if pages.errorMessage == nil && store.identityError == nil { await load(true, preserveHistory: true) }
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
    }

    private func load(_ reset: Bool, preserveHistory: Bool = false) async {
        let session = store.sessionRevision
        await store.loadCurrentPerson()
        guard store.currentPersonID != nil, session == store.sessionRevision, active else { return }
        await pages.load(reset: reset) { next in
            let credentials = try await store.authorizedCredentials()
            try Task.checkCancellation()
            guard session == store.sessionRevision else { throw CancellationError() }
            let page = try await store.api.conversations(next: next, credentials: credentials)
            guard preserveHistory else { return page }
            return page.mergingOlderConversations(from: pages)
        }
    }
}

private struct ConversationRow: View {
    let person: PersonReference
    let conversation: Conversation
    let account: String

    private var preview: String {
        guard let last = conversation.conversationLastMessage else { return L10n.text("messages.empty") }
        let content = last.messageContent.isEmpty ? last.attachmentLabel ?? "" : last.messageContent
        return last.messageAuthor.id.lowercased() == account.lowercased() ? L10n.text("messages.you", content) : content
    }

    var body: some View {
        HStack(spacing: 12) {
            Avatar(url: person.personAvatar, size: 46)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(person.personName).font(.headline).lineLimit(2)
                    Spacer(minLength: 4)
                    if let last = conversation.conversationLastMessage, let date = PostTimestamp.date(from: last.messageReceivedAt) {
                        PostDateText(date: date).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(preview).lineLimit(2).font(.subheadline).foregroundStyle(.secondary)
            }
            if conversation.conversationUnread {
                Circle().fill(.tint).frame(width: 8, height: 8)
            }
        }
        .padding(12)
        .background(.tint.opacity(conversation.conversationUnread ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(conversation.conversationUnread ? L10n.text("status.unread") : L10n.text("status.read"))
    }
}

private struct VisibleMessages: PreferenceKey {
    static var defaultValue: [UUID: CGRect] { [:] }
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

@MainActor @Observable
final class MessageDraft {
    var text = ""
    var sending = false
    var uncertain = false
    var error: String?
}

struct ConversationView: View {
    let id: UUID
    let focus: UUID?
    @EnvironmentObject private var store: AppStore
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.scenePhase) private var phase
    @State private var history = MessageHistory()
    @State private var conversation: Conversation?
    @Bindable var draft: MessageDraft
    @State private var refreshing = false
    @State private var refreshInFlight = false
    @State private var readPending = false
    @State private var latestVisible: UUID?
    @State private var confirmed: UUID?
    @State private var nextDetailRefresh = ContinuousClock.now
    @State private var blockCheck = 0
    @State private var detailRevision = 0
    @State private var atBottom = true
    @State private var rowHeights: [UUID: CGFloat] = [:]
    @State private var loadError: String?
    @State private var readError = false
    @State private var focusedMessage: UUID?
    @State private var seeking = false
    @State private var focusAttempted = false
    @State private var session: Int?
    @State private var scrollToLatest = 0
    @State private var refreshAfterSend = false

    private var active: Bool {
        phase == .active && navigation.path.last == .conversation(id, focus: focus) && !store.requiresReauthentication
    }

    private var account: String { store.currentPersonID?.lowercased() ?? "" }

    var body: some View {
        VStack(spacing: 0) {
            if let person = conversation?.recipient(for: account) {
                if person.isDeleted {
                    HStack {
                        Avatar(url: nil, size: 34)
                        Text(person.personName).font(.headline)
                        Spacer()
                    }
                    .padding(.horizontal).padding(.bottom, 8)
                } else {
                    HStack {
                        Button { navigation.path.append(.person(person.id)) } label: {
                            HStack {
                                Avatar(url: person.personAvatar, size: 34)
                                VStack(alignment: .leading) {
                                    Text(person.personName).font(.headline)
                                    Text(person.handle).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if !store.blocks.unsupported {
                            Menu {
                                BlockButton(id: person.id, name: person.personName)
                            } label: {
                                Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44)
                            }
                            .accessibilityLabel(L10n.text("block.options"))
                            #if os(macOS)
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            #endif
                            .fixedSize()
                        }
                    }
                    .padding(.horizontal).padding(.bottom, 8)
                }
                Divider()
            }
            if let problem = loadError ?? history.error {
                Text(problem).font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
                Button(history.needsRestart ? L10n.text("action.restart") : L10n.text("action.retry")) {
                    Task { await refresh(restart: true) }
                }.disabled(refreshing || history.loading)
            }
            if readError {
                Button(L10n.text("messages.retryRead")) { Task { await acknowledge() } }.font(.footnote)
            }
            if seeking {
                ProgressView(L10n.text("messages.finding")).font(.caption)
            } else if focusAttempted && focusedMessage == nil && history.error == nil {
                Text(L10n.text("messages.notFound")).font(.footnote).foregroundStyle(.secondary)
            }
            transcript
            if let sendError = draft.error {
                Text(sendError).font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
            }
            if let conversation {
                if conversation.recipient(for: account)?.isDeleted == true {
                    Label(L10n.text("conversation.deleted"), systemImage: "lock")
                        .font(.footnote).foregroundStyle(.secondary).padding()
                } else if let person = conversation.recipient(for: account), !store.blocks.canInteract(person.id) {
                    BlockNotice(id: person.id, name: person.personName).padding()
                } else if conversation.canSend {
                    MessageComposerBar(draft: draft, send: send)
                } else {
                    Text(L10n.text("conversation.disabled")).font(.footnote).padding()
                }
            }
        }
        .frame(maxWidth: FeedLayout.columnWidth)
        .frame(maxWidth: .infinity)
        .navigationTitle(L10n.text("conversation.title"))
        .modifier(BackNavigation())
        .toolbar {
            PostRefreshButton(isDisabled: refreshing || history.loading || draft.sending) { await refresh(restart: true) }
        }
        .task(id: active) {
            guard active else { return }
            if session == nil { session = store.sessionRevision }
            if store.currentPersonID == nil { await store.loadCurrentPerson() }
            nextDetailRefresh = .now
            while !Task.isCancelled {
                // A removed message can invalidate the cursor before we learn about the deletion.
                let checkParticipant = history.needsRestart && ContinuousClock.now >= nextDetailRefresh
                if loadError == nil && (history.error == nil || checkParticipant) && (!draft.sending || conversation == nil) {
                    await refresh(silent: conversation != nil)
                }
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
            }
        }
        .task(id: blockCheck) {
            guard active, let person = conversation?.recipient(for: account), !person.isDeleted else { return }
            await store.blocks.refresh(id: person.id) { try await credentials() }
        }
        .onChange(of: store.blocks.revision) {
            detailRevision += 1
            nextDetailRefresh = .now
            if refreshInFlight || history.fetching { refreshAfterSend = true }
            else { Task { await refresh(silent: true) } }
        }
        .task(id: active && !seeking ? latestVisible : nil) {
            guard active, !seeking, latestVisible != nil, !readError else { return }
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            Task { await acknowledge() }
        }

    }

    private var transcript: some View {
        GeometryReader { viewport in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if history.older != nil && !seeking {
                            Button(L10n.text("messages.earlier")) {
                                Task { await loadOlder(proxy) }
                            }
                            .disabled(history.loading || refreshing)
                            .id(history.older)
                            .onAppear {
                                if history.error == nil && focusedMessage == nil { Task { await loadOlder(proxy) } }
                            }
                        }
                        if history.messages.isEmpty && (refreshing || history.loading) {
                            ProgressView()
                        } else if history.messages.isEmpty && conversation != nil && history.error == nil {
                            Text(L10n.text("messages.empty")).foregroundStyle(.secondary)
                        }
                        ForEach(history.messages) { message in
                            if let day = history.daySeparator(for: message) {
                                Text(day.formatted(date: .abbreviated, time: .omitted))
                                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                    .padding(.vertical, 6)
                            }
                            MessageBubble(content: message.messageContent, share: message.messageShare,
                                          publishedAt: message.messagePublishedAt, mine: message.messageAuthor.id.lowercased() == account)
                                .equatable()
                                .background {
                                    GeometryReader { row in
                                        Color.clear.preference(key: VisibleMessages.self,
                                            value: [message.messageId: row.frame(in: .named("transcript"))])
                                    }
                                }
                                .background(.tint.opacity(focusedMessage == message.messageId ? 0.13 : 0),
                                            in: RoundedRectangle(cornerRadius: 16))
                                .id(message.messageId)
                        }
                    }
                    .padding()
                }
                .coordinateSpace(name: "transcript")
                .defaultScrollAnchor(.bottom)
                .onPreferenceChange(VisibleMessages.self) { frames in
                    // An asynchronous preview can grow after the initial scroll to the last row.
                    // Keep the bottom anchored only if the reader was already there.
                    let heights = frames.mapValues(\.height)
                    let expanded = atBottom && heights.contains { id, height in
                        guard let previous = rowHeights[id] else { return false }
                        return height > previous + 1
                    }
                    if rowHeights != heights { rowHeights = heights }
                    if expanded, active, !seeking, focusedMessage == nil,
                       let last = history.messages.last, (frames[last.messageId]?.maxY ?? .infinity) > viewport.size.height + 1 {
                        scrollToLatest += 1
                        return
                    }
                    updateVisibility(frames, height: viewport.size.height)
                }
                .onChange(of: focusedMessage) {
                    if let focusedMessage { proxy.scrollTo(focusedMessage, anchor: .center) }
                }
                .onChange(of: scrollToLatest) {
                    if let last = history.messages.last { proxy.scrollTo(last.messageId, anchor: .bottom) }
                }
                .refreshable { await refresh() }
            }
        }
    }

    private func updateVisibility(_ frames: [UUID: CGRect], height: CGFloat) {
        if let last = history.messages.last {
            atBottom = (frames[last.messageId]?.maxY ?? .infinity) <= height + 24
        }
        latestVisible = history.messages.last { message in
            guard message.messageAuthor.id.lowercased() != account, let frame = frames[message.messageId] else { return false }
            return frame.maxY > 0 && frame.maxY <= height
        }?.messageId
    }

    private func credentials() async throws -> Credentials {
        try Task.checkCancellation()
        guard session == store.sessionRevision else { throw CancellationError() }
        let auth = try await store.authorizedCredentials()
        guard session == store.sessionRevision else { throw CancellationError() }
        try Task.checkCancellation()
        return auth
    }

    private func loadOlder(_ proxy: ScrollViewProxy) async {
        guard active, !refreshInFlight, !history.fetching, let first = history.messages.first else { return }
        defer { runPendingRefresh() }
        await history.load(previous: true) { page in
            try await store.api.messages(id, page: page, credentials: credentials())
        }
        if history.accessLost { conversation = nil; return }
        if history.messages.first?.id != first.id { proxy.scrollTo(first.messageId, anchor: .top) }
    }

    private func runPendingRefresh() {
        guard refreshAfterSend else { return }
        refreshAfterSend = false
        Task { await refresh() }
    }

    private func refresh(restart: Bool = false, silent: Bool = false) async {
        guard !refreshInFlight, !history.fetching, active else { return }
        refreshInFlight = true
        if !silent { refreshing = true }
        defer {
            refreshInFlight = false
            if !silent { refreshing = false }
            runPendingRefresh()
        }
        do {
            if store.currentPersonID == nil {
                await store.loadCurrentPerson()
                guard store.currentPersonID != nil else { throw OpenBookError.message(L10n.text("identity.unavailable")) }
            }
            if conversation == nil || restart || ContinuousClock.now >= nextDetailRefresh {
                let revision = detailRevision
                let detail = try await store.api.conversation(id, credentials: credentials())
                try Task.checkCancellation()
                guard session == store.sessionRevision, let recipient = detail.recipient(for: account),
                      let personID = UUID(uuidString: recipient.id) else {
                    throw OpenBookError.message(L10n.text("conversation.missing"))
                }
                store.rememberConversation(id, with: personID)
                if revision == detailRevision || recipient.isDeleted {
                    apply(detail)
                    nextDetailRefresh = .now + .seconds(60)
                    blockCheck += 1
                    confirmed = detail.conversationLastReadMessageId
                }
            }
            if loadError != nil { loadError = nil }
            // An unrelated cursor error still requires an explicit restart.
            guard restart || !history.needsRestart else { return }
            let previousLast = history.messages.last?.messageId
            await history.load(restart: restart, silent: silent) { page in
                try await store.api.messages(id, page: page, credentials: credentials())
            }
            if history.needsRestart { nextDetailRefresh = .now }
            if let focus, !focusAttempted, history.error == nil {
                seeking = true
                defer { seeking = false }
                // Bound automatic backfill for old or deleted notification targets.
                for _ in 0..<4 {
                    guard !history.messages.contains(where: { $0.messageId == focus }),
                          history.older != nil, history.error == nil, active, !Task.isCancelled else { break }
                    await history.load(previous: true) { page in
                        try await store.api.messages(id, page: page, credentials: credentials())
                    }
                }
                if !Task.isCancelled && history.error == nil {
                    focusAttempted = true
                    if history.messages.contains(where: { $0.messageId == focus }) {
                        focusedMessage = focus
                        return
                    }
                }
            }
            if history.accessLost { conversation = nil }
            if let last = history.messages.last, history.error == nil,
               restart || (previousLast != last.messageId && (previousLast == nil || atBottom)) {
                scrollToLatest += 1
            }
        } catch is CancellationError { }
        catch {
            guard !Task.isCancelled else { return }
            loadError = error.localizedDescription
            if case OpenBookError.http(let status, _) = error, [401, 403, 404, 410].contains(status) {
                conversation = nil
                history.clear()
            }
        }
    }

    private func apply(_ detail: Conversation) {
        if detail.recipient(for: account)?.isDeleted == true {
            detailRevision += 1
            if conversation?.recipient(for: account)?.isDeleted != true {
                history.clear()
                latestVisible = nil
                focusedMessage = nil
                readError = false
            }
        }
        conversation = detail
        store.conversations.replaceIfPresent(detail)
    }

    private func acknowledge() async {
        guard !readPending, active, !seeking, conversation != nil else { return }
        readPending = true
        defer { readPending = false }
        do {
            while active, let visible = latestVisible, visible != confirmed, conversation != nil {
                let position = confirmed ?? conversation?.conversationLastReadMessageId
                guard history.advancesReadPosition(to: visible, after: position, account: account) else {
                    readError = false
                    return
                }
                let auth = try await credentials()
                guard active, latestVisible == visible else { return }
                let revision = detailRevision
                let updated = try await store.api.conversation(id, readThrough: visible, credentials: auth)
                guard session == store.sessionRevision, conversation != nil, revision == detailRevision else { return }
                confirmed = updated.conversationLastReadMessageId ?? visible
                detailRevision += 1
                apply(updated)
                readError = false
                await store.notificationInbox.refreshCount(replacing: true, credentials: credentials)
                if latestVisible == visible { break }
            }
        } catch {
            guard session == store.sessionRevision else { return }
            if case OpenBookError.http(let status, _) = error, [401, 403, 404, 410].contains(status) {
                history.clear()
                conversation = nil
                loadError = error.localizedDescription
            } else {
                readError = true
            }
        }
    }

    private var canSendToRecipient: Bool {
        guard let conversation, conversation.canSend, let person = conversation.recipient(for: account) else { return false }
        return store.blocks.canInteract(person.id)
    }

    private func send() async {
        guard active, !draft.sending, canSendToRecipient else { return }
        draft.sending = true
        defer { draft.sending = false }
        do {
            let auth = try await credentials()
            guard active, canSendToRecipient else { return }
            _ = try await store.api.sendMessage(draft.text, to: .conversation(id), credentials: auth)
            guard session == store.sessionRevision else { return }
            draft.text = ""
            draft.uncertain = false
            draft.error = nil
            atBottom = true
            if history.fetching || refreshInFlight {
                refreshAfterSend = true
            } else {
                await refresh()
            }
        } catch {
            guard session == store.sessionRevision else { return }
            if case OpenBookError.http(403, _) = error {
                nextDetailRefresh = .now
                await refresh(silent: true)
            }
            if case OpenBookError.http(404, _) = error {
                conversation = nil
                history.clear()
                loadError = L10n.text("conversation.missing")
            }
            draft.uncertain = (error as? MessageSendError) == .uncertain
            draft.error = error.localizedDescription
        }
    }
}

private struct MessageBubble: View, Equatable {
    let content: String
    let share: MessageShare?
    let publishedAt: String
    let mine: Bool

    var body: some View {
        HStack {
            if mine { Spacer(minLength: 36) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
                if !content.isEmpty { Text(content).textSelection(.enabled) }
                if let share {
                    PrivateSharePreview(share: share, interactive: true).id(share)
                } else if content.isEmpty {
                    Text(L10n.text("content.unavailable")).font(.subheadline)
                }
                if let date = PostTimestamp.date(from: publishedAt) {
                    Text(date, style: .time).font(.caption2).opacity(0.85)
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 9)
            .foregroundStyle(mine ? Color.white : Color.primary)
            .background(mine ? Color.indigo : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 17))
            if !mine { Spacer(minLength: 36) }
        }
    }
}

private struct MessageComposerBar: View {
    @Bindable var draft: MessageDraft
    let send: @MainActor () async -> Void
    @State private var confirmRetry = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if draft.text.unicodeScalars.count > 5000 {
                Text(L10n.text("messages.limit")).font(.caption).foregroundStyle(.red)
            }
            HStack(alignment: .bottom, spacing: 10) {
                TextField(L10n.text("messages.placeholder"), text: $draft.text, axis: .vertical)
                    .lineLimit(1...6)
                    .textFieldStyle(.plain)
                    .padding(10)
                    .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
                    .disabled(draft.sending)
                Button {
                    if draft.uncertain { confirmRetry = true } else { Task { await send() } }
                } label: {
                    if draft.sending { ProgressView() }
                    else { Image(systemName: "arrow.up.circle.fill").font(.system(size: 32)) }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .keyboardShortcut(.return, modifiers: .command)
                .accessibilityLabel(L10n.text("messages.send"))
                .disabled(draft.sending || draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.text.unicodeScalars.count > 5000)
            }
        }
        .padding(12)
        .confirmationDialog(L10n.text("messages.resend"), isPresented: $confirmRetry, titleVisibility: .visible) {
            Button(L10n.text("action.resend")) { Task { await send() } }
            Button(L10n.text("action.cancel"), role: .cancel) {}
        }
    }
}

extension CollectionPages where Item == Conversation {
    var messagingUnavailable: Bool {
        guard let status else { return false }
        return [404, 405, 410, 501].contains(status)
    }
}

struct MessageContact: Hashable {
    let id: UUID
    let name: String
    let handle: String
    let avatar: URL?

    var label: some View {
        HStack(spacing: 12) {
            Avatar(url: avatar, size: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.headline)
                Text(handle).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .contentShape(Rectangle())
    }
}

struct MessageSearchView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(AppNavigation.self) private var navigation
    @State private var search = DiscoverySearch()
    var select: ((MessageContact) -> Void)?

    private func contacts(_ profiles: [PersonReference]) -> [MessageContact] {
        var seen = Set<UUID>()
        return profiles.compactMap { person in
            guard !person.isDeleted, let id = UUID(uuidString: person.id), person.id.lowercased() != store.currentPersonID?.lowercased(),
                  seen.insert(id).inserted else { return nil }
            return MessageContact(id: id, name: person.personName, handle: person.handle, avatar: person.personAvatar)
        }
    }

    private var recent: [Conversation] {
        guard let account = store.currentPersonID else { return [] }
        return store.conversations.items.filter { $0.recipient(for: account)?.isDeleted == false }
    }

    private func row(_ contact: MessageContact, canSend: Bool) -> some View {
        Button {
            if let select { select(contact) }
            else { navigation.path.append(.newMessage(contact)) }
        } label: { contact.label }
        .buttonStyle(.plain)
        .disabled(select != nil && (!canSend || !store.blocks.canInteract(contact.id.uuidString)))
    }

    var body: some View {
        let request = search.request
        let session = store.sessionRevision
        List {
            switch search.state {
            case .idle:
                if search.request != nil { ProgressView() }
                else if select != nil, let account = store.currentPersonID, !recent.isEmpty {
                    Section(L10n.text("conversations.recent")) {
                        ForEach(recent) { chat in
                            if let person = chat.recipient(for: account), let id = UUID(uuidString: person.id) {
                                row(MessageContact(id: id, name: person.personName, handle: person.handle, avatar: person.personAvatar), canSend: chat.canSend)
                            }
                        }
                    }
                } else { Text(L10n.text("people.searchHint")).foregroundStyle(.secondary) }
            case .loading: ProgressView()
            case .failure(let message):
                Text(message)
                Button(L10n.text("action.retry")) { search.retry() }
            case .unavailable:
                Text(L10n.text("search.unavailable"))
            case .results(let result):
                let contacts = contacts(result.profiles ?? [])
                if contacts.isEmpty && search.canResolve {
                    Button(L10n.text("search.resolve")) { search.submit() }
                } else if contacts.isEmpty {
                    ContentUnavailableView.search(text: search.query)
                }
                ForEach(contacts, id: \.id) { contact in
                    let chat = store.conversations.items.first {
                        $0.recipient(for: store.currentPersonID ?? "")?.id.lowercased() == contact.id.uuidString.lowercased()
                    }
                    row(contact, canSend: chat?.canSend ?? true)
                }
            }
        }
        .listStyle(.plain)
        .frame(maxWidth: FeedLayout.columnWidth)
        .frame(maxWidth: .infinity)
        .navigationTitle(select == nil ? L10n.text("messages.new") : L10n.text("share.private"))
        .searchable(text: Binding(get: { search.query }, set: search.updateQuery), prompt: L10n.text("people.placeholder"))
        .onSubmit(of: .search) { search.submit() }
        .task(id: request) {
            guard let request else { return }
            await search.load(request) { term in
                guard session == store.sessionRevision else { throw CancellationError() }
                let auth = try await store.authorizedCredentials()
                try Task.checkCancellation()
                guard session == store.sessionRevision, search.request == request else { throw CancellationError() }
                let profiles = try await store.api.searchProfiles(query: term, resolve: request.resolve, credentials: auth)
                guard session == store.sessionRevision else { throw CancellationError() }
                return DiscoveryResults(profiles: profiles, hashtags: nil)
            }
        }
    }
}

struct NewMessageView: View {
    let contact: MessageContact
    @Bindable var draft: MessageDraft
    @EnvironmentObject private var store: AppStore
    @Environment(AppNavigation.self) private var navigation
    @State private var ready = false
    @State private var delivered = false

    var body: some View {
        VStack {
            contact.label.padding()
            Divider()
            Spacer()
            if !ready {
                if store.conversations.messagingUnavailable {
                    ContentUnavailableView(L10n.text("messages.unavailable"), systemImage: "envelope")
                } else if let problem = store.conversations.errorMessage {
                    Text(problem).foregroundStyle(.secondary)
                    Button(L10n.text("action.retry")) { Task { await prepare() } }
                } else { ProgressView() }
            } else if delivered {
                Label(L10n.text("messages.sent"), systemImage: "checkmark.circle")
            }
            Spacer()
            if let error = draft.error {
                Text(error).font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
            }
            if !store.blocks.canInteract(contact.id.uuidString) {
                BlockNotice(id: contact.id.uuidString, name: contact.name).padding()
            } else if ready && !delivered {
                MessageComposerBar(draft: draft, send: send)
            }
        }
        .frame(maxWidth: FeedLayout.columnWidth)
        .frame(maxWidth: .infinity)
        .navigationTitle(L10n.text("messages.new"))
        .modifier(BackNavigation())
        .task {
            await store.blocks.refresh(id: contact.id.uuidString) { try await store.authorizedCredentials() }
            await prepare()
        }
        .onChange(of: store.conversations.hasLoaded) {
            if store.conversations.hasLoaded && !ready { Task { await prepare() } }
        }
    }

    private func prepare() async {
        let session = store.sessionRevision
        let pages = store.conversations
        if draft.text.isEmpty, let known = store.knownConversation(with: contact.id) {
            enter(known)
            return
        }
        if !pages.hasLoaded {
            await pages.load(reset: true) { _ in
                let credentials = try await store.authorizedCredentials()
                guard session == store.sessionRevision else { throw CancellationError() }
                return try await store.api.conversations(next: nil, credentials: credentials)
            }
        }
        guard !Task.isCancelled, session == store.sessionRevision, pages.hasLoaded else { return }
        if draft.text.isEmpty, let known = store.knownConversation(with: contact.id) {
            enter(known)
        } else {
            ready = true
        }
    }

    private func enter(_ id: UUID) {
        guard navigation.path.last == .newMessage(contact) else { return }
        if let index = navigation.path.lastIndex(where: { route in
            if case .conversation(let existing, _) = route { return existing == id }
            return false
        }) {
            navigation.path = Array(navigation.path[...index])
            return
        }
        var path = navigation.path.dropLast()
        if path.last == .messageSearch { path = path.dropLast() }
        navigation.path = Array(path) + [.conversation(id)]
    }

    private func send() async {
        guard !draft.sending, !delivered, navigation.path.last == .newMessage(contact) else { return }
        let session = store.sessionRevision
        draft.sending = true
        defer { draft.sending = false }
        do {
            let credentials = try await store.authorizedCredentials()
            guard session == store.sessionRevision else { return }
            guard store.blocks.canInteract(contact.id.uuidString) else { return }
            let sent = try await store.api.sendMessage(draft.text, to: .person(contact.id), credentials: credentials)
            guard session == store.sessionRevision else { return }
            draft.text = ""
            draft.uncertain = false
            draft.error = nil
            delivered = true
            if let sent {
                store.rememberConversation(sent.messageConversationId, with: contact.id)
                enter(sent.messageConversationId)
            }
        } catch {
            draft.uncertain = (error as? MessageSendError) == .uncertain
            draft.error = error.localizedDescription
        }
    }
}
