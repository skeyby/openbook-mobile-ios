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
    @State private var showSubmissionDetail = false
    @StateObject private var input = MarkdownInputController()
    #if os(macOS)
    @ScaledMetric(relativeTo: .body) private var editorHeight = 200
    #else
    @ScaledMetric(relativeTo: .body) private var editorHeight = 160
    #endif

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if composer.uncertain { unconfirmedNotice }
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
                        Divider()
                        locationControl
                            .font(.subheadline)
                        Divider()
                        PostWarningControl(warning: $composer.warning)
                            .disabled(composer.isBusy || composer.uncertain || composer.publication != nil || submitTask != nil)
                    }
                    .padding(20)
                    .id("composerTop")
                    .frame(maxWidth: 620)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: composer.uncertain) { _, uncertain in
                    if uncertain { proxy.scrollTo("composerTop", anchor: .top) }
                }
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
        .disabled(submitTask != nil)
        .allowsHitTesting(submitTask == nil)
        .accessibilityHidden(submitTask != nil)
        .overlay {
            if let submitTask {
                PublicationOverlay(upload: composer.uploadProgress) { submitTask.cancel() }
            }
        }
        .interactiveDismissDisabled(submitTask != nil || composer.hasDraft || composer.isBusy)
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 540)
        #endif
        .task { if !composer.uncertain { input.focus() } }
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
        VStack(spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    formattingButtons
                    Spacer(minLength: 0)
                    visibilityPicker
                }
                VStack(alignment: .trailing, spacing: 0) {
                    visibilityPicker
                    formattingButtons.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            MarkdownInput(composer: composer, controller: input)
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
        }
        .disabled(composer.isBusy)
    }

    private var unconfirmedNotice: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text(L10n.text("composer.pendingTitle"))
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let error = composer.errorMessage {
                    Button { showSubmissionDetail = true } label: {
                        Image(systemName: "info.circle")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(-12)
                    .accessibilityLabel(L10n.text("action.details"))
                    .help(L10n.text("action.details"))
                    .alert(L10n.text("composer.pendingTitle"), isPresented: $showSubmissionDetail) {
                        Button(L10n.text("dialog.ok"), role: .cancel) {}
                    } message: { Text(error) }
                }
            }
            Text(L10n.text("composer.pendingHint"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { recoveryActions }
                VStack(alignment: .leading, spacing: 10) { recoveryActions }
            }
            .font(.subheadline.weight(.medium))
            .padding(.top, 4)
        }
        .padding(16)
        .background(.orange.opacity(0.075), in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private var recoveryActions: some View {
        Button(L10n.text("composer.check"), action: checkTimeline)
            .buttonStyle(.borderedProminent)
        Button(unavailableQuote ? L10n.text("draft.edit") : L10n.text("action.resend")) { confirmRetry = true }
            .buttonStyle(.bordered)
    }

    @ViewBuilder
    private var submissionStatus: some View {
        let preflight = composer.preflightError
        let error = composer.uncertain ? nil : composer.errorMessage
        if preflight != nil || error != nil {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    if let preflight { Text(preflight) }
                    if let error, error != preflight { Text(error).textSelection(.enabled) }
                }
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(.red.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var formattingButtons: some View {
        HStack(spacing: 0) {
            formatButton(.bold, "bold", L10n.text("markdown.bold"))
            formatButton(.italic, "italic", L10n.text("markdown.italic"))
            formatButton(.strike, "strikethrough", L10n.text("markdown.strike"))
            formatButton(.code, "chevron.left.forwardslash.chevron.right", L10n.text("markdown.code"))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }

    private func formatButton(_ format: MarkdownFormat, _ icon: String, _ title: String) -> some View {
        Button { input.apply(format) } label: {
            Image(systemName: icon)
                .font(.subheadline.weight(.medium))
                #if os(iOS)
                .frame(minWidth: 44, minHeight: 44)
                #else
                .frame(minWidth: 34, minHeight: 32)
                #endif
                .contentShape(Rectangle())
        }
        .foregroundStyle(input.active.contains(format) ? Color.accentColor : Color.secondary)
        .accessibilityAddTraits(input.active.contains(format) ? .isSelected : [])
        .accessibilityLabel(title)
        .help(title)
    }

    private var visibilityPicker: some View {
        Menu {
            Picker(L10n.text("field.visibility"), selection: $composer.visibility) {
                ForEach(PostVisibility.allCases) { visibility in
                    Text(visibility.title).tag(visibility)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: visibilityIcon)
                Text(composer.visibility.title)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.footnote.weight(.medium))
            .fixedSize(horizontal: true, vertical: false)
            #if os(iOS)
            .frame(minHeight: 44)
            #else
            .frame(minHeight: 32)
            #endif
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L10n.text("field.visibility"))
        .accessibilityValue(composer.visibility.title)
    }

    private var visibilityIcon: String {
        switch composer.visibility {
        case .public: "globe"
        case .unlisted: "link"
        case .followers: "person.2"
        }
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
        input.blur()
        let session = store.sessionRevision
        locationRequest.start { coordinates in
            if session == store.sessionRevision { composer.setLocation(coordinates) }
        }
    }

    private func publish() {
        guard submitTask == nil, !locationRequest.isPending, !unavailableQuote, composer.canSubmit else { return }
        input.blur()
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

private struct PublicationOverlay: View {
    let upload: PostUploadProgress?
    let stop: () -> Void
    @State private var visible = false
    @State private var stopping = false

    var body: some View {
        ZStack {
            if visible {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .opacity(0.82)
                    .overlay(Color.black.opacity(0.12))
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
                ViewThatFits(in: .vertical) {
                    panel
                    ScrollView { panel.frame(maxWidth: .infinity) }
                }
                .padding(20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .accessibilityAddTraits(.isModal)
        .task {
            do {
                try await Task.sleep(for: .milliseconds(300))
                visible = true
            } catch { return }
        }
    }

    private var panel: some View {
        VStack(spacing: 18) {
            if let percent = upload?.percent, percent < 100 {
                Text(L10n.text("composer.uploading"))
                    .font(.headline)
                HStack(spacing: 12) {
                    ProgressView(value: Double(percent), total: 100)
                        .progressViewStyle(.linear)
                        .accessibilityHidden(true)
                    Text((Double(percent) / 100).formatted(.percent.precision(.fractionLength(0))))
                        .font(.subheadline.monospacedDigit().weight(.medium))
                        .fixedSize()
                }
            } else {
                ProgressView()
                    .controlSize(.large)
                    .accessibilityHidden(true)
                Text(upload != nil && upload?.percent == nil ? L10n.text("attachments.preparing") : L10n.text("status.publishing"))
                    .font(.headline)
            }
            Button(L10n.text("composer.stop")) {
                stopping = true
                stop()
            }
            .buttonStyle(.bordered)
            .disabled(stopping)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: 300)
        .background(.background, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
    }
}

struct PostWarningControl: View {
    @Binding var warning: PostWarning

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $warning.enabled) {
                Label(L10n.text("warning.sensitive"), systemImage: "eye.slash")
                    .labelStyle(.titleAndIcon)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .accessibilityIdentifier("post-warning-toggle")
            if warning.enabled {
                Text(L10n.text("warning.explanation"))
                    .font(.footnote).foregroundStyle(.secondary)
                TextField(L10n.text("warning.reason"), text: $warning.reason, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("post-warning-reason")
                HStack(alignment: .firstTextBaseline) {
                    if !warning.isValid {
                        Text(L10n.text("warning.tooLong")).foregroundStyle(.red)
                    }
                    Spacer()
                    Text(verbatim: "\(warning.length) / \(PostWarning.limit)")
                        .monospacedDigit().foregroundStyle(warning.isValid ? Color.secondary : Color.red)
                        .fixedSize()
                }
                .font(.caption)
            }
        }
        .font(.subheadline)
    }
}
