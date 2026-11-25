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

## Update 2026-11-17 (Sonnet architect took over)

- State: lobby web milestones are committed (eb3e888); `swift run huddle-check` passes 274. The
  "State" section above is stale.
- User decisions (morning): SCRAPPED are walking robots, real game mechanics (user moves, things
  respond) and endless sharp zoom. The lobby is pan, zoom, click-to-focus, robots animate in place.
- Priority: a fully working compact widget first; lobby is phase two after the plan upgrade.
- Weekly limit is near: no screenshot loops, no parallel workers, one swift build at a time.
- Higgsfield free generation ended; balance 10 credits, a 4 s clip costs 28. Ask before generating.
- Jobs in order: (1) solidify widget, (2) docs/CODEX-WIDGET-PROMPT.md, (3) docs/LOBBY-LITE.md + preview.

## 2026-11-21 widget finish

- DJ plain-text commands work against real Spotify. Verified live (debug endpoint, bubble and log): `pause`, `play`,
  `play gimmick gunna`, `play menace lil yachty`, `queue gimmick gunna`, `skip`, `previous`, `volume 30`, `louder` (+15), `quieter` (-15).
- The 502 on `PUT /me/player/play` is fixed by sending an explicit `device_id` (from `/me/player/devices`) plus one retry on 502-504. No new log failures.
- 313 checks pass. Installed in normal mode (no TEST tag, `/debug/dj` answers 404).
- Also verified later: by ear (user confirmed `play gimmick gunna`), typing and Cmd+V in the real song box, and `mute` (then `volume 30` restores).
- Not verified live: Codex robots (no Codex session was running) and usage-limit detection (covered only by unit checks).
- Uncommitted: everything. Rebuilds change the signature, so macOS asks for Keychain access again.

## 2026-11-25 One main chat (older chats may be deleted)

How chats are run from now on:
- The user keeps ONE main chat for this project. It opens sub-chats (`start_session`) for separate
  purposes, and the user talks to each sub-chat directly.
- Nothing may live only in a chat. A sub-chat writes its result and what it did not verify into a
  file here (this file, `CLAUDE.md`, `Sources/AgentHuddle/LobbyWeb/STATUS.md`, `assets-lab/NOTES.md`)
  before it ends, so it can be deleted afterwards.
- Fewer chats in this folder also helps the widget: the jump arrow opens the exact chat through a
  `claude://claude.ai/epitaxy/local_<id>` link, and falls back to just opening the app when several
  chats share a folder and a chat's record is stale.

Older chats checked on this date (their endings and the repo, not every message): Instagram reel
review (the original architect chat), Build the Agent Huddle lobby, Huddle completion status,
Finish and live-test Agent Huddle DJ commands, and the "btw: would this be of use" side chat. Raw
copies of all of them are in `~/Downloads/agent-huddle-chats-backup-2026-11-25.zip` (local only;
may contain anything that was printed in those chats, so do not share or commit it).

Facts that were only in those chats or the README, recorded here:
- The installed app is `/Applications/AgentHuddle.app`, with Launch at Login on for that copy.
  `dist/AgentHuddle.app` is only build output. To ship: `scripts/make-app.sh`, quit the widget,
  replace the `/Applications` copy with the `dist` one, `open /Applications/AgentHuddle.app`.
- Ports: 47821 is the user's real widget, never a test copy. Lobby test copy 47822. Codex was told
  to use 47850 and never to run `scripts/make-app.sh` or touch `/Applications`.
- Lobby: exact per-milestone state is in `Sources/AgentHuddle/LobbyWeb/STATUS.md`. Milestones 4-6
  were never loaded in a browser; the app window (WKWebView, "Open Lobby" menu item) is not started.
- Never tested live: usage-limit detection (cannot be tested on demand, see the second live-tests
  note below) and Launch at Login across a real restart (pending, same note). ("In app" hand-back,
  `/ui-snapshot` with Codex, jump arrow and Codex robots passed live on 2026-11-25.)
- Codex has three worktrees at `~/.codex/worktrees/{4103,97b6,e32b}/agent-huddle`, all on eb3e888
  with uncommitted edits: 4103 lobby page (`index.html`, `main.js`, `style.css` differ from main),
  97b6 widget files (four differ from main; which side is newer was not checked), e32b
  `assets-lab/NOTES.md`. Deleting Claude chats does not touch them. Do not remove those folders
  without comparing first.
- Main is still uncommitted (12 modified files plus new ones, including `.claude/skills/` and
  `.claude/agents/huddle-spec-reviewer.md`). A commit is the real restore point.

