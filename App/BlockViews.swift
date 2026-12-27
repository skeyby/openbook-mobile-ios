import OpenBookCore
import SwiftUI

struct BlockRequest {
    let id: String
    let name: String
    let blocking: Bool
    let session: Int

    var title: String {
        blocking ? L10n.text("block.confirm", name) : L10n.text("block.undoConfirm", name)
    }
}

struct BlockButton: View {
    @EnvironmentObject private var store: AppStore
    @Environment(AppNavigation.self) private var navigation
    let id: String
    let name: String
    var compact = false

    var body: some View {
        let blocking = store.blocks.blocking(id)
        Button(role: blocking ? nil : .destructive) {
            navigation.block = BlockRequest(id: id.lowercased(), name: name, blocking: !blocking, session: store.sessionRevision)
        } label: {
            if compact {
                Text(L10n.text("block.undo"))
            } else if blocking {
                Label(L10n.text("block.undo"), systemImage: "lock.open")
            } else {
                Label(L10n.text("block.named", name), systemImage: "nosign")
            }
        }
        .disabled(store.blocks.pending.contains(id.lowercased()) || store.follows.pending.contains(id.lowercased())
                  || store.incomingFollowRequests.changingID == id.lowercased() || (compact && !blocking))
    }
}

struct BlockNotice: View {
    @EnvironmentObject private var store: AppStore
    let id: String
    let name: String

    var body: some View {
        HStack(spacing: 10) {
            if store.blocks.pending.contains(id.lowercased()) {
                ProgressView().controlSize(.small)
                Text(L10n.text("status.refreshing"))
            } else if store.blocks.blocking(id) {
                Label(L10n.text("block.badge"), systemImage: "nosign")
                Spacer()
                BlockButton(id: id, name: name, compact: true).buttonStyle(.bordered).foregroundStyle(.tint)
            } else {
                Label(L10n.text("block.unavailable"), systemImage: "lock")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct BlockedAccountsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(AppNavigation.self) private var navigation

    var body: some View {
        let pages = store.blocks.pages
        List {
            if store.blocks.unsupported {
                Label(L10n.text("block.unsupported"), systemImage: "info.circle").foregroundStyle(.secondary)
            } else {
                let accounts = pages.items.filter { store.blocks.blocking($0.id) }
                ForEach(accounts) { person in
                    HStack(spacing: 12) {
                        Button { navigation.path.append(.person(person.id)) } label: {
                            PersonReferenceRow(person: person)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(person.isDeleted)
                        BlockButton(id: person.id, name: person.personName, compact: true)
                            .buttonStyle(.bordered)
                            .accessibilityLabel(L10n.text("block.undoNamed", person.personName))
                    }
                }
                if pages.hasLoaded && accounts.isEmpty && pages.next == nil && pages.errorMessage == nil {
                    ContentUnavailableView(L10n.text("block.empty"), systemImage: "person.crop.circle.badge.checkmark")
                }
                if let next = pages.next, !pages.isLoading, pages.errorMessage == nil {
                    ProgressView().frame(maxWidth: .infinity).task(id: next) { await store.loadBlocks(reset: false) }
                } else {
                    CollectionPagingControls(pages: pages) { await store.loadBlocks(reset: $0) }
                }
            }
        }
        .listStyle(.plain)
        .frame(maxWidth: FeedLayout.columnWidth)
        .frame(maxWidth: .infinity)
        .navigationTitle(L10n.text("block.title"))
        .modifier(BackNavigation())
        .toolbar {
            PostRefreshButton(isDisabled: pages.isLoading) { await store.loadBlocks(reset: true) }
        }
        .refreshable { await store.loadBlocks(reset: true) }
        .task(id: store.blocks.revision) { await store.loadBlocks(reset: true) }
    }
}

struct BlockConfirmation: ViewModifier {
    @EnvironmentObject private var store: AppStore
    let navigation: AppNavigation

    func body(content: Content) -> some View {
        content.alert(navigation.block?.title ?? "", isPresented: Binding(
            get: { navigation.block != nil }, set: { if !$0 { navigation.block = nil } }
        ), presenting: navigation.block) { request in
            Button(request.blocking ? L10n.text("block.action") : L10n.text("block.undo"),
                   role: request.blocking ? .destructive : nil) {
                Task { await store.changeBlock(request) }
            }
            Button(L10n.text("action.cancel"), role: .cancel) {}
        } message: { request in
            Text(request.blocking ? L10n.text("block.hint") : L10n.text("block.undoHint"))
        }
    }
}
