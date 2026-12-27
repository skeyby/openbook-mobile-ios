import SwiftUI
import OpenBookCore

struct PostDetailView: View {
    @EnvironmentObject private var store: AppStore
    @State private var detail: PostDetail
    @State private var comments: CommentFeed
    @State private var editor: CommentEditor?
    @State private var showEditor = false
    @State private var pendingMode: CommentEditor.Mode?
    @State private var confirmSwitch = false
    @State private var deleting: Comment?
    @State private var deletionError: String?
    @State private var deletionBlocked = false
    @State private var revealedComments: WarningVersion?
    @State private var notice: String?
    @State private var blockRevision: Int?
    @State private var focusedComment: Comment?
    @State private var focusMessage: String?
    @State private var isLoadingFocus = false
    private let focusCommentID: String?

    init(postID: String, focusCommentID: String? = nil, api: APIClient) {
        self.focusCommentID = focusCommentID
        _detail = State(initialValue: PostDetail(postID: postID, api: api))
        _comments = State(initialValue: CommentFeed(postID: postID, api: api))
    }
    private var currentPost: Post? { detail.post.flatMap { store.management.current($0) } }
    private var commentsAllowed: Bool {
        guard let post = currentPost, !store.blocks.restricted(post.postAuthor.id) else { return false }
        return !post.postCW || revealedComments == WarningVersion(post)
    }
    private var visibleComments: [Comment] { comments.comments.compactMap { store.comments.current($0) } }
    private var threadRows: [CommentThread.Row] { CommentThread.rows(in: visibleComments) }

