import Foundation
import Network

/// Minimal HTTP/1.1 server on 127.0.0.1. One request per connection, Connection: close.
@MainActor
public final class HuddleServer {
    public nonisolated static var envPort: UInt16 { UInt16(ProcessInfo.processInfo.environment["HUDDLE_PORT"] ?? "") ?? HuddleCore.defaultPort }
    public nonisolated static var envDebug: Bool { ProcessInfo.processInfo.environment["HUDDLE_DEBUG"] == "1" }

    /// Extension point: exact GET path -> handler(query) -> (status, html). Host/Origin checks still apply.
    public var getHandlers: [String: (_ query: [String: String]) -> (status: Int, html: String)] = [:]

    /// Extension point, debug mode only: exact POST path -> handler(body) -> (status, JSON body). Same Host/Origin checks.
    public var debugPostHandlers: [String: (_ body: Data) -> (status: Int, body: Data)] = [:]

    /// Set by the app; GET /state adds its result as "presence".
    public var presenceProvider: (() -> PresenceSnapshot)?
    /// Set by the app to the panel's CodexScanner result; GET /state lists it as "codex" (empty when unset).
    public var codexProvider: (() -> [Session])?

    // Lobby (web page + pack files). Set by configureLobby.
    private var lobbyWeb: URL?
    private var lobbyPack: URL?
    private var lobbyManifest: LobbyManifest?
    private var lobbyManifestJSON = Data()
    private var lobbyError: String?
    private var lobbyDirector: LobbyDirector?
    private var lobbyOverrides: [String: LobbyShow?] = [:]
    /// Music state for the lobby; set by whoever polls Spotify (never by the server itself, so headless copies never touch the Keychain).
    public var musicPlaying = false
    private var queuedUntil = Date.distantPast
    /// Called whenever a page polls /lobby/state, so the app can poll Spotify only while a lobby is open.
    public var onLobbyPoll: (() -> Void)?
    public func noteSongQueued(window: TimeInterval = 4) { queuedUntil = Date().addingTimeInterval(window) }

    /// Random per launch; written into index.html when it is served and required by POST /lobby/decide.
    public let lobbyToken = UUID().uuidString.replacingOccurrences(of: "-", with: "") + UUID().uuidString.replacingOccurrences(of: "-", with: "")

    private let store: SessionStore
    private let port: UInt16
    private let debug: Bool
    private let requestTimeout: TimeInterval
    private var listener: NWListener?
    private static let maxBody = 2 * 1024 * 1024

    public init(store: SessionStore, port: UInt16 = HuddleServer.envPort, debug: Bool = HuddleServer.envDebug,
                requestTimeout: TimeInterval = 10) {
        self.requestTimeout = requestTimeout
        self.store = store
        self.port = port
        self.debug = debug
    }

    /// `onFailure` gets bind errors (e.g. port in use) as well as later listener failures.
    public func start(onReady: @escaping () -> Void = {}, onFailure: @escaping (Error) -> Void) {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        guard let l = try? NWListener(using: params) else {
            onFailure(NWError.posix(.EADDRINUSE)); return
        }
        l.stateUpdateHandler = { state in
            switch state {
            case .ready: onReady()
            case .failed(let e): onFailure(e)
            default: break
            }
        }
        l.newConnectionHandler = { [weak self] nc in
            MainActor.assumeIsolated { self?.accept(nc) }
        }
        listener = l
        l.start(queue: .main)
    }

