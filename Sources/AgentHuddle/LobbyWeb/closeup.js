// Close-ups: when the camera is focused on a slot that has close-up clips, play its zoom-in clip (or crossfade), then the
// close-up clip for the slot's current state; reverse on leaving focus. The layer fills the viewport; overlay stays on top.
(function (root) {
  const XFADE = 0.25;

  // exact state -> idle -> first clip of that character -> nothing
  function pick(closeups, slotId, character, state) {
    const mine = closeups.filter((c) => c.slot === slotId && c.character === character && c.state !== 'zoom-in' && c.state !== 'zoom-out');
    return mine.find((c) => c.state === state) || mine.find((c) => c.state === 'idle') || mine[0] || null;
  }
  const zoom = (closeups, slotId, character, dir) => closeups.find((c) => c.slot === slotId && c.character === character && c.state === dir) || null;
  const has = (closeups, slotId) => closeups.some((c) => c.slot === slotId && c.state !== 'zoom-in' && c.state !== 'zoom-out');

  function create({ container, closeups, packUrl, getRequest, onVisible }) {
    const layer = document.createElement('div'); layer.id = 'closeup';
    const vids = [0, 1].map(() => {
      const v = document.createElement('video');
      Object.assign(v, { muted: true, playsInline: true, preload: 'auto', loop: false });
      v.setAttribute('muted', ''); v.setAttribute('playsinline', ''); v.style.opacity = '0';
      layer.appendChild(v); return v;
    });
    container.appendChild(layer);
    let front = 0, slotId = null, character = null, mode = 'off', cur = null, timer = null;
    let swaps = 0, busy = false;

    function swapTo(file, { loop, onEnd }) {
      const back = vids[1 - front], old = vids[front];
      const url = packUrl + file;
      if (back._url !== url) { back._url = url; back.src = url; } else { try { back.currentTime = 0; } catch (e) {} }
      back.onended = null;
      back.style.transition = `opacity ${XFADE}s ease-in-out`; back.style.zIndex = '2'; old.style.zIndex = '1';
      back.play().catch(() => {}); back.style.opacity = '1';
      clearTimeout(timer); busy = true;
      timer = setTimeout(() => { old.pause(); old.style.opacity = '0'; front = 1 - front; swaps++; busy = false; }, XFADE * 1000 + 20);
      back.onended = onEnd || null;
      cur = file;
    }

    function showState() {
      const req = getRequest(slotId) || { character, state: 'idle' };
      const c = pick(closeups, slotId, character, req.state);
      if (!c) return false;
      if (c.file !== cur) swapTo(c.file, { loop: true });
      mode = 'closeup';
      return true;
    }

    function enter(id, ch) {
      if (mode !== 'off' || !has(closeups, id)) return false;
      slotId = id; character = ch; layer.style.opacity = '1'; layer.style.pointerEvents = 'none'; onVisible && onVisible(true);
      const zi = zoom(closeups, id, ch, 'zoom-in');
      if (zi) { mode = 'zoom-in'; swapTo(zi.file, { onEnd: () => { if (mode === 'zoom-in') showState(); } }); return true; }
      return showState();
    }

    function leave() {
      if (mode === 'off') return;
      const zo = zoom(closeups, slotId, character, 'zoom-out');
      const done = () => { layer.style.opacity = '0'; vids.forEach((v) => { v.pause(); v.style.opacity = '0'; }); cur = null; mode = 'off'; onVisible && onVisible(false); };
      if (zo) { mode = 'zoom-out'; swapTo(zo.file, { onEnd: done }); } else done();
    }

    // Every tick: while in close-up, follow state changes at the loop boundary and loop the clip with a crossfade.
    function tick() {
      if (mode !== 'closeup' || busy) return;
      const v = vids[front];
      if (!(v.duration > XFADE * 2)) return;
      if (v.currentTime >= v.duration - XFADE || v.ended) {
        const req = getRequest(slotId) || { character, state: 'idle' };
        const c = pick(closeups, slotId, character, req.state);
        if (c) { cur = null; swapTo(c.file, { loop: true }); }
      }
    }
    setInterval(tick, 40);

    return { enter, leave, showState, get mode() { return mode; }, get current() { return cur; }, get swaps() { return swaps; },
             info: () => ({ mode, slotId, clip: cur, playing: !vids[front].paused, t: +vids[front].currentTime.toFixed(2) }) };
  }

  root.LobbyCloseup = { create, pick, zoom, has };
})(window);
