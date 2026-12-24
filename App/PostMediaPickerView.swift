import SwiftUI
#if os(iOS)
import PhotosUI
import CoreTransferable
#endif
import UniformTypeIdentifiers
import ImageIO
import AVKit
import OpenBookCore

#if os(iOS)
private struct PickedPostMedia: Transferable, Sendable {
    let file: DraftMediaFile
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in try receive(received.file) }
        FileRepresentation(importedContentType: .movie) { received in try receive(received.file) }
    }
    nonisolated private static func receive(_ url: URL) throws -> Self {
        let imageType = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceGetType($0) }.flatMap { UTType($0 as String) }
        guard let type = imageType ?? UTType(filenameExtension: url.pathExtension),
              type.conforms(to: .image) || type.conforms(to: .movie), let mime = type.preferredMIMEType else {
            throw OpenBookError.message(L10n.text("media.unknown"))
        }
        return Self(file: try DraftMediaFile(copying: url, mimeType: mime))
    }
}
#endif

struct PostMediaPickerView: View {
    @EnvironmentObject private var store: AppStore
    @Bindable var composer: PostComposer
    #if os(iOS)
    @State private var selection: [PhotosPickerItem] = []
    #endif
    @State private var showLimits = false
    @State private var isPickingFiles = false
    @State private var importError: String?
    @State private var importTask: Task<Void, Never>?
    @State private var preview: DraftMediaFile?

    private var remaining: Int { max(0, (composer.uploadLimits?.maxAttachmentsPerPost ?? 0) - composer.attachments.count) }
    private var canAdd: Bool {
        !composer.isBusy && !composer.uncertain && composer.publication == nil && remaining > 0
    }

    private var fileTypes: [UTType] {
        guard let limits = composer.uploadLimits else { return [] }
        var types: [UTType] = limits.allowsAudio ? [.audio] : []
        #if os(macOS)
        if limits.allowsImages { types.append(.image) }
        if limits.allowsVideo { types.append(contentsOf: [.movie, .video]) }
        #endif
        return types
    }

