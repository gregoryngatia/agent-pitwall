# Agent Huddle Lobby — build spec

The lobby is a second, large window: one warehouse the user can pan and zoom around like a game
lobby, with robots that animate in place and reflect real state (Claude sessions, Spotify). The
compact widget stays as it is and keeps answering permission prompts.

Read `CLAUDE.md` and `docs/SPEC.md` first; their hard rules apply. This file adds one exception:
the lobby may use **AVFoundation** and **QuartzCore** (Core Animation). Still no third-party
dependencies and no Xcode.

## Rendering decision (2026-11-16, user-approved): the lobby is a web page

The lobby is drawn by HTML, CSS and JavaScript, served by the app's own local server and shown in
a `WKWebView` window inside Agent Huddle. The same page also opens in any browser on this Mac.
Reasons: it can be looked at and clicked while it is built (the native window cannot), revisions
are quick, and a native renderer can replace it later without touching the manifest, the director
or the art. **Where anything below still describes AppKit layers, `AVPlayerLayer`, `LobbyCamera`
in Swift or a `SIGUSR2` snapshot, this section wins.**

What lives where:

- **Swift, HuddleCore** (checked by huddle-check): `LobbyManifest` (decode, validate, normalise)
  and `LobbyDirector` (what each slot shows). No camera maths in Swift.
- **Swift, server routes** (same `HuddleServer`, same Host check):
  - `GET /lobby` → `index.html`; `GET /lobby/<file>` → the page's own JS/CSS (bundled with SwiftPM
    `resources: [.copy("LobbyWeb")]` under `Sources/AgentHuddle/LobbyWeb/`).
  - `GET /lobby/pack/<path>` → files from the lobby pack. **Must support HTTP Range requests
    (206 Partial Content) and send `Content-Length`, `Accept-Ranges: bytes` and the right
    `Content-Type`**: WebKit will not play or loop mp4 without them. Stream from disk in chunks; do
    not load whole files into memory. Reject any path that escapes the pack folder.
  - `GET /lobby/manifest` → the normalised manifest as JSON.
  - `GET /lobby/state` → `{ "slots": { "<slotId>": {"character","state"} | null }, "sessions":
    [...], "music": {"playing": bool}, "overflow": [...] }` from the director. The page polls it
    once a second while visible.
  - `POST /lobby/decide` → same body as `/debug/decide`, but available in normal mode ONLY with the
    header `X-Huddle-Token: <token>`; the token is random per launch and is written into
    `index.html` when it is served. Requests whose `Origin` is exactly this server's own origin
    are allowed on `/lobby/*`; every other `Origin` stays rejected with 403 everywhere.
- **JavaScript** (`LobbyWeb/`, no build step, no frameworks, no CDN): `camera.js` (pure pan/zoom
  functions), `slots.js` (video elements, feather mask, loop crossfade, state switching),
  `overlay.js` (chips, cards, toolbar), `main.js`. A page `GET /lobby/selftest` runs assertions on
  the pure functions and prints PASS/FAIL lines.
- **Swift, app**: `Sources/AgentHuddle/Lobby/LobbyWindowController.swift` only: a resizable window
  with a `WKWebView` pointed at `http://127.0.0.1:<port>/lobby`, opened from the menu bar.

Web specifics:

- World = one absolutely positioned `div` sized to `worldSize`, moved with a single CSS
  `transform: translate() scale()`. Plate = `<img>`. Each slot = a `div` at its `rect` holding two
  stacked muted, `playsinline` `<video>` elements (for the crossfade) with `-webkit-mask-image`
  gradients for the soft edge; `sourceRect` is applied by sizing and offsetting the video inside
  the clipped slot.
- Camera input: wheel and two-finger scroll pan, pinch (`ctrlKey` wheel) and Command+wheel zoom
  about the pointer, drag pans, double-click focuses, Escape and `0` fit, arrows and `+`/`-`.
  Animate focus with `requestAnimationFrame`, 0.35 s ease-in-out. Honour `prefers-reduced-motion`.
- Pause videos whose slot is off-screen and all videos when `document.hidden`.
- Overlay controls are HTML with a glass look (`backdrop-filter`), dark, matching the widget.
  Native Liquid Glass panels over the web view are a later option, not part of this build.

Development and verification (replaces the native snapshot):

- Run a second copy for development so the user's real widget is untouched and no Keychain prompt
  appears: `HUDDLE_PORT=47822 HUDDLE_DEBUG=1 HUDDLE_LOBBY_PACK="$PWD/lobby-dev" .build/debug/AgentHuddle --headless`.
  If `--headless` still touches the Keychain, fix that first (headless must not create Spotify objects).
- Look at your own work in the browser tools: open `http://127.0.0.1:47822/lobby`, take
  screenshots at fit zoom and focused on each slot, read the console for errors, and open
  `/lobby/selftest`. `POST /debug/lobby` (debug only) still sets fake slot states for checking.
- Report clip playback as seen (do the videos actually advance and loop), not as assumed.

