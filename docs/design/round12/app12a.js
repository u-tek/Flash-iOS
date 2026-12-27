// Round 12: one playable app. Springs are SwiftUI's (response, damping fraction); nothing runs while nothing moves.
const P12 = {
  menu: '<path d="M4 8.500h16M4 15.500h10"/>', back: '<path d="M15 5l-7 7 7 7"/>', right: '<path d="M9 5l7 7-7 7"/>', down: '<path d="M6 9l6 6 6-6"/>', plus: '<path d="M12 5v14M5 12h14"/>',
  up: '<path d="M12 19V5M5 12l7-7 7 7"/>', wave: '<path d="M4 10v4M8 7v10M12 4v16M16 7v10M20 10v4"/>', stop: '<rect x="7" y="7" width="10" height="10" rx="2.500" fill="currentColor"/>', mic: '<rect x="9" y="3.500" width="6" height="11" rx="3"/><path d="M5.500 11.500a6.500 6.500 0 0 0 13 0M12 18v2.500"/>',
  search: '<circle cx="11" cy="11" r="6"/><path d="M15.500 15.500L20 20"/>', close: '<path d="M6 6l12 12M18 6L6 18"/>', edit: '<path d="M12 5H6.500A1.500 1.500 0 0 0 5 6.500v11A1.500 1.500 0 0 0 6.500 19h11a1.500 1.500 0 0 0 1.500-1.500V12M10 14l1-3 7.500-7.500 2 2L13 13z"/>', check: '<path d="M5 12.500l5 5 9-11"/>',
  gear: '<circle cx="12" cy="12" r="3"/><path d="M12 3v3M12 18v3M3 12h3M18 12h3M5.600 5.600l2.100 2.100M16.300 16.300l2.100 2.100M18.400 5.600l-2.100 2.100M7.700 16.300l-2.100 2.100"/>', clock: '<path d="M4 12a8 8 0 1 0 2.400-5.700M4 4v4h4M12 8v4l3 2"/>', book: '<path d="M6 4.500h11a1.500 1.500 0 0 1 1.500 1.500v13.500H7A1.500 1.500 0 0 1 5.500 18V5A.5.5 0 0 1 6 4.500zM5.500 17.500A1.500 1.500 0 0 1 7 16.500h11.500M9 8.500h6"/>',
  heart: '<path d="M12 19.500C7 16 4 13 4 9.500A4 4 0 0 1 12 8a4 4 0 0 1 8 1.500c0 3.500-3 6.500-8 10z"/>', brush: '<path d="M20 4L10 14M9 14c-3 0-4 2-4 6 4 0 6-1 6-4z"/>', globe: '<circle cx="12" cy="12" r="8.500"/><path d="M15.500 8.500l-2 5-5 2 2-5z"/>', folder: '<path d="M3.500 6h6l2 2h9v11h-17z"/>', moon: '<path d="M19.500 14.500A8 8 0 0 1 9.500 4.500a8 8 0 1 0 10 10z"/>',
  mail: '<rect x="3.500" y="6" width="17" height="12.500" rx="2"/><path d="M4 7.500l8 6 8-6"/>', doc: '<path d="M7 3.500h7l4 4v13H7zM14 3.500v4h4M10 12h5M10 15.500h5"/>', term: '<rect x="3.500" y="5" width="17" height="14" rx="2.500"/><path d="M7.500 10l2.500 2-2.500 2M12.500 14.500h4"/>', map: '<path d="M9 5l6 2.500 5-2v13l-5 2-6-2.500-5 2v-13zM9 5v13M15 7.500v13"/>', drop: '<path d="M4 9c2-1.600 4-1.600 6 0s4 1.600 6 0 3-1.400 4-1M4 14c2-1.600 4-1.600 6 0s4 1.600 6 0 3-1.400 4-1M4 19c2-1.600 4-1.600 6 0s4 1.600 6 0 3-1.400 4-1"/>',
  chip: '<rect x="7" y="7" width="10" height="10" rx="2"/><path d="M10 4v3M14 4v3M10 17v3M14 17v3M4 10h3M4 14h3M17 10h3M17 14h3"/>', pot: '<path d="M4.500 10h15M6 10v6.500a2.500 2.500 0 0 0 2.500 2.500h7a2.500 2.500 0 0 0 2.500-2.500V10M9 7V5M12 7V4M15 7V5"/>', win: '<rect x="3.500" y="5" width="17" height="14" rx="2.500"/><path d="M3.500 9.500h17"/>', chat: '<path d="M5 5.500h14a1.500 1.500 0 0 1 1.500 1.500v8.500A1.500 1.500 0 0 1 19 17h-7l-4.500 3.500V17H5a1.500 1.500 0 0 1-1.500-1.500V7A1.500 1.500 0 0 1 5 5.500z"/>',
  pin: '<path d="M9 4h6l-1 6 3 3H7l3-3zM12 13v7"/>', box: '<path d="M4 5h16v4H4zM5.500 9v10h13V9M10 13h4"/>', trash: '<path d="M5 7h14M10 7V4.500h4V7M7 7l1 12.500h8L17 7"/>', share: '<path d="M12 15V4M8 7.500L12 4l4 3.500M6 11H5v9h14v-9h-1"/>', copy: '<rect x="8" y="8" width="11" height="12" rx="2"/><path d="M16 8V5a1 1 0 0 0-1-1H6a1 1 0 0 0-1 1v10a1 1 0 0 0 1 1h2"/>', redo: '<path d="M19 12a7 7 0 1 1-2.200-5.100M19 4v4h-4"/>',
  photo: '<rect x="4" y="5" width="16" height="14" rx="2.500"/><circle cx="9" cy="10" r="1.500"/><path d="M4.500 17l5-4.500 3.500 3 3-2.500 4 3.500"/>', cam: '<path d="M4.500 8h3l1.500-2.500h6L16.500 8h3v10.500h-15z"/><circle cx="12" cy="13" r="3.200"/>', scan: '<path d="M4 8V5.500A1.500 1.500 0 0 1 5.500 4H8M16 4h2.500A1.500 1.500 0 0 1 20 5.500V8M20 16v2.500a1.500 1.500 0 0 1-1.500 1.500H16M8 20H5.500A1.500 1.500 0 0 1 4 18.500V16M7 12h10"/>', play: '<path d="M8.500 5.500v13l10-6.500z" fill="currentColor"/>', phone: '<rect x="7" y="3.500" width="10" height="17" rx="2.500"/><path d="M11 17.500h2"/>', cloud: '<path d="M7.500 18.500a4 4 0 0 1-.500-8 5.500 5.500 0 0 1 10.500 1 3.500 3.500 0 0 1 0 7z"/>',
  quote: '<path d="M5 7h14M5 12h14M5 17h8"/>', split: '<rect x="4" y="5" width="16" height="14" rx="2.500"/><path d="M12 5v14"/>', side: '<rect x="4" y="5" width="16" height="14" rx="2.500"/><path d="M10 5v14"/>', call: '<path d="M6 4h3.500l1.500 4.500-2 1.500a11 11 0 0 0 5 5l1.500-2L20 14.500V18a2 2 0 0 1-2 2A14 14 0 0 1 4 6a2 2 0 0 1 2-2z"/>', cal: '<rect x="4" y="5.500" width="16" height="14.500" rx="2.500"/><path d="M4 10h16M8.500 3.500v4M15.500 3.500v4"/>', bell: '<path d="M6.500 16.500V11a5.500 5.500 0 0 1 11 0v5.500l1.500 1.500H5zM10.500 20.500h3"/>', sun: '<circle cx="12" cy="12" r="4"/><path d="M12 3v2.500M12 18.500V21M3 12h2.500M18.500 12H21M5.600 5.600l1.800 1.800M16.600 16.600l1.800 1.800M18.400 5.600l-1.800 1.800M7.400 16.600l-1.800 1.800"/>', code: '<path d="M8.500 8L4.500 12l4 4M15.500 8l4 4-4 4"/>', cast: '<path d="M7 9.500a5 5 0 0 1 10 0v5a5 5 0 0 1-10 0z"/>', link: '<path d="M10 14a4 4 0 0 0 6 .4l2.500-2.500a4 4 0 0 0-5.700-5.700L11.500 7.500M14 10a4 4 0 0 0-6-.4L5.500 12.100a4 4 0 0 0 5.700 5.700l1.300-1.300"/>', lang: '<path d="M4 6.500h9M8.500 4.500v2M11.500 6.500c-.8 3.500-3.500 6.500-7 8M6 9c1 2.500 3 4.500 5.500 5.500M12.500 20l4-9.500 4 9.500M14 17h5"/>', list: '<path d="M9 7h11M9 12h11M9 17h11M4.500 7h.01M4.500 12h.01M4.500 17h.01"/>', person: '<circle cx="12" cy="8.500" r="3.500"/><path d="M5 19.500c.8-3.500 3.500-5.500 7-5.500s6.200 2 7 5.500"/>'
};
const ico = (n, s, w) => `<svg width="${s || 20}" height="${s || 20}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="${w || 1.7}" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${P12[n] || ''}</svg>`;
const spr = (r, z) => ({ k: (2 * Math.PI / r) ** 2, c: 4 * Math.PI * z / r, id: r + '/' + z });
const SP = { page: spr(.42, .88), snap: spr(.34, .76), soft: spr(.46, 1), pop: spr(.38, .74), slow: spr(.7, .9) };
const E12 = {};
// a spring as a CSS curve, for what doesn't follow a finger
function curve(p) {
  if (E12[p.id]) return E12[p.id];
  let x = 0, v = 0, t = 0; const xs = [0], dt = 1 / 240;
  while (t < 2 && !(Math.abs(1 - x) < .002 && Math.abs(v) < .02)) { v += (p.k * (1 - x) - p.c * v) * dt; x += v * dt; t += dt; xs.push(x); }
  const n = 36, out = []; for (let i = 0; i <= n; i++) out.push(xs[Math.round(i / n * (xs.length - 1))].toFixed(4)); out[n] = '1';
  return (E12[p.id] = { easing: `linear(${out.join(',')})`, duration: t * 1000 });
}

