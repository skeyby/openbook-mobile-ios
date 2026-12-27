import Foundation

public enum PostEngine: String, CaseIterable, Identifiable, Sendable {
    case timeline, world
    public var id: String { rawValue }
    public var title: String { self == .timeline ? L10n.text("home.timeline") : L10n.text("home.world") }
    public var summary: String {
        self == .timeline ? L10n.text("home.timelineDescription") : L10n.text("home.worldDescription")
    }
    public var sort: String { self == .timeline ? "postTimelineAt" : "postPublishedAt" }
}

public struct PostHashtag: Hashable, Sendable {
    static let namePattern = #"[\p{L}\p{N}_]{1,100}"#
    private static let canonicalName = try! NSRegularExpression(pattern: "\\A\(namePattern)\\z")

    public let name: String
    public var title: String { "#\(name)" }

    public init?(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed).lowercased()
        guard Self.canonicalName.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil else { return nil }
        self.name = name
    }
}

public struct Me: Decodable, Sendable {
    public let myPerson: Person
}

/// Self-reported publishing metadata. The version is write-only in REST.
public struct PostGenerator: Codable, Sendable {
    public let name: String?
    public let platform: String?
    public let version: String?

    public init(name: String?, platform: String?, version: String? = nil) {
        self.name = Self.field(name, limit: 64)
        self.platform = Self.field(platform, limit: 32)
        self.version = Self.field(version, limit: 32)
    }

    public init(from decoder: Decoder) throws {
        // Malformed optional metadata must not invalidate an entire feed.
        let fields = try? decoder.container(keyedBy: CodingKeys.self)
        self.init(name: try? fields?.decode(String.self, forKey: .name),
                  platform: try? fields?.decode(String.self, forKey: .platform))
    }

    public var label: String? {
        guard let name else { return nil }
        return platform.map { "\(name) (\($0))" } ?? name
    }

    private static func field(_ value: String?, limit: Int) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty, text.unicodeScalars.count <= limit else { return nil }
        return text
    }
}

public struct Post: Decodable, Identifiable, Sendable {
    public var id: String { postId }
    public let postId: String
    public let postUri: URL
    public let postAuthor: PersonReference
    public let postName: String?
    public let postContent: String
    public let postCW: Bool
    public let postCWText: String?
    public let postLanguage: String?
    public let postVisibility: String
    public let postPublishedAt: String
    public private(set) var postTimelineAt: String?
    public private(set) var postAnnounce: Announce?
    public let postEditedAt: String?
    public let postSourceUri: String?
    public let postGenerator: PostGenerator?
    private let postQuotedPost: Quote?

    public var canQuote: Bool {
        (postVisibility == "public" || postVisibility == "unlisted") && UUID(uuidString: id) != nil
    }

    public var quotedPost: Post? {
        guard let original = postQuotedPost?.original, original.canQuote,
              original.id.lowercased() != id.lowercased() else { return nil }
        return original
    }

    // Only the immediate original is embedded. A malformed quote must not drop its parent.
    private final class Quote: Decodable, Sendable {
        let original: Post?

        init(from decoder: Decoder) throws {
            if decoder.codingPath.dropLast().contains(where: { $0.stringValue == "postQuotedPost" }) {
                original = nil
            } else {
                original = try? Post(from: decoder)
            }
        }
    }
    public let postCustomEmojis: [String: URL]?
    public let postAttachments: [Media]?
    public let postAttributes: Attributes
    public let postCounters: Counters
    public let postMyInteractions: Interactions

    public struct Announce: Decodable, Sendable {
        public let announceAuthor: PersonReference
        public let announcePublishedAt: String
    }
    public struct Attributes: Decodable, Sendable {
        public let postLocation: Location?
    }
    public struct Counters: Decodable, Sendable {
        public let postLikesCount: Int
        public let postCommentsCount: Int
        public let postAnnouncesCount: Int
    }
    public struct Interactions: Decodable, Sendable {
        public let postLiked: Bool
        public let postAnnounced: Bool
        public let postDirectAnnounced: Bool
        public let postBookmarked: Bool?
    }
    public func isOwned(by personID: String?) -> Bool {
        guard let personID else { return false }
        return postAuthor.personId.lowercased() == personID.lowercased()
    }
    public var supportsBasicEditing: Bool {
        PostVisibility(rawValue: postVisibility) != nil && (postAttachments?.isEmpty ?? true) && postAttributes.postLocation == nil
    }
    public func preservingFeedContext(of original: Post) -> Post {
        var copy = self
        copy.postTimelineAt = original.postTimelineAt
        copy.postAnnounce = original.postAnnounce
        return copy
    }

    public var publishedDate: Date? {
        PostTimestamp.date(from: postPublishedAt)
    }
}

public struct Media: Decodable, Identifiable, Equatable, Sendable {
    public var id: String { mediaId }
    public let mediaId: String
    public let mediaUrl: URL
    public let mediaPreviewUrl: URL
    public let mediaMimeType: String
    public let mediaWidth: Int?
    public let mediaHeight: Int?
    public let mediaAltText: String?
    public let mediaExif: MediaExif?
}

