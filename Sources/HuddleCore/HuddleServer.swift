import Foundation
import Network

/// Minimal HTTP/1.1 server on 127.0.0.1. One request per connection, Connection: close.
@MainActor
public final class HuddleServer {
    public nonisolated static var envPort: UInt16 { UInt16(ProcessInfo.processInfo.environment["HUDDLE_PORT"] ?? "") ?? HuddleCore.defaultPort }
    public nonisolated static var envDebug: Bool { ProcessInfo.processInfo.environment["HUDDLE_DEBUG"] == "1" }

    /// Extension point: exact GET path -> handler(query) -> (status, html). Host/Origin checks still apply.
    public var getHandlers: [String: (_ query: [String: String]) -> (status: Int, html: String)] = [:]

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
        if r.headers["origin"] != nil || (host != "127.0.0.1:\(port)" && host != "localhost:\(port)") { return respond(c, 403, Data()) }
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
            respond(c, 200, (try? enc.encode(["sessions": store.sessions])) ?? Data())
        case ("POST", "/debug/decide") where debug:
            guard let o = try? JSONSerialization.jsonObject(with: r.body) as? [String: Any],
                  let id = o["id"] as? String, let action = o["action"] as? String else { return respond(c, 400, Data()) }
            let ok: Bool
            switch action {
            case "allow":
                if let a = o["answers"] as? [String: String] { ok = store.answerQuestion(id: id, answers: a) }
                else { ok = store.resolvePermission(id: id, allow: true) }
            case "deny": ok = store.resolvePermission(id: id, allow: false)
            case "passthrough": ok = store.passthrough(id: id)
            default: return respond(c, 400, Data())
            }
            respond(c, ok ? 200 : 404, Data(#"{"ok":\#(ok)}"#.utf8))
        case ("GET", _) where getHandlers[r.path] != nil:
            let out = getHandlers[r.path]!(r.query)
            respond(c, out.status, Data(out.html.utf8), contentType: "text/html; charset=utf-8")
        default:
            respond(c, 404, Data())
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

    private func respond(_ c: Conn, _ status: Int, _ body: Data, contentType: String = "application/json") {
        guard !c.responded else { return }
        c.responded = true
        let reason = [200: "OK", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 413: "Payload Too Large"][status] ?? "Error"
        var out = Data("HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(contentType)\r\nX-Content-Type-Options: nosniff\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        out.append(body)
        c.nc.send(content: out, completion: .contentProcessed { _ in c.nc.cancel() })
    }
}
