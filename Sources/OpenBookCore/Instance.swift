import Foundation

public struct Instance: Codable, Hashable, Sendable {
    public let origin: URL

    public init(_ input: String) throws {
        let address = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = address.lowercased()
        let prefix = ["https://", "http://"].first { lower.hasPrefix($0) }
        if prefix == nil && (lower.hasPrefix("https:") || lower.hasPrefix("http:")) {
            throw OpenBookError.message("Usa https:// oppure inserisci solo il nome dell’istanza.")
        }
        let absoluteAddress = prefix == nil ? "https://\(address)" : address
        guard var parts = URLComponents(string: absoluteAddress),
              let host = parts.host, !host.isEmpty,
              !host.contains(":") || (host.hasPrefix("[") && host.hasSuffix("]")),
              parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else {
            throw OpenBookError.message("Inserisci l’indirizzo dell’istanza, per esempio social.example.org, senza percorsi.")
        }
        let scheme = parts.scheme?.lowercased()
        let loopback = ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host.lowercased())
        guard scheme == "https" || (scheme == "http" && loopback) else {
            throw OpenBookError.message("Usa HTTPS. HTTP è consentito solo su localhost per lo sviluppo.")
        }
        // Foundation can report nil for both a missing port and an empty or overflowing one.
        // Inspect the original authority, leaving bracketed IPv6 literals intact.
        let authority = address.dropFirst(prefix?.count ?? 0).prefix { $0 != "/" }
        if !authority.hasSuffix("]"), let separator = authority.lastIndex(of: ":") {
            let digits = authority[authority.index(after: separator)...]
            guard digits.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let port = UInt16(digits), port > 0, parts.port == Int(port) else {
                throw OpenBookError.message("Inserisci una porta compresa tra 1 e 65535.")
            }
        }
        parts.scheme = scheme
        parts.host = host.lowercased()
        parts.path = ""
        guard let url = parts.url else { throw OpenBookError.message("Indirizzo non valido.") }
        origin = url
    }

    public func url(_ path: String, query: [URLQueryItem] = []) -> URL {
        var parts = URLComponents(url: origin, resolvingAgainstBaseURL: false)!
        parts.path = path
        parts.queryItems = query.isEmpty ? nil : query
        // Form-style query parsers treat a bare plus as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }
}

public enum OpenBookError: LocalizedError, Sendable {
    case message(String)
    case http(Int, String)

    public var errorDescription: String? {
        switch self {
        case .message(let text): return text
        case .http(let status, let text): return "\(text) (HTTP \(status))"
        }
    }
}
