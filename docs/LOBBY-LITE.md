# Lobby Lite: proposal (2026-11-17)

Goal: a much smaller lobby that still delivers the idea (pan, zoom, click a robot; robots animate in place and
mirror real sessions and Spotify). Walking, game mechanics and endless sharp zoom are scrapped.

Preview of option A: open `docs/lobby-lite-preview.html` in any browser (the warehouse image is embedded).
It shows 4 robots drawn in code on the existing warehouse picture, animated: DJ nodding, Claude typing,
Codex waving, a navy friend dozing with a "z". Not wired into the lobby yet; positions are rough.

## Prices (quoted with the generate tools' cost check on 2026-11-17)
- One 4 s video clip: **28 credits**. Balance is **10**, so not even one clip is affordable now.
- One still image: **0.25 credits** (only needed for a new warehouse picture; no option requires it).

## Options
**A. Code-drawn cast on the existing warehouse picture (recommended).**
Look: flat, simple robots in the cast's colours and eye styles (DJ green with gold headphones, Claude rust with
tan cap and amber eyes, Codex dark coat with teal, Laid-back navy). Cream head, black visor, glowing eyes, small mouth below the visor.
Moves: breathe, blink, DJ nod, typing, wave, doze with "z". Sharp at any zoom; restyle by editing colours.
Effort: about 1 to 2 build sessions: add an SVG layer to the page, one draw function per character, states driven by the
existing `/lobby/state` and director. Slots, manifest, overlay and camera stay. Cost: **0 credits**.
Trade-off: flatter than the generated art; the plate stays a painting, so the style mix is visible.

**B. A few generated loops for the DJ and one desk, code-drawn rest.**
Look: DJ and Claude's desk keep the rich video art; the others are code-drawn. Effort: A plus wiring videos for two slots (already built).
Cost: DJ about 3 clips (nod, idle, point) and Claude about 3 (typing, wave, doze): 6 x 28 = **168 credits** if no old clip can be reused.
Probe clips already in `assets-lab/` may cover most of these, which would make B cost **0 to 56 credits** (to be checked).
Trade-off: two art styles side by side.

**C. Current plan, trimmed.**
Video clips for 4 characters x 3 states = 12 clips = **336 credits**, plus redos of the failed clips. Best quality, highest cost,
and it waits on the plan upgrade.

## Recommendation
Build A now (free, sharp, quick). Keep the manifest slots so video clips can replace any character later without code changes.

## Identity kept from CAST.md
Colours and eye colours per character, cream head with black visor, mouth below the visor, headphones on everyone. The half-lidded look,
the outline-only eyes for Stylish and the Spotify mark on the DJ's ear cups are not drawn yet (easy to add).

## Not verified
Positions against the real slot rectangles, the look with the real overlay and zoom, and whether old clips can be reused for B.
