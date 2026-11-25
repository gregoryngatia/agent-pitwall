# Agent Huddle

Floating macOS widget that lists running Claude Code sessions and answers their permission prompts.
The contract is `docs/SPEC.md`; read it before changing code. If it is wrong, say so; do not diverge silently.

**Taking over as architect? Read `docs/HANDOVER.md` first**: current state, how to judge work on
this project, what to do next, and the working recipes.

## Roles

- If the main session runs on Fable or Opus, it is architect and orchestrator: it writes specs and
  docs and checks results, and code changes go to the `huddle-swift-worker` agent (Sonnet).
- If the main session runs on Sonnet (the "build session"), it writes the code itself, following
  `docs/LOBBY-SPEC.md` milestone by milestone, and consults the advisor on design choices the spec
  does not settle. It does not change the specs' decisions on its own; it reports conflicts.
- The lobby (second window, pan/zoom warehouse with animated robots) is specified in
  `docs/LOBBY-SPEC.md`. It may use AVFoundation and QuartzCore.
- Codex chats own `assets-lab/` (art only, rules in `AGENTS.md`). Do not edit files there except
  `00-approved/CAST.md` and notes the user asks for.
- Do not report back to the user while work they asked for is still owed.
- One main chat runs this project and opens sub-chats for separate purposes. Nothing may live only
  in a chat: before a chat ends, its result and what it did not verify go into `docs/HANDOVER.md`
  (or the file that owns the topic), so any chat but the main one can be deleted.

## Build and check (Command Line Tools only, NO Xcode)

- `swift build` — never run two swift commands at once (SwiftPM lock).
- `swift run huddle-check` — must end `N passed, 0 failed` (167 or more). There is no XCTest.
- `scripts/make-app.sh` — builds `dist/AgentHuddle.app`. The user's installed copy (Launch at Login
  points at it) is `/Applications/AgentHuddle.app`. Install and restart with
  `pkill -x AgentHuddle; sleep 1; rm -rf /Applications/AgentHuddle.app && cp -R dist/AgentHuddle.app /Applications/ && open /Applications/AgentHuddle.app`,
  then `curl -s http://127.0.0.1:47821/state`.
- The Spotify refresh token is a private file, not a Keychain item, so a rebuild does not trigger a Keychain prompt.

## Hard rules

- No third-party dependencies. No `xcodebuild`, `.xcodeproj`, storyboards or asset catalogs.
- `@State` does not compile here (macro plugin missing): view state lives in an `ObservableObject`.
- Never add hooks to this repo's root `.claude/` or to `~/.claude/settings.json`; never edit `~/.claude/`.
  Hook config for development lives in `sandbox/.claude/settings.json`; the shipped hooks are `plugin/`.
- All Claude-facing JSON shapes stay in `Sources/HuddleCore/HookResponses.swift`.
- Never log tokens, login codes or Authorization headers. Spotify failures go to `~/Library/Logs/AgentHuddle.log`.
- Commit only when the user asks.

## Seeing the UI

The panel cannot be screenshotted from outside. Run the binary with `HUDDLE_DEBUG=1`, send it
`SIGUSR1`, and read `$(getconf DARWIN_USER_TEMP_DIR)agent-huddle-snapshot.png`. Debug mode shows a red
TEST tag and enables `/debug/decide`; always return the app to normal mode afterwards.

## Machine quirk

A hook rejects the first Bash call and the first Write/Edit of each new file, asking for "facts".
State the facts it lists in plain text, then retry the same call.
