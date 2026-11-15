# Agent Huddle

Agent Huddle is a floating macOS widget that lists every running Claude Code session, shows what each one is doing, and lets you approve permission prompts and answer agent questions without switching windows. It receives events from Claude Code's HTTP hooks on a local server and holds permission and question requests open until you decide.

## Requirements

- macOS 14 or later.
- A Swift toolchain. Command Line Tools is enough; Xcode is not required.

## Run it

```bash
scripts/run.sh
```

This runs `swift run AgentHuddle`. You can also build and run it directly:

```bash
swift build && .build/debug/AgentHuddle
```

The server listens on `127.0.0.1:47821`. Set `HUDDLE_PORT` to use another port. Pass `--headless` to run the server without a window:

```bash
.build/debug/AgentHuddle --headless
```

`scripts/make-app.sh` builds `dist/AgentHuddle.app`, which you can launch with `open dist/AgentHuddle.app` or drag to Applications.

## Menu bar, sound, launch at login

- A robot icon in the menu bar shows a count when sessions are waiting on you. Its menu has Show/Hide Agent Huddle, Sound, Launch at Login and Quit.
- Sound: a short system sound plays when a session starts waiting for a permission or answer. Toggle it with the speaker button in the panel header or the menu item; the choice is remembered.
- Launch at Login is off by default and is never enabled automatically. Run the .app from a permanent place such as /Applications before turning it on, because the login item points at the app's location. It is disabled when running the plain `swift run` binary.
- Each session has a small robot avatar. Its face shows the status (working, needs permission, asking, idle, ended), its eyes follow the pointer, and clicking it expands the row. Animation pauses when the panel is collapsed or hidden and respects Reduce Motion.

## Spotify DJ robot

A robot row at the bottom of the panel shows a changing one-line message (new on every expand and every ~25 s) and can add songs to your Spotify queue. It needs Spotify Premium and a Spotify app (free to create). Tap the robot or its bubble to open the setup card.

Setup:

1. Create an app at https://developer.spotify.com/dashboard.
2. Add this exact Redirect URI (the card has a Copy button): `http://127.0.0.1:47821/spotify/callback` (the port is `HUDDLE_PORT`, default 47821; Spotify requires `127.0.0.1`, not `localhost`).
3. Tick "Web API", save, copy the Client ID, paste it into the card and press Connect Spotify. Approve in the browser tab that opens.

Then tap the robot, type a song or artist, press Return, and click a result to queue it. If Spotify says there is no active device, open Spotify and press play once. The robot's menu bar toggle is "Hide DJ Robot" / "Show DJ Robot".

What is stored where:

- Refresh token: macOS Keychain only (generic password, service `dev.agenthuddle.spotify`).
- Access token: memory only, never written to disk.
- Client ID: UserDefaults (it is not a secret). There is no client secret anywhere (PKCE).
- Tokens and the login code are never logged.

Disconnect: "Disconnect" in the expanded card deletes the Keychain item. You can also revoke the app at https://www.spotify.com/account/apps.

## Try it without Claude

Start the app, then in another terminal replay the captured and synthetic payloads:

```bash
scripts/replay-fixtures.sh
```

Held events (PermissionRequest and AskUserQuestion) are skipped by default. Run `scripts/replay-fixtures.sh --held` to send them in the background so a permission prompt and a question appear in the widget. Answer them in the widget to see the responses resolve.

## Connect your Claude Code sessions

Choose one of two options.

**(a) One project only.** Copy the `hooks` block from `sandbox/.claude/settings.json` into that project's `.claude/settings.json`.

**(b) Every session.** Run:

```bash
claude plugin marketplace add /Users/user/PROJECTS/agent-huddle
claude plugin install agent-huddle@agent-huddle-local
```

Restart any Claude Code sessions that were already running.

If the widget is not running, the hooks fail open: Claude Code behaves as normal and shows its own prompts. To remove the plugin:

```bash
claude plugin uninstall agent-huddle@agent-huddle-local
```

## How it works

- Claude Code HTTP hooks POST each event as JSON to `http://127.0.0.1:47821/hook`.
- PermissionRequest and AskUserQuestion requests are held open until you click a button in the widget.
- "In app" returns the request to Claude Code, which shows its own dialog.
- A request you have not answered is handed back automatically after 9 minutes (540 s).
- The full protocol is in [docs/SPEC.md](docs/SPEC.md).

## Security

- The server binds to `127.0.0.1` only.
- Any request carrying an `Origin` header is rejected with 403, so web pages cannot reach it.
- `GET /spotify/callback` accepts a login code only while a login you started is in flight, with a matching one-time `state`; its page never echoes the query.
- With `HUDDLE_DEBUG=1` the panel shows a red TEST tag and sits at the top-left, so a test copy cannot be mistaken for the real one.
- The `/debug/decide` endpoint exists only when `HUDDLE_DEBUG=1`. Do not enable it in normal use: it lets any local process approve permissions.

## Known limits

- Jump to session focuses the exact session only for VS Code. For the Claude desktop app it brings the app forward. For terminal sessions it opens the session's folder.
- The step counter appears when a session tracks its plan with a task list tool.
- Permission approval and question answering were verified against a live Claude desktop session on 2026-11-15 (allow, deny and single-select answer paths); the 'In app' hand-back, the jump arrow, VS Code and terminal sessions have not been tested live.
- Launch at login uses `SMAppService`, so it works only from the .app bundle and the login item points at the app's current location; enable it from a copy kept somewhere permanent such as /Applications.
