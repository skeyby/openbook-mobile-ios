import Foundation

/// Capture only the author and local identifiers. Never copy protected content into the sheet.
public struct ReportTarget: Sendable {
    public let postID: UUID
    public let commentID: UUID?
    public let author: PersonReference
    public let viewerID: UUID

    public init?(post: Post, comment: Comment? = nil, viewerID: String?) {
        guard let viewerID, let viewer = UUID(uuidString: viewerID),
              let postID = UUID(uuidString: post.id),
              PostVisibility(rawValue: post.postVisibility) != nil else { return nil }
        if let comment {
            guard UUID(uuidString: comment.commentPostId) == postID,
                  let id = UUID(uuidString: comment.id), comment.commentHidden != true else { return nil }
            commentID = id
        } else {
            commentID = nil
        }
        let author = comment?.commentAuthor ?? post.postAuthor
        guard !author.isDeleted, let authorID = UUID(uuidString: author.id), authorID != viewer else { return nil }
        self.author = author
        self.viewerID = viewer
        self.postID = postID
    }

    var suffix: String {
        (commentID.map { "/comments/\($0.uuidString.lowercased())" } ?? "") + "/reports"
    }
}

public struct NewReport: Encodable, Sendable {
    public enum Reason: String, Encodable, CaseIterable, Sendable {
        case spam, harassment, hate, illegal, other
    }

    public static let limit = 1000
    public let reason: Reason
    public let details: String?

    public init(reason: Reason, details: String) throws {
        guard details.unicodeScalars.count <= Self.limit else {
            throw OpenBookError.message(L10n.text("report.tooLong"))
        }
        self.reason = reason
        let text = details.trimmingCharacters(in: .whitespacesAndNewlines)
        self.details = text.isEmpty ? nil : text
    }
}
