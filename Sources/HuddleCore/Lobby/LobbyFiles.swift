import CoreGraphics
import Foundation

/// Pure helpers for the /lobby routes: safe path resolution, Range parsing, content types.
public enum LobbyFiles {
    /// `rel` (percent-decoded) inside `root`, or nil if it is absolute, contains `..`, or resolves (symlinks included) outside `root`.
    public static func resolve(_ rel: String, in root: URL) -> URL? {
        guard let decoded = rel.removingPercentEncoding, !decoded.isEmpty, !decoded.hasPrefix("/"), !decoded.contains("\0"),
              !decoded.split(separator: "/").contains("..") else { return nil }
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        let url = base.appendingPathComponent(decoded).resolvingSymlinksInPath().standardizedFileURL
        return url.path.hasPrefix(base.path + "/") ? url : nil
    }

    public enum RangeResult: Equatable {
        case whole
        case partial(start: Int, end: Int)   // inclusive
        case unsatisfiable
    }

    /// Single `bytes=a-b`, `bytes=a-` or `bytes=-n`. Anything else (multi-range, junk) serves the whole file.
    /// Each partial answer is capped at `chunk` bytes, which is a valid shorter 206 and keeps memory small.
    public static func parseRange(_ header: String?, size: Int, chunk: Int = 4 * 1024 * 1024) -> RangeResult {
        guard let h = header?.trimmingCharacters(in: .whitespaces).lowercased(), h.hasPrefix("bytes="), !h.contains(",") else { return .whole }
        let parts = h.dropFirst(6).split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return .whole }
        guard size > 0 else { return .whole }
        var start: Int, end: Int
        if parts[0].isEmpty {
            guard let n = Int(parts[1]), n > 0 else { return .unsatisfiable }
            start = max(size - n, 0); end = size - 1
        } else {
            guard let a = Int(parts[0]), a >= 0 else { return .whole }
            start = a
            end = parts[1].isEmpty ? size - 1 : (Int(parts[1]) ?? size - 1)
        }
        guard start < size, end >= start else { return .unsatisfiable }
        end = min(end, size - 1, start + chunk - 1)
        return .partial(start: start, end: end)
    }

    public static func contentType(_ path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "svg": return "image/svg+xml"
        case "mp4", "m4v": return "video/mp4"
        case "webm": return "video/webm"
        case "mov": return "video/quicktime"
        default: return "application/octet-stream"
        }
    }
}

extension LobbyManifest {
    /// The normalised manifest the page loads: rects as arrays, defaults filled in, clips whose file is not on disk dropped.
    public func json(fileExists: (String) -> Bool) -> Data {
        func r(_ x: CGRect) -> [Double] { [x.minX, x.minY, x.width, x.height].map { Double($0) } }
        let obj: [String: Any] = [
            "version": version, "plate": plate, "worldSize": [Double(worldSize.width), Double(worldSize.height)],
            "slots": slots.map { ["id": $0.id, "kind": $0.kind, "rect": r($0.rect), "feather": $0.feather] as [String: Any] },
            "clips": clips.filter { fileExists($0.file) }.map { c -> [String: Any] in
                var d: [String: Any] = ["slot": c.slot, "character": c.character, "state": c.state, "file": c.file, "loop": c.loop]
                if let s = c.sourceRect { d["sourceRect"] = r(s) }
                if let t = c.then { d["then"] = t }
                return d
            },
            "closeups": closeups.map { ["slot": $0.slot, "character": $0.character, "state": $0.state, "file": $0.file] },
        ]
        return (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
    }
}
