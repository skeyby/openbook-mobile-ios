import SwiftUI
import OpenBookCore

struct EditPostView: View {
    @EnvironmentObject private var store: AppStore
    @Bindable var editor: PostEditor
    let close: () -> Void
    @State private var confirmDiscard = false
    @State private var confirmReload = false
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if editor.isLoading { ProgressView(L10n.text("post.loading")) }
                    if editor.original != nil {
                        TextEditor(text: $editor.content)
                            .focused($editing)
                            .frame(height: 240).padding(8)
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.secondary.opacity(0.25)))
                            .accessibilityLabel(L10n.text("post.editBody"))
                            .disabled(editor.isSaving || editor.isLoading)
                        Picker(L10n.text("field.visibility"), selection: $editor.visibility) {
                            ForEach(PostVisibility.allCases) { visibility in Text(visibility.title).tag(visibility) }
                        }
                        .pickerStyle(.menu).disabled(editor.isSaving || editor.isLoading)
                        Divider()
                        PostWarningControl(warning: $editor.warning)
                            .disabled(editor.isSaving || editor.isLoading)
                        Text(L10n.text("post.editHint"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let message = editor.errorMessage {
                        Text(message).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
                        Button(L10n.text("post.reload")) {
                            if editor.hasChanges { confirmReload = true }
                            else { Task { await load() } }
                        }.disabled(editor.isSaving || editor.isLoading)
                    }
                    if editor.isSaving { ProgressView(L10n.text("status.saving")) }
                }.padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(L10n.text("post.edit"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text("action.cancel")) {
                        if editor.hasChanges { confirmDiscard = true } else { close() }
                    }.disabled(editor.isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text("action.save")) {
                        editing = false
                        Task {
                            if await editor.save(using: store.management, credentials: { try await store.authorizedCredentials() }) { close() }
                        }
                    }.buttonStyle(.borderedProminent).disabled(!editor.canSave)
                }
            }
            .confirmationDialog(L10n.text("dialog.discardChanges"), isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button(L10n.text("action.discardChanges"), role: .destructive, action: close)
            }
            .confirmationDialog(L10n.text("post.reloadPrompt"), isPresented: $confirmReload, titleVisibility: .visible) {
                Button(L10n.text("action.reloadDiscardChanges"), role: .destructive) { Task { await load() } }
            }
        }
        .interactiveDismissDisabled(editor.hasChanges || editor.isSaving)
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 480)
        #endif
        .task { await load() }
    }

    private func load() async {
        await editor.load { try await store.authorizedCredentials() }
        editing = editor.original != nil
    }
}
