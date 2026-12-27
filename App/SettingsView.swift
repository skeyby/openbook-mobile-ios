import OpenBookCore
import SwiftUI

#if os(macOS)
private struct SettingsNavigationKey: FocusedValueKey {
    typealias Value = AppNavigation
}

extension FocusedValues {
    var settingsNavigation: AppNavigation? {
        get { self[SettingsNavigationKey.self] }
        set { self[SettingsNavigationKey.self] = newValue }
    }
}

struct SettingsCommands: Commands {
    @FocusedValue(\.settingsNavigation) private var navigation

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button(L10n.text("settings.title") + "…") {
                navigation?.path.append(.settings)
            }
            .keyboardShortcut(",", modifiers: .command)
            .disabled(navigation == nil || navigation?.path.contains(.settings) == true)
        }
    }
}
#endif

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var confirmDisconnect = false
    @State private var showAbout = false
    let instanceHost: String

    private var version: String {
        let info = Bundle.main.infoDictionary
        guard let version = info?["CFBundleShortVersionString"] as? String,
              let build = info?["CFBundleVersion"] as? String else { return "OpenBook Mobile" }
        return "OpenBook Mobile \(version) (\(build))"
    }

    var body: some View {
        Form {
            Section(L10n.text("settings.account")) {
                NavigationLink(value: AppRoute.myProfile) {
                    HStack(spacing: 12) {
                        Avatar(url: store.currentPersonAvatar)
                        VStack(alignment: .leading, spacing: 3) {
                            let name = store.account?.name ?? ""
                            Text(name.isEmpty ? L10n.text("profile.mine") : name).font(.headline)
                            if let account = store.account {
                                Text(account.handle).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                if !store.blocks.unsupported {
                    NavigationLink(value: AppRoute.blockedAccounts) {
                        Label(L10n.text("block.title"), systemImage: "person.crop.circle.badge.minus")
                    }
                }
            }

            Section(L10n.text("settings.instance")) {
                instanceInfo
            }

            Section("OpenBook Mobile") {
                Button { showAbout = true } label: {
                    Label(L10n.text("settings.about"), systemImage: "info.circle")
                }
                .buttonStyle(.borderless)
                externalLink(L10n.text("app.privacy"), "hand.raised", AppPage.privacy.url)
                externalLink(L10n.text("app.support"), "questionmark.circle", AppPage.support.url)
            }

            Section {
                Button(store.requiresReauthentication ? L10n.text("auth.reconnect") : L10n.text("account.disconnectInstance"),
                       systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    confirmDisconnect = true
                }
                .buttonStyle(.borderless)
                .disabled(store.deletion.busy)
                .confirmationDialog(L10n.text("account.disconnectPrompt"), isPresented: $confirmDisconnect, titleVisibility: .visible) {
                    Button(L10n.text("account.disconnect"), role: .destructive) { store.disconnect() }
                } message: {
                    Text(L10n.text("account.disconnectHint"))
                }
            } header: {
                Text(L10n.text("settings.access"))
            }

            Section {
                if !store.requiresReauthentication && !store.deletion.unavailable {
                    NavigationLink(value: AppRoute.deleteAccount) {
                        Label(L10n.text("deletion.title"), systemImage: "trash")
                            .foregroundStyle(.red)
                    }
                }
            } footer: {
                if !store.requiresReauthentication && !store.deletion.unavailable {
                    Text(L10n.text("deletion.hint"))
                }
                Text(version).font(.caption)
                    .frame(maxWidth: .infinity).padding(.top, 8)
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: FeedLayout.columnWidth)
        .frame(maxWidth: .infinity)
        .navigationTitle(L10n.text("settings.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .alert(version, isPresented: $showAbout) {
            Button(L10n.text("dialog.ok"), role: .cancel) {}
        } message: {
            Text(L10n.text("settings.description"))
        }
        .modifier(BackNavigation())
    }

    @ViewBuilder private var instanceInfo: some View {
        let metadata = store.instanceMetadata
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                AsyncImage(url: metadata?.instanceIcon) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    Image(systemName: "network").font(.title2).foregroundStyle(.tint)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(.tint.opacity(0.1))
                }
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(metadata?.displayName ?? instanceHost).font(.headline)
                    if let name = metadata?.displayName, name != instanceHost {
                        Text(instanceHost).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            if let description = metadata?.instanceDescription.trimmingCharacters(in: .whitespacesAndNewlines),
               !description.isEmpty {
                Text(description).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)

        if let url = metadata?.instanceRulesUrl {
            externalLink(L10n.text("settings.rules"), "doc.text", url)
        }
        if let url = metadata?.instancePrivacyPolicyUrl {
            externalLink(L10n.text("settings.privacy"), "lock.shield", url)
        }
        if let person = metadata?.instanceContactPerson {
            NavigationLink(value: AppRoute.person(person.id)) {
                Label(L10n.text("settings.contact"), systemImage: "person.crop.circle")
            }
        }
        if let email = metadata?.instanceContactEmail, let url = URL(string: "mailto:" + email) {
            externalLink(L10n.text("settings.email"), "envelope", url)
        }
        if store.instanceMetadataError != nil {
            Button(L10n.text("settings.retry"), systemImage: "arrow.clockwise") {
                Task { await store.loadInstanceMetadata() }
            }
            .buttonStyle(.borderless)
        } else if metadata == nil {
            ProgressView().controlSize(.small)
        }
    }

    private func externalLink(_ title: String, _ symbol: String, _ url: URL) -> some View {
        Link(destination: url) {
            HStack {
                Label(title, systemImage: symbol)
                Spacer()
                Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }
}
