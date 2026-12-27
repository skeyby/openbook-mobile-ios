import SwiftUI
import OpenBookCore

enum FeedLayout {
    #if os(macOS)
    private static let macColumnWidth: CGFloat = 680
    static let windowMaxWidth = macColumnWidth + 80
    #endif

    static var columnWidth: CGFloat? {
        #if os(macOS)
        macColumnWidth
        #else
        nil
        #endif
    }
}

/// One List owns scrolling; profile presentation and feed rows are never nested lists.
struct PostListView<Header: View, RefreshControl: View>: View {
    @EnvironmentObject private var store: AppStore
    @State private var feed: PostFeed
    @State private var blockRevision: Int?
    let title: String?
    let isRefreshingHeader: Bool
    let columnWidth: CGFloat?
    let canFollowMissingHashtag: Bool
    let refreshHeader: (() async -> Bool)?
    let header: Header
    private let refreshControl: (PostRefreshButton) -> RefreshControl

    init(source: PostSource, api: APIClient, title: String?, isRefreshingHeader: Bool = false, columnWidth: CGFloat? = nil,
         canFollowMissingHashtag: Bool = false, refreshHeader: (() async -> Bool)? = nil,
         @ViewBuilder refreshControl: @escaping (PostRefreshButton) -> RefreshControl = { (button: PostRefreshButton) -> PostRefreshButton in button },
         @ViewBuilder header: () -> Header) {
        _feed = State(initialValue: PostFeed(source: source, api: api))
        self.title = title; self.isRefreshingHeader = isRefreshingHeader
        self.columnWidth = columnWidth
        self.canFollowMissingHashtag = canFollowMissingHashtag
        self.refreshHeader = refreshHeader; self.header = header()
        self.refreshControl = refreshControl
    }

    var body: some View {
        List {
            header
            Section {
                ForEach(visiblePosts) { post in
                    PostRow(post: post)
                }
            } header: {
                if let title { Text(title) }
            } footer: {
                if case .person = feed.source {
                    Text(L10n.text("posts.remoteHint"))
                }
            }
            if feed.hashtagNotFound && canFollowMissingHashtag {
                Text(L10n.text("tags.feedUnavailable"))
                    .foregroundStyle(.secondary)
            } else if let message = feed.errorMessage {
                VStack(alignment: .leading, spacing: 12) {
                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    if !feed.needsRestart {
                        Button(L10n.text("action.retry")) {
                            Task {
                                if case .feed = feed.source, !feed.timeline.hasLoaded { await refresh() }
                                else { await load(reset: !feed.timeline.hasLoaded) }
                            }
                        }
                    }
                    if feed.timeline.hasLoaded {
                        Button(L10n.text("action.restart")) { Task { await refresh() } }
                            .disabled(feed.isLoading || isRefreshingHeader)
                    }
                }.padding(.vertical, 8)
            } else if feed.timeline.hasLoaded && visiblePosts.isEmpty && !feed.timeline.hasNext {
                Text(L10n.text("posts.empty")).foregroundStyle(.secondary)
            }
            if feed.timeline.hasNext && feed.errorMessage == nil {
                ProgressView(L10n.text("posts.more")).frame(maxWidth: .infinity)
                    .task(id: feed.timeline.nextPage) { await load(reset: false) }
            } else if feed.isLoading {
                HStack { Spacer(); ProgressView(L10n.text("posts.loading")); Spacer() }
            } else if feed.timeline.hasLoaded && !visiblePosts.isEmpty && feed.errorMessage == nil {
                Text(L10n.text("posts.end")).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: columnWidth)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.018).background(.background))
        .toolbar {
            ToolbarItem {
                refreshControl(PostRefreshButton(isDisabled: feed.isLoading || isRefreshingHeader, refresh: refresh))
            }
        }
        .task(id: store.blocks.revision) {
            if let blockRevision, blockRevision != store.blocks.revision {
                feed = PostFeed(source: feed.source, api: store.api)
            }
            blockRevision = store.blocks.revision
            if !feed.timeline.hasLoaded { await load(reset: true) }
        }
        .refreshable { await refresh() }
    }

    private var collectionID: String? {
        if case .collection(let id) = feed.source { return id }
        return nil
    }

    private var visiblePosts: [Post] {
        feed.timeline.posts.compactMap { post in
            guard !store.blocks.restricted(post.postAuthor.id) else { return nil }
            if let boost = post.postAnnounce, store.blocks.restricted(boost.announceAuthor.id) { return nil }
            if let collectionID, store.collectionMembership.wasRemoved(postID: post.id, from: collectionID) { return nil }
            return store.management.current(post)
        }
    }

    private func refresh() async {
        guard !feed.isLoading, !isRefreshingHeader else { return }
        if let refreshHeader, (await refreshHeader()) == false { return }
        guard !Task.isCancelled else { return }
        await load(reset: true)
    }
    private func load(reset: Bool) async {
        let currentFeed = feed
        let reactionRevision = store.likes.revision
        let announceRevision = store.announces.revision
        let managementRevision = store.management.revision
        let commentRevision = store.comments.revision
        let membershipRevision = store.collectionMembership.revision
        if let page = await currentFeed.load(reset: reset, credentials: { try await store.authorizedCredentials() }), currentFeed === feed {
            store.likes.ingest(page.posts, ifRevision: reactionRevision)
            store.announces.ingest(page.posts, ifRevision: announceRevision)
            store.management.ingest(page.posts, ifRevision: managementRevision)
            store.comments.ingestPosts(page.posts, ifRevision: commentRevision)
            store.collectionMembership.ingest(page.posts, collectionID: collectionID, ifRevision: membershipRevision)
        }
    }
}

struct PostRefreshButton: View {
    let isDisabled: Bool
    let refresh: @MainActor () async -> Void

    var body: some View {
        Button(L10n.text("action.refresh"), systemImage: "arrow.clockwise") { Task { await refresh() } }
            .disabled(isDisabled)
    }
}
