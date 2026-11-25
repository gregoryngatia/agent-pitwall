import Foundation

/// Spotify refresh token in a private file: folder 0700, file 0600, written atomically.
/// Any program running as the user can read it; that is the accepted trade for no Keychain prompts.
public enum TokenFile {
    public static let name = "spotify-refresh-token"
    public static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AgentHuddle", isDirectory: true)
    }

    public enum ReadResult: Equatable { case missing, unreadable, token(String) }

    public static func read(root: URL = defaultRoot) -> ReadResult {
        let url = root.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let d = try? Data(contentsOf: url), let s = String(data: d, encoding: .utf8) else { return .unreadable }
        return s.isEmpty ? .missing : .token(s)
    }

    /// Temp file is created already at 0600, then renamed over the target, so the token is never world-readable.
    public static func write(_ token: String, root: URL = defaultRoot) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        let url = root.appendingPathComponent(name)
        let tmp = root.appendingPathComponent(".\(name).\(UUID().uuidString)")
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let bytes = Array(token.utf8)
        let n = bytes.withUnsafeBufferPointer { Darwin.write(fd, $0.baseAddress, $0.count) }
        let synced = fsync(fd) == 0
        close(fd)
        guard n == bytes.count, synced, rename(tmp.path, url.path) == 0 else {
            unlink(tmp.path)
            throw CocoaError(.fileWriteUnknown)
        }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public static func delete(root: URL = defaultRoot) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
    }
}
