# Clip batch 01 — run before the free Higgsfield window closes (2026-11-16 15:01 EAT)

Read first: `AGENTS.md`, `assets-lab/00-approved/CAST.md`, and the revised T3/T4 pass rules in
`docs/CODEX-ASSET-LAB.md`. The first probes passed review: see `assets-lab/REPORT.md` and
`assets-lab/claude-review/composite-proof_dj-nod_plus_desk-wave_x3.mp4`.

What changed after review: the room may be redrawn slightly by the model. That is accepted. Do not
spend generations chasing pixel identity with the source plate.

## Settings that worked (keep them)

- Stills: GPT Image 2.6, 2k, with the character crop from `cast-lineup.png` and the warehouse image
  `assets-lab/explore/rooms/liked-warehouse-refined-workstations.png` as references.
- Clips: Seedance 2.5, 720p, 4 s, silent, the home still as BOTH start and end frame, locked camera.
- Free unlimited only (`use_unlim=true`). Never credits. One video at a time (parallel calls get 429).
- Fix from the probes: no emblems, patches or lettering on sleeves or clothing. The only mark allowed
  anywhere is the Spotify mark on the DJ's headphone ear cups.

## Who sits where

| Slot | Character | Home pose |
|---|---|---|
| DJ booth | DJ | standing at the decks, hands resting (done: `T3_dj_home_v01`) |
| Desk front-right | Claude | seated, hands on keyboard, looking at the monitor |
| Desk middle | Codex | seated, hands on keyboard, looking at the monitor |
| Sofa (one group slot) | Cheeky, Laid-back, Curious | seated together on the sunken sofa, relaxed |
| By the booth steps | Stylish | standing, leaning, hands in coat pockets |
| Bed left (mezzanine) | Claude | lying asleep under the cover |

## Order of work (stop wherever the window closes; earlier items matter most)

1. Home stills for the five new slots above (2 candidates each, keep the better one).
2. Clips, ONE candidate each, in this order:
   - DJ: `point` (points to camera-right, returns), `hype` (one arm up, returns)
   - Claude at desk: `typing`, `wave` (looks up and waves for attention, returns), `doze` (head
     slowly drops; end frame is a head-down still you generate first)
   - Codex at desk: `typing`, `wave`
   - Sofa group: `idle` (small shifts, one looks at another), `bob` (heads bob to music)
   - Stylish: `idle` (weight shift, adjusts glasses, returns)
   - Claude in bed: `sleep` (slow breathing, 4 s)
   - Claude at desk: `exit` (start = home still, end = the same desk empty) and `enter` (reverse)
3. Zoom test, one clip: crop the Claude desk still to a 16:9 region about twice the character's
   height, and generate `typing` from that crop. Save as `T4_claude_typing_zoom_v01`. This tells us
   whether close crops give sharper characters than full-frame clips.
4. With time left: a second candidate for every clip in step 2, same order.

## For every clip

- Save to `assets-lab/T4-clips/candidates/` with the naming contract, plus a first/middle/last
  frame sheet beside it, and one row in `T4-clips/LOG.md` (model, prompt, references, verdict).
- Look at the frame sheet yourself. Reject and note, do not retry more than once: character changed
  outfit or colour, camera moved, furniture inside the slot moved, extra marks or text appeared.
- Do not judge the loop join by eye; it is measured later.

## When the chat gets heavy

After about 12 clips, or when replies slow down: update `assets-lab/NOTES.md` and
`assets-lab/REPORT.md` with what is done and what is next in this list, then stop and say so. A
new chat continues from this file and the report.