Tests on 2026-11-25, after commit 0e19d14 (313 checks pass):
- Jump arrow: the lookup in `DesktopLink` resolved all 6 live rows from the desktop app's real
  records by exact session id (none needed the folder fallback), and each matched the right chat.
  `open claude://claude.ai/epitaxy/local_<id>` is accepted by macOS. Not done: a real click on the
  arrow in the panel.
- Codex robots: `CodexScanner.read` run over the real `~/.codex/sessions` with `now` set to one
  minute after real files were written: 1 and 2 robots found with the right folder titles, limits
  read as "20% · 5h  10% · week" and "50% · 5h  97% · week", 0.04 s even on a 92 MB file. Not done:
  a session caught while working, and the robots drawn in the panel.
- FOUND and fixed the same day: the scanner only looked in today's and yesterday's date folders,
  but Codex files a chat under the day it STARTED. It now checks the last 30 day folders
  (`maxFolderAgeDays`) and still filters by modification time. Replayed on real files: the chat from
  the 2026-11-11 folder, last written 2026-11-21, now appears (3 robots instead of 2). 316 checks.
  The installed app does not have this fix until the next ship.
- A `HOME=` override does not redirect the app (`homeDirectoryForCurrentUser` ignores it), so a
  test copy always reads the real `~/.codex/sessions`.

Live tests on 2026-11-25, installed app built from 7f3f7f6, with the user:
- Jump arrow: PASSED. The user clicked the arrow on the row "Versaly Outreach Machine" (session
  f31670d6, desktop chat `local_23d93166…` titled "Advisor fable") and the Claude app opened exactly
  that chat. The arrow is drawn on every row (`SessionRow.swift:71`); only the target differs.
- Codex robot: PASSED. The user sent a Codex message; the test copy (default `/ui-snapshot` variant
  plus `HUDDLE_START_CODEX=1`) drew one robot "spotify-uk-rap-handover", status working, under the
  Codex tab, with limits "85% · 5h 23% · week". The user then saw the same row in the real widget.
- `/ui-snapshot` works as written for Claude rows, but two gaps for Codex: (1) Codex robots sit
  behind the Claude/Codex toggle, so the default snapshot shows the Claude tab unless the copy is
  started with `HUDDLE_START_CODEX=1` (debug only); the skill does not say this. (2) `/state` never
  lists Codex sessions (only the panel reads `CodexScanner`), so a Codex chat cannot be checked
  through `/state`. The `live` variant was not needed. Test copy killed; the real app stayed in
  normal mode (`/debug/decide` 404, `/state` 200).

Second live-test round, 2026-11-25 (installed app built from cce6892, tested with the user):
- `/ui-snapshot` with Codex: PASSED. Skill followed as written (default variant, test copy on 47822,
  `HUDDLE_START_CODEX=1`). `/state` `codex` was empty at first; after the user sent a Codex message
  both the real app and the copy listed "spotify-uk-rap-handover" as `working`. The fresh PNG
  (checked by mtime) shows the Codex tab selected with limits "1% · 5h  25% · week" and that robot
  with status working. Test copy killed. Side observation: the copy's DJ row says "Tap me to connect
  Spotify" (a bare binary, not the .app; not investigated).
- "In app" hand-back: PASSED. Started `claude --permission-mode default` in `sandbox/` (hooks from
  `sandbox/.claude/settings.json`), asked it to create a file, the widget showed Allow / Deny / In app,
  the user clicked In app, the card left the widget and Claude Code showed its own permission prompt in
  the terminal. Code path: `SessionStore.passthrough` answers the held hook with empty Data
  (`HookResponses.passthrough`). Not checked: which button the user pressed on the terminal prompt
  afterwards (no `hello.txt` is left in `sandbox/`); the timeout passthrough after 540 s.
- Usage-limit detection: COULD NOT BE TESTED. For Claude sessions it is not built: `LOBBY-SPEC.md:188`
  says "Usage-limit detection is not built: beds stay empty", and a grep of `Sources/` finds no
  detection (the check "director: beds stay empty" covers it). The only limit code reads Codex
  `rate_limits` into the "x% · 5h  y% · week" label (`CodexScanner.swift:107`), already seen live.
  The only debug way to fill a bed is `POST /debug/lobby` (manual slot override, needs the lobby pack),
  which tests drawing, not detection. To test detection it first has to be built (decide what text or
  hook field means "limit hit"), then it needs a real limit hit or a recorded transcript of one.
- Launch at Login: setting read without changing it: `AgentHuddle --login-item status` prints
  "login item: on" (`SMAppService.mainApp`, `main.swift:149`, menu item in `MenuBar.swift`). Across a
  real restart: PENDING. The user chose to restart/log out right after this note was written; the result is
  not known yet. After login check: widget visible, `curl -s -m 3 http://127.0.0.1:47821/state` answers, `/debug/decide` 404,
  `pgrep -x AgentHuddle` shows one process. Then replace this line with passed/failed.
