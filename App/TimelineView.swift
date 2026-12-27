import SwiftUI
import OpenBookCore
#if os(iOS)
import UIKit
#endif

private extension PostGenerator {
    static var currentApp: PostGenerator {
        #if os(macOS)
        let platform = "macOS"
        #else
        let platform = "iOS"
        #endif
        return PostGenerator(name: "OpenBook Mobile", platform: platform,
                             version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
    }
}

struct TimelineView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    #if os(iOS)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #endif
    let instanceHost: String
    @State private var engine: PostEngine = .timeline
    @State private var navigation = AppNavigation()
    @State private var composer = PostComposer(generator: .currentApp)
    @State private var isComposing = false
    @State private var pendingQuote: Post?
    @State private var feedRevision = UUID()
    @State private var confirmationMessage: String?
    @State private var discoverySearch = DiscoverySearch()
    @State private var isSearchPresented = false
    @State private var autofocusSearch = true
    @State private var restoreSearchOnBack = false
    @State private var reloadTimelineOnBack = false

    private var instanceName: String { store.instanceMetadata?.displayName ?? instanceHost }

    private var isPhone: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

    var body: some View {
        Group {
            #if os(iOS)
            ZStack {
                timelineNavigation
                    .accessibilityHidden(isSearchPresented)
                    .allowsHitTesting(!isSearchPresented)
                if isSearchPresented { searchOverlay }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isSearchPresented)
            #else
            timelineNavigation
            #endif
        }
        .onChange(of: navigation.quoteRequest?.id) {
            guard let post = navigation.quoteRequest else { return }
            navigation.quoteRequest = nil
            if composer.hasDraft {
                pendingQuote = post
            } else {
                composeQuote(post)
            }
        }
        .alert(L10n.text("draft.exists"), isPresented: Binding(
            get: { pendingQuote != nil }, set: { if !$0 { pendingQuote = nil } }
        ), presenting: pendingQuote) { post in
            Button(L10n.text("draft.resume")) { isComposing = true }
            Button(L10n.text("draft.discardQuote"), role: .destructive) {
                composeQuote(post, replacingDraft: true)
            }
            Button(L10n.text("action.cancel"), role: .cancel) {}
        } message: { _ in
            Text(L10n.text("draft.quoteHint"))
        }
        .onChange(of: navigation.path.isEmpty) {
            if navigation.path.isEmpty { refreshAfterHashtagChange() }
            restoreSearchIfNeeded()
        }
        .onChange(of: store.hashtagFollows.mutationRevision) {
            reloadTimelineOnBack = true
            if navigation.path.isEmpty { refreshAfterHashtagChange() }
        }
        .onChange(of: store.sessionRevision, resetSearch)
        .task(id: pollingSession) {
            guard pollingSession != nil else { return }
            await store.notificationInbox.poll { try await store.authorizedCredentials() }
        }
    }

    private var pollingSession: String? {
        scenePhase == .active && !store.requiresReauthentication ? "\(store.sessionRevision)-\(store.blocks.revision)" : nil
    }

