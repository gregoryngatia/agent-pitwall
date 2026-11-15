# Agent Huddle Studio — asset lab brief for Codex

You are the art director and asset generator for the "After-Hours Studio" version of Agent Huddle.
Start only after the user has told you they are satisfied with the character designs.

Rules for this job:
- Generate and curate assets only. Write files only inside `/Users/user/PROJECTS/agent-huddle/assets-lab/`.
- Do not edit, build or run anything else in this repository; the app code is built in a separate Claude session.
- Never claim a test passes without the file in that test's `picked/` folder and a row in its `LOG.md`.
- If a test cannot pass after 12 candidates, say so plainly in `REPORT.md`; a clear "this does not work" is a useful result.
- The locked cast is `assets-lab/00-approved/CAST.md` with `cast-lineup.png` beside it. Read both first.
  Do not redesign a character; if a generation drifts from them, it fails.

Why these tests exist: the app will play your stills and clips as a living scene. It needs characters that
stay the same character, clips that loop without a pop, and rooms whose layouts line up exactly. These
tests find out whether the generation models can deliver that before any studio code is written.

## What changes versus the concept images (decisions baked into the tests)

1. **No interface inside the art.** Tabs, session cards, buttons, text and the now-playing display are
   real Liquid Glass controls drawn by the app on top of the scene. Generated images must contain
   no UI panels and no readable text (AI text garbles, and baked UI cannot be clicked).
2. **Fixed stage slots, not free-roaming sprites.** Each character lives in a fixed spot (DJ booth,
   3 desks, 3 lounge seats, 3 beds). Its clips are generated *in place against the real room*, with a
   locked camera, so lighting, glow and shadows are correct and no cutout is needed. Transparent
   cutouts are tested only as a fallback for the audience.
3. **Every clip starts and ends on the same "home pose" frame** for that slot, so any state can cut
   to any other state without a jump.
4. **One connected warehouse, one frame (decided 2026-11-15, replaces the three-room panorama).**
   The whole studio is a single wide image: DJ booth and sunken sofa on the left, three workstations
   on the right, three beds on a mezzanine reached by a staircase. Reference:
   `assets-lab/explore/rooms/liked-warehouse-refined-workstations.png` (loved, not yet final).
   The camera does not travel between rooms; the app may only crop/zoom gently toward a zone.
   Mood variants (music on, music off, late night) are relit edits of the same image so layouts
   match pixel for pixel.
5. **Compact widget stays** as the place permission prompts are answered; the studio is a second,
   large window (about 1100 x 700, resizable).

## Folder and naming contract (Codex writes only here)

```
/Users/user/PROJECTS/agent-huddle/assets-lab/
  00-approved/        the character sheet + per-character master stills you approved
  T1-identity/  T2-rooms/  T3-slots/  T4-clips/  T5-cutout/  T6-relight/
  <test>/candidates/  every generation, named  <test>_<subject>_<state>_v<NN>.<ext>
  <test>/picked/      the 1-3 winners
  <test>/LOG.md       one row per file: model, full prompt, seed/settings, reference images used, verdict
  REPORT.md           final summary against the pass criteria below
```

Formats: stills PNG; clips MP4 (H.264 or HEVC), 24 fps, 4 s unless stated, no audio, no letterboxing.
Run generations in parallel batches of 2-3 (Higgsfield rate-limited at 5 earlier). Generate 8-12
candidates per item and keep everything, including failures, in `candidates/`.

## Prompt structure (every prompt is these five blocks, in this order)

- **STYLE (identical every time, verbatim):** "Stylised 3D animation render, soft rounded cream robots
  with black glass visor faces and glowing outlined eyes in each character's own colour, oversized
  streetwear, chunky sneakers, calm natural lighting with restrained warm practicals and subtle
  coloured LED accents, rainy-night industrial warehouse studio, cinematic, high detail. No text, no
  logos, no letters, no user interface, no watermarks."
- **CHARACTER:** that one character's row from `assets-lab/00-approved/CAST.md`, copied verbatim, plus
  the shared rules that apply, with `cast-lineup.png` (cropped to that character) as image reference.
- **SETTING/SLOT:** which room and which slot, with the slot plate as image reference.
- **ACTION:** one action only, described as start pose -> motion -> end pose.
- **CAMERA:** "Locked-off static camera, no zoom, no pan, no cuts, background completely still."

## Tests (run in this order; T1 and T2 can run in parallel)

### T1 — Identity lock (stills)
For the DJ only at first: one master still (full body, three-quarter view, neutral stance, plain
dark-grey backdrop), then the same character in 8 different poses using the master as reference.
**Pass:** in at least 6 of 8, outfit, colours, proportions, headphones and visor match the master
when placed side by side. Record which model and which reference method held identity best.

### T2 — Warehouse plate
One final image of the connected warehouse, 16:9, at the highest resolution available, empty of
characters, built from `assets-lab/explore/rooms/liked-warehouse-refined-workstations.png` once the
user calls a version final. No text, signs or logos anywhere. There are no generated camera moves.
**Pass:** every slot is clearly visible and unobstructed from this one camera: 1 DJ booth, 3 desks
with chairs, 3 sofa seats, 3 beds on the mezzanine; the staircase foot and top are both in frame;
a character at any slot would be at least ~120 px tall at 1920 px width (if the beds are too small
for that, say so: the bed loft then needs to sit lower or larger in the frame).

