import Foundation

/// Reads bounded portions of recent rollout files; no conversation text is retained.
@MainActor
public final class CodexScanner: ObservableObject {
    @Published public private(set) var sessions: [Session] = []
    @Published public private(set) var limits = ""
    nonisolated public static let staleAfter: TimeInterval = 20 * 60
    nonisolated public static let maxFolderAgeDays = 30
    private let root: URL
    private var timer: Timer?
    private var scanning = false
    private var cache: [String: CachedState] = [:]
    public struct CachedState: Sendable {
        let inode: UInt64
        let size: Int
        let checkpoint: Data
        let activity: String
    }
    public init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")) { self.root = root }
    public func start() {
        scanOnce()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scanOnce() }
        }
    }
    public func scanOnce() {
        guard !scanning else { return }; scanning = true
        let root = self.root, previous = self.cache
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var cache = previous
            let result = CodexScanner.read(root: root, now: Date(), cache: &cache)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }; self.sessions = result.0; self.limits = result.1; self.cache = cache; self.scanning = false
            }
        }
    }
    nonisolated public static func parseLines(_ data: Data, dropFirst: Bool) -> [[String: Any]] {
        var lines = data.split(separator: 10, omittingEmptySubsequences: true)
        if dropFirst && !lines.isEmpty { lines.removeFirst() }
        return lines.compactMap { line in
            guard line.count <= 600 * 1024 else { return nil }
            return (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any]
        }
    }
    nonisolated private static func parseDate(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
    nonisolated public static func read(root: URL, now: Date) -> ([Session], String) {
        var cache: [String: CachedState] = [:]
        return read(root: root, now: now, cache: &cache)
    }

    /// Walk backwards in fixed chunks, discarding oversized records without keeping them in memory.
    nonisolated private static func previousLifecycle(_ file: FileHandle, before end: Int) -> String? {
        var position = end, bytes = [UInt8](), oversized = false
        while position > 0 {
            let start = max(0, position - 64 * 1024)
            try? file.seek(toOffset: UInt64(start))
            guard let chunk = try? file.read(upToCount: position - start), !chunk.isEmpty else { break }
            for byte in chunk.reversed() {
                if byte == 10 {
                    if !oversized, !bytes.isEmpty,
                       let object = (try? JSONSerialization.jsonObject(with: Data(bytes.reversed()))) as? [String: Any],
                       object["type"] as? String == "event_msg", let payload = object["payload"] as? [String: Any],
                       let type = payload["type"] as? String {
                        if type == "task_started" { return "working" }
                        if type == "task_complete" || type == "turn_aborted" { return "idle" }
                    }
                    bytes.removeAll(keepingCapacity: true); oversized = false
                } else if !oversized {
                    if bytes.count < 600 * 1024 { bytes.append(byte) } else { bytes.removeAll(keepingCapacity: true); oversized = true }
                }
            }
            position = start
        }
        return nil
    }

    nonisolated public static func read(root: URL, now: Date, cache: inout [String: CachedState]) -> ([Session], String) {
        let fm = FileManager.default, calendar = Calendar.current
        var result: [Session] = [], latestLimit: (Date, String)?, refreshed: [String: CachedState] = [:]
        // Codex keeps appending to the file in the folder of the day the chat started, so look back by mtime, not folder.
        for day in (0...maxFolderAgeDays).map({ calendar.date(byAdding: .day, value: -$0, to: now) ?? now }) {
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            let dir = root.appendingPathComponent(String(format: "%04d/%02d/%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0))
            for url in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? [] where url.pathExtension == "jsonl" {
                guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]), let modified = values.contentModificationDate,
                      now.timeIntervalSince(modified) < staleAfter, let size = values.fileSize, let file = try? FileHandle(forReadingFrom: url) else { continue }
                defer { try? file.close() }
                let head = (try? file.read(upToCount: 64 * 1024)) ?? Data()
                guard let meta = parseLines(head, dropFirst: false).first, meta["type"] as? String == "session_meta",
                      let payload = meta["payload"] as? [String: Any], let id = payload["id"] as? String else { continue }
                if let source = payload["source"] as? [String: Any], source["subagent"] != nil { continue }
                let offset = max(0, size - 512 * 1024)
                try? file.seek(toOffset: UInt64(offset))
                let tail = (try? file.read(upToCount: 512 * 1024)) ?? Data()
                var cwd = payload["cwd"] as? String ?? "", status: Status = .idle, activity = "state unknown"
                for line in parseLines(tail, dropFirst: offset > 0) {
                    guard let p = line["payload"] as? [String: Any] else { continue }
                    if line["type"] as? String == "turn_context", let path = p["cwd"] as? String { cwd = path }
                    guard line["type"] as? String == "event_msg", let type = p["type"] as? String else { continue }
                    if type == "task_started" { status = .working; activity = "working" }
                    if type == "task_complete" || type == "turn_aborted" { status = .idle; activity = "idle" }
                    if type == "token_count", let rl = p["rate_limits"] as? [String: Any] {
                        let labels = [("primary", "5h"), ("secondary", "week")].compactMap { key, label -> String? in
                            guard let window = rl[key] as? [String: Any],
                                  window["window_minutes"] as? Int == (key == "primary" ? 300 : 10080), let used = window["used_percent"] as? NSNumber else { return nil }
                            return "\(used.intValue)% · \(label)"
                        }
                        if !labels.isEmpty, let timestamp = line["timestamp"] as? String,
                           let date = parseDate(timestamp), date > (latestLimit?.0 ?? .distantPast) {
                            latestLimit = (date, labels.joined(separator: "  "))
                        }
                    }
                }
                let inode = ((try? fm.attributesOfItem(atPath: url.path)[.systemFileNumber]) as? NSNumber)?.uint64Value ?? 0
                if activity == "state unknown" {
                    if let old = cache[url.path], inode != 0, old.inode == inode, size >= old.size {
                        try? file.seek(toOffset: UInt64(max(0, old.size - old.checkpoint.count)))
                        let checkpoint = (try? file.read(upToCount: old.checkpoint.count)) ?? Data()
                        if checkpoint == old.checkpoint { activity = old.activity }
                    }
                    if activity == "state unknown" { activity = previousLifecycle(file, before: size) ?? "state unknown" }
                    if activity == "working" { status = .working }
                }
                if inode != 0 && activity != "state unknown" {
                    let checkpointSize = min(size, 64)
                    try? file.seek(toOffset: UInt64(size - checkpointSize))
                    let checkpoint = (try? file.read(upToCount: checkpointSize)) ?? Data()
                    if checkpoint.count == checkpointSize { refreshed[url.path] = CachedState(inode: inode, size: size, checkpoint: checkpoint, activity: activity) }
                }
                let title = (cwd as NSString).lastPathComponent
                result.append(Session(id: id, cwd: cwd, title: title.isEmpty ? "Codex chat" : title, entrypoint: .unknown,
                                      status: status, activity: activity, colorIndex: result.count % 6, lastEventAt: modified))
            }
        }
        cache = refreshed
        return (result.sorted { $0.lastEventAt > $1.lastEventAt }, latestLimit?.1 ?? "")
    }
}
