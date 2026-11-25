import AppKit
import Foundation
import Security
import HuddleCore

enum SpotifyError: LocalizedError {
    case notConnected, loginExpired, noDevice, notPremium, rateLimited(Int?), offline, tokenSave, other(String)
    var errorDescription: String? {
        switch self {
        case .notConnected: return "Spotify isn't connected yet. Tap me to set it up 🔌"
        case .loginExpired: return "Spotify login expired, tap me and connect again 🔑"
        case .noDevice: return "Open Spotify and press play once, then try again 📱"
        case .notPremium: return "Queueing needs Spotify Premium 😔"
        case .rateLimited(let s): return "Spotify says slow down, try again in \(s ?? 5)s 🐢"
        case .offline: return "Can't reach Spotify, check your connection 📡"
        case .tokenSave: return "Couldn't save the Spotify login to disk 💾"
        case .other(let m): return m
        }
    }

    /// Cancellation stays cancellation, URLError means offline, anything else is a generic failure.
    static func from(_ e: Error) -> Error {
        if e is CancellationError { return e }
        if let u = e as? URLError { return u.code == .cancelled ? CancellationError() : SpotifyError.offline }
        return SpotifyError.other("Spotify request failed 😕")
    }
}

/// Refresh token: private file (HuddleCore.TokenFile). Access token: memory only. Client ID: UserDefaults (not a secret). No client secret.
@MainActor
final class SpotifyAuth: ObservableObject {
    nonisolated static let service = "dev.agenthuddle.spotify"
    static let scopes = ["user-modify-playback-state", "user-read-playback-state"]
    private static let clientKey = "spotifyClientID"

    @Published private(set) var connected = false
    @Published private(set) var checking = true            // the token file read runs in the background after launch
    @Published private(set) var tokenUnreadable = false    // the file exists but could not be read; it is left alone
    @Published var loginMessage: String?          // "Waiting for the browser…" / "Login failed"
    private var accessToken: String?
    private var expiry = Date.distantPast
    private let gate = LoginGate()
    private let port: UInt16
    private var refreshTask: Task<String, Error>?
    private var exchangeTask: Task<Void, Never>?
    private var generation = 0                    // bumped by disconnect(); a result from an older generation is dropped
    var serverListening = false                   // set by main.swift from the HTTP server's state
    var onLoginResult: ((String) -> Void)?        // the DJ bubble reports how the browser login ended

    init(port: UInt16) {
        self.port = port
        if HuddleServer.envDebug { checking = false; return }   // debug copies never touch the Keychain (it would prompt the user)
        let gen = generation
        Task { [weak self] in
            let r = await Self.offMain { Self.loadAtLaunch() }
            guard let self, gen == self.generation else { return }   // disconnect() already settled the state
            checking = false
            if case .token = r { connected = true } else { connected = false }
            tokenUnreadable = r == .unreadable
        }
    }

