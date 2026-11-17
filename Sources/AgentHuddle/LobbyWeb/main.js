(async function () {
  const C = window.LobbyCamera, S = window.LobbySlots;
  const view = document.getElementById('view'), worldEl = document.getElementById('world');
  const msg = document.getElementById('msg'), zoomEl = document.getElementById('zoom');
  const reduced = matchMedia('(prefers-reduced-motion: reduce)').matches;
  const fail = (t) => { msg.style.display = 'flex'; msg.textContent = t; };

  let m;
  try {
    const r = await fetch('/lobby/manifest', { cache: 'no-store' });
    const j = await r.json();
    if (!r.ok) return fail(j.error || 'The lobby pack could not be loaded.');
    m = j;
  } catch (e) { return fail('Cannot reach the Agent Huddle server.'); }

  const pack = '/lobby/pack/';
  worldEl.style.width = m.worldSize[0] + 'px'; worldEl.style.height = m.worldSize[1] + 'px';
  const plate = new Image();
  plate.src = pack + m.plate; plate.alt = '';
  plate.onerror = () => fail('The lobby plate could not be loaded.');
  worldEl.appendChild(plate);

  const slots = m.slots.map((d) => new S.Slot(d, m.clips, pack, { reducedMotion: reduced }));
  slots.forEach((s) => worldEl.appendChild(s.el));

  const rectOf = (id) => { const d = m.slots.find((s) => s.id === id); return d ? d.rect : null; };
  const closeup = LobbyCloseup.create({
    container: document.body, closeups: m.closeups || [], packUrl: pack,
    getRequest: (id) => (slots.find((s) => s.def.id === id) || {}).request,
    onVisible: (on) => { hidden = on ? pendingFocus : null; updateActive(); },
  });
  let overlay = null;

  const size = () => ({ w: view.clientWidth, h: view.clientHeight });
  let cam = C.make({ w: m.worldSize[0], h: m.worldSize[1] }, size());
  let anim = null;
  let hidden = null;        // slot covered by a close-up: its wide clip pauses
  let pendingFocus = null;  // slot the camera is moving to / resting on

  function apply() {
    worldEl.style.transform = `translate(${-cam.x * cam.scale}px, ${-cam.y * cam.scale}px) scale(${cam.scale})`;
    zoomEl.textContent = Math.round(C.zoomLevel(cam) * 100) + '%';
    updateActive();
    overlay && overlay.layout();
  }

  function updateActive() {
    const on = new Set(document.hidden ? [] : C.playing(m.slots, C.visibleRect(cam)).filter((id) => id !== hidden));
    slots.forEach((s) => s.setActive(on.has(s.def.id)));
  }

  function setCamera(target, animated) {
    anim = null;
    if (!animated || reduced) { cam = target; apply(); return arrive(); }
    anim = { from: cam, to: target, start: performance.now() };
  }

  // Camera animation and loop boundaries run on timers, not rAF: embedded views throttle rAF when covered, and clips must still loop.
  setInterval(() => {
    if (!anim) return;
    const p = (performance.now() - anim.start) / 350;
    cam = p >= 1 ? anim.to : C.interpolate(anim.from, anim.to, C.ease(p));
    if (p >= 1) { anim = null; arrive(); }
    apply();
  }, 16);
  setInterval(() => { for (const s of slots) s.tick(); }, 40);

  const point = (e) => { const b = view.getBoundingClientRect(); return { x: e.clientX - b.left, y: e.clientY - b.top }; };
  const unfocus = () => { pendingFocus = null; closeup.leave(); };
  const focusSlot = (id) => {
    const d = m.slots.find((s) => s.id === id); if (!d) return;
    closeup.leave();
    setCamera(C.focus(cam, { x: d.rect[0], y: d.rect[1], w: d.rect[2], h: d.rect[3] }), true); // sets pendingFocus after the move starts
    pendingFocus = id;
    if (!anim) arrive();
  };
  const fitAll = () => { unfocus(); setCamera(C.fit(cam), true); };
  // The camera has come to rest on pendingFocus: bring in the close-up if the slot has one.
  function arrive() {
    if (!pendingFocus || anim) return;
    const r = (slots.find((s) => s.def.id === pendingFocus) || {}).request;
    const ch = r ? r.character : (m.clips.find((c) => c.slot === pendingFocus) || {}).character;
    if (ch) closeup.enter(pendingFocus, ch);
  }

  view.addEventListener('wheel', (e) => {
    e.preventDefault();
    anim = null; unfocus();
    const p = point(e), k = e.deltaMode === 1 ? 16 : 1;
    if (e.ctrlKey) cam = C.zoomAbout(cam, Math.exp(-e.deltaY * k * 0.01), p.x, p.y);            // trackpad pinch
    else if (e.metaKey) cam = C.zoomAbout(cam, Math.exp(-e.deltaY * k * 0.004), p.x, p.y);      // Command + wheel
    else cam = C.pan(cam, -e.deltaX * k, -e.deltaY * k);
    apply();
  }, { passive: false });

  let drag = null;
  view.addEventListener('pointerdown', (e) => { view.focus(); view.setPointerCapture(e.pointerId); drag = point(e); view.classList.add('dragging'); });
  view.addEventListener('pointermove', (e) => {
    if (!drag) return;
    const p = point(e); anim = null; unfocus();
    cam = C.pan(cam, p.x - drag.x, p.y - drag.y); drag = p; apply();
  });
  const end = () => { drag = null; view.classList.remove('dragging'); };
  view.addEventListener('pointerup', end); view.addEventListener('pointercancel', end);
  view.addEventListener('dblclick', (e) => {
    const p = point(e), w = C.worldPoint(cam, p.x, p.y);
    const hit = m.slots.find((s) => w.x >= s.rect[0] && w.x <= s.rect[0] + s.rect[2] && w.y >= s.rect[1] && w.y <= s.rect[1] + s.rect[3]);
    if (hit) focusSlot(hit.id); else fitAll();
  });
  view.addEventListener('keydown', (e) => {
    const step = 80, mid = { x: cam.view.w / 2, y: cam.view.h / 2 };
    const act = { Escape: fitAll, '0': fitAll,
      ArrowLeft: () => setCamera(C.pan(cam, step, 0)), ArrowRight: () => setCamera(C.pan(cam, -step, 0)),
      ArrowUp: () => setCamera(C.pan(cam, 0, step)), ArrowDown: () => setCamera(C.pan(cam, 0, -step)),
      '+': () => setCamera(C.zoomAbout(cam, 1.3, mid.x, mid.y), true), '=': () => setCamera(C.zoomAbout(cam, 1.3, mid.x, mid.y), true),
      '-': () => setCamera(C.zoomAbout(cam, 1 / 1.3, mid.x, mid.y), true) }[e.key];
    if (act) { e.preventDefault(); if (e.key !== 'Escape' && e.key !== '0') unfocus(); act(); }
  });
  document.getElementById('fit').addEventListener('click', fitAll);
  addEventListener('resize', () => { anim = null; cam = C.resize(cam, size()); apply(); });
  document.addEventListener('visibilitychange', updateActive);
  overlay = LobbyOverlay.create({
    container: document.getElementById('overlay'),
    token: (document.querySelector('meta[name=huddle-token]') || {}).content || '',
    slotRect: rectOf,
    worldToView: (wx, wy) => ({ x: (wx - cam.x) * cam.scale, y: (wy - cam.y) * cam.scale }),
    focusSlot,
  });
  view.focus();
  apply();

  // Director state, once a second while visible.
  async function poll() {
    updateActive(); // belt and braces: some embedded views never fire visibilitychange
    if (!document.hidden) {
      try {
        const st = await (await fetch('/lobby/state', { cache: 'no-store' })).json();
        for (const s of slots) { if (s.def.id in st.slots) s.show(st.slots[s.def.id]); }
        overlay.update(st);
      } catch (e) { /* server briefly away: keep what is showing */ }
    }
    setTimeout(poll, 1000);
  }
  poll();

  window.__lobby = {
    get camera() { return cam; }, slots, manifest: m,
    state: () => ({ camera: cam, zoom: C.zoomLevel(cam), slots: slots.map((s) => s.info()) }),
    focusSlot, fitAll, setCamera, closeup, get overlay() { return overlay; },
  };
})();
