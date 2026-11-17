import CoreGraphics
import Foundation

/// Decodes one array element without ever throwing, so a bad entry is skipped and the rest survive.
private struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) { value = try? T(from: decoder) }
}

/// `[x, y, w, h]` with positive size.
private func decodeRect(_ d: Decoder) throws -> CGRect {
    let a = try d.singleValueContainer().decode([Double].self)
    guard a.count == 4, a[2] > 0, a[3] > 0, a.allSatisfy(\.isFinite) else {
        throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "rect needs [x,y,w,h] with w,h > 0"))
    }
    return CGRect(x: a[0], y: a[1], width: a[2], height: a[3])
}

public struct LobbySlot: Decodable, Equatable {
    public var id: String
    public var kind: String
    public var rect: CGRect          // world pixels
    public var feather: Double       // fraction of the rect's shorter side

    private enum K: String, CodingKey { case id, kind, rect, feather }
    public init(id: String, kind: String, rect: CGRect, feather: Double = 0.08) {
        self.id = id; self.kind = kind; self.rect = rect; self.feather = feather
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(String.self, forKey: .kind)
        rect = try decodeRect(try c.superDecoder(forKey: .rect))
        let f = try c.decodeIfPresent(Double.self, forKey: .feather) ?? 0.08
        feather = min(max(f, 0), 0.5)
    }
}

public struct LobbyClip: Decodable, Equatable {
    public var slot: String
    public var character: String
    public var state: String
    public var file: String
    public var sourceRect: CGRect?   // video pixels; nil = the file already is the slot crop
    public var loop: Bool
    public var then: String?         // state after a one-shot; nil = idle

    private enum K: String, CodingKey { case slot, character, state, file, sourceRect, loop, then }
    public init(slot: String, character: String, state: String, file: String,
                sourceRect: CGRect? = nil, loop: Bool = true, then: String? = nil) {
        self.slot = slot; self.character = character; self.state = state; self.file = file
        self.sourceRect = sourceRect; self.loop = loop; self.then = then
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        slot = try c.decode(String.self, forKey: .slot)
        character = try c.decode(String.self, forKey: .character)
        state = try c.decode(String.self, forKey: .state)
        file = try c.decode(String.self, forKey: .file)
        sourceRect = c.contains(.sourceRect) ? try decodeRect(try c.superDecoder(forKey: .sourceRect)) : nil
        loop = try c.decodeIfPresent(Bool.self, forKey: .loop) ?? true
        then = try c.decodeIfPresent(String.self, forKey: .then)
    }
}

public struct LobbyCloseup: Decodable, Equatable {
    public var slot: String
    public var character: String
    public var state: String
    public var file: String
}

/// What a slot should draw for a wanted (character, state).
public enum LobbyResolution: Equatable {
    case clip(LobbyClip)    // the state's own clip
    case idle(LobbyClip)    // fallback: the idle clip
    case still(LobbyClip)   // fallback: first frame of any clip of that character in the slot
    case none
}

public struct LobbyManifest: Equatable {
    public var version: Int
    public var plate: String
    public var worldSize: CGSize
    public var slots: [LobbySlot]
    public var clips: [LobbyClip]
    public var closeups: [LobbyCloseup]
    /// Entries skipped because they were malformed or pointed at an unknown slot.
    public var skipped: Int

    public enum LoadError: Error, Equatable, CustomStringConvertible {
        case invalidJSON, unsupportedVersion(Int), missingPlate, badWorldSize
        public var description: String {
            switch self {
            case .invalidJSON: return "lobby.json is not valid JSON"
            case .unsupportedVersion(let v): return "lobby.json version \(v) is not supported (expected 1)"
            case .missingPlate: return "lobby.json has no plate"
            case .badWorldSize: return "lobby.json worldSize must be [width, height] > 0"
            }
        }
    }

    private struct Raw: Decodable {
        var version: Int?
        var plate: String?
        var worldSize: [Double]?
        var slots: [Lossy<LobbySlot>]?
        var clips: [Lossy<LobbyClip>]?
        var closeups: [Lossy<LobbyCloseup>]?
    }