Milestones, restated for web: (1) manifest + director in Swift with checks; (2) routes including
Range support, dev pack script, page with plate and camera; (3) slots playing with feather,
crossfade, state switching; (4) live state; (5) overlay with cards and `/lobby/decide`;
(6) close-ups and zoom clips; then the `WKWebView` window and menu item.

## How the picture is made (decided, proven on 2026-11-15/16)

Art is pre-generated, not drawn by code:

- **Plate**: one still image of the empty warehouse. This is the world. World coordinates are the
  plate's pixels, origin top-left.
- **Slots**: fixed rectangles in the world where a character can be (DJ booth, three desks, sofa
  group, a standing spot, three beds). A slot has one character at a time, or is empty.
- **Clips**: short looping videos (4 s, H.264, 24 fps, no audio), one per slot + character + state.
  A clip is drawn inside its slot rectangle with a **soft-edged mask** (feather about 8% of the
  rect's shorter side), so small differences between the clip's room and the plate are invisible.
  A clip may be a full wide frame (use `sourceRect` to say which part of the video is the slot) or
  already cropped to the slot.
- Every state clip of a slot starts and ends on the same **home pose**, so states are switched by
  cutting at the loop point. First and last frames differ slightly; hide it with a 6-frame
  crossfade between the outgoing and incoming player.
- **Close-ups** (optional per slot): a separate fixed camera view of that zone with its own clips,
  and optional generated `zoom-in`/`zoom-out` clips between wide and close-up.

Art arrives over time from Codex (`assets-lab/`, see `docs/CLIP-BATCH-02.md`). The engine must
never hard-code art: everything comes from the manifest below, and missing clips fall back
(state clip → `idle` clip → home still → nothing drawn).

## Manifest (`lobby.json`, decoded by HuddleCore)

```json
{
  "version": 1,
  "plate": "plate.png",
  "worldSize": [2688, 1520],
  "slots": [
    { "id": "booth", "kind": "booth", "rect": [84, 336, 693, 630], "feather": 0.08 },
    { "id": "desk-1", "kind": "desk", "rect": [1638, 630, 882, 798] }
  ],
  "clips": [
    { "slot": "booth", "character": "dj", "state": "nod", "file": "clips/dj_nod.mp4",
      "sourceRect": [40, 160, 330, 300], "loop": true },
    { "slot": "desk-1", "character": "claude", "state": "wave", "file": "clips/claude_wave.mp4",
      "sourceRect": [780, 300, 420, 380], "loop": false, "then": "typing" }
  ],
  "closeups": [
    { "slot": "desk-1", "character": "claude", "state": "typing", "file": "close/claude_typing.mp4" }
  ]
}
```

`rect` is in world pixels; `sourceRect` in the video's own pixels (omit when the file is already
the slot crop). `loop: false` plays once, then switches to `then` (default `idle`).
The folder holding `lobby.json` is the **lobby pack**. Load it from, in order: env
`HUDDLE_LOBBY_PACK`, `~/Library/Application Support/AgentHuddle/lobby/`, then the app bundle's
`Resources/lobby/`. A missing or invalid pack shows a plain message in the window, never a crash.

A development pack lives in `lobby-dev/` (git-ignored). `scripts/make-lobby-dev-pack.sh` builds it
from the probe clips already in `assets-lab/T4-clips/candidates/` (`T4_dj_nod_v01.mp4`,
`T4_dj_idle_v01.mp4`, `T4_claude-desk_typing_v01.mp4`, `T4_claude-desk_wave_v01.mp4`,
`T4_claude-desk_doze_v01.mp4`), using a first frame of one wide clip as the plate if no better
plate exists. Wide clips are 1280x720; slot rectangles measured on them: booth about
`[40,160,330,300]`, Claude's desk `[780,300,420,380]`. Scale to world size in the script.

## Code layout

```
Sources/HuddleCore/Lobby/     pure logic, testable by huddle-check
  LobbyManifest.swift         decoding + validation (unknown fields ignored, bad entries skipped)
  LobbyDirector.swift         sessions + music state -> which character/state each slot shows
  LobbyCamera.swift           pan/zoom math: clamp to world, zoom about a point, fit, focus(rect)
Sources/AgentHuddle/Lobby/    AppKit + AVFoundation, same executable as the widget
  LobbyWindowController.swift resizable window (default 1100x700, min 720x460), opened from the menu bar
  LobbyWorldView.swift        layer-backed NSView: plate layer + one SlotLayer per slot
  SlotLayer.swift             AVPlayerLayer(s) + feather mask + loop crossfade + state switching
  LobbyOverlay.swift          SwiftUI controls drawn over the world (chips, cards, toolbar)
  LobbySnapshot.swift         debug PNG of the lobby window (see Verification)
```

The lobby runs inside the existing `AgentHuddle` process so it shares the live `SessionStore` and
the Spotify objects. No new executable target.

## Behaviour

