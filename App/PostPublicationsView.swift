import SwiftUI
import OpenBookCore

struct PostPublicationsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.scenePhase) private var scenePhase
    let published: () -> Void
    @State private var cancelID: String?
    private var pollKey: String { scenePhase == .active ? store.publications.pollingIDs.joined(separator: ",") : "" }
    var body: some View {
        Group {
            if !store.publications.jobs.isEmpty {
                Section(L10n.text("uploads.title")) {
                    ForEach(store.publications.jobs) { job in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                if job.value?.status == .pending || job.value?.status == .processing { ProgressView().controlSize(.small) }
                                Text(statusText(job)).font(.subheadline)
                                Spacer()
                                Button(L10n.text("action.refreshStatus"), systemImage: "arrow.clockwise") { Task { await refresh(job.id) } }
                                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                                    .disabled(store.publications.pending.contains(job.id))
                            }
                            if let error = store.publications.errors[job.id] { Text(error).font(.footnote).foregroundStyle(.red) }
                            if job.value?.status == .published, let id = job.value?.postId {
                                Button(L10n.text("post.open")) { navigation.path.append(.post(id)) }
                            }
                            if store.publications.canCancel(job) {
                                Button(job.value?.status == .failed ? L10n.text("upload.delete") : L10n.text("upload.cancel"), role: .destructive) { cancelID = job.id }
                            }
                            if job.value?.status == .published || store.publications.errors[job.id] != nil {
                                Button(L10n.text("upload.hide")) { store.publications.dismiss(id: job.id) }
                                    .accessibilityHint(L10n.text("upload.hideHint"))
                            }
                        }.padding(.vertical, 4)
                    }
                }
            }
        }
        .confirmationDialog(L10n.text("upload.cancelPrompt"), isPresented: Binding(get: { cancelID != nil }, set: { if !$0 { cancelID = nil } }), titleVisibility: .visible) {
            if let id = cancelID {
                Button(L10n.text("upload.cancel"), role: .destructive) {
                    cancelID = nil
                    Task { await store.publications.cancel(id: id) { try await store.authorizedCredentials() } }
                }
            }
        } message: { Text(L10n.text("upload.cancelHint")) }
        .task(id: pollKey) {
            guard !pollKey.isEmpty else { return }
            while !Task.isCancelled && !store.publications.pollingIDs.isEmpty {
                for id in store.publications.pollingIDs {
                    if Task.isCancelled { return }
                    await refresh(id)
                }
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
    }
    private func refresh(_ id: String) async {
        if await store.publications.refresh(id: id, credentials: { try await store.authorizedCredentials() }) { published() }
    }
    private func statusText(_ job: PostPublications.Job) -> String {
        switch job.value?.status {
        case .pending: L10n.text("upload.received")
        case .processing: L10n.text("upload.processing")
        case .failed: L10n.text("upload.failed")
        case .published: job.value?.postId == nil ? L10n.text("upload.unavailable") : L10n.text("post.published")
        case nil: job.value == nil ? L10n.text("upload.checking") : L10n.text("upload.unknown")
        }
    }
}