    #if os(iOS)
    private var filter: PHPickerFilter {
        guard let limits = composer.uploadLimits else { return .images }
        if !limits.allowsVideo { return .images }
        if !limits.allowsImages { return .videos }
        return .any(of: [.images, .videos])
    }
    private var pickerTitle: String {
        guard let limits = composer.uploadLimits else { return L10n.text("media.photoVideo") }
        return limits.allowsVideo ? (limits.allowsImages ? L10n.text("media.photoVideo") : L10n.text("media.video")) : L10n.text("media.photo")
    }
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Text(L10n.text("attachments.title"))
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if let limits = composer.uploadLimits, limits.allowsMedia {
                    Button { showLimits = true } label: {
                        Image(systemName: "info.circle")
                            .font(.subheadline)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(L10n.text("attachments.limits"))
                    .help(L10n.text("attachments.limits"))
                    .popover(isPresented: $showLimits) {
                        ViewThatFits(in: .vertical) {
                            limitsPanel(limits)
                            ScrollView { limitsPanel(limits) }
                        }
                        .frame(idealWidth: 320, maxWidth: 340, maxHeight: 340)
                        #if os(iOS)
                        .presentationCompactAdaptation(.popover)
                        #endif
                    }
                    Spacer()
                    Text(L10n.text("attachments.counter", composer.attachments.count, limits.maxAttachmentsPerPost))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(L10n.text("attachments.limitCount", composer.attachments.count, limits.maxAttachmentsPerPost))
                }
            }
            if let limits = composer.uploadLimits, limits.allowsMedia {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { pickerButtons }
                    VStack(spacing: 8) { pickerButtons }
                }
                .font(.subheadline.weight(.medium))
                .buttonStyle(.bordered)
                .buttonBorderShape(.roundedRectangle(radius: 12))
                .disabled(!canAdd)
            } else if store.instanceMetadataError != nil {
                Text(L10n.text("attachments.checkFailed"))
                    .font(.footnote).foregroundStyle(.secondary)
                Button(L10n.text("action.retry"), action: reloadLimits)
                    .font(.footnote).disabled(composer.isBusy)
            } else if store.instanceMetadata == nil {
                ProgressView(L10n.text("attachments.checking"))
                    .controlSize(.small).font(.footnote)
            } else {
                Text(L10n.text("attachments.unsupported"))
                    .font(.footnote).foregroundStyle(.secondary)
                Button(L10n.text("attachments.refresh"), action: reloadLimits)
                    .font(.footnote).disabled(composer.isBusy)
            }
            if composer.isImporting {
                HStack {
                    ProgressView(L10n.text("attachments.preparing"))
                    Button(L10n.text("action.stop")) { importTask?.cancel() }
                }
            }
            if let importError, importError != composer.errorMessage {
                Label(importError, systemImage: "exclamationmark.circle")
                    .font(.footnote).foregroundStyle(.red)
            }
            ForEach(Array(composer.attachments.enumerated()), id: \.element.id) { index, attachment in
                attachmentRow(attachment, at: index)
            }
        }
        .fileImporter(isPresented: $isPickingFiles, allowedContentTypes: fileTypes, allowsMultipleSelection: true,
                      onCompletion: importFiles)
        #if os(iOS)
        .onChange(of: selection) { _, items in
            guard !items.isEmpty else { return }
            selection = []
            importItems(items) { item, _, _ in
                guard let picked = try await item.loadTransferable(type: PickedPostMedia.self) else {
                    throw OpenBookError.message(L10n.text("attachments.importFailed"))
                }
                return picked.file
            }
        }
        #endif
        .onDisappear { importTask?.cancel() }
        .sheet(item: $preview) { DraftMediaPreview(file: $0) }
    }

    @ViewBuilder
    private var pickerButtons: some View {
        #if os(iOS)
        let title = pickerTitle
        PhotosPicker(selection: $selection, maxSelectionCount: max(1, remaining), selectionBehavior: .ordered,
                     matching: filter, preferredItemEncoding: .compatible) {
            Self.pickerLabel(title, icon: "photo.on.rectangle")
        }
        #endif
        if !fileTypes.isEmpty {
            Button {
                isPickingFiles = true
            } label: {
                #if os(iOS)
                Self.pickerLabel(L10n.text("media.audio"), icon: "waveform")
                    .accessibilityLabel(L10n.text("attachments.audio"))
                #else
                Self.pickerLabel(L10n.text("attachments.add"), icon: "paperclip")
                #endif
            }
        }
    }

    nonisolated private static func pickerLabel(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .labelStyle(.titleAndIcon)
            .frame(maxWidth: .infinity, minHeight: 30)
    }

    private func limitsPanel(_ limits: InstanceUploadLimits) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.text("attachments.limits")).font(.headline)
                Spacer()
                Button(L10n.text("action.done")) { showLimits = false }
            }
            uploadDetails(limits)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button(L10n.text("attachments.refreshLimits"), action: reloadLimits)
                .font(.subheadline.weight(.medium))
                .disabled(composer.isBusy)
        }
        .padding()
    }

    private func uploadDetails(_ limits: InstanceUploadLimits) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if limits.allowsImages {
                Text(L10n.text("attachments.fileLimit", InstanceUploadLimits.describe(limits.maxAttachmentBytes)))
            }
            if limits.allowsVideo, let videoBytes = limits.maxVideoAttachmentBytes {
                Text(L10n.text("attachments.videoLimit", InstanceUploadLimits.describe(videoBytes)))
            } else {
                Text(L10n.text("attachments.noVideo"))
            }
            if let bytes = composer.requestByteCount, let maximum = limits.maxRequestBytes {
                Text(L10n.text("attachments.totalLimit", InstanceUploadLimits.describe(bytes), InstanceUploadLimits.describe(maximum)))
            } else if let maximum = limits.maxRequestBytes {
                Text(L10n.text("attachments.totalMax", InstanceUploadLimits.describe(maximum)))
            } else if let bytes = composer.requestByteCount {
                Text(L10n.text("attachments.total", InstanceUploadLimits.describe(bytes)))
            }
            if store.instanceMetadataError != nil {
                Text(L10n.text("attachments.stale"))
            }
        }
    }

    private func attachmentRow(_ attachment: DraftAttachment, at index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button { preview = attachment.file } label: {
                    DraftMediaThumbnail(file: attachment.file)
                        .frame(width: 48, height: 48)
                        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text("attachment.previewIndex", index + 1))
                VStack(alignment: .leading, spacing: 3) {
                    Text(attachment.file.mediaTitle).font(.subheadline.weight(.semibold))
                    Text(ByteCountFormatter.string(fromByteCount: Int64(attachment.file.byteCount), countStyle: .file))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button(L10n.text("attachment.earlier"), systemImage: "arrow.up") {
                        composer.moveAttachment(id: attachment.id, offset: -1)
                    }
                    .disabled(index == 0)
                    Button(L10n.text("attachment.later"), systemImage: "arrow.down") {
                        composer.moveAttachment(id: attachment.id, offset: 1)
                    }
                    .disabled(index == composer.attachments.count - 1)
                    Divider()
                    Button(L10n.text("attachment.remove"), systemImage: "trash", role: .destructive) {
                        composer.removeAttachment(id: attachment.id)
                        importError = nil
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .imageScale(.large)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(L10n.text("attachment.actions", index + 1))
            }
            TextField(L10n.text("attachment.alt"), text: Binding(
                get: { composer.attachments.first { $0.id == attachment.id }?.altText ?? "" },
                set: { composer.setAltText(id: attachment.id, text: $0) }), axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(L10n.text("attachment.altIndex", index + 1))
            if attachment.altText.unicodeScalars.count > 1000 {
                Text(L10n.text("attachment.altLimit"))
                    .font(.caption).foregroundStyle(.red)
            }
        }
        .padding(12)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
        .disabled(composer.isBusy || composer.uncertain)
    }

    private func reloadLimits() {
        Task { await store.loadInstanceMetadata() }
    }

    private func importFiles(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            let types = fileTypes
            importItems(urls) { url, limits, position in
                try await SelectedMediaFile.copy(url, types: types, limits: limits, position: position)
            }
        case .failure(let error):
            importError = error.localizedDescription
        }
    }

    private func importItems<Item: Sendable>(_ items: [Item],
                                             load: @escaping @MainActor (Item, InstanceUploadLimits, Int) async throws -> DraftMediaFile) {
        guard !items.isEmpty, canAdd else { return }
        composer.isImporting = true
        importError = nil
        importTask = Task {
            defer { composer.isImporting = false; importTask = nil }
            for item in items {
                do {
                    try Task.checkCancellation()
                    guard let limits = composer.uploadLimits, remaining > 0 else {
                        importError = L10n.text("attachments.full")
                        break
                    }
                    let file = try await load(item, limits, composer.attachments.count + 1)
                    try Task.checkCancellation()
                    if !composer.add(DraftAttachment(file: file)) { importError = composer.errorMessage }
                } catch {
                    if Task.isCancelled { break }
                    importError = error.localizedDescription
                }
            }
        }
    }
}