/// Only display fields advertised by the API. A bad optional field must not hide the photo.
public struct MediaExif: Decodable, Equatable, Sendable {
    private enum Field: String, CodingKey, CaseIterable {
        case make, model, lensMake, lensModel, focalLength, focalLengthIn35mmFilm
        case fNumber, exposureTime, iso, exposureBiasValue, flash
    }

    private let values: [Field: String]
    public var isEmpty: Bool { values.isEmpty }

    public init(from decoder: Decoder) throws {
        var fields: [Field: String] = [:]
        if let container = try? decoder.container(keyedBy: Field.self) {
            for field in Field.allCases {
                guard let raw = try? container.decode(String.self, forKey: field) else { continue }
                let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty && value.unicodeScalars.count <= 128 { fields[field] = value }
            }
        }
        values = fields
    }

    private func equipment(_ make: Field, _ model: Field) -> String? {
        guard let name = values[model] else { return values[make] }
        guard let brand = values[make], !name.lowercased().hasPrefix(brand.lowercased()) else { return name }
        return brand + " " + name
    }

    public var camera: String? { equipment(.make, .model) }
    public var lens: String? { equipment(.lensMake, .lensModel) }

    // Publishers can include units. Preserve those strings verbatim.
    private func measurement(_ field: Field, prefix: String = "", suffix: String = "") -> String? {
        guard let value = values[field] else { return nil }
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        let limit = field == .exposureTime ? 2 : 1
        guard parts.count <= limit, parts.allSatisfy({
            Double($0.replacingOccurrences(of: ",", with: "."))?.isFinite == true
        }) else { return value }
        return prefix + value + suffix
    }

    public var focalLength: String? { measurement(.focalLength, suffix: " mm") }
    public var equivalent: String? { measurement(.focalLengthIn35mmFilm, suffix: " mm") }
    public var aperture: String? { measurement(.fNumber, prefix: "ƒ/") }
    public var shutter: String? { measurement(.exposureTime, suffix: " s") }
    public var sensitivity: String? { measurement(.iso, prefix: "ISO ") }
    public var compensation: String? { measurement(.exposureBiasValue, suffix: " EV") }

    public var flash: String? {
        guard let value = values[.flash] else { return nil }
        // Bit zero of the EXIF Flash tag indicates whether it fired.
        guard let flags = UInt16(value) else { return value }
        return flags & 1 == 1 ? L10n.text("image.exif.fired") : L10n.text("image.exif.notFired")
    }
}

public struct Location: Decodable, Sendable {
    public let locationName: String?
    public let locationRegion: String?
    public let locationCountryCode: String?
    public let locationCountryName: String?
    public let locationLatitude: Double?
    public let locationLongitude: Double?
    public var displayName: String {
        [locationName, locationRegion, locationCountryName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// A reveal applies to the protected content, independent of reactions and feed context.
/// Remote edits may omit postEditedAt, including when only the media changes.
public struct WarningVersion: Equatable, Sendable {
    private struct Content: Equatable, Sendable {
        let id: String
        let editedAt: String?
        let sensitive: Bool
        let reason: String?
        let title: String?
        let text: String
        let media: [Media]
        let emojis: [String: URL]
        let location: String?
        let source: String?

        init(_ post: Post) {
            id = post.id
            editedAt = post.postEditedAt
            sensitive = post.postCW
            reason = post.postCWText
            title = post.postName
            text = post.postContent
            media = post.postAttachments ?? []
            emojis = post.postCustomEmojis ?? [:]
            location = post.postAttributes.postLocation?.displayName
            source = post.postSourceUri
        }
    }

    private let content: Content
    private let quote: Content?

    public init(_ post: Post) {
        content = Content(post)
        quote = post.quotedPost.map(Content.init)
    }
}

public struct PostsPage: Sendable {
    public let posts: [Post]
    public let nextPage: URL?
    public var hasNext: Bool { nextPage != nil }

    public init(posts: [Post], nextPage: URL?) {
        self.posts = posts
        self.nextPage = nextPage
    }
}

/// Keeps server ordering, without rebuilding the engine-specific pagination boundary.
public struct PostTimeline: Sendable {
    private enum Continuation: Hashable, Sendable {
        case cursor(String, String?)
        case link(URL)

        init(_ url: URL) {
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if let after = query.first(where: { $0.name == "after" })?.value {
                self = .cursor(after.lowercased(), query.first(where: { $0.name == "afterAt" })?.value)
            } else {
                self = .link(url)
            }
        }
    }

    public private(set) var posts: [Post] = []
    public private(set) var nextPage: URL?
    public private(set) var hasLoaded = false
    public var hasNext: Bool { nextPage != nil }
    private var seenPages: Set<Continuation> = []

    public init() { }

    public mutating func apply(_ page: PostsPage, replacing: Bool) {
        if replacing { posts = []; seenPages = [] }
        var seen = Set(posts.map(\.id))
        posts.append(contentsOf: page.posts.filter { seen.insert($0.id).inserted })
        if !page.posts.isEmpty, let next = page.nextPage, seenPages.insert(Continuation(next)).inserted {
            nextPage = next
        } else { nextPage = nil }
        hasLoaded = true
    }

    public mutating func clear() { self = PostTimeline() }
}