### Camera (the "game lobby" feel; do this properly)
- Scroll or two-finger drag pans. Pinch, or scroll with Command held, zooms about the pointer.
  Double-click a slot focuses it (animated, 0.35 s ease-in-out); double-click empty floor or press
  Escape returns to fit-all. Arrow keys pan; `+`/`-` zoom; `0` fits.
- Zoom range: from "whole world fits the window" up to 4x plate pixels. Never show outside the
  world: clamp, and letterbox with the window background only when the window's aspect differs.
- All camera maths lives in `LobbyCamera` (pure, checked). The view applies one transform to the
  world layer; slots and plate move together.
- Use a `CATiledLayer` or equivalent for the plate if it is larger than 4096 px on a side.

### Slots
- A slot plays one clip. Switching state waits for the current loop to end, then crossfades.
  One-shot states (`wave`, `point`, `hype`, `exit`, `enter`) play once and return.
- Only slots intersecting the visible area play; others pause on their home frame. Pause
  everything when the window is hidden or minimised. Honour Reduce Motion: show home stills only.
- Never more than 8 players running at once; prefer the slots nearest the view centre.

### Director (pure logic in HuddleCore)
Input: the non-dismissed sessions from `SessionStore`, and music state (`playing: Bool`).
Output: for each slot, `(character, state)` or empty.

| Real state | Shown as |
|---|---|
| Session working | a chat robot at a desk, `typing` |
| Session needs permission or asks a question | same desk, `wave` repeating every loop |
| Session idle for under 10 minutes | same desk, `idle` |
| Session idle for 10 minutes or more | same desk, `doze` |
| Session ended | robot leaves (`exit`), desk empties |
| Music playing | DJ `nod`, sofa group `bob` |
| Music not playing | DJ `idle`, sofa group `idle` |
| A song was just queued | DJ `point` or `hype` once |

Desk assignment is stable: a session keeps its desk for its lifetime; desks fill in manifest order;
sessions beyond the number of desks are listed in an overflow chip, never dropped silently.
Character for a session: `claude` (Codex sessions are not wired yet). Usage-limit detection is not
built: beds stay empty unless the manifest dev pack is exercised by a debug toggle.

### Overlay (real controls, never baked into art)
- A small chip floats above each occupied desk: session title and status. Clicking it focuses the
  slot. A pending permission or question shows the existing `PermissionCard` / `QuestionCard`
  beside the robot, with the same Allow / Deny / In app behaviour and the same 500 ms guard.
- Top-left: fit button and zoom level. Top-right: a compact session list (same data as the widget).
- Materials: try SwiftUI Liquid Glass (`glassEffect`, `GlassEffectContainer`). If it does not
  compile with Command Line Tools, use `NSVisualEffectView` materials. Either way respect Reduce
  Transparency. Decide by building a 10-line probe first and report which path was taken.

## Milestones (build in this order; each ends green and committed only when the user asks)

1. **Manifest + camera + director logic** in HuddleCore with huddle-check cases (decoding a good
   and a broken manifest; clamp, zoom-about-point, fit, focus; director table above including
   stable desk assignment and overflow).
2. **Window + world**: menu bar item "Open Lobby", plate drawn, pan/zoom/focus working, dev pack
   script. Verified by snapshot.
3. **Slots playing**: feathered clips in place, loop crossfade, state switching, visibility pausing.
   A debug menu cycles each slot's states so every clip can be seen without real sessions.
4. **Live wiring**: director driven by the real `SessionStore`; Spotify playing state from
   `GET /v1/me/player` (poll every 5 s only while the lobby is visible; scope already granted).
5. **Overlay**: chips, permission and question cards, toolbar, glass.
6. **Close-ups**: when focused on a slot that has close-up clips, crossfade to the close-up; use the
   generated zoom clips if the pack provides them.

## Verification (no screen access is available to the builder)

- `swift build`, `swift run huddle-check` (must stay `N passed, 0 failed`, N grows).
- `HUDDLE_DEBUG=1` plus signal `SIGUSR2` writes `$(getconf DARWIN_USER_TEMP_DIR)agent-huddle-lobby.png`
  (the lobby window's contents, including video frames: render via the layer tree; if AVPlayerLayer
  content does not capture, grab the current frame with `AVPlayerItemVideoOutput` and composite).
- `POST /debug/lobby` (debug only) with `{"camera":{"focus":"desk-1"}}` or `{"slot":"booth","state":"hype"}`
  drives the lobby so each milestone can be checked from a script and a snapshot.
- Report measured CPU and memory with all dev-pack slots playing (`ps -o %cpu,rss -p <pid>`).

## Not in this build

SCRAPPED by the user on 2026-11-17: robots that walk around, real game mechanics where the user
moves and things respond, and endless sharp zoom. The lobby stays a pan, zoom and click-to-focus
scene with robots animating in place.

Also not in this build: 3D, Codex session wiring, usage-limit detection, DJ plain-text
commands (rules-first, specified separately), sound.
