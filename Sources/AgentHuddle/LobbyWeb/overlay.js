// Real HTML controls over the world: chips above occupied desks, a compact session list, permission/question cards.
// Nothing here is baked into the art. Cards decide through POST /lobby/decide with the per-launch token.
(function (root) {
  const GUARD_MS = 500; // same guard as the widget: a card cannot be answered the instant it appears
  const STATUS = { working: 'working', needsPermission: 'needs permission', asking: 'asking', idle: 'idle', ended: 'ended' };
  const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };

  function create({ container, token, slotRect, worldToView, focusSlot, onDecided }) {
    const chips = new Map();   // session id -> chip element
    const cards = new Map();   // pending id -> { el, shownAt, chosen, buttons, ... }
    const list = el('div', 'glass', ''); list.id = 'sessions';
    const overflowChip = el('div', 'glass chip overflow'); overflowChip.id = 'overflow'; overflowChip.hidden = true;
    const sideCards = el('div', 'sidecards');                       // cards of sessions that have no desk
    container.append(overflowChip, list, sideCards);
    let state = { sessions: [], overflow: [] };

    async function decide(body) {
      try {
        const r = await fetch('/lobby/decide', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Huddle-Token': token }, body: JSON.stringify(body) });
        if (onDecided) onDecided(r.ok);
      } catch (e) { /* server away: the card stays until state says otherwise */ }
    }

    function button(label, prominent, onClick) {
      const b = el('button', prominent ? 'pill prominent' : 'pill', label); b.addEventListener('click', onClick); return b;
    }

    function makeCard(p, title) {
      const c = { el: el('div', 'glass card'), shownAt: performance.now(), chosen: {}, guarded: [] };
      c.el.dataset.pending = p.id;
      c.el.append(el('div', 'card-title', title));
      const bar = el('div', 'card-bar');
      if (p.type === 'permission') {
        c.el.append(el('div', 'card-tool', p.toolName));
        const pre = el('pre', 'card-detail', p.detail); c.el.append(pre);
        const allow = button('Allow', true, () => decide({ id: p.id, action: 'allow' }));
        const deny = button('Deny', false, () => decide({ id: p.id, action: 'deny' }));
        c.guarded.push(allow, deny);
        bar.append(allow, deny);
      } else {
        const multi = p.questions.some((q) => q.multiSelect);
        const send = button('Send', true, () => {
          const answers = {};
          p.questions.forEach((q, qi) => { if (c.chosen[qi] != null) answers[q.text] = q.options[c.chosen[qi]].label; });
          decide({ id: p.id, action: 'allow', answers });
        });
        const refresh = () => { send.disabled = !(performance.now() - c.shownAt >= GUARD_MS && p.questions.every((_, qi) => c.chosen[qi] != null)); };
        c.refresh = refresh;
        p.questions.forEach((q, qi) => {
          const box = el('div', 'q'); box.append(el('div', 'card-tool', q.text));
          if (!multi) q.options.forEach((o, oi) => {
            const row = el('button', 'opt');
            row.append(el('span', 'opt-label', o.label)); if (o.description) row.append(el('span', 'opt-desc', o.description));
            row.addEventListener('click', () => { c.chosen[qi] = oi; box.querySelectorAll('.opt').forEach((b, i) => b.classList.toggle('on', i === oi)); refresh(); });
            box.append(row);
          });
          c.el.append(box);
        });
        if (!multi) { bar.append(send); refresh(); }
      }
      bar.append(button('In app', false, () => decide({ id: p.id, action: 'passthrough' })));
      c.el.append(bar);
      return c;
    }

    // Allow/Deny/Send stay disabled for the first 500 ms the card is on screen.
    function tickGuards() {
      const now = performance.now();
      for (const c of cards.values()) {
        const open = now - c.shownAt >= GUARD_MS;
        c.guarded.forEach((b) => { b.disabled = !open; });
        if (c.refresh) c.refresh();
      }
    }
    setInterval(tickGuards, 100);

    function update(st) {
      state = st;
      const live = new Set(st.sessions.map((s) => s.id));
      // chips
      for (const [id, e] of chips) if (!live.has(id) || !st.sessions.find((s) => s.id === id).desk) { e.remove(); chips.delete(id); }
      for (const s of st.sessions) {
        if (!s.desk) continue;
        let e = chips.get(s.id);
        if (!e) { e = el('button', 'glass chip'); e.addEventListener('click', () => focusSlot(e.dataset.desk)); container.append(e); chips.set(s.id, e); }
        e.dataset.desk = s.desk; e.dataset.status = s.status;
        e.replaceChildren(el('span', 'dot'), el('span', 'chip-title', s.title || 'session'), el('span', 'chip-status', STATUS[s.status] || s.status));
      }
      // session list
      list.replaceChildren(...st.sessions.map((s) => {
        const row = el('button', 'row'); row.dataset.status = s.status;
        row.append(el('span', 'dot'), el('span', 'chip-title', s.title || 'session'), el('span', 'chip-status', s.desk ? (STATUS[s.status] || s.status) : 'no desk'));
        row.addEventListener('click', () => s.desk && focusSlot(s.desk));
        return row;
      }));
      list.hidden = st.sessions.length === 0;
      overflowChip.hidden = st.overflow.length === 0;
      overflowChip.textContent = '+' + st.overflow.length + ' more';
      overflowChip.title = st.sessions.filter((s) => st.overflow.includes(s.id)).map((s) => s.title).join(', ');
      // cards
      const pend = new Map(st.sessions.filter((s) => s.pending).map((s) => [s.pending.id, s]));
      for (const [id, c] of cards) if (!pend.has(id)) { c.el.remove(); cards.delete(id); }
      for (const [id, s] of pend) {
        if (!cards.has(id)) { const c = makeCard(s.pending, s.title || 'session'); cards.set(id, c); c.owner = s.id; }
        const c = cards.get(id); c.desk = s.desk;
        const home = s.desk ? container : sideCards;
        if (c.el.parentNode !== home) home.append(c.el);
      }
      tickGuards();
      layout();
    }

    // Place chips and desk cards from the current camera.
    function layout() {
      const W = container.clientWidth, H = container.clientHeight;
      for (const [sid, e] of chips) {
        const s = state.sessions.find((x) => x.id === sid); if (!s) continue;
        const r = slotRect(s.desk); if (!r) continue;
        const p = worldToView(r[0] + r[2] / 2, r[1]);
        e.style.left = Math.min(Math.max(p.x, 70), W - 70) + 'px'; e.style.top = Math.min(Math.max(p.y - 10, 30), H - 30) + 'px';
      }
      for (const c of cards.values()) {
        if (!c.desk) continue;
        const r = slotRect(c.desk); if (!r) continue;
        const p = worldToView(r[0] + r[2], r[1]);
        const w = c.el.offsetWidth || 300, h = c.el.offsetHeight || 160;
        c.el.style.left = Math.min(Math.max(p.x + 12, 8), W - w - 8) + 'px'; c.el.style.top = Math.min(Math.max(p.y, 56), H - h - 8) + 'px';
      }
    }
    return { update, layout, get cardCount() { return cards.size; }, get chipCount() { return chips.size; } };
  }

  root.LobbyOverlay = { create, GUARD_MS };
})(window);
