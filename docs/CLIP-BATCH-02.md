# Clip batch 02 — the last free hours (window closes 2026-11-16 15:01 EAT)

Read first: `AGENTS.md`, `assets-lab/00-approved/CAST.md`, `docs/CLIP-BATCH-01.md` (settings and
seating) and the revised T3/T4 rules in `docs/CODEX-ASSET-LAB.md`. Do not start over; build on the
files already in `assets-lab/T3-slots/` and `assets-lab/T4-clips/`.

## Review of batch 01 (architect's verdict; this overrides the earlier pass/fail notes)

Loop match measured on every clip (first vs last frame, 1.0 = identical): 0.96-0.99. All usable.

| Clip | Verdict |
|---|---|
| `claude-desk_typing`, `claude-desk_wave`, `claude-desk_doze` | Keep. Good. |
| `codex-desk_wave` | Keep. |
| `codex-desk_typing` | Redo: the monitors turned white. |
| `dj_point`, `dj_hype`, `dj_idle`, `dj_nod` | Motion is good. Redo from a home still without the sleeve mark. |
| `claude-bed_sleep` | Keep. |
| `claude-desk_exit`, `claude-desk_enter` | Usable idea, but Claude grows much larger than his seated size while walking. Redo once with "stays the same size as when seated". |
| `stylish_idle` | Good motion and likeness, but it was generated as a close-up, not the wide frame. Keep as a close-up (see section B). |
| `claude_typing_zoom` | Not a crop of the wide frame, but the character looks far better this close. This is why section B exists. |

Do NOT reject a clip because the room differs slightly from the source plate or from another clip.
Reject only for: wrong outfit or colours, camera moving during the clip, objects changing during the
clip (like the white monitors), extra marks or text, a character changing size.
Keep every file either way and write the verdict in `LOG.md`.

## A. Wide frame (full warehouse, the settings from batch 01)

1. DJ home still without any sleeve mark (2 candidates), then `idle`, `nod`, `point`, `hype`.
2. Sofa group home still: Cheeky, Laid-back and Curious seated on the sunken sofa (3 candidates;
   if three robots in one image keeps failing, do two: Cheeky and Curious). Then `idle` and `bob`.
3. `codex-desk_typing` again: monitors must look the same in every frame.
4. `claude-desk_exit` and `claude-desk_enter` once more, same size as seated.

## B. Close-ups (new: one locked camera per zone, character fills about half the frame height)

In the wide frame a robot is under 100 pixels tall. Close-ups are how the app will show a character
properly. Each close-up is its own fixed camera; it does not have to be a crop of the wide frame,
but it must be clearly the same warehouse (same furniture, lighting, rainy windows).

For each zone: one home still (2 candidates, 16:9, 2k), then the clips, home still as start and end.

| Zone | Character | Clips |
|---|---|---|
| Booth close-up | DJ at the decks, waist up | `idle`, `nod`, `point`, `hype` |
| Desk close-up | Claude (reuse the look of `T4_claude_typing_zoom_v01`) | `typing`, `wave`, `doze` |
| Desk close-up | Codex | `typing`, `wave` |
| Sofa close-up | Cheeky, Laid-back, Curious | `idle`, `bob` |
| Bed close-up | Claude asleep | `sleep` |
| Standing close-up | Stylish (reuse `T4_stylish_idle_v01` framing) | `idle` (second candidate) |

Name close-ups `T4_<character>-<zone>-close_<state>_vNN.mp4`.

## D. Zoom transitions (the "lobby" idea: the view pushes in on a robot, then pulls back out)

The user wants to move around the warehouse like a lobby and have actions zoom in. Test whether the
video model can make the camera move between two fixed views:

- `zoom-in`: start frame = the wide frame with the character at home, end frame = that zone's
  close-up home still. 3-4 s, one smooth push-in, nothing else moves much.
- `zoom-out`: the reverse (start = close-up, end = wide).

Do this for the booth (DJ) and the Claude desk as soon as their close-up stills exist, before the
rest of section B's clips. Name them `T4_<character>-<zone>_zoom-in_v01.mp4` / `_zoom-out_v01.mp4`.
This is the one place a moving camera is wanted. Note in the log whether the room stays the same
room during the move or morphs.

## E. Quality for zooming anywhere (the user will pan and zoom freely, like a game lobby)

720p clips go soft when zoomed. Four short tests, each only if covered by free unlimited:

1. `truecrop`: crop the Claude desk region out of the wide home still (16:9, about one third of
   the frame width, Claude centred), scale that crop to 1280x720, and use it as BOTH start and end
   frame for `typing` with a locked camera. The clip must keep exactly that framing; it is not a
   new camera angle. Save the crop rectangle (x, y, w, h in the wide still's pixels) in the log.
   Name `T4_claude-desk_typing_truecrop_v01.mp4`. This is the most important test in this section:
   if it works, every robot gets about 3x the detail and still sits exactly in the wide room.
2. Resolution: list which start+end-frame video models and which resolutions above 720p (1080p or
   more) are covered by unlimited. If any is, redo `claude-desk_typing` wide at that resolution.
3. Upscale: list which image and video upscalers are covered. Upscale the wide empty warehouse to
   the largest covered size (aim for 5000+ pixels wide) and save it as
   `assets-lab/T2-rooms/candidates/T2_warehouse_plate_upscaled_v01.png`. If a video upscaler is
   covered, upscale `T4_claude-desk_typing_v01.mp4` once.
4. 3D probe: if image-to-3D is covered, make one 3D model of the DJ from his master still and save
   the model file and a preview image under `assets-lab/T8-3d/candidates/`. One attempt only.

## C. With time left

Second candidates for section A, then section B, in the same order.

## Order and pace

Start with section E (all four tests, in order), then section B (booth, then Claude desk, then
sofa) with section D's zooms for a zone right after that zone's close-up still; then A, then C. One video at a time.
Free unlimited only (`use_unlim=true`); never credits; if the allowance has ended, stop and say so.
After about 12 clips or when replies slow down, update `assets-lab/NOTES.md` and
`assets-lab/REPORT.md` (what is done, what is next in this file) and hand over to a new chat.
