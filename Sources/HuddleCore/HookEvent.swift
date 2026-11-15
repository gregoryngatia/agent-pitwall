import Foundation

public struct HookEvent: Decodable {
    public let name: String
    public let sessionID: String
    public let cwd: String?
    public let prompt: String?
    public let toolName: String?
    public let toolInput: JSONValue?
    public let notificationType: String?
    public let message: String?
    public let lastAssistantMessage: String?

    enum CodingKeys: String, CodingKey {
        case name = "hook_event_name", sessionID = "session_id", cwd, prompt
        case toolName = "tool_name", toolInput = "tool_input"
        case notificationType = "notification_type", message
        case lastAssistantMessage = "last_assistant_message"
    }

    // Only name and session_id are required; wrong-typed optionals are treated as absent.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        sessionID = try c.decode(String.self, forKey: .sessionID)
        cwd = try? c.decodeIfPresent(String.self, forKey: .cwd)
        prompt = try? c.decodeIfPresent(String.self, forKey: .prompt)
        toolName = try? c.decodeIfPresent(String.self, forKey: .toolName)
        toolInput = try? c.decodeIfPresent(JSONValue.self, forKey: .toolInput)
        notificationType = try? c.decodeIfPresent(String.self, forKey: .notificationType)
        message = try? c.decodeIfPresent(String.self, forKey: .message)
        lastAssistantMessage = try? c.decodeIfPresent(String.self, forKey: .lastAssistantMessage)
    }

    public static func decode(_ data: Data) throws -> HookEvent {
        try JSONDecoder().decode(HookEvent.self, from: data)
    }

    public var isQuestion: Bool { name == "PreToolUse" && toolName == "AskUserQuestion" }
    /// Events the server keeps open until the store resolves them.
    public var isHeld: Bool { name == "PermissionRequest" || isQuestion }

    /// Bash → first line of the command (80 chars); Read/Edit/Write → "<Tool> <file name>"; else the tool name.
    public var toolSummary: String {
        let tool = toolName ?? "tool"
        switch tool {
        case "Bash":
            guard let cmd = toolInput?["command"]?.string else { return tool }
            return String(cmd.split(separator: "\n", omittingEmptySubsequences: false).first ?? "").prefix(80).description
        case "Read", "Edit", "Write":
            guard let p = toolInput?["file_path"]?.string else { return tool }
            return "\(tool) \((p as NSString).lastPathComponent)"
        default:
            return tool
        }
    }

    /// Everything the user is approving, uncut (capped at 20,000 chars with an explicit marker).
    public var detail: String {
        let tool = toolName ?? "tool"
        let input = toolInput
        let text: String
        switch tool {
        case "Bash" where input?["command"]?.string != nil:
            text = input!["command"]!.string!
        case "Edit" where input?["file_path"]?.string != nil:
            text = "\(input!["file_path"]!.string!)\n--- old\n\(input?["old_string"]?.string ?? "")\n+++ new\n\(input?["new_string"]?.string ?? "")"
        case "Write" where input?["file_path"]?.string != nil:
            text = "\(input!["file_path"]!.string!)\n\(input?["content"]?.string ?? "")"
        case "Read" where input?["file_path"]?.string != nil:
            text = input!["file_path"]!.string!
        default:
            text = "\(tool)\n\(input?.prettyJSON ?? "{}")"
        }
        let cap = 20_000
        guard text.count > cap else { return text }
        return String(text.prefix(cap)) + "\n… truncated, \(text.count - cap) more characters"
    }

    /// The AskUserQuestion questions array exactly as sent (echoed back in the answer).
    public var rawQuestions: JSONValue? { toolInput?["questions"] }

    public var questions: [Question] {
        (rawQuestions?.array ?? []).compactMap { q in
            guard let text = q["question"]?.string else { return nil }
            let opts = (q["options"]?.array ?? []).compactMap { o -> QuestionOption? in
                guard let l = o["label"]?.string else { return nil }
                return QuestionOption(label: l, description: o["description"]?.string ?? "")
            }
            return Question(text: text, header: q["header"]?.string ?? "", options: opts,
                            multiSelect: q["multiSelect"]?.bool ?? false)
        }
    }
}
