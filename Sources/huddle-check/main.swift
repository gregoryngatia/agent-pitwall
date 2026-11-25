import Foundation
import HuddleCore

var failures = 0
var passes = 0

func check(_ name: String, _ condition: Bool) {
    if condition {
        passes += 1
        print("PASS \(name)")
    } else {
        failures += 1
        print("FAIL \(name)")
    }
}

// MARK: helpers

func jsonData(_ o: Any) -> Data { try! JSONSerialization.data(withJSONObject: o) }
func parsed(_ d: Data) -> NSDictionary { (try? JSONSerialization.jsonObject(with: d)) as? NSDictionary ?? [:] }
func sameJSON(_ d: Data, _ expected: [String: Any]) -> Bool { parsed(d).isEqual(to: expected) }

func ev(_ name: String, _ extra: [String: Any] = [:], session: String = "s1", cwd: String? = "/tmp/proj") -> HookEvent {
    var o: [String: Any] = ["hook_event_name": name, "session_id": session]
    if let cwd { o["cwd"] = cwd }
    for (k, v) in extra { o[k] = v }
    return try! HookEvent.decode(jsonData(o))
}

@MainActor func s1(_ store: SessionStore) -> Session { store.sessions.first { $0.id == "s1" }! }

let askInput: [String: Any] = ["questions": [[
    "question": "Which DB?", "header": "DB", "multiSelect": false,
    "options": [["label": "SQLite", "description": "file"], ["label": "Postgres", "description": "server"]],
]]]

func freePort() -> UInt16 {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(fd) }
    var a = sockaddr_in()
    a.sin_family = sa_family_t(AF_INET)
    a.sin_addr.s_addr = inet_addr("127.0.0.1")
    a.sin_port = 0
    _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
    return UInt16(bigEndian: a.sin_port)
}

func waitUntil(_ cond: @MainActor () -> Bool, seconds: Double = 3) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if await cond() { return true }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return await cond()
}

