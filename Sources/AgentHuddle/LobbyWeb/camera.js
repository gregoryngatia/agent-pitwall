// Pure pan/zoom maths for the lobby. No DOM. A camera is a plain object { world:{w,h}, view:{w,h}, scale, x, y }:
// (x, y) is the world point shown at the view's top-left; scale is view px per world px. Every function returns a new camera.
(function (root) {
  const MAX_SCALE = 4;

  const fitScale = (c) => Math.min(c.view.w / c.world.w, c.view.h / c.world.h);
  const maxScale = (c) => Math.max(MAX_SCALE, fitScale(c));

  // Keep the world covering the view; where the world is smaller than the view on an axis, centre it (letterbox).
  function clamp(c) {
    const scale = Math.min(Math.max(c.scale, fitScale(c)), maxScale(c));
    const axis = (o, visible, total) => (visible >= total ? (total - visible) / 2 : Math.min(Math.max(o, 0), total - visible));
    return { ...c, scale, x: axis(c.x, c.view.w / scale, c.world.w), y: axis(c.y, c.view.h / scale, c.world.h) };
  }

  const make = (world, view) => fit({ world, view, scale: 1, x: 0, y: 0 });
  const fit = (c) => clamp({ ...c, scale: fitScale(c), x: 0, y: 0 });
  const isFit = (c) => Math.abs(c.scale - fitScale(c)) < 1e-6;
  const zoomLevel = (c) => c.scale / fitScale(c);
  const worldPoint = (c, px, py) => ({ x: c.x + px / c.scale, y: c.y + py / c.scale });
  const visibleRect = (c) => ({ x: c.x, y: c.y, w: c.view.w / c.scale, h: c.view.h / c.scale });

  // Content follows the pointer: positive dx moves the world right.
  const pan = (c, dx, dy) => clamp({ ...c, x: c.x - dx / c.scale, y: c.y - dy / c.scale });

  // Multiply the scale, keeping the world point under (px, py) fixed.
  function zoomAbout(c, factor, px, py) {
    if (!Number.isFinite(factor) || factor <= 0) return c;
    const a = worldPoint(c, px, py);
    const scale = Math.min(Math.max(c.scale * factor, fitScale(c)), maxScale(c));
    return clamp({ ...c, scale, x: a.x - px / scale, y: a.y - py / scale });
  }

  // Frame rect {x,y,w,h} (world px) with a margin (fraction of its size) around it.
  function focus(c, r, margin = 0.15) {
    if (!(r.w > 0 && r.h > 0)) return c;
    const scale = Math.min(Math.max(Math.min(c.view.w / (r.w * (1 + 2 * margin)), c.view.h / (r.h * (1 + 2 * margin))), fitScale(c)), maxScale(c));
    return clamp({ ...c, scale, x: r.x + r.w / 2 - c.view.w / scale / 2, y: r.y + r.h / 2 - c.view.h / scale / 2 });
  }

  // Window resized: keep the centre, or stay at fit if that is where we were.
  function resize(c, view) {
    const wasFit = isFit(c);
    const cx = c.x + c.view.w / c.scale / 2, cy = c.y + c.view.h / c.scale / 2;
    const n = { ...c, view };
    if (wasFit) return fit(n);
    return clamp({ ...n, x: cx - view.w / c.scale / 2, y: cy - view.h / c.scale / 2 });
  }

  // Animation step: scale geometrically, centre linearly.
  function interpolate(a, b, t) {
    t = Math.min(Math.max(t, 0), 1);
    const scale = a.scale * Math.pow(b.scale / a.scale, t);
    const ca = { x: a.x + a.view.w / a.scale / 2, y: a.y + a.view.h / a.scale / 2 };
    const cb = { x: b.x + b.view.w / b.scale / 2, y: b.y + b.view.h / b.scale / 2 };
    const cx = ca.x + (cb.x - ca.x) * t, cy = ca.y + (cb.y - ca.y) * t;
    return { ...b, scale, x: cx - b.view.w / scale / 2, y: cy - b.view.h / scale / 2 };
  }

  const ease = (t) => { t = Math.min(Math.max(t, 0), 1); return t < 0.5 ? 2 * t * t : 1 - Math.pow(-2 * t + 2, 2) / 2; };

  const intersects = (a, b) => a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;

  // Slots that should play: intersect the visible rect, nearest its centre first, at most `limit`.
  function playing(slots, visible, limit = 8) {
    const cx = visible.x + visible.w / 2, cy = visible.y + visible.h / 2;
    const d = (s) => Math.hypot(s.rect[0] + s.rect[2] / 2 - cx, s.rect[1] + s.rect[3] / 2 - cy);
    return slots.filter((s) => intersects({ x: s.rect[0], y: s.rect[1], w: s.rect[2], h: s.rect[3] }, visible))
      .sort((a, b) => d(a) - d(b)).slice(0, limit).map((s) => s.id);
  }

  root.LobbyCamera = { MAX_SCALE, fitScale, make, fit, isFit, zoomLevel, worldPoint, visibleRect, pan, zoomAbout, focus, resize, interpolate, ease, playing, clamp };
})(typeof window !== 'undefined' ? window : globalThis);
