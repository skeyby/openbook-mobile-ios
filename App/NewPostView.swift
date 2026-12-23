import SwiftUI
import OpenBookCore

struct NewPostView: View {
    @EnvironmentObject private var store: AppStore
    @Bindable var composer: PostComposer
    let published: (PostCreation) -> Void
    let checkTimeline: () -> Void
    let close: () -> Void
    @State private var submitTask: Task<Void, Never>?
    @State private var locationRequest = PostLocationRequest()
    @State private var confirmDiscard = false
    @State private var confirmRetry = false
    @FocusState private var editing: Bool
    #if os(macOS)
    @ScaledMetric(relativeTo: .body) private var editorHeight = 200
    #else
    @ScaledMetric(relativeTo: .body) private var editorHeight = 160
    #endif

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    editor
                    if composer.quotedPost != nil {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label(L10n.text("quote.title"), systemImage: "quote.bubble").font(.subheadline.weight(.medium))
                                Spacer()
                                Button(L10n.text("quote.remove"), systemImage: "xmark.circle.fill") { composer.setQuote(nil) }
                                    .labelStyle(.iconOnly)
                                    .foregroundStyle(.secondary)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .disabled(composer.isBusy || composer.uncertain)
                            }
                            if let original = currentQuote {
                                QuotedPostCard(post: original, interactive: false)
                                Text(L10n.text("quote.legacy"))
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text(L10n.text("quote.missing"))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    submissionStatus
                    PostMediaPickerView(composer: composer)
                    postSettings
                }
                .padding(20)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(composer.quotedPost == nil ? L10n.text("composer.new") : L10n.text("quote.action"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text("action.cancel")) {
                        if composer.hasDraft { confirmDiscard = true }
                        else { composer.reset(); close() }
                    }.disabled(composer.isBusy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text("composer.publish")) { publish() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!composer.canSubmit || unavailableQuote || locationRequest.isPending || submitTask != nil)
                }
            }
            .confirmationDialog(L10n.text("draft.discardPrompt"), isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button(L10n.text("draft.discard"), role: .destructive) { composer.reset(); close() }
                Button(L10n.text("composer.continue"), role: .cancel) { }
            }
            .confirmationDialog(L10n.text("composer.uncertain"), isPresented: $confirmRetry, titleVisibility: .visible) {
                if unavailableQuote {
                    Button(L10n.text("quote.removeEdit")) {
                        composer.allowAnotherAttempt()
                        composer.setQuote(nil)
                    }
                } else {
                    Button(L10n.text("composer.republish")) { composer.allowAnotherAttempt(); publish() }
                }
            } message: { Text(L10n.text("composer.duplicate")) }
        }
        .interactiveDismissDisabled(composer.hasDraft || composer.isBusy)
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 540)
        #endif
        .onAppear { editing = true }
        .onChange(of: store.instanceMetadata?.instanceUploadLimits, initial: true) { _, limits in
            composer.setUploadLimits(limits)
        }
        .task { await store.loadInstanceMetadata() }
        .onDisappear {
            locationRequest.cancel()
            submitTask?.cancel()
        }
    }

    private var currentQuote: Post? {
        composer.quotedPost.flatMap { store.management.currentQuotablePost($0) }
    }

    private var unavailableQuote: Bool { composer.quotedPost != nil && currentQuote == nil }

    private var editor: some View {
        TextEditor(text: $composer.content)
            .font(.body)
            .scrollContentBackground(.hidden)
            .focused($editing)
            .overlay(alignment: .topLeading) {
                if composer.content.isEmpty {
                    Text(composer.quotedPost == nil ? L10n.text("composer.placeholder") : L10n.text("composer.addComment"))
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 5)
                        #if os(iOS)
                        .padding(.top, 8)
                        #endif
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .padding(12)
            .frame(height: editorHeight, alignment: .top)
            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(.primary.opacity(0.08), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .accessibilityLabel(L10n.text("composer.body"))
            .disabled(composer.isBusy)
    }

    @ViewBuilder
    private var submissionStatus: some View {
        let preflightError = composer.preflightError
        let error = composer.errorMessage
        if preflightError != nil || error != nil || composer.uncertain || composer.isSubmitting {
            VStack(alignment: .leading, spacing: 8) {
                if let preflightError {
                    Label(preflightError, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                }
                if let error, error != preflightError {
                    Label(error, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
                if composer.uncertain {
                    Button(L10n.text("composer.check"), action: checkTimeline)
                    Button(unavailableQuote ? L10n.text("draft.edit") : L10n.text("action.resend")) { confirmRetry = true }
                }
                if composer.isSubmitting {
                    ProgressView(composer.attachments.isEmpty ? L10n.text("status.publishing") : L10n.text("composer.uploading"))
                    Button(L10n.text("composer.stop")) { submitTask?.cancel() }
                }
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var postSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text("composer.settings"))
                .font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Label(L10n.text("field.visibility"), systemImage: "eye")
                            .fixedSize(horizontal: true, vertical: false)
                            .accessibilityHidden(true)
                        Spacer()
                        visibilityPicker
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Label(L10n.text("field.visibility"), systemImage: "eye")
                            .accessibilityHidden(true)
                        visibilityPicker
                    }
                }
                Divider()
                locationControl
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var visibilityPicker: some View {
        Picker(L10n.text("field.visibility"), selection: $composer.visibility) {
            ForEach(PostVisibility.allCases) { visibility in
                Text(visibility.title).tag(visibility)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .disabled(composer.isBusy)
    }

    private var locationControl: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { locationRequest.isPending || composer.location != nil }, set: setLocation)) {
                Label(L10n.text("location.add"), systemImage: "mappin.and.ellipse")
                    .labelStyle(.titleAndIcon)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .disabled(composer.isBusy || composer.uncertain || composer.publication != nil || submitTask != nil)
            .accessibilityIdentifier("post-location-toggle")
            if locationRequest.isPending {
                ProgressView(L10n.text("location.locating")).controlSize(.small)
            }
            Text(locationRequest.message ?? L10n.text("location.hint"))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func setLocation(_ enabled: Bool) {
        guard enabled else {
            locationRequest.cancel()
            composer.setLocation(nil)
            return
        }
        editing = false
        let session = store.sessionRevision
        locationRequest.start { coordinates in
            if session == store.sessionRevision { composer.setLocation(coordinates) }
        }
    }

    private func publish() {
        guard submitTask == nil, !locationRequest.isPending, !unavailableQuote, composer.canSubmit else { return }
        editing = false
        let session = store.sessionRevision
        submitTask = Task {
            defer { submitTask = nil }
            if let result = await composer.submit(refreshLimits: { try await store.refreshUploadLimits() }, credentials: { try await store.authorizedCredentials() }) {
                guard store.sessionRevision == session else { return }
                published(result)
            }
        }
    }
}
