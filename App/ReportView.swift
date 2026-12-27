import OpenBookCore
import SwiftUI

struct ReportRequest: Identifiable {
    let id = UUID()
    let target: ReportTarget
    let session: Int
}

struct ReportMenu: View {
    @EnvironmentObject private var store: AppStore
    @Environment(AppNavigation.self) private var navigation
    let target: ReportTarget

    var body: some View {
        Menu {
            Button(L10n.text("report.action"), systemImage: "flag") {
                navigation.report = ReportRequest(target: target, session: store.sessionRevision)
            }
            if !store.blocks.unsupported {
                Divider()
                BlockButton(id: target.author.id, name: target.author.personName)
            }
        } label: {
            Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(target.commentID == nil ? L10n.text("post.actions") : L10n.text("comment.actions"))
        #if os(macOS)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        #endif
    }
}

private extension NewReport.Reason {
    var title: String {
        switch self {
        case .spam: L10n.text("report.spam")
        case .harassment: L10n.text("report.harassment")
        case .hate: L10n.text("report.hate")
        case .illegal: L10n.text("report.illegal")
        case .other: L10n.text("report.other")
        }
    }
}

struct ReportView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var reason: NewReport.Reason?
    @State private var details = ""
    @State private var sending = false
    @State private var confirmDiscard = false
    @State private var error: String?
    @FocusState private var editing: Bool
    let request: ReportRequest
    let submitted: () -> Void

    private var hasDraft: Bool { reason != nil || !details.isEmpty }
    private var count: Int { details.unicodeScalars.count }
    private var author: PersonReference { request.target.author }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            Avatar(url: author.personAvatar)
                            VStack(alignment: .leading, spacing: 2) {
                                if !author.personName.isEmpty { Text(author.personName).font(.headline) }
                                Text(author.handle).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        Text(L10n.text("report.intro")).font(.subheadline).foregroundStyle(.secondary)
                    }
                    reasons
                    detailsField
                }
                .padding(20)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) { submitBar }
            .navigationTitle(request.target.commentID == nil ? L10n.text("report.post") : L10n.text("report.comment"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { cancelButton }
            }
            #endif
            .confirmationDialog(L10n.text("draft.discardPrompt"), isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button(L10n.text("draft.discard"), role: .destructive) { dismiss() }
                Button(L10n.text("action.cancel"), role: .cancel) {}
            }
        }
        .tint(.indigo)
        .interactiveDismissDisabled(sending || hasDraft)
        #if os(macOS)
        .frame(width: 480, height: 550)
        .background(Color(nsColor: .windowBackgroundColor))
        #endif
    }

    private var reasons: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.text("report.reason")).font(.headline)
            VStack(spacing: 0) {
                ForEach(NewReport.Reason.allCases, id: \.self) { item in
                    if item != .spam { Divider().padding(.leading, 44) }
                    Button {
                        editing = false
                        reason = item
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: reason == item ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(reason == item ? Color.indigo : Color.secondary.opacity(0.55))
                                .accessibilityHidden(true)
                            Text(item.title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        #if os(iOS)
                        .frame(minHeight: 44)
                        #endif
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(reason == item ? .isSelected : [])
                }
            }
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
            .disabled(sending)
        }
    }

    private var detailsField: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.text("report.details")).font(.headline)
                Spacer()
                Text(verbatim: "\(count)/\(NewReport.limit)").font(.caption.monospacedDigit())
                    .foregroundStyle(count > NewReport.limit ? Color.red : Color.secondary)
            }
            TextField(L10n.text("report.placeholder"), text: $details, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(3...6)
                .focused($editing)
                .disabled(sending)
                .padding(12)
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
            Text(L10n.text("report.hint")).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var cancelButton: some View {
        Button(L10n.text("action.cancel")) {
            if hasDraft { confirmDiscard = true } else { dismiss() }
        }
        .disabled(sending)
    }

    private var submitBar: some View {
        VStack(spacing: 10) {
            if let message = count > NewReport.limit ? L10n.text("report.tooLong") : error {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.footnote).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                #if os(macOS)
                cancelButton.keyboardShortcut(.cancelAction)
                #endif
                Button(action: submit) {
                    HStack {
                        if sending { ProgressView().controlSize(.small) }
                        else { Image(systemName: "flag.fill") }
                        Text(L10n.text("report.submit")).fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    #if os(iOS)
                    .padding(.vertical, 6)
                    #endif
                }
                .buttonStyle(.borderedProminent)
                .disabled(reason == nil || count > NewReport.limit || sending)
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func submit() {
        guard let reason, !sending else { return }
        editing = false
        sending = true
        error = nil
        Task {
            defer { sending = false }
            do {
                let draft = try NewReport(reason: reason, details: details)
                try await store.submitReport(request.target, draft: draft, session: request.session)
                submitted()
            } catch {
                guard request.session == store.sessionRevision else { return }
                self.error = error.localizedDescription
            }
        }
    }
}
