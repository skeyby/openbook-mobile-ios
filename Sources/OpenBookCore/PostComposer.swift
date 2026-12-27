import Foundation
import Observation

public enum PostVisibility: String, CaseIterable, Identifiable, Codable, Sendable {
    case `public`, unlisted, followers
    public var id: String { rawValue }
    public var title: String {
        switch self { case .public: L10n.text("visibility.public"); case .unlisted: L10n.text("visibility.unlisted"); case .followers: L10n.text("visibility.followers") }
    }
}

public struct PostCoordinates: Encodable, Equatable, Sendable {
    public let locationLatitude: Double
    public let locationLongitude: Double

    public init?(latitude: Double, longitude: Double) {
        guard (-90.0...90.0).contains(latitude), (-180.0...180.0).contains(longitude) else { return nil }
        locationLatitude = latitude
        locationLongitude = longitude
    }
}

public struct PostWarning: Sendable {
    public static let limit = 255
    public var enabled: Bool
    public var reason: String

    public init(enabled: Bool = false, reason: String = "") {
        self.enabled = enabled
        self.reason = reason
    }

    init(_ post: Post) {
        self.init(enabled: post.postCW, reason: post.postCWText ?? "")
    }

    public var length: Int { trimmed.unicodeScalars.count }
    public var isValid: Bool { !enabled || length <= Self.limit }
    var trimmed: String { reason.trimmingCharacters(in: .whitespacesAndNewlines) }

    func validatedReason() throws -> String? {
        guard isValid else { throw OpenBookError.message(L10n.text("warning.tooLong")) }
        return enabled && !trimmed.isEmpty ? trimmed : nil
    }

    func differs(from post: Post) -> Bool {
        enabled != post.postCW || (enabled && trimmed != PostWarning(post).trimmed)
    }
}

public struct NewPost: Encodable, Sendable {
    public struct Attributes: Encodable, Sendable {
        public let postLocation: PostCoordinates
    }

    public let postContent: String
    public let postVisibility: PostVisibility
    public let postCW: Bool?
    public let postCWText: String?
    public let postAttachments: [NewPostAttachment]?
    public let postAttributes: Attributes?
    public let postGenerator: PostGenerator?
    public let postQuotedPostId: String?

    public init(content: String, visibility: PostVisibility, attachments: [NewPostAttachment]? = nil,
                location: PostCoordinates? = nil, generator: PostGenerator? = nil, quotedPostID: UUID? = nil,
                warning: PostWarning = PostWarning()) throws {
        let hasText = !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasText || (content.isEmpty && !(attachments?.isEmpty ?? true)) else {
            throw OpenBookError.message(L10n.text("composer.required"))
        }
        postContent = content
        postVisibility = visibility
        postCW = warning.enabled ? true : nil
        postCWText = try warning.validatedReason()
        postAttachments = attachments
        postGenerator = generator
        postQuotedPostId = quotedPostID?.uuidString.lowercased()
        postAttributes = location.map { Attributes(postLocation: $0) }
    }
}

public struct PostCreation: Sendable {
    /// HTTP 201 confirms publication even if a newer representation cannot be decoded.
    public let post: Post?
    public let wasDeferred: Bool
    public let deferredPublication: PostPublication?
    public let monitorID: String?
    public init(post: Post?, wasDeferred: Bool = false, deferredPublication: PostPublication? = nil, monitorID: String? = nil) {
        self.post = post; self.wasDeferred = wasDeferred; self.deferredPublication = deferredPublication; self.monitorID = monitorID
    }
}

public enum PostCreationError: LocalizedError, Sendable {
    case uncertain(String)
    public var errorDescription: String? {
        switch self {
        case .uncertain(let detail):
            L10n.text("composer.unconfirmed", detail)
        }
    }
}

/// One instance per submission so late delegate callbacks cannot affect a retry.
@MainActor @Observable
public final class PostUploadProgress {
    /// nil while preparing, 100 while waiting for server confirmation.
    public private(set) var percent: Int?

    func record(sent: Int64, total: Int64) {
        guard total > 0, sent >= 0 else { return }
        let value = sent >= total ? 100 : min(99, Int(Double(sent) * 100 / Double(total)))
        if value > (percent ?? -1) { percent = value }
    }
}

@MainActor @Observable
public final class PostComposer {
    public private(set) var draft = MarkdownDraft([])
    public var content: String {
        get { serializedContent }
        set { setDraft(MarkdownDraft([.init(newValue)])) }
    }
    private var serializedContent = ""

    public func setDraft(_ value: MarkdownDraft) {
        draft = value
        serializedContent = value.markdown
    }

    public var visibility: PostVisibility = .public
    public var warning = PostWarning()
    public var isImporting = false
    public private(set) var attachments: [DraftAttachment] = []
    public private(set) var quotedPost: Post?

    public func setQuote(_ post: Post?) {
        guard !isBusy, !uncertain, publication == nil, post?.canQuote != false else { return }
        quotedPost = post
        errorMessage = nil
    }

