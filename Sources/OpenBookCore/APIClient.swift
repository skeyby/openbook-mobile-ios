import Foundation

// Credential-bearing calls never follow redirects to another destination.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    private let sent: (@Sendable (Int64) -> Void)?

    init(sent: (@Sendable (Int64) -> Void)? = nil) {
        self.sent = sent
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        sent?(totalBytesSent)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public struct APIClient: Sendable {
    private let session: URLSession
    public init(session: URLSession? = nil) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        self.session = session ?? URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    public func register(instance: Instance) async throws -> Registration {
        var request = URLRequest(url: instance.url("/oauth/register"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "client_name": "OpenBook Mobile", "redirect_uris": [OAuth.redirectURI],
            "token_endpoint_auth_method": "none", "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"], "scope": "api"
        ])
        return try await decode(request).0
    }

    public func token(instance: Instance, fields: [String: String]) async throws -> TokenResponse {
        var request = URLRequest(url: instance.url("/oauth/token"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = OAuth.form(fields)
        return try await decode(request, tokenExchange: true).0
    }

    public func instanceMetadata(credentials: Credentials) async throws -> InstanceMetadata {
        // No stored representation or conditional header: request a fresh 200 response.
        try await decode(authorizedRequest(path: "/rest/v1/instance", credentials: credentials)).0
    }

    public func me(credentials: Credentials) async throws -> Me {
        try await decode(authorizedRequest(path: "/rest/v1/me", credentials: credentials)).0
    }

    private func searchParameters(_ term: String, resolve: Bool) -> [URLQueryItem] {
        var parameters = [URLQueryItem(name: "q", value: term)]
        if resolve && DiscoverySearch.isAddress(term) {
            parameters.append(.init(name: "resolve", value: "true"))
        }
        return parameters
    }

    public func searchProfiles(query: String, resolve: Bool = false, credentials: Credentials) async throws -> [PersonReference] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { throw OpenBookError.message(L10n.text("search.personRequired")) }
        var parameters = searchParameters(term, resolve: resolve)
        parameters.append(.init(name: "type", value: "profile"))
        let (result, _): (ProfileSearchResponse, HTTPURLResponse) = try await decode(
            authorizedRequest(path: "/rest/v1/search", query: parameters, credentials: credentials))
        return result.profiles
    }

    public func search(query: String, resolve: Bool = false, credentials: Credentials) async throws -> DiscoveryResults {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { throw OpenBookError.message(L10n.text("search.required")) }
        let hashtagsOnly = term.hasPrefix("#")
        var parameters = searchParameters(term, resolve: resolve)
        if hashtagsOnly { parameters.append(.init(name: "type", value: "hashtag")) }
        do {
            let result: DiscoveryResults = try await decode(
                authorizedRequest(path: "/rest/v1/search", query: parameters, credentials: credentials),
                validation: hashtagsOnly ? .hashtagSearch : .standard).0
            return hashtagsOnly ? DiscoveryResults(profiles: nil, hashtags: result.hashtags) : result
        } catch SearchCapabilityError.unsupportedHashtags {
            return DiscoveryResults(profiles: nil, hashtags: nil)
        }
    }

    public func hashtag(_ tag: PostHashtag, credentials: Credentials) async throws -> Hashtag {
        // The literal "trending" is reserved for the ranking route. URLComponents
        // encodes the number sign in the path when constructing the request.
        let name = tag.name == "trending" ? tag.title : tag.name
        let result: Hashtag = try await decode(authorizedRequest(path: "/rest/v1/hashtags/\(name)", credentials: credentials)).0
        guard result.tag == tag else { throw OpenBookError.message(L10n.text("tags.mismatch")) }
        return result
    }

    public func hashtagFollow(_ tag: PostHashtag, credentials: Credentials) async throws -> HashtagFollowStatus {
        let result: Follow = try await decode(authorizedRequest(path: "/rest/v1/hashtags/\(tag.name)/follow", credentials: credentials)).0
        guard let status = HashtagFollowStatus(rawValue: result.followStatus) else {
            throw OpenBookError.message(L10n.text("tags.unknownStatus"))
        }
        return status
    }

    public func setHashtagFollow(_ tag: PostHashtag, following: Bool, credentials: Credentials) async throws -> HashtagFollowStatus {
        var request = authorizedRequest(path: "/rest/v1/hashtags/\(tag.name)/follow", credentials: credentials)
        request.httpMethod = following ? "PUT" : "DELETE"
        let (data, reply) = try await response(request)
        if following {
            guard [200, 201].contains(reply.statusCode),
                  try JSONDecoder().decode(Follow.self, from: data).status == .accepted else {
                throw OpenBookError.message(L10n.text("tags.followFailed"))
            }
            return .accepted
        }
        guard reply.statusCode == 204 else { throw OpenBookError.message(L10n.text("tags.unfollowFailed")) }
        return .none
    }

    public func trendingHashtags(credentials: Credentials) async throws -> [Hashtag] {
        try await decode(authorizedRequest(path: "/rest/v1/hashtags/trending", credentials: credentials)).0
    }

    public func followedHashtags(nextPage: URL? = nil, credentials: Credentials) async throws -> CollectionPage<Hashtag> {
        let path = "/rest/v1/me/hashtags"
        let query = [URLQueryItem(name: "limit", value: "20"), .init(name: "sort", value: "hashtagName"), .init(name: "direction", value: "asc")]
        var request = authorizedRequest(path: path, query: query, credentials: credentials)
        if let nextPage {
            _ = try validateHashtagPage(nextPage, instance: credentials.instance)
            request.url = nextPage
        }
        let (items, reply): ([Hashtag], HTTPURLResponse) = try await decode(request)
        guard items.allSatisfy({ $0.followStatus == .accepted }) else {
            throw OpenBookError.message(L10n.text("tags.unexpected"))
        }
        let next = try items.isEmpty ? nil : nextLink(reply, relativeTo: request.url)
        if let next {
            let after = try validateHashtagPage(next, instance: credentials.instance)
            guard after == items.last?.id else {
                throw OpenBookError.message(L10n.text("tags.badCursor"))
            }
        }
        return CollectionPage(items: items, next: next)
    }

    private func validateHashtagPage(_ link: URL, instance: Instance) throws -> String {
        let origin = instance.origin
        let port = origin.scheme == "https" ? 443 : 80
        let parts = URLComponents(url: link, resolvingAgainstBaseURL: false)
        let items = parts?.queryItems ?? []
        let query = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        guard link.scheme == origin.scheme, link.host == origin.host,
              (link.port ?? port) == (origin.port ?? port), link.user == nil, link.password == nil, link.fragment == nil,
              parts?.percentEncodedPath == "/rest/v1/me/hashtags", query.count == items.count,
              Set(query.keys).isSubset(of: ["after", "limit", "sort", "direction"]),
              (query["sort"] ?? "hashtagName") == "hashtagName", (query["direction"] ?? "asc") == "asc",
              query["limit"].map({ Int($0).map { (1...100).contains($0) } ?? false }) ?? true,
              let after = query["after"], PostHashtag(after)?.name == after else {
            throw OpenBookError.message(L10n.text("tags.wrongPage"))
        }
        return after
    }

    public func posts(engine: PostEngine = .timeline, nextPage: URL? = nil, credentials: Credentials) async throws -> PostsPage {
        try await posts(source: .feed(engine), nextPage: nextPage, credentials: credentials)
    }

    public func posts(source: PostSource, nextPage: URL? = nil, credentials: Credentials) async throws -> PostsPage {
        try source.validate()
        var request: URLRequest
        if let nextPage {
            try validatePostPage(nextPage, source: source, instance: credentials.instance)
            request = URLRequest(url: nextPage)
            request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        } else {
            request = authorizedRequest(path: source.path, query: source.query, credentials: credentials)
        }
        let (posts, response): ([Post], HTTPURLResponse) = try await decode(request)
        let next = try posts.isEmpty ? nil : nextLink(response, relativeTo: request.url)
        if let next {
            try validatePostPage(next, source: source, instance: credentials.instance)
            if case .collection = source { try validateUUIDAnchor(next, lastID: posts.last?.id) }
        }
        return PostsPage(posts: posts, nextPage: next)
    }

    private func nextLink(_ response: HTTPURLResponse, relativeTo base: URL?) throws -> URL? {
        if let header = response.value(forHTTPHeaderField: "Link") {
            let expression = try NSRegularExpression(pattern: #"<([^>]+)>([^<]*)"#)
            let ns = header as NSString
            for match in expression.matches(in: header, range: NSRange(location: 0, length: ns.length)) {
                let parameters = ns.substring(with: match.range(at: 2))
                guard parameters.range(of: #"rel\s*=\s*(?:"next"|next)(?:\s|;|,|$)"#, options: .regularExpression) != nil else { continue }
                guard let url = URL(string: ns.substring(with: match.range(at: 1)), relativeTo: base)?.absoluteURL else {
                    throw OpenBookError.message(L10n.text("page.badLink"))
                }
                return url
            }
        }
        return nil
    }

    private func validatePostPage(_ url: URL, source: PostSource, instance: Instance) throws {
        let origin = instance.origin
        let defaultPort = origin.scheme == "https" ? 443 : 80
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        let commonKeys: Set<String> = ["after", "sort", "direction"]
        var valid = url.scheme == origin.scheme && url.host == origin.host &&
            (url.port ?? defaultPort) == (origin.port ?? defaultPort) &&
            url.user == nil && url.password == nil && url.fragment == nil && url.path == source.path &&
            Set(items.map(\.name)).count == items.count &&
            (query["sort"] ?? source.sort) == source.sort && (query["direction"] ?? "desc") == "desc" &&
            query["after"].flatMap(UUID.init(uuidString:)) != nil &&
            (query["limit"].map { Int($0).map { (1...100).contains($0) } ?? false } ?? true)
        switch source {
        case .feed(let engine):
            valid = valid && Set(query.keys).isSubset(of: commonKeys.union(["engine", "limit", "afterAt"])) &&
                (query["engine"] ?? "world") == engine.rawValue &&
                (engine == .timeline ? !(query["afterAt"] ?? "").isEmpty : query["afterAt"] == nil)
        case .mine, .hashtag:
            valid = valid && Set(query.keys).isSubset(of: commonKeys.union(["limit"]))
        case .person:
            valid = valid && !(query["afterAt"] ?? "").isEmpty &&
                Set(query.keys).isSubset(of: commonKeys.union(["afterAt"]))
        case .collection:
            try validateUUIDPage(url, path: source.path, filter: nil, instance: instance)
            return
        }
        guard valid else {
            throw OpenBookError.message(L10n.text("page.wrongSource"))
        }
    }

    public func comments(postID: String, nextPage: URL? = nil, credentials: Credentials) async throws -> CommentsPage {
        let query = [URLQueryItem(name: "limit", value: "20"), .init(name: "sort", value: "commentPublishedAt"), .init(name: "direction", value: "asc")]
        var request = try commentRequest(postID: postID, query: query, credentials: credentials)
        if let nextPage {
            try validateCommentPage(nextPage, postID: postID, instance: credentials.instance)
            request.url = nextPage
        }
        let (comments, response): ([Comment], HTTPURLResponse) = try await decode(request)
        guard comments.allSatisfy({ $0.commentPostId.lowercased() == postID.lowercased() }) else {
            throw OpenBookError.message(L10n.text("comments.mismatch"))
        }
        var next: URL?
        if !comments.isEmpty, let header = response.value(forHTTPHeaderField: "Link") {
            let expression = try NSRegularExpression(pattern: #"<([^>]+)>([^<]*)"#)
            let ns = header as NSString
            for match in expression.matches(in: header, range: NSRange(location: 0, length: ns.length)) {
                let parameters = ns.substring(with: match.range(at: 2))
                guard parameters.range(of: #"rel\s*=\s*(?:"next"|next)(?:\s|;|,|$)"#, options: .regularExpression) != nil else { continue }
                guard let url = URL(string: ns.substring(with: match.range(at: 1)), relativeTo: request.url)?.absoluteURL else {
                    throw OpenBookError.message(L10n.text("page.badLink"))
                }
                try validateCommentPage(url, postID: postID, instance: credentials.instance)
                next = url; break
            }
        }
        return CommentsPage(comments: comments, nextPage: next)
    }

    private func validateCommentPage(_ url: URL, postID: String, instance: Instance) throws {
        let origin = instance.origin
        let port = origin.scheme == "https" ? 443 : 80
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        guard url.scheme == origin.scheme, url.host == origin.host,
              (url.port ?? port) == (origin.port ?? port), url.user == nil, url.password == nil, url.fragment == nil,
              url.path == "/rest/v1/posts/\(postID.lowercased())/comments",
              Set(items.map(\.name)).count == items.count,
              Set(query.keys).isSubset(of: ["after", "limit", "sort", "direction"]),
              query["after"].flatMap(UUID.init(uuidString:)) != nil,
              (query["sort"] ?? "commentPublishedAt") == "commentPublishedAt", (query["direction"] ?? "asc") == "asc",
              query["limit"].map({ Int($0).map { (1...100).contains($0) } ?? false }) ?? true else {
            throw OpenBookError.message(L10n.text("comments.wrongPage"))
        }
    }

    public func comment(postID: String, id: String, credentials: Credentials) async throws -> Comment {
        let comment: Comment = try await decode(commentRequest(postID: postID, id: id, credentials: credentials)).0
        try validateComment(comment, postID: postID, id: id)
        return comment
    }

    public func createComment(postID: String, draft: NewComment, credentials: Credentials) async throws -> CommentCreation {
        var request = try commentRequest(postID: postID, credentials: credentials)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(draft)
        do {
            let (data, response) = try await response(request)
            guard response.statusCode == 201 else { throw CommentCreationError.uncertain(L10n.text("server.unexpected")) }
            let comment = try? JSONDecoder().decode(Comment.self, from: data)
            return CommentCreation(comment: comment.flatMap { $0.commentPostId.lowercased() == postID.lowercased() ? $0 : nil })
        } catch let error as OpenBookError {
            if case .http(let status, _) = error, (400..<500).contains(status) { throw error }
            throw CommentCreationError.uncertain(error.localizedDescription)
        } catch let error as CommentCreationError { throw error }
        catch { throw CommentCreationError.uncertain(error.localizedDescription) }
    }

    public func editComment(postID: String, id: String, patch: PatchComment, credentials: Credentials) async throws -> Comment {
        var request = try commentRequest(postID: postID, id: id, credentials: credentials)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(patch)
        let (data, response) = try await response(request)
        guard response.statusCode == 200 else { throw OpenBookError.message(L10n.text("comment.saveUncertain")) }
        let comment = try JSONDecoder().decode(Comment.self, from: data)
        try validateComment(comment, postID: postID, id: id)
        return comment
    }

    public func deleteComment(postID: String, id: String, credentials: Credentials) async throws {
        var request = try commentRequest(postID: postID, id: id, credentials: credentials)
        request.httpMethod = "DELETE"
        let (_, response) = try await response(request)
        guard response.statusCode == 204 else { throw OpenBookError.message(L10n.text("comments.deleteUncertain")) }
    }

    private func commentRequest(postID: String, id: String? = nil, query: [URLQueryItem] = [], credentials: Credentials) throws -> URLRequest {
        guard UUID(uuidString: postID) != nil, id.map({ UUID(uuidString: $0) != nil }) ?? true else {
            throw OpenBookError.message(L10n.text("comment.invalidID"))
        }
        let path = "/rest/v1/posts/\(postID.lowercased())/comments" + (id.map { "/\($0.lowercased())" } ?? "")
        return authorizedRequest(path: path, query: query, credentials: credentials)
    }

    private func validateComment(_ comment: Comment, postID: String, id: String) throws {
        guard comment.commentPostId.lowercased() == postID.lowercased(), comment.id.lowercased() == id.lowercased() else {
            throw OpenBookError.message(L10n.text("comment.mismatch"))
        }
    }

    public func createPost(_ draft: NewPost, files: [DraftAttachment] = [], limits: InstanceUploadLimits? = nil,
                           credentials: Credentials, progress: PostUploadProgress? = nil) async throws -> PostCreation {
        var request = authorizedRequest(path: "/rest/v1/posts", credentials: credentials)
        request.httpMethod = "POST"
        let multipart: MultipartPost?
        var uploadDelegate: NoRedirects?
        if files.isEmpty {
            guard draft.postAttachments == nil else { throw OpenBookError.message(L10n.text("attachments.filesRequired")) }
            multipart = nil
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let data = try JSONEncoder().encode(draft)
            try limits?.validate(requestBytes: Int64(data.count))
            request.httpBody = data
        } else {
            guard let limits else { throw OpenBookError.message(L10n.text("attachments.noLimits")) }
            try limits.validate(files: files)
            let plannedBytes = try MultipartPost.bodyByteCount(draft: draft, files: files)
            try limits.validate(requestBytes: plannedBytes)
            let task = Task.detached(priority: .userInitiated) { try MultipartPost(draft: draft, files: files) }
            let body = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
            multipart = body
            let actualBytes = try body.url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let actualBytes else { throw OpenBookError.message(L10n.text("upload.sizeUnknown")) }
            guard Int64(actualBytes) == plannedBytes else {
                throw OpenBookError.message(L10n.text("attachment.changed"))
            }
            try limits.validate(requestBytes: Int64(actualBytes))
            if let progress {
                // Use the verified multipart size even when URLSession reports an unknown length.
                await progress.record(sent: 0, total: plannedBytes)
                uploadDelegate = NoRedirects { sent in
                    Task { @MainActor in progress.record(sent: sent, total: plannedBytes) }
                }
            }
            request.setValue(body.contentType, forHTTPHeaderField: "Content-Type")
            request.timeoutInterval = 120
        }
        try Task.checkCancellation()
        do {
            // Keep the body owner alive until URLSession has finished reading the file.
            let (data, response) = try await response(request, uploadFile: multipart?.url, uploadDelegate: uploadDelegate,
                                                       validation: draft.postAttributes != nil ? .locationPublication : .standard)
            withExtendedLifetime(multipart) { }
            if response.statusCode == 201 { return PostCreation(post: try? JSONDecoder().decode(Post.self, from: data)) }
            if response.statusCode == 202 {
                let decoded = try? JSONDecoder().decode(PostPublication.self, from: data)
                let value = decoded.flatMap { item in
                    UUID(uuidString: item.postPublicationId) != nil && (item.postId == nil || UUID(uuidString: item.postId!) != nil) ? item : nil
                }
                let bodyID = value.flatMap { UUID(uuidString: $0.postPublicationId)?.uuidString.lowercased() }
                let location = response.value(forHTTPHeaderField: "Location")
                let locationID = location.flatMap { publicationID(from: $0, instance: credentials.instance) }
                // An unsafe/mismatched Location must never receive credentials. 202 still succeeded.
                let consistent = location == nil || (locationID != nil && (bodyID == nil || bodyID == locationID))
                let id = consistent ? bodyID ?? locationID : nil
                return PostCreation(post: nil, wasDeferred: true, deferredPublication: bodyID == id ? value : nil, monitorID: id)
            }
            throw PostCreationError.uncertain(L10n.text("server.unexpected"))
        } catch let error as OpenBookError {
            if case .http(let status, _) = error, (400..<500).contains(status) { throw error }
            throw PostCreationError.uncertain(error.localizedDescription)
        } catch let error as PostCreationError { throw error }
        catch { throw PostCreationError.uncertain(error.localizedDescription) }
    }

    private func publicationID(from location: String, instance: Instance) -> String? {
        guard let url = URL(string: location), let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let origin = instance.origin
        let port = origin.scheme == "https" ? 443 : 80
        let segments = url.path.split(separator: "/")
        guard url.scheme == origin.scheme, url.host == origin.host, (url.port ?? port) == (origin.port ?? port),
              url.user == nil, url.password == nil, parts.query == nil, url.fragment == nil,
              segments.count == 4, segments[0] == "rest", segments[1] == "v1", segments[2] == "postPublication",
              let id = UUID(uuidString: String(segments[3])),
              url.path == "/rest/v1/postPublication/\(segments[3])" else { return nil }
        return id.uuidString.lowercased()
    }

    public func postPublication(id: String, credentials: Credentials) async throws -> PostPublication {
        let value: PostPublication = try await decode(publicationRequest(id: id, credentials: credentials)).0
        guard value.postPublicationId.lowercased() == id.lowercased(),
              value.postId == nil || UUID(uuidString: value.postId!) != nil else {
            throw OpenBookError.message(L10n.text("upload.mismatch"))
        }
        return value
    }
    public func cancelPostPublication(id: String, credentials: Credentials) async throws {
        var request = try publicationRequest(id: id, credentials: credentials)
        request.httpMethod = "DELETE"
        let (_, response) = try await response(request)
        guard response.statusCode == 204 else { throw OpenBookError.message(L10n.text("upload.cancelUncertain")) }
    }
    private func publicationRequest(id: String, credentials: Credentials) throws -> URLRequest {
        guard UUID(uuidString: id) != nil else { throw OpenBookError.message(L10n.text("upload.invalidID")) }
        return authorizedRequest(path: "/rest/v1/postPublication/\(id.lowercased())", credentials: credentials)
    }

    public func post(id: String, credentials: Credentials) async throws -> Post {
        try await readPost(postRequest(id: id, credentials: credentials), id: id)
    }

    public func editPost(id: String, patch: PatchPost, credentials: Credentials) async throws -> Post {
        var request = try postRequest(id: id, credentials: credentials)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(patch)
        return try await readPost(request, id: id)
    }

    private func readPost(_ request: URLRequest, id: String) async throws -> Post {
        let (post, reply): (Post, HTTPURLResponse) = try await decode(request)
        guard reply.statusCode == 200, post.id.lowercased() == id.lowercased() else {
            throw OpenBookError.message(L10n.text("post.mismatch"))
        }
        return post
    }

    public func report(_ target: ReportTarget, draft: NewReport, credentials: Credentials) async throws {
        var request = try postRequest(id: target.postID.uuidString.lowercased(), suffix: target.suffix, credentials: credentials)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(draft)
        do {
            let (_, reply) = try await response(request)
            guard reply.statusCode == 204 else { throw OpenBookError.message(L10n.text("report.uncertain")) }
        } catch OpenBookError.http(let status, _) {
            // A 404 can mean an old server or a single unavailable target.
            switch status {
            case 401: throw OpenBookError.message(L10n.text("auth.expired"))
            case 403: throw OpenBookError.message(L10n.text("server.forbidden"))
            case 404, 405, 410, 501: throw OpenBookError.message(L10n.text("report.unavailable"))
            case 400, 415, 422: throw OpenBookError.message(L10n.text("report.invalid"))
            case 429: throw OpenBookError.message(L10n.text("server.rateLimit"))
            default: throw OpenBookError.message(L10n.text("report.uncertain"))
            }
        } catch {
            throw OpenBookError.message(L10n.text("report.uncertain"))
        }
    }

    public func deletePost(id: String, credentials: Credentials) async throws {
        var request = try postRequest(id: id, credentials: credentials)
        request.httpMethod = "DELETE"
        let (_, response) = try await response(request)
        guard response.statusCode == 204 else {
            throw OpenBookError.message(L10n.text("post.deleteUnexpected"))
        }
    }

    public func setLike(postID: String, liked: Bool, credentials: Credentials) async throws {
        var request = try postRequest(id: postID, suffix: "/like", credentials: credentials)
        request.httpMethod = liked ? "PUT" : "DELETE"
        let (_, response) = try await response(request)
        guard liked ? [201, 204].contains(response.statusCode) : response.statusCode == 204 else {
            throw OpenBookError.message(L10n.text("post.likeUnexpected"))
        }
    }

    public func setAnnounce(postID: String, announced: Bool, credentials: Credentials) async throws {
        var request = try postRequest(id: postID, suffix: "/announce", credentials: credentials)
        request.httpMethod = announced ? "PUT" : "DELETE"
        let (_, response) = try await response(request)
        guard announced ? [201, 204].contains(response.statusCode) : response.statusCode == 204 else {
            throw OpenBookError.message(L10n.text("post.boostUnexpected"))
        }
    }

    private func postRequest(id: String, suffix: String = "", credentials: Credentials) throws -> URLRequest {
        guard UUID(uuidString: id) != nil else { throw OpenBookError.message(L10n.text("post.invalidID")) }
        return authorizedRequest(path: "/rest/v1/posts/\(id)\(suffix)", credentials: credentials)
    }

    func requestDeletionCode(credentials: Credentials) async throws {
        var request = authorizedRequest(path: "/rest/v1/me/delete/code", credentials: credentials)
        request.httpMethod = "POST"
        try await deletionResponse(request)
    }

    func deleteAccount(code: String, credentials: Credentials) async throws {
        guard AccountDeletion.valid(code) else { throw DeletionFailure.invalidCode }
        var request = authorizedRequest(path: "/rest/v1/me/delete", credentials: credentials)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["confirmationCode": code])
        try await deletionResponse(request)
    }

    private func deletionResponse(_ request: URLRequest) async throws {
        let (_, reply) = try await response(request, validation: .accountDeletion)
        guard reply.statusCode == 204 else { throw DeletionFailure.unconfirmed }
    }

    public func blockedPeople(next: URL?, credentials: Credentials) async throws -> CollectionPage<PersonReference> {
        try await loadUUIDPage(path: "/rest/v1/me/blocks", filter: nil, next: next, credentials: credentials)
    }

    public func blockStatus(id: String, credentials: Credentials) async throws -> PersonBlock {
        let request = try personRequest(id: id, suffix: "/block", credentials: credentials)
        return try await readBlock(request)
    }

    public func setBlock(id: String, blocking: Bool, credentials: Credentials) async throws -> PersonBlock {
        var request = try personRequest(id: id, suffix: "/block", credentials: credentials)
        request.httpMethod = blocking ? "PUT" : "DELETE"
        let state = try await readBlock(request)
        guard state.blocking == blocking else { throw OpenBookError.message(L10n.text("block.unconfirmed")) }
        return state
    }

    private func readBlock(_ request: URLRequest) async throws -> PersonBlock {
        let (state, response): (PersonBlock, HTTPURLResponse) = try await decode(request)
        guard response.statusCode == 200 else { throw OpenBookError.message(L10n.text("block.unconfirmed")) }
        return state
    }

    public func follow(id: String, credentials: Credentials) async throws -> Follow {
        try await decode(personRequest(id: id, suffix: "/follow", credentials: credentials)).0
    }

    public func setFollow(id: String, following: Bool, credentials: Credentials) async throws -> Follow {
        var request = try personRequest(id: id, suffix: "/follow", credentials: credentials)
        request.httpMethod = following ? "PUT" : "DELETE"
        let (data, response) = try await response(request)
        if following {
            guard [200, 201].contains(response.statusCode) else {
                throw OpenBookError.message(L10n.text("follow.unexpected"))
            }
            let value = try JSONDecoder().decode(Follow.self, from: data)
            guard value.status == .pending || value.status == .accepted else {
                throw OpenBookError.message(L10n.text("follow.unknownStatus"))
            }
            return value
        }
        guard response.statusCode == 204 else {
            throw OpenBookError.message(L10n.text("follow.stopUnexpected"))
        }
        return Follow(followStatus: "none")
    }

    public func person(id: String, credentials: Credentials) async throws -> Person {
        let person: Person = try await decode(personRequest(id: id, credentials: credentials)).0
        guard person.id.lowercased() == id.lowercased() else {
            throw OpenBookError.message(L10n.text("profile.mismatch"))
        }
        return person
    }

    public func person(mention: PostMention, credentials: Credentials) async throws -> Person {
        let matches = try await searchProfiles(query: mention.handle, credentials: credentials).filter(mention.matches)
        try Task.checkCancellation()
        guard let profile = matches.first else {
            throw OpenBookError.message(L10n.text("profile.notFound", mention.handle))
        }
        guard matches.allSatisfy({ $0.id.lowercased() == profile.id.lowercased() }) else {
            throw OpenBookError.message(L10n.text("profile.ambiguous", mention.handle))
        }
        return try await person(id: profile.id, credentials: credentials)
    }

    public func people(id: String, relationship: Relationship, after: String?, credentials: Credentials) async throws -> PeoplePage {
        if let after, UUID(uuidString: after) == nil { throw OpenBookError.message(L10n.text("people.invalidCursor")) }
        var query = [URLQueryItem(name: "limit", value: "20"), .init(name: "sort", value: "personId"), .init(name: "direction", value: "asc")]
        if let after { query.append(.init(name: "after", value: after)) }
        let request = try personRequest(id: id, suffix: "/\(relationship.rawValue)", query: query, credentials: credentials)
        let (people, response): ([PersonReference], HTTPURLResponse) = try await decode(request)
        // Only use the server's pagination signal; reconstruct the cursor URL locally.
        return PeoplePage(people: people, hasNext: hasNextPage(response) && !people.isEmpty)
    }

    public func followRequests(after: String? = nil, credentials: Credentials) async throws -> PeoplePage {
        if let after, UUID(uuidString: after) == nil { throw OpenBookError.message(L10n.text("people.invalidCursor")) }
        var query = [URLQueryItem(name: "limit", value: "20"), .init(name: "sort", value: "personId"), .init(name: "direction", value: "asc")]
        if let after { query.append(.init(name: "after", value: after)) }
        let (people, response): ([PersonReference], HTTPURLResponse) = try await decode(
            authorizedRequest(path: "/rest/v1/me/follow-requests", query: query, credentials: credentials))
        return PeoplePage(people: people, hasNext: hasNextPage(response) && !people.isEmpty)
    }

    public func decideFollowRequest(personID: String, accept: Bool, credentials: Credentials) async throws {
        guard UUID(uuidString: personID) != nil else { throw OpenBookError.message(L10n.text("people.invalidID")) }
        var request = authorizedRequest(path: "/rest/v1/me/follow-requests/\(personID.lowercased())", credentials: credentials)
        request.httpMethod = accept ? "PATCH" : "DELETE"
        if accept {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["followStatus": "accepted"])
        }
        let (_, response) = try await response(request)
        guard response.statusCode == 204 else {
            throw OpenBookError.message(L10n.text("requests.unexpected"))
        }
    }

    private func hasNextPage(_ response: HTTPURLResponse) -> Bool {
        let link = response.value(forHTTPHeaderField: "Link") ?? ""
        return link.range(of: #"rel\s*=\s*(?:"next"|next)(?:\s|;|,|$)"#, options: .regularExpression) != nil
    }

    public func notifications(next: URL? = nil, credentials: Credentials) async throws -> CollectionPage<InboxNotification> {
        try await loadUUIDPage(path: "/rest/v1/me/notifications", filter: nil, next: next, credentials: credentials)
    }

    public func unreadNotificationCount(credentials: Credentials) async throws -> Int {
        let request = authorizedRequest(path: "/rest/v1/me/notifications/unread-count", credentials: credentials)
        let (value, _): (UnreadNotifications, HTTPURLResponse) = try await decode(request)
        guard value.notificationUnreadCount >= 0 else { throw OpenBookError.message(L10n.text("notifications.invalidCount")) }
        return value.notificationUnreadCount
    }

    public func markNotificationsRead(id: String? = nil, credentials: Credentials) async throws {
        var path = "/rest/v1/me/notifications"
        if let id {
            guard let uuid = UUID(uuidString: id) else { throw OpenBookError.message(L10n.text("notifications.invalidID")) }
            path += "/\(uuid.uuidString.lowercased())"
        }
        var request = authorizedRequest(path: path, credentials: credentials)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"notificationRead":true}"#.utf8)
        let (_, reply) = try await response(request)
        guard reply.statusCode == 204 else { throw OpenBookError.message(L10n.text("notifications.readUncertain")) }
    }

    public func collections(source: CollectionSource, next: URL? = nil,
                            credentials: Credentials) async throws -> CollectionPage<SavedCollection> {
        switch source {
        case .mine(let item):
            if let item { try validateCollectionID(item.id) }
            return try await loadUUIDPage(path: "/rest/v1/me/collections", filter: item?.parameter,
                                                next: next, credentials: credentials)
        case .person(let id):
            try validateCollectionID(id)
            return try await loadUUIDPage(path: "/rest/v1/persons/\(id.lowercased())/collections", filter: nil,
                                                next: next, credentials: credentials)
        }
    }

    public func collectionPeople(id: String, next: URL? = nil,
                                 credentials: Credentials) async throws -> CollectionPage<CollectionPerson> {
        let path = try collectionPath(id)
        return try await loadUUIDPage(path: path + "/persons", filter: nil, next: next, credentials: credentials)
    }

    public func collection(id: String, credentials: Credentials) async throws -> SavedCollection {
        let request = try authorizedRequest(path: collectionPath(id), credentials: credentials)
        let (value, _): (SavedCollection, HTTPURLResponse) = try await decode(request)
        try validateCollection(value, for: id)
        return value
    }

    public func createCollection(name: String, visibility: CollectionVisibility, item: CollectionItem?,
                                 credentials: Credentials) async throws -> SavedCollection? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...100).contains(name.unicodeScalars.count) else {
            throw OpenBookError.message(L10n.text("collection.nameLimit"))
        }
        if let item { try validateCollectionID(item.id) }
        var fields = ["collectionName": name, "collectionVisibility": visibility.rawValue]
        if let item { fields[item.parameter.name] = item.id }
        var request = authorizedRequest(path: "/rest/v1/collections", credentials: credentials)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(fields)
        let (data, reply) = try await response(request)
        guard reply.statusCode == 201 else { throw OpenBookError.message(L10n.text("collection.createUncertain")) }
        return try? JSONDecoder().decode(SavedCollection.self, from: data)
    }

    public func updateCollection(id: String, description: String?, descriptionChanged: Bool, visibility: CollectionVisibility?,
                                 credentials: Credentials) async throws -> SavedCollection {
        guard (description?.unicodeScalars.count ?? 0) <= 2000 else {
            throw OpenBookError.message(L10n.text("collection.descriptionLimit"))
        }
        var fields: [String: String?] = [:]
        if descriptionChanged { fields.updateValue(description, forKey: "collectionDescription") }
        if let visibility { fields["collectionVisibility"] = visibility.rawValue }
        guard !fields.isEmpty else { throw OpenBookError.message(L10n.text("edit.unchanged")) }
        var request = try authorizedRequest(path: collectionPath(id), credentials: credentials)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(fields)
        let (value, reply): (SavedCollection, HTTPURLResponse) = try await decode(request)
        guard reply.statusCode == 200 else { throw OpenBookError.message(L10n.text("collection.editUncertain")) }
        try validateCollection(value, for: id)
        return value
    }

    public func setCollectionMembership(_ saved: Bool, item: CollectionItem, collectionID: String,
                                        credentials: Credentials) async throws {
        let path = try collectionPath(collectionID)
        try validateCollectionID(item.id)
        var request = authorizedRequest(path: "\(path)/\(item.resource)/\(item.id)", credentials: credentials)
        request.httpMethod = saved ? "PUT" : "DELETE"
        let (_, reply) = try await response(request)
        guard reply.statusCode == 204 else { throw OpenBookError.message(L10n.text("collection.saveUncertain")) }
    }

    private func validateCollectionID(_ id: String) throws {
        guard UUID(uuidString: id) != nil else { throw OpenBookError.message(L10n.text("resource.invalidID")) }
    }

    private func collectionPath(_ id: String) throws -> String {
        try validateCollectionID(id)
        return "/rest/v1/collections/\(id.lowercased())"
    }

    private func validateCollection(_ value: SavedCollection, for id: String) throws {
        guard value.id.lowercased() == id.lowercased() else {
            throw OpenBookError.message(L10n.text("collection.mismatch"))
        }
    }

    public func conversations(next: URL?, credentials: Credentials) async throws -> CollectionPage<Conversation> {
        try await loadUUIDPage(path: "/rest/v1/me/conversations", filter: nil, next: next, credentials: credentials)
    }

    public func conversation(_ id: UUID, readThrough: UUID? = nil, credentials: Credentials) async throws -> Conversation {
        var request = authorizedRequest(path: "/rest/v1/conversations/\(id.uuidString.lowercased())", credentials: credentials)
        if let readThrough {
            request.httpMethod = "PATCH"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(["conversationLastReadMessageId": readThrough.uuidString.lowercased()])
        }
        let (value, _): (Conversation, HTTPURLResponse) = try await decode(request)
        guard value.conversationId == id else { throw OpenBookError.message(L10n.text("conversation.invalid")) }
        return value
    }

    public func messages(_ id: UUID, page: MessagePage, credentials: Credentials) async throws -> CollectionPage<PrivateMessage> {
        let path = "/rest/v1/conversations/\(id.uuidString.lowercased())/messages"
        var request = authorizedRequest(path: path, credentials: credentials)
        let cursor: String
        switch page {
        case .latest: cursor = "before"
        case .newer(let anchor):
            cursor = "after"
            request = authorizedRequest(path: path, query: [URLQueryItem(name: cursor, value: anchor.uuidString.lowercased())],
                                        credentials: credentials)
        case .older(let link), .continuation(let link):
            if case .older = page { cursor = "before" } else { cursor = "after" }
            try validateUUIDPage(link, path: path, filter: nil, instance: credentials.instance, cursor: cursor)
            request.url = link
        }
        let (items, reply): ([PrivateMessage], HTTPURLResponse) = try await decode(request)
        guard items.allSatisfy({ $0.messageConversationId == id }) else {
            throw OpenBookError.message(L10n.text("conversation.mismatch"))
        }
        let next = try items.isEmpty ? nil : nextLink(reply, relativeTo: request.url)
        if let next {
            try validateUUIDPage(next, path: path, filter: nil, instance: credentials.instance, cursor: cursor)
            try validateUUIDAnchor(next, lastID: cursor == "before" ? items.first?.id : items.last?.id, cursor: cursor)
        }
        return CollectionPage(items: items, next: next)
    }

    // A 201 confirms local creation even when the response body is unreadable.
    public func sendMessage(_ text: String, to recipient: MessageRecipient, share: MessageShare? = nil,
                            credentials: Credentials) async throws -> PrivateMessage? {
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty || share != nil, content.unicodeScalars.count <= 5000 else { throw MessageSendError.invalidText }
        let path: String
        switch recipient {
        case .person(let id): path = "/rest/v1/persons/\(id.uuidString.lowercased())/messages"
        case .conversation(let id): path = "/rest/v1/conversations/\(id.uuidString.lowercased())/messages"
        }
        var request = authorizedRequest(path: path, credentials: credentials)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        struct Payload: Encodable {
            let messageContent: String?
            let messageShare: MessageShare?
        }
        request.httpBody = try JSONEncoder().encode(Payload(messageContent: content.isEmpty ? nil : content, messageShare: share))
        do {
            let (data, reply) = try await response(request, validation: .privateMessage)
            guard reply.statusCode == 201 else { throw MessageSendError.uncertain }
            let message = try? JSONDecoder().decode(PrivateMessage.self, from: data)
            if case .conversation(let id) = recipient, message?.messageConversationId != id { return nil }
            return message
        } catch OpenBookError.http(let status, let reason) where (400...499).contains(status) {
            throw OpenBookError.http(status, reason)
        } catch {
            throw MessageSendError.uncertain
        }
    }

    private func loadUUIDPage<Item: Decodable & Identifiable & Sendable>(
        path: String, filter: URLQueryItem?, next: URL?, credentials: Credentials
    ) async throws -> CollectionPage<Item> where Item.ID == String {
        var query = [URLQueryItem(name: "limit", value: "20")]
        if let filter { query.append(filter) }
        var request = authorizedRequest(path: path, query: query, credentials: credentials)
        if let next {
            try validateUUIDPage(next, path: path, filter: filter, instance: credentials.instance)
            request.url = next
        }
        let (items, reply): ([Item], HTTPURLResponse) = try await decode(request)
        let link = try items.isEmpty ? nil : nextLink(reply, relativeTo: request.url)
        if let link {
            try validateUUIDPage(link, path: path, filter: filter, instance: credentials.instance)
            try validateUUIDAnchor(link, lastID: items.last?.id)
        }
        return CollectionPage(items: items, next: link)
    }

    private func validateUUIDPage(_ link: URL, path: String, filter: URLQueryItem?, instance: Instance, cursor: String = "after") throws {
        let origin = instance.origin
        let port = origin.scheme == "https" ? 443 : 80
        let parts = URLComponents(url: link, resolvingAgainstBaseURL: false)
        let query = parts?.queryItems ?? []
        let keys = Set(query.map(\.name))
        var allowedKeys: Set<String> = [cursor, "limit"]
        if let filter { allowedKeys.insert(filter.name) }
        let anchor = query.first { $0.name == cursor }?.value
        let limit = query.first { $0.name == "limit" }
        guard link.scheme == origin.scheme, link.host == origin.host,
              (link.port ?? port) == (origin.port ?? port),
              link.user == nil, link.password == nil, link.fragment == nil, parts?.percentEncodedPath == path,
              keys.count == query.count, keys.isSubset(of: allowedKeys),
              anchor.flatMap(UUID.init(uuidString:)) != nil,
              limit.map({ $0.value.flatMap(Int.init).map { (1...100).contains($0) } ?? false }) ?? true,
              filter.map({ query.contains($0) }) ?? true else {
            throw OpenBookError.message(L10n.text("page.wrongList"))
        }
    }

    private func validateUUIDAnchor(_ link: URL, lastID: String?, cursor: String = "after") throws {
        let anchor = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == cursor }?.value
        guard let lastID, anchor?.lowercased() == lastID.lowercased() else {
            throw OpenBookError.message(L10n.text("page.wrongCursor"))
        }
    }

    private func authorizedRequest(path: String, query: [URLQueryItem] = [], credentials: Credentials) -> URLRequest {
        var request = URLRequest(url: credentials.instance.url(path, query: query))
        request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func personRequest(id: String, suffix: String = "", query: [URLQueryItem] = [], credentials: Credentials) throws -> URLRequest {
        guard UUID(uuidString: id) != nil else { throw OpenBookError.message(L10n.text("people.uuid")) }
        return authorizedRequest(path: "/rest/v1/persons/\(id)\(suffix)", query: query, credentials: credentials)
    }

    private enum ValidationContext {
        case standard, locationPublication, hashtagSearch, privateMessage, accountDeletion
    }

    private enum SearchCapabilityError: Error {
        case unsupportedHashtags
    }

    private func decode<T: Decodable>(_ input: URLRequest, tokenExchange: Bool = false,
                                      validation: ValidationContext = .standard) async throws -> (T, HTTPURLResponse) {
        let (data, response) = try await response(input, tokenExchange: tokenExchange, validation: validation)
        do { return (try JSONDecoder().decode(T.self, from: data), response) }
        catch { throw OpenBookError.message(L10n.text("server.schema")) }
    }

    private func response(_ input: URLRequest, tokenExchange: Bool = false, uploadFile: URL? = nil, uploadDelegate: NoRedirects? = nil,
                          validation: ValidationContext = .standard) async throws -> (Data, HTTPURLResponse) {
        var request = input
        request.setValue("application/json, application/problem+json", forHTTPHeaderField: "Accept")
        request.setValue(L10n.language, forHTTPHeaderField: "Accept-Language")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let data: Data
        let rawResponse: URLResponse
        if let uploadFile { (data, rawResponse) = try await session.upload(for: request, fromFile: uploadFile, delegate: uploadDelegate) }
        else { (data, rawResponse) = try await session.data(for: request) }
        guard let response = rawResponse as? HTTPURLResponse else { throw OpenBookError.message(L10n.text("server.invalid")) }
        guard (200..<300).contains(response.statusCode) else {
            let problem = try? JSONDecoder().decode(Problem.self, from: data)
            if validation == .accountDeletion {
                // Never display a response that might echo the submitted code.
                switch response.statusCode {
                case 401: throw DeletionFailure.unauthorized
                case 403: throw DeletionFailure.forbidden
                case 404, 405, 501: throw DeletionFailure.unavailable
                case 409: throw DeletionFailure.conflict
                case 422 where problem?.errors?["account"] != nil: throw DeletionFailure.administrator
                case 422: throw DeletionFailure.invalidCode
                case 429: throw DeletionFailure.limited
                default: throw DeletionFailure.unconfirmed
                }
            }
            if validation == .hashtagSearch, response.statusCode == 422,
               let fields = problem?.errors?.keys, Set(fields) == ["type"] {
                // Older search endpoints accept only type=profile. Keep genuine query
                // validation errors distinct and avoid an extra request for every term.
                throw SearchCapabilityError.unsupportedHashtags
            }
            if validation == .locationPublication, response.statusCode == 422, let fields = problem?.errors?.keys, !fields.isEmpty,
               fields.allSatisfy({ $0 == "postAttributes" || $0 == "postAttributes.postLocation" || $0.hasPrefix("postAttributes.postLocation.") }) {
                throw OpenBookError.http(422, L10n.text("location.rejected"))
            }
            if validation == .privateMessage, response.statusCode == 422,
               let fields = problem?.errors?.keys, fields.contains(where: { $0 == "messageShare" || $0.hasPrefix("messageShare.") }) {
                throw OpenBookError.http(422, L10n.text("share.rejected"))
            }
            if response.statusCode == 403, problem?.code == "emailVerificationRequired" {
                if validation == .privateMessage {
                    throw OpenBookError.http(403, L10n.text("messages.verifyEmail"))
                }
                throw OpenBookError.http(403, L10n.text("composer.verifyEmail"))
            }
            if tokenExchange, [400, 401].contains(response.statusCode) {
                switch problem?.error {
                case "invalid_grant": throw OAuthTokenError.invalidGrant
                case "invalid_client": throw OAuthTokenError.invalidClient
                case "unauthorized_client": throw OAuthTokenError.unauthorizedClient
                default:
                    if response.statusCode == 401 { throw OAuthTokenError.authenticationRejected }
                }
            }
            let fallback: String
            switch response.statusCode {
            case 401: fallback = L10n.text("auth.expired")
            case 403: fallback = L10n.text("server.forbidden")
            case 404: fallback = L10n.text("server.missing")
            case 429: fallback = L10n.text("server.rateLimit")
            case 503: fallback = L10n.text("server.unavailable")
            case 300..<400: fallback = L10n.text("server.redirect")
            default: fallback = L10n.text("server.failed")
            }
            // OAuth errors may contain sensitive values: show only controlled messages for them.
            let validation = response.statusCode == 422 ? problem?.errors?.sorted(by: { $0.key < $1.key }).flatMap(\.value).joined(separator: "\n") : nil
            let message = (response.statusCode == 401 || problem?.error != nil) ? fallback : (problem?.detail ?? validation.flatMap { $0.isEmpty ? nil : $0 } ?? problem?.title ?? fallback)
            throw OpenBookError.http(response.statusCode, message)
        }
        return (data, response)
    }
}

private struct UnreadNotifications: Decodable {
    let notificationUnreadCount: Int
}

private struct ProfileSearchResponse: Decodable {
    let profiles: [PersonReference]
}

private struct Problem: Decodable {
    let code: String?
    let title: String?
    let detail: String?
    let error: String?
    let errors: [String: [String]]?
}
