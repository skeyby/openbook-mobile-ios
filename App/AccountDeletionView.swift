import OpenBookCore
import SwiftUI

struct AccountDeletionView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var confirmationID: UUID?
    @FocusState private var enteringCode: Bool
    private var flow: AccountDeletion { store.deletion }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let account = store.account {
                    HStack(spacing: 12) {
                        Avatar(url: account.avatar, size: 52)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(account.name).font(.headline)
                            Text(account.handle).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Divider()
                    if let challenge = flow.challenge {
                        verification(challenge, handle: account.handle)
                    } else {
                        summary
                    }
                    if let message = flow.message {
                        Label(message, systemImage: "exclamationmark.circle")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .accessibilityElement(children: .combine)
                    }
                    if flow.busy {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if flow.challenge == nil && !flow.unavailable && !flow.authenticationRejected && !store.requiresReauthentication {
                        Button(action: requestCode) {
                            Label(L10n.text("deletion.send"), systemImage: "envelope")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                    }
                } else if let error = store.identityError {
                    Text(error)
                    Button(L10n.text("action.retry")) { Task { await store.loadCurrentPerson() } }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding(22)
            .frame(maxWidth: 520, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(L10n.text("deletion.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .modifier(BackNavigation())
        .task { await store.loadCurrentPerson() }
        .onChange(of: flow.challenge?.id) {
            code = ""
            confirmationID = nil
            enteringCode = flow.challenge != nil
        }
        .onDisappear { code = ""; confirmationID = nil }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L10n.text("deletion.permanent")).font(.title3.bold())
            consequence("doc.on.doc", L10n.text("deletion.data"), L10n.text("deletion.dataDetail"))
            consequence("at", L10n.text("deletion.username"), L10n.text("deletion.usernameDetail"))
            consequence("globe", L10n.text("deletion.network"), L10n.text("deletion.networkDetail"))
            consequence("person.3", L10n.text("deletion.groups"), L10n.text("deletion.groupsDetail"))
            Divider()
            Text(L10n.text("deletion.next")).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func consequence(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).frame(width: 24).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func verification(_ challenge: AccountDeletion.Challenge, handle: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "envelope.open").font(.largeTitle).foregroundStyle(.tint).accessibilityHidden(true)
            Text(L10n.text("deletion.check")).font(.title2.bold())
            Text(L10n.text("deletion.enter")).foregroundStyle(.secondary).font(.subheadline)
            TextField(L10n.text("deletion.code"), text: $code)
                .textFieldStyle(.plain)
                .textContentType(.oneTimeCode)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
                .focused($enteringCode)
                .font(.title2.monospacedDigit().weight(.medium))
                .tracking(3)
                .padding(14)
                .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: 310)
                .privacySensitive()
                .accessibilityLabel(L10n.text("deletion.code"))
                .onChange(of: code) {
                    // Accept a spaced code pasted from email without extracting digits from arbitrary text.
                    code = code.filter { !$0.isWhitespace }
                }
            SwiftUI.TimelineView(.periodic(from: .now, by: 1)) { context in
                let seconds = max(0, Int(ceil(challenge.expiresAt.timeIntervalSince(context.date))))
                VStack(spacing: 12) {
                    Text(seconds == 0 ? L10n.text("deletion.expired") :
                            L10n.text("deletion.time", String(format: "%02d:%02d", seconds / 60, seconds % 60)))
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    Button(L10n.text("deletion.resend"), action: requestCode)
                        .buttonStyle(.borderless)
                        .frame(minHeight: 36)
                    Button(role: .destructive) {
                        enteringCode = false
                        confirmationID = challenge.id
                    } label: {
                        Text(L10n.text("deletion.final")).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(.red).controlSize(.large)
                    .disabled(seconds == 0 || !AccountDeletion.valid(code))
                }
            }
            Button(L10n.text("action.cancel")) { dismiss() }.buttonStyle(.borderless)
        }
        .multilineTextAlignment(.center)
        .disabled(flow.busy || store.requiresReauthentication)
        .alert(L10n.text("deletion.confirm", handle), isPresented: Binding(
            get: { confirmationID == challenge.id }, set: { if !$0 { confirmationID = nil } }
        ), presenting: confirmationID) { id in
            Button(L10n.text("action.cancel"), role: .cancel) {}
            Button(L10n.text("deletion.final"), role: .destructive) {
                let session = store.sessionRevision
                let entered = code
                code = ""
                Task { await store.confirmDeletion(code: entered, challengeID: id, session: session) }
            }
        } message: { _ in Text(L10n.text("deletion.finalDetail")) }
    }

    private func requestCode() {
        let session = store.sessionRevision
        enteringCode = false
        Task {
            guard session == store.sessionRevision, store.account != nil else { return }
            await flow.requestCode {
                try await store.authorizedCredentials(minimumValidity: AccountDeletion.lifetime)
            }
        }
    }
}
