import SwiftUI
import OpenBookCore
#if os(iOS)
import UIKit
#endif

struct SearchPanel: View {
    @EnvironmentObject private var store: AppStore
    @FocusState private var isQueryFocused: Bool
    #if os(iOS)
    @State private var isKeyboardVisible = false
    @ScaledMetric(relativeTo: .body) private var keyboardRowHeight: CGFloat = 58
    @ScaledMetric(relativeTo: .caption) private var keyboardSectionHeight: CGFloat = 24
    #endif
    let search: DiscoverySearch
    let autofocus: Bool
    let resultsHeight: CGFloat
    let limitsResultsWithKeyboard: Bool
    let close: () -> Void
    let openResult: (AppRoute) -> Void

    var body: some View {
        let request = search.request
        let session = store.sessionRevision
        let revision = store.hashtagFollows.revision
        VStack(alignment: .leading, spacing: 6) {
            #if os(iOS)
            resultRegion
            #endif
            searchField
            #if os(macOS)
            // Reserve the viewport when the popover opens, before results arrive.
            ScrollView {
                results.frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: resultsHeight)
            #endif
        }
        .padding(10)
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isKeyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
            isKeyboardVisible = false
        }
        #endif
        .task {
            if autofocus {
                await Task.yield()
                if !Task.isCancelled { isQueryFocused = true }
            }
        }
        .task(id: request) {
            guard let request else { return }
            await search.load(request) { term in
                guard session == store.sessionRevision else { throw CancellationError() }
                let credentials = try await store.authorizedCredentials()
                try Task.checkCancellation()
                guard session == store.sessionRevision, search.request == request else { throw CancellationError() }
                let result = try await store.api.search(query: term, resolve: request.resolve, credentials: credentials)
                guard session == store.sessionRevision, search.request == request else { throw CancellationError() }
                try Task.checkCancellation()
                store.hashtagFollows.ingest(result.hashtags ?? [], ifRevision: revision)
                return result
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(L10n.text("search.scope"), text: Binding(get: { search.query }, set: search.updateQuery))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .textFieldStyle(.plain)
                    .accessibilityLabel(L10n.text("search.placeholder"))
                    .accessibilityIdentifier("profile-search-field")
                    .focused($isQueryFocused)
                    .submitLabel(.search)
                    .onSubmit { search.submit() }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))