    var body: some View {
        Group {
            if let post = detail.post {
                if store.blocks.restricted(post.postAuthor.id) {
                    BlockNotice(id: post.postAuthor.id, name: post.postAuthor.personName).padding()
                } else if let current = store.management.current(post) {
                    ScrollViewReader { scroll in
                        List {
                            Section {
                                PostRow(post: current, opensDetails: false)
                            }
                            Section {
                                if commentsAllowed { commentContent }
                                else {
                                    Button(L10n.text("comments.show")) { revealedComments = WarningVersion(current) }
                                    Text(L10n.text("comments.warning")).font(.footnote).foregroundStyle(.secondary)
                                }
                            } header: {
                                commentHeader
                            } footer: {
                                if commentsAllowed && comments.hasLoaded {
                                    Text(L10n.text("comments.remoteHint")).font(.caption)
                                }
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                        .background(Color.primary.opacity(0.018).background(.background))
                        #if os(iOS)
                        .listSectionSpacing(8)
                        #endif
                        .refreshable { await load() }
                        .task(id: focusedComment?.id) {
                            if let id = focusedComment?.id, commentsAllowed {
                                await Task.yield()
                                if !Task.isCancelled { scroll.scrollTo("notification-comment-\(id.lowercased())", anchor: .top) }
                            }
                        }
                    }
                } else {
                    ContentUnavailableView(L10n.text("post.deleted"), systemImage: "trash", description: Text(L10n.text("post.deletedHint")))
                }
            } else if detail.isLoading {
                ProgressView(L10n.text("post.loading"))
            } else {
                ContentUnavailableView {
                    Label(L10n.text("post.unavailable"), systemImage: "text.bubble")
                } description: { Text(detail.errorMessage ?? L10n.text("post.loadFailed")) } actions: {
                    Button(L10n.text("action.retry")) { Task { await load() } }
                }
            }
        }
        .navigationTitle(L10n.text("post.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .modifier(BackNavigation())
        .toolbar {
            Button(L10n.text("post.refresh"), systemImage: "arrow.clockwise") { Task { await load() } }
                .disabled(detail.isLoading || comments.isLoading || store.management.deleted.contains(detail.postID))
        }
        .task(id: store.blocks.revision) {
            let changed = blockRevision != nil && blockRevision != store.blocks.revision
            blockRevision = store.blocks.revision
            if changed { focusedComment = nil }
            if detail.post == nil || changed { await load() }
        }
        .task(id: commentsAllowed) {
            guard commentsAllowed else { return }
            if !comments.hasLoaded { await loadComments(reset: true) }
            await loadFocusedComment()
        }
        .sheet(isPresented: $showEditor) {
            if let editor {
                CommentEditorView(editor: editor, allowsSaving: comments.canWrite, saved: {
                    notice = editor.isEditing ? L10n.text("comment.edited") : L10n.text("comment.published")
                    showEditor = false; self.editor = nil
                    requestCommentRefresh()
                    Task { await store.comments.refreshCount(postID: detail.postID) { try await store.authorizedCredentials() } }
                }, close: {
                    showEditor = false; self.editor = nil
                }, checkComments: {
                    showEditor = false
                    notice = L10n.text("comment.verify")
                    Task { await load() }
                })
            }
        }
        .confirmationDialog(L10n.text("draft.existing"), isPresented: $confirmSwitch, titleVisibility: .visible) {
            Button(L10n.text("draft.discardContinue"), role: .destructive) {
                if let pendingMode { openEditor(pendingMode) }
                pendingMode = nil
            }
            Button(L10n.text("draft.resume")) { pendingMode = nil; showEditor = true }
            Button(L10n.text("action.cancel"), role: .cancel) { pendingMode = nil }
        }
        .confirmationDialog(L10n.text("comment.deletePrompt"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            if let deleting {
                Button(L10n.text("comment.delete"), role: .destructive) { Task { await delete(deleting) } }
            }
        } message: { Text(L10n.text("comment.deleteHint")) }
    }

    private var commentHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L10n.text("comments.title")).font(.headline).foregroundStyle(.primary)
                Spacer(minLength: 8)
                if commentsAllowed && comments.canWrite {
                    Button(L10n.text("comment.action"), systemImage: "square.and.pencil") {
                        requestEditor(.create(parentID: nil, parentName: nil))
                    }
                    .font(.subheadline).buttonStyle(.borderless)
                    .frame(minHeight: 44)
                    .accessibilityLabel(L10n.text("comment.write"))
                    .disabled(currentPost?.postVisibility == "direct")
                }
            }
            if commentsAllowed && comments.canWrite {
                if editor != nil {
                    Button(L10n.text("draft.resume")) { showEditor = true }
                        .font(.subheadline).buttonStyle(.borderless)
                }
                if let notice { Text(notice).font(.caption).foregroundStyle(.secondary) }
                if currentPost?.postVisibility == "direct" {
                    Text(L10n.text("comment.direct")).font(.caption)
                }
            }
        }
        .textCase(nil)
        .padding(.vertical, 2)
    }

    @ViewBuilder private var commentContent: some View {
        let targetComment = focusedComment.flatMap { store.comments.current($0) }
        let rows = threadRows
        let targetID = targetComment?.id.lowercased()
        if let targetComment, !rows.contains(where: { $0.id == targetID }) {
            focusLabel(for: targetComment)
            commentRow(targetComment, depth: targetComment.commentParentId == nil ? 0 : 1,
                       parentUnavailable: targetComment.commentParentId != nil && parentComment(of: targetComment) == nil)
        } else if let focusMessage {
            Text(focusMessage).font(.footnote).foregroundStyle(.secondary)
        }
        if let message = comments.unavailableMessage {
            VStack(alignment: .leading, spacing: 8) {
                Label(message, systemImage: "bubble.left").foregroundStyle(.secondary)
                Button(L10n.text("action.recheck")) { Task { await loadComments(reset: true) } }
                    .disabled(comments.isLoading)
            }.padding(.vertical, 8)
        }
        ForEach(rows) { row in
            if row.id == targetID { focusLabel(for: row.comment) }
            commentRow(row.comment, depth: row.depth, parentUnavailable: row.parentUnavailable)
        }
        if let deletionError {
            Text(deletionError).font(.footnote).foregroundStyle(.red)
            Button(L10n.text("comments.reload")) { Task { await loadComments(reset: true) } }
        }
        if let message = comments.errorMessage {
            Text(message).foregroundStyle(.red)
            Button(comments.needsRestart || !comments.hasLoaded ? L10n.text("action.restart") : L10n.text("action.retry")) {
                Task { await loadComments(reset: comments.needsRestart || !comments.hasLoaded, retry: true) }
            }
            if comments.hasLoaded && !comments.needsRestart {
                Button(L10n.text("action.restart")) { Task { await loadComments(reset: true) } }
            }
        } else if comments.hasLoaded && visibleComments.isEmpty && targetComment == nil && !comments.hasNext {
            Text(L10n.text("comments.empty")).foregroundStyle(.secondary)
        }
        if comments.hasNext && comments.errorMessage == nil {
            ProgressView(L10n.text("comments.more")).frame(maxWidth: .infinity)
                .task(id: comments.nextPage) { await loadComments(reset: false) }
        } else if comments.isLoading { ProgressView(L10n.text("comments.loading")) }
    }

    private func focusLabel(for comment: Comment) -> some View {
        Label(L10n.text("notifications.comment"), systemImage: "bell")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.tint)
            .id("notification-comment-\(comment.id.lowercased())")
    }

