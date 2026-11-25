# Agent Huddle — architecture contract

A floating macOS widget that lists every running Claude Code session, shows what each is doing,
and lets the user approve permission prompts and answer agent questions without switching windows.

This file is the contract. Workers build against it. If something here is wrong or impossible,
stop and report it; do not silently diverge.

## Hard rules for every worker

- Machine: macOS 27, Apple silicon, Swift 6.4 with Command Line Tools only. **No Xcode.** Never use
  `xcodebuild`, `.xcodeproj`, storyboards or asset catalogs. Everything builds with `swift build`.
- No third-party dependencies. Foundation, Network, AppKit, SwiftUI only.
- `Package.swift` uses swift-tools-version 6.0 with `swiftLanguageModes: [.v5]` on every target
  (avoids strict-concurrency friction). Minimum platform `.macOS(.v14)`.
- **Never put Claude Code hooks in this repo's root `.claude/` folder or in `~/.claude/settings.json`.**
  The people building this are Claude Code sessions inside this repo; a held-open permission hook
  at the root would freeze them. Hooks under development live only in `sandbox/.claude/settings.json`.
- Never edit anything under `~/.claude/`.
- Do not commit, push, or create branches.
- A hook on this machine rejects your first Bash call and your first Write/Edit to each new file,
  asking you to "present facts". State the facts it lists in plain text, then retry the same call.
- Only touch the files your brief assigns to you.
- Finish by running the verification your brief names and paste the real output in your report.
  If it fails, say so; never report success you did not observe.

## Layout

```
Package.swift
Sources/HuddleCore/      pure logic, no UI: models, decoding, store, HTTP server, hook responses
Sources/AgentHuddle/     the app: NSPanel + SwiftUI views (executable target)
Sources/huddle-check/    executable self-check: asserts over HuddleCore, exit code 0/1
fixtures/                real hook payloads captured in milestone 0, one JSON file per event
scripts/                 replay-fixtures.sh, run.sh
sandbox/                 throwaway dir where test Claude sessions run; holds the dev hook config
spike/                   milestone 0 throwaway (Bun script + findings)
docs/                    this file, FINDINGS.md
plugin/                  milestone 5: .claude-plugin/plugin.json + hooks/hooks.json
```

Tests: use the `huddle-check` executable (plain `precondition`/custom assert helper, prints
PASS/FAIL per case, exits non-zero on any failure). Do not depend on XCTest; it is not available
without Xcode.

## Data flow

```
Claude Code session --(http hook, POST JSON)--> HuddleServer (127.0.0.1:47821) --> SessionStore --> SwiftUI panel
                    <--(held-open HTTP response carries the decision)--
```

## HTTP server (HuddleCore, built on Network.framework NWListener)

- Binds `127.0.0.1` only, port `47821` (override with env `HUDDLE_PORT`).
- Minimal HTTP/1.1: parse request line, headers, `Content-Length` body. One request per connection,
  respond with `Connection: close`. Bodies up to 2 MB.
