---
name: ui-snapshot
description: Capture the widget panel as a PNG via HUDDLE_DEBUG=1 and SIGUSR1, show it, and leave the user's app in normal mode.
disable-model-invocation: true
argument-hint: "[live]"
---

The panel cannot be screenshotted from outside. In debug mode (`HUDDLE_DEBUG=1`) the app renders
its panel to `$(getconf DARWIN_USER_TEMP_DIR)agent-huddle-snapshot.png` when it receives `SIGUSR1`
(see `Sources/AgentHuddle/DebugSnapshot.swift`). `--headless` has no panel, so it cannot be used here.

Codex robots sit behind the panel's Claude/Codex toggle, so a snapshot shows the Claude tab. To
capture Codex robots, add `HUDDLE_START_CODEX=1` to the start command in either variant below (it
only works together with `HUDDLE_DEBUG=1`; see `Sources/AgentHuddle/HuddleView.swift`).

## Default: a test copy beside the real widget

Leaves the user's running app alone.

1. `swift build` (one swift command at a time).
2. Start the copy in the background on its own port:
   `HUDDLE_PORT=47822 HUDDLE_DEBUG=1 .build/debug/AgentHuddle`
3. `curl -s -m 3 http://127.0.0.1:47822/state` must return JSON.
4. `pkill -USR1 -f '.build/debug/AgentHuddle'`, wait one second.
5. Read `$(getconf DARWIN_USER_TEMP_DIR)agent-huddle-snapshot.png` and show it to the user.
6. Always, even after a failure: `pkill -f '.build/debug/AgentHuddle'`.

The copy receives no hook events (hooks post to 47821), so it may show fewer sessions than the
real widget.

## `live`: the real app, in debug mode

Only when the argument is `live`. This restarts the user's widget.

1. `pkill -x AgentHuddle; sleep 1`
2. Start in the background: `HUDDLE_DEBUG=1 /Applications/AgentHuddle.app/Contents/MacOS/AgentHuddle`
3. `curl -s -m 3 http://127.0.0.1:47821/state` must return JSON.
4. `pkill -USR1 -x AgentHuddle`, wait one second, read the PNG and show it.
5. Always, even after a failure, return to normal mode:
   `pkill -x AgentHuddle; sleep 1; open /Applications/AgentHuddle.app`, then confirm
   `curl -s -m 3 http://127.0.0.1:47821/debug/decide` no longer works (404) and `/state` answers.

Report what the snapshot shows and confirm the app is back in normal mode (no red TEST tag).