### T3 — Slot plates and home poses
Using T2, composite the DJ (T1 master as reference) into the booth slot as a still: the "home pose"
(standing at the decks, hands resting, looking forward). Do the same for one worker robot at one desk.
Crop each slot to a fixed rectangle and record its pixel position in the room frame.
**Pass (revised 2026-11-15 after the first probes):** character scale, lighting direction and contact
shadows match the room, and the room is recognisably the same room with the same camera. The model
is allowed to redraw the room slightly: pixel identity with the source plate is NOT required,
because the app pastes only a soft-edged crop of each slot over one plate. Proven with
`assets-lab/claude-review/composite-proof_dj-nod_plus_desk-wave_x3.mp4` (two separately generated
clips combined with a feathered crop, no visible seam). What fails T3: moved furniture or a shifted
camera inside the slot's crop, wrong character, extra emblems or text.

### T4 — Loopable state clips (the decisive test)
Image-to-video with the T3 home-pose still as BOTH first and last frame (use a model that supports
start+end frame conditioning; if none does, note it and generate with start frame only).
DJ clips: `idle` (subtle breathing, 4 s), `nod` (head-nod to a beat, hands on decks, 4 s),
`point` (points to camera-right then returns, 3 s), `hype` (one arm up, returns, 3 s).
Worker clips: `typing` (4 s), `wave` (looks up, waves for attention, returns, 3 s),
`doze` (head drops, 4 s) and `sleep` (asleep loop, 4 s; first/last frame = end of `doze`).
Enter/exit clips (one desk slot, one sofa seat and one bed): `exit` (from the home pose the robot gets
up and steps away within its own slot rectangle, ending on the EMPTY slot plate, 3-4 s) and `enter`
(starts on the empty slot plate, robot steps in and settles into the home pose, 3-4 s). These replace
walking across the warehouse or up the stairs: a robot leaves one slot and arrives at another.
Measured on the first probes (Seedance 2.5, 720p, same still as start and end frame): first and last
frames match at SSIM about 0.97-0.98, against about 0.996 for ordinary neighbouring frames. That is
a faint pop the app hides with a short crossfade at the loop point, so it counts as a pass for (a).
**Pass, per clip:** (a) loops with no visible pop when played three times back to back;
(b) background outside the character does not shimmer, breathe or drift;
(c) the character stays the same character for the whole clip (no outfit/face morphing);
(d) any two clips of the same slot can be cut together through the home pose without a jump.
Report the pass rate per model, e.g. "nod: 3 of 10 usable on model X".

### T5 — Cutout fallback (audience only)
Two small audience robots on a flat pure-magenta (#FF00FF) backdrop, locked camera, `bob` loop (4 s).
Remove the background and export with transparency (HEVC with alpha `.mov`, or a PNG sequence).
**Pass:** clean edges on a dark and on a light test background, no magenta fringe, emissive glow not
eaten. If glow cannot survive, say so — the audience then also uses fixed slots.

### T6 — Relight variants
From the T2 warehouse plate, produce `music-on` (lively, coloured light), `music-off` (calm, warm) and
`late-night` (dim, most lights off) by image edit, not regeneration.
**Pass:** furniture, walls and slot positions overlay exactly on the original (difference image shows
lighting change only).

### T7 — Preview reels (only after T1-T6 are reported and judged)
The user wants to see the product in video before any code is written, showing only what can be
built. So reels are EDITED from files in `picked/` — no new generated behaviour, nothing the tests
did not pass. Allowed moves: cuts through the home pose, a slow crop/zoom toward one zone of the
single warehouse frame, crossfade between relit versions, enter/exit clips. Not allowed: robots
walking across the floor or up the stairs, camera fly-throughs or pans to other rooms, eyes tracking a cursor, lip-sync, any interface or text
produced by an image/video model. Interface elements (permission card, tabs, now-playing strip, DJ
text box) are overlaid in the edit from still mock-ups supplied by the app team; until those arrive
use plain labelled placeholder rectangles.
Reels (15-25 s each): (1) agent working -> waves for attention -> permission card appears -> approved ->
back to typing; (2) music starts: lounge relights, DJ nods, audience bobs; music stops; (3) usage
limit: workers doze, exit their desks, enter their beds on the mezzanine, sleep; late-night
lighting; wake and return; (4) slow zoom from the full warehouse to the desks, back out, then to
the bed loft; (5) user types "queue <song>" at the DJ -> DJ points/hypes ->
now-playing strip changes.

## What Codex reports back (`assets-lab/REPORT.md`)

Per test: pass/fail against the criteria, usable-rate (N of M), best model and settings, the exact
winning prompts, time per generation, anything that only worked with manual retries, and file sizes.
Plus the slot rectangle coordinates from T3. No opinions about the code.

## Decision gate (mine, after the report)

- **Go:** T2, T3 pass and T4 gives at least one usable clip per state within 12 candidates -> scale
  to the full cast, and I spec the studio engine.
- **Partial:** T4 fails on loop seams or background shimmer -> fall back to "living stills":
  the same stills with code-driven motion (breathing scale, head bob, blinking visor glow, rain,
  light flicker). Less alive, fully reliable.
- **No-go on identity (T1 fails):** keep one hero character (the DJ) animated and make the rest
  simpler, or return to code-drawn robots restyled to the approved look.