    /// `web`: folder with the page (index.html, *.js). `pack`: folder holding lobby.json; nil searches the standard places.
    /// A missing or broken pack is not fatal: /lobby/manifest then answers 404 with the reason.
    public func configureLobby(web: URL?, pack: URL?) {
        lobbyWeb = web
        var errors: [String] = []
        for dir in (pack.map { [$0] } ?? LobbyManifest.packCandidates()) {
            guard FileManager.default.fileExists(atPath: dir.appendingPathComponent("lobby.json").path) else { continue }
            do {
                let m = try LobbyManifest.load(folder: dir)
                guard LobbyFiles.resolve(m.plate, in: dir).map({ FileManager.default.fileExists(atPath: $0.path) }) == true else {
                    errors.append("\(dir.path): plate \(m.plate) is missing"); continue
                }
                lobbyPack = dir; lobbyManifest = m
                lobbyManifestJSON = m.json { f in LobbyFiles.resolve(f, in: dir).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
                lobbyDirector = LobbyDirector(slots: m.slots)
                lobbyError = nil
                break
            } catch { errors.append("\(dir.path): \(error)") }
        }
        if lobbyManifest == nil {
            lobbyError = errors.isEmpty ? "No lobby pack found. Put one in ~/Library/Application Support/AgentHuddle/lobby/ or set HUDDLE_LOBBY_PACK."
                                        : "The lobby pack could not be loaded: " + errors.joined(separator: "; ")
        }
        debugPostHandlers["/debug/lobby"] = { [unowned self] body in
            guard let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return (400, Data()) }
            if o["clear"] as? Bool == true { lobbyOverrides = [:] }
            if let id = o["slot"] as? String, lobbyManifest?.slot(id) != nil {
                if o["state"] is NSNull { lobbyOverrides[id] = .some(nil) }
                else if let st = o["state"] as? String {
                    let ch = o["character"] as? String ?? lobbyManifest?.clips.first { $0.slot == id }?.character ?? ""
                    lobbyOverrides[id] = .some(LobbyShow(ch, st))
                }
            }
            return (200, lobbyStateJSON())
        }
    }

    public func stop() { listener?.cancel(); listener = nil }

    // MARK: connection handling

    private final class Conn: @unchecked Sendable {
        let nc: NWConnection
        var buf = Data()
        var responded = false
        var heldID: String?
        var timeout: DispatchWorkItem?
        init(_ nc: NWConnection) { self.nc = nc }
    }

    private struct Request { let method: String; let path: String; let query: [String: String]; let headers: [String: String]; let body: Data }
    private enum Parsed { case incomplete, bad(Int), request(Request) }

    private func accept(_ nc: NWConnection) {
        nc.start(queue: .main)
        let c = Conn(nc)
        let t = DispatchWorkItem { if !c.responded { c.responded = true; nc.cancel() } }   // incomplete request
        c.timeout = t
        DispatchQueue.main.asyncAfter(deadline: .now() + requestTimeout, execute: t)
        read(c)
    }

