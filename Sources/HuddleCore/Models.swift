import Foundation

public enum HuddleCore {
    public static let version = "0.1.0"
    public static let defaultPort: UInt16 = 47821
}

public enum Entrypoint: String, Codable, Equatable {
    case cli, vscode, desktop, unknown

    /// Maps the `entrypoint` string of ~/.claude/sessions/<pid>.json.
    public init(raw: String?) {
        let s = raw ?? ""
        if s.contains("vscode") { self = .vscode }
        else if s.contains("claude-desktop") { self = .desktop }
        else if s.contains("cli") { self = .cli }
        else { self = .unknown }
    }
}

public enum Status: String, Codable, Equatable {
    case working, needsPermission, asking, idle, ended
}

public struct Step: Codable, Equatable {
    public var toolName: String
    public var summary: String
    public var ok: Bool
    public init(toolName: String, summary: String, ok: Bool) { self.toolName = toolName; self.summary = summary; self.ok = ok }
}

public struct Progress: Codable, Equatable {
    public var done: Int
    public var total: Int
    public init(done: Int, total: Int) { self.done = done; self.total = total }
}

public struct QuestionOption: Codable, Equatable {
    public var label: String
    public var description: String
    public init(label: String, description: String) { self.label = label; self.description = description }
}

public struct Question: Codable, Equatable {
    public var text: String
    public var header: String
    public var options: [QuestionOption]
    public var multiSelect: Bool
    public init(text: String, header: String, options: [QuestionOption], multiSelect: Bool) {
        self.text = text; self.header = header; self.options = options; self.multiSelect = multiSelect
    }
}

public enum Pending: Codable, Equatable {
    case permission(id: String, toolName: String, summary: String, detail: String)
    case question(id: String, questions: [Question])

    public var id: String {
        switch self {
        case .permission(let id, _, _, _), .question(let id, _): return id
        }
    }
}

public struct Session: Identifiable, Codable, Equatable {
    public var id: String
    public var cwd: String
    public var title: String
    public var prompt: String?
    public var entrypoint: Entrypoint
    public var pid: Int?
    public var status: Status
    public var activity: String
    public var steps: [Step]
    public var progress: Progress?
    public var subagents: Int
    public var pending: Pending?
    public var pendingSince: Date?
    public var dismissed: Bool
    public var colorIndex: Int
    public var lastEventAt: Date

    public init(id: String, cwd: String = "/tmp", title: String = "", prompt: String? = nil, entrypoint: Entrypoint = .cli, pid: Int? = nil,
                status: Status = .idle, activity: String = "", steps: [Step] = [], progress: Progress? = nil, subagents: Int = 0,
                pending: Pending? = nil, pendingSince: Date? = nil, dismissed: Bool = false, colorIndex: Int = 0, lastEventAt: Date = Date()) {
        self.id = id; self.cwd = cwd; self.title = title; self.prompt = prompt; self.entrypoint = entrypoint; self.pid = pid
        self.status = status; self.activity = activity; self.steps = steps; self.progress = progress; self.subagents = subagents
        self.pending = pending; self.pendingSince = pendingSince; self.dismissed = dismissed; self.colorIndex = colorIndex
        self.lastEventAt = lastEventAt
    }
}

/// Loosely typed JSON, used for `tool_input`.
public enum JSONValue: Codable, Equatable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }
    /// Sorted-key, pretty-printed JSON text.
    public var prettyJSON: String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return (try? e.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
    public var string: String? { if case .string(let s) = self { return s }; return nil }
    public var array: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
    public var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
}
