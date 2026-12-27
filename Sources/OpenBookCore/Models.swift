import Foundation

/// Instance metadata and upload policy. Its URLs never replace the authenticated API origin.
public struct InstanceMetadata: Decodable, Sendable {
    public let instanceName: String
    public let instanceDomain: String
    public let instanceUrl: URL
    public let instanceDescription: String
    public let instanceIcon: URL?
    public let instanceContactPerson: PersonReference?
    public let instanceContactEmail: String?
    public let instanceRulesUrl: URL?
    public let instancePrivacyPolicyUrl: URL?
    public let instanceUploadLimits: InstanceUploadLimits?

    private enum CodingKeys: String, CodingKey {
        case instanceContactPerson, instanceContactEmail, instanceRulesUrl, instancePrivacyPolicyUrl
        case instanceName, instanceDomain, instanceUrl, instanceDescription, instanceIcon, instanceUploadLimits
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        instanceName = try values.decode(String.self, forKey: .instanceName)
        instanceDomain = try values.decode(String.self, forKey: .instanceDomain)
        instanceUrl = try values.decode(URL.self, forKey: .instanceUrl)
        instanceDescription = try values.decode(String.self, forKey: .instanceDescription)
        // Optional branding and contact data must never invalidate the upload policy.
        func webLink(_ key: CodingKeys) -> URL? {
            guard let url = try? values.decode(URL.self, forKey: key),
                  var origin = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  origin.scheme != nil, origin.host != nil else { return nil }
            origin.path = ""
            origin.query = nil
            origin.fragment = nil
            guard let address = origin.string, (try? Instance(address)) != nil else { return nil }
            return url
        }
        instanceIcon = webLink(.instanceIcon)
        instanceRulesUrl = webLink(.instanceRulesUrl)
        instancePrivacyPolicyUrl = webLink(.instancePrivacyPolicyUrl)
        if let contact = try? values.decode(PersonReference.self, forKey: .instanceContactPerson),
           !contact.isDeleted, UUID(uuidString: contact.id) != nil {
            instanceContactPerson = contact
        } else {
            instanceContactPerson = nil
        }
        // Only a single plain recipient, never mailto headers or multiple addresses.
        if let email = try? values.decode(String.self, forKey: .instanceContactEmail),
           email.utf8.count <= 254,
           let parts = email.wholeMatch(of: #/([a-zA-Z0-9_'+-]+(?:\.[a-zA-Z0-9_'+-]+)*)@([a-zA-Z0-9.-]+)/#),
           parts.1.count <= 64,
           parts.2.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
               (1...63).contains($0.count) && $0.first != "-" && $0.last != "-"
           }) {
            instanceContactEmail = email
        } else {
            instanceContactEmail = nil
        }
        // Legacy/incomplete policy means no uploads; branding remains usable.
        instanceUploadLimits = try? values.decode(InstanceUploadLimits.self, forKey: .instanceUploadLimits)
    }

    public var displayName: String? {
        let name = instanceName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}

public struct Person: Decodable, Identifiable, Sendable {
    public var id: String { personId }
    public let personId: String
    public let personUri: URL
    public let personType: String
    public let personUsername: String
    public let personDomain: String
    public let personStatus: String
    public let personPublishedAt: String?
    public let personProfile: Profile
    public let personAttributes: Attributes
    public let personFollowersCount: Int?
    public let personFollowingCount: Int?
    public let personRoles: [String]?
    public var handle: String { "@\(personUsername)@\(personDomain)" }

    public struct Profile: Decodable, Sendable {
        public let personName: String
        public let personSummary: String?
        public let personAvatar: URL?
        public let personCoverImage: URL?
        public let personFields: [Field]?
    }
    public struct Field: Decodable, Sendable {
        public let label: String
        public let value: String
    }
    public struct Attributes: Decodable, Sendable {
        public let personDiscoverable: Bool
        public let personIndexable: Bool
        public let personFollowApproval: Bool
        public let personMemorial: Bool
        public let personSuspended: Bool
        public let personCustomEmojis: [String: URL]?
        public let personAlsoKnownAs: [URL]?
        public let personMovedTo: Destination?
    }
    public struct Destination: Decodable, Sendable {
        public let personId: String
        public let personUri: URL
    }
}

public struct PersonReference: Decodable, Identifiable, Sendable {
    public var id: String { personId }
    public let personId: String
    public let personUsername: String
    public let personDomain: String
    public let personName: String
    public let personAvatar: URL?
    public let personStatus: String?
    public var isDeleted: Bool { personStatus == "deleted" }
    public var handle: String { isDeleted ? "" : "@\(personUsername)@\(personDomain)" }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        personId = try fields.decode(String.self, forKey: .personId)
        personStatus = try fields.decodeIfPresent(String.self, forKey: .personStatus)
        // Redact at the boundary, even if a server still supplies the old identity.
        if personStatus == "deleted" {
            personUsername = ""
            personDomain = ""
            personName = L10n.text("account.deleted")
            personAvatar = nil
        } else {
            personUsername = try fields.decode(String.self, forKey: .personUsername)
            personDomain = try fields.decode(String.self, forKey: .personDomain)
            personName = try fields.decode(String.self, forKey: .personName)
            personAvatar = try fields.decodeIfPresent(URL.self, forKey: .personAvatar)
        }
    }

    private enum CodingKeys: CodingKey {
        case personId, personStatus, personName, personUsername, personDomain, personAvatar
    }
}

public struct Registration: Decodable, Sendable {
    public let client_id: String
}

public struct TokenResponse: Decodable, Sendable {
    public let access_token: String
    public let token_type: String
    public let expires_in: Int
    public let refresh_token: String?
}

public struct Credentials: Codable, Sendable {
    public let instance: Instance
    public let clientID: String
    public let accessToken: String
    public let refreshToken: String?
    public let expiresAt: Date

    public init(instance: Instance, clientID: String, token: TokenResponse, previousRefreshToken: String? = nil) throws {
        guard token.token_type.lowercased() == "bearer", !token.access_token.isEmpty, token.expires_in > 0 else {
            throw OpenBookError.message(L10n.text("auth.invalidOAuth"))
        }
        self.instance = instance
        self.clientID = clientID
        accessToken = token.access_token
        refreshToken = token.refresh_token ?? previousRefreshToken
        expiresAt = Date().addingTimeInterval(TimeInterval(token.expires_in))
    }
}

public enum Relationship: String, CaseIterable, Hashable, Sendable {
    case followers, following
    public var title: String { self == .followers ? L10n.text("profile.followers") : L10n.text("profile.following") }
}

public struct PeoplePage: Sendable {
    public let people: [PersonReference]
    public let hasNext: Bool
}
