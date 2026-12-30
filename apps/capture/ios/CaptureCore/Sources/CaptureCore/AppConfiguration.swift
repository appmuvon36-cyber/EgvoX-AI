import Foundation

/// Public runtime configuration, supplied by the build (xcconfig → Info.plist).
///
/// Only publishable values belong here. Missing or unsafe values fail closed: the app shows a configuration error
/// instead of calling an unknown backend.
public struct AppConfiguration: Equatable, Sendable {
    public enum Key: String, CaseIterable, Sendable {
        case apiURL = "EGVOX_API_URL"
        case supabaseURL = "EGVOX_SUPABASE_URL"
        case supabasePublishableKey = "EGVOX_SUPABASE_PUBLISHABLE_KEY"
        case webURL = "EGVOX_WEB_URL"
    }

    public enum Failure: Error, Equatable, Sendable {
        case missing(Key)
        case invalidURL(Key)
        /// A secret or service-role key was supplied where only a publishable key is allowed.
        case privilegedKey
    }

    public let apiURL: URL
    public let supabaseURL: URL
    public let supabasePublishableKey: String
    public let webURL: URL

    /// - Parameter allowsLoopback: accepts `http` for a local stack. Debug builds only.
    public init(values: [String: Any], allowsLoopback: Bool = false) throws(Failure) {
        apiURL = try Self.url(.apiURL, in: values, allowsLoopback: allowsLoopback)
        supabaseURL = try Self.url(.supabaseURL, in: values, allowsLoopback: allowsLoopback)
        webURL = try Self.url(.webURL, in: values, allowsLoopback: allowsLoopback)
        let key = try Self.string(.supabasePublishableKey, in: values)
        guard !Self.isPrivileged(key) else { throw .privilegedKey }
        supabasePublishableKey = key
    }

    /// A page of the EgvoX Web app in the user's language. English pages have no prefix.
    public func webPage(_ path: String, query: [URLQueryItem] = [], language: String) -> URL {
        let page = webURL.appending(path: language == "en" ? path : "\(language)/\(path)")
        return query.isEmpty ? page : page.appending(queryItems: query)
    }

    private static func string(_ key: Key, in values: [String: Any]) throws(Failure) -> String {
        let value = (values[key.rawValue] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // An unresolved build setting is left as "$(NAME)".
        guard !value.isEmpty, !value.hasPrefix("$(") else { throw .missing(key) }
        return value
    }

    private static func url(_ key: Key, in values: [String: Any], allowsLoopback: Bool) throws(Failure) -> URL {
        var text = try string(key, in: values)
        while text.hasSuffix("/") { text.removeLast() }
        guard let parts = URLComponents(string: text), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              let url = parts.url else { throw .invalidURL(key) }
        let isLoopback = host == "localhost" || host == "127.0.0.1"
        guard parts.scheme == "https" || (allowsLoopback && parts.scheme == "http" && isLoopback) else { throw .invalidURL(key) }
        return url
    }

    /// Detects Supabase secret keys: the `sb_secret_` format, or a legacy JWT whose role is not `anon`.
    static func isPrivileged(_ key: String) -> Bool {
        if key.hasPrefix("sb_secret_") { return true }
        let segments = key.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3, let payload = Data(base64URL: String(segments[1])),
              let claims = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let role = claims["role"] as? String else { return false }
        return role != "anon"
    }
}

extension Data {
    init?(base64URL text: String) {
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        self.init(base64Encoded: base64)
    }
}