private final class SelectedMediaFile: @unchecked Sendable {
    // Coordination runs on one worker. Foundation permits cancel() from another thread.
    private let coordinator = NSFileCoordinator()

    static func copy(_ url: URL, types: [UTType], limits: InstanceUploadLimits, position: Int) async throws -> DraftMediaFile {
        let selection = SelectedMediaFile()
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            var coordinationError: NSError?
            var result: Result<DraftMediaFile, Error>?
            try Task.checkCancellation()
            selection.coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { file in
                result = Result {
                    try Task.checkCancellation()
                    let info = try file.resourceValues(forKeys: [.contentTypeKey, .isRegularFileKey, .fileSizeKey])
                    guard info.isRegularFile == true, let size = info.fileSize, size > 0 else {
                        throw OpenBookError.message(L10n.text("attachment.empty"))
                    }
                    let candidates = [info.contentType, UTType(filenameExtension: file.pathExtension)].compactMap { $0 }
                    guard let type = candidates.first(where: { candidate in types.contains(where: candidate.conforms(to:)) }),
                          let mime = type.preferredMIMEType else {
                        throw OpenBookError.message(L10n.text("attachment.unsupported"))
                    }
                    try limits.validateFile(mimeType: mime, byteCount: Int64(size), position: position)
                    return try DraftMediaFile(copying: file, mimeType: mime)
                }
            }
            try Task.checkCancellation()
            if let coordinationError { throw coordinationError }
            guard let result else { throw OpenBookError.message(L10n.text("attachment.unreadable")) }
            return try result.get()
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
            selection.coordinator.cancel()
        }
    }
}

private extension DraftMediaFile {
    var mediaTitle: String {
        if mimeType.hasPrefix("video/") { return L10n.text("media.video") }
        if mimeType.hasPrefix("audio/") { return L10n.text("media.audio") }
        return L10n.text("media.photo")
    }

    var mediaIcon: String {
        if mimeType.hasPrefix("video/") { return "play.rectangle.fill" }
        if mimeType.hasPrefix("audio/") { return "waveform" }
        return "photo"
    }
}

private struct DraftMediaThumbnail: View {
    let file: DraftMediaFile
    var maxPixels = 160
    @State private var image: CGImage?
    var body: some View {
        Group {
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
            else { Image(systemName: file.mediaIcon).font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true) }
        }.task(id: file.id) {
            if file.mimeType.hasPrefix("image/"), let source = CGImageSourceCreateWithURL(file.url as CFURL, nil) {
                image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixels
                ] as CFDictionary)
            }
        }
    }
}

private struct DraftMediaPreview: View {
    let file: DraftMediaFile
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer
    init(file: DraftMediaFile) {
        self.file = file
        _player = State(initialValue: file.mimeType.hasPrefix("image/") ? AVPlayer() : AVPlayer(url: file.url))
    }
    var body: some View {
        NavigationStack {
            Group {
                if file.mimeType.hasPrefix("image/") { DraftMediaThumbnail(file: file, maxPixels: 2048) }
                else { VideoPlayer(player: player) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(L10n.text("attachment.preview"))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L10n.text("action.close")) { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 300)
        #endif
        .onDisappear { player.pause() }
    }
}
