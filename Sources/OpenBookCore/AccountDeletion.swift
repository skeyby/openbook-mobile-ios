import Foundation
import Observation

enum DeletionFailure: Error {
    case unavailable, unauthorized, forbidden, conflict, administrator, invalidCode, limited, unconfirmed
}

/// One flow per authenticated session, shared across windows. The code stays in the view.
@MainActor @Observable
public final class AccountDeletion {
    nonisolated public static let lifetime: TimeInterval = 600

    public struct Challenge: Identifiable {
        public let id = UUID()
        public let expiresAt: Date
        fileprivate let token: String
        fileprivate let origin: URL
    }

    public private(set) var challenge: Challenge?
    public private(set) var busy = false
    @ObservationIgnored private var credentialRevision = 0
    public private(set) var message: String?
    public private(set) var unavailable = false
    public private(set) var authenticationRejected = false
    public private(set) var uncertain = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private let now: () -> Date

    public init(api: APIClient, now: @escaping () -> Date = Date.init) {
        self.api = api
        self.now = now
    }

    public func reset() {
        generation += 1
        challenge = nil
        message = nil
        busy = false
        unavailable = false
        authenticationRejected = false
        uncertain = false
    }

    nonisolated public static func valid(_ code: String) -> Bool {
        code.utf8.count == 8 && code.utf8.allSatisfy { (48...57).contains($0) }
    }

    public func credentialsChanged() {
        credentialRevision += 1
        guard challenge != nil else { return }
        challenge = nil
        message = L10n.text("deletion.renewed")
    }

    public func requestCode(credentials: () async throws -> Credentials) async {
        guard !busy, !unavailable, !authenticationRejected else { return }
        let session = generation
        busy = true
        message = nil
        defer { if session == generation { busy = false } }
        var dispatched = false
        do {
            let auth = try await credentials()
            guard session == generation, !Task.isCancelled else { return }
            let revision = credentialRevision
            dispatched = true
            let deadline = min(now().addingTimeInterval(Self.lifetime),
                               auth.expiresAt.addingTimeInterval(-CredentialRenewal.refreshLeeway))
            guard deadline > now() else {
                message = L10n.text("deletion.auth")
                return
            }
            try await api.requestDeletionCode(credentials: auth)
            guard session == generation else { return }
            guard revision == credentialRevision else {
                message = L10n.text("deletion.renewed")
                return
            }
            challenge = Challenge(expiresAt: deadline, token: auth.accessToken, origin: auth.instance.origin)
            uncertain = false
        } catch {
            guard session == generation else { return }
            if dispatched { failure(error, deleting: false) }
            else { message = L10n.text("deletion.auth") }
        }
    }

    /// True only for a confirmed deletion of this session. Never replay a POST.
    public func confirm(code: String, challengeID: UUID, credentials: () async throws -> Credentials) async -> Bool {
        guard !busy, let current = challenge, current.id == challengeID, Self.valid(code) else { return false }
        guard now() < current.expiresAt else {
            message = L10n.text("deletion.expired")
            return false
        }
        let session = generation
        busy = true
        message = nil
        defer { if session == generation { busy = false } }
        var dispatched = false
        do {
            let auth = try await credentials()
            guard session == generation, !Task.isCancelled, challenge?.id == challengeID else { return false }
            guard current.token == auth.accessToken, current.origin == auth.instance.origin else {
                credentialsChanged()
                return false
            }
            guard now() < current.expiresAt else {
                message = L10n.text("deletion.expired")
                return false
            }
            dispatched = true
            try await api.deleteAccount(code: code, credentials: auth)
            guard session == generation else { return false }
            challenge = nil
            return true
        } catch {
            guard session == generation else { return false }
            if dispatched { failure(error, deleting: true) }
            else { message = L10n.text("deletion.auth") }
            return false
        }
    }

    private func failure(_ error: Error, deleting: Bool) {
        switch error as? DeletionFailure {
        case .unavailable:
            unavailable = true
            challenge = nil
            message = L10n.text("deletion.unavailable")
        case .unauthorized:
            authenticationRejected = true
            challenge = nil
            message = L10n.text("deletion.auth")
        case .forbidden: message = L10n.text("server.forbidden")
        case .conflict: message = L10n.text("deletion.conflict")
        case .administrator:
            challenge = nil
            message = L10n.text("deletion.admin")
        case .invalidCode: message = L10n.text("deletion.invalid")
        case .limited: message = L10n.text("deletion.limited")
        case .unconfirmed, nil:
            if deleting {
                challenge = nil
                uncertain = true
                message = L10n.text("deletion.uncertain")
            } else {
                message = L10n.text("deletion.sendError")
            }
        }
    }
}
