import Foundation

/// Controlled errors only: never retain an OAuth error_description or raw response.
public enum OAuthTokenError: Error, LocalizedError, Sendable {
    case invalidGrant, invalidClient, unauthorizedClient, authenticationRejected, reauthenticationRequired

    public var errorDescription: String? {
        L10n.text("auth.invalidSession")
    }
}

/// Serializes refresh and prevents terminal failures or stale tasks from reusing a session.
@MainActor
public final class CredentialRenewal {
    public private(set) var requiresReauthentication = false
    private var generation = 0
    private var active: (id: UUID, task: Task<Credentials, Error>)?
    private var unsaved: Credentials?

    static let refreshLeeway: TimeInterval = 60

    public init() { }

    public func reset() {
        generation += 1
        active?.task.cancel()
        active = nil
        unsaved = nil
        requiresReauthentication = false
    }

    public func authorized(current stored: Credentials, now: Date = Date(), minimumValidity: TimeInterval = 0,
                           refresh: @escaping @MainActor (Credentials) async throws -> Credentials,
                           save: @escaping @MainActor (Credentials) throws -> Void,
                           invalidate: @escaping @MainActor (OAuthTokenError) throws -> Void) async throws -> Credentials {
        guard !requiresReauthentication else { throw OAuthTokenError.reauthenticationRequired }
        if let active { return try await active.task.value }
        let current: Credentials
        if let unsaved {
            try save(unsaved)
            self.unsaved = nil
            if unsaved.expiresAt > now { return unsaved }
            current = unsaved
        } else { current = stored }
        // A token-bound operation may need more time than a normal request.
        // Never invalidate a still usable non-renewable session just to extend it.
        let extra = current.refreshToken == nil ? 0 : max(0, minimumValidity)
        if current.expiresAt > now.addingTimeInterval(Self.refreshLeeway + extra) { return current }
        guard current.refreshToken != nil else {
            requiresReauthentication = true
            try invalidate(.reauthenticationRequired)
            throw OAuthTokenError.reauthenticationRequired
        }
        let session = generation
        let id = UUID()
        let task = Task {
            let renewed: Credentials
            do {
                renewed = try await refresh(current)
            } catch {
                guard session == self.generation else { throw CancellationError() }
                if let reason = error as? OAuthTokenError {
                    // Latch before storage work, even if Keychain removal itself fails.
                    self.requiresReauthentication = true
                    try invalidate(reason)
                }
                throw error
            }
            try Task.checkCancellation()
            guard session == self.generation else { throw CancellationError() }
            // Rotation has already happened. Retry storage before another refresh.
            self.unsaved = renewed
            try save(renewed)
            self.unsaved = nil
            return renewed
        }
        active = (id, task)
        defer { if active?.id == id { active = nil } }
        return try await task.value
    }
}