            Button {
                isQueryFocused = false
                close()
            } label: {
                Label(L10n.text("search.close"), systemImage: "xmark")
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
        }
        .accessibilityElement(children: .contain)
        .accessibilitySortPriority(1)
    }

    #if os(iOS)
    @ViewBuilder
    private var resultRegion: some View {
        if limitsResultsWithKeyboard, isKeyboardVisible, isQueryFocused,
           case .results(let result) = search.state {
            let rowHeight = max(52, keyboardRowHeight)
            let profileCount = result.profiles?.count ?? 0
            let hashtagCount = (result.hashtags?.count ?? 0) + (missingExactHashtag(in: result) == nil ? 0 : 1)
            let count = min(3, profileCount + hashtagCount)
            let sections = (profileCount > 0 ? 1 : 0) + (count > profileCount ? 1 : 0)
            let height = min(resultsHeight, rowHeight * CGFloat(max(1, count)) + keyboardSectionHeight * CGFloat(sections))
            ScrollView {
                resultContent(rowHeight: rowHeight)
            }
            .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.never)
            .frame(height: height)
        } else {
            standardResultRegion
        }
    }

    @ViewBuilder
    private var standardResultRegion: some View {
        switch search.state {
        case .idle: EmptyView()
        default:
            ViewThatFits(in: .vertical) {
                results.fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    results
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .frame(maxHeight: resultsHeight)
        }
    }
    #endif

    private var results: some View { resultContent() }

    @ViewBuilder
    private func resultContent(rowHeight: CGFloat? = nil) -> some View {
        switch search.state {
        case .idle: EmptyView()
        case .loading:
            ProgressView(L10n.text("search.busy")).padding(8)
        case .results(let result):
            let profiles = result.profiles ?? []
            let hashtags = result.hashtags ?? []
            let exact = missingExactHashtag(in: result)
            if profiles.isEmpty && hashtags.isEmpty && exact == nil {
                if search.canResolve {
                    Button(L10n.text("search.resolve")) { search.submit() }.padding(8)
                } else {
                    Text(L10n.text("search.empty")).foregroundStyle(.secondary).padding(8)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    if !profiles.isEmpty {
                        sectionTitle(L10n.text("profiles.title"))
                        ForEach(profiles) { person in
                            resultRow(person, height: rowHeight)
                            if person.id != profiles.last?.id { Divider() }
                        }
                    }
                    if !hashtags.isEmpty || exact != nil {
                        sectionTitle(L10n.text("tags.title"))
                        if let exact {
                            tagRow(exact, label: L10n.text("action.openNamed", exact.title), height: rowHeight)
                            if !hashtags.isEmpty { Divider() }
                        }
                        ForEach(hashtags) { hashtag in
                            tagRow(hashtag.tag, height: rowHeight)
                            if hashtag.id != hashtags.last?.id { Divider() }
                        }
                    }
                }
                .scrollTargetLayout()
            }
        case .unavailable:
            VStack(alignment: .leading, spacing: 4) {
                Text(search.query.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#")
                     ? L10n.text("search.noTags")
                     : L10n.text("search.disabled"))
                    .foregroundStyle(.secondary)
                Button(L10n.text("action.retry")) { search.retry() }
            }
            .padding(8)
        case .failure(let message):
            VStack(alignment: .leading, spacing: 4) {
                Text(message).foregroundStyle(.secondary)
                Button(L10n.text("action.retry")) { search.retry() }
            }
            .padding(8)
        }
    }

    private func missingExactHashtag(in result: DiscoveryResults) -> PostHashtag? {
        let term = search.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard term.hasPrefix("#"), let tag = PostHashtag(term), let hashtags = result.hashtags,
              !hashtags.contains(where: { $0.tag == tag }) else { return nil }
        return tag
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
    }

    private func tagRow(_ tag: PostHashtag, label: String? = nil, height: CGFloat?) -> some View {
        Button {
            isQueryFocused = false
            openResult(.hashtag(tag))
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "number")
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 38, height: 38)
                    .background(.quaternary, in: Circle())
                    .accessibilityHidden(true)
                Text(label ?? tag.title).lineLimit(height == nil ? nil : 1)
                Spacer(minLength: 0)
                if store.hashtagFollows.states[tag] == .accepted {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.tint)
                        .accessibilityLabel(L10n.text("follow.already"))
                }
                Image(systemName: "chevron.right").font(.caption)
                    .foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .padding(.horizontal, 6)
            .frame(minHeight: height ?? 44, maxHeight: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func resultRow(_ person: PersonReference, height: CGFloat? = nil) -> some View {
        Button {
            isQueryFocused = false
            openResult(.person(person.id))
        } label: {
            HStack(spacing: 8) {
                PersonReferenceRow(person: person, singleLine: height != nil)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 6)
            .frame(minHeight: height ?? 44, maxHeight: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(person.isDeleted)
    }
}

struct PersonView: View {
    @Environment(AppNavigation.self) private var navigation
    enum Target: Hashable {
        case mine, id(String), mention(PostMention)
    }

    @EnvironmentObject private var store: AppStore
    let target: Target
    private struct ProfileLoad: Equatable {
        let target: Target
        let blockRevision: Int
    }

    @State private var person: Person?
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var activeImage: PostImageSelection?
    @State private var showCollections = false
    @State private var shareProfile = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var confirmFollowRemoval = false
    @State private var profileCollections = CollectionPages<SavedCollection>()

    private var profileRowInsets: EdgeInsets? {
        #if os(macOS)
        EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14)
        #else
        nil
        #endif
    }

    var body: some View {
        Group {
            if let person {
                PostListView(source: postSource(for: person), api: store.api, title: L10n.text("posts.title"), isRefreshingHeader: isLoading,
                             columnWidth: FeedLayout.columnWidth, refreshHeader: {
                    guard await load() else { return false }
                    await loadCollections(for: person.id, reset: true)
                    return true
                }) {
                    Section {
                        ProfileHeader(person: person, openAvatar: { activeImage = $0 }) {
                            profileActions(for: person)
                        }
                        .listRowInsets(profileRowInsets ?? EdgeInsets(top: 4, leading: 18, bottom: 4, trailing: 18))
                    }
                    Section(L10n.text("profile.connections")) {
                        if postSource(for: person) == .mine {
                            NavigationLink(L10n.text("requests.title"), value: AppRoute.followRequests)
                                .listRowInsets(profileRowInsets)
                        }
                        NavigationLink(value: AppRoute.people(person.personId, .followers)) {
                            CountRow(title: L10n.text("profile.followers"), count: person.personFollowersCount)
                        }
                        .listRowInsets(profileRowInsets)
                        NavigationLink(value: AppRoute.people(person.personId, .following)) {
                            CountRow(title: L10n.text("profile.following"), count: person.personFollowingCount)
                        }
                        .listRowInsets(profileRowInsets)
                    }
                    if let destination = person.personAttributes.personMovedTo {
                        Section(L10n.text("account.moved")) {
                            NavigationLink(L10n.text("profile.openNew"), value: AppRoute.person(destination.personId))
                                .listRowInsets(profileRowInsets)
                        }
                    }
                    if let fields = person.personProfile.personFields, !fields.isEmpty {
                        Section(L10n.text("profile.about")) {
                            ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                                VStack(alignment: .leading, spacing: 4) {
                                    CustomEmojiText(field.label, emojis: person.personAttributes.personCustomEmojis, textStyle: .caption)
                                        .foregroundStyle(.secondary)
                                    CustomEmojiText(field.value, emojis: person.personAttributes.personCustomEmojis).textSelection(.enabled)
                                }
                                .listRowInsets(profileRowInsets)
                            }
                        }
                    }
                    if !profileCollections.items.isEmpty {
                        Section(L10n.text("collections.title")) {
                            ForEach(profileCollections.items) { collection in
                                CollectionLink(collection: collection).listRowInsets(profileRowInsets)
                            }
                            CollectionPagingControls(pages: profileCollections) { reset in
                                await loadCollections(for: person.id, reset: reset)
                            }
                            .listRowInsets(profileRowInsets)
                        }
                    }
                    if let errorMessage {
                        Section { Text(errorMessage).foregroundStyle(.red).listRowInsets(profileRowInsets) }
                    }
                }
                .id(postSource(for: person))
                .task(id: person.id) {
                    if !profileCollections.hasLoaded { await loadCollections(for: person.id, reset: true) }
                }
                .sheet(isPresented: $showCollections) { CollectionPicker(item: .person(person.id.lowercased())) }
            } else if isLoading {
                ProgressView(L10n.text("profile.loading"))
            } else {
                ContentUnavailableView {
                    Label(L10n.text("profile.unavailable"), systemImage: "person.crop.circle.badge.questionmark")
                } description: { Text(errorMessage ?? L10n.text("profile.loadFailed")) } actions: {
                    Button(L10n.text("action.retry")) { Task { await load() } }
                }
            }
        }
        .navigationTitle(target == .mine ? L10n.text("profile.mine") : L10n.text("profile.title"))
        .toolbar {
            if let person, let id = UUID(uuidString: person.id) {
                ToolbarItem {
                    if supportsBlock(person), !store.blocks.unsupported {
                        Menu {
                            if !store.conversations.messagingUnavailable && store.blocks.canInteract(person.id) {
                                Button(L10n.text("share.private"), systemImage: "envelope") { shareProfile = true }
                                Divider()
                            }
                            BlockButton(id: person.id, name: person.personProfile.personName)
                        } label: { Label(L10n.text("block.options"), systemImage: "ellipsis") }
                    } else if !store.conversations.messagingUnavailable {
                        PrivateShareMenu(share: .person(id))
                    }
                }
            }
        }
        .sheet(isPresented: $shareProfile) {
            if let person, let id = UUID(uuidString: person.id) { PrivateShareSheet(share: .person(id)) }
        }
        .modifier(BackNavigation())
        .imageViewer(selection: $activeImage)
        .task(id: ProfileLoad(target: target, blockRevision: store.blocks.revision)) { _ = await load() }
    }

    private func supportsBlock(_ person: Person) -> Bool {
        guard target != .mine, let viewer = store.currentPersonID,
              viewer.lowercased() != person.id.lowercased(), person.personStatus == "active" else { return false }
        return person.personType == "person" || (person.personType == "application" &&
            person.personDomain.lowercased() != store.instanceMetadata?.instanceDomain.lowercased())
    }

    @ViewBuilder
    private func profileActions(for person: Person) -> some View {
        let id = person.id.lowercased()
        let ownProfile = target == .mine || store.currentPersonID?.lowercased() == id
        if !ownProfile && !store.blocks.canInteract(id) {
            BlockNotice(id: id, name: person.personProfile.personName)
        } else {
            regularActions(person, id: id, ownProfile: ownProfile)
        }
    }

    @ViewBuilder
    private func regularActions(_ person: Person, id: String, ownProfile: Bool) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 4))
        layout {
            if !ownProfile {
                followControl(id: id)
                if person.personStatus == "active", store.currentPersonID != nil,
                   let recipientID = UUID(uuidString: id), !store.conversations.messagingUnavailable {
                    ProfileAction(L10n.text("profile.message"), icon: "envelope") {
                        let contact = MessageContact(id: recipientID, name: person.personProfile.personName,
                                                     handle: person.handle, avatar: person.personProfile.personAvatar)
                        navigation.path.append(.newMessage(contact))
                    }
                }
            }
            if person.personStatus == "active" {
                ProfileAction(L10n.text("action.save"), icon: "bookmark") { showCollections = true }
                    .accessibilityLabel(L10n.text("profile.save"))
                    .accessibilityIdentifier("profile-save-button")
            }
        }
        .frame(maxWidth: 324)
        .frame(maxWidth: .infinity)

        if !ownProfile {
            if let error = store.follows.errors[id] {
                Text(error).font(.footnote).foregroundStyle(.red)
            } else if store.currentPersonID == nil {
                Text(L10n.text("account.noIdentity")).font(.caption).foregroundStyle(.secondary)
            } else if store.follows.states[id]?.status == nil && !store.follows.pending.contains(id) {
                Text(L10n.text("follow.unavailable")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func loadCollections(for id: String, reset: Bool) async {
        await profileCollections.load(reset: reset) { next in
            let session = store.sessionRevision
            let auth = try await store.authorizedCredentials()
            try Task.checkCancellation()
            guard session == store.sessionRevision else { throw CancellationError() }
            let page = try await store.api.collections(source: .person(id), next: next, credentials: auth)
            guard session == store.sessionRevision else { throw CancellationError() }
            return page
        }
    }

    @ViewBuilder
    private func followControl(id: String) -> some View {
        if store.follows.pending.contains(id) {
            VStack(spacing: 5) {
                ProgressView().controlSize(.small).frame(width: 44, height: 44)
                Text(L10n.text("status.refreshing")).font(.caption)
            }
            .frame(maxWidth: .infinity)
        } else if store.currentPersonID == nil {
            ProfileAction(L10n.text("action.reload"), icon: "arrow.clockwise") { Task { _ = await load() } }
                .disabled(isLoading)
                .accessibilityLabel(L10n.text("account.reload"))
        } else if let status = store.follows.states[id]?.status {
            Group {
                switch status {
                case .none:
                    ProfileAction(L10n.text("follow.action"), icon: "person.badge.plus") { toggleFollow(id, status: status) }
                case .pending:
                    ProfileAction(L10n.text("follow.pending"), icon: "clock") { confirmFollowRemoval = true }
                        .accessibilityHint(L10n.text("follow.cancelHint"))
                case .accepted:
                    ProfileAction(L10n.text("follow.active"), icon: "checkmark", selected: true) { confirmFollowRemoval = true }
                        .accessibilityHint(L10n.text("follow.stopHint"))
                }
            }
            .disabled(isLoading)
            .accessibilityIdentifier("profile-follow-button")
            .confirmationDialog(status == .pending ? L10n.text("follow.cancelPrompt") : L10n.text("follow.stopPrompt"),
                                isPresented: $confirmFollowRemoval, titleVisibility: .visible) {
                Button(status == .pending ? L10n.text("follow.cancel") : L10n.text("follow.stop"), role: .destructive) {
                    toggleFollow(id, status: status)
                }
                Button(L10n.text("action.back"), role: .cancel) {}
            }
        } else {
            ProfileAction(L10n.text("action.retry"), icon: "arrow.clockwise") {
                Task { await store.follows.load(personID: id) { try await store.authorizedCredentials() } }
            }
            .disabled(isLoading)
            .accessibilityLabel(L10n.text("follow.refresh"))
        }
    }

    private func toggleFollow(_ id: String, status: FollowStatus) {
        Task {
            guard store.blocks.canInteract(id), store.follows.states[id]?.status == status else { return }
            if await store.follows.toggle(personID: id, currentPersonID: store.currentPersonID,
                                          credentials: { try await store.authorizedCredentials() }) {
                _ = await load()
            }
        }
    }

    private func postSource(for person: Person) -> PostSource {
        if target == .mine || person.personId.lowercased() == store.currentPersonID?.lowercased() { return .mine }
        return .person(person.personId)
    }

    @discardableResult
    private func load() async -> Bool {
        guard !isLoading else { return false }
        isLoading = true
        errorMessage = nil
        let session = store.sessionRevision
        defer { isLoading = false }
        do {
            let credentials = try await store.authorizedCredentials()
            try Task.checkCancellation()
            guard session == store.sessionRevision else { return false }
            let result: Person
            switch target {
            case .mine: result = try await store.api.me(credentials: credentials).myPerson
            case .id(let id): result = try await store.api.person(id: id, credentials: credentials)
            case .mention(let mention):
                if let id = person?.id {
                    result = try await store.api.person(id: id, credentials: credentials)
                } else {
                    result = try await store.api.person(mention: mention, credentials: credentials)
                }
            }
            try Task.checkCancellation()
            guard session == store.sessionRevision else { return false }
            person = result
            if target == .mine {
                store.updateAccount(result)
            } else {
                await store.loadCurrentPerson()
                try Task.checkCancellation()
                guard session == store.sessionRevision else { return false }
                if let ownID = store.currentPersonID, ownID.lowercased() != result.id.lowercased() {
                    if supportsBlock(result) {
                        await store.blocks.refresh(id: result.id) { try await store.authorizedCredentials() }
                    }
                    guard session == store.sessionRevision, !Task.isCancelled, store.blocks.canInteract(result.id) else { return true }
                    await store.follows.load(personID: result.id) { try await store.authorizedCredentials() }
                }
            }
            return true
        } catch is CancellationError { }
        catch let error as URLError where error.code == .cancelled { }
        catch {
            guard session == store.sessionRevision, !Task.isCancelled else { return false }
            // Do not keep previously visible data after access has been denied.
            person = nil
            errorMessage = error.localizedDescription
        }
        return false
    }
}

private struct ProfileAction: View {
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void

    init(_ title: String, icon: String, selected: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.selected = selected
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(selected ? Color.white : Color.indigo)
                    .frame(width: 44, height: 44)
                    .background(Color.indigo.opacity(selected ? 1 : 0.12), in: Circle())
                    .accessibilityHidden(true)
                Text(title)
                    .font(.caption.weight(.medium))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct ProfileHeader<Actions: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let person: Person
    let openAvatar: (PostImageSelection) -> Void
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let cover = safeImageURL(person.personProfile.personCoverImage) {
                identity(overCover: true)
                    .foregroundStyle(.white, .white.opacity(0.95))
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 62)
                    .background {
                        GeometryReader { geometry in
                            AsyncImage(url: cover) { image in
                                image.resizable().allowedDynamicRange(.constrainedHigh).scaledToFill()
                            } placeholder: { Color.indigo.opacity(0.35) }
                            .frame(width: geometry.size.width, height: geometry.size.height)
                        }
                        .accessibilityHidden(true)
                        VStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                                .frame(height: 62)
                            LinearGradient(colors: [.black.opacity(0.6), .black.opacity(0.76)], startPoint: .top, endPoint: .bottom)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                identity(overCover: false)
            }
            VStack(alignment: .leading, spacing: 10) {
                actions()
                if person.personStatus == "inactive" || person.personAttributes.personMemorial || person.personAttributes.personFollowApproval {
                    VStack(alignment: .leading, spacing: 4) {
                        if person.personStatus == "inactive" { Label(L10n.text("account.inactive"), systemImage: "pause.circle") }
                        if person.personAttributes.personMemorial { Label(L10n.text("account.memorial"), systemImage: "heart") }
                        if person.personAttributes.personFollowApproval { Label(L10n.text("follow.approval"), systemImage: "lock") }
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            }
            if let summary = person.personProfile.personSummary, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.text("profile.bio")).font(.headline).accessibilityAddTraits(.isHeader)
                    MarkdownPostView(summary, baseURL: person.personUri, emojis: person.personAttributes.personCustomEmojis)
                        .lineSpacing(3)
                }
            }
        }
        #if os(iOS)
        .frame(maxWidth: 640, alignment: .leading)
        #endif
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }

    private func identity(overCover: Bool) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        return layout {
            if let avatarURL = safeImageURL(person.personProfile.personAvatar) {
                Button {
                    openAvatar(PostImageSelection(id: "avatar-\(person.id)", url: avatarURL,
                                                  description: L10n.text("profile.photo", person.personProfile.personName)))
                } label: {
                    Avatar(url: avatarURL, size: 64)
                        .shadow(color: .black.opacity(overCover ? 0.48 : 0), radius: 4, y: 2)
                        .overlay {
                            if overCover {
                                Circle()
                                    .stroke(.white.opacity(0.42), lineWidth: 4)
                                    .blur(radius: 3)
                                    .allowsHitTesting(false)
                                Circle()
                                    .stroke(.white.opacity(0.55), lineWidth: 1)
                                    .allowsHitTesting(false)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text("profile.openPhoto", person.personProfile.personName))
                .accessibilityHint(L10n.text("profile.photoHint"))
            } else {
                Avatar(url: nil, size: 64)
            }
            VStack(alignment: .leading, spacing: 4) {
                CustomEmojiText(person.personProfile.personName, emojis: person.personAttributes.personCustomEmojis,
                                textStyle: .title2, weight: .bold)
                    .accessibilityAddTraits(.isHeader)
                Text(person.handle).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                accountType.font(.footnote).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)
        }
    }

    @ViewBuilder
    private var accountType: some View {
        switch person.personType {
        case "application": Label(L10n.text("account.application"), systemImage: "app.badge")
        case "feed": Label(L10n.text("account.feed"), systemImage: "dot.radiowaves.left.and.right")
        case "group": Label(L10n.text("account.community"), systemImage: "person.3")
        default: EmptyView()
        }
    }
}

struct CountRow: View {
    let title: String
    let count: Int?
    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(count.map { String($0) } ?? L10n.text("status.unavailable")).foregroundStyle(.secondary)
        }
    }
}

func safeImageURL(_ url: URL?) -> URL? {
    guard let url, ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.user == nil, url.password == nil else { return nil }
    return url
}

struct Avatar: View {
    let url: URL?
    var size: CGFloat = 44
    var body: some View {
        AsyncImage(url: safeImageURL(url)) { image in image.resizable().allowedDynamicRange(.constrainedHigh).scaledToFill() } placeholder: {
            Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
        }
        .frame(width: size, height: size).clipShape(Circle()).accessibilityHidden(true)
    }
}

// Keep a single toolbar action on macOS, including versions that add a native button.
struct BackNavigation: ViewModifier {
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button(L10n.text("action.back"), systemImage: "chevron.left") { dismiss() }
                        .keyboardShortcut("[", modifiers: .command)
                }
            }
        #else
        content
        #endif
    }
}
