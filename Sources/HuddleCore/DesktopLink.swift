import Foundation

/// Finds the Claude desktop app's deep link for a Claude Code session, so the jump arrow opens the exact chat.
/// The desktop app keeps one JSON record per chat (`local_<uuid>.json`) that names the Claude Code session id
/// it is currently running (`cliSessionId`). Read-only; tolerant of missing folders and malformed files.
public enum DesktopLink {
    public static var defaultRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions", isDirectory: true)
    }

    /// `claude://claude.ai/epitaxy/local_<id>` for the non-archived chat whose Claude Code session id is `cliSessionId`.
    /// Fallback: when no record names it (the record is only rewritten at the end of a turn), the one non-archived
    /// chat that was started in `cwd`, if there is exactly one. Otherwise nil, and the caller just opens the app.
    public static func url(cliSessionId: String, cwd: String, root: URL = defaultRoot) -> URL? {
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        var sameCwd = Set<String>()
        for case let f as URL in files where f.lastPathComponent.hasPrefix("local_") && f.pathExtension == "json" {
            guard let data = try? Data(contentsOf: f),
                  let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  (o["isArchived"] as? Bool) != true,
                  let id = o["sessionId"] as? String, isChatId(id) else { continue }
            if o["cliSessionId"] as? String == cliSessionId || o["lastAssistantCliSessionId"] as? String == cliSessionId { return link(id) }
            if !cwd.isEmpty, o["cwd"] as? String == cwd || o["originCwd"] as? String == cwd { sameCwd.insert(id) }
        }
        return sameCwd.count == 1 ? link(sameCwd.first!) : nil
    }

    /// `local_` plus a UUID; anything else is never put into a URL.
    static func isChatId(_ s: String) -> Bool {
        s.range(of: "^local_[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", options: .regularExpression) != nil
    }

    private static func link(_ id: String) -> URL? { URL(string: "claude://claude.ai/epitaxy/\(id)") }
}
