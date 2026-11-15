import Foundation

@MainActor
public final class SessionStore: ObservableObject {
    @Published public private(set) var sessions: [Session] = []   // stable: first-seen order

    public var visibleSessions: [Session] { sessions.filter { !$0.dismissed } }

    private struct Held {
        let sessionID: String
        let questions: JSONValue?          // non-nil for AskUserQuestion
        let respond: (Data) -> Void        // empty Data = passthrough
        let timer: DispatchWorkItem
    }
    private static let knownEvents: Set<String> = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse",
        "PostToolUseFailure", "Notification", "TaskCreated", "TaskCompleted", "SubagentStart", "SubagentStop", "Stop", "SessionEnd"]
    private var held: [String: Held] = [:]
    private let passthroughAfter: TimeInterval
    private let endedRemoveAfter: TimeInterval
    private var endedAt: [String: Date] = [:]
    private var removedIDs = Set<String>()   // rows removed after ending; the scanner must not re-seed them

    public init(passthroughAfter: TimeInterval = 540, endedRemoveAfter: TimeInterval = 60) {
        self.passthroughAfter = passthroughAfter
        self.endedRemoveAfter = endedRemoveAfter
    }

    /// An ended row disappears `endedRemoveAfter` s after it ended (a revived session keeps its row).
    private func noteEnded(_ id: String) {
        endedAt[id] = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + endedRemoveAfter) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let t = self.endedAt[id], Date().timeIntervalSince(t) >= self.endedRemoveAfter - 0.01 else { return }
                self.endedAt[id] = nil
                let before = self.sessions.count
                self.sessions.removeAll { $0.id == id && $0.status == .ended }
                if self.sessions.count < before { self.removedIDs.insert(id) }
            }
        }
    }

    // MARK: events

    /// Handles every non-held event. Held ones (`event.isHeld`) go through `hold`.
    public func apply(_ e: HookEvent) {
        guard Self.knownEvents.contains(e.name) else { return }   // unknown events must not create rows
        removedIDs.remove(e.sessionID)   // a real event brings a removed row back
        let i = index(for: e.sessionID, cwd: e.cwd)
        let heldStatus = sessions[i].pending != nil ? sessions[i].status : nil   // pending keeps its status
        defer { if let s = heldStatus, sessions[i].pending != nil { sessions[i].status = s } }
        if let cwd = e.cwd, !cwd.isEmpty, sessions[i].cwd.isEmpty {
            sessions[i].cwd = cwd
            sessions[i].title = Self.title(for: cwd)
        }
        sessions[i].lastEventAt = Date()
        switch e.name {
        case "SessionStart":
            if sessions[i].pending == nil { sessions[i].status = .idle }
        case "UserPromptSubmit":
            sessions[i].status = .working
            sessions[i].dismissed = false
            if sessions[i].prompt == nil, let p = e.prompt {
                let c = p.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                if !c.isEmpty { sessions[i].prompt = String(c.prefix(120)) }
            }
        case "PreToolUse":
            sessions[i].status = .working
            sessions[i].activity = e.toolSummary
            trackPlan(e, i)
        case "PostToolUse", "PostToolUseFailure":
            let step = Step(toolName: e.toolName ?? "tool", summary: e.toolSummary, ok: e.name == "PostToolUse")
            sessions[i].steps = Array((sessions[i].steps + [step]).suffix(8))
        case "Notification":
            let t = (e.notificationType ?? "").lowercased()
            if t.contains("idle") || t.contains("input") {
                sessions[i].status = .idle
                if let m = e.message { sessions[i].activity = m }   // "store message"
            }
        case "TaskCreated":
            var p = sessions[i].progress ?? Progress(done: 0, total: 0)
            p.total += 1
            sessions[i].progress = p
        case "TaskCompleted":
            var p = sessions[i].progress ?? Progress(done: 0, total: 0)
            p.done += 1
            p.total = max(p.total, p.done)
            sessions[i].progress = p
        case "SubagentStart":
            sessions[i].subagents += 1
        case "SubagentStop":
            sessions[i].subagents = max(0, sessions[i].subagents - 1)
        case "Stop":
            sessions[i].status = .idle
            if let m = e.lastAssistantMessage {
                sessions[i].activity = String(m.split(separator: "\n", omittingEmptySubsequences: true).first ?? "")
            }
        case "SessionEnd":
            for (id, h) in held where h.sessionID == e.sessionID { release(id)?.respond(HookResponses.passthrough) }
            sessions[i].pending = nil
            sessions[i].status = .ended
            noteEnded(e.sessionID)
        default:
            break
        }
    }

    /// Registers a held event (PermissionRequest or AskUserQuestion). `respond` is called exactly once
    /// by resolve/answer/passthrough/timeout, never by `cancelPending`. Returns the pending id.
    @discardableResult
    public func hold(_ e: HookEvent, respond: @escaping (Data) -> Void) -> String? {
        let questions = e.questions
        if e.isQuestion && questions.isEmpty { respond(HookResponses.passthrough); return nil }
        removedIDs.remove(e.sessionID)
        let i = index(for: e.sessionID, cwd: e.cwd)
        if let old = sessions[i].pending { release(old.id)?.respond(HookResponses.passthrough) }
        let id = UUID().uuidString
        let timer = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { _ = self?.passthrough(id: id) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + passthroughAfter, execute: timer)
        held[id] = Held(sessionID: e.sessionID, questions: e.isQuestion ? e.rawQuestions : nil, respond: respond, timer: timer)
        sessions[i].lastEventAt = Date()
        sessions[i].dismissed = false
        sessions[i].pendingSince = Date()
        if e.isQuestion {
            sessions[i].status = .asking
            sessions[i].pending = .question(id: id, questions: questions)
        } else {
            sessions[i].status = .needsPermission
            sessions[i].pending = .permission(id: id, toolName: e.toolName ?? "tool", summary: e.toolSummary, detail: e.detail)
        }
        return id
    }

    // MARK: resolving held events (all return false when the id is unknown or of the wrong kind)

    @discardableResult
    public func resolvePermission(id: String, allow: Bool) -> Bool {
        guard let h = held[id], h.questions == nil else { return false }
        release(id)?.respond(HookResponses.permission(allow: allow))
        return true
    }

    @discardableResult
    public func answerQuestion(id: String, answers: [String: String]) -> Bool {
        guard let h = held[id], let q = h.questions else { return false }
        release(id)?.respond(HookResponses.questionAnswer(questions: q, answers: answers))
        return true
    }

    @discardableResult
    public func passthrough(id: String) -> Bool {
        guard let h = release(id) else { return false }
        h.respond(HookResponses.passthrough)
        return true
    }

    /// The client disconnected: drop the pending item without responding.
    public func cancelPending(id: String) { release(id) }

    public func dismiss(sessionID: String) {
        if let i = sessions.firstIndex(where: { $0.id == sessionID }) { sessions[i].dismissed = true }
    }

    // MARK: live-session scanner support

    /// Adds `info` as an idle session if it is alive and unknown; always records the pid of a known session.
    public func seed(sessionID: String, cwd: String, entrypoint: Entrypoint, pid: Int, alive: Bool) {
        if let i = sessions.firstIndex(where: { $0.id == sessionID }) {
            sessions[i].pid = pid
            if sessions[i].entrypoint == .unknown { sessions[i].entrypoint = entrypoint }
        } else if alive, !removedIDs.contains(sessionID) {
            let i = index(for: sessionID, cwd: cwd)
            sessions[i].entrypoint = entrypoint
            sessions[i].pid = pid
        }
    }

    /// The session file is gone: a later file with the same id is a new life and may be seeded again.
    public func forgetRemoved(sessionID: String) { removedIDs.remove(sessionID) }

    public func markEnded(sessionID: String) {
        guard let i = sessions.firstIndex(where: { $0.id == sessionID }), sessions[i].status != .ended else { return }
        for (id, h) in held where h.sessionID == sessionID { release(id)?.respond(HookResponses.passthrough) }
        sessions[i].pending = nil
        sessions[i].status = .ended
        noteEnded(sessionID)
    }

    // MARK: private

    /// Derives progress (and activity = the in_progress item) from TodoWrite / *update_plan tool input.
    private func trackPlan(_ e: HookEvent, _ i: Int) {
        guard let tool = e.toolName, let input = e.toolInput else { return }
        let isPlan = tool.hasSuffix("update_plan")
        guard tool == "TodoWrite" || isPlan else { return }
        if let list = input[tool == "TodoWrite" ? "todos" : "items"]?.array {
            guard !list.isEmpty else { return }
            sessions[i].progress = Progress(done: list.filter { $0["status"]?.string == "completed" }.count, total: list.count)
            if let a = list.first(where: { $0["status"]?.string == "in_progress" })?["content"]?.string { sessions[i].activity = a }
        } else if isPlan, var p = sessions[i].progress {
            p.done = min(p.done + (input["advance"]?.bool == true ? 1 : (input["done"]?.array?.count ?? 0)), p.total)
            sessions[i].progress = p
        }
    }

    @discardableResult
    private func release(_ id: String) -> Held? {
        guard let h = held.removeValue(forKey: id) else { return nil }
        h.timer.cancel()
        if let i = sessions.firstIndex(where: { $0.id == h.sessionID }) {
            sessions[i].pending = nil
            sessions[i].pendingSince = nil
            if sessions[i].status == .needsPermission || sessions[i].status == .asking { sessions[i].status = .working }
        }
        return h
    }

    private static func title(for cwd: String) -> String {
        let t = (cwd as NSString).lastPathComponent
        return t.isEmpty ? "session" : t
    }

    private func index(for id: String, cwd: String?) -> Int {
        if let i = sessions.firstIndex(where: { $0.id == id }) { return i }
        let cwd = cwd ?? ""
        sessions.append(Session(id: id, cwd: cwd, title: Self.title(for: cwd), prompt: nil, entrypoint: .unknown,
                                pid: nil, status: .idle, activity: "", steps: [], progress: nil, subagents: 0,
                                pending: nil, pendingSince: nil, dismissed: false, colorIndex: sessions.count % 6, lastEventAt: Date()))
        return sessions.count - 1
    }
}
