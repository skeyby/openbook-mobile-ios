import SwiftUI
import OpenBookCore

struct HashtagDetailView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let tag: PostHashtag
    @State private var feedRevision = UUID()

    var body: some View {
        PostListView(source: .hashtag(tag), api: store.api, title: nil,
                     columnWidth: FeedLayout.columnWidth,
                     canFollowMissingHashtag: store.hashtagFollows.states[tag] != nil,
                     refreshHeader: {
                         await store.hashtagFollows.load(tag, includeDetail: true) { try await store.authorizedCredentials() }
                         return true
                     }) {
            VStack(alignment: .leading, spacing: 8) {
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Text(tag.title)
                        .font(.title2.bold())
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HashtagFollowButton(tag: tag) { feedRevision = UUID() }
                }
                HashtagFollowError(tag: tag)
            }
            .padding(.vertical, 8)
            .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
            .listRowSeparator(.hidden)
        }
        .id(feedRevision)
        .navigationTitle("Hashtag")
        .toolbar {
            if !store.conversations.messagingUnavailable {
                ToolbarItem { PrivateShareMenu(share: .hashtag(tag)) }
            }
        }
        .modifier(BackNavigation())
        .task {
            await store.hashtagFollows.load(tag, includeDetail: true) { try await store.authorizedCredentials() }
        }
    }
}

struct HashtagsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var source: Source = .followed

    private enum Source: String, CaseIterable, Identifiable {
        case followed, trending
        var id: Self { self }
        var title: String { self == .followed ? "Seguiti" : "Tendenze" }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Elenco hashtag", selection: $source) {
                ForEach(Source.allCases) { source in Text(source.title).tag(source) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            if source == .followed {
                HashtagCatalogueList(followed: true)
                    .id(store.hashtagFollows.mutationRevision)
            } else {
                HashtagCatalogueList(followed: false)
            }
        }
        .frame(maxWidth: FeedLayout.columnWidth)
        .frame(maxWidth: .infinity)
        .navigationTitle("Hashtag")
        .modifier(BackNavigation())
    }
}

private struct HashtagCatalogueList: View {
    @EnvironmentObject private var store: AppStore
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var pages = CollectionPages<Hashtag>()
    let followed: Bool

    private var visibleItems: [Hashtag] {
        guard !unavailable else { return [] }
        return pages.items.filter { item in
            !followed || store.hashtagFollows.states[item.tag] != HashtagFollowStatus.none
        }
    }

    private var unavailable: Bool {
        pages.status.map { [404, 405, 410, 501].contains($0) } ?? false
    }

    var body: some View {
        let items = visibleItems
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))
        List {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 6) {
                    layout {
                        Button {
                            navigation.path.append(.hashtag(item.tag))
                        } label: {
                            HStack {
                                HashtagRowLabel(tag: item.tag, usageCount: item.hashtagUsageCount)
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        HashtagFollowButton(tag: item.tag)
                    }
                    HashtagFollowError(tag: item.tag)
                    if item.id != items.last?.id { Divider().opacity(0.55) }
                }
                .padding(.top, 6)
                .listRowSeparator(.hidden)
            }
            if pages.hasLoaded, items.isEmpty, pages.next == nil, pages.errorMessage == nil {
                ContentUnavailableView(followed ? "Nessun hashtag seguito" : "Nessun hashtag in tendenza",
                                       systemImage: "number")
            }
            if unavailable {
                Text("Questo elenco di hashtag non è disponibile su questa istanza.")
                    .foregroundStyle(.secondary)
                Button("Riprova") { Task { await load(true) } }
            } else {
                CollectionPagingControls(pages: pages, load: load)
            }
        }
        .listStyle(.plain)
        .toolbar {
            PostRefreshButton(isDisabled: pages.isLoading) { await load(true) }
        }
        .task { if !pages.hasLoaded { await load(true) } }
        .refreshable { await load(true) }
    }

    private func load(_ reset: Bool) async {
        let session = store.sessionRevision
        let revision = store.hashtagFollows.revision
        await pages.load(reset: reset) { next in
            let auth = try await store.authorizedCredentials()
            try Task.checkCancellation()
            guard session == store.sessionRevision else { throw CancellationError() }
            let page: CollectionPage<Hashtag>
            if followed {
                page = try await store.api.followedHashtags(nextPage: next, credentials: auth)
            } else {
                page = CollectionPage(items: try await store.api.trendingHashtags(credentials: auth), next: nil)
            }
            try Task.checkCancellation()
            guard session == store.sessionRevision else { throw CancellationError() }
            store.hashtagFollows.ingest(page.items, ifRevision: revision)
            return page
        }
    }
}

struct HashtagRowLabel: View {
    let tag: PostHashtag
    var usageCount: Int? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(tag.title).font(.body.weight(.medium))
            if let usageCount {
                Text(usageCount == 1 ? "1 utilizzo" : "\(usageCount.formatted()) utilizzi")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct HashtagFollowButton: View {
    @EnvironmentObject private var store: AppStore
    let tag: PostHashtag
    var changed: () -> Void = {}

    var body: some View {
        let follows = store.hashtagFollows
        if let status = follows.states[tag] {
            Button {
                let session = store.sessionRevision
                Task {
                    guard session == store.sessionRevision else { return }
                    if await follows.toggle(tag, credentials: { try await store.authorizedCredentials() }),
                       session == store.sessionRevision {
                        changed()
                    }
                }
            } label: {
                Label(status == .accepted ? "Segui già" : "Segui",
                      systemImage: status == .accepted ? "checkmark" : "plus")
                    .font(.subheadline)
            }
            .buttonStyle(.bordered)
            #if os(iOS)
            .controlSize(.large)
            #endif
            .disabled(follows.pending.contains(tag))
            .accessibilityLabel(status == .accepted ? "Smetti di seguire \(tag.title)" : "Segui \(tag.title)")
        } else if follows.pending.contains(tag) {
            ProgressView().controlSize(.small)
                .accessibilityLabel("Verifica seguito")
        } else if !follows.unavailable.contains(tag) {
            Button("Verifica", systemImage: "arrow.clockwise") {
                let session = store.sessionRevision
                Task {
                    guard session == store.sessionRevision else { return }
                    await follows.load(tag) { try await store.authorizedCredentials() }
                    if session == store.sessionRevision, follows.states[tag] != nil {
                        changed()
                    }
                }
            }
            .buttonStyle(.bordered)
            .font(.subheadline)
            .accessibilityLabel("Verifica seguito di \(tag.title)")
        }
    }
}

private struct HashtagFollowError: View {
    @EnvironmentObject private var store: AppStore
    let tag: PostHashtag

    var body: some View {
        if let message = store.hashtagFollows.errors[tag] {
            Text(message).font(.footnote).foregroundStyle(.secondary)
        }
    }
}
