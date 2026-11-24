import Foundation
import HuddleCore

struct Track: Identifiable, Equatable {
    let name: String
    let artists: String
    let uri: String
    let durationMs: Int
    var id: String { uri }
    var duration: String { String(format: "%d:%02d", durationMs / 60000, durationMs / 1000 % 60) }
}

extension Notification.Name { static let huddleSongQueued = Notification.Name("HuddleSongQueued") }

@MainActor
final class SpotifyAPI {
    private let auth: SpotifyAuth
    init(auth: SpotifyAuth) { self.auth = auth }

    func search(_ query: String) async throws -> [Track] {
        let url = PKCE.queryURL("https://api.spotify.com/v1/search",
                                [URLQueryItem(name: "q", value: query), URLQueryItem(name: "type", value: "track"), URLQueryItem(name: "limit", value: "5")])!
        let (_, data) = try await call("GET", url)
        let items = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])
            .flatMap { $0["tracks"] as? [String: Any] }.flatMap { $0["items"] as? [[String: Any]] } ?? []
        return items.prefix(5).compactMap { i in
            guard let n = i["name"] as? String, let u = i["uri"] as? String else { return nil }
            let a = (i["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }.joined(separator: ", ")
            return Track(name: n, artists: a, uri: u, durationMs: i["duration_ms"] as? Int ?? 0)
        }
    }

    func queue(uri: String) async throws {
        _ = try await call("POST", PKCE.queryURL("https://api.spotify.com/v1/me/player/queue", [URLQueryItem(name: "uri", value: uri)])!)
        NotificationCenter.default.post(name: .huddleSongQueued, object: nil)
    }

    /// GET /v1/me/player: 204 (no active device) means not playing.
    func isPlaying() async throws -> Bool {
        let (s, data) = try await call("GET", URL(string: "https://api.spotify.com/v1/me/player")!)
        guard s != 204, let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        return j["is_playing"] as? Bool ?? false
    }

    /// Playback controls: PUT pause|play, POST next|previous. Needs Premium and an active device.
    func control(_ method: String, _ action: String) async throws {
        _ = try await call(method, URL(string: "https://api.spotify.com/v1/me/player/\(action)")!)
    }

    /// Plays one track right now (PUT /me/player/play). shortcut: replaces the current playlist context, so playback stops after the track; upgrade by queue+next once Spotify's queue is read back.
    func play(uri: String) async throws {
        guard let device = try await deviceID() else { throw SpotifyError.noDevice }   // a device named explicitly also works when Spotify is open but idle
        _ = try await call("PUT", PKCE.queryURL("https://api.spotify.com/v1/me/player/play", [URLQueryItem(name: "device_id", value: device)])!,
                           body: Data(#"{"uris":["\#(uri)"]}"#.utf8))
        NotificationCenter.default.post(name: .huddleSongQueued, object: nil)
    }

    /// The active device, else the first one Spotify allows commands on. nil means Spotify is not open anywhere.
    func deviceID() async throws -> String? {
        let (_, data) = try await call("GET", URL(string: "https://api.spotify.com/v1/me/player/devices")!)
        let all = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["devices"] as? [[String: Any]] ?? []
        let usable = all.filter { $0["is_restricted"] as? Bool != true }
        return (usable.first { $0["is_active"] as? Bool == true } ?? usable.first)?["id"] as? String
    }

    func setVolume(_ percent: Int) async throws {
        _ = try await call("PUT", PKCE.queryURL("https://api.spotify.com/v1/me/player/volume",
                                                [URLQueryItem(name: "volume_percent", value: String(min(max(percent, 0), 100)))])!)
    }

    /// Current device volume, nil when nothing is playing or the device hides it.
    func volume() async throws -> Int? {
        let (s, data) = try await call("GET", URL(string: "https://api.spotify.com/v1/me/player")!)
        guard s != 204, let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return (j["device"] as? [String: Any])?["volume_percent"] as? Int
    }

    /// One automatic refresh-and-retry on 401.
    private func call(_ method: String, _ url: URL, body: Data? = nil) async throws -> (Int, Data) {
        for attempt in 0..<2 {
            let t = try await auth.token(forceRefresh: attempt == 1)
            var r = URLRequest(url: url)
            r.httpMethod = method
            r.timeoutInterval = 15
            r.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
            if method == "POST" || method == "PUT" { r.httpBody = body ?? Data() }
            if body != nil { r.setValue("application/json", forHTTPHeaderField: "Content-Type") }   // empty body so the request carries Content-Length: 0 (else 411)
            let (data, resp): (Data, URLResponse)
            do { (data, resp) = try await URLSession.shared.data(for: r) } catch { throw SpotifyError.from(error) }
            let s = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if !(200..<300).contains(s) { Self.log(method, url, s, data) }
            switch s {
            case 200..<300: return (s, data)
            case 401 where attempt == 0: continue
            case 502...504 where attempt == 0: try? await Task.sleep(nanoseconds: 700_000_000); continue   // Spotify's gateway hiccups are usually momentary
            case 401: throw SpotifyError.loginExpired
            case 429: throw SpotifyError.rateLimited(Int((resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After") ?? ""))
            default: throw Self.map(s, data)
            }
        }
        throw SpotifyError.loginExpired
    }

    /// Spotify's own explanation: `{"error":{"reason","message"}}`, `{"error":"..","error_description":".."}` or plain text.
    private static func detail(_ data: Data) -> (reason: String, message: String) {
        let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let e = j?["error"] as? [String: Any]
        let raw = e?["message"] as? String ?? j?["error_description"] as? String ?? j?["error"] as? String
            ?? (j == nil ? String(decoding: data, as: UTF8.self) : "")
        return (e?["reason"] as? String ?? "", raw.split(whereSeparator: \.isWhitespace).joined(separator: " "))
    }

    private static func map(_ status: Int, _ data: Data) -> SpotifyError {
        let d = detail(data)
        let reason = d.reason.uppercased(), msg = d.message.lowercased()
        if reason == "NO_ACTIVE_DEVICE" || msg.contains("no active device") { return .noDevice }
        if reason == "PREMIUM_REQUIRED" || msg.contains("premium") { return .notPremium }
        return .other("Spotify said no (\(status))" + (msg.isEmpty ? "" : ": \(d.message.prefix(90))") + " 😕")
    }

    /// One line per failed call in ~/Library/Logs/AgentHuddle.log: method, path only (no query), status, Spotify's reason and message. Never headers or tokens.
    private static func log(_ method: String, _ url: URL, _ status: Int, _ data: Data) {
        let d = detail(data)
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(method) \(url.path) \(status) \(d.reason) \(d.message.prefix(300))\n"
        let f = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/AgentHuddle.log")
        if let n = (try? FileManager.default.attributesOfItem(atPath: f.path))?[.size] as? Int, n > 200_000 { try? Data().write(to: f) }
        if let h = try? FileHandle(forWritingTo: f) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: Data(line.utf8))
        } else { try? Data(line.utf8).write(to: f) }
    }
}