    private var timelineNavigation: some View {
        NavigationStack(path: $navigation.path) {
            timelineContent
                .navigationTitle(instanceName)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .navigationDestination(for: AppRoute.self) { route in
                    switch route {
                    case .deleteAccount: AccountDeletionView()
                    case .blockedAccounts: BlockedAccountsView()
                    case .settings: SettingsView(instanceHost: instanceHost)
                    case .myProfile: PersonView(target: .mine)
                    case .followRequests: FollowRequestsView().id(store.blocks.revision)
                    case .notifications: NotificationsView().id(store.blocks.revision)
                    case .messages: ConversationsView()
                    case .messageSearch: MessageSearchView().modifier(BackNavigation())
                    case .newMessage(let contact):
                        NewMessageView(contact: contact, draft: store.messageDraft(for: .person(contact.id)))
                    case .conversation(let id, let focus):
                        ConversationView(id: id, focus: focus, draft: store.messageDraft(for: .conversation(id)))
                    case .myCollections: MyCollectionsView()
                    case .collection(let id): CollectionDetailView(collectionID: id)
                    case .person(let id): PersonView(target: .id(id))
                    case .mention(let mention): PersonView(target: .mention(mention))
                    case .hashtag(let tag): HashtagDetailView(tag: tag)
                    case .hashtags: HashtagsView()
                    case .post(let id): PostDetailView(postID: id, api: store.api)
                    case .postComment(let postID, let commentID): PostDetailView(postID: postID, focusCommentID: commentID, api: store.api)
                    case .people(let id, let relationship): PeopleView(personID: id, relationship: relationship).id(store.blocks.revision)
                    }
                }
                .toolbar {
                    #if os(iOS)
                    ToolbarItem(placement: .principal) {
                        Text(instanceName).font(.headline).lineLimit(1)
                    }
                    #endif
                    ToolbarItem {
                        Button(composer.hasDraft ? L10n.text("draft.resume") : L10n.text("composer.new"), systemImage: "square.and.pencil") { confirmationMessage = nil; isComposing = true }
                            .accessibilityIdentifier("new-post-button")
                    }
                    ToolbarItem {
                        if let count = store.notificationInbox.unreadCount {
                            NotificationBell(count: count) { navigation.path.append(.notifications) }
                        }
                    }
                    if !isPhone {
                        ToolbarItem { accountMenu { EmptyView() } }
                    }
                }
        }
        .environment(navigation)
        .modifier(BlockConfirmation(navigation: navigation))
        .task {
            if !store.blocks.pages.hasLoaded && !store.blocks.unsupported {
                await store.loadBlocks(reset: true)
            }
        }
        #if os(macOS)
        .focusedSceneValue(\.settingsNavigation, navigation)
        #endif
        .task { await store.loadCurrentPerson() }
        .task { await store.loadInstanceMetadata() }
        .sheet(item: Binding(get: { navigation.report }, set: { navigation.report = $0 })) { request in
            ReportView(request: request) {
                navigation.report = nil
                confirmationMessage = L10n.text("report.success")
            }
        }
        .sheet(isPresented: $isComposing) {
            NewPostView(composer: composer) { result in
                store.publications.register(result)
                if result.wasDeferred {
                    confirmationMessage = result.monitorID == nil
                        ? L10n.text("composer.unreadable")
                        : L10n.text("composer.processing")
                } else if let original = composer.quotedPost,
                          result.post?.quotedPost?.id.lowercased() != original.id.lowercased() {
                    confirmationMessage = L10n.text("composer.checkQuote")
                } else {
                    confirmationMessage = result.post == nil
                        ? L10n.text("composer.checkTimeline")
                        : L10n.text("post.published")
                }
                composer.reset()
                returnToTimeline()
            } checkTimeline: { returnToTimeline() } close: { isComposing = false }
        }
        .safeAreaInset(edge: .bottom) {
            if let message = confirmationMessage {
                HStack {
                    Label(message, systemImage: "checkmark.circle.fill")
                    Spacer()
                    Button(L10n.text("action.close"), systemImage: "xmark") { confirmationMessage = nil }
                        .labelStyle(.iconOnly)
                }
                .font(.subheadline).padding().background(.regularMaterial)
            }
        }
    }