function app12(root, K, D) {
  const W = D.W, H = D.H, open = K === 'open', cover = K === 'cover', esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/"/g, '&quot;');
  let still = false; const mq = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)');
  const setStill = () => { still = !!D.still || !!(mq && mq.matches); root.classList.toggle('still', still); }; setStill(); if (mq && mq.addEventListener) mq.addEventListener('change', setStill);
  root.style.setProperty('--snap', curve(SP.snap).easing); root.style.setProperty('--soft', curve(SP.soft).easing);
  const $ = (s, e) => (e || root).querySelector(s), $$ = (s, e) => [...(e || root).querySelectorAll(s)];
  const mk = (cls, html, par) => { const e = document.createElement('div'); e.className = cls; if (html) e.innerHTML = html; if (par) par.append(e); return e; };
  let dead = false; const timers = new Set();
  const after = (ms, f) => { const t = setTimeout(() => { timers.delete(t); if (!dead) f(); }, ms); timers.add(t); return t; };
  const scale = () => root.getBoundingClientRect().width / W || 1;
  const clamp = (v, a, b) => Math.min(b, Math.max(a, v)), lerp = (a, b, p) => a + (b - a) * p, rub = (d, m) => Math.sign(d) * m * (1 - 1 / (Math.abs(d) * .55 / m + 1));

  // ---- springs that follow a finger and can be caught
  const live = new Set(); let raf = 0, lt = 0;
  function loop(t) { const dt = Math.min(.034, (t - lt) / 1000 || .016); lt = t; for (const s of [...live]) s.tick(dt); raf = live.size && !dead ? requestAnimationFrame(loop) : 0; }
  class Sv {
    constructor(v, fn, eps) { this.v = this.t = v; this.s = 0; this.fn = fn; this.e = eps || .3; this.p = SP.page; }
    set(v) { this.v = this.t = v; this.s = 0; live.delete(this); this.fn(v); return this; }
    to(t, p, vel, done) { this.t = t; this.p = p || this.p; if (vel != null) this.s = vel; this.done = done; if (still) { this.v = t; this.s = 0; this.fn(t); if (done) done(); return this; } live.add(this); if (!raf) { lt = performance.now(); raf = requestAnimationFrame(loop); } return this; }
    tick(dt) { const n = Math.ceil(dt * 240), h = dt / n; for (let i = 0; i < n; i++) { this.s += (this.p.k * (this.t - this.v) - this.p.c * this.s) * h; this.v += this.s * h; }
      if (Math.abs(this.t - this.v) < this.e && Math.abs(this.s) < this.e * 12) { this.v = this.t; this.s = 0; live.delete(this); this.fn(this.v); const d = this.done; this.done = null; if (d) d(); } else this.fn(this.v); }
  }
  const anim = (el, fr, p, o) => { if (!el) return; const c = curve(p || SP.soft); if (still) fr = fr.map((f) => ({ opacity: f.opacity == null ? 1 : f.opacity })); return el.animate(fr, { easing: c.easing, duration: still ? 160 : c.duration, fill: 'both', ...o }); };
  // rows that change place slide there from where they were
  function flip(box, fn) {
    const at = {}, z = scale(); $$('[data-k]', box).forEach((e) => { at[e.dataset.k] = e.getBoundingClientRect(); }); fn();
    $$('[data-k]', box).forEach((e) => { const a = at[e.dataset.k], b = e.getBoundingClientRect(); if (!a) anim(e, [{ opacity: 0, transform: 'scale(.94)' }, { opacity: 1, transform: 'none' }], SP.soft, { fill: 'none' }); else if (Math.abs(a.top - b.top) + Math.abs(a.left - b.left) > 1) anim(e, [{ transform: `translate(${(a.left - b.left) / z}px,${(a.top - b.top) / z}px)` }, { transform: 'none' }], SP.page, { fill: 'none' }); });
  }

  // ---- what's in it
  const S = { place: 'home', stack: [], mode: 0, foc: false, tray: false, att: null, look: 0, q: '', find: '', folds: {}, side: true, setpage: 'models', who: 'mara', filt: 0, liv: null, tick: 0 };
  const UP = { 'edit-cut': { s: 'edit-cut', png: 1 } }, baseOf = (n) => (UP[n] ? UP[n].s : n), srcOf = (n) => `./${baseOf(n)}.${baseOf(n) === 'edit-cut' ? 'png' : 'jpg'}`;
  const PIC = (n) => { const u = UP[n]; return `<img alt="" src="${srcOf(n)}" style="background:url(${D.mini[baseOf(n)] || ''}) center/cover${u && u.z ? `;scale:${u.z};transform-origin:${u.o}` : ''}" draggable="false">`; };
  const MODES = [['Search', 'search'], ['Chat', 'chat'], ['Research', 'doc'], ['Picture', 'brush']];
  const MODELS = [['Qwen4 35B', 'phone', '11 tok/s', 'ok'], ['Studio PC', 'term', '64 tok/s', 'ok'], ['Claude Sonnet 5.6', 'cloud', '1.4¢', 'wk'], ['Apple Intelligence', 'phone', '30 tok/s', 'ok']];
  const C = D.chats, by = (id) => C.find((c) => c.id === id);
  const SET = { model: 0, 'model.thinking': 1, 'look.scheme': 2, 'look.colour': 0, 'look.size': 2, 'look.font': 0, 'look.messages': 0, 'tools.search': 0, 'dev.io': 0, 'model.context': 2, voice: 0, engine: 0, 'create.model': 0, 'model.pc.off': 0, 'journal.model': 0 };
  D.index.forEach((s) => { if (s.c[0] === 'sw') SET[s.id] = s.on; });
  Object.assign(SET, { 'model.pc': true, 'answers.ahead': true, 'look.glow': true, 'privacy': true });
  const OPT = { 'model.default': MODELS.map((m) => m[0]), 'model.thinking': ['Off', 'Low', 'Med', 'High'], 'look.scheme': ['Auto', 'Light', 'Dark'], 'look.size': ['S', 'M', 'L', 'XL'], 'look.font': ['Standard', 'Rounded', 'Mono'], 'look.messages': ['Title', 'Bubble', 'Plain'], 'tools.search': ['DuckDuckGo', 'Brave', 'Tavily'], 'dev.io': ['Off', '2', '4', '8'], 'model.context': ['8K', '16K', '32K', '64K'], 'create.model': ['Z-Image', 'MOSS', 'Playground'], 'model.pc.off': ['Qwen4 35B', 'Apple'], 'journal.model': ['Qwen4 35B', 'Apple'] };
  const TINT = [['#2ED3C6', '#2E6BFF'], ['#8CCBF5', '#4A86DC'], ['#5BE38A', '#12A89C'], ['#FFC24D', '#FF7A3D'], ['#FF8A5C', '#FF4FA3'], ['#A9AEBD', '#666D80']];
  const GL = { reading: ['#FF4FA3', '#FF8A5C'], thinking: ['#2E6BFF', '#7CC4FF'], writing: ['#2ED3C6', '#5BE38A'], research: ['#FF4FA3', '#FF8A5C'], image: ['#FFC24D', '#FF4FA3'], voice: ['#7CC4FF', '#2ED3C6'] };

  // ---- the frame
  root.innerHTML = `<aside class="panel" aria-label="Chats"></aside><main class="page"><div class="places"></div><div class="fade"></div><div class="light" aria-hidden="true"><div class="lf">${['rest', ...Object.keys(GL)].map((k) => `<div class="fd" data-g="${k}"><i></i><i></i><i></i></div>`).join('')}</div></div>
    <div class="askw"><div class="hits"></div><div class="ask glass" data-ask><div class="tr"><div class="hs">${['dawn', 'face-mara-city', 'lake', 'dunes', 'night'].map((p) => `<button class="pr" data-a="attach:${p}" aria-label="Photo">${PIC(p)}</button>`).join('')}</div><div class="g5">${[['photo', 'Photos'], ['cam', 'Camera'], ['folder', 'Files'], ['scan', 'Scan'], ['mic', 'Audio']].map((x) => `<button class="pr" data-a="${{ folder: 'pick0', mic: 'recgo' }[x[0]] || 'say:' + x[1] + ' opens here'}">${ico(x[0], 21)}${x[1]}</button>`).join('')}</div></div><div class="att" hidden></div>
      <div class="ain"><input aria-label="Ask" enterkeyhint="send" autocomplete="off"></div><div class="abar"><button class="rnd pr plus" data-a="tray" aria-label="Add">${ico('plus', 22, 1.8)}</button><div class="lens" data-scrub="lens" role="group" aria-label="Mode"><div class="bl"></div>${MODES.map((m, i) => `<button data-a="mode:${i}" aria-label="${m[0]}">${ico(m[1], 18, 1.9)}<span>${m[0]}</span></button>`).join('')}</div><span class="gap"></span><button class="rnd pr" data-a="voice" aria-label="Dictate">${ico('mic', 20)}</button><button class="rnd go pr" data-a="go" aria-label="Voice mode"><svg class="pg" viewBox="0 0 50 50"><circle cx="25" cy="25" r="23.5"/></svg><span class="g on" data-i="wave">${ico('wave', 20, 2)}</span><span class="g" data-i="up">${ico('up', 20, 2.2)}</span><span class="g" data-i="stop">${ico('stop', 22)}</span><span class="g" data-i="call">${ico('call', 20)}</span></button></div></div></div>
    <div class="veil" data-a="panel:0" role="button" aria-label="Close"></div></main>${open ? '<div class="side"></div><div class="grip" data-grip aria-label="Resize the list"></div><nav class="rail" data-scrub="rail" aria-label="Pages"></nav>' : ''}
    <div class="dim" data-a="shut"></div><div class="over"></div><div class="toast" role="status"></div><div class="st" aria-hidden="true">${D.status}</div>`;
  const panel = $('.panel'), page = $('.page'), places = $('.places'), veil = $('.veil'), askw = $('.askw'), ask = $('.ask'), inp = $('.ain input'), over = $('.over'), dim = $('.dim'), hits = $('.hits'), lf = $('.lf'), light = $('.light'), side = $('.side'), grip = $('.grip'), toast = $('.toast'), rail = $('.rail');
  const spot = (c, k) => { const n = parseInt(c.slice(1), 16), r = (a) => `rgba(${n >> 16},${n >> 8 & 255},${n & 255},${(a * k).toFixed(3)})`; return `radial-gradient(closest-side,${r(.95)} 0%,${r(.72)} 28%,${r(.36)} 52%,${r(.1)} 76%,${r(0)} 100%)`; };
  const paintGlow = (k, g) => { const i = $$(`.fd[data-g=${k}] i`); i[0].style.background = spot(g[1], .7); i[1].style.background = spot(g[0], 1); i[2].style.background = spot(g[1], 1); };
  Object.keys(GL).forEach((k) => paintGlow(k, GL[k]));
  const tint = () => { const g = TINT[SET['look.colour']]; paintGlow('rest', g); root.style.setProperty('--ga', g[0]); root.style.setProperty('--gb', g[1]); light.style.opacity = SET['look.glow'] ? '' : '0'; };
  let glow = ''; const setLight = (k, sway) => { if (k !== glow) { glow = k; $$('.fd').forEach((f) => f.classList.toggle('on', f.dataset.g === k)); } light.classList.toggle('sway', !!sway && !still); };
  // the light is one layer that's moved, never drawn again: across, up, and how tall
  const L = { x: 0, y: 0, s: 1 }, lp = () => { lf.style.transform = `translate3d(${L.x.toFixed(1)}px,${(-L.y).toFixed(1)}px,0) scaleY(${L.s.toFixed(3)})`; };
  const LX = new Sv(0, (v) => { L.x = v; lp(); }), LY = new Sv(0, (v) => { L.y = v; lp(); }), LS = new Sv(1, (v) => { L.s = v; lp(); }, .002);
  const bloom = (k) => { LS.to(LS.t, SP.slow, k || 4); };
  const restLight = () => { const m = S.mode; setLight(D.lens[cur().split(':')[0]] === false ? 'rest' : m === 2 ? 'research' : m === 3 ? 'image' : 'rest', false); };

  // ---- places and what opens inside them
  const nodes = {}; const cur = () => (S.stack.length ? S.stack[S.stack.length - 1].id : S.place);
  const node = (id) => nodes[id] || (nodes[id] = Object.assign(mk('pl', '', places), { hidden: true }));
  const hdr = (o) => `<div class="hd">${o.left === 'back' ? `<button class="rnd glass pr l" data-a="pop" aria-label="Back">${ico('back', 20, 2)}</button>` : open ? `<button class="rnd glass pr l sidebtn" data-a="sideon" aria-label="Show the list">${ico('side', 20)}</button>` : `<button class="rnd glass pr l" data-a="panel:1" aria-label="Chats and pages" style="position:absolute">${ico('menu', 21, 1.9)}${waiting() ? '<i class="dot" style="position:absolute;right:10px;top:10px;--c:var(--ok)"></i>' : ''}</button>`}<div class="m">${o.mid || ''}</div><div class="r">${o.right || ''}</div></div>`;
  const waiting = () => C.some((c) => c.st === 'new' || c.st === 'ask');
  const mpill = () => { const m = MODELS[SET.model]; return `<button class="mp glass pr" data-a="modelpop" aria-label="Model: ${m[0]}"><i class="dot" style="--c:var(--${m[3]})"></i><span class="ell">${m[0]}</span></button>`; };
  const newbtn = `<button class="rnd glass pr" data-a="new" aria-label="New chat">${ico('edit', 20)}</button>`;
  function fill(id) {
    const n = node(id), v = V(id), o = $('.sc', n), y = o ? o.scrollTop : 0; n.classList.toggle('det', !!v.det);
    n.innerHTML = (v.hd == null ? '' : v.hd) + `${v.raw != null ? v.raw : `<div class="sc" ${v.pull ? 'data-pull' : ''}>${v.body}</div>`}` + (v.top || '');
    const s = $('.sc', n); if (!s) { if (v.on) v.on(n); return n; } s.scrollTop = v.end ? 1e6 : y; n._end = !!v.end && n.hidden; const b = $('.hd .m b.wait', n); const hh = $('.h1', s); if (b) s.addEventListener('scroll', () => { const y1 = s.scrollTop; b.classList.toggle('wait', y1 < 34); n.classList.toggle('stuck', y1 > 34); if (hh) hh.style.opacity = clamp(1 - y1 / 40, 0, 1); }, { passive: true });
    if (v.on) v.on(n); return n;
  }
  const pw = () => (open ? W - SW.t - DK.t : W);
  const show = (n, z) => { n.hidden = false; if (n._end) { n._end = false; const s = $('.sc', n); if (s) s.scrollTop = 1e6; } n.style.zIndex = z || 1; n.style.transform = ''; n.style.opacity = ''; n.style.clipPath = ''; n.getAnimations().forEach((a) => a.cancel()); };
  const hide = (n) => { n.hidden = true; n.style.transform = ''; n.style.clipPath = ''; };
    function go(id, o) {
    o = o || {}; closeOver(); blur(); const was = cur(), a = node(was); if (was === id && !o.force) { if (!open) PX.to(0, SP.page); return; }
    endSwitch(); S.stack.forEach((l) => { live.delete(l.sv); node(l.id)._l = null; if (l.src) l.src.style.visibility = ''; }); S.stack = []; S.place = id; if (id.startsWith('chat:')) seen(id.slice(5)); const b = fill(id);
    Object.keys(nodes).forEach((k) => { if (nodes[k] !== a && nodes[k] !== b) hide(nodes[k]); }); show(b, 3); if (a !== b) a.style.zIndex = 2;
    if (!open && PX.v > 8) { if (a !== b) hide(a); PX.to(0, SP.page); anim(b, [{ opacity: .2 }, { opacity: 1 }], SP.soft, { fill: 'none' }); }
    else if (o.quiet) { if (a !== b) hide(a); }
    else { anim(b, [{ opacity: 0, transform: 'translateY(22px) scale(.985)' }, { opacity: 1, transform: 'none' }], SP.page, { fill: 'none' }); after(340, () => { if (a !== b && node(cur()) !== a) hide(a); }); }
    changed();
  }
  function changed() { askFor(); if (open) { EXT.changed.forEach((f) => f()); sideFor(); railAt(); } else list(); restLight(); if (S.run) runLight(); }
  // a page slides in from the right, or grows out of what was tapped
  function push(id, src) {
    closeOver(); blur(); const under = node(cur()); if (node(id)._l) node(id)._l.end(); const n = fill(id), l = { id, src, zoom: !!src }; n._l = l; l.end = () => { live.delete(l.sv); hide(n); n._l = null; under.style.transform = ''; under.style.opacity = ''; if (l.src) l.src.style.visibility = ''; }; S.stack.push(l); show(n, 12 + S.stack.length);
    if (src) { l.r = rel(src); l.gh = mk('ghost', '', n); l.gh.style.cssText = 'position:absolute;left:0;top:0;width:100%;pointer-events:none;overflow:hidden;z-index:40;border-radius:0'; const im = $('img', src); if (src.matches('.win,.mp')) l.gh.style.background = 'none'; else if (im) { const c = im.cloneNode(); c.style.cssText = `width:${pw()}px;height:${pw() * l.r.h / l.r.w}px`; l.gh.append(c); } else l.gh.style.background = 'var(--sf)'; src.style.visibility = 'hidden'; }
    l.x = 0; l.y = 0; l.sv = new Sv(0, (p) => layer(l, n, under, p), .001); l.sv.fn(0); l.sv.to(1, src ? spr(.44, .84) : SP.page, null, () => { if (l.gh) l.gh.style.opacity = 0; });
    askFor(); restLight();
  }
  function layer(l, n, under, p) {
    const w = pw();
    if (!l.zoom) { n.style.transform = `translate3d(${(1 - p) * w}px,0,0)`; under.style.transform = `translate3d(${-p * w * .26}px,0,0)`; return; }
    const r = l.r, q = Math.max(0, p), ww = lerp(r.w, w, q), s = ww / w, hh = lerp(r.h, H, Math.min(1, q));
    n.style.transformOrigin = '0 0'; n.style.transform = `translate3d(${lerp(r.x, 0, q) + l.x}px,${lerp(r.y, 0, q) + l.y}px,0) scale(${s})`; n.style.clipPath = `inset(0 0 ${Math.max(0, H - hh / s)}px 0 round ${lerp(26, 40, q) / s}px)`; l.gh.style.opacity = clamp(1.25 - q * 2.2, 0, 1);
    under.style.transform = `scale(${1 - clamp(q, 0, 1) * .05})`; under.style.opacity = 1 - clamp(q, 0, 1) * .35;
  }
  function pop(vel) {
    const l = S.stack[S.stack.length - 1]; if (!l) return; closeOver(); blur(); S.stack.pop(); const n = node(l.id), under = node(cur()); under.hidden = false;
    const done = l.end;
    if (l.zoom) { const lx = l.x, ly = l.y, p0 = l.sv.v; const f = l.sv.fn; l.sv.fn = (p) => { const k = p0 ? clamp(p / p0, 0, 1) : 0; l.x = lx * k; l.y = ly * k; f(p); }; }
    l.sv.to(0, l.zoom ? spr(.4, .86) : SP.page, vel, done); askFor(); restLight(); if (S.dirty) { S.dirty = false; refill(cur()); }
  }
  const refill = (id) => { const n = nodes[id]; if (n) { const h = n.hidden, tr = n.style.transform; fill(id); n.hidden = h; n.style.transform = tr; } };
  const rel = (e, to) => { const r = e.getBoundingClientRect(), p = (to || page).getBoundingClientRect(), z = scale(); return { x: (r.left - p.left) / z, y: (r.top - p.top) / z, w: r.width / z, h: r.height / z }; };

  // ---- the panel under your thumb (phones) and the list beside the page (Duo unfolded)
  const PW = D.pw, PX = new Sv(0, (v) => { const p = clamp(v / PW, 0, 1.1); page.style.transform = `translate3d(${v}px,0,0)`; page.classList.toggle('off', v > .5); veil.style.opacity = clamp(p, 0, 1); veil.style.pointerEvents = v > 40 ? 'auto' : 'none'; panel.style.visibility = v > .5 ? 'visible' : 'hidden'; panel.style.transform = `translate3d(${(p - 1) * 70}px,0,0)`; panel.style.opacity = clamp(.25 + p, 0, 1); });
  const setSide = (v) => { side.style.width = '340px'; side.style.transform = `translate3d(${v - 340}px,0,0)`; page.style.left = Math.max(0, v) + 'px'; grip.style.left = v + 'px'; grip.style.display = sideId() ? '' : 'none'; root.classList.toggle('noside', v < 60); root.classList.toggle('hasbtn', v < 60 && !!sideId()); $$('.sidebtn').forEach((b) => { b.hidden = !(v < 60 && sideId()); }); };
  const SW = new Sv(0, (v) => { if (open) setSide(v); });
  const sideId = () => ({ home: 'chats', chat: 'chats', settings: 'settings', companions: 'companions', journal: 'journal' })[S.place.split(':')[0]];
  let sideWas = '';
  function sideFor(force) {
    const id = sideId(); if (id && (id !== sideWas || force)) { const y = sideWas === id ? $('.plist', side).scrollTop : 0; side.innerHTML = SIDE[id](); $('.plist', side).scrollTop = y; if (id !== sideWas) anim($('.plist', side), [{ opacity: 0, transform: 'translateX(-18px)' }, { opacity: 1, transform: 'none' }], SP.page, { fill: 'none' }); sideWas = id; }
    else if (id === 'chats') list(); SW.to(id && S.side && !S.docked && !S.wide ? 340 : 0, SP.page); setSide(SW.v);
  }
  const box = () => (open ? (sideWas === 'chats' ? $('.clist', side) : null) : $('.clist', panel));
  function list(move) { const b = box(); if (!b) return; const f = () => { b.innerHTML = rows(); }; if (move) flip(b, f); else f(); if (!open) { const g = $('.gr6', panel); if (g) g.outerHTML = tiles6(); } $$('.hd .l[data-a="panel:1"] .dot').forEach((d) => { d.hidden = !waiting(); }); }

  // ---- a chat's row
  const ring = (c) => { const p = (c.st === 'work' || c.st === 'err') && c.p != null; if (!p && c.st !== 'busy') return ''; const len = 158; return `<svg class="rg" viewBox="0 0 50 50"><rect class="z" x="2" y="2" width="46" height="46" rx="15"/><rect class="a" x="2" y="2" width="46" height="46" rx="15" pathLength="158" stroke-dasharray="${p ? len : '40 118'}" stroke-dashoffset="${p ? len * (1 - c.p) : 0}"/></svg>`; };
  const tile = (c) => `<span class="tile${c.st === 'busy' ? ' busy' : ''}">${c.pic ? PIC(c.pic) : c.site ? `<span class="sth0" style="background:${TH[siteP(c.site).th][0]}">${wpic(siteP(c.site).pic || 'loaf')}</span>` : ico(c.ic, 21)}${ring(c)}${c.st === 'new' || c.st === 'ask' || c.st === 'err' ? `<i class="bd" style="--c:var(--${c.st === 'new' ? 'ok' : 'am'})"></i>` : ''}</span>`;
  const crow = (c, o) => `<div class="row" data-k="c-${c.id}" data-row="${c.id}"><div class="acts l"><button class="pill" data-a="pin:${c.id}">${c.pin ? 'Unpin' : 'Pin'}</button></div><div class="acts r"><button class="pill q" data-a="del:${c.id}">Delete</button><button class="pill" data-a="arch:${c.id}">${c.g === 'arch' || c.g === 'later' ? 'Put back' : 'Archive'}</button></div><div class="rb"><button class="rl pr ${c.st || ''}${S.place === 'chat:' + c.id ? ' cur' : ''}" data-a="chat:${c.id}" data-hold="${c.id}">${tile(c)}<span class="tx"><b class="ell">${esc(c.t)}</b><i class="ell num">${o && o.mark ? o.mark : esc(c.line)}</i></span><span class="mt num">${c.at}</span></button>${c.st === 'ask' ? `<div class="inl"><button class="pill pr" data-a="approve:${c.id}">Send</button><button class="pill q pr" data-a="deny:${c.id}">Not now</button></div>` : ''}</div></div>`;
  const grp = (c) => (c.g === 'later' || c.g === 'arch' ? c.g : c.st ? 'now' : c.pin ? 'pin' : c.proj ? 'proj' : c.g);
  const foldg = (g, n, l, tl) => `<div data-k="g-${g}" data-fold="${g}" class="${S.folds[g] ? 'open' : ''}" ${tl ? '' : 'style="margin-top:14px"'}>${tl ? `<button class="rl pr" data-a="fold" style="margin:0 -10px;width:calc(100% + 20px)"><span class="tile">${ico('folder', 21)}</span><span class="tx"><b class="ell">${n}</b><i class="num">${l.length}</i></span><span class="chv">${ico('right', 15, 2.2)}</span></button>` : `<button class="sr" data-a="fold"><span class="ell b6">${n}</span><span class="v num">${l.length}</span><span class="chv">${ico('right', 15, 2.2)}</span></button>`}<div class="fold"><div>${l.map((c) => crow(c)).join('')}</div></div></div>`;
  const NAMES = { now: 'Now', pin: 'Pinned', today: 'Today', yest: 'Yesterday', dec: 'December' };
  function rows() {
    if (S.find) return found();
    let h = ''; Object.keys(NAMES).forEach((g) => { const l = C.filter((c) => grp(c) === g); if (l.length) h += `<div class="gh" data-k="g-${g}">${NAMES[g]}</div>` + l.map((c) => crow(c)).join(''); if (g === 'pin') { const pj = C.filter((c) => grp(c) === 'proj'), ns = [...new Set(pj.map((c) => c.proj))]; if (ns.length) h += `<div class="gh" data-k="g-proj">Projects</div>` + ns.map((n) => foldg('proj-' + n, n, pj.filter((c) => c.proj === n), 1)).join(''); } });
    [['later', 'Later'], ['arch', 'Archive']].forEach(([g, n]) => { const l = C.filter((c) => c.g === g); if (l.length) h += foldg(g, n, l); });
    return h || EXT.none.chats;
  }
  const hl = (s, q) => { const i = s.toLowerCase().indexOf(q.toLowerCase()); if (i < 0) return ''; const a = Math.max(0, i - 18); return (a ? '…' : '') + esc(s.slice(a, i)) + '<mark>' + esc(s.slice(i, i + q.length)) + '</mark>' + esc(s.slice(i + q.length, i + 60)); };
  function found() {
    const q = S.find, cs = C.map((c) => { const all = [c.t, c.line, ...c.turns.flatMap((t) => [t.q, ...(t.a || [])])]; const m = all.map((x) => hl(x, q)).find(Boolean); return m && { c, m }; }).filter(Boolean).slice(0, 6), st = find(q).slice(0, 4), pl = Object.keys(PL).filter((k) => PL[k][0].toLowerCase().startsWith(q.toLowerCase()));
    return (cs.length ? `<div class="gh" data-k="f-c">Chats</div>` + cs.map((x) => crow(x.c, { mark: x.m })).join('') : '') + (pl.length ? pl.map((k) => `<button class="hit pr" data-k="p-${k}" data-a="place:${k}" style="padding:0 4px">${ico(PL[k][1], 21)}<span class="b6">${PL[k][0]}</span></button>`).join('') : '') + (st.length ? `<div class="gh" data-k="f-s">Settings</div>` + st.map((s) => res(s)).join('') : '') || `<p class="t2" style="padding:30px 0;text-align:center">Nothing for “${esc(q)}”</p>`;
  }
  const PL = { journal: ['Journal', 'book'], companions: ['Companions', 'heart'], create: ['Create', 'brush'], files: ['Files', 'folder'], browser: ['Browser', 'globe'], tonight: ['Tonight', 'moon'] };
  function tiles6() {
    const x = { journal: cover ? ico('book', 21) : `<span class="wk7">${[.3, .8, .55, 1, .2, .7, .9].map((o) => `<i style="opacity:${o}"></i>`).join('')}</span>`, companions: `<span class="fcs">${['mara', 'theo', 'june'].map((n) => PIC('face-' + n + '-1')).join('')}</span>`, create: ico('brush', 21), files: ico('folder', 21), browser: ico('globe', 21), tonight: `<span style="display:flex;justify-content:space-between;align-items:center">${ico('moon', 21)}<b class="num" style="font-weight:600">2</b></span>` };
    return `<div class="gr6">${Object.keys(PL).map((k) => `<button class="pt pr ${S.place.split(':')[0] === k ? 'cur' : ''} ${k === 'create' ? 'pic' : ''}" data-a="place:${k}">${k === 'create' ? PIC('dawn') : ''}${x[k]}<span>${PL[k][0]}</span></button>`).join('')}</div>`;
  }
  const sfield = (ph, v) => `<label class="sf">${ico('search', 19, 2)}<input data-find="${v}" placeholder="${ph}" aria-label="${ph}" autocomplete="off"></label>`;
  const foot = `<div class="pbot"><button class="rnd glass pr" data-a="place:settings" aria-label="Settings" style="width:54px;height:54px">${ico('gear', 23)}</button><button class="newb pr" data-a="new">${ico('edit', 20)}New chat</button></div>`;
  if (!open) panel.innerHTML = `<div class="ptop">${sfield('Search', 'chats')}</div><div class="plist"><div class="gone">${tiles6()}</div><div class="clist">${rows()}</div></div>${foot}`;
  const sideHead = (t, r) => `<div class="ptop" style="padding:26px 20px 10px 34px;display:flex;align-items:center;min-height:80px"><b class="b6" style="font-size:24px;flex:1;letter-spacing:-.02em">${t}</b>${r || ''}</div>`;
  const SIDE = {
    chats: () => `<div class="ptop" style="padding:26px 20px 10px 34px">${sfield('Search', 'chats')}</div><div class="plist" style="padding:84px 20px 30px 34px"><div class="clist">${rows()}</div></div>`,
    settings: () => `<div class="ptop" style="padding:26px 20px 10px 34px">${sfield('Search settings', 'set')}</div><div class="plist" style="padding:88px 20px 30px 34px"><div class="setl">${S.sq ? results() : settingsMain()}</div></div>`,
    companions: () => sideHead('Companions') + `<div class="plist" style="padding:88px 20px 30px 34px">${people()}</div>`,
    journal: () => sideHead('Journal', `<button class="rnd pr" data-a="write" aria-label="Write">${ico('edit', 20)}</button>`) + `<div class="plist" style="padding:78px 20px 30px 34px">${entries()}</div>`
  };