    public static func decode(_ data: Data) throws -> LobbyManifest {
        guard let raw = try? JSONDecoder().decode(Raw.self, from: data) else { throw LoadError.invalidJSON }
        guard raw.version == 1 else { throw LoadError.unsupportedVersion(raw.version ?? 0) }
        guard let plate = raw.plate, !plate.isEmpty else { throw LoadError.missingPlate }
        guard let w = raw.worldSize, w.count == 2, w[0] > 0, w[1] > 0, w.allSatisfy(\.isFinite) else { throw LoadError.badWorldSize }
        func keep<T>(_ a: [Lossy<T>]?) -> [T] { (a ?? []).compactMap(\.value) }
        var seen = Set<String>()
        var slots = keep(raw.slots).filter { seen.insert($0.id).inserted }   // duplicate ids: first wins
        slots = slots.filter { CGRect(x: 0, y: 0, width: w[0], height: w[1]).intersects($0.rect) }
        let ids = Set(slots.map(\.id))
        let clips = keep(raw.clips).filter { ids.contains($0.slot) }
        let closeups = keep(raw.closeups).filter { ids.contains($0.slot) }
        let kept = slots.count + clips.count + closeups.count
        let total = (raw.slots?.count ?? 0) + (raw.clips?.count ?? 0) + (raw.closeups?.count ?? 0)
        return LobbyManifest(version: 1, plate: plate, worldSize: CGSize(width: w[0], height: w[1]),
                             slots: slots, clips: clips, closeups: closeups, skipped: total - kept)
    }

    public static func load(folder: URL) throws -> LobbyManifest {
        guard let d = try? Data(contentsOf: folder.appendingPathComponent("lobby.json")) else { throw LoadError.invalidJSON }
        return try decode(d)
    }

    /// Pack folder in order: env `HUDDLE_LOBBY_PACK`, Application Support, then the bundle's Resources/lobby.
    public static func packCandidates(env: [String: String] = ProcessInfo.processInfo.environment, bundle: Bundle = .main) -> [URL] {
        var out: [URL] = []
        if let p = env["HUDDLE_LOBBY_PACK"], !p.isEmpty { out.append(URL(fileURLWithPath: (p as NSString).expandingTildeInPath, isDirectory: true)) }
        if let s = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            out.append(s.appendingPathComponent("AgentHuddle/lobby", isDirectory: true))
        }
        if let r = bundle.resourceURL { out.append(r.appendingPathComponent("lobby", isDirectory: true)) }
        return out
    }

    public func slot(_ id: String) -> LobbySlot? { slots.first { $0.id == id } }

    /// state clip -> idle clip -> first frame of any clip of that character in the slot -> nothing.
    public func resolve(slot: String, character: String, state: String) -> LobbyResolution {
        let mine = clips.filter { $0.slot == slot && $0.character == character }
        if let c = mine.first(where: { $0.state == state }) { return .clip(c) }
        if let c = mine.first(where: { $0.state == "idle" }) { return .idle(c) }
        if let c = mine.first { return .still(c) }
        return .none
    }
}

extension LobbyManifest {
    /// What a slot shows before anything drives it: its first character in `idle`, else `typing`, else the first clip's state.
    public func defaultShow(slot: String) -> LobbyShow? {
        let mine = clips.filter { $0.slot == slot }
        guard let first = mine.first else { return nil }
        for s in ["idle", "typing"] { if let c = mine.first(where: { $0.state == s }) { return LobbyShow(c.character, c.state) } }
        return LobbyShow(first.character, first.state)
    }

    /// States this slot has clips for (manifest order), for the debug cycler.
    public func states(slot: String) -> [LobbyShow] {
        var seen = Set<String>(), out: [LobbyShow] = []
        for c in clips where c.slot == slot && seen.insert(c.character + "/" + c.state).inserted { out.append(LobbyShow(c.character, c.state)) }
        return out
    }
}