    private func parentComment(of comment: Comment) -> Comment? {
        guard let id = comment.commentParentId?.lowercased() else { return nil }
        return visibleComments.first { $0.id.lowercased() == id }
    }

    private func commentRow(_ comment: Comment, depth: Int, parentUnavailable: Bool) -> some View {
        CommentRow(comment: comment,
                   reportTarget: currentPost.flatMap { ReportTarget(post: $0, comment: comment, viewerID: store.currentPersonID) },
                   parent: parentComment(of: comment),
                   depth: depth, parentUnavailable: parentUnavailable,
                   canReply: comments.canWrite && currentPost?.postVisibility != "direct",
                   reply: { requestEditor(.create(parentID: comment.id, parentName: comment.commentAuthor.personName)) },
                   edit: { requestEditor(.edit(commentID: comment.id)) },
                   delete: { deleting = comment })
            .disabled(deletionBlocked)
    }

    private func requestEditor(_ mode: CommentEditor.Mode) {
        guard comments.canWrite else { return }
        if editor?.hasDraft == true {
            pendingMode = mode; confirmSwitch = true
        } else { openEditor(mode) }
    }
    private func openEditor(_ mode: CommentEditor.Mode) {
        guard comments.canWrite else { return }
        editor = CommentEditor(postID: detail.postID, mode: mode, currentPersonID: store.currentPersonID, api: store.api)
        showEditor = true
    }
    private func requestCommentRefresh() {
        Task { await loadComments(reset: true) }
    }
    private func delete(_ comment: Comment) async {
        deleting = nil
        do {
            try await store.comments.delete(comment, currentPersonID: store.currentPersonID) { try await store.authorizedCredentials() }
            notice = L10n.text("comment.deleted")
            requestCommentRefresh()
            await store.comments.refreshCount(postID: detail.postID) { try await store.authorizedCredentials() }
        } catch {
            deletionBlocked = true
            deletionError = L10n.text("comment.deleteUncertain", error.localizedDescription)
        }
    }
    private func loadComments(reset: Bool, retry: Bool = false) async {
        guard commentsAllowed else { return }
        let revision = store.comments.revision
        if let page = await comments.load(reset: reset, retry: retry, credentials: { try await store.authorizedCredentials() }) {
            store.comments.ingest(page, ifRevision: revision)
            if reset { deletionError = nil; deletionBlocked = false }
        }
    }
    private func load() async {
        guard !comments.isLoading else { return }
        let refreshFocus = commentsAllowed
        let reactionRevision = store.likes.revision
        let announceRevision = store.announces.revision
        let managementRevision = store.management.revision
        let commentRevision = store.comments.revision
        let membershipRevision = store.collectionMembership.revision
        if let fresh = await detail.load(credentials: { try await store.authorizedCredentials() }) {
            store.likes.ingest([fresh], ifRevision: reactionRevision)
            store.announces.ingest([fresh], ifRevision: announceRevision)
            store.management.ingest([fresh], ifRevision: managementRevision)
            store.comments.ingestPosts([fresh], ifRevision: commentRevision)
            store.collectionMembership.ingest([fresh], ifRevision: membershipRevision)
            if refreshFocus {
                await loadComments(reset: true)
                await loadFocusedComment()
            }
        }
    }

    private func loadFocusedComment() async {
        guard let focusCommentID, commentsAllowed, !isLoadingFocus else { return }
        if let comment = visibleComments.first(where: { $0.id.lowercased() == focusCommentID }) {
            focusedComment = comment
            focusMessage = nil
            return
        }
        isLoadingFocus = true
        let session = store.sessionRevision
        let revision = store.comments.revision
        defer { isLoadingFocus = false }
        do {
            let auth = try await store.authorizedCredentials()
            try Task.checkCancellation()
            guard session == store.sessionRevision, commentsAllowed else { return }
            let comment = try await store.api.comment(postID: detail.postID, id: focusCommentID, credentials: auth)
            try Task.checkCancellation()
            guard session == store.sessionRevision, commentsAllowed else { return }
            store.comments.ingest([comment], ifRevision: revision)
            focusedComment = comment
            focusMessage = nil
        } catch {
            guard session == store.sessionRevision, !Task.isCancelled else { return }
            if case OpenBookError.http(let status, _) = error, [401, 403, 404].contains(status) { focusedComment = nil }
            focusMessage = L10n.text("notifications.commentUnavailable", error.localizedDescription)
        }
    }
}
