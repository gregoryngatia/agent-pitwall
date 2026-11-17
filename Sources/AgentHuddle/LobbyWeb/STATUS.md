# Lobby build status (written when the session was stopped)

Build: `swift build` ok. `swift run huddle-check`: 235 passed, 0 failed. Nothing committed.
A debug copy runs on port 47822 (headless, pack = lobby-dev, bundled page).

## Finished and verified
- Web milestones 1-3 (seen in the browser earlier): plate, camera, slots playing with feather, loop crossfade, state switching, selftest 25 PASS.
- Server (HuddleServer.swift, LobbyFiles.swift): /lobby, /lobby/<file>, /lobby/manifest, /lobby/state, /lobby/pack/<path> with Range, traversal and Origin rules; checked in huddle-check.
- M4 Swift side (built; only the state JSON is checked): `musicPlaying`, `noteSongQueued`, `onLobbyPoll` in HuddleServer; `SpotifyAPI.isPlaying()` + `.huddleSongQueued` notification; `LobbyMusicPoller` in main.swift (polls every 5 s only while /lobby/state is being polled, never in --headless). NOT run against real Spotify.
- M5 server side, checked: per-launch `lobbyToken` injected into index.html (`__HUDDLE_TOKEN__`), POST /lobby/decide (token required, own Origin allowed, foreign Origin 403), `pending` in /lobby/state sessions. 9 huddle-check cases cover token/origin/decide/state.
- Dev pack script updated: true-crop preferred (desk-1 rect = [1552,780,896,504] from LOG.md), wide clips remapped by sourceRect, close-ups in `close/`, zoom clips (Claude zoom-in skipped). World is now 2688x1520.

## Written but NOT yet looked at in a browser (JS passes `node --check` only)
- `overlay.js` (chips, session list, overflow chip, permission/question cards, 500 ms guard, POST /lobby/decide).
- `closeup.js` (zoom-in/out clips, close-up crossfade, follows state at loop boundary).
- `main.js` edits: overlay + closeup wiring, `focusSlot/arrive/unfocus`, camera animation moved from rAF to a 16 ms timer, `hidden` slot paused under a close-up.
- `index.html` (token meta, overlay div, new script tags) and `style.css` additions (glass, chips, cards, #closeup).
Possible weak spots: closeup.js `swapTo` cancels an in-flight swap timer; `focusSlot` sets `pendingFocus` after `setCamera` (the non-animated path calls arrive() before it is set, then again after: check for a double enter); desk card and chip positions are untested.

## Next concrete steps
1. Reload http://127.0.0.1:47822/lobby, read the console, fix JS errors. Confirm earlier behaviour still works (plate, clips advancing, dblclick focus).
2. M4: with real sessions open check /lobby/state has them, chips appear on desk-1, extra sessions show "+N more". Spotify needs the real app (Keychain): do it with the user present.
3. M5: make a held permission (POST /hook with a PermissionRequest, see scripts/replay-fixtures.sh), see the card beside desk-1, Allow disabled for 500 ms, Allow/Deny/In app work via /lobby/decide.
4. M6: dblclick desk-1 or the booth: zoom-in clip (booth only), close-up clip for the current state, leaving focus reverses (zoom-out for booth and Claude).
5. App window: `Sources/AgentHuddle/Lobby/LobbyWindowController.swift` with a WKWebView on http://127.0.0.1:<port>/lobby (default 1100x700, min 720x460), "Open Lobby" item in MenuBar.swift, wired in main.swift. Do not rebuild or restart dist/AgentHuddle.app (Keychain prompt; do it with the user). `scripts/make-app.sh` now copies the SwiftPM resource bundle into Contents/Resources: untested.