    public private(set) var location: PostCoordinates?
    public private(set) var uploadLimits: InstanceUploadLimits?
    public func setUploadLimits(_ limits: InstanceUploadLimits?) { uploadLimits = limits }
    public var requestByteCount: Int64? {
        guard let draft = try? makeDraft(files: attachments) else { return nil }
        if attachments.isEmpty { return try? Int64(JSONEncoder().encode(draft).count) }
        return try? MultipartPost.bodyByteCount(draft: draft, files: attachments)
    }
    public var preflightError: String? {
        guard !attachments.isEmpty || uploadLimits?.maxRequestBytes != nil else { return nil }
        guard let draft = try? makeDraft(files: attachments) else { return nil }
        do { try validate(files: attachments, draft: draft, limits: uploadLimits); return nil }
        catch { return error.localizedDescription }
    }
    public private(set) var isSubmitting = false
    public private(set) var uploadProgress: PostUploadProgress?
    public private(set) var errorMessage: String?
    public private(set) var uncertain = false
    public private(set) var publication: PostCreation?
    @ObservationIgnored private let api: APIClient

    private let generator: PostGenerator?

    public init(api: APIClient = APIClient(), generator: PostGenerator? = nil) {
        self.api = api
        self.generator = generator
    }

    public var hasDraft: Bool {
        !content.isEmpty || !attachments.isEmpty || location != nil || quotedPost != nil || warning.enabled || !warning.reason.isEmpty
    }
    public var isBusy: Bool { isSubmitting || isImporting }
    public var canSubmit: Bool {
        !isBusy && !uncertain && publication == nil && warning.isValid &&
            (!content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (content.isEmpty && !attachments.isEmpty)) &&
            attachments.allSatisfy { $0.altText.unicodeScalars.count <= 1000 } && preflightError == nil
    }
    @discardableResult public func add(_ attachment: DraftAttachment) -> Bool {
        guard !isSubmitting, !uncertain, publication == nil, !attachments.contains(where: { $0.id == attachment.id }) else { return false }
        let candidates = attachments + [attachment]
        do {
            guard let uploadLimits else { throw OpenBookError.message(L10n.text("attachments.noLimits")) }
            try uploadLimits.validate(files: candidates)
            if let draft = try? makeDraft(files: candidates) {
                try uploadLimits.validate(requestBytes: MultipartPost.bodyByteCount(draft: draft, files: candidates))
            }
            attachments = candidates; errorMessage = nil
            return true
        } catch { errorMessage = error.localizedDescription; return false }
    }
    public func removeAttachment(id: UUID) {
        guard !isBusy, !uncertain else { return }
        attachments.removeAll { $0.id == id }; errorMessage = nil
    }
    public func setAltText(id: UUID, text: String) {
        guard !isBusy, !uncertain, let index = attachments.firstIndex(where: { $0.id == id }) else { return }
        attachments[index].altText = text
    }
    public func moveAttachment(id: UUID, offset: Int) {
        guard !isBusy, !uncertain, let index = attachments.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard attachments.indices.contains(target) else { return }
        attachments.swapAt(index, target)
    }

    public func setLocation(_ value: PostCoordinates?) {
        guard !isSubmitting, !uncertain, publication == nil else { return }
        location = value
        errorMessage = nil
    }

    public func submit(refreshLimits: (() async throws -> InstanceUploadLimits?)? = nil, credentials: () async throws -> Credentials) async -> PostCreation? {
        guard canSubmit else { return nil }
        isSubmitting = true
        errorMessage = nil
        uploadProgress = attachments.isEmpty ? nil : PostUploadProgress()
        defer {
            uploadProgress = nil
            isSubmitting = false
        }
        do {
            let files = attachments
            let draft = try makeDraft(files: files)
            if !files.isEmpty {
                if let refreshLimits { uploadLimits = try await refreshLimits() }
            }
            try Task.checkCancellation()
            try validate(files: files, draft: draft, limits: uploadLimits)
            let credentials = try await credentials()
            try Task.checkCancellation()
            let result = try await api.createPost(draft, files: files, limits: uploadLimits, credentials: credentials, progress: uploadProgress)
            publication = result
            return result
        } catch is CancellationError {
            // Once the POST starts, APIClient wraps cancellation in PostCreationError.
            // Cancelling preparation simply returns the user to the intact draft.
            return nil
        } catch {
            uncertain = error is PostCreationError
            errorMessage = error.localizedDescription
            return nil
        }
    }

    private func makeDraft(files: [DraftAttachment]) throws -> NewPost {
        let metadata = try files.enumerated().map { try NewPostAttachment(filePart: "attachment\($0.offset + 1)", altText: $0.element.altText) }
        return try NewPost(content: content, visibility: visibility, attachments: files.isEmpty ? nil : metadata,
                           location: location, generator: generator,
                           quotedPostID: quotedPost.flatMap { UUID(uuidString: $0.id) }, warning: warning)
    }
    private func validate(files: [DraftAttachment], draft: NewPost, limits: InstanceUploadLimits?) throws {
        if files.isEmpty {
            try limits?.validate(requestBytes: Int64(JSONEncoder().encode(draft).count))
            return
        }
        guard let limits else { throw OpenBookError.message(L10n.text("attachments.noLimits")) }
        try limits.validate(files: files)
        try limits.validate(requestBytes: MultipartPost.bodyByteCount(draft: draft, files: files))
    }

    /// Only after an explicit user decision: POST has no idempotency guarantee.
    public func allowAnotherAttempt() {
        guard !isSubmitting, uncertain else { return }
        uncertain = false
        errorMessage = nil
    }

    public func reset() {
        guard !isBusy else { return }
        content = ""; visibility = .public; warning = PostWarning(); attachments = []; location = nil; quotedPost = nil
        errorMessage = nil; uncertain = false; publication = nil
    }
}
