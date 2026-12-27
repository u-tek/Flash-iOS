function duo12(host, B) {
  const CTX = [['chat', 'Chat'], ['site', 'Website'], ['pic', 'Picture'], ['comp', 'Companion'], ['jour', 'Journal'], ['file', 'File']], HW = 475.5, HH = 669, still = !!(window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches);
  host.innerHTML = `<div class="d12"><div class="d12t">${CTX.map((x) => `<button data-c="${x[0]}">${x[1]}</button>`).join('')}<span></span><button class="d12u" data-u></button></div><div class="d12s"><div class="dev"><div class="hb"></div><i class="shd6"></i><div class="leaf"><div class="lface lfr"></div><div class="lface lbk"></div></div><button class="gr12" aria-label="Fold"><i></i></button></div></div></div>`;
  const q = (s) => host.querySelector(s), dev = q('.dev'), hb = q('.hb'), leaf = q('.leaf'), fr = q('.lfr'), bk = q('.lbk'), gr = q('.gr12'), sh = q('.shd6'), ub = q('[data-u]');
  let rc, ro, ac, ao, k = 0, tgt = 0, own = 0, raf = 0, ctx = 'chat', moving = false, clone = null, ctick = 0;
  const api = () => (own ? ao : ac);
  // where the panel stands, from 0 (closed) to 1 (open). The right half never moves in the device
  function lay() {
    const c = Math.cos(Math.PI * k), tx = -HW / 4 * (1 + c); dev.style.transform = `translate3d(${tx}px,0,0)`; gr.style.transform = `translate3d(${HW + HW * c + (c > 0 ? 6 : -50) + (c > 0 ? 0 : 0)}px,0,0)`; gr.style.opacity = moving ? .5 : 1;
    if (!still) { leaf.style.transform = `rotateY(${-180 * k}deg)`; const s = Math.sin(Math.PI * k); sh.style.opacity = k < .5 ? .62 * (1 - k * .9) : .3 * s; bk.style.setProperty('--sh', (1 - k) * .9); }
  }
  function rest() {
    moving = false; cancelAnimationFrame(raf); raf = 0; k = tgt; lay(); if (own !== tgt) { const o = own; own = tgt; (tgt ? ao : ac).k.take((o ? ao : ac).k.give()); } leaf.style.display = tgt ? 'none' : ''; hb.style.display = tgt ? '' : 'none'; hb.classList.toggle('whole', !!tgt); sh.style.opacity = 0; if (clone) { bk.textContent = ''; clone = null; } ub.textContent = tgt ? 'Fold' : 'Unfold'; gr.setAttribute('aria-label', ub.textContent); rc.inert = !!tgt; ro.inert = !tgt;
  }
  // both halves of the big screen: the right one is the real page, the left one a still of it that turns with the panel
  function still2() { bk.textContent = ''; clone = ro.cloneNode(true); clone.inert = true; bk.append(clone); const a = [...ro.querySelectorAll('.sc,.plist,.hs,textarea')], b = [...clone.querySelectorAll('.sc,.plist,.hs,textarea')]; a.forEach((e, i) => { if (e.scrollTop) b[i].scrollTop = e.scrollTop; if (e.scrollLeft) b[i].scrollLeft = e.scrollLeft; if (e.value) b[i].value = e.value; }); const x = [...ro.querySelectorAll('canvas')], y = [...clone.querySelectorAll('canvas')]; x.forEach((e, i) => { try { y[i].getContext('2d').drawImage(e, 0, 0); } catch (_) {} }); const m = ro.querySelector('.ask input'), n = clone.querySelector('.ask input'); if (m && n) n.value = m.value; }
  function again() { if (!clone || ++ctick % 6) return; const a = ro.querySelector('.pl:not([hidden]) .live .body'), b = clone.querySelector('.pl:not([hidden]) .live .body'); if (a && b && a.childElementCount && a.textContent.length !== b.textContent.length) { b.innerHTML = a.innerHTML.replace(/class="w"/g, ''); const s = a.closest('.sc'), t = b.closest('.sc'); t.scrollTop = s.scrollTop; } }
  function start(to) {
    if (moving) return; moving = true; hb.style.display = leaf.style.display = ''; hb.classList.remove('whole'); rc.inert = ro.inert = false; const o = own; if (o) still2(); own = 1 - o; (o ? ac : ao).k.take((o ? ao : ac).k.give()); if (!o) still2();
  }
  function run(v) {
    let t0 = performance.now(); v = v || 0; const w = 2 * Math.PI / .62, z = .9; cancelAnimationFrame(raf); (function step(t) { let dt = Math.min(.032, Math.max(.001, (t - t0) / 1000)); t0 = t; for (let i = 0; i < 4; i++) { const h = dt / 4; v += (-(k - tgt) * w * w - v * 2 * z * w) * h; k += v * h; } if (k > 1) { k = 1; v = -v * .16; } if (k < 0) { k = 0; v = -v * .16; } again(); lay(); if (Math.abs(k - tgt) < .0015 && Math.abs(v) < .02) return rest(); raf = requestAnimationFrame(step); })(performance.now());
  }
  function to(t) { tgt = t; if (still) { if (own === t) return; moving = true; const o = t ? rc : ro; const a = dev.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 160, fill: 'forwards' }); a.onfinish = () => { start(t); own = t; k = t; rest(); leaf.style.transform = ''; a.cancel(); dev.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 220 }); }; moving = false; return; } start(t); run(0); }
  const SC = {
    chat: (a) => { const c = a.k.newChat('How does a heat pump work?'); a.k.ask1(c, 'How does a heat pump work?', null, null, { ...a.k.long(), ms: 150 }); setTimeout(() => a === api() && a.k.type('And in an old house w'), 350); },
    site: (a) => { a.go('chat:site', { quiet: 1 }); a.push('make:site'); setTimeout(() => a === api() && a.k.pick(a.k.by('site'), 'head'), 500); },
    pic: (a) => { a.go('create', { quiet: 1 }); a.push('pic:edit-dawn'); setTimeout(() => { if (a !== api()) return; const st = []; for (let i = 0; i < 26; i++) st.push([150 + Math.cos(i / 4) * 34, 108 + Math.sin(i / 4) * 40]); a.k.paint([{ w: 46, p: st }, { w: 46, p: [[142, 96], [158, 118]] }]); }, 560); },
    comp: (a) => { a.go('companions', { quiet: 1 }); a.push('talk:mara'); setTimeout(() => { if (a !== api()) return; a.k.say('Long day. How was yours?'); setTimeout(() => a === api() && a.k.type('Do you want to go for a w'), 300); }, 400); },
    jour: (a) => { a.go('journal', { quiet: 1 }); a.push('write'); setTimeout(() => a === api() && a.k.type('Walked home along the river instead of taking the tram. The light was still on in the workshop, and Jonas was ', a.k.node('write').querySelector('.wr')), 450); },
    file: (a) => { a.go('chat:lease', { quiet: 1 }); a.ACT.file('Lease.pdf:4'); }
  };
  function build(c) {
    ctx = c || ctx; if (ac) { ac.off(); ao.off(); } cancelAnimationFrame(raf); raf = 0; const base = JSON.parse(JSON.stringify(B)); const mkr = (n, box) => { box.textContent = ''; const z = KIN12[n], r = document.createElement('div'); r.className = 'app k-' + n; r.style.cssText = `width:${z.W}px;height:${z.H}px;--pw:${z.pw}px`; box.append(r); return r; };
    rc = mkr('cover', fr); ro = mkr('open', hb); ac = app12(rc, 'cover', Object.assign({ ...base }, KIN12.cover)); ao = app12(ro, 'open', Object.assign({ ...base }, KIN12.open, { second: true })); own = tgt = k = 0; clone = null; hb.style.display = leaf.style.display = ''; rest(); SC[ctx](ac); host.querySelectorAll('[data-c]').forEach((b) => b.setAttribute('aria-pressed', b.dataset.c === ctx));
  }
  host.addEventListener('click', (e) => { const b = e.target.closest('.d12t button'); if (!b) return; if (b.dataset.c) build(b.dataset.c); else to(1 - tgt); });
  // taken by its edge
  let d = null; const edge = (e) => { const r = q('.d12s').getBoundingClientRect(), z = r.width / q('.d12s').offsetWidth; return (e.clientX - r.left) / z - dev.offsetLeft; };
  gr.addEventListener('pointerdown', (e) => { e.preventDefault(); gr.setPointerCapture(e.pointerId); d = { x: edge(e), k, t: performance.now(), v: 0, m: 0 }; });
  gr.addEventListener('pointermove', (e) => { if (!d) return; const x = edge(e); if (!d.m && Math.abs(x - d.x) < 6) return; if (!d.m) { d.m = 1; if (still) return; cancelAnimationFrame(raf); if (!moving) start(); d.off = d.x - 356.6 * (1 + Math.cos(Math.PI * k)); } if (still) return; const kk = Math.acos(Math.max(-1, Math.min(1, (x - d.off) / 356.6 - 1))) / Math.PI, t = performance.now(), dt = Math.max(1, t - d.t); d.v = d.v * .6 + (kk - k) / dt * 1000 * .4; d.t = t; k = kk; again(); lay(); });
  const up = () => { if (!d) return; const m = d.m, v = d.v; d = null; if (!m || still) return to(1 - tgt); tgt = k + v * .18 > .5 ? 1 : 0; run(v); }; gr.addEventListener('pointerup', up); gr.addEventListener('pointercancel', up);
  build('chat'); return new Proxy({}, { get: (t, p) => (p === 'off' ? () => { cancelAnimationFrame(raf); ac.off(); ao.off(); } : p === 'duo' ? { to, build, get k() { return k; }, get own() { return own; }, get moving() { return moving; } } : api()[p]) });
}
