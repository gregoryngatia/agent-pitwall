import Foundation

/// The ONLY place that produces Claude-facing JSON. Empty Data = passthrough
/// ("no decision, Claude Code shows its normal prompt").
public enum HookResponses {
    public static let passthrough = Data()

    public static func permission(allow: Bool) -> Data {
        var decision: [String: JSONValue] = ["behavior": .string(allow ? "allow" : "deny")]
        if !allow { decision["message"] = .string("Denied from Agent Huddle") }
        return encode(["hookSpecificOutput": .object([
            "hookEventName": .string("PermissionRequest"),
            "decision": .object(decision),
        ])])
    }

    public static func questionAnswer(questions: JSONValue, answers: [String: String]) -> Data {
        encode(["hookSpecificOutput": .object([
            "hookEventName": .string("PreToolUse"),
            "permissionDecision": .string("allow"),
            "updatedInput": .object([
                "questions": questions,
                "answers": .object(answers.mapValues { .string($0) }),
            ]),
        ])])
    }

    private static func encode(_ v: [String: JSONValue]) -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(v)) ?? passthrough
    }
}
