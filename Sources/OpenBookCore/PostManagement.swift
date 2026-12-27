import Foundation
import Observation

public struct PatchPost: Encodable, Sendable {
    public let postContent: String?
    public let postVisibility: PostVisibility?
    public let postCW: Bool?
    public let postCWText: String?

    public init(content: String? = nil, visibility: PostVisibility? = nil,
                warning: Bool? = nil, reason: String? = nil) throws {
        guard content != nil || visibility != nil || warning != nil || reason != nil else {
            throw OpenBookError.message(L10n.text("edit.unchanged"))
        }
        if let content, content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw OpenBookError.message(L10n.text("post.empty"))
        }
        postContent = content
        postVisibility = visibility
        postCW = warning
        // An empty string explicitly clears a previous reason while keeping the warning.
        if warning != false, let reason {
            postCWText = try PostWarning(enabled: true, reason: reason).validatedReason() ?? ""
        } else {
            postCWText = nil
        }
    }
}

/// Session-only overlays prevent old feed responses from undoing confirmed changes.
@MainActor @Observable
public final class PostManagement {
    public private(set) var updates: [String: Post] = [:]
    public private(set) var deleted: Set<String> = []
    public private(set) var pending: Set<String> = []
    public private(set) var errors: [String: String] = [:]
    public private(set) var revision = 0
    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private var generation = 0

    public init(api: APIClient = APIClient()) { self.api = api }
    public func current(_ post: Post) -> Post? {
        guard !deleted.contains(post.id) else { return nil }
        return (updates[post.id] ?? post).preservingFeedContext(of: post)
    }
    public func currentQuotablePost(_ post: Post) -> Post? {
        guard let value = current(post), value.canQuote else { return nil }
        return value
    }

    public func ingest(_ posts: [Post], ifRevision expected: Int) {
        guard expected == revision else { return }
        for post in posts where updates[post.id] != nil && !pending.contains(post.id) {
            updates[post.id] = post
        }
    }
    public func reset() {
        generation += 1; revision += 1
        updates = [:]; deleted = []; pending = []; errors = [:]
    }

    public func edit(post: Post, patch: PatchPost, currentPersonID: String?, credentials: () async throws -> Credentials) async -> Post? {
        guard post.isOwned(by: currentPersonID), !pending.contains(post.id), !deleted.contains(post.id) else { return nil }
        let session = generation
        pending.insert(post.id); errors[post.id] = nil; revision += 1
        defer { if session == generation { pending.remove(post.id) } }
        do {
            let credentials = try await credentials()
            try Task.checkCancellation()
            guard session == generation else { return nil }
            let updated = try await api.editPost(id: post.id, patch: patch, credentials: credentials)
            guard session == generation else { return nil }
            updates[post.id] = updated
            revision += 1
            return updated
        } catch {
            guard session == generation else { return nil }
            if case OpenBookError.http(409, _) = error {
                errors[post.id] = L10n.text("post.editUnsupported")
            } else { errors[post.id] = L10n.text("post.saveUncertain", error.localizedDescription) }
            return nil
        }
    }

    public func delete(post: Post, currentPersonID: String?, credentials: () async throws -> Credentials) async -> Bool {
        guard post.isOwned(by: currentPersonID), !pending.contains(post.id), !deleted.contains(post.id) else { return false }
        let session = generation
        pending.insert(post.id); errors[post.id] = nil; revision += 1
        defer { if session == generation { pending.remove(post.id) } }
        do {
            let credentials = try await credentials()
            try Task.checkCancellation()
            guard session == generation else { return false }
            try await api.deletePost(id: post.id, credentials: credentials)
            guard session == generation else { return false }
            deleted.insert(post.id); updates[post.id] = nil; revision += 1
            return true
        } catch {
            if session == generation { errors[post.id] = L10n.text("post.deleteUncertain", error.localizedDescription) }
            return false
        }
    }
}

@MainActor @Observable
public final class PostEditor: Identifiable {
    public let id: String
    public var content = ""
    public var visibility: PostVisibility = .public
    public var warning = PostWarning()
    public private(set) var original: Post?
    public private(set) var isLoading = false
    public private(set) var isSaving = false
    public private(set) var requiresReload = false
    public private(set) var errorMessage: String?
    @ObservationIgnored private let currentPersonID: String
    @ObservationIgnored private let api: APIClient

    public init(postID: String, currentPersonID: String, api: APIClient = APIClient()) {
        id = postID; self.currentPersonID = currentPersonID; self.api = api
    }
    public var hasChanges: Bool {
        guard let original else { return false }
        return content != original.postContent || visibility.rawValue != original.postVisibility || warning.differs(from: original)
    }
    public var canSave: Bool {
        guard let original, !warning.differs(from: original) || warning.isValid else { return false }
        return hasChanges && !isLoading && !isSaving && !requiresReload &&
            !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func load(credentials: () async throws -> Credentials) async {
        guard !isLoading, !isSaving else { return }
        isLoading = true; errorMessage = nil
        defer { isLoading = false }
        do {
            let credentials = try await credentials()
            try Task.checkCancellation()
            let post = try await api.post(id: id, credentials: credentials)
            try Task.checkCancellation()
            guard post.isOwned(by: currentPersonID) else { throw OpenBookError.message(L10n.text("post.ownerOnly")) }
            guard post.supportsBasicEditing, let audience = PostVisibility(rawValue: post.postVisibility) else {
                throw OpenBookError.message(L10n.text("post.editDisabled"))
            }
            original = post; content = post.postContent; visibility = audience
            warning = PostWarning(post)
            requiresReload = false
        } catch {
            requiresReload = true
            errorMessage = error.localizedDescription
        }
    }

    public func save(using management: PostManagement, credentials: () async throws -> Credentials) async -> Bool {
        guard canSave, let original else { return false }
        isSaving = true; errorMessage = nil
        defer { isSaving = false }
        do {
            let reasonChanged = warning.enabled && warning.trimmed != PostWarning(original).trimmed
            let patch = try PatchPost(content: content == original.postContent ? nil : content,
                                      visibility: visibility.rawValue == original.postVisibility ? nil : visibility,
                                      warning: warning.enabled == original.postCW ? nil : warning.enabled,
                                      reason: reasonChanged ? warning.trimmed : nil)
            if let updated = await management.edit(post: original, patch: patch, currentPersonID: currentPersonID, credentials: credentials) {
                self.original = updated
                content = updated.postContent
                warning = PostWarning(updated)
                visibility = PostVisibility(rawValue: updated.postVisibility) ?? visibility
                return true
            }
            requiresReload = true
            errorMessage = management.errors[original.id] ?? L10n.text("post.saveFailed")
        } catch { errorMessage = error.localizedDescription }
        return false
    }
}
