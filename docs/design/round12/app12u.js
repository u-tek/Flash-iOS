  // ==== handing over between the two screens: whatever you were in the middle of goes along
  { const NO = new Set(['place', 'stack', 'run', 'undo', 'docked', 'wide', 'who']);
    const anch = () => { const s = $('.sc', node(cur())); if (!s) return null; const l = $$('.turn>*,.rw>*,.talk>*', s), hh = 70; if (s.scrollHeight - s.scrollTop - s.clientHeight < 60) return { end: 1 }; const i = l.findIndex((e) => { const r = rel(e, s); return r.h && r.y + r.h > hh; }); return i < 0 ? null : { i, y: rel(l[i], s).y - hh, top: s.scrollTop < 4 }; };
    const toAnch = (a) => { const s = $('.sc', node(cur())); if (!a || !s) return; if (a.end) { s.scrollTop = 1e6; return; } if (a.top) { s.scrollTop = 0; return; } const e = $$('.turn>*,.rw>*,.talk>*', s)[a.i]; if (e) s.scrollTop += rel(e, s).y - 70 - a.y; };
    EXT.k.give = () => {
      const f = document.activeElement, wr = $('.wr', node(cur())), o = { place: S.place, ids: S.stack.map((l) => l.id), set: { ...SET }, models: MODELS.map((m) => [...m]), who: S.who, v: inp.value, foc: f === inp ? 1 : wr && f === wr ? 2 : 0, sel: f === inp || f === wr ? [f.selectionStart, f.selectionEnd] : null, wr: wr && wr.value, wt: wr && wr.scrollTop, s: {}, pt: PT && S.tool === 'paint' ? PT.l : null, cvs: CVS, at: anch(), bs: BS && BS.k, dock: open && S.docked && !BS ? S.place.slice(5) : '' };
      Object.keys(S).forEach((k) => { const v = S[k]; if (!NO.has(k) && typeof v !== 'function' && !(v instanceof Node)) o.s[k] = v; });
      const r = S.run; if (r && !r.ext) { o.run = r; S.run = null; restLight(); LS.to(1, SP.slow); } const p = D.people[S.who]; if (p && p.ty && (cur().startsWith('talk:') || cur() === 'companions')) { o.ty = p.ty; p.ty = null; $$('.dots', node(cur())).forEach((d) => d.remove()); }
      if (RS.on) { o.rs = { ...RS }; RS.on = 0; } o.fa = S.fa; if (f && root.contains(f)) f.blur(); closeOver(); return o;
    };
    EXT.k.take = (o) => {
      closeOver(); S.run = null; Object.assign(SET, o.set); MODELS.splice(0, MODELS.length, ...o.models); Object.assign(S, o.s); S.who = o.who; S.side = true; if (o.cvs !== CVS) CVS.splice(0, CVS.length, ...o.cvs); let place = o.place, ids = [...o.ids]; BS = null;
      if (open) { S.shut = ''; const l = ids[ids.length - 1] || ''; if (l.startsWith('make:')) { place = 'chat:' + l.slice(5); ids = ids.slice(0, -1).filter((x) => x !== place); } if (l.startsWith('talk:')) { place = 'companions'; ids.pop(); } if (/^(file|rec|srcp):/.test(l) && place.startsWith('chat:') && !(by(place.slice(5)) || {}).site) { ids.pop(); BS = { k: l, on: place }; } }
      else { if (place === 'companions' && !ids.length) ids = ['talk:' + S.who]; if (o.dock) ids.push('make:' + o.dock); if (o.bs) ids.push(o.bs); }
      const bk = BS && BS.k; go(place, { quiet: 1, force: 1 }); ids.forEach((id) => { push(id); const l = S.stack[S.stack.length - 1]; l.sv.set(1); l.sv.t = 1; l.sv.fn(1); }); if (bk) { BS = null; beside(bk); }
      changed(); if (open) { SW.set(SW.t); setSide(SW.v); DK.set(DK.t); DK.fn(DK.t); } S.fa = o.fa || null; inp.value = o.v || ''; ask.classList.toggle('typed', !!o.v); if (o.s.att) attach(o.s.att); pillNow(); goIcon(); const wr = $('.wr', node(cur())); if (wr && o.wr != null) { wr.value = o.wr; wr.scrollTop = o.wt || 0; }
      S.tool = o.s.tool || ''; if (S.tool && onPic()) { hit(); if (S.tool === 'paint' && !$('.mask', node(cur()))) toolOn(true); if (o.pt && PT) { PT.l = o.pt; paintAllS(); } } toAnch(o.at); { const c = siteNow(); if (c && c.site.sel) pick(c, c.site.sel); }
      if (o.run && o.run.t.live) { S.run = { ...o.run }; const { c, t } = o.run; LS.to(1.2, SP.slow); runLight(); goIcon(); if (!t.at) stepAt(c, 600, () => write(c, t)); else write(c, t); } if (o.ty) typing(S.who, o.ty, 1100);
      if (o.rs) { Object.assign(RS, o.rs, { on: 0 }); EXT.act.rplay(); }
      const e = o.foc === 1 ? inp : o.foc === 2 ? wr : null; if (e) { e.focus({ preventScroll: true }); if (o.sel) e.setSelectionRange(o.sel[0], o.sel[1]); } hit(); $$('.pl:not([hidden]),.askw,.ask,.att span,.clist>*', root).forEach((x) => x.getAnimations().forEach((a) => { try { a.finish(); } catch (_) {} }));
    };
    Object.assign(EXT.k, { newChat, ask1, pick, typing, say, long: () => ({ lead: D.long[0], a: D.long.slice(1) }), type: (v, el) => { el = el || inp; el.focus({ preventScroll: true }); el.value = v; el.setSelectionRange(v.length, v.length); goIcon(); hit(); }, paint: (l) => { S.tool = 'paint'; hit(); toolOn(); PT.l = l; paintAllS(); }, node, cur });
  }