- Reject any request that carries an `Origin` header with 403 (blocks web pages from talking to it).
- Routes:
  - `POST /hook` — body is the Claude Code hook JSON; route on its `hook_event_name` field.
  - `GET /state` — JSON snapshot of the store (for scripts and checks): `sessions` (Claude Code) and
    `codex` (the Codex chats the panel's `CodexScanner` currently shows, same `Session` fields; `[]` when none).
  - `POST /debug/decide` — only when env `HUDDLE_DEBUG=1`; body `{"id": "...", "action": "allow|deny|passthrough", "answers": {...}?}`.
    Lets scripts resolve a pending request without clicking. Returns 404 when debug is off.
- Unknown route 404; malformed JSON 400. Never crash on bad input.

### Hook handling

| Event | Server response | Effect on store |
|---|---|---|
| SessionStart | empty 200 at once | create/refresh session |
| UserPromptSubmit | empty 200 | status = working; `prompt` = first prompt (whitespace-collapsed, 120 chars) if not yet set; un-dismiss |
| PreToolUse, tool != AskUserQuestion | empty 200 | status = working; activity = summary of tool call |
| PreToolUse, tool == AskUserQuestion | **held** until answered | status = asking; pending question |
| PostToolUse / PostToolUseFailure | empty 200 | append to recent steps (keep last 8) |
| PermissionRequest | **held** until decided | status = needsPermission; pending permission |
| Notification | empty 200 | if type is idle/needs-input, status = idle; store message |
| TaskCreated / TaskCompleted | empty 200 | progress counters (total / done) |
| SubagentStart / SubagentStop | empty 200 | running-subagent count |
| Stop | empty 200 | status = idle; activity = first line of `last_assistant_message` |
| SessionEnd | empty 200 | status = ended (row stays until dismissed) |
| anything else | empty 200 | ignored |

Held requests:
- Resolve with the exact JSON Claude Code expects (shapes below), or with an **empty 200 body**
  meaning "no decision, let Claude Code show its normal prompt" (passthrough).
- Auto-passthrough after 540 s (hook timeout is 600 s).
- If the client closes the connection before a decision, drop the pending item and set status = working.

Response shapes (confirm against `docs/FINDINGS.md` once milestone 0 lands):

```json
{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}
{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Denied from Agent Huddle"}}}
{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow",
  "updatedInput":{"questions":[...echo original...],"answers":{"<question text>":"<chosen label>"}}}}
```

## Model (HuddleCore)

```
Session: id, cwd, title, prompt?, entrypoint (cli | vscode | desktop | unknown), pid?, status,
         activity (one line), steps [Step] (last 8), progress (done, total)?, subagents (Int),
         pending: Pending?, dismissed (Bool), colorIndex (0...5), lastEventAt
Status:  working | needsPermission | asking | idle | ended
Step:    toolName, summary, ok (Bool)
Pending: .permission(id, toolName, summary, detail) | .question(id, questions [Question])
Question: text, header, options [label, description], multiSelect
```

- Title is always the last path component of `cwd`. `Session.prompt` (optional) holds the first prompt; shown as a secondary line only when the row is expanded.
- Permission pending carries `detail` (full command / path + old+new / path + content / tool name + sorted JSON, capped at 20,000 chars with a truncation line); the card shows it in a scrollable monospace view. `Session.pendingSince` guards Allow/Deny/Send for 500 ms.
- Tool summary: Bash → the command (first line, 80 chars); Read/Edit/Write → "<Tool> <file name>";
  others → tool name.
- `SessionStore` is an `ObservableObject` on the main actor; all mutation goes through it.
- Live-session seeding: at launch and every 5 s, read `~/.claude/sessions/<pid>.json`
  (fields `pid`, `sessionId`, `cwd`, `entrypoint`, `kind`). Add unknown live sessions as `idle`;
  mark sessions whose pid is gone as `ended`. Read-only; tolerate missing or malformed files.
  Entrypoint mapping: contains "vscode" → vscode; "claude-desktop" → desktop; "cli" → cli.

## App (AgentHuddle target)

- `NSApplication` with `.accessory` activation policy (no Dock icon), started from `main.swift`.
- One borderless, non-activating, floating `NSPanel` (`.floating` level, joins all spaces),
  320 pt wide, pinned 16 pt from the top-right of the main screen's visible frame, height fits content.
- Dark rounded card. Header: "Agent Huddle" + count of non-dismissed sessions, collapse button, quit button.
- One row per non-dismissed session: coloured square avatar, title, activity line
  (yellow "needs permission" / "asks a question" when pending), thin progress bar + "done/total"
  when progress exists, jump arrow, dismiss ✕.
- Click a row → expand to show its steps list (✓ / ✗ / in progress).
- Pending permission → row highlighted, shows tool summary in monospace, buttons **Allow**, **Deny**, **In app** (passthrough).
- Pending question → shows each question with its options as selectable rows; **Send** enabled when every
  question has a choice; **In app** = passthrough. Any `multiSelect` question → only show **In app**.
- Jump: vscode → open `vscode://anthropic.claude-code/open?session=<id>`; desktop → activate the Claude app;
  otherwise open `cwd` in Finder.
- Dismiss hides the row until that session's next UserPromptSubmit.
- Every button needs an accessibility label.

### Presence (fade, wake, hotkey) — decided 2026-11-17

The panel must not cover the screen when it is not needed. Logic is the pure `PresenceModel`
(`HuddleCore/Presence.swift`, checked in huddle-check); `Sources/AgentHuddle/Presence.swift` applies it.
- Setting `idleMode` = off | dim | hidden (UserDefaults `idleMode`, default dim). Faded alpha: dim 0.18, hidden 0.
- AWAKE (alpha 1, interactive) when any of: idleMode off; a session has a pending permission or question;
  the user is typing in the panel (key window with a text editor); the pointer has rested inside the panel
  for 0.4 s (stays awake while inside); or within 4 s after the last of these.
- Session status changes, tool activity and new sessions NEVER wake the panel (PreToolUse fires constantly).
  Do not "fix" fading by adding wake-ups for them.
- FADED = fade out 0.5 s, `ignoresMouseEvents = true` (click-through); hover is detected by polling
  `NSEvent.mouseLocation` every 0.1 s (no permission needed). Fade in 0.2 s. Reduce Motion: instant.
- Global hotkey Control+Option+H (Carbon `RegisterEventHotKey`; also the first menu item): faded -> wake;
  awake -> user-hide (`orderOut`); user-hidden -> show awake.
- User-hidden + a pending request: the panel shows awake, and hides again 3 s after nothing is pending.
  A held request blocks a Claude session for up to 540 s, so it must never stay hidden.
- Debug only: `GET /state` has a `presence` object; `POST /debug/presence` `{"pointerInside":bool|null}` or
  `{"action":"hotkey"}`; `HUDDLE_IDLE_MODE` overrides the mode. Debug copies skip the launch read of the Spotify token.

### DJ robot

- Last row of the panel (below all sessions, also when there are none); menu bar toggle "Hide/Show DJ Robot" (UserDefaults `djEnabled`, default shown).
- Bubble line: new on every expand/show and every 25 s while visible, never equal to the previous one; lines and the context picker live in `HuddleCore/DJLines.swift`.
- Spotify: Authorization Code + PKCE (`HuddleCore/PKCE.swift`, `AgentHuddle/Spotify/`). Redirect `http://127.0.0.1:<port>/spotify/callback`, served through `HuddleServer.getHandlers` (generic GET extension point; Host/Origin checks apply). Refresh token in `~/Library/Application Support/AgentHuddle/spotify-refresh-token` (folder 0700, file 0600, atomic write; `HuddleCore/TokenFile.swift`; any program running as the user can read it, accepted 2026-11-25 to end Keychain prompts after rebuilds). On first launch without that file the app moves the token from the old Keychain item once (UserDefaults `spotifyKeychainMigrated`) and never calls `SecItem*` again. Access token in memory, client ID in UserDefaults, no client secret. Scopes `user-modify-playback-state user-read-playback-state`. Endpoints: `GET /v1/search?type=track&limit=5`, `POST /v1/me/player/queue?uri=`.
- Ended session rows are removed 60 s after they ended (`SessionStore.endedRemoveAfter`).
- `HUDDLE_DEBUG=1`: red TEST tag in the header and the panel pins top-left.

## Milestone 0 findings (what is and is not verified)

- The `claude` CLI on this machine is **not logged in** (the user works through the Claude desktop app),
  so workers cannot run nested `claude -p` sessions. Do not try. Verify with `curl` and fixtures instead.
- Verified live: project-scope `http` hooks fire with no trust prompt; config nesting is
  event → `[{"hooks":[{"type":"http","url":...,"timeout":600}]}]` (see `sandbox/.claude/settings.json`);
  a down server is a non-blocking error; user-scope hooks do fire in desktop-app sessions.
- Real captured payloads: `fixtures/UserPromptSubmit.json`, `fixtures/SessionEnd.json`.
  `SessionEnd` has **no** `permission_mode`. Therefore: the decoder must treat every field except
  `hook_event_name` and `session_id` as optional and must ignore unknown fields.
- Not yet verified against a real session: PermissionRequest / AskUserQuestion response shapes
  (taken from the official docs), TaskCreated/TaskCompleted payloads, whether the in-app dialog shows
  while a hook is pending. Synthetic fixtures for these live in `fixtures/synthetic/` and are built
  from the documented field lists. Keep all Claude-facing JSON shapes in ONE file
  (`Sources/HuddleCore/HookResponses.swift`) so a correction is a one-file change.
- `scripts/replay-fixtures.sh` must replay `fixtures/*.json` and `fixtures/synthetic/*.json`,
  skipping held events (PermissionRequest, AskUserQuestion) unless given `--held`.

## Not in v1

Focusing terminal tabs, reading transcript files, settings UI.

## Decided for the studio version (2026-11-15, not built yet)

- Layout (changed 2026-11-15, replaces the three-room panorama and doorway pan): one connected
  warehouse in a single fixed frame. DJ booth and sunken sofa left, three desks right, three beds on
  a mezzanine. States map to slots, not rooms: working = desk, idle or waiting = sofa, usage limit
  = bed. The only camera motion is an optional code-driven crop/zoom toward a zone.
- Robots do not walk across the floor or up the stairs: each slot has `exit` and `enter` clips; a
  robot leaves one slot and arrives at another.
- DJ plain-text requests: deterministic rules first ("queue X", "play X by Y", "pause", "skip",
  "volume N"). Sentences the rules do not recognise may later go to Hermes in one-shot mode
  (`fcc-hermes -z`), which only returns a list of allowed actions; the app executes them with its own
  Spotify login and Hermes never receives the token. Hermes is optional and not part of the first build.
- Before any studio code: preview reels edited only from generated clips that passed the asset tests
  (see docs/CODEX-ASSET-LAB.md, T7), for the user's sign-off.
