import SwiftUI
import OpenBookCore

struct PrivateShareMenu: View {
    let share: MessageShare
    @State private var presenting = false

    var body: some View {
        Menu {
            Button(L10n.text("share.private"), systemImage: "envelope") { presenting = true }
        } label: {
            Label(L10n.text("action.share"), systemImage: "square.and.arrow.up")
        }
        .sheet(isPresented: $presenting) { PrivateShareSheet(share: share) }
    }
}

struct PrivateShareSheet: View {
    let share: MessageShare
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var contact: MessageContact?
    @State private var text = ""
    @State private var sending = false
    @State private var delivered = false
    @State private var problem: String?
    @State private var unconfirmed = Set<UUID>()
    @State private var confirmRetry = false
    @State private var discard = false
    @State private var revision: Int?

    var body: some View {
        NavigationStack {
            Group {
                if let contact {
                    compose(contact)
                        .task(id: contact.id) {
                            await store.blocks.refresh(id: contact.id.uuidString) { try await store.authorizedCredentials() }
                        }
                } else if store.conversations.messagingUnavailable {
                    ContentUnavailableView(L10n.text("messages.unavailable"), systemImage: "envelope")
                } else if store.currentPersonID != nil && store.conversations.hasLoaded {
                    MessageSearchView(select: { contact = $0 })
                } else if let error = store.identityError ?? store.conversations.errorMessage {
                    VStack {
                        Text(error)
                        Button(L10n.text("action.retry")) { Task { await load() } }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(L10n.text("share.private"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text("action.cancel")) {
                        if text.isEmpty { dismiss() } else { discard = true }
                    }
                    .disabled(sending)
                    .confirmationDialog(L10n.text("draft.discardPrompt"), isPresented: $discard) {
                        Button(L10n.text("draft.discard"), role: .destructive) { dismiss() }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, idealWidth: 480, minHeight: 420, idealHeight: 500)
        #endif
        .interactiveDismissDisabled(sending || !text.isEmpty)
        .task {
            if revision == nil { revision = store.sessionRevision }
            await load()
        }
    }

    private func compose(_ recipient: MessageContact) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    recipient.label
                    Button(L10n.text("action.change")) {
                        contact = nil
                        problem = nil
                    }
                }
                PrivateSharePreview(share: share, interactive: false).id(share)
                Text(L10n.text("share.hint"))
                    .font(.footnote).foregroundStyle(.secondary)
                TextField(L10n.text("share.message"), text: $text, axis: .vertical)
                    .lineLimit(3...8)
                    .textFieldStyle(.roundedBorder)
                if text.unicodeScalars.count > 5000 {
                    Text(L10n.text("messages.max")).foregroundStyle(.red)
                }
                if let problem { Text(problem).font(.footnote) }
                Button {
                    if unconfirmed.contains(recipient.id) { confirmRetry = true }
                    else { Task { await send(recipient) } }
                } label: {
                    if sending { ProgressView() }
                    else { Label(L10n.text("action.send"), systemImage: "paperplane.fill").frame(maxWidth: .infinity) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(text.unicodeScalars.count > 5000 || !store.blocks.canInteract(recipient.id.uuidString))
                .confirmationDialog(L10n.text("messages.uncertain"), isPresented: $confirmRetry) {
                    Button(L10n.text("action.resend")) { Task { await send(recipient) } }
                }
                if !store.blocks.canInteract(recipient.id.uuidString) {
                    Text(L10n.text("block.unavailable")).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .disabled(sending || delivered)
            .padding()
        }
    }

    private func load() async {
        guard revision == store.sessionRevision else { return }
        if store.currentPersonID == nil { await store.loadCurrentPerson() }
        guard revision == store.sessionRevision, store.currentPersonID != nil,
              !store.conversations.hasLoaded, !store.conversations.messagingUnavailable else { return }
        await store.conversations.load(reset: true) { _ in
            let auth = try await store.authorizedCredentials()
            guard revision == store.sessionRevision else { throw CancellationError() }
            return try await store.api.conversations(next: nil, credentials: auth)
        }
    }

    private func send(_ recipient: MessageContact) async {
        guard !sending, !delivered, revision == store.sessionRevision, contact == recipient else { return }
        if case .post(let id) = share, store.management.deleted.contains(id.uuidString.lowercased()) {
            problem = L10n.text("post.removed")
            return
        }
        let known = store.knownConversation(with: recipient.id)
        let destination = known.map(MessageRecipient.conversation) ?? .person(recipient.id)
        if let known, store.conversations.items.contains(where: { $0.conversationId == known && !$0.canSend }) {
            problem = L10n.text("messages.disabled")
            return
        }
        let draft = store.messageDraft(for: destination)
        guard !draft.sending else {
            problem = L10n.text("messages.busy")
            return
        }
        sending = true
        draft.sending = true
        defer {
            sending = false
            draft.sending = false
        }
        do {
            let auth = try await store.authorizedCredentials()
            guard revision == store.sessionRevision else { return }
            guard store.blocks.canInteract(recipient.id.uuidString) else { return }
            let sent = try await store.api.sendMessage(text, to: destination, share: share, credentials: auth)
            guard revision == store.sessionRevision else { return }
            delivered = true
            if let sent { store.rememberConversation(sent.messageConversationId, with: recipient.id) }
            dismiss()
        } catch {
            guard revision == store.sessionRevision else { return }
            if (error as? MessageSendError) == .uncertain { unconfirmed.insert(recipient.id) }
            problem = error.localizedDescription
        }
    }
}

struct PrivateSharePreview: View {
    let share: MessageShare
    let interactive: Bool
    @EnvironmentObject private var store: AppStore
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var preview: Preview?

    private enum Preview {
        case post(SharedPostPreview)
        case profile(Person, AttributedString)
        case unavailable
    }

    private var destination: AppRoute? {
        switch share {
        case .post(let id): store.management.deleted.contains(id.uuidString.lowercased()) ? nil : .post(id.uuidString.lowercased())
        case .person(let id): .person(id.uuidString.lowercased())
        case .hashtag(let tag): .hashtag(tag)
        case .event, .unavailable: nil
        }
    }

    private var richPreview: Bool {
        switch share {
        case .post, .person: true
        default: false
        }
    }

    private var icon: String {
        switch share {
        case .post: "doc.text"
        case .person: "person.crop.circle"
        case .hashtag: "number"
        case .event: "calendar"
        case .unavailable: "questionmark.circle"
        }
    }

    var body: some View {
        Group {
            if interactive, let destination {
                Button { navigation.path.append(destination) } label: { card }
                    .buttonStyle(.plain)
            } else { card }
        }
        .task(id: share) { await loadSummary() }
        .onChange(of: store.management.revision) {
            guard case .post(let id) = share else { return }
            let key = id.uuidString.lowercased()
            if store.management.deleted.contains(key) {
                preview = .unavailable
            } else if let post = store.management.updates[key] {
                preview = .post(SharedPostPreview(post))
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 9) {
            switch preview {
            case .post(let post):
                identity(post.author.personName, post.author.handle, post.author.personAvatar)
                let date = post.published.map { PostTimestamp.text(for: $0, now: Date()) }
                let language = post.language.flatMap { Locale.current.localizedString(forLanguageCode: $0) }
                let details = [date, language].compactMap { $0 }.joined(separator: " · ")
                if !details.isEmpty { Text(details).font(.caption).foregroundStyle(.secondary) }
                PostPreviewBody(content: post.body)
            case .profile(let person, let bio):
                let profile = person.personProfile
                if let cover = safeImageURL(profile.personCoverImage) {
                    PreviewPhoto(url: cover, ratio: 3.8, description: L10n.text("profile.cover"))
                }
                identity(profile.personName, person.handle, profile.personAvatar, emojis: person.personAttributes.personCustomEmojis)
                Group {
                    switch person.personType {
                    case "application": Label(L10n.text("account.application"), systemImage: "app.badge")
                    case "group": Label(L10n.text("account.community"), systemImage: "person.3")
                    case "feed": Label(L10n.text("account.feed"), systemImage: "dot.radiowaves.left.and.right")
                    default: EmptyView()
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                if !bio.characters.isEmpty {
                    CustomEmojiText(bio, emojis: person.personAttributes.personCustomEmojis, textStyle: .subheadline)
                        .lineLimit(3)
                }
            case .unavailable, nil:
                HStack {
                    Label(share.title, systemImage: icon).font(.subheadline.weight(.semibold))
                    if richPreview && preview == nil { ProgressView().controlSize(.small) }
                    else if interactive && destination != nil { Image(systemName: "chevron.right").font(.caption) }
                }
                if case .unavailable = preview { Text(L10n.text("preview.unavailable")).font(.caption) }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(11)
        .frame(maxWidth: richPreview ? 360 : nil, alignment: .leading)
        .foregroundStyle(Color.primary, Color.secondary)
        .background(scheme == .dark ? Color(white: 0.145) : Color(white: 0.98), in: RoundedRectangle(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.5) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(interactive && destination != nil ? L10n.text("action.openNamed", share.title) : "")
    }

    private func identity(_ name: String, _ handle: String, _ avatar: URL?, emojis: [String: URL]? = nil) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 9))
        return layout {
            Avatar(url: avatar, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                CustomEmojiText(name, emojis: emojis, textStyle: .subheadline, weight: .semibold).lineLimit(2)
                if !handle.isEmpty { Text(handle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if interactive && !typeSize.isAccessibilitySize {
                Image(systemName: "chevron.right").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
        }
    }

    private func loadSummary() async {
        guard preview == nil, richPreview else { return }
        guard destination != nil else { preview = .unavailable; return }
        let session = store.sessionRevision
        do {
            let value: Preview
            switch share {
            case .post(let id):
                let post = try await store.api.post(id: id.uuidString.lowercased(), credentials: store.authorizedCredentials())
                if let current = store.management.current(post) {
                    value = .post(SharedPostPreview(current))
                } else {
                    value = .unavailable
                }
            case .person(let id):
                let person = try await store.api.person(id: id.uuidString.lowercased(), credentials: store.authorizedCredentials())
                value = .profile(person, SharedPostPreview.excerpt(person.personProfile.personSummary ?? ""))
            default: return
            }
            guard !Task.isCancelled, session == store.sessionRevision else { return }
            preview = value
        } catch {
            guard !Task.isCancelled, session == store.sessionRevision else { return }
            preview = .unavailable
        }
    }
}

struct QuotedPostCard: View {
    let post: Post
    let interactive: Bool

    var body: some View {
        let preview = SharedPostPreview(post)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Avatar(url: preview.author.personAvatar, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(preview.author.personName).font(.subheadline.weight(.semibold)).lineLimit(2)
                    if !preview.author.isDeleted {
                        Text(preview.author.handle).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
                if interactive {
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
            }
            PostPreviewBody(content: preview.body)
        }
        .multilineTextAlignment(.leading)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct PostPreviewBody: View {
    let content: SharedPostPreview.Body

    @ViewBuilder var body: some View {
        switch content {
        case .warning(let warning):
            Label(warning, systemImage: "eye.slash").font(.subheadline).lineLimit(3)
        case let .content(title, excerpt, emojis, image, count):
            if let title, !title.isEmpty {
                CustomEmojiText(title, emojis: emojis, textStyle: .subheadline, weight: .semibold).lineLimit(2)
            }
            if !excerpt.characters.isEmpty {
                CustomEmojiText(excerpt, emojis: emojis, textStyle: .subheadline).lineLimit(4)
            }
            if let image, let url = safeImageURL(image.mediaPreviewUrl) {
                let ratio = CGFloat(image.mediaWidth ?? 4) / CGFloat(max(1, image.mediaHeight ?? 3))
                PreviewPhoto(url: url, ratio: min(2, max(1.2, ratio)), description: image.mediaAltText ?? L10n.text("post.image"))
                    .overlay(alignment: .bottomTrailing) {
                        if count > 1 {
                            Text("+\(count - 1)").font(.caption.bold()).foregroundStyle(.white)
                                .padding(6).background(.black.opacity(0.6), in: Capsule()).padding(6)
                        }
                    }
            } else if count > 0 {
                Label(L10n.count("attachments.count", count), systemImage: "paperclip").font(.caption)
            }
        }
    }
}

private struct PreviewPhoto: View {
    let url: URL
    let ratio: CGFloat
    let description: String

    var body: some View {
        Color.secondary.opacity(0.08)
            .aspectRatio(ratio, contentMode: .fit)
            .overlay {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image): image.resizable().allowedDynamicRange(.constrainedHigh).scaledToFill()
                    case .failure: Image(systemName: "photo").foregroundStyle(.secondary)
                    default: ProgressView().controlSize(.small)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(description)
    }
}
