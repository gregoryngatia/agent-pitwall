#!/bin/bash
# Builds lobby-dev/ (git-ignored) from the probe clips in assets-lab/T4-clips/candidates/ (read-only).
# World = 2688x1520 (the T3 home plates). Wide clips are 1280x720 of the whole room (world = video * 2.1 / 2.111).
# Preferred: *_truecrop_v*.mp4 (the file IS the slot; its rectangle comes from assets-lab/T4-clips/LOG.md).
# Close-ups: T4_<zone>-close_<state>; zoom clips: T4_<zone>_zoom-in/zoom-out (the Claude zoom-in overshoots: skipped).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
command -v ffmpeg >/dev/null || { echo "ffmpeg is needed to cut the plate (brew install ffmpeg)" >&2; exit 1; }
python3 - "$ROOT" <<'PY'
import glob, json, os, re, shutil, subprocess, sys
root = sys.argv[1]
src = f"{root}/assets-lab/T4-clips/candidates"
out = f"{root}/lobby-dev"
log = open(f"{root}/assets-lab/T4-clips/LOG.md").read().splitlines()
W, H = 2688, 1520
shutil.rmtree(out, ignore_errors=True)
os.makedirs(f"{out}/clips"); os.makedirs(f"{out}/close")
def has(n): return os.path.exists(f"{src}/{n}.mp4")
def cp(n, dst): shutil.copy(f"{src}/{n}.mp4", f"{out}/{dst}")

# zone name in file names -> (slot id, character, wide-video rect [x,y,w,h] on the 1280x720 clips)
zones = {"dj": ("booth", "dj", [40, 160, 330, 300]), "dj-booth": ("booth", "dj", [40, 160, 330, 300]),
         "claude-desk": ("desk-1", "claude", [780, 300, 420, 380])}
def world(r): return [round(r[0] * W / 1280), round(r[1] * H / 720), round(r[2] * W / 1280), round(r[3] * H / 720)]
slot_rect = {s: world(r) for _, (s, _c, r) in zones.items()}
kind = {"booth": "booth", "desk-1": "desk", "desk-2": "desk"}

clips = {}   # (slot, char, state) -> entry
# wide clips (sourceRect = the slot's rectangle in video pixels)
wide = {"booth": [("dj", "nod", True, None), ("dj", "idle", True, None), ("dj", "hype", False, "idle"), ("dj", "point", False, "idle")],
        "desk-1": [("claude", "typing", True, None), ("claude", "wave", False, "typing"), ("claude", "doze", True, None),
                   ("claude", "enter", False, "typing"), ("claude", "exit", False, "none")]}
fname = {"booth": "dj", "desk-1": "claude-desk"}
# true crops first, so they can set the slot rectangle
true = {}
for p in sorted(glob.glob(f"{src}/T4_*_truecrop_v*.mp4")):
    m = re.match(r"T4_(.+)_([a-z-]+)_truecrop_v(\d+)\.mp4$", os.path.basename(p))
    if not m or m.group(1) not in zones and not m.group(1).startswith("codex"): continue
    base = os.path.basename(p)[:-4]
    line = next((l for l in log if base in l and re.search(r"x=\d+", l)), None)
    rm = line and re.search(r"x=(\d+),? y=(\d+),? w=(\d+),? h=(\d+)", line)
    if not rm: print(f"skip {base}: no rectangle in LOG.md"); continue
    rect = [int(g) for g in rm.groups()]
    if m.group(1).startswith("codex"): slot, char = "desk-2", "codex"
    else: slot, char, _ = zones[m.group(1)]
    true.setdefault((slot, char, m.group(2)), []).append((int(m.group(3)), base, rect))
for (slot, char, state), v in true.items():
    _, base, rect = max(v)                      # newest version
    slot_rect[slot] = rect
    true[(slot, char, state)] = (base, rect)
for k, v in list(true.items()):
    if isinstance(v, list): del true[k]
loop_of = {"hype": False, "point": False, "wave": False, "enter": False, "exit": False}
then_of = {"hype": "idle", "point": "idle", "wave": "typing", "enter": "typing", "exit": "none"}
for slot, rows in wide.items():
    vr = zones[fname[slot]][2]
    r = slot_rect[slot]
    sr = [round(r[0] * 1280 / W), round(r[1] * 720 / H), round(r[2] * 1280 / W), round(r[3] * 720 / H)]
    for char, state, loop, then in rows:
        n = f"T4_{fname[slot]}_{state}_v01"
        if (slot, char, state) in true or not has(n): continue
        cp(n, f"clips/{char}_{state}_wide.mp4")
        e = {"slot": slot, "character": char, "state": state, "file": f"clips/{char}_{state}_wide.mp4", "sourceRect": sr, "loop": loop}
        if then: e["then"] = then
        clips[(slot, char, state)] = e
for (slot, char, state), (base, rect) in true.items():
    cp(base, f"clips/{base}.mp4")
    e = {"slot": slot, "character": char, "state": state, "file": f"clips/{base}.mp4", "loop": loop_of.get(state, True)}
    if state in then_of and not e["loop"]: e["then"] = then_of[state]
    clips[(slot, char, state)] = e
    print(f"true crop: {base} -> {slot} {rect}")

close = []
for p in sorted(glob.glob(f"{src}/T4_*-close_*_v*.mp4")):
    m = re.match(r"T4_(.+)-close_([a-z]+)_v\d+\.mp4$", os.path.basename(p))
    zone = {"dj-booth": "dj-booth", "claude-desk": "claude-desk"}.get(m.group(1)) if m else None
    if not zone: continue
    slot, char, _ = zones[zone]
    shutil.copy(p, f"{out}/close/{char}_{m.group(2)}.mp4")
    close.append({"slot": slot, "character": char, "state": m.group(2), "file": f"close/{char}_{m.group(2)}.mp4"})
for zone, d in (("dj-booth", ["zoom-in", "zoom-out"]), ("claude-desk", ["zoom-out"])):   # Claude zoom-in overshoots: not used
    slot, char, _ = zones[zone]
    for s in d:
        n = f"T4_{zone}_{s}_v01"
        if has(n): cp(n, f"close/{char}_{s}.mp4"); close.append({"slot": slot, "character": char, "state": s, "file": f"close/{char}_{s}.mp4"})

# plate: first frame of a wide clip scaled to exactly the world size
subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", f"{src}/T4_dj_idle_v01.mp4", "-frames:v", "1",
                "-vf", f"scale={W}:{H}:flags=lanczos", f"{out}/plate.png"], check=True)
slots = [{"id": s, "kind": kind[s], "rect": slot_rect[s], "feather": 0.08} for s in dict.fromkeys(k[0] for k in clips)]
json.dump({"version": 1, "plate": "plate.png", "worldSize": [W, H], "slots": slots, "clips": list(clips.values()), "closeups": close},
          open(f"{out}/lobby.json", "w"), indent=1)
print(f"lobby-dev ready: {out} ({len(clips)} clips, {len(close)} close-up/zoom files)")
PY
