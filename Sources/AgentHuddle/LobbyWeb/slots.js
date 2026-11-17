// Slots: two stacked <video>s per slot for loop/state crossfades, feathered by a CSS mask.
// Rules: a state change waits for the current loop to end, then crossfades; a one-shot replays while it is still
// requested; an inactive slot (off screen, tab hidden, reduced motion) pauses on its first frame.
(function (root) {
  const XFADE = 0.25; // 6 frames at 24 fps

  // state clip -> idle clip -> first frame of any clip of that character -> nothing
  function resolveClip(clips, slotId, character, state) {
    const mine = clips.filter((c) => c.slot === slotId && c.character === character);
    const exact = mine.find((c) => c.state === state);
    if (exact) return { clip: exact, still: false };
    const idle = mine.find((c) => c.state === 'idle');
    if (idle) return { clip: idle, still: false };
    if (mine.length) return { clip: mine[0], still: true };
    return { clip: null, still: false };
  }

  // What a slot shows before anything drives it: idle, else typing, else the first clip.
  function defaultShow(clips, slotId) {
    const mine = clips.filter((c) => c.slot === slotId);
    if (!mine.length) return null;
    const pick = mine.find((c) => c.state === 'idle') || mine.find((c) => c.state === 'typing') || mine[0];
    return { character: pick.character, state: pick.state };
  }

  class Slot {
    constructor(def, clips, packUrl, opts) {
      this.def = def;
      this.clips = clips;
      this.packUrl = packUrl;
      this.reduced = !!(opts && opts.reducedMotion);
      this.active = false;
      this.request = defaultShow(clips, def.id);
      this.once = false;
      this.settledEmpty = false;
      this.current = null; // clip on the front video, null = empty
      this.still = false;
      this.front = 0;
      this.timer = null;
      this.swaps = 0;     // completed clip transitions (for inspection)
      this.loops = 0;     // loop crossfades of the same clip
      const [x, y, w, h] = def.rect;
      const el = (this.el = document.createElement('div'));
      el.className = 'slot';
      el.dataset.slot = def.id;
      Object.assign(el.style, { left: x + 'px', top: y + 'px', width: w + 'px', height: h + 'px' });
      const f = Math.round(def.feather * Math.min(w, h));
      const ramp = (dir) => `linear-gradient(${dir}, transparent 0, #000 ${f}px, #000 calc(100% - ${f}px), transparent 100%)`;
      const mask = `${ramp('to right')}, ${ramp('to bottom')}`;
      el.style.webkitMaskImage = mask; el.style.maskImage = mask;
      el.style.webkitMaskComposite = 'source-in'; el.style.maskComposite = 'intersect';
      this.vids = [0, 1].map(() => {
        const v = document.createElement('video');
        Object.assign(v, { muted: true, playsInline: true, preload: 'auto', loop: false, controls: false });
        v.setAttribute('muted', ''); v.setAttribute('playsinline', '');
        v.style.opacity = '0';
        el.appendChild(v);
        v.addEventListener('loadedmetadata', () => this.layout(v));
        return v;
      });
      this.begin();
    }

    get playbackAllowed() { return this.active && !this.reduced && !document.hidden; }

    // Position the video so sourceRect (video px) fills the slot (world px).
    layout(v) {
      const clip = v._clip;
      if (!clip || !v.videoWidth) return;
      const [, , w, h] = this.def.rect;
      const s = clip.sourceRect || [0, 0, v.videoWidth, v.videoHeight];
      const kx = w / s[2], ky = h / s[3];
      Object.assign(v.style, { width: v.videoWidth * kx + 'px', height: v.videoHeight * ky + 'px', left: -s[0] * kx + 'px', top: -s[1] * ky + 'px' });
    }

    wanted() {
      if (!this.request) return { clip: null, still: false };
      return resolveClip(this.clips, this.def.id, this.request.character, this.request.state);
    }

    // What the slot should show (null = empty). once: play a one-shot a single time, then fall to its `then` state.
    show(s, once = false) {
      const same = (!s && !this.request) || (s && this.request && s.character === this.request.character && s.state === this.request.state);
      if (same && !once) return;
      this.request = s; this.once = once; this.settledEmpty = false;
      if (!this.current || this.still || !this.playbackAllowed) this.begin();
    }

    setActive(on) {
      if (on === this.active) return;
      this.active = on;
      this.applyPlayback();
    }

    applyPlayback() {
      this.finishTransition();
      const v = this.vids[this.front];
      if (!this.current) return;
      if (this.playbackAllowed && !this.still) v.play().catch(() => {});
      else { v.pause(); try { v.currentTime = 0; } catch (e) {} } // park on the home frame
    }

    begin() {
      if (this.settledEmpty) return this.transitionTo(null, false);
      const w = this.wanted();
      this.transitionTo(w.clip, w.still);
    }

    transitionTo(clip, still) {
      this.finishTransition();
      const back = this.vids[1 - this.front], old = this.vids[this.front];
      const animate = !this.reduced;
      const wasShowing = !!this.current;
      if (clip) {
        const url = this.packUrl + clip.file;
        back._clip = clip;
        if (back._url !== url) { back._url = url; back.src = url; } else { try { back.currentTime = 0; } catch (e) {} }
        if (back.readyState >= 1) this.layout(back);
        try { back.currentTime = 0; } catch (e) {}
        back.style.transition = animate && wasShowing ? `opacity ${XFADE}s ease-in-out` : 'none';
        back.style.zIndex = '2'; old.style.zIndex = '1';
        if (this.playbackAllowed && !still) back.play().catch(() => {}); else back.pause();
        back.style.opacity = '1';
      } else {
        old.style.transition = animate ? `opacity ${XFADE}s ease-in-out` : 'none';
        old.style.opacity = '0';
      }
      const done = () => {
        this.timer = null;
        if (clip) {
          if (old !== back) { old.pause(); old.style.transition = 'none'; old.style.opacity = '0'; }
          this.front = 1 - this.front;
          if (this.current === clip) this.loops++;
        } else {
          old.pause();
        }
        this.current = clip; this.still = still; this.swaps++;
      };
      this._done = done;
      if (!animate || !wasShowing && !clip) done(); else this.timer = setTimeout(done, XFADE * 1000 + 20);
      if (!animate && clip) { /* done() already ran */ }
    }

    finishTransition() {
      if (!this.timer) return;
      clearTimeout(this.timer);
      this.timer = null;
      this._done();
    }

    // Called every frame for active slots: fires one crossfade length before the front clip ends.
    tick() {
      if (!this.current || this.still || this.timer || !this.playbackAllowed) return;
      const v = this.vids[this.front];
      if (!(v.duration > XFADE * 2)) return;
      if (v.ended || v.currentTime >= v.duration - XFADE) this.atBoundary();
    }

    atBoundary() {
      const cur = this.current;
      let w = this.wanted();
      if (this.once && !cur.loop && w.clip === cur) { // single play done: fall to `then`
        this.once = false;
        if (cur.then === 'none') this.request = null;
        else if (this.request) this.request = { character: this.request.character, state: cur.then || 'idle' };
        w = this.wanted();
      }
      if (w.clip === cur && !cur.loop && cur.then === 'none') { this.settledEmpty = true; return this.transitionTo(null, false); } // exit ends empty
      if (!this.request) return this.transitionTo(null, false);
      this.transitionTo(w.clip, w.still); // same clip = loop crossfade; one-shot still requested = replay
    }

    info() {
      const v = this.vids[this.front];
      return {
        id: this.def.id, request: this.request, clip: this.current ? this.current.file : null, still: this.still, active: this.active,
        playing: !!this.current && !v.paused && !v.ended, currentTime: +v.currentTime.toFixed(3), duration: v.duration || 0,
        swaps: this.swaps, loops: this.loops, readyState: v.readyState,
      };
    }
  }

  root.LobbySlots = { Slot, resolveClip, defaultShow, XFADE };
})(typeof window !== 'undefined' ? window : globalThis);