    private var timelineContent: some View {
        let feed = PostListView(source: .feed(engine), api: store.api, title: nil, columnWidth: FeedLayout.columnWidth, refreshHeader: {
            recheckNotifications()
            await store.loadInstanceMetadata()
            return true
        }, refreshControl: { refreshButton in
            if isPhone {
                accountMenu { refreshButton }
            } else {
                refreshButton
            }
        }) {
            if store.requiresReauthentication {
                Text(L10n.text("auth.expiredHint"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            PostPublicationsView { feedRevision = UUID() }
        }
        .id("\(engine.rawValue)-\(feedRevision.uuidString)")

        #if os(macOS)
        // Rebuilding the list as the composer closes can leave a stale top inset on macOS.
        return VStack(spacing: 0) {
            sourceBar
            feed
        }
        #else
        return feed.safeAreaInset(edge: .top, spacing: 0) { sourceBar }
        #endif
    }

    private var sourceBar: some View {
        HStack(spacing: 8) {
            ForEach(PostEngine.allCases) { source in
                let selected = engine == source
                Button {
                    engine = source
                } label: {
                    Text(source.title)
                        .font(.subheadline.weight(selected ? .semibold : .medium))
                        .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                        .overlay(alignment: .bottom) {
                            if selected { Capsule().fill(.tint).frame(width: 36, height: 2) }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("feed-source-\(source.rawValue)")
            }
        }
        .padding(.horizontal, 14)
        .overlay(alignment: .bottom) { Divider().opacity(0.55) }
        .frame(maxWidth: FeedLayout.columnWidth)
        .frame(maxWidth: .infinity)
        .background(.background)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.text("home.source"))
    }

    private func recheckNotifications() {
        guard store.notificationInbox.unreadCount == nil, !store.requiresReauthentication else { return }
        let session = store.sessionRevision
        Task {
            await store.notificationInbox.refreshCount {
                guard store.sessionRevision == session else { throw CancellationError() }
                return try await store.authorizedCredentials()
            }
        }
    }

    private func accountMenu(@ViewBuilder refreshButton: @escaping () -> some View) -> some View {
        AsyncImage(url: safeImageURL(store.currentPersonAvatar)) { phase in
            accountMenu(avatar: phase.image, refreshButton: refreshButton)
        }
    }

    // Native menus need a finished Image, including the circular crop.
    private func profileIcon(_ avatar: Image?) -> Image {
        let fallback = Image(systemName: "person.crop.circle")
        guard let avatar else { return fallback }
        let renderer = ImageRenderer(content: avatar.resizable().scaledToFill()
            .frame(width: 20, height: 20).clipShape(Circle()))
        renderer.scale = displayScale
        guard let image = renderer.cgImage else { return fallback }
        return Image(decorative: image, scale: displayScale).renderingMode(.original)
    }

    private func accountMenu(avatar: Image?, @ViewBuilder refreshButton: () -> some View) -> some View {
        Menu {
            Button { navigation.path.append(.myProfile) } label: {
                Label { Text(L10n.text("profile.mine")) } icon: { profileIcon(avatar) }
            }
            Button(L10n.text("messages.title"), systemImage: "envelope") { navigation.path.append(.messages) }
            Button(L10n.text("search.action"), systemImage: "magnifyingglass") { presentSearch(autofocus: true) }
                .accessibilityIdentifier("profile-search-button")
            Button(L10n.text("tags.title"), systemImage: "number") { navigation.path.append(.hashtags) }
            Button(L10n.text("collections.title"), systemImage: "bookmark") { navigation.path.append(.myCollections) }
            refreshButton()
            if store.identityError != nil {
                Button(L10n.text("account.reload"), systemImage: "arrow.clockwise") { Task { await store.loadCurrentPerson() } }
            }
            if store.instanceMetadataError != nil {
                Button(L10n.text("home.reloadName"), systemImage: "arrow.clockwise") {
                    Task { await store.loadInstanceMetadata() }
                }
            }
            Divider()
            Button(L10n.text("settings.title"), systemImage: "gearshape") { navigation.path.append(.settings) }
        } label: {
            (avatar ?? Image(systemName: "person.crop.circle.fill"))
                .resizable().scaledToFill()
                .frame(width: 28, height: 28).clipShape(Circle())
        }
        .accessibilityLabel(L10n.text("account.menu"))
        .help(L10n.text("account.menu"))
        #if os(macOS)
        .popover(isPresented: Binding(get: { isSearchPresented }, set: { presented in
            if !presented { closeSearch() }
        }), arrowEdge: .top) {
            searchPanel(resultsHeight: 200).frame(width: 340)
        }
        #endif
    }

    #if os(iOS)
    private var searchOverlay: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottom) {
                Color.black.opacity(0.2)
                    .ignoresSafeArea(.container)
                    .onTapGesture { closeSearch() }
                    .accessibilityHidden(true)
                searchPanel(resultsHeight: max(0, min(320, geometry.size.height - 80)))
                    .frame(maxWidth: 500)
                    // Keep the material behind the panel so secondary content renders in the scroll view.
                    .background { RoundedRectangle(cornerRadius: 22).fill(.regularMaterial) }
                    .shadow(color: .black.opacity(0.15), radius: 14, y: 4)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            }
        }
        .transition(.opacity)
    }
    #endif

    private func searchPanel(resultsHeight: CGFloat) -> some View {
        SearchPanel(search: discoverySearch, autofocus: autofocusSearch, resultsHeight: resultsHeight,
                        limitsResultsWithKeyboard: isPhone, close: closeSearch) { route in
            restoreSearchOnBack = true
            closeSearch()
            navigation.path.append(route)
        }
    }

    private func presentSearch(autofocus: Bool) {
        autofocusSearch = autofocus
        discoverySearch.resume()
        isSearchPresented = true
    }

    private func closeSearch() {
        discoverySearch.cancelPending()
        isSearchPresented = false
    }

    private func restoreSearchIfNeeded() {
        guard navigation.path.isEmpty, restoreSearchOnBack else { return }
        restoreSearchOnBack = false
        presentSearch(autofocus: false)
    }

    private func resetSearch() {
        closeSearch()
        restoreSearchOnBack = false
        discoverySearch = DiscoverySearch()
        reloadTimelineOnBack = false
    }

    private func refreshAfterHashtagChange() {
        guard reloadTimelineOnBack else { return }
        reloadTimelineOnBack = false
        if engine == .timeline { feedRevision = UUID() }
    }

    private func composeQuote(_ post: Post, replacingDraft: Bool = false) {
        guard let current = store.management.currentQuotablePost(post) else {
            confirmationMessage = L10n.text("quote.unavailable")
            return
        }
        if replacingDraft { composer.reset() }
        composer.setQuote(current)
        confirmationMessage = nil
        isComposing = true
    }

    private func returnToTimeline() {
        isComposing = false
        engine = .timeline
        navigation.path = []
        feedRevision = UUID()
    }
}

struct PostRow: View {
    @EnvironmentObject private var store: AppStore
    let post: Post
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pixelLength) private var pixelLength
    var opensDetails = true
    @State private var revealedVersion: WarningVersion?
    private var revealed: Bool { revealedVersion == WarningVersion(post) }
    @State private var activeEditor: PostEditor?
    @State private var activeImage: PostImageSelection?
    @State private var confirmDelete = false
    @State private var showCollections = false
    @State private var showPrivateShare = false

