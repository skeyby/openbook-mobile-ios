import SwiftUI
import OpenBookCore

struct CommentRow: View {
    @EnvironmentObject private var store: AppStore
    @Environment(AppNavigation.self) private var navigation
    let comment: Comment
    let reportTarget: ReportTarget?
    let parent: Comment?
    let depth: Int
    let parentUnavailable: Bool
    let canReply: Bool
    let reply: () -> Void
    let edit: () -> Void
    let delete: () -> Void
    @State private var activeImage: PostImageSelection?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if parentUnavailable || depth > 3 {
                Text(parent.map { L10n.text("comment.inReplyTo", $0.commentAuthor.personName) } ?? L10n.text("comment.parentUnavailable"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if store.blocks.restricted(comment.commentAuthor.id) && comment.commentHidden != true {
                Label(L10n.text("block.hidden"), systemImage: "eye.slash").foregroundStyle(.secondary)
            } else if comment.commentHidden == true {
                Text(comment.commentAuthor.personName).font(.headline)
                Text(comment.commentContent).foregroundStyle(.secondary)
            } else {
                visibleContent
            }
        }
        .padding(.vertical, 8)
        .padding(.leading, CGFloat(min(depth, 3)) * 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) {
            if depth > 0 {
                Rectangle().fill(.secondary.opacity(0.3))
                    .frame(width: 2)
                    .padding(.vertical, 8)
                    .padding(.leading, CGFloat(min(depth, 3) - 1) * 14)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
        .imageViewer(selection: $activeImage)
    }

    @ViewBuilder private var visibleContent: some View {
        HStack(alignment: .top) {
            Button { navigation.path.append(.person(comment.commentAuthor.personId)) } label: {
                HStack(alignment: .top, spacing: 12) {
                    Avatar(url: comment.commentAuthor.personAvatar)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(comment.commentAuthor.personName).font(.headline)
                        if !comment.commentAuthor.isDeleted { Text(comment.commentAuthor.handle).font(.caption).foregroundStyle(.secondary) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(comment.commentAuthor.personName)
            .accessibilityValue(comment.commentAuthor.handle)
            .accessibilityHint(comment.commentAuthor.isDeleted ? "" : L10n.text("profile.opensAuthor"))
            .disabled(comment.commentAuthor.isDeleted)
            if comment.isOwned(by: store.currentPersonID) {
                Menu {
                    Button(L10n.text("action.edit"), systemImage: "pencil", action: edit)
                    Button(L10n.text("comment.delete"), systemImage: "trash", role: .destructive, action: delete)
                } label: { Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44) }
                .accessibilityLabel(L10n.text("comment.actions"))
                .disabled(store.comments.pending.contains(comment.id.lowercased()))
            } else if let reportTarget {
                ReportMenu(target: reportTarget)
            }
        }
        HStack {
            if let date = comment.publishedDate { PostDateText(date: date) }
            if comment.commentEditedAt != nil { Text(L10n.text("post.edited")) }
            if depth > 0 {
                Text(L10n.text("comment.replyLabel")).accessibilityLabel(parent.map { L10n.text("comment.depthAuthor", $0.commentAuthor.personName, depth) } ?? L10n.text("comment.depth", depth))
            }
        }.font(.caption).foregroundStyle(.secondary)
        MarkdownPostView(comment.commentContent, baseURL: comment.commentUri, emojis: comment.commentCustomEmojis)
        PostAttachmentsView(attachments: comment.commentAttachments ?? [], selection: $activeImage)
        HStack(spacing: 20) {
            Label("\(comment.commentCounters.commentLikesCount)", systemImage: comment.commentMyInteractions.commentLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                .accessibilityLabel(comment.commentMyInteractions.commentLiked ? L10n.count("comment.likesIncludingYours", comment.commentCounters.commentLikesCount) : L10n.count("comment.likes", comment.commentCounters.commentLikesCount))
            Label("\(comment.commentCounters.commentRepliesCount)", systemImage: "bubble")
                .accessibilityLabel(L10n.count("comment.replies", comment.commentCounters.commentRepliesCount))
            Spacer(minLength: 0)
            Button(L10n.text("comment.reply"), systemImage: "arrowshape.turn.up.left", action: reply)
                .buttonStyle(.borderless)
                .disabled(!canReply || store.comments.pending.contains(comment.id.lowercased()))
        }.font(.caption).foregroundStyle(.secondary)
    }
}

struct CommentEditorView: View {
    @EnvironmentObject private var store: AppStore
    @Bindable var editor: CommentEditor
    let allowsSaving: Bool
    let saved: () -> Void
    let close: () -> Void
    let checkComments: () -> Void
    @State private var confirmDiscard = false
    @State private var confirmRetry = false
    @State private var confirmReload = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if case .create(let parentID, let name) = editor.mode {
                        Text(parentID == nil ? L10n.text("comment.add") : name.map { L10n.text("comment.replyTo", $0) } ?? L10n.text("comment.replyGeneric")).font(.headline)
                        Text(L10n.text("comment.visibility")).font(.footnote).foregroundStyle(.secondary)
                    }
                    if !allowsSaving {
                        Text(L10n.text("comment.unsupported"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if editor.isLoading { ProgressView(L10n.text("comment.loading")) }
                    if !editor.isEditing || editor.original != nil {
                        TextEditor(text: $editor.content)
                            .frame(height: 240).padding(8)
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.secondary.opacity(0.25)))
                            .accessibilityLabel(L10n.text("comment.body"))
                            .disabled(editor.isSaving || editor.isLoading)
                        Text(L10n.text("comment.hint"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let message = editor.errorMessage { Text(message).foregroundStyle(.red).textSelection(.enabled) }
                    if editor.uncertain {
                        Button(L10n.text("comment.check"), action: checkComments)
                        Button(L10n.text("action.resend")) { confirmRetry = true }.disabled(!allowsSaving)
                    }
                    if editor.requiresReload {
                        Button(L10n.text("comment.reload")) {
                            if editor.hasDraft { confirmReload = true }
                            else { Task { await load() } }
                        }.disabled(editor.isLoading || editor.isSaving)
                    }
                    if editor.isSaving { ProgressView(editor.isEditing ? L10n.text("status.saving") : L10n.text("status.publishing")) }
                }.padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(editor.isEditing ? L10n.text("comment.edit") : L10n.text("comment.new"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text("action.cancel")) {
                        if editor.hasDraft { confirmDiscard = true } else { close() }
                    }.disabled(editor.isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editor.isEditing ? L10n.text("action.save") : L10n.text("composer.publish")) { save() }
                        .disabled(!allowsSaving || !editor.canSave)
                }
            }
            .confirmationDialog(L10n.text("draft.discardPrompt"), isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button(L10n.text("draft.discard"), role: .destructive, action: close)
            }
            .confirmationDialog(L10n.text("comment.resend"), isPresented: $confirmRetry, titleVisibility: .visible) {
                Button(L10n.text("composer.republish")) { editor.allowAnotherAttempt(); save() }
            } message: { Text(L10n.text("comment.duplicate")) }
            .confirmationDialog(L10n.text("dialog.reloadDiscard"), isPresented: $confirmReload, titleVisibility: .visible) {
                Button(L10n.text("action.reloadDiscard"), role: .destructive) { Task { await load() } }
            }
        }
        .interactiveDismissDisabled(editor.hasDraft || editor.isSaving)
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 480)
        #endif
        .task { if editor.original == nil && editor.errorMessage == nil { await load() } }
    }

    private func load() async { await editor.load { try await store.authorizedCredentials() } }
    private func save() {
        guard allowsSaving else { return }
        Task { if await editor.save(using: store.comments, credentials: { try await store.authorizedCredentials() }) { saved() } }
    }
}