    private func read(_ c: Conn) {
        c.nc.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let data { c.buf.append(data) }
                switch Self.parse(c.buf) {
                case .bad(let status): self.respond(c, status, Data())
                case .request(let r): self.route(c, r)
                case .incomplete:
                    if done || err != nil { c.nc.cancel() } else { self.read(c) }
                }
            }
        }
    }

    private static func parse(_ buf: Data) -> Parsed {
        guard let end = buf.range(of: Data("\r\n\r\n".utf8)) else {
            return buf.count > 65536 ? .bad(400) : .incomplete
        }
        let lines = (String(data: buf[..<end.lowerBound], encoding: .utf8) ?? "").components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        guard parts.count >= 2 else { return .bad(400) }
        var headers: [String: String] = [:]
        for l in lines.dropFirst() {
            guard let colon = l.firstIndex(of: ":") else { continue }
            headers[l[..<colon].lowercased()] = l[l.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let len = Int(headers["content-length"] ?? "0") ?? -1
        if len < 0 { return .bad(400) }
        if len > maxBody { return .bad(413) }
        let body = buf[end.upperBound...]
        if body.count < len { return .incomplete }
        let pq = parts[1].split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let path = String(pq[0])
        var query: [String: String] = [:]
        if pq.count > 1, let items = URLComponents(string: "x://h/?" + pq[1])?.queryItems {
            for i in items { query[i.name] = i.value ?? "" }
        }
        return .request(Request(method: String(parts[0]), path: path, query: query, headers: headers, body: Data(body.prefix(len))))
    }

    private func route(_ c: Conn, _ r: Request) {
        c.timeout?.cancel()
        let host = (r.headers["host"] ?? "").lowercased()
        let ownOrigin = ["http://127.0.0.1:\(port)", "http://localhost:\(port)"].contains((r.headers["origin"] ?? "").lowercased())
        let originOK = r.headers["origin"] == nil || (ownOrigin && (r.path == "/lobby" || r.path.hasPrefix("/lobby/")))
        if !originOK || (host != "127.0.0.1:\(port)" && host != "localhost:\(port)") { return respond(c, 403, Data()) }
        if r.method == "GET", r.path == "/lobby" || r.path.hasPrefix("/lobby/") { return serveLobby(c, r) }
        switch (r.method, r.path) {
        case ("POST", "/hook"):
            guard let e = try? HookEvent.decode(r.body) else { return respond(c, 400, Data()) }
            if e.isHeld {
                c.heldID = store.hold(e) { [weak self] data in self?.respond(c, 200, data) }
                watch(c)
            } else {
                store.apply(e)
                respond(c, 200, Data())
            }
        case ("GET", "/state"):
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            struct Out: Encodable { let sessions: [Session]; let codex: [Session]; let presence: PresenceSnapshot? }
            respond(c, 200, (try? enc.encode(Out(sessions: store.sessions, codex: codexProvider?() ?? [], presence: presenceProvider?()))) ?? Data())
        case ("POST", "/debug/decide") where debug:
            let out = decide(r.body)
            respond(c, out.status, out.body)
        case ("POST", "/lobby/decide"):
            guard r.headers["x-huddle-token"] == lobbyToken else { return respond(c, 403, Data()) }
            let out = decide(r.body)
            respond(c, out.status, out.body)
        case ("POST", _) where debug && debugPostHandlers[r.path] != nil:
            let out = debugPostHandlers[r.path]!(r.body)
            respond(c, out.status, out.body)
        case ("GET", _) where getHandlers[r.path] != nil:
            let out = getHandlers[r.path]!(r.query)
            respond(c, out.status, Data(out.html.utf8), contentType: "text/html; charset=utf-8")
        default:
            respond(c, 404, Data())
        }
    }

    // MARK: lobby routes

    private func lobbyStateJSON() -> Data {
        var slots: [String: Any] = [:]
        var overflow: [String] = []
        var sessions: [[String: Any]] = []
        if let m = lobbyManifest, var d = lobbyDirector {
            let live = store.visibleSessions
            let out = d.direct(sessions: live, musicPlaying: musicPlaying, justQueued: Date() < queuedUntil, now: Date())
            lobbyDirector = d
            overflow = out.overflow
            sessions = live.map { ["id": $0.id, "title": $0.title, "status": $0.status.rawValue, "desk": out.deskOf[$0.id] as Any, "pending": Self.pendingJSON($0.pending)] }
            for s in m.slots {
                var show = out.shows[s.id]
                if let o = lobbyOverrides[s.id] { show = o }
                slots[s.id] = show.map { ["character": $0.character, "state": $0.state] } ?? NSNull()
            }
        }
        let o: [String: Any] = ["slots": slots, "sessions": sessions, "music": ["playing": musicPlaying], "overflow": overflow]
        return (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    private static func pendingJSON(_ p: Pending?) -> Any {
        switch p {
        case nil: return NSNull()
        case .permission(let id, let tool, let summary, let detail)?:
            return ["type": "permission", "id": id, "toolName": tool, "summary": summary, "detail": detail]
        case .question(let id, let qs)?:
            return ["type": "question", "id": id, "questions": qs.map { q in
                ["text": q.text, "header": q.header, "multiSelect": q.multiSelect,
                 "options": q.options.map { ["label": $0.label, "description": $0.description] }] as [String: Any] }]
        }
    }

    /// Shared by /debug/decide and /lobby/decide.
    private func decide(_ body: Data) -> (status: Int, body: Data) {
        guard let o = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let id = o["id"] as? String, let action = o["action"] as? String else { return (400, Data()) }
        let ok: Bool
        switch action {
        case "allow":
            if let a = o["answers"] as? [String: String] { ok = store.answerQuestion(id: id, answers: a) }
            else { ok = store.resolvePermission(id: id, allow: true) }
        case "deny": ok = store.resolvePermission(id: id, allow: false)
        case "passthrough": ok = store.passthrough(id: id)
        default: return (400, Data())
        }
        return (ok ? 200 : 404, Data(#"{"ok":\#(ok)}"#.utf8))
    }

    private func serveLobby(_ c: Conn, _ r: Request) {
        let rel = r.path == "/lobby" || r.path == "/lobby/" ? "index.html" : String(r.path.dropFirst("/lobby/".count))
        switch rel {
        case "manifest":
            if lobbyManifest != nil { respond(c, 200, lobbyManifestJSON, extra: "Cache-Control: no-store\r\n") }
            else { respond(c, 404, Data((try? JSONSerialization.data(withJSONObject: ["error": lobbyError ?? "no lobby pack"])) ?? Data())) }
        case "state":
            onLobbyPoll?()
            respond(c, 200, lobbyStateJSON(), extra: "Cache-Control: no-store\r\n")
        case _ where rel.hasPrefix("pack/"):
            guard let root = lobbyPack, let url = LobbyFiles.resolve(String(rel.dropFirst(5)), in: root) else { return respond(c, 404, Data()) }
            serveFile(c, url, range: r.headers["range"], cache: "max-age=60")
        default:
            guard let root = lobbyWeb else { return respond(c, 404, Data()) }
            var url = LobbyFiles.resolve(rel, in: root)
            if let u = url, u.pathExtension.isEmpty { url = LobbyFiles.resolve(rel + ".html", in: root) }   // /lobby/selftest
            guard let u = url else { return respond(c, 404, Data()) }
            if u.lastPathComponent == "index.html", let html = try? String(contentsOf: u, encoding: .utf8) {
                respond(c, 200, Data(html.replacingOccurrences(of: "__HUDDLE_TOKEN__", with: lobbyToken).utf8), contentType: LobbyFiles.contentType("x.html"), extra: "Cache-Control: no-store\r\n")
            } else { serveFile(c, u, range: nil, cache: "no-store") }
        }
    }

    /// Reads only the requested slice from disk (capped per answer), so big clips never sit in memory whole.
    private func serveFile(_ c: Conn, _ url: URL, range: String?, cache: String) {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int,
              let fh = try? FileHandle(forReadingFrom: url) else { return respond(c, 404, Data()) }
        defer { try? fh.close() }
        let type = LobbyFiles.contentType(url.path)
        let base = "Accept-Ranges: bytes\r\nCache-Control: \(cache)\r\n"
        switch LobbyFiles.parseRange(range, size: size) {
        case .whole:
            respond(c, 200, (try? fh.readToEnd()) ?? Data(), contentType: type, extra: base)
        case .unsatisfiable:
            respond(c, 416, Data(), extra: "Content-Range: bytes */\(size)\r\n")
        case .partial(let a, let b):
            try? fh.seek(toOffset: UInt64(a))
            let d = (try? fh.read(upToCount: b - a + 1)) ?? Data()
            respond(c, 206, d, contentType: type, extra: base + "Content-Range: bytes \(a)-\(a + d.count - 1)/\(size)\r\n")
        }
    }

    /// For held requests: a client that closes before a decision cancels the pending item.
    private func watch(_ c: Conn) {
        guard !c.responded else { return }
        c.nc.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] _, _, done, err in
            MainActor.assumeIsolated {
                guard let self, !c.responded else { return }
                if done || err != nil {
                    c.responded = true
                    if let id = c.heldID { self.store.cancelPending(id: id) }
                    c.nc.cancel()
                } else { self.watch(c) }
            }
        }
    }

    private func respond(_ c: Conn, _ status: Int, _ body: Data, contentType: String = "application/json", extra: String = "") {
        guard !c.responded else { return }
        c.responded = true
        let reason = [200: "OK", 206: "Partial Content", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 413: "Payload Too Large", 416: "Range Not Satisfiable"][status] ?? "Error"
        var out = Data("HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(contentType)\r\nX-Content-Type-Options: nosniff\r\n\(extra)Content-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        out.append(body)
        c.nc.send(content: out, completion: .contentProcessed { _ in c.nc.cancel() })
    }
}