    var body: some View {
        let card = RoundedRectangle(cornerRadius: 16)
        VStack(alignment: .leading, spacing: 14) {
            if let announce = post.postAnnounce {
                Button { navigation.path.append(.person(announce.announceAuthor.personId)) } label: {
                    Label(L10n.text("post.boostedBy", announce.announceAuthor.personName), systemImage: "arrow.2.squarepath")
                        .font(.caption).foregroundStyle(.secondary)
                }.buttonStyle(.plain).disabled(announce.announceAuthor.isDeleted)
            }
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Button { navigation.path.append(.person(post.postAuthor.personId)) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Avatar(url: post.postAuthor.personAvatar)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(post.postAuthor.personName).font(.headline).foregroundStyle(.primary)
                                if !post.postAuthor.isDeleted { Text(post.postAuthor.handle).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer(minLength: 0)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(post.postAuthor.personName)
                    .accessibilityValue(post.postAuthor.handle)
                    .accessibilityHint(post.postAuthor.isDeleted ? "" : L10n.text("profile.opensAuthor"))
                    .disabled(post.postAuthor.isDeleted)
                    VStack(alignment: .leading, spacing: 3) {
                        if post.postEditedAt != nil { Text(L10n.text("post.edited")) }
                        if let date = post.publishedDate { PostDateText(date: date) }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.leading, 56)
                }
                if post.isOwned(by: store.currentPersonID) {
                    Menu {
                        Button(L10n.text("action.edit"), systemImage: "pencil") {
                            guard let userID = store.currentPersonID else { return }
                            activeEditor = PostEditor(postID: post.id, currentPersonID: userID, api: store.api)
                        }.disabled(!post.supportsBasicEditing)
                        Button(L10n.text("post.delete"), systemImage: "trash", role: .destructive) { confirmDelete = true }
                    } label: { Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
                    .accessibilityLabel(L10n.text("post.actions"))
                    .disabled(store.management.pending.contains(post.id))
                } else if let target = ReportTarget(post: post, viewerID: store.currentPersonID) {
                    ReportMenu(target: target)
                }
            }

            if post.postCW && !revealed {
                Button { revealedVersion = WarningVersion(post) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "eye.slash").font(.title2)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(post.postCWText.flatMap { $0.isEmpty ? nil : $0 } ?? L10n.text("warning.title"))
                                .font(.subheadline.bold())
                            Text(L10n.text("warning.reveal"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.primary)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.gray.opacity(0.18), in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text("warning.description", post.postCWText.flatMap { $0.isEmpty ? nil : $0 } ?? L10n.text("warning.hidden")))
                .accessibilityHint(L10n.text("warning.hint"))
            } else if post.postCW {
                Button(L10n.text("warning.hide"), systemImage: "eye.slash") { revealedVersion = nil }
                    .font(.caption).buttonStyle(.borderless)
                    .frame(minHeight: 44)
            }
            if !post.postCW || revealed { postBody }
            if let error = store.management.errors[post.id] { Text(error).font(.footnote).foregroundStyle(.red) }
            if store.management.pending.contains(post.id) { ProgressView(L10n.text("post.refreshing")) }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(colorScheme == .dark ? 0.055 : 0.032), in: card)
        .overlay {
            card.strokeBorder(.primary.opacity(colorScheme == .dark ? 0.05 : 0.035), lineWidth: pixelLength)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .sheet(item: $activeEditor) { model in
            EditPostView(editor: model) { activeEditor = nil }
        }
        .sheet(isPresented: $showPrivateShare) {
            if let id = UUID(uuidString: post.id) { PrivateShareSheet(share: .post(id)) }
        }
        .sheet(isPresented: $showCollections) { CollectionPicker(item: .post(post.id.lowercased())) }
        .imageViewer(selection: $activeImage)
        .confirmationDialog(L10n.text("post.deletePrompt"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L10n.text("post.delete"), role: .destructive) {
                Task {
                    _ = await store.management.delete(post: post, currentPersonID: store.currentPersonID) { try await store.authorizedCredentials() }
                }
            }
        } message: { Text(L10n.text("post.deleteHint")) }
    }

    private var postBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title = post.postName, !title.isEmpty {
                CustomEmojiText(title, emojis: post.postCustomEmojis, textStyle: .title3, weight: .bold)
            }
            if !post.postContent.isEmpty { MarkdownPostView(post.postContent, baseURL: post.postUri, emojis: post.postCustomEmojis) }
            PostAttachmentsView(attachments: post.postAttachments ?? [], selection: $activeImage)
            if let source = post.postSourceUri, let url = safeImageURL(URL(string: source)) {
                Link(L10n.text("post.source"), destination: url).font(.subheadline)
            }
            if let location = post.postAttributes.postLocation, !location.displayName.isEmpty {
                Label(location.displayName, systemImage: "mappin.and.ellipse")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let original = post.quotedPost, !store.blocks.restricted(original.postAuthor.id),
               let current = store.management.currentQuotablePost(original) {
                Button { navigation.path.append(.post(current.id)) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(L10n.text("quote.title"), systemImage: "quote.bubble")
                            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        QuotedPostCard(post: current, interactive: true)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityHint(L10n.text("quote.open"))
            }
            if !opensDetails, let generator = post.postGenerator?.label {
                Text(L10n.text("post.generator", generator))
                    .font(.caption.italic())
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            postActions
            if store.comments.unknownCounts.contains(post.id.lowercased()) {
                VStack(alignment: .leading, spacing: 6) {
                    if let message = store.comments.countErrors[post.id.lowercased()] { Text(message).font(.footnote) }
                    Button(L10n.text("comments.refreshCount")) {
                        Task { await store.comments.refreshCount(postID: post.id) { try await store.authorizedCredentials() } }
                    }.disabled(store.comments.countPending.contains(post.id.lowercased()))
                }
            }
            if let message = store.announces.errors[post.id] {
                VStack(alignment: .leading, spacing: 6) {
                    Text(message).font(.footnote).foregroundStyle(.red)
                    if store.announces.needsRefresh.contains(post.id) {
                        Button(L10n.text("post.refreshBoost")) {
                            Task { await store.announces.refresh(post: post) { try await store.authorizedCredentials() } }
                        }.disabled(store.announces.pending.contains(post.id) || store.management.pending.contains(post.id))
                    }
                }
            }
            if let message = store.likes.errors[post.id] {
                VStack(alignment: .leading, spacing: 6) {
                    Text(message).font(.footnote).foregroundStyle(.red)
                    if store.likes.needsRefresh.contains(post.id) {
                        Button(L10n.text("post.refreshLike")) {
                            Task { await store.likes.refresh(post: post) { try await store.authorizedCredentials() } }
                        }.disabled(store.likes.pending.contains(post.id) || store.management.pending.contains(post.id))
                    }
                }
            }
        }
    }

    private var postActions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { actionButtons }
                .fixedSize(horizontal: true, vertical: false)
            VStack(spacing: 4) { actionButtons }
        }
        .labelStyle(PostCardActionLabelStyle())
        .frame(maxWidth: .infinity)
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var actionButtons: some View {
        let likes = store.likes.state(for: post)
        let comments = store.comments.count(for: post)
        let announces = store.announces.state(for: post)

        Button {
            Task { await store.likes.toggle(post: post) { try await store.authorizedCredentials() } }
        } label: {
            HStack(spacing: 6) {
                if store.likes.pending.contains(post.id) { ProgressView().controlSize(.mini) }
                Label(likes.count.map(String.init) ?? "—",
                      systemImage: likes.liked ? "hand.thumbsup.fill" : "hand.thumbsup")
            }
            .frame(minWidth: 48, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(likes.liked ? Color.indigo : Color.secondary)
        .disabled(store.likes.pending.contains(post.id) || store.management.pending.contains(post.id))
        .accessibilityLabel(likes.liked ? L10n.text("post.unlike") : L10n.text("post.like"))
        .accessibilityValue(likes.count.map { L10n.count("post.likes", $0) } ?? L10n.text("post.staleCount"))

        if opensDetails {
            Button { navigation.path.append(.post(post.id)) } label: {
                Label(comments.map(String.init) ?? "—", systemImage: "bubble")
                    .frame(minWidth: 48, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.text("post.openDetail"))
            .accessibilityValue(comments.map { L10n.count("post.comments", $0) } ?? L10n.text("comments.staleCount"))
        } else {
            Label(comments.map(String.init) ?? "—", systemImage: "bubble")
                .accessibilityLabel(comments.map { L10n.count("post.comments", $0) } ?? L10n.text("comments.staleCount"))
        }

        Menu {
            Button(announces.announced ? L10n.text("post.undoBoost") : L10n.text("post.boost"), systemImage: "arrow.2.squarepath") {
                Task { await store.announces.toggle(post: post) { try await store.authorizedCredentials() } }
            }
            .disabled(!store.announces.canToggle(post: post) || store.announces.pending.contains(post.id) || store.management.pending.contains(post.id))
            if post.canQuote {
                Button(L10n.text("quote.action"), systemImage: "quote.bubble") { navigation.quoteRequest = post }
                    .disabled(store.management.pending.contains(post.id))
            }
            if post.postVisibility != "direct", UUID(uuidString: post.id) != nil, !store.conversations.messagingUnavailable {
                Button(L10n.text("share.private"), systemImage: "envelope") { showPrivateShare = true }
            }
        } label: {
            HStack(spacing: 6) {
                if store.announces.pending.contains(post.id) { ProgressView().controlSize(.mini) }
                Label(announces.count.map(String.init) ?? "—", systemImage: "arrow.2.squarepath")
                if announces.announced { Image(systemName: "checkmark") }
            }
            .frame(minWidth: 48, minHeight: 44)
            .contentShape(Rectangle())
        }
        #if os(macOS)
        .menuStyle(.borderlessButton)
        .fixedSize()
        #endif
        .menuIndicator(.hidden)
        .foregroundStyle(announces.announced ? Color.indigo : Color.secondary)
        .accessibilityLabel(L10n.text("post.share"))
        .accessibilityValue(announces.count.map { L10n.count("post.shares", $0) } ?? L10n.text("post.staleCount"))

        if post.postVisibility != "direct" {
            let saved = store.collectionMembership.bookmark(for: post)
            Button { showCollections = true } label: {
                Image(systemName: saved == true ? "bookmark.fill" : "bookmark")
                    .font(.body.weight(.medium))
                    .frame(minWidth: 48, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(saved == true ? Color.indigo : Color.secondary)
            .accessibilityLabel(L10n.text("collections.save"))
            .accessibilityValue(saved.map { $0 ? L10n.text("bookmark.saved") : L10n.text("bookmark.unsaved") } ?? L10n.text("bookmark.unavailable"))
        }
    }
}

private struct PostCardActionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.body.weight(.medium)).accessibilityHidden(true)
            configuration.title.font(.footnote.monospacedDigit())
        }
    }
}

struct PostDateText: View {
    let date: Date

    var body: some View {
        SwiftUI.TimelineView(PostDateSchedule(published: date)) { context in
            Text(PostTimestamp.text(for: date, now: context.date))
                .help(date.formatted(date: .abbreviated, time: .shortened))
        }
    }
}

private struct PostDateSchedule: TimelineSchedule {
    let published: Date

    func entries(from startDate: Date, mode: Mode) -> Entries {
        Entries(published: published, nextDate: startDate)
    }

    struct Entries: Sequence, IteratorProtocol {
        let published: Date
        var nextDate: Date?

        mutating func next() -> Date? {
            guard let current = nextDate else { return nil }
            nextDate = PostTimestamp.nextUpdate(for: published, after: current)
            return current
        }
    }
}