    var clientID: String {
        get { UserDefaults.standard.string(forKey: Self.clientKey) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.clientKey) }
    }
    var redirectURI: String { "http://127.0.0.1:\(port)/spotify/callback" }

    // MARK: login

    func startLogin() {
        guard !clientID.isEmpty else { loginMessage = "Paste your Client ID first 📋"; return }
        guard serverListening else { loginMessage = "Agent Huddle's local server isn't running, so Spotify login can't finish"; return }
        let l = gate.begin()
        guard let url = PKCE.authorizeURL(clientID: clientID, redirectURI: redirectURI, scopes: Self.scopes,
                                          state: l.state, challenge: PKCE.challenge(for: l.verifier)) else { loginMessage = "Bad Client ID"; return }
        loginMessage = "Finish the login in your browser 🌐"
        NSWorkspace.shared.open(url)
    }

    /// Registered as the GET /spotify/callback handler. Never reflects the query into the page.
    func handleCallback(_ q: [String: String]) -> (status: Int, html: String) {
        guard gate.inFlight, let verifier = gate.take(state: q["state"]) else { return (400, Self.page("Login failed", "Nothing to do here. You can close this tab.")) }
        guard let code = q["code"], q["error"] == nil else {
            loginMessage = "Spotify login was cancelled"
            onLoginResult?("Spotify login was cancelled")
            return (400, Self.page("Login failed", "You can close this tab."))
        }
        exchangeTask = Task { [weak self] in
            do {
                try await self?.exchange(code: code, verifier: verifier)
                self?.loginMessage = nil
                self?.onLoginResult?("Spotify connected 🎧")
            } catch is CancellationError {
            } catch {
                let m = (error as? SpotifyError)?.errorDescription ?? "Login failed"
                self?.loginMessage = m
                self?.onLoginResult?(m)
            }
        }
        return (200, Self.page("All done here", "You can close this tab and go back to Agent Huddle."))
    }

    private static func page(_ title: String, _ msg: String) -> String {
        "<!doctype html><meta charset=utf-8><title>\(title)</title><body style=\"font:16px -apple-system,sans-serif;text-align:center;margin-top:20vh\"><h2>\(title)</h2><p>\(msg)</p>"
    }

    // MARK: tokens

    private func exchange(code: String, verifier: String) async throws {
        try await tokenRequest(["grant_type": "authorization_code", "code": code, "redirect_uri": redirectURI,
                                "client_id": clientID, "code_verifier": verifier])
    }

    /// Valid access token, refreshing first when it is missing or about to expire.
    func token(forceRefresh: Bool = false) async throws -> String {
        if !forceRefresh, let t = accessToken, expiry > Date().addingTimeInterval(30) { return t }
        if let t = refreshTask { return try await t.value }
        let task = Task { [clientID] () -> String in
            guard case .token(let refresh) = await Self.offMain({ TokenFile.read() }) else { throw SpotifyError.notConnected }
            return try await self.refreshed(refresh, clientID)
        }
        refreshTask = task
        defer { if refreshTask == task { refreshTask = nil } }
        return try await task.value
    }

    private func refreshed(_ refresh: String, _ clientID: String) async throws -> String {
        try await tokenRequest(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": clientID])
        return accessToken ?? ""
    }

    @discardableResult
    private func tokenRequest(_ params: [String: String]) async throws -> Void {
        var r = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        r.httpMethod = "POST"
        r.timeoutInterval = 15
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(Self.form(params).utf8)
        let gen = generation
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await URLSession.shared.data(for: r) } catch { throw SpotifyError.from(error) }
        guard gen == generation, !Task.isCancelled else { throw CancellationError() }   // disconnected meanwhile: drop it
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard status == 200, let at = o["access_token"] as? String else {
            if (o["error"] as? String) == "invalid_grant" {
                // Only a refused refresh token means the stored one is dead; a bad authorization code says nothing about it.
                if params["grant_type"] == "refresh_token" { Self.deleteInBackground(); accessToken = nil; connected = false }
                throw SpotifyError.loginExpired
            }
            if status == 429 { throw SpotifyError.rateLimited(nil) }
            throw SpotifyError.other("Spotify login failed 😕")
        }
        let rt = o["refresh_token"] as? String   // a refresh may omit a new one: keep the old
        if params["grant_type"] == "authorization_code" && rt == nil { throw SpotifyError.other("Spotify login failed 😕") }
        if let rt {
            let saved = await Self.offMain { (try? TokenFile.write(rt)) != nil }
            guard gen == generation else { Self.deleteInBackground(); throw CancellationError() }   // disconnected during the write: undo it
            guard saved else { throw SpotifyError.tokenSave }   // nothing saved: do not look connected
        }
        accessToken = at
        expiry = Date().addingTimeInterval((o["expires_in"] as? Double) ?? 3600)
        connected = true
        tokenUnreadable = false
    }

    func disconnect() {
        generation += 1
        refreshTask?.cancel(); refreshTask = nil
        exchangeTask?.cancel(); exchangeTask = nil
        Self.deleteInBackground()
        accessToken = nil
        expiry = .distantPast
        gate.cancel()
        connected = false
        checking = false
        tokenUnreadable = false
    }

    private static func form(_ p: [String: String]) -> String {
        let ok = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return p.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: ok) ?? "")" }.joined(separator: "&")
    }

    // MARK: storage

    // File I/O and the one-time Keychain read can block (the Keychain on a user prompt), so every call goes through this serial queue.
    private static let ioQueue = DispatchQueue(label: "dev.agenthuddle.spotify-token")
    static func offMain<T>(_ f: @escaping () -> T) async -> T {
        await withCheckedContinuation { c in ioQueue.async { c.resume(returning: f()) } }
    }
    static func deleteInBackground() { ioQueue.async { TokenFile.delete() } }

    private nonisolated static let migratedKey = "spotifyKeychainMigrated"

    /// Reads the token file. Once ever, when there is no file, moves the token from the old Keychain item into it;
    /// after that attempt (whatever its result) the app never calls SecItem* again.
    nonisolated static func loadAtLaunch() -> TokenFile.ReadResult {
        let r = TokenFile.read()
        guard r == .missing, !UserDefaults.standard.bool(forKey: migratedKey) else { return r }
        UserDefaults.standard.set(true, forKey: migratedKey)
        guard let old = legacyKeychainRead() else { return .missing }
        guard (try? TokenFile.write(old)) != nil else { return .token(old) }   // keep the Keychain item if the file could not be written
        legacyKeychainDelete()
        return .token(old)
    }

    // Legacy Keychain item (generic password, service dev.agenthuddle.spotify): migration only.
    nonisolated private static func legacyQuery() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "refresh-token"]
    }
    nonisolated private static func legacyKeychainRead() -> String? {
        var q = legacyQuery()
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    nonisolated private static func legacyKeychainDelete() { SecItemDelete(legacyQuery() as CFDictionary) }
}
