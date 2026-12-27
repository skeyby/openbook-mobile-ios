import SwiftUI
import OpenBookCore

struct NotificationBell: View {
    let count: Int
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Image(systemName: "bell")
                .font(.body.weight(.medium))
                .frame(minWidth: 26, minHeight: 26)
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Text(count > 99 ? "99+" : count.formatted())
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 16, minHeight: 16)
                            .background(Color(red: 0.78, green: 0.13, blue: 0.20), in: Capsule())
                            .fixedSize()
                            .offset(x: 8, y: -3)
                            .accessibilityHidden(true)
                    }
                }
        }
        .accessibilityLabel(L10n.text("notifications.title"))
        .accessibilityValue(L10n.count("notifications.unread", count))
        .accessibilityIdentifier("notifications-button")
        .help(L10n.text("notifications.title"))
    }
}

struct NotificationsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(AppNavigation.self) private var navigation
    @State private var opened = false

    private var inbox: NotificationInbox { store.notificationInbox }
    private var hasUnread: Bool {
        (inbox.unreadCount ?? 0) > 0 || inbox.pages.items.contains { !inbox.isRead($0) }
    }

    var body: some View {
        List {
            if let message = inbox.writeError {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(inbox.pages.items) { notification in
                let read = inbox.isRead(notification)
                NotificationRow(notification: notification, read: read) { destination in
                    open(notification, destination: destination)
                }
                .disabled(!read && inbox.isMarkingRead)
                .listRowInsets(EdgeInsets(top: 3, leading: 14, bottom: 3, trailing: 14))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            if inbox.pages.items.isEmpty && inbox.pages.hasLoaded && inbox.pages.errorMessage == nil {
                ContentUnavailableView(L10n.text("notifications.empty"), systemImage: "bell")
            }
            if let status = inbox.pages.status, [404, 405, 410, 501].contains(status) {
                ContentUnavailableView {
                    Label(L10n.text("notifications.unavailable"), systemImage: "bell.slash")
                } description: {
                    Text(L10n.text("notifications.unsupported"))
                } actions: {
                    Button(L10n.text("action.retry")) { Task { await load(true) } }
                }
            } else {
                CollectionPagingControls(pages: inbox.pages, load: load).disabled(inbox.isMarkingRead)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: FeedLayout.columnWidth)
        .frame(maxWidth: .infinity)
        .background(.background)
        .navigationTitle(L10n.text("notifications.title"))
        .modifier(BackNavigation())
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(L10n.text("notifications.readAll"), systemImage: "checkmark.circle", action: markAll)
                    .disabled(inbox.isMarkingRead || inbox.pages.isLoading || !hasUnread)
                    .help(L10n.text("notifications.readAll"))
            }
            ToolbarItem {
                PostRefreshButton(isDisabled: inbox.pages.isLoading || inbox.isMarkingRead) { await load(true) }
            }
        }
        .task(id: inbox.isMarkingRead) {
            if !opened && !inbox.isMarkingRead {
                await load(true)
                if !Task.isCancelled { opened = true }
            }
        }
        .refreshable { await load(true) }
    }

    private func load(_ reset: Bool) async {
        await inbox.load(reset: reset) { try await store.authorizedCredentials() }
    }

    private func open(_ notification: InboxNotification, destination: InboxNotification.Destination?) {
        if case .message(let id, let message) = destination {
            opened = false
            navigation.path.append(.conversation(id, focus: message))
            return
        }
        if !inbox.isRead(notification) {
            let session = store.sessionRevision
            Task {
                await inbox.markRead(notification) {
                    guard session == store.sessionRevision else { throw CancellationError() }
                    return try await store.authorizedCredentials()
                }
            }
        }
        switch destination {
        case .post(let postID, let commentID?): navigation.path.append(.postComment(postID: postID, commentID: commentID))
        case .post(let postID, nil): navigation.path.append(.post(postID))
        case .person(let personID): navigation.path.append(.person(personID))
        case .message, nil: break
        }
    }

    private func markAll() {
        let session = store.sessionRevision
        Task {
            await inbox.markAllRead {
                guard session == store.sessionRevision else { throw CancellationError() }
                return try await store.authorizedCredentials()
            }
        }
    }
}

struct NotificationRow: View {
    @Environment(\.colorScheme) private var colorScheme
    let notification: InboxNotification
    let read: Bool
    let open: (InboxNotification.Destination?) -> Void

    private var canOpen: Bool { notification.notificationTarget != nil || !read }
    private static let profileLink = URL(string: "openbook-notification:profile")!
    private static let detailLink = URL(string: "openbook-notification:detail")!

    private var glyph: String {
        switch notification.notificationType {
        case "like": "hand.thumbsup.fill"
        case "comment", "reply": "bubble.left.fill"
        case "share", "quote": "arrow.2.squarepath"
        case "mention": "at"
        case "newFollower", "followRequest", "followAccepted": "person.badge.plus"
        case "directMessage", "contentShared": "envelope.fill"
        case "collectionIncluded", "collectionInclusionDeclined": "bookmark.fill"
        default: "bell.fill"
        }
    }

    private var message: AttributedString {
        var text = AttributedString(notification.notificationMessage)
        if canOpen {
            text.link = Self.detailLink
            text.foregroundColor = .primary
        }
        if let name = notification.actorLabel, let range = text.range(of: name) {
            text[range].link = Self.profileLink
            text[range].foregroundColor = .accentColor
            text[range].inlinePresentationIntent = .stronglyEmphasized
        }
        return text
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14)
        HStack(alignment: .top, spacing: 12) {
            if let actor = notification.notificationActor, !actor.isDeleted {
                Button { open(.person(actor.id)) } label: {
                    Avatar(url: actor.personAvatar, size: 40)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text("profile.openNamed", actor.personName))
            } else {
                Image(systemName: glyph)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.tint)
                    .frame(width: 40, height: 40)
                    .background(.tint.opacity(0.10), in: Circle())
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(message)
                    .environment(\.openURL, OpenURLAction { url in
                        if url == Self.profileLink, let actor = notification.notificationActor {
                            open(.person(actor.id))
                        } else if url == Self.detailLink {
                            open(notification.notificationTarget)
                        } else {
                            return .discarded
                        }
                        return .handled
                    })
                    .accessibilityValue(read ? L10n.text("status.read") : L10n.text("status.unread"))
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                if let created = notification.notificationCreatedAt, let date = PostTimestamp.date(from: created) {
                    HStack(spacing: 5) {
                        if notification.notificationActor != nil {
                            Image(systemName: glyph)
                                .foregroundStyle(read ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                                .accessibilityHidden(true)
                        }
                        PostDateText(date: date)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                if !read { Circle().fill(.tint).frame(width: 6, height: 6) }
                if notification.notificationTarget != nil {
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 40)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(minHeight: 62)
        .background {
            if read { shape.fill(.primary.opacity(0.025)) }
            else { shape.fill(.tint.opacity(colorScheme == .dark ? 0.17 : 0.085)) }
            if canOpen {
                Button { open(notification.notificationTarget) } label: {
                    Color.clear.contentShape(shape)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(notification.notificationTarget == nil ? L10n.text("notifications.markRead") : L10n.text("action.details"))
            }
        }
    }
}
