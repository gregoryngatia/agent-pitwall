# Handover — how this project is run, and where it stands (written 2026-11-16 14:10 EAT)

For the model that takes over as architect (Opus or Sonnet). Read this, then `CLAUDE.md`,
`docs/LOBBY-SPEC.md`, `docs/CLIP-BATCH-02.md`, `assets-lab/00-approved/CAST.md`.

## The user

- Wants a "lobby": a warehouse he can pan and zoom like a game, with his robot cast animating and
  reflecting real Claude sessions and Spotify. "Do not half-ass this."
- Standing rules: do not report back while work is owed; plain language, no jargon; one decision
  per question with a recommendation; never spend Higgsfield credits; commit only when asked.
- He decides taste (characters, rooms). Do not redesign art; record his decisions in files.
- He is often away. Keep work moving without him and write state to files, not to chat.

## How to think on this project (the part that is not in the specs)

1. **Look, do not trust reports.** Codex and build sessions both describe results they have not
   really checked, and both err strict or loose. Open the file. For clips: contact sheet + numbers.
2. **Judge against what the app needs, not against the rule as written.** Codex failed every clip
   on "pixel-identical room". The app pastes soft-edged crops, so that rule was pointless; a
   10-line ffmpeg composite proved it. When a rule blocks progress, test whether it matters.
3. **Find the cheapest experiment that settles the question** before building around a guess
   (true-crop clip, zoom clip, composite proof each took one generation).
4. **Deadlines order the work.** Free generation ended 2026-11-16 15:01; anything that needs
   generation later costs credits and needs the user's yes.
5. **Write the spec, then delegate.** Briefs name files, what done looks like, how to verify, and
   what not to touch. Vague briefs produced native code when web was wanted.
6. **Queued messages do not interrupt.** A message to a busy session waits for its turn to end.
   To change course now: `stop_session`, then send.
7. **Say what was not verified.** Every report ends with what was not checked.
8. **Keep chats short.** Codex chats degrade past ~150k tokens (minutes per step). One chat per
   batch; state lives in `assets-lab/NOTES.md` and `REPORT.md`.

## State

Working and committed: the compact widget (sessions, permission/question cards, Spotify search and
queue), plugin installed for all sessions, 167 checks at last commit.

Built, verified in the browser, NOT committed: lobby web milestones 1-3 (`Sources/HuddleCore/Lobby/`,
`Sources/AgentHuddle/LobbyWeb/`, routes in `HuddleServer.swift`, `scripts/make-lobby-dev-pack.sh`);
checks at 226. Page: plate, DJ clip looping, pan/zoom/focus, `/lobby/selftest` 25 passed.

In progress: build session "Build the Agent Huddle lobby"
(`local_8b99c121-8e2c-4e4c-8b93-c7bbf2f15bb6`, Sonnet 5.5) on milestones 4-6 and the WKWebView
window. Codex chat "Continue clip batch 02" on last-hour priorities (true-crop clips for DJ,
Claude, Codex desk; one sofa clip).

Art verdicts so far (architect's, overriding Codex's stricter notes):
- PASS: true-crop Claude typing (world rect x=1552 y=780 w=896 h=504 in 2688x1520), booth zoom-in
  and zoom-out, desk zoom-out, close-ups (DJ idle/nod/point/hype, Claude typing/wave/doze), wide
  Claude typing/wave/doze, Codex wave, Claude bed sleep (tiny).
- REDO: Claude desk zoom-in (ends on an extreme face close-up), Codex wide typing (monitors turn
  white), exit/enter (Claude grows while walking), DJ wide clips (sleeve emblem).
- MISSING: sofa group, Stylish wide, beds for others, upscaled plate, 1080p check, 3D probe,
  final empty plate at high resolution, Codex/Cheeky/Laid-back/Curious close-ups.

## What to do next, in order

1. When Codex stops: review every new clip (recipe below), write verdicts into
   `assets-lab/REPORT.md` under an "Architect review" heading, and list what is still missing.
   Anything still missing now costs credits: put the list and the cost question to the user.
2. When the build session reports milestones 4-6: verify in the browser pane, especially
   `/lobby/decide` security (wrong token rejected, foreign Origin rejected) and that close-ups
   return cleanly. Then have it build a real lobby pack from passed clips only.
3. With the user present: `scripts/make-app.sh`, restart the app (Keychain prompt, tell him to
   click Always Allow), open the lobby from the menu bar, commit when he says so.
4. Then: stable code signing (ends the repeated Keychain prompt), live tests of "In app" hand-back
   and the jump arrow, DJ plain-text commands (rules first; Hermes via `fcc-hermes -z` only as a
   later fallback that never sees the Spotify token), usage-limit detection for the beds, Codex
   sessions as robots, optional native Liquid Glass panels over the web view.

Open decisions for the user: final names for the cast; Claude and Codex eye colours; whether close-up
view is automatic on focus or a separate click; what to pay for after the free window.

## Recipes

Check Codex (it logs everything):
`ls -t ~/.codex/sessions/2026/11/*/*.jsonl | head -1`, then read `payload.type == "message"` rows
with role assistant/user and `task_complete` / `turn_aborted` events; skip lines over 600 KB.
`token_count.info.last_token_usage.input_tokens` over ~150k means start a new chat.

Review a clip: first/quarter/half/three-quarter/last frames as one row, plus loop match:
`ffmpeg -i c.mp4 -vf "select='eq(n,0)+eq(n,24)+eq(n,48)+eq(n,72)+eq(n,96)',scale=384:-1,tile=5x1" -frames:v 1 row.png`
`ffmpeg -i c.mp4 -filter_complex "[0]select=eq(n\,0)[a];[0]select=eq(n\,96)[b];[a][b]ssim" -f null -`
Loops score 0.96-0.99 first-vs-last (neighbouring frames 0.996); zoom clips are not loops.
Reject only for: wrong outfit/colour, camera moving in a loop clip, objects changing, size change.

Drive Codex (ChatGPT.app, bundle `com.openai.codex`): `app_menu` File > New Chat keeps the Agent
Huddle project. Typing must be real keystrokes: request full control, make sure ChatGPT is
frontmost, `type`, then Return. Background `app_type` sets text the composer ignores. A system
"Dictation" overlay blocks mouse clicks under full control; use menus and keys, and `app_click`
by element index for buttons. Keep prompts to one line pointing at a batch file in `docs/`.

Lobby test copy (does not touch the user's widget or Keychain):
`HUDDLE_PORT=47822 HUDDLE_DEBUG=1 HUDDLE_LOBBY_PACK="$PWD/lobby-dev" .build/debug/AgentHuddle --headless`
then open `http://127.0.0.1:47822/lobby` in the browser pane; check `video.currentTime` advances;
`POST /debug/lobby {"slot":"desk-1","state":"typing"}` to fake a state; `/lobby/selftest`.

Sessions: `list_events` shows little; check `git status` and the files instead. `SendMessage` to
the `local_...` id; `stop_session` first if it must act now.

This machine: a hook rejects the first Bash call and the first Write/Edit of each new file until
the listed facts are stated in plain text; state them and retry. Higgsfield in Claude is read-only
(balance, models, finished generations); only Codex can generate.

Recurring check (session-only cron, must be re-created in a new session): every 30 minutes, check
Codex and the build session as in "What to do next", report only when something is verified,
blocked or needs a decision.
