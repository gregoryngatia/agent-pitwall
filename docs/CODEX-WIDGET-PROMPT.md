# Prompt for a new Codex chat: add a Codex tab to the Agent Huddle widget

Paste everything below the line into a new Codex chat opened in the Agent Huddle project.

---

You are adding a **Codex tab** to the working Agent Huddle widget (the compact floating panel), not the lobby.
This is the one task where `AGENTS.md` lets you edit `Sources/`, `scripts/` and `README.md`: the user is asking for it
in this chat. `assets-lab/` and the lobby (`Sources/AgentHuddle/LobbyWeb/`, `Sources/HuddleCore/Lobby/`) stay untouched.

## Read first
`CLAUDE.md`, `docs/SPEC.md`, then `Sources/HuddleCore/SessionStore.swift` (the `Session` model, statuses, `seed`, `markEnded`),
`Sources/HuddleCore/LiveSessionScanner.swift` (the read-only pattern to copy: timer, `scanOnce`, writes into the store),
`Sources/AgentHuddle/HuddleView.swift` and `SessionRow.swift` (the panel), `Sources/AgentHuddle/main.swift` (where the scanner starts),
`Sources/HuddleCore/HuddleServer.swift` (`/state` JSON, optional).

## Goal
The panel gets a Claude / Codex switch. The Claude tab is exactly today's behaviour. The Codex tab lists running Codex threads
as rows (same look as Claude rows), plus a small readout of the Codex rate limit.

## Hard limit: Codex cannot be answered from here
Codex has no hooks. This is **read-only monitoring**. Do NOT add Allow/Deny/answer buttons, "In app" hand-back or any
control for Codex rows, and never fake one. Codex rows show status only. Say this plainly in the UI (for example a muted
"watching only" caption) and in the README.

## Data source (verified on this machine on 2026-11-17, read-only)
Codex writes every chat as one JSON object per line to
`~/.codex/sessions/YYYY/MM/DD/rollout-<local-time>-<thread-id>.jsonl` (date folder = local date; timestamps inside are UTC, ISO-8601 with `Z`).
Every line has `timestamp`, `type` (top level: `session_meta`, `event_msg`, `response_item`, `turn_context`, others) and `payload` (with its own `payload.type`).
Types seen: `payload.type` = `task_started`, `task_complete`, `turn_aborted`, `token_count`, `thread_settings_applied`, `message`
(role user/assistant, `content[].text`), `function_call`, `reasoning`, `item_completed`; and top-level `turn_context` (carries `cwd`, `model`).
- `session_meta.payload`: `id` (thread id), `cwd`, `originator`, and `source`. **Sub-agent threads** have `source.subagent.thread_spawn` with
  `parent_thread_id`: do not show those as their own rows (skip them).
- `token_count.payload.rate_limits.primary` and `.secondary`: `used_percent`, `window_minutes` (300 = 5 h, 10080 = weekly), `resets_at` (unix seconds).
  Show the latest values: e.g. "Codex 10% · 5h, 56% · week". Take them from the newest `token_count` seen; they may be absent on some lines.
- Working = the newest `task_started` has no later `task_complete` or `turn_aborted`. Idle = last was `task_complete`/`turn_aborted`.
  Ended = no write to the file for N minutes (default 20; make it a named constant). Codex has no explicit end event.
- Title = last path component of the thread's `cwd` (from `turn_context` or `session_meta`), same rule as Claude rows.
- **Size traps**: some single lines exceed 600 KB (embedded images) and files reach 100+ MB. Never read a whole file. Only look at
  files modified in the last N minutes (use the file's modification date; scan today's and yesterday's date folders). For each, read the
  head (first ~64 KB for `session_meta`) and the **tail** (last ~512 KB), split on newlines, drop the first partial line, and **skip any line over 600 KB**
  without parsing it. If a state event is not in the tail, treat the thread as idle. Do the file work off the main thread; publish results on it.
- Never write to, move or lock anything under `~/.codex` (read-only open). Never touch `~/.claude`.

## Design
1. `Sources/HuddleCore/CodexLogParser.swift`: pure functions, no UI: parse one line (`Data`) into a small enum/struct of what matters
   (started, completed, aborted, token limits, cwd, thread id, is-subagent); fold a list of lines into a `CodexThreadState`
   (status, cwd, limits, lastWrite). Oversized or malformed lines return nil, never crash.
2. `Sources/HuddleCore/CodexScanner.swift`: like `LiveSessionScanner` (5 s timer) but reads the files above and **publishes into its own
   observable list of Codex rows (reusing the `Session` model), separate from the Claude `SessionStore`** so Claude behaviour and
   the `/state` JSON for Claude stay unchanged. Add Codex rows to `/state` under a new key only if cheap.
3. Panel: a two-segment Claude/Codex switch at the top of `HuddleView.swift` (state in an `ObservableObject`, **not** `@State`: it does not compile here).
   The Codex tab reuses `SessionRow` without permission UI. Show the rate-limit readout small, in the panel footer or the tab header.
   Empty state: "No Codex chats running". Keep the glass/fade/hotkey behaviour intact.
4. Wire the scanner in `main.swift` next to the existing one (both normal and `--headless` paths as today).
5. A small badge or count on the Codex tab label when a thread is working is welcome but optional.

## Files you may touch
`Sources/HuddleCore/CodexLogParser.swift` (new), `Sources/HuddleCore/CodexScanner.swift` (new), `Sources/AgentHuddle/HuddleView.swift`,
`Sources/AgentHuddle/SessionRow.swift`, `Sources/AgentHuddle/main.swift`, the check target's source for new checks (find it under `Sources/`),
`README.md` (one short section). Nothing else.

## Rules
- `swift build` and `swift run huddle-check` must stay green: currently 274 checks pass, 0 fail; the final line must read
  `N passed, 0 failed` with N larger. Add checks for the parser using **small synthetic JSONL strings you write** (started→working,
  completed→idle, aborted→idle, subagent skipped, oversized line skipped, malformed line skipped, rate-limit values, cwd→title, tail
  cut that starts mid-line). Do not copy real Codex logs into the repo.
- No third-party dependencies, no Xcode, no `.xcodeproj`, no asset catalogs. Never edit `~/.claude` or `~/.codex`.
- **One swift command at a time** (SwiftPM lock).
- Do NOT run `scripts/make-app.sh`, restart, or open the user's running app, and never start anything on port 47821.
  A rebuilt app re-triggers the Keychain prompt, so tell the user first and let them choose the moment. For your own look at the result use the
  debug copy: `HUDDLE_PORT=47822 HUDDLE_DEBUG=1 .build/debug/AgentHuddle --headless`, and `curl http://127.0.0.1:47822/state`.
  To see the panel, run with `HUDDLE_DEBUG=1`, send `SIGUSR1`, read `$(getconf DARWIN_USER_TEMP_DIR)agent-huddle-snapshot.png`; return to normal mode after.
- **Commit nothing.**
- **Look at the result before you say it works**: run the debug copy against the real `~/.codex/sessions` and confirm this very chat appears as working
  while you run and idle when it finishes. State what you did not verify.

## Report
List files changed, final `huddle-check` line, what you saw in the snapshot, and what is unverified (for example behaviour with the installed app).
The architect (Claude) reviews your result afterwards.
