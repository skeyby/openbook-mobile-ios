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
                guard session == store.sessionRevision else { throw CancellationError() }
                let result = try await store.api.search(query: term, credentials: credentials)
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
                TextField("Profili e hashtag", text: Binding(get: { search.query }, set: search.updateQuery))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Cerca profili e hashtag")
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
                Label("Chiudi ricerca", systemImage: "xmark")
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
            ProgressView("Ricerca in corso…").padding(8)
        case .results(let result):
            let profiles = result.profiles ?? []
            let hashtags = result.hashtags ?? []
            let exact = missingExactHashtag(in: result)
            if profiles.isEmpty && hashtags.isEmpty && exact == nil {
                Text("Nessun risultato.").foregroundStyle(.secondary).padding(8)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    if !profiles.isEmpty {
                        sectionTitle("Profili")
                        ForEach(profiles) { person in
                            resultRow(person, height: rowHeight)
                            if person.id != profiles.last?.id { Divider() }
                        }
                    }
                    if !hashtags.isEmpty || exact != nil {
                        sectionTitle("Hashtag")
                        if let exact {
                            tagRow(exact, label: "Apri \(exact.title)", height: rowHeight)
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
                     ? "La ricerca degli hashtag non è disponibile su questa istanza."
                     : "La ricerca non è disponibile su questa istanza.")
                    .foregroundStyle(.secondary)
                Button("Riprova") { search.submit() }
            }
            .padding(8)
        case .failure(let message):
            VStack(alignment: .leading, spacing: 4) {
                Text(message).foregroundStyle(.secondary)
                Button("Riprova") { search.submit() }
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
                        .accessibilityLabel("Segui già")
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
    }
}

struct PersonView: View {
    enum Target: Hashable {
        case mine, id(String), mention(PostMention)
    }

