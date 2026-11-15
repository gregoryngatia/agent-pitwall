import Foundation

/// Read-only: merges ~/.claude/sessions/<pid>.json into the store.
@MainActor
public final class LiveSessionScanner {
    private let store: SessionStore
    private let directory: URL
    private var timer: Timer?
    private var fileBacked = Set<String>()   // session ids seen in a session file

    public init(store: SessionStore,
                directory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions")) {
        self.store = store
        self.directory = directory
    }

    public func start(interval: TimeInterval = 5) {
        scanOnce()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scanOnce() }
        }
    }

    public func stop() { timer?.invalidate(); timer = nil }

    private struct File: Decodable {
        let pid: Int
        let sessionId: String
        let cwd: String?
        let entrypoint: String?
    }

    static func isAlive(_ pid: Int) -> Bool {
        guard let p = pid_t(exactly: pid), p > 0 else { return false }
        return kill(p, 0) == 0 || errno == EPERM
    }

    public func scanOnce() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        var seen = Set<String>()
        for name in names where name.hasSuffix(".json") {
            guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)),
                  let f = try? JSONDecoder().decode(File.self, from: data) else { continue }
            seen.insert(f.sessionId); fileBacked.insert(f.sessionId)
            store.seed(sessionID: f.sessionId, cwd: f.cwd ?? "", entrypoint: Entrypoint(raw: f.entrypoint),
                       pid: f.pid, alive: Self.isAlive(f.pid))
        }
        for id in fileBacked.subtracting(seen) { store.markEnded(sessionID: id); store.forgetRemoved(sessionID: id) }   // file disappeared
        fileBacked.formIntersection(seen)
        for s in store.sessions where s.status != .ended {
            if let pid = s.pid, !Self.isAlive(pid) { store.markEnded(sessionID: s.id) }
        }
    }
}