- End state: `/debug/decide` 404, `/state` 200, no test copy running, nothing committed.

Codex gaps fixed, 2026-11-25 (uncommitted on top of fa8bda7, installed in `/Applications`):
- `/ui-snapshot` skill now says to add `HUDDLE_START_CODEX=1` (needs `HUDDLE_DEBUG=1`) in both variants.
- `GET /state` has a top-level `codex` array (same `Session` fields; `[]` when none). The server's
  new `codexProvider` returns the panel's own `CodexScanner.sessions` (set in `runApp` and headless),
  so no second scan. SPEC updated (README does not document the shape). 2 new checks, 325 pass.
- Verified live: after install `/state` listed the Codex chat "spotify-uk-rap-handover" (idle);
  `/debug/decide` 404. Not verified: a Codex chat with status `working` through `/state` (only the
  check covers it); the skill note was not exercised with a fresh snapshot.

Keychain prompt, 2026-11-25: stable signing was tried and does NOT stop it.
- Done: a self-signed certificate "Agent Huddle Local Signing" is in the user's login keychain
  (created with `/usr/bin/openssl`; Homebrew openssl's p12 fails to import), and
  `scripts/make-app.sh` signs with it when present, else ad-hoc. The app's designated requirement
  is now stable: `identifier "dev.agenthuddle.app" and certificate leaf = H"7d97…f508"`.
- Tested: installed a second build with a different cdhash and the same identity. macOS asked for
  the Keychain password again (user confirmed).
- Why: the Spotify item (`dev.agenthuddle.spotify`) has a second gate, the `partition_id` list, and
  for any app without an Apple team id its entries are `cdhash:<hash>`, one per build. Seen with
  `security dump-keychain -a`. A self-signed certificate has no team id, so every new build still
  has to be approved. The application list did accept the stable requirement.
- Real fixes: (a) CHOSEN AND DONE 2026-11-25 (see the note at the end), keep the refresh token in a private file (mode 0600) under
  Application Support instead of the Keychain: no prompts, but any program running as the user
  could read it, and SPEC changes; (b) a paid Apple Developer ID, which gives a team id;
  (c) leave it, the prompt only comes after a rebuild.
- State: clean build of a2e9e08 plus the signing change is installed (cdhash 002d1c28…, already
  approved). `scripts/make-app.sh` change is uncommitted and its comment overstates what it does.

Not this project, though opened in this folder: the chat "Could you move this chat into its own
project..." (sidebar group "gta clipping"). Its plan: a free clipping pipeline on this Mac with
yt-dlp and ffmpeg (installed), whisper.cpp (not installed) only on windows around loudness spikes,
Ollama to pick moments, and a later test of ffmpeg versus Remotion captions on one 30-second clip.
Remotion is free for individuals and companies of up to 3 people. Nothing was installed or built.

Spotify token moved out of the Keychain, 2026-11-25 (option (a) above; uncommitted).
- Done: the refresh token lives in `~/Library/Application Support/AgentHuddle/spotify-refresh-token`
  (folder 0700, file 0600, written via a 0600 temp file + rename). Helper `HuddleCore/TokenFile.swift`
  with `root:`; 7 new checks, `swift run huddle-check` = 323 passed, 0 failed. `SpotifyAuth` reads
  and writes only the file; `keychainUnreadable` became `tokenUnreadable`, `SpotifyError.keychain`
  became `.tokenSave`. On launch without the file it tries the old Keychain item exactly once
  (UserDefaults `spotifyKeychainMigrated`), writes the file, deletes the item. `SecItem*` remains only
  in that migration path. `scripts/make-app.sh` reverted to ad-hoc signing; the certificate "Agent
  Huddle Local Signing" was deleted from the login keychain (user approved).
- Verified with the user: migration ran (file 600, non-zero; `security find-generic-password -s
  dev.agenthuddle.spotify` finds nothing); Spotify connected after restart; a proof build with a
  different cdhash (a8f98f02… → 6061e908…) showed no prompt and Spotify stayed connected. Clean build
  (cdhash a8f98f02…) is installed in normal mode, `/state` answers.
- Not verified: a token refresh that returns a new refresh token (file rewrite in the live app; the
  helper's rewrite is covered by checks); Disconnect deleting the file; the Deny path on the
  migration prompt (flag is set anyway, the old item stays orphaned and the user reconnects);
  the user's first answer to the migration prompt was "run it again", so whether the prompt actually
  appeared on that launch is not confirmed, only that migration succeeded.
