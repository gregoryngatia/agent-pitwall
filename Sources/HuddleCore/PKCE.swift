import Foundation
import CryptoKit
import Security

/// Pure OAuth 2.0 PKCE helpers (RFC 7636) plus the "one login in flight" gate. No networking, no secrets stored.
public enum PKCE {
    static func randomBytes(_ n: Int) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: n)
        let status = SecRandomCopyBytes(kSecRandomDefault, n, &b)
        precondition(status == errSecSuccess, "no randomness (SecRandomCopyBytes \(status))")
        return b
    }

    public static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// 64 chars from the unreserved set (RFC allows 43...128).
    public static func makeVerifier() -> String {
        let cs = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")   // exactly 64 (".~" omitted)
        // 256 % 64 == 0, so the modulo is unbiased
        return String(randomBytes(64).map { cs[Int($0) % cs.count] })
    }

    public static func challenge(for verifier: String) -> String {
        base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    public static func makeState() -> String { base64url(Data(randomBytes(24))) }

    /// URL with query items where a literal `+` is sent as `%2B` (URLQueryItem leaves it, and servers read it as a space).
    public static func queryURL(_ base: String, _ items: [URLQueryItem]) -> URL? {
        guard var c = URLComponents(string: base) else { return nil }
        c.queryItems = items
        let q = c.percentEncodedQuery
        c.percentEncodedQuery = q?.replacingOccurrences(of: "+", with: "%2B")
        return c.url
    }

    public static func authorizeURL(clientID: String, redirectURI: String, scopes: [String], state: String, challenge: String) -> URL? {
        var c = URLComponents(string: "https://accounts.spotify.com/authorize")
        c?.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
        ]
        return c?.url
    }
}

/// Holds at most one pending login. `take` succeeds only for the matching `state`, once, before expiry.
public final class LoginGate {
    private var pending: (state: String, verifier: String, started: Date)?
    private let lifetime: TimeInterval
    public init(lifetime: TimeInterval = 300) { self.lifetime = lifetime }

    public var inFlight: Bool {
        if let p = pending, Date().timeIntervalSince(p.started) < lifetime { return true }
        return false
    }

    /// Starts a login (replacing any earlier one) and returns (state, verifier).
    public func begin() -> (state: String, verifier: String) {
        let p = (state: PKCE.makeState(), verifier: PKCE.makeVerifier(), started: Date())
        pending = p
        return (p.state, p.verifier)
    }

    /// Returns the verifier if a login is in flight and `state` matches and consumes the login (single use).
    public func take(state: String?) -> String? {
        guard inFlight, let p = pending, let s = state, s.utf8.count == p.state.utf8.count,
              zip(s.utf8, p.state.utf8).reduce(0, { $0 | ($1.0 ^ $1.1) }) == 0 else { return nil }
        pending = nil
        return p.verifier
    }

    public func cancel() { pending = nil }
}