// MARK: decoding

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
func fixtureFiles(_ dir: String) -> [URL] {
    ((try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent(dir), includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
}
let real = fixtureFiles("fixtures"), synth = fixtureFiles("fixtures/synthetic")
check("found 2 real fixtures", real.count == 2)
check("found 14 synthetic fixtures", synth.count == 14)
for f in real + synth {
    let e = try? HookEvent.decode(try! Data(contentsOf: f))
    check("decode \(f.lastPathComponent)", e != nil && !e!.name.isEmpty)
}
let realPrompt = try! HookEvent.decode(try! Data(contentsOf: root.appendingPathComponent("fixtures/UserPromptSubmit.json")))
check("real UserPromptSubmit fields", realPrompt.name == "UserPromptSubmit" && realPrompt.prompt?.hasPrefix("Create a file") == true)
let realEnd = try! HookEvent.decode(try! Data(contentsOf: root.appendingPathComponent("fixtures/SessionEnd.json")))
check("real SessionEnd (no permission_mode) decodes", realEnd.name == "SessionEnd" && realEnd.toolName == nil)
let minimal = try? HookEvent.decode(Data(#"{"hook_event_name":"Stop","session_id":"x"}"#.utf8))
check("decode with only required fields", minimal?.sessionID == "x" && minimal?.cwd == nil)
check("reject missing session_id", (try? HookEvent.decode(Data(#"{"hook_event_name":"Stop"}"#.utf8))) == nil)
check("reject missing hook_event_name", (try? HookEvent.decode(Data(#"{"session_id":"x"}"#.utf8))) == nil)
check("unknown fields + wrong-typed optional ignored",
      (try? HookEvent.decode(Data(#"{"hook_event_name":"Stop","session_id":"x","cwd":5,"zzz":{"a":1}}"#.utf8)))?.cwd == nil)

// MARK: tool summary

check("summary Bash first line, 80 chars",
      ev("PreToolUse", ["tool_name": "Bash", "tool_input": ["command": String(repeating: "a", count: 100) + "\nsecond"]]).toolSummary == String(repeating: "a", count: 80))
check("summary Read", ev("PreToolUse", ["tool_name": "Read", "tool_input": ["file_path": "/a/b/c.txt"]]).toolSummary == "Read c.txt")
check("summary Edit", ev("PreToolUse", ["tool_name": "Edit", "tool_input": ["file_path": "/a/b/c.swift"]]).toolSummary == "Edit c.swift")
check("summary Write", ev("PreToolUse", ["tool_name": "Write", "tool_input": ["file_path": "/x/y.md"]]).toolSummary == "Write y.md")
check("summary other = tool name", ev("PreToolUse", ["tool_name": "Grep", "tool_input": ["pattern": "x"]]).toolSummary == "Grep")

// MARK: responses

check("permission allow JSON", sameJSON(HookResponses.permission(allow: true),
      ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": ["behavior": "allow"]]]))
check("permission deny JSON", sameJSON(HookResponses.permission(allow: false),
      ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": ["behavior": "deny", "message": "Denied from Agent Huddle"]]]))
check("passthrough is empty", HookResponses.passthrough.isEmpty)
let qev = ev("PreToolUse", ["tool_name": "AskUserQuestion", "tool_input": askInput])
check("question parsed", qev.questions.count == 1 && qev.questions[0].options.map(\.label) == ["SQLite", "Postgres"] && !qev.questions[0].multiSelect)
check("question answer JSON echoes questions and answers",
      sameJSON(HookResponses.questionAnswer(questions: qev.rawQuestions!, answers: ["Which DB?": "SQLite"]),
               ["hookSpecificOutput": ["hookEventName": "PreToolUse", "permissionDecision": "allow",
                                       "updatedInput": ["questions": askInput["questions"]!, "answers": ["Which DB?": "SQLite"]]]]))

// MARK: store (hook table)

@MainActor func storeChecks() async {
    var st = SessionStore()
    st.apply(ev("SessionStart"))
    check("SessionStart creates idle session, title = last path component, color 0",
          st.sessions.count == 1 && s1(st).status == .idle && s1(st).title == "proj" && s1(st).colorIndex == 0 && s1(st).cwd == "/tmp/proj")
    st.apply(ev("SessionStart", session: "s2"))
    check("second session gets colorIndex 1, order stable", st.sessions.map(\.id) == ["s1", "s2"] && st.sessions[1].colorIndex == 1)
    for n in 3...8 { st.apply(ev("SessionStart", session: "s\(n)")) }
    st.apply(ev("SessionStart", session: "s9"))
    check("colorIndex wraps at 6", st.sessions[6].colorIndex == 0 && st.sessions[8].colorIndex == 2)

    st = SessionStore()
    st.apply(ev("UserPromptSubmit", ["prompt": String(repeating: "p", count: 60)]))
    check("UserPromptSubmit: working, title stays last path component, prompt cut to 120", s1(st).status == .working && s1(st).title == "proj" && s1(st).prompt == String(repeating: "p", count: 60))
    st.apply(ev("UserPromptSubmit", ["prompt": "second"]))
    check("prompt not overwritten by later prompt", s1(st).prompt == String(repeating: "p", count: 60) && s1(st).title == "proj")
    let st2 = SessionStore()
    st2.apply(ev("UserPromptSubmit", ["prompt": "  a \n\t b  " + String(repeating: "x", count: 200)]))
    check("prompt whitespace-collapsed and capped at 120", st2.sessions[0].prompt?.hasPrefix("a b xxx") == true && st2.sessions[0].prompt?.count == 120)

    st.apply(ev("Stop"))
    st.apply(ev("PreToolUse", ["tool_name": "Bash", "tool_input": ["command": "ls -la"]]))
    check("PreToolUse: working + activity summary", s1(st).status == .working && s1(st).activity == "ls -la")

    st.apply(ev("PostToolUse", ["tool_name": "Bash", "tool_input": ["command": "ls"]]))
    st.apply(ev("PostToolUseFailure", ["tool_name": "Read", "tool_input": ["file_path": "/q/z.txt"]]))
    check("PostToolUse ok step / PostToolUseFailure failed step",
          s1(st).steps == [Step(toolName: "Bash", summary: "ls", ok: true), Step(toolName: "Read", summary: "Read z.txt", ok: false)])
    for n in 1...12 { st.apply(ev("PostToolUse", ["tool_name": "Grep", "tool_input": ["n": n]])) }
    check("steps capped at 8", s1(st).steps.count == 8)

    st.apply(ev("Notification", ["notification_type": "idle_prompt", "message": "waiting"]))
    check("Notification idle: status idle, message stored", s1(st).status == .idle && s1(st).activity == "waiting")
    st.apply(ev("UserPromptSubmit", ["prompt": "x"]))
    st.apply(ev("Notification", ["notification_type": "auth_success", "message": "nope"]))
    check("Notification other type ignored", s1(st).status == .working && s1(st).activity != "nope")

    st.apply(ev("TaskCreated")); st.apply(ev("TaskCreated"))
    check("TaskCreated increments total", s1(st).progress == Progress(done: 0, total: 2))
    st.apply(ev("TaskCompleted"))
    check("TaskCompleted increments done", s1(st).progress == Progress(done: 1, total: 2))

    let pl = SessionStore()
    func plan(_ tool: String, _ input: Any) { pl.apply(ev("PreToolUse", ["tool_name": tool, "tool_input": input])) }
    let todos: [[String: Any]] = [["content": "A", "status": "completed"], ["content": "B", "status": "in_progress"], ["content": "C", "status": "pending"]]
    plan("TodoWrite", ["todos": todos])
    check("TodoWrite sets progress (completed, total) and activity = in_progress item",
          s1(pl).progress == Progress(done: 1, total: 3) && s1(pl).activity == "B")
    plan("mcp__ccd_turn__update_plan", ["items": todos + [["content": "D", "status": "completed"]]])
    check("update_plan items sets progress", s1(pl).progress == Progress(done: 2, total: 4) && s1(pl).activity == "B")
    plan("mcp__ccd_turn__update_plan", ["advance": true])
    check("update_plan advance increments done", s1(pl).progress == Progress(done: 3, total: 4))
    plan("mcp__ccd_turn__update_plan", ["done": [1, 2], "start": 4])
    check("update_plan done[] adds its count, capped at total", s1(pl).progress == Progress(done: 4, total: 4))
    plan("TodoWrite", ["todos": todos])
    plan("mcp__ccd_turn__update_plan", ["done": [1], "start": 3])
    check("update_plan done[] adds its count", s1(pl).progress == Progress(done: 2, total: 3))
    plan("TodoWrite", ["todos": "oops"]); plan("TodoWrite", ["nope": 1]); plan("mcp__ccd_turn__update_plan", ["items": 5])
    plan("TodoWrite", ["todos": []]); plan("mcp__ccd_turn__update_plan", ["items": []])
    check("malformed or empty input leaves progress untouched", s1(pl).progress == Progress(done: 2, total: 3))
    let pn = SessionStore()
    pn.apply(ev("PreToolUse", ["tool_name": "mcp__ccd_turn__update_plan", "tool_input": ["advance": true]]))
    pn.apply(ev("PreToolUse", ["tool_name": "mcp__ccd_turn__update_plan"]))
    check("advance / done without existing progress, or no input, sets nothing", s1(pn).progress == nil)
    pn.apply(ev("PreToolUse", ["tool_name": "TodoWrite", "tool_input": ["todos": [["content": "A", "status": "pending"]]]]))
    check("no in_progress item falls back to tool name activity", s1(pn).activity == "TodoWrite" && s1(pn).progress == Progress(done: 0, total: 1))
    st.apply(ev("SubagentStart")); st.apply(ev("SubagentStart")); st.apply(ev("SubagentStop"))
    check("subagent count", s1(st).subagents == 1)
    st.apply(ev("SubagentStop")); st.apply(ev("SubagentStop"))
    check("subagent count never negative", s1(st).subagents == 0)

    st.apply(ev("Stop", ["last_assistant_message": "First line.\nSecond line."]))
    check("Stop: idle + first line of last message", s1(st).status == .idle && s1(st).activity == "First line.")
    st.apply(ev("SomethingNew", ["x": 1]))
    check("unknown event ignored", s1(st).status == .idle)

    st.dismiss(sessionID: "s1")
    check("dismiss hides from visibleSessions", st.visibleSessions.isEmpty && st.sessions.count == 1)
    st.apply(ev("PostToolUse", ["tool_name": "Bash"]))
    check("other events do not un-dismiss", st.visibleSessions.isEmpty)
    st.apply(ev("UserPromptSubmit", ["prompt": "again"]))
    check("UserPromptSubmit un-dismisses", st.visibleSessions.count == 1)

    st.apply(ev("SessionEnd"))
    check("SessionEnd: ended, row stays", s1(st).status == .ended && st.sessions.count == 1)

    // detail
    let multi = (1...12).map { "line \($0)" }.joined(separator: "\n")
    check("Bash detail = full multi-line command, summary stays one line",
          ev("PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": multi]]).detail == multi
          && ev("PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": multi]]).toolSummary == "line 1")
    check("Edit detail has path, old and new",
          ev("PermissionRequest", ["tool_name": "Edit", "tool_input": ["file_path": "/a/b.txt", "old_string": "OLD", "new_string": "NEW"]]).detail
          == "/a/b.txt\n--- old\nOLD\n+++ new\nNEW")
    check("Write detail has path and content",
          ev("PermissionRequest", ["tool_name": "Write", "tool_input": ["file_path": "/a/b.txt", "content": "hello"]]).detail == "/a/b.txt\nhello")
    check("Read detail is full path",
          ev("PermissionRequest", ["tool_name": "Read", "tool_input": ["file_path": "/a/b/c.txt"]]).detail == "/a/b/c.txt")
    check("other tool detail = name + sorted pretty JSON",
          ev("PermissionRequest", ["tool_name": "WebFetch", "tool_input": ["url": "https://x", "a": 1]]).detail.hasPrefix("WebFetch\n{\n  \"a\" : 1,\n  \"url\" : \"https://x\"\n}"))
    let big = ev("PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": String(repeating: "z", count: 20_050)]]).detail
    check("detail capped at 20000 with truncation line", big.hasSuffix("\n… truncated, 50 more characters") && big.count == 20_000 + "\n… truncated, 50 more characters".count)

    // held: permission
    st = SessionStore()
    var got: [Data] = []
    let pid = st.hold(ev("PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": "npm install"]])) { got.append($0) }!
    check("PermissionRequest: needsPermission + pending", s1(st).status == .needsPermission
          && s1(st).pending == .permission(id: pid, toolName: "Bash", summary: "npm install", detail: "npm install") && got.isEmpty)
    check("wrong-kind resolve rejected", !st.answerQuestion(id: pid, answers: [:]) && got.isEmpty)
    check("resolvePermission allow responds", st.resolvePermission(id: pid, allow: true) && got.count == 1
          && sameJSON(got[0], ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": ["behavior": "allow"]]]))
    check("after resolve: pending cleared, working", s1(st).pending == nil && s1(st).status == .working)
    check("second resolve is a no-op", !st.resolvePermission(id: pid, allow: false) && got.count == 1)

    got = []
    let did = st.hold(ev("PermissionRequest", ["tool_name": "Bash"])) { got.append($0) }!
    st.resolvePermission(id: did, allow: false)
    check("deny responds with deny JSON", sameJSON(got[0], ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": ["behavior": "deny", "message": "Denied from Agent Huddle"]]]))

    got = []
    let xid = st.hold(ev("PermissionRequest", ["tool_name": "Bash"])) { got.append($0) }!
    st.passthrough(id: xid)
    check("passthrough responds with empty body", got.count == 1 && got[0].isEmpty && s1(st).pending == nil)

    // held: question
    got = []
    let qid = st.hold(qev) { got.append($0) }!
    check("AskUserQuestion: asking + pending question", s1(st).status == .asking && s1(st).pending == .question(id: qid, questions: qev.questions))
    check("answerQuestion responds with echoed questions", st.answerQuestion(id: qid, answers: ["Which DB?": "Postgres"]) && got.count == 1
          && sameJSON(got[0], ["hookSpecificOutput": ["hookEventName": "PreToolUse", "permissionDecision": "allow",
                               "updatedInput": ["questions": askInput["questions"]!, "answers": ["Which DB?": "Postgres"]]]]))
    got = []
    let bad = st.hold(ev("PreToolUse", ["tool_name": "AskUserQuestion", "tool_input": ["questions": []]])) { got.append($0) }
    check("AskUserQuestion without questions passes through at once", bad == nil && got.count == 1 && got[0].isEmpty)

    // cancel
    got = []
    let cid = st.hold(ev("PermissionRequest", ["tool_name": "Bash"])) { got.append($0) }!
    st.cancelPending(id: cid)
    check("cancelPending clears pending, status working, no response", s1(st).pending == nil && s1(st).status == .working && got.isEmpty)
    check("cancelled id cannot be resolved", !st.resolvePermission(id: cid, allow: true) && got.isEmpty)

    // SessionEnd with held
    got = []
    st.hold(ev("PermissionRequest", ["tool_name": "Bash"])) { got.append($0) }
    st.apply(ev("SessionEnd"))
    check("SessionEnd releases held request with passthrough", got.count == 1 && got[0].isEmpty && s1(st).pending == nil && s1(st).status == .ended)

    // pending keeps status; held un-dismisses; unknown events; second permission request
    st = SessionStore()
    got = []
    let kid = st.hold(ev("PermissionRequest", ["tool_name": "Bash"])) { got.append($0) }!
    st.apply(ev("PreToolUse", ["tool_name": "Grep"])); st.apply(ev("Stop")); st.apply(ev("Notification", ["notification_type": "idle_prompt"]))
    check("events do not overwrite status while pending", s1(st).status == .needsPermission && s1(st).pending?.id == kid)
    check("other fields still update while pending", s1(st).activity == "Grep")
    st.resolvePermission(id: kid, allow: true)
    st.apply(ev("Stop"))
    check("status updates again after pending resolved", s1(st).status == .idle)
    st.dismiss(sessionID: "s1")
    st.hold(ev("PermissionRequest", ["tool_name": "Bash"])) { _ in }
    check("hold un-dismisses session", st.visibleSessions.count == 1)
    st = SessionStore()
    st.apply(ev("Bogus"))
    check("unknown event creates no session", st.sessions.isEmpty)
    got = []
    let p1 = st.hold(ev("PermissionRequest", ["tool_name": "Bash"])) { got.append($0) }!
    var got2: [Data] = []
    let p2 = st.hold(ev("PermissionRequest", ["tool_name": "Write"])) { got2.append($0) }!
    check("second PermissionRequest releases first with empty passthrough", got.count == 1 && got[0].isEmpty && got2.isEmpty)
    check("exactly one pending remains (the second)", s1(st).pending?.id == p2 && !st.resolvePermission(id: p1, allow: true) && got.count == 1)
    // question echo: unicode + nested values unchanged
    let fancy: [String: Any] = ["questions": [["question": "Wähle 数据库 🚀?", "header": "Ü", "multiSelect": false,
        "options": [["label": "日本語", "description": "naïve \"q\" \\ /"]], "meta": ["n": [1, 2.5, ["k": NSNull(), "b": true]], "e": [:]]]]]
    got = []
    let fq = ev("PreToolUse", ["tool_name": "AskUserQuestion", "tool_input": fancy])
    let fid = st.hold(fq) { got.append($0) }!
    st.answerQuestion(id: fid, answers: ["Wähle 数据库 🚀?": "日本語"])
    check("question answer echoes unicode/nested questions unchanged", got.count == 1
          && sameJSON(got[0], ["hookSpecificOutput": ["hookEventName": "PreToolUse", "permissionDecision": "allow",
                               "updatedInput": ["questions": fancy["questions"]!, "answers": ["Wähle 数据库 🚀?": "日本語"]]]]))

    // auto passthrough
    let fast = SessionStore(passthroughAfter: 0.2)
    got = []
    fast.hold(ev("PermissionRequest", ["tool_name": "Bash"])) { got.append($0) }
    check("auto-passthrough pending before timeout", s1(fast).pending != nil)
    let fired = await waitUntil({ got.count == 1 }, seconds: 2)
    check("auto-passthrough fires with empty body", fired && got[0].isEmpty && s1(fast).pending == nil && s1(fast).status == .working)
    got = []
    let rid = fast.hold(ev("PermissionRequest", ["tool_name": "Bash"])) { got.append($0) }!
    fast.resolvePermission(id: rid, allow: true)
    try? await Task.sleep(nanoseconds: 400_000_000)
    check("timer cancelled after resolve (single response)", got.count == 1 && !got[0].isEmpty)
}

// MARK: scanner

@MainActor func scannerChecks() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("huddle-scan-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    func put(_ name: String, _ s: String) { try! s.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8) }
    let me = getpid()
    put("\(me).json", #"{"pid":\#(me),"sessionId":"live-1","cwd":"/tmp/livedir","entrypoint":"claude-vscode","kind":"interactive"}"#)
    put("999999.json", #"{"pid":999999,"sessionId":"dead-unknown","cwd":"/tmp/d","entrypoint":"cli"}"#)
    put("999998.json", #"{"pid":999998,"sessionId":"dead-known","cwd":"/tmp/d","entrypoint":"cli"}"#)
    put("junk.json", "{oops not json")
    put("empty.json", "")
    put("abc.key", #"{"pid":\#(me),"sessionId":"key-session","cwd":"/tmp/k","entrypoint":"cli"}"#)
    put("huge.json", #"{"pid":99999999999999999,"sessionId":"huge","cwd":"/tmp/h"}"#)
    put("neg.json", #"{"pid":-5,"sessionId":"neg","cwd":"/tmp/h"}"#)
    let store = SessionStore()
    store.apply(ev("UserPromptSubmit", ["prompt": "hi"], session: "dead-known"))
    LiveSessionScanner(store: store, directory: dir).scanOnce()
    let byID = Dictionary(uniqueKeysWithValues: store.sessions.map { ($0.id, $0) })
    check("scanner adds live session as idle with pid/cwd/entrypoint",
          byID["live-1"]?.status == .idle && byID["live-1"]?.pid == Int(me) && byID["live-1"]?.cwd == "/tmp/livedir" && byID["live-1"]?.entrypoint == .vscode)
    check("scanner does not add unknown dead session", byID["dead-unknown"] == nil)
    check("scanner marks known session with dead pid as ended", byID["dead-known"]?.status == .ended)
    check("scanner ignores .key and malformed files", byID["key-session"] == nil && store.sessions.count == 2)
    check("huge/negative pid files ignored", byID["huge"] == nil && byID["neg"] == nil)
    // file disappearance ends a file-backed session; hook-only sessions are left alone
    put("gone.json", #"{"pid":\#(me),"sessionId":"gone","cwd":"/tmp/g","entrypoint":"cli"}"#)
    store.apply(ev("UserPromptSubmit", ["prompt": "hook only"], session: "hook-only"))
    let sc = LiveSessionScanner(store: store, directory: dir)
    sc.scanOnce()
    let goneAlive = store.sessions.first { $0.id == "gone" }?.status
    try? FileManager.default.removeItem(at: dir.appendingPathComponent("gone.json"))
    sc.scanOnce()
    check("file-backed session ended when its file disappears", goneAlive == .idle && store.sessions.first { $0.id == "gone" }?.status == .ended)
    check("hook-only session left alone by scanner", store.sessions.first { $0.id == "hook-only" }?.status == .working)
    check("scanner tolerates missing directory", { LiveSessionScanner(store: store, directory: dir.appendingPathComponent("nope")).scanOnce(); return true }())
    check("entrypoint mapping", Entrypoint(raw: "claude-vscode") == .vscode && Entrypoint(raw: "claude-desktop") == .desktop
          && Entrypoint(raw: "cli") == .cli && Entrypoint(raw: "sdk-cli") == .cli && Entrypoint(raw: "zzz") == .unknown && Entrypoint(raw: nil) == .unknown)
}

// MARK: server

@MainActor func serverChecks() async {
    let store = SessionStore()
    let port = freePort()
    let server = HuddleServer(store: store, port: port, debug: true)
    var ready = false, failed = false
    server.start(onReady: { ready = true }, onFailure: { _ in failed = true })
    check("server starts on free port", await waitUntil({ ready || failed }) && ready)
    guard ready else { return }
    let base = "http://127.0.0.1:\(port)"

    func send(_ method: String, _ path: String, body: Data? = nil, headers: [String: String] = [:]) async -> (Int, Data) {
        var r = URLRequest(url: URL(string: base + path)!)
        r.httpMethod = method
        r.httpBody = body
        r.timeoutInterval = 10
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        guard let (d, resp) = try? await URLSession.shared.data(for: r) else { return (-1, Data()) }
        return ((resp as! HTTPURLResponse).statusCode, d)
    }
    func hook(_ name: String, _ extra: [String: Any] = [:], headers: [String: String] = [:]) async -> (Int, Data) {
        var o: [String: Any] = ["hook_event_name": name, "session_id": "net-1", "cwd": "/tmp/net"]
        for (k, v) in extra { o[k] = v }
        return await send("POST", "/hook", body: jsonData(o), headers: headers)
    }

    let r1 = await hook("UserPromptSubmit", ["prompt": "hello server"])
    check("POST /hook normal event → 200 empty", r1.0 == 200 && r1.1.isEmpty)
    let st = await send("GET", "/state")
    let stJSON = parsed(st.1)
    let sessions = stJSON["sessions"] as? [[String: Any]] ?? []
    check("GET /state shows the session", st.0 == 200 && sessions.count == 1 && sessions[0]["id"] as? String == "net-1" && sessions[0]["status"] as? String == "working")
    check("Origin header → 403", (await hook("Stop", headers: ["Origin": "http://evil.example"])).0 == 403)
    check("session unchanged after rejected Origin request", store.sessions[0].status == .working)
    check("bad JSON → 400", (await send("POST", "/hook", body: Data("{nope".utf8))).0 == 400)
    check("missing session_id → 400", (await send("POST", "/hook", body: Data(#"{"hook_event_name":"Stop"}"#.utf8))).0 == 400)
    check("unknown path → 404", (await send("GET", "/nope")).0 == 404)
    check("GET /hook → 404", (await send("GET", "/hook")).0 == 404)
    server.getHandlers["/cb"] = { q in (200, "ok:\(q["a"] ?? "-"):\(q["b"] ?? "-")") }
    let gh = await send("GET", "/cb?a=1&b=x%20y")
    check("registered GET path → handler output (query parsed)", gh.0 == 200 && String(decoding: gh.1, as: UTF8.self) == "ok:1:x y")
    server.getHandlers["/bad"] = { _ in (400, "no") }
    check("handler status is used", (await send("GET", "/bad")).0 == 400)
    check("unregistered GET path → 404", (await send("GET", "/cb2")).0 == 404)
    check("registered path is GET only", (await send("POST", "/cb", body: Data("{}".utf8))).0 == 404)
    check("oversize body → 413", (await send("POST", "/hook", body: Data(count: 2 * 1024 * 1024 + 1))).0 == 413)

    // multi-chunk body via raw TCP
    let big = jsonData(["hook_event_name": "PostToolUse", "session_id": "net-chunk", "tool_name": "Bash", "tool_input": ["command": String(repeating: "x", count: 300_000)]])
    let chunked: Bool = await {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = inet_addr("127.0.0.1"); a.sin_port = port.bigEndian
        let rc = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard rc == 0 else { return false }
        var req = Data("POST /hook HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nContent-Length: \(big.count)\r\n\r\n".utf8)
        req.append(big)
        var off = 0
        while off < req.count {                       // small writes with pauses → many TCP chunks
            let n = min(7000, req.count - off)
            _ = req.withUnsafeBytes { write(fd, $0.baseAddress! + off, n) }
            off += n
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        // Blocking read OFF the main actor: the server runs on the main queue and must stay free to answer.
        return await Task.detached {
            var tv = timeval(tv_sec: 5, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            var out = [UInt8](repeating: 0, count: 512)
            let n = read(fd, &out, 512)
            return n > 0 && String(decoding: out[..<n], as: UTF8.self).hasPrefix("HTTP/1.1 200")
        }.value
    }()
    check("multi-chunk body reassembled via Content-Length", chunked && store.sessions.contains { $0.id == "net-chunk" && $0.steps.count == 1 })


    // raw-socket helper: writes chunks with pauses, returns (read result, response text)
    func raw(_ port: UInt16, _ chunks: [String], settle: UInt64 = 150_000_000, readAfter: Bool = true, probe: (() -> Void)? = nil) async -> (Int, String) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = inet_addr("127.0.0.1"); a.sin_port = port.bigEndian
        let rc = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard rc == 0 else { return (-2, "") }
        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        for c in chunks {
            let d = Array(c.utf8)
            _ = d.withUnsafeBytes { write(fd, $0.baseAddress!, d.count) }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        try? await Task.sleep(nanoseconds: settle)
        probe?()
        guard readAfter else { return (-3, "") }
        // The old blocking read ran on the main thread = the server's queue, so a slow machine could starve the
        // server for the whole 2 s read timeout (the flaky "1 failed"). Read on a background thread instead.
        return await Task.detached {
            var out = [UInt8](repeating: 0, count: 1024)
            let n = read(fd, &out, 1024)
            return (n, n > 0 ? String(decoding: out[..<n], as: UTF8.self) : "")
        }.value
    }
    let hostH = "Host: 127.0.0.1:\(port)\r\n"
    let body = #"{"hook_event_name":"Stop","session_id":"net-1"}"#
    check("non-numeric Content-Length → 400", (await raw(port, ["POST /hook HTTP/1.1\r\n\(hostH)Content-Length: abc\r\n\r\n"])).1.hasPrefix("HTTP/1.1 400"))
    check("POST /hook with no body → 400", (await send("POST", "/hook")).0 == 400)
    check("lowercase origin header → 403", (await raw(port, ["GET /state HTTP/1.1\r\n\(hostH)origin: http://evil.example\r\n\r\n"])).1.hasPrefix("HTTP/1.1 403"))
    check("bad Host → 403", (await raw(port, ["GET /state HTTP/1.1\r\nHost: evil.example\r\n\r\n"])).1.hasPrefix("HTTP/1.1 403"))
    check("Host with wrong port → 403", (await raw(port, ["GET /state HTTP/1.1\r\nHost: 127.0.0.1:1\r\n\r\n"])).1.hasPrefix("HTTP/1.1 403"))
    check("missing Host → 403", (await raw(port, ["GET /state HTTP/1.1\r\n\r\n"])).1.hasPrefix("HTTP/1.1 403"))
    check("GET handler with bad Host → 403", (await raw(port, ["GET /cb HTTP/1.1\r\nHost: evil.example\r\n\r\n"])).1.hasPrefix("HTTP/1.1 403"))
    check("GET handler with Origin → 403", (await raw(port, ["GET /cb HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nOrigin: http://evil.example\r\n\r\n"])).1.hasPrefix("HTTP/1.1 403"))
    check("Host localhost:port (any case) accepted", (await raw(port, ["GET /state HTTP/1.1\r\nHost: LocalHost:\(port)\r\n\r\n"])).1.hasPrefix("HTTP/1.1 200"))
    check("headers and body in separate writes still work",
          (await raw(port, ["POST /hook HTTP/1.1\r\n\(hostH)Content-Length: \(body.utf8.count)\r\n\r\n", body])).1.hasPrefix("HTTP/1.1 200"))

    // incomplete request is closed after requestTimeout; a held request is not
    let store3 = SessionStore()
    let port3 = freePort()
    let s3 = HuddleServer(store: store3, port: port3, debug: false, requestTimeout: 0.4)
    var ready3 = false
    s3.start(onReady: { ready3 = true }, onFailure: { _ in })
    _ = await waitUntil({ ready3 })
    check("incomplete request closed after timeout", (await raw(port3, ["POST /hook HTTP/1.1\r\nHost: 127.0.0.1:\(port3)\r\nContent-Length: 50\r\n\r\n{"], settle: 900_000_000)).0 == 0)
    let heldBody = String(decoding: jsonData(["hook_event_name": "PermissionRequest", "session_id": "h1", "tool_name": "Bash"]), as: UTF8.self)
    var heldStillPending = false
    _ = await raw(port3, ["POST /hook HTTP/1.1\r\nHost: 127.0.0.1:\(port3)\r\nContent-Length: \(heldBody.utf8.count)\r\n\r\n\(heldBody)"],
                  settle: 900_000_000, readAfter: false, probe: { heldStillPending = store3.sessions.first { $0.id == "h1" }?.pending != nil })
    check("held request not closed by the request timeout", heldStillPending)
    s3.stop()

    // held permission resolved via store
    let permTask = Task { await hook("PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": "npm install"]]) }
    check("held PermissionRequest registers pending", await waitUntil({ store.sessions.first { $0.id == "net-1" }?.pending != nil }))
    check("held request stays open", !permTask.isCancelled && store.sessions.first { $0.id == "net-1" }?.status == .needsPermission)
    if case .permission(let id, _, _, _)? = store.sessions.first(where: { $0.id == "net-1" })?.pending {
        store.resolvePermission(id: id, allow: true)
    }
    let pr = await permTask.value
    check("held PermissionRequest resolved via store → allow JSON", pr.0 == 200
          && sameJSON(pr.1, ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": ["behavior": "allow"]]]))

    // held question resolved via /debug/decide
    let qTask = Task { await hook("PreToolUse", ["tool_name": "AskUserQuestion", "tool_input": askInput]) }
    check("held AskUserQuestion registers pending", await waitUntil({ store.sessions.first { $0.id == "net-1" }?.status == .asking }))
    var qid = ""
    if case .question(let id, _)? = store.sessions.first(where: { $0.id == "net-1" })?.pending { qid = id }
    let dec = await send("POST", "/debug/decide", body: jsonData(["id": qid, "action": "allow", "answers": ["Which DB?": "SQLite"]]))
    let qr = await qTask.value
    check("/debug/decide answers question", dec.0 == 200 && qr.0 == 200
          && sameJSON(qr.1, ["hookSpecificOutput": ["hookEventName": "PreToolUse", "permissionDecision": "allow",
                             "updatedInput": ["questions": askInput["questions"]!, "answers": ["Which DB?": "SQLite"]]]]))
    check("/debug/decide unknown id → 404", (await send("POST", "/debug/decide", body: jsonData(["id": "zzz", "action": "deny"]))).0 == 404)

    // passthrough via debug
    let ptTask = Task { await hook("PermissionRequest", ["tool_name": "Bash"]) }
    _ = await waitUntil({ store.sessions.first { $0.id == "net-1" }?.pending != nil })
    if let id = store.sessions.first(where: { $0.id == "net-1" })?.pending?.id {
        _ = await send("POST", "/debug/decide", body: jsonData(["id": id, "action": "passthrough"]))
    }
    let ptr = await ptTask.value
    check("passthrough → 200 empty body", ptr.0 == 200 && ptr.1.isEmpty)

    // client disconnect cancels
    let dcTask = Task { await hook("PermissionRequest", ["tool_name": "Bash"]) }
    check("disconnect test: pending registered", await waitUntil({ store.sessions.first { $0.id == "net-1" }?.pending != nil }))
    dcTask.cancel()
    check("disconnected client → pending cancelled, status working",
          await waitUntil({ store.sessions.first { $0.id == "net-1" }?.pending == nil && store.sessions.first { $0.id == "net-1" }?.status == .working }))

    server.debugPostHandlers["/debug/echo"] = { b in (200, b) }
    let echo = await send("POST", "/debug/echo", body: Data(#"{"a":1}"#.utf8))
    check("debug POST handler runs when debug is on", echo.0 == 200 && sameJSON(echo.1, ["a": 1]))
    // lobby routes: a pack with a 1000-byte clip, a web folder with an index
    let lroot = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lobby-srv-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: lroot.appendingPathComponent("pack/clips"), withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(at: lroot.appendingPathComponent("web"), withIntermediateDirectories: true)
    try? Data("<html>lobby</html>".utf8).write(to: lroot.appendingPathComponent("web/index.html"))
    try? Data((0..<1000).map { UInt8($0 % 251) }).write(to: lroot.appendingPathComponent("pack/clips/a.mp4"))
    try? Data(count: 5).write(to: lroot.appendingPathComponent("pack/plate.png"))
    try? Data(#"{"version":1,"plate":"plate.png","worldSize":[100,50],"slots":[{"id":"desk-1","kind":"desk","rect":[0,0,50,50]}],"clips":[{"slot":"desk-1","character":"claude","state":"typing","file":"clips/a.mp4"},{"slot":"desk-1","character":"claude","state":"idle","file":"clips/gone.mp4"}]}"#.utf8).write(to: lroot.appendingPathComponent("pack/lobby.json"))
    server.configureLobby(web: lroot.appendingPathComponent("web"), pack: lroot.appendingPathComponent("pack"))
    let lh = "Host: 127.0.0.1:\(port)\r\n"
    let idx = await send("GET", "/lobby")
    check("GET /lobby serves index.html", idx.0 == 200 && String(decoding: idx.1, as: UTF8.self).contains("lobby"))
    let lm = await send("GET", "/lobby/manifest")
    check("GET /lobby/manifest is normalised and drops the missing clip", lm.0 == 200 && String(decoding: lm.1, as: UTF8.self).contains("a.mp4") && !String(decoding: lm.1, as: UTF8.self).contains("gone.mp4"))
    let r206 = await raw(port, ["GET /lobby/pack/clips/a.mp4 HTTP/1.1\r\n\(lh)Range: bytes=10-19\r\n\r\n"])
    check("pack file Range → 206 with Content-Range, Content-Length, Accept-Ranges, video/mp4",
          r206.1.hasPrefix("HTTP/1.1 206") && r206.1.contains("Content-Range: bytes 10-19/1000") && r206.1.contains("Content-Length: 10") && r206.1.contains("Accept-Ranges: bytes") && r206.1.contains("Content-Type: video/mp4"))
    let full = await send("GET", "/lobby/pack/clips/a.mp4")
    check("pack file without Range → 200 whole file", full.0 == 200 && full.1.count == 1000)
    check("unsatisfiable Range → 416", (await raw(port, ["GET /lobby/pack/clips/a.mp4 HTTP/1.1\r\n\(lh)Range: bytes=5000-\r\n\r\n"])).1.hasPrefix("HTTP/1.1 416"))
    let t1 = await send("GET", "/lobby/pack/%2e%2e/web/index.html"), t2 = await send("GET", "/lobby/pack/../web/index.html")
    check("pack path traversal → 404", t1.0 == 404 && t2.0 == 404)
    let lst = await send("GET", "/lobby/state")
    check("/lobby/state lists every slot", lst.0 == 200 && String(decoding: lst.1, as: UTF8.self).contains("desk-1"))
    check("/lobby with a foreign Origin → 403", (await raw(port, ["GET /lobby HTTP/1.1\r\n\(lh)Origin: http://evil.example\r\n\r\n"])).1.hasPrefix("HTTP/1.1 403"))
    let o1 = await raw(port, ["GET /lobby HTTP/1.1\r\n\(lh)Origin: http://127.0.0.1:\(port)\r\n\r\n"])
    let o2 = await raw(port, ["GET /state HTTP/1.1\r\n\(lh)Origin: http://127.0.0.1:\(port)\r\n\r\n"])
    check("/lobby with its own Origin is allowed, other routes are not", o1.1.hasPrefix("HTTP/1.1 200") && o2.1.hasPrefix("HTTP/1.1 403"))
    let dbg = await send("POST", "/debug/lobby", body: Data(#"{"slot":"desk-1","state":"wave","character":"claude"}"#.utf8))
    check("/debug/lobby overrides a slot in /lobby/state", dbg.0 == 200 && String(decoding: dbg.1, as: UTF8.self).contains("wave"))
    // /lobby/decide: token + origin rules
    let body0 = #"{"id":"nope","action":"deny"}"#
    func decideReq(_ hdr: String) -> String { "POST /lobby/decide HTTP/1.1\r\n\(lh)\(hdr)Content-Length: \(body0.utf8.count)\r\n\r\n\(body0)" }
    let tk = server.lobbyToken
    check("lobby token is long and random per server", tk.count >= 32 && tk != HuddleServer(store: store, port: 1, debug: false).lobbyToken)
    check("/lobby/decide without a token → 403", (await raw(port, [decideReq("")])).1.hasPrefix("HTTP/1.1 403"))
    check("/lobby/decide with a wrong token → 403", (await raw(port, [decideReq("X-Huddle-Token: wrong\r\n")])).1.hasPrefix("HTTP/1.1 403"))
    check("/lobby/decide with a foreign Origin and the right token → 403", (await raw(port, [decideReq("X-Huddle-Token: \(tk)\r\nOrigin: http://evil.example\r\n")])).1.hasPrefix("HTTP/1.1 403"))
    check("/lobby/decide with the right token and no Origin is accepted (unknown id → 404)", (await raw(port, [decideReq("X-Huddle-Token: \(tk)\r\n")])).1.hasPrefix("HTTP/1.1 404"))
    check("/lobby/decide with the right token and its own Origin is accepted", (await raw(port, [decideReq("X-Huddle-Token: \(tk)\r\nOrigin: http://127.0.0.1:\(port)\r\n")])).1.hasPrefix("HTTP/1.1 404"))
    let lt = Task { await hook("PermissionRequest", ["tool_name": "Bash"]) }
    _ = await waitUntil({ store.sessions.first { $0.id == "net-1" }?.pending != nil })
    let pend = store.sessions.first { $0.id == "net-1" }?.pending
    let lobbyStJSON = String(decoding: (await send("GET", "/lobby/state")).1, as: UTF8.self)
    check("/lobby/state carries the pending permission", lobbyStJSON.contains("\"type\":\"permission\"") && lobbyStJSON.contains(pend?.id ?? "?"))
    let body1 = #"{"id":"\#(pend?.id ?? "")","action":"allow"}"#
    let okR = await raw(port, ["POST /lobby/decide HTTP/1.1\r\n\(lh)X-Huddle-Token: \(tk)\r\nContent-Length: \(body1.utf8.count)\r\n\r\n\(body1)"])
    let lr = await lt.value
    check("/lobby/decide with the token resolves the held permission", okR.1.hasPrefix("HTTP/1.1 200") && lr.0 == 200 && String(decoding: lr.1, as: UTF8.self).contains("allow"))
    try? Data("<meta content=\"__HUDDLE_TOKEN__\">".utf8).write(to: lroot.appendingPathComponent("web/index.html"))
    let idx2 = String(decoding: (await send("GET", "/lobby")).1, as: UTF8.self)
    check("the served index contains the real token, not the placeholder", idx2.contains(tk) && !idx2.contains("__HUDDLE_TOKEN__"))
    try? FileManager.default.removeItem(at: lroot)
    server.stop()

    // debug off → 404; port in use → failure callback
    let port2 = freePort()
    let s2 = HuddleServer(store: store, port: port2, debug: false)
    var ready2 = false
    s2.start(onReady: { ready2 = true }, onFailure: { _ in })
    _ = await waitUntil({ ready2 })
    var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port2)/debug/decide")!)
    r.httpMethod = "POST"; r.httpBody = jsonData(["id": "x", "action": "allow"])
    let code = ((try? await URLSession.shared.data(for: r))?.1 as? HTTPURLResponse)?.statusCode
    check("/debug/decide → 404 when debug off", code == 404)
    s2.debugPostHandlers["/debug/lobby"] = { _ in (200, Data()) }
    var rl = URLRequest(url: URL(string: "http://127.0.0.1:\(port2)/debug/lobby")!)
    rl.httpMethod = "POST"; rl.httpBody = Data("{}".utf8)
    check("/debug/lobby → 404 when debug off", ((try? await URLSession.shared.data(for: rl))?.1 as? HTTPURLResponse)?.statusCode == 404)
    var rp = URLRequest(url: URL(string: "http://127.0.0.1:\(port2)/debug/presence")!)
    rp.httpMethod = "POST"; rp.httpBody = Data("{}".utf8)
    s2.debugPostHandlers["/debug/presence"] = { _ in (200, Data()) }
    check("/debug/presence → 404 when debug off", ((try? await URLSession.shared.data(for: rp))?.1 as? HTTPURLResponse)?.statusCode == 404)
    let stNo = (try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port2)/state")!))?.0 ?? Data()
    check("/state has no presence without a provider", !String(decoding: stNo, as: UTF8.self).contains("presence"))
    check("/state has an empty codex array without a provider",
          (((try? JSONSerialization.jsonObject(with: stNo)) as? [String: Any])?["codex"] as? [Any])?.isEmpty == true)
    s2.codexProvider = { [Session(id: "cx-1", cwd: "/tmp/proj", title: "proj", entrypoint: .unknown, status: .working,
                                  activity: "working", colorIndex: 0, lastEventAt: Date())] }
    let stCx = (try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port2)/state")!))?.0 ?? Data()
    let stCxJ = (try? JSONSerialization.jsonObject(with: stCx)) as? [String: Any]
    let cx = stCxJ?["codex"] as? [[String: Any]]
    check("/state lists the Codex session under codex, not sessions", cx?.count == 1 && cx?[0]["id"] as? String == "cx-1"
          && cx?[0]["status"] as? String == "working" && cx?[0]["cwd"] as? String == "/tmp/proj" && cx?[0]["lastEventAt"] is String
          && !((stCxJ?["sessions"] as? [[String: Any]])?.contains { $0["id"] as? String == "cx-1" } ?? true))
    s2.presenceProvider = { PresenceSnapshot(mode: "dim", awake: false, visible: true, alpha: 0.18, clickThrough: true, userHidden: false) }
    let stYes = (try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port2)/state")!))?.0 ?? Data()
    let pj = ((try? JSONSerialization.jsonObject(with: stYes)) as? [String: Any])?["presence"] as? [String: Any]
    check("/state contains the presence object", pj?["mode"] as? String == "dim" && pj?["alpha"] as? Double == 0.18
          && pj?["clickThrough"] as? Bool == true && pj?["awake"] as? Bool == false && pj?["userHidden"] as? Bool == false && pj?["visible"] as? Bool == true)
    var dupFailed = false
    HuddleServer(store: store, port: port2, debug: false).start(onFailure: { _ in dupFailed = true })
    check("port already in use → onFailure", await waitUntil({ dupFailed }))
    s2.stop()
}

// MARK: ended rows vanish

@MainActor func endedChecks() async {
    let st = SessionStore(endedRemoveAfter: 0.25)
    st.apply(ev("SessionStart", session: "e1")); st.apply(ev("SessionStart", session: "e2"))
    st.apply(ev("SessionEnd", session: "e1"))
    check("ended row stays at first", st.sessions.count == 2)
    check("ended row removed after the interval", await waitUntil({ st.sessions.map(\.id) == ["e2"] }, seconds: 3))
    st.apply(ev("SessionEnd", session: "e2"))
    st.apply(ev("UserPromptSubmit", ["prompt": "back"], session: "e2"))
    try? await Task.sleep(nanoseconds: 500_000_000)
    check("revived session is not removed", st.sessions.map(\.id) == ["e2"] && st.sessions[0].status == .working)

    // a removed row is not re-seeded by the scanner while its session file still exists
    let st2 = SessionStore(endedRemoveAfter: 0.2)
    st2.seed(sessionID: "r1", cwd: "/tmp/r", entrypoint: .unknown, pid: 1, alive: true)
    check("seed adds an alive unknown session", st2.sessions.map(\.id) == ["r1"])
    st2.apply(ev("SessionEnd", session: "r1"))
    check("ended row removed", await waitUntil({ st2.sessions.isEmpty }, seconds: 3))
    st2.seed(sessionID: "r1", cwd: "/tmp/r", entrypoint: .unknown, pid: 1, alive: true)
    check("removed row is not re-seeded", st2.sessions.isEmpty)
    st2.forgetRemoved(sessionID: "r1")
    st2.seed(sessionID: "r1", cwd: "/tmp/r", entrypoint: .unknown, pid: 1, alive: true)
    check("seeding works again once the file disappeared", st2.sessions.map(\.id) == ["r1"])
    st2.apply(ev("SessionEnd", session: "r1"))
    check("ended row removed again", await waitUntil({ st2.sessions.isEmpty }, seconds: 3))
    st2.apply(ev("UserPromptSubmit", ["prompt": "hi"], session: "r1"))
    check("a hook event brings a removed row back", st2.sessions.map(\.id) == ["r1"])
}

// MARK: PKCE, login gate, DJ lines

@MainActor func spotifyChecks() {
    let v = PKCE.makeVerifier()
    let okChars = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    check("verifier length 43...128 and unreserved charset", (43...128).contains(v.count) && v.allSatisfy { okChars.contains($0) })
    check("verifiers are random", PKCE.makeVerifier() != v)
    check("verifier uses a 64-char set (no modulo bias)", v.count == 64 && v.allSatisfy { $0 != "." && $0 != "~" })
    let plus = PKCE.queryURL("https://api.spotify.com/v1/search", [URLQueryItem(name: "q", value: "AC+DC C++ rock & roll")])
    check("+ in a query value is sent as %2B", plus?.absoluteString.contains("q=AC%2BDC%20C%2B%2B%20rock%20%26%20roll") == true)
    check("%2B decodes back to +", URLComponents(url: plus!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "AC+DC C++ rock & roll")
    // RFC 7636 appendix B test vector
    check("challenge = base64url(SHA256(verifier)) (RFC 7636 vector)",
          PKCE.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    let url = PKCE.authorizeURL(clientID: "cid", redirectURI: "http://127.0.0.1:47821/spotify/callback",
                                scopes: ["user-modify-playback-state", "user-read-playback-state"], state: "st", challenge: "ch")
    let q = Dictionary(uniqueKeysWithValues: (URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    check("authorize URL host/path", url?.host == "accounts.spotify.com" && url?.path == "/authorize")
    check("authorize URL params", q["client_id"] == "cid" && q["response_type"] == "code" && q["state"] == "st"
          && q["code_challenge_method"] == "S256" && q["code_challenge"] == "ch"
          && q["redirect_uri"] == "http://127.0.0.1:47821/spotify/callback" && q["scope"] == "user-modify-playback-state user-read-playback-state")
    let g = LoginGate()
    check("callback rejected when no login in flight", g.take(state: "anything") == nil && !g.inFlight)
    let l = g.begin()
    check("login in flight after begin", g.inFlight)
    check("state mismatch rejected (login stays in flight)", g.take(state: "wrong") == nil && g.take(state: nil) == nil && g.inFlight)
    check("matching state returns the verifier", g.take(state: l.state) == l.verifier)
    check("state is single use", g.take(state: l.state) == nil && !g.inFlight)
    let g2 = LoginGate(lifetime: 0)
    let l2 = g2.begin()
    check("expired login rejected", g2.take(state: l2.state) == nil)

    check("at least 30 generic DJ lines", DJLines.generic.count >= 30)
    check("every DJ line ends with an emoji or symbol",
          DJLines.all.allSatisfy { l in l.unicodeScalars.last.map { $0.value > 0x2000 || $0.properties.isEmoji && $0.value > 0x7f } ?? false })
    var prev: String? = nil
    var repeated = false
    for i in 0..<400 {
        let c = DJContext(waiting: i % 5 == 0 ? 1 : 0, working: i % 7 == 0 ? 4 : 0, live: 2, allIdle: i % 3 == 0, hour: i % 24, justQueued: i % 11 == 0)
        let n = DJLines.pick(c, previous: prev)
        if n == prev { repeated = true }
        prev = n
    }
    check("DJ line never repeats the previous one", !repeated)
    check("waiting agents get the waiting line", DJLines.waiting.contains(DJLines.pick(DJContext(waiting: 1, live: 1), previous: nil)))
}

// MARK: lobby

func lobbyChecks() {
    let good = """
    {"version":1,"plate":"plate.png","worldSize":[2688,1512],"future":"ignored",
     "slots":[{"id":"booth","kind":"booth","rect":[84,336,693,630]},
              {"id":"desk-1","kind":"desk","rect":[1638,630,882,798],"feather":0.1,"extra":1},
              {"id":"desk-2","kind":"desk","rect":[900,630,400,500]}],
     "clips":[{"slot":"booth","character":"dj","state":"nod","file":"clips/dj_nod.mp4","sourceRect":[40,160,330,300]},
              {"slot":"booth","character":"dj","state":"idle","file":"clips/dj_idle.mp4"},
              {"slot":"desk-1","character":"claude","state":"wave","file":"clips/w.mp4","loop":false,"then":"typing"}],
     "closeups":[{"slot":"desk-1","character":"claude","state":"typing","file":"close/t.mp4"}]}
    """
    let m = try? LobbyManifest.decode(Data(good.utf8))
    check("lobby manifest decodes a good file", m != nil && m!.slots.count == 3 && m!.clips.count == 3 && m!.closeups.count == 1 && m!.skipped == 0)
    check("lobby manifest world size and plate", m?.worldSize == CGSize(width: 2688, height: 1512) && m?.plate == "plate.png")
    check("lobby slot feather defaults to 0.08, explicit value kept", m?.slots[0].feather == 0.08 && m?.slots[1].feather == 0.1)
    check("lobby clip defaults: loop true, no sourceRect", m?.clips[1].loop == true && m?.clips[1].sourceRect == nil && m?.clips[0].sourceRect == CGRect(x: 40, y: 160, width: 330, height: 300))
    check("lobby one-shot clip keeps loop false and then", m?.clips[2].loop == false && m?.clips[2].then == "typing")

    let bad = """
    {"version":1,"plate":"p.png","worldSize":[1000,500],
     "slots":[{"id":"a","kind":"desk","rect":[0,0,100,100]},{"id":"b","kind":"desk","rect":[1,2,3]},{"kind":"desk"},
              {"id":"a","kind":"desk","rect":[5,5,10,10]},{"id":"far","kind":"desk","rect":[5000,5000,10,10]}],
     "clips":[{"slot":"a","character":"x","state":"idle","file":"f.mp4"},{"slot":"nope","character":"x","state":"idle","file":"f.mp4"},
              {"slot":"a","character":"x"}]}
    """
    let mb = try? LobbyManifest.decode(Data(bad.utf8))
    check("broken entries are skipped, the rest survive", mb != nil && mb!.slots.map(\.id) == ["a"] && mb!.clips.count == 1)
    check("skipped entries are counted", (mb?.skipped ?? 0) == 6)
    func fails(_ s: String, _ e: LobbyManifest.LoadError) -> Bool { (try? LobbyManifest.decode(Data(s.utf8))) == nil && ({ do { _ = try LobbyManifest.decode(Data(s.utf8)); return false } catch let x as LobbyManifest.LoadError { return x == e } catch { return false } })() }
    check("not JSON is a clear error", fails("nope", .invalidJSON))
    check("wrong version is a clear error", fails(#"{"version":2,"plate":"p","worldSize":[1,1]}"#, .unsupportedVersion(2)))
    check("missing plate is a clear error", fails(#"{"version":1,"worldSize":[1,1]}"#, .missingPlate))
    check("bad world size is a clear error", fails(#"{"version":1,"plate":"p","worldSize":[0,10]}"#, .badWorldSize))
    check("manifest search order: env first", LobbyManifest.packCandidates(env: ["HUDDLE_LOBBY_PACK": "/x/y"]).first?.path == "/x/y")

    let r1 = m!.resolve(slot: "booth", character: "dj", state: "nod")
    let r2 = m!.resolve(slot: "booth", character: "dj", state: "hype")
    let r3 = m!.resolve(slot: "desk-1", character: "claude", state: "typing")
    let r4 = m!.resolve(slot: "desk-2", character: "claude", state: "typing")
    check("fallback: exact state clip", { if case .clip(let c) = r1 { return c.state == "nod" }; return false }())
    check("fallback: missing state uses idle clip", { if case .idle(let c) = r2 { return c.state == "idle" }; return false }())
    check("fallback: no idle clip uses a still of the character", { if case .still(let c) = r3 { return c.state == "wave" }; return false }())
    check("fallback: nothing for that slot draws nothing", r4 == .none)

    check("default show: idle if present, else typing", m!.defaultShow(slot: "booth") == LobbyShow("dj", "idle") && m!.defaultShow(slot: "desk-1") == LobbyShow("claude", "wave") && m!.defaultShow(slot: "desk-2") == nil)
    check("states lists each character/state once", m!.states(slot: "booth").map(\.state) == ["nod", "idle"])

    // lobby files
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lobby-check-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: root.appendingPathComponent("clips"), withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: root.appendingPathComponent("clips/a.mp4").path, contents: Data(count: 10))
    check("lobby path: normal file resolves", LobbyFiles.resolve("clips/a.mp4", in: root) != nil)
    check("lobby path: .. is rejected", LobbyFiles.resolve("../x", in: root) == nil && LobbyFiles.resolve("clips/../../x", in: root) == nil)
    check("lobby path: encoded .. and absolute paths are rejected", LobbyFiles.resolve("%2e%2e/x", in: root) == nil && LobbyFiles.resolve("/etc/passwd", in: root) == nil && LobbyFiles.resolve("", in: root) == nil)
    try? FileManager.default.createSymbolicLink(at: root.appendingPathComponent("esc"), withDestinationURL: URL(fileURLWithPath: "/etc"))
    check("lobby path: a symlink out of the pack is rejected", LobbyFiles.resolve("esc/hosts", in: root) == nil)
    try? FileManager.default.removeItem(at: root)
    check("range: none means whole file", LobbyFiles.parseRange(nil, size: 100) == .whole)
    check("range: a-b", LobbyFiles.parseRange("bytes=10-19", size: 100) == .partial(start: 10, end: 19))
    check("range: open end and end clamped", LobbyFiles.parseRange("bytes=90-", size: 100) == .partial(start: 90, end: 99) && LobbyFiles.parseRange("bytes=90-500", size: 100) == .partial(start: 90, end: 99))
    check("range: suffix", LobbyFiles.parseRange("bytes=-10", size: 100) == .partial(start: 90, end: 99))
    check("range: start past the end is unsatisfiable", LobbyFiles.parseRange("bytes=100-", size: 100) == .unsatisfiable && LobbyFiles.parseRange("bytes=50-10", size: 100) == .unsatisfiable)
    check("range: multi-range and junk serve the whole file", LobbyFiles.parseRange("bytes=0-1,5-6", size: 100) == .whole && LobbyFiles.parseRange("lines=1-2", size: 100) == .whole)
    check("range: each answer is capped at the chunk size", LobbyFiles.parseRange("bytes=0-", size: 100, chunk: 30) == .partial(start: 0, end: 29))
    check("content types", LobbyFiles.contentType("a.mp4") == "video/mp4" && LobbyFiles.contentType("x.js").hasPrefix("text/javascript") && LobbyFiles.contentType("p.PNG") == "image/png")
    let nj = String(decoding: m!.json { $0 != "clips/dj_idle.mp4" }, as: UTF8.self)
    check("manifest json drops clips whose file is missing and uses rect arrays", !nj.contains("dj_idle") && nj.contains("\"rect\":[84,336,693,630]") && nj.contains("\"feather\":0.08"))

    // director
    let now = Date(timeIntervalSince1970: 1_000_000)
    let layout = [
        LobbySlot(id: "booth", kind: "booth", rect: CGRect(x: 0, y: 0, width: 10, height: 10)),
        LobbySlot(id: "desk-1", kind: "desk", rect: CGRect(x: 0, y: 0, width: 10, height: 10)),
        LobbySlot(id: "desk-2", kind: "desk", rect: CGRect(x: 0, y: 0, width: 10, height: 10)),
        LobbySlot(id: "sofa", kind: "sofa", rect: CGRect(x: 0, y: 0, width: 10, height: 10)),
        LobbySlot(id: "bed-1", kind: "bed", rect: CGRect(x: 0, y: 0, width: 10, height: 10)),
    ]
    func sess(_ id: String, _ st: Status, ago: TimeInterval = 0) -> Session { Session(id: id, status: st, lastEventAt: now.addingTimeInterval(-ago)) }
    var dir = LobbyDirector(slots: layout)
    var o = dir.direct(sessions: [sess("a", .working), sess("b", .needsPermission)], musicPlaying: false, justQueued: false, now: now)
    check("director: working shows typing at the first desk", o.shows["desk-1"] == LobbyShow("claude", "typing"))
    check("director: needs permission shows wave", o.shows["desk-2"] == LobbyShow("claude", "wave"))
    o = dir.direct(sessions: [sess("a", .asking), sess("b", .idle, ago: 30)], musicPlaying: false, justQueued: false, now: now)
    check("director: a question also waves, and keeps its desk", o.shows["desk-1"]?.state == "wave" && o.deskOf["a"] == "desk-1")
    check("director: recently idle shows idle", o.shows["desk-2"]?.state == "idle")
    o = dir.direct(sessions: [sess("a", .idle, ago: 599), sess("b", .idle, ago: 600)], musicPlaying: false, justQueued: false, now: now)
    check("director: idle 10 minutes or more dozes", o.shows["desk-1"]?.state == "idle" && o.shows["desk-2"]?.state == "doze")
    check("director: beds stay empty", o.shows["bed-1"] == nil)
    check("director: music off -> DJ idle, sofa idle", o.shows["booth"] == LobbyShow("dj", "idle") && o.shows["sofa"]?.state == "idle")
    o = dir.direct(sessions: [], musicPlaying: true, justQueued: false, now: now)
    check("director: music on -> DJ nod, sofa bob", o.shows["booth"]?.state == "nod" && o.shows["sofa"]?.state == "bob")
    var d2 = LobbyDirector(slots: layout)
    let q1 = d2.direct(sessions: [], musicPlaying: true, justQueued: true, now: now).shows["booth"]?.state
    let q1b = d2.direct(sessions: [], musicPlaying: true, justQueued: true, now: now).shows["booth"]?.state
    _ = d2.direct(sessions: [], musicPlaying: true, justQueued: false, now: now)
    let q2 = d2.direct(sessions: [], musicPlaying: true, justQueued: true, now: now).shows["booth"]?.state
    check("director: a queued song gives point, then hype next time, steady within one window", q1 == "point" && q1b == "point" && q2 == "hype")

    // stable desks, exit, overflow
    var d3 = LobbyDirector(slots: layout)
    _ = d3.direct(sessions: [sess("a", .working), sess("b", .working)], musicPlaying: false, justQueued: false, now: now)
    o = d3.direct(sessions: [sess("b", .working), sess("a", .working)], musicPlaying: false, justQueued: false, now: now)
    check("director: desk assignment is stable when the order changes", o.deskOf["a"] == "desk-1" && o.deskOf["b"] == "desk-2")
    o = d3.direct(sessions: [sess("a", .ended), sess("b", .working)], musicPlaying: false, justQueued: false, now: now)
    check("director: an ended session leaves with exit and its desk is held", o.shows["desk-1"] == LobbyShow("claude", "exit") && o.deskOf["a"] == nil)
    o = d3.direct(sessions: [sess("b", .working), sess("c", .working)], musicPlaying: false, justQueued: false, now: now.addingTimeInterval(2))
    check("director: a new session does not take a desk that is still exiting", o.overflow == ["c"] && o.shows["desk-1"]?.state == "exit")
    o = d3.direct(sessions: [sess("b", .working), sess("c", .working)], musicPlaying: false, justQueued: false, now: now.addingTimeInterval(11))
    check("director: after the exit the desk is free for the waiting session", o.overflow.isEmpty && o.deskOf["c"] == "desk-1" && o.deskOf["b"] == "desk-2")
    var d4 = LobbyDirector(slots: layout)
    o = d4.direct(sessions: (1...5).map { sess("s\($0)", .working) }, musicPlaying: false, justQueued: false, now: now)
    check("director: overflow lists sessions beyond the desks, in order", o.overflow == ["s3", "s4", "s5"] && o.deskOf.count == 2)
    let rest = (2...5).map { sess("s\($0)", .working) }
    o = d4.direct(sessions: rest, musicPlaying: false, justQueued: false, now: now.addingTimeInterval(20))
    check("director: a dismissed session leaves with exit and its desk is held", o.shows["desk-1"]?.state == "exit" && o.overflow == ["s3", "s4", "s5"])
    o = d4.direct(sessions: rest, musicPlaying: false, justQueued: false, now: now.addingTimeInterval(31))
    check("director: then the first overflow session takes the freed desk", o.deskOf["s3"] == "desk-1" && o.overflow == ["s4", "s5"])
}

// MARK: presence (idle fade) rules

@MainActor func presenceChecks() {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
    typealias In = PresenceModel.Input
    var m = PresenceModel(now: t0)
    var o = m.step(In(mode: .dim), now: at(0))
    check("presence: awake right after launch", o.awake && o.alpha == 1 && !o.clickThrough && o.visible)
    o = m.step(In(mode: .dim), now: at(3.9))
    check("presence: still awake just inside the 4 s grace", o.awake && o.alpha == 1)
    o = m.step(In(mode: .dim), now: at(4.0))
    check("presence: dim after the grace, click-through, alpha 0.18", !o.awake && o.alpha == 0.18 && o.clickThrough && o.visible)
    for t in stride(from: 5.0, to: 30.0, by: 5.0) { o = m.step(In(mode: .dim), now: at(t)) }   // sessions changing status feed no input at all
    check("presence: activity does not wake (nothing but the inputs can)", !o.awake && o.alpha == 0.18)
    var h = PresenceModel(now: t0)
    _ = h.step(In(mode: .hidden), now: at(0))
    o = h.step(In(mode: .hidden), now: at(5))
    check("presence: hidden mode fades to alpha 0, click-through, still ordered in", o.alpha == 0 && o.clickThrough && o.visible)
    // hover: a pass-by does not wake, 0.5 s does, and it stays awake while inside
    _ = m.step(In(mode: .dim, pointerInside: true), now: at(40))
    o = m.step(In(mode: .dim, pointerInside: true), now: at(40.3))
    check("presence: hover under 0.4 s does not wake", !o.awake)
    o = m.step(In(mode: .dim, pointerInside: false), now: at(40.35))
    _ = m.step(In(mode: .dim, pointerInside: true), now: at(41))
    o = m.step(In(mode: .dim, pointerInside: true), now: at(41.3))
    check("presence: a pass-by that left and came back restarts the 0.4 s", !o.awake)
    o = m.step(In(mode: .dim, pointerInside: true), now: at(41.5))
    check("presence: hover for 0.5 s wakes", o.awake && o.alpha == 1 && !o.clickThrough)
    o = m.step(In(mode: .dim, pointerInside: true), now: at(60))
    check("presence: stays awake while the pointer stays inside", o.awake)
    o = m.step(In(mode: .dim, pointerInside: false), now: at(63.9))
    check("presence: grace of 4 s after the pointer leaves", o.awake)
    o = m.step(In(mode: .dim, pointerInside: false), now: at(64.1))
    check("presence: faded again after the grace", !o.awake)
    o = h.step(In(mode: .hidden, pending: true), now: at(70))
    check("presence: pending wakes even in hidden mode", o.awake && o.alpha == 1 && !o.clickThrough)
    o = h.step(In(mode: .hidden, keyWindow: true), now: at(90))
    check("presence: key window keeps it awake", o.awake)
    o = h.step(In(mode: .hidden, keyWindow: true), now: at(200))
    check("presence: key window keeps it awake for as long as it lasts", o.awake)
    o = h.step(In(mode: .hidden), now: at(203))
    check("presence: after the key window ends the grace runs", o.awake)
    o = h.step(In(mode: .hidden), now: at(204.1))
    check("presence: then it fades", !o.awake && o.alpha == 0)
    var off = PresenceModel(now: t0)
    o = off.step(In(mode: .off), now: at(1000))
    check("presence: mode off never fades", o.awake && o.alpha == 1 && !o.clickThrough)

    // toggle: faded -> wake, awake -> user-hide, user-hidden -> show awake
    var g = PresenceModel(now: t0)
    _ = g.step(In(mode: .dim), now: at(10))
    g.toggle(now: at(10))
    o = g.step(In(mode: .dim), now: at(10))
    check("presence toggle: faded -> awake and visible", o.awake && o.visible && !g.userHidden)
    o = g.step(In(mode: .dim), now: at(13.9))
    check("presence toggle: the wake gets a fresh grace period", o.awake)
    g.toggle(now: at(13.9))
    o = g.step(In(mode: .dim), now: at(13.9))
    check("presence toggle: awake -> user-hidden", !o.visible && g.userHidden)
    g.toggle(now: at(20))
    o = g.step(In(mode: .dim), now: at(20))
    check("presence toggle: user-hidden -> shown awake", o.visible && o.awake && !g.userHidden)
    o = g.step(In(mode: .dim), now: at(24.5))
    check("presence toggle: shown panel fades again after the grace", o.visible && !o.awake)

    // user-hidden + pending: shown awake, hidden again 3 s after it clears
    var u = PresenceModel(now: t0)
    _ = u.step(In(mode: .dim), now: at(0))
    u.toggle(now: at(0))
    o = u.step(In(mode: .dim), now: at(0))
    check("presence hide: user-hidden panel is not visible", !o.visible)
    o = u.step(In(mode: .dim, pending: true), now: at(10))
    check("presence hide: a pending request shows it awake", o.visible && o.awake && o.alpha == 1 && !o.clickThrough)
    o = u.step(In(mode: .dim, pending: true), now: at(500))
    check("presence hide: stays shown for as long as it is pending", o.visible && o.awake)
    o = u.step(In(mode: .dim), now: at(502.9))
    check("presence hide: still shown just under 3 s after it cleared", o.visible && o.awake)
    o = u.step(In(mode: .dim), now: at(503.1))
    check("presence hide: hidden again 3 s after it cleared", !o.visible && u.userHidden)
}

/// Jump arrow: finds the desktop app's exact chat from its per-chat JSON records (synthetic ones here).
func desktopLinkChecks() {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("huddle-desktoplink-\(UUID().uuidString)")
    func write(_ dir: String, _ chat: String, cli: String, last: String? = nil, cwd: String, archived: Bool = false, sessionId: String? = nil) {
        let d = root.appendingPathComponent(dir, isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        var o: [String: Any] = ["sessionId": sessionId ?? chat, "cliSessionId": cli, "cwd": cwd, "originCwd": cwd, "isArchived": archived]
        if let last { o["lastAssistantCliSessionId"] = last }
        try? jsonData(o).write(to: d.appendingPathComponent("\(chat).json"))
    }
    let a = "local_aaaaaaaa-0000-4000-8000-000000000001", b = "local_bbbbbbbb-0000-4000-8000-000000000002", c = "local_cccccccc-0000-4000-8000-000000000003"
    write("acct/org", a, cli: "cli-a", cwd: "/p/one")
    write("acct/org", b, cli: "cli-b", last: "cli-b2", cwd: "/p/two")
    write("acct/org", c, cli: "cli-c", cwd: "/p/two")
    check("desktop link: matches the chat that runs this session", DesktopLink.url(cliSessionId: "cli-a", cwd: "/elsewhere", root: root)?.absoluteString == "claude://claude.ai/epitaxy/\(a)")
    check("desktop link: matches lastAssistantCliSessionId too", DesktopLink.url(cliSessionId: "cli-b2", cwd: "/elsewhere", root: root)?.absoluteString == "claude://claude.ai/epitaxy/\(b)")
    check("desktop link: unknown id with one chat in that folder falls back to it", DesktopLink.url(cliSessionId: "new", cwd: "/p/one", root: root)?.absoluteString == "claude://claude.ai/epitaxy/\(a)")
    check("desktop link: unknown id with two chats in that folder gives nil (never the wrong chat)", DesktopLink.url(cliSessionId: "new", cwd: "/p/two", root: root) == nil)
    check("desktop link: unknown id and folder gives nil", DesktopLink.url(cliSessionId: "new", cwd: "/nowhere", root: root) == nil)
    write("acct2/org", a, cli: "cli-a", cwd: "/p/one")   // the same chat recorded under a second account folder
    check("desktop link: the same chat in two folders counts once", DesktopLink.url(cliSessionId: "new", cwd: "/p/one", root: root) != nil)
    write("acct/org", "local_dddddddd-0000-4000-8000-000000000004", cli: "cli-d", cwd: "/p/four", archived: true)
    check("desktop link: archived chats are ignored", DesktopLink.url(cliSessionId: "cli-d", cwd: "/p/four", root: root) == nil)
    write("acct/org", "local_eeeeeeee-0000-4000-8000-000000000005", cli: "cli-e", cwd: "/p/five", sessionId: "local_../../etc/passwd")
    check("desktop link: an id that is not local_<uuid> is never used", DesktopLink.url(cliSessionId: "cli-e", cwd: "/p/five", root: root) == nil)
    check("desktop link: a missing folder gives nil", DesktopLink.url(cliSessionId: "x", cwd: "/p", root: root.appendingPathComponent("nope")) == nil)
    try? FileManager.default.removeItem(at: root)
}


func codexChecks() {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let now = Date(), c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
    let dir = root.appendingPathComponent(String(format: "%04d/%02d/%02d", c.year!, c.month!, c.day!))
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let file = dir.appendingPathComponent("test.jsonl")
    let meta = #"{"type":"session_meta","payload":{"id":"test","cwd":"/tmp/project","source":"vscode"}}"#
    let started = #"{"type":"event_msg","payload":{"type":"task_started"}}"#
    let done = #"{"type":"event_msg","payload":{"type":"task_complete"}}"#
    let aborted = #"{"type":"event_msg","payload":{"type":"turn_aborted"}}"#
    let limit = #"{"timestamp":"2026-11-18T10:19:41.749Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":10,"window_minutes":300},"secondary":{"used_percent":56,"window_minutes":10080}}}}"#
    func write(_ lines: [String]) { try! (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8) }
    write([meta, started, limit])
    var result = CodexScanner.read(root: root, now: now)
    check("Codex started and title", result.0.first?.status == .working && result.0.first?.title == "project")
    check("Codex rate limit fractional timestamp", result.1 == "10% · 5h  56% · week")
    write([meta, started, done]); result = CodexScanner.read(root: root, now: now)
    check("Codex completed is idle", result.0.first?.activity == "idle")
    write([meta, started, aborted]); result = CodexScanner.read(root: root, now: now)
    check("Codex aborted is idle", result.0.first?.activity == "idle")
    write([meta]); result = CodexScanner.read(root: root, now: now)
    check("Codex missing turn event is unknown", result.0.first?.activity == "state unknown")
    let filler = #"{"type":"response_item","payload":{"type":"ignored","text":""# + String(repeating: "x", count: 650_000) + #""}}"#
    write([meta, started, filler]); var cache: [String: CodexScanner.CachedState] = [:]
    result = CodexScanner.read(root: root, now: now, cache: &cache)
    check("Codex recovers start before large tail", result.0.first?.activity == "working")
    let append = try! FileHandle(forWritingTo: file); try! append.seekToEnd(); try! append.write(contentsOf: Data((filler + "\n").utf8)); try! append.close()
    result = CodexScanner.read(root: root, now: now, cache: &cache)
    check("Codex retains state across append", result.0.first?.activity == "working")
    write([meta, done, filler]); result = CodexScanner.read(root: root, now: now, cache: &cache)
    check("Codex replacement invalidates cached state", result.0.first?.activity == "idle")
    let sub = #"{"type":"session_meta","payload":{"id":"sub","source":{"subagent":{"thread_spawn":{}}}}}"#
    write([sub, started]); check("Codex skips subagents", CodexScanner.read(root: root, now: now).0.isEmpty)
    let data = Data(("partial\n" + started + "\n" + String(repeating: "x", count: 615000) + "\n{bad}\n").utf8)
    check("Codex skips partial oversized malformed lines", CodexScanner.parseLines(data, dropFirst: true).count == 1)
    func oldFile(daysBack: Int, modifiedAgo: TimeInterval) -> [Session] {
        let day = Calendar.current.date(byAdding: .day, value: -daysBack, to: now)!
        let p = Calendar.current.dateComponents([.year, .month, .day], from: day)
        let d = root.appendingPathComponent(String(format: "old/%04d/%02d/%02d", p.year!, p.month!, p.day!))
        try! FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let f = d.appendingPathComponent("rollout-x_y.jsonl")
        try! (meta + "\n" + started + "\n").write(to: f, atomically: true, encoding: .utf8)
        try! FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-modifiedAgo)], ofItemAtPath: f.path)
        defer { try? FileManager.default.removeItem(at: root.appendingPathComponent("old")) }
        return CodexScanner.read(root: root.appendingPathComponent("old"), now: now).0
    }
    check("Codex finds recently modified file in 10-day-old folder", oldFile(daysBack: 10, modifiedAgo: 60).count == 1)
    check("Codex skips stale file in 10-day-old folder", oldFile(daysBack: 10, modifiedAgo: 7200).isEmpty)
    check("Codex skips fresh file in 40-day-old folder", oldFile(daysBack: 40, modifiedAgo: 60).isEmpty)
}

codexChecks()
await storeChecks()
await endedChecks()
spotifyChecks()
func djCommandChecks() {
    let cases: [(String, DJCommand?)] = [
        ("pause", .pause), ("Stop the music!", .pause), ("play", .resume), ("  Resume ", .resume),
        ("skip", .next), ("next song", .next), ("please skip", .next), ("skip it please", .next),
        ("previous", .previous), ("go back", .previous),
        ("louder", .louder), ("turn it down", .quieter), ("mute", .volume(0)),
        ("volume 40", .volume(40)), ("set the volume to 75%", .volume(75)), ("vol 250", .volume(100)),
        ("play daft punk", .playNow("daft punk")), ("queue Blinding Lights", .queue("blinding lights")), ("add sicko mode", .queue("sicko mode")),
        ("play daft punk now", .playNow("daft punk")), ("hey dj play now sicko mode", .playNow("sicko mode")), ("queue gimmick gunna now", .playNow("gimmick gunna")),
        ("play gimmick gunna", .playNow("gimmick gunna")), ("play stop", .playNow("stop")), ("daft punk", nil), ("blinding lights", nil), ("play ", .resume), ("", nil), ("   ", nil),
    ]
    for (text, want) in cases { check("DJ command \"\(text)\"", DJCommand.parse(text) == want) }
}

func tokenFileChecks() {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("huddle-tokenfile-\(UUID().uuidString)/AgentHuddle")
    defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
    let url = root.appendingPathComponent(TokenFile.name)
    func mode(_ path: String) -> Int { ((try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions] as? Int) ?? -1 }
    check("token file: missing reads as missing", TokenFile.read(root: root) == .missing)
    let ok = (try? TokenFile.write("abc-123", root: root)) != nil
    check("token file: round trip", ok && TokenFile.read(root: root) == .token("abc-123"))
    check("token file: file mode 0600", mode(url.path) == 0o600)
    check("token file: folder mode 0700", mode(root.path) == 0o700)
    chmod(url.path, 0o644); chmod(root.path, 0o755)
    let ok2 = (try? TokenFile.write("def-456", root: root)) != nil
    check("token file: rewrite restores 0600 and 0700", ok2 && mode(url.path) == 0o600 && mode(root.path) == 0o700 && TokenFile.read(root: root) == .token("def-456"))
    check("token file: no temp files left", (try? FileManager.default.contentsOfDirectory(atPath: root.path)) == [TokenFile.name])
    TokenFile.delete(root: root)
    check("token file: delete", TokenFile.read(root: root) == .missing && !FileManager.default.fileExists(atPath: url.path))
}

scannerChecks()
tokenFileChecks()
djCommandChecks()
lobbyChecks()
presenceChecks()
desktopLinkChecks()
await serverChecks()

print("\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
