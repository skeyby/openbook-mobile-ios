import OpenBookCore
import SwiftUI

@main
struct OpenBookApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .tint(.indigo)
                #if os(macOS)
                .frame(minWidth: 520, maxWidth: FeedLayout.windowMaxWidth, minHeight: 620, maxHeight: .infinity)
                #endif
        }
        #if os(macOS)
        .windowResizability(.contentSize)
        .commands { SettingsCommands() }
        #endif
    }
}

struct RootView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        Group {
            if let credentials = store.credentials {
                TimelineView(instanceHost: credentials.instance.origin.host ?? "OpenBook")
                    .id(credentials.instance.origin)
            } else {
                ConnectView()
            }
        }
        .alert("OpenBook", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button(L10n.text("dialog.ok"), role: .cancel) { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
    }
}

struct ConnectView: View {
    @EnvironmentObject private var store: AppStore
    @State private var instance = (try? Instance(UserDefaults.standard.string(forKey: "lastInstance") ?? ""))?.origin.absoluteString ?? ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    Image(systemName: "book.pages.fill")
                        .font(.system(size: 52)).foregroundStyle(.indigo)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L10n.text("login.title")).font(.largeTitle.bold())
                        Text(L10n.text("login.subtitle"))
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text(L10n.text("login.address")).font(.headline)
                        TextField("social.example.org", text: $instance)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                            #endif
                            .onSubmit { connect() }
                            .disabled(store.isConnecting)
                        Button(action: connect) {
                            HStack {
                                if store.isConnecting { ProgressView().controlSize(.small) }
                                Text(store.isConnecting ? L10n.text("login.connecting") : L10n.text("login.signIn"))
                                Spacer()
                                Image(systemName: "arrow.right")
                            }.padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(instance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isConnecting)
                    }
                    Label(L10n.text("login.privacy"), systemImage: "lock.shield")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text(L10n.text("login.preview"))
                        .font(.footnote).foregroundStyle(.secondary)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 24) { appLinks }.fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: 4) { appLinks }
                    }
                    .font(.footnote.weight(.medium))
                }.padding(28).frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity)
            }
            .navigationTitle("OpenBook")
        }
    }

    @ViewBuilder private var appLinks: some View {
        Link(destination: AppPage.privacy.url) {
            Text(L10n.text("app.privacy")).frame(minHeight: 44).contentShape(Rectangle())
        }
        Link(destination: AppPage.support.url) {
            Text(L10n.text("app.support")).frame(minHeight: 44).contentShape(Rectangle())
        }
    }

    private func connect() { Task { await store.connect(to: instance) } }
}
