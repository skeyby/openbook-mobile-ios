import SwiftUI
import OpenBookCore

struct FollowRequestsView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let requests = store.incomingFollowRequests
        List {
            Section {
                ForEach(requests.people) { person in
                    VStack(alignment: .leading, spacing: 12) {
                        NavigationLink(value: AppRoute.person(person.id)) {
                            HStack(spacing: 12) {
                                Avatar(url: person.personAvatar)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(person.personName).font(.headline)
                                    if !person.isDeleted { Text(person.handle).font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                        }
                        HStack(spacing: 12) {
                            Button(L10n.text("request.approve"), systemImage: "checkmark") {
                                Task { await requests.decide(personID: person.id, accept: true) { try await store.authorizedCredentials() } }
                            }
                            Button(L10n.text("request.reject"), systemImage: "xmark", role: .destructive) {
                                Task { await requests.decide(personID: person.id, accept: false) { try await store.authorizedCredentials() } }
                            }
                            if requests.changingID == person.id.lowercased() { ProgressView().controlSize(.small) }
                        }
                        .buttonStyle(.bordered)
                        .disabled(requests.isLoading || requests.isChanging || requests.requiresReload
                                  || !store.blocks.canInteract(person.id))
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(L10n.text("request.from", person.personName))
                    }.disabled(person.isDeleted).padding(.vertical, 6)
                }
            } footer: { Text(L10n.text("requests.hint")) }
            if let message = requests.errorMessage {
                VStack(alignment: .leading, spacing: 10) {
                    Text(message).font(.footnote).foregroundStyle(.red)
                    Button(requests.requiresReload ? L10n.text("requests.reload") : L10n.text("action.retry")) {
                        Task { await load(reset: requests.requiresReload || !requests.hasLoaded) }
                    }
                    if requests.hasLoaded && !requests.requiresReload {
                        Button(L10n.text("action.restart")) { Task { await load(reset: true) } }
                    }
                }
            } else if requests.hasLoaded && requests.people.isEmpty && !requests.hasNext {
                Text(L10n.text("requests.empty")).foregroundStyle(.secondary)
            }
            if requests.hasNext && requests.errorMessage == nil {
                ProgressView(L10n.text("requests.more")).frame(maxWidth: .infinity)
                    .task(id: "\(requests.cursor ?? "")-\(requests.isChanging)-\(requests.pageRevision)") { await load(reset: false) }
            } else if requests.isLoading {
                ProgressView(L10n.text("requests.loading"))
            }
        }
        .navigationTitle(L10n.text("requests.title"))
        .modifier(BackNavigation())
        .toolbar {
            Button(L10n.text("requests.refresh"), systemImage: "arrow.clockwise") { Task { await load(reset: true) } }
                .disabled(requests.isLoading || requests.isChanging)
        }
        .task { if !requests.hasLoaded { await load(reset: true) } }
        .refreshable { await load(reset: true) }
    }

    private func load(reset: Bool) async {
        await store.incomingFollowRequests.load(reset: reset) { try await store.authorizedCredentials() }
    }
}