    @EnvironmentObject private var store: AppStore
    let target: Target
    @State private var person: Person?
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var activeImage: PostImageSelection?
    @State private var showCollections = false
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
                PostListView(source: postSource(for: person), api: store.api, title: "Post", isRefreshingHeader: isLoading,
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
                    Section("Connessioni") {
                        if postSource(for: person) == .mine {
                            NavigationLink("Richieste di follow", value: AppRoute.followRequests)
                                .listRowInsets(profileRowInsets)
                        }
                        NavigationLink(value: AppRoute.people(person.personId, .followers)) {
                            CountRow(title: "Follower", count: person.personFollowersCount)
                        }
                        .listRowInsets(profileRowInsets)
                        NavigationLink(value: AppRoute.people(person.personId, .following)) {
                            CountRow(title: "Seguiti", count: person.personFollowingCount)
                        }
                        .listRowInsets(profileRowInsets)
                    }
                    if let destination = person.personAttributes.personMovedTo {
                        Section("Account trasferito") {
                            NavigationLink("Apri il nuovo profilo", value: AppRoute.person(destination.personId))
                                .listRowInsets(profileRowInsets)
                        }
                    }
                    if let fields = person.personProfile.personFields, !fields.isEmpty {
                        Section("Informazioni") {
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
                        Section("Collezioni") {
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
                ProgressView("Caricamento profilo…")
            } else {
                ContentUnavailableView {
                    Label("Profilo non disponibile", systemImage: "person.crop.circle.badge.questionmark")
                } description: { Text(errorMessage ?? "Impossibile caricare il profilo.") } actions: {
                    Button("Riprova") { Task { await load() } }
                }
            }
        }
        .navigationTitle(target == .mine ? "Il mio profilo" : "Profilo")
        .modifier(BackNavigation())
        .imageViewer(selection: $activeImage)
        .task(id: target) { _ = await load() }
    }

    @ViewBuilder
    private func profileActions(for person: Person) -> some View {
        if target == .mine || store.currentPersonID?.lowercased() == person.id.lowercased() {
            saveProfileButton(for: person)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 8) {
                    followControl(for: person)
                    saveProfileButton(for: person)
                }
                .fixedSize()
                VStack(alignment: .leading, spacing: 8) {
                    followControl(for: person)
                    saveProfileButton(for: person)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func saveProfileButton(for person: Person) -> some View {
        if person.personStatus == "active" {
            Button {
                showCollections = true
            } label: {
                Label("Salva profilo", systemImage: "bookmark")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.bordered)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("profile-save-button")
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
    private func followControl(for person: Person) -> some View {
        if let ownID = store.currentPersonID {
            if ownID.lowercased() != person.id.lowercased() {
                let id = person.id.lowercased()
                VStack(alignment: .leading, spacing: 8) {
                    if store.follows.pending.contains(id) {
                        ProgressView("Aggiornamento segui…")
                    }
                    if let status = store.follows.states[id]?.status {
                        Button {
                            Task {
                                if await store.follows.toggle(personID: id, currentPersonID: store.currentPersonID,
                                                              credentials: { try await store.authorizedCredentials() }) {
                                    _ = await load()
                                }
                            }
                        } label: {
                            Group {
                                switch status {
                                case .none: Label("Segui", systemImage: "person.badge.plus")
                                case .pending: Label("Richiesta inviata · Annulla", systemImage: "clock")
                                case .accepted: Label("Segui già · Non seguire più", systemImage: "person.crop.circle.badge.checkmark")
                                }
                            }
                            .labelStyle(.titleAndIcon)
                        }
                        .buttonStyle(.bordered)
                        .fixedSize(horizontal: false, vertical: true)
                        .disabled(store.follows.pending.contains(id) || isLoading)
                        .accessibilityIdentifier("profile-follow-button")
                    } else if !store.follows.pending.contains(id) {
                        Text("Stato del segui non disponibile").font(.caption).foregroundStyle(.secondary)
                        Button("Aggiorna stato segui") {
                            Task { await store.follows.load(personID: id) { try await store.authorizedCredentials() } }
                        }.disabled(isLoading)
                    }
                    if let message = store.follows.errors[id] {
                        Text(message).font(.footnote).foregroundStyle(.red)
                    }
                }
            }
        } else {
            Text("Identità dell’account non disponibile").font(.caption).foregroundStyle(.secondary)
            Button("Ricarica account") { Task { _ = await load() } }.disabled(isLoading)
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
            if target != .mine {
                await store.loadCurrentPerson()
                try Task.checkCancellation()
                guard session == store.sessionRevision else { return false }
                if let ownID = store.currentPersonID, ownID.lowercased() != result.id.lowercased() {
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

private struct ProfileHeader<Actions: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let person: Person
    let openAvatar: (PostImageSelection) -> Void
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let cover = safeImageURL(person.personProfile.personCoverImage) {
                GeometryReader { geometry in
                    AsyncImage(url: cover) { image in
                        image.resizable().scaledToFill()
                    } placeholder: { Color.indigo.opacity(0.08) }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                }
                .frame(height: 132)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 10) {
                identity
                actions()
                if person.personStatus == "inactive" || person.personAttributes.personMemorial || person.personAttributes.personFollowApproval {
                    VStack(alignment: .leading, spacing: 4) {
                        if person.personStatus == "inactive" { Label("Account inattivo", systemImage: "pause.circle") }
                        if person.personAttributes.personMemorial { Label("Account commemorativo", systemImage: "heart") }
                        if person.personAttributes.personFollowApproval { Label("Richieste di seguito soggette ad approvazione", systemImage: "lock") }
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            }
            if let summary = person.personProfile.personSummary, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Biografia").font(.headline).accessibilityAddTraits(.isHeader)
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

    private var identity: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        return layout {
            if let avatarURL = safeImageURL(person.personProfile.personAvatar) {
                Button {
                    openAvatar(PostImageSelection(id: "avatar-\(person.id)", url: avatarURL,
                                                  description: "Foto profilo di \(person.personProfile.personName)"))
                } label: {
                    Avatar(url: avatarURL, size: 64)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Apri foto profilo di \(person.personProfile.personName)")
                .accessibilityHint("Apre la foto a tutto schermo con zoom")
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
        case "application": Label("Applicazione", systemImage: "app.badge")
        case "feed": Label("Feed", systemImage: "dot.radiowaves.left.and.right")
        case "group": Label("Comunità", systemImage: "person.3")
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
            Text(count.map { String($0) } ?? "Non disponibile").foregroundStyle(.secondary)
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
        AsyncImage(url: safeImageURL(url)) { image in image.resizable().scaledToFill() } placeholder: {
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
                    Button("Indietro", systemImage: "chevron.left") { dismiss() }
                        .keyboardShortcut("[", modifiers: .command)
                }
            }
        #else
        content
        #endif
    }
}
