function states12(host, B) {
  const L = [['first', 'No chats yet'], ['nomodel', 'No model yet'], ['offline', 'No internet'], ['nomem', 'Not enough memory'], ['dlstop', 'Download stopped'], ['cut', 'Reply cut off'], ['pcoff', 'PC switched off']], M = [['launch', 'First launch'], ['m-model', 'Model downloaded'], ['m-job', 'Research done'], ['m-pic', 'First picture'], ['m-days', 'Days in a row']];
  let k = 'slab', st = 'first', th = 'dark', still = !!(window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches), api = null;
  const row = (x) => `<button data-st="${x[0]}">${x[1]}</button>`, sg = (n, l) => `<div class="s12g" data-g="${n}">${l.map((x) => `<button data-v="${x[0]}">${x[1]}</button>`).join('')}</div>`;
  host.innerHTML = `<div class="s12"><div class="s12c"><div class="s12l"><b>Errors and empty</b>${L.map(row).join('')}<b>Moments</b>${M.map(row).join('')}</div>${sg('k', [['slab', 'Phone'], ['cover', 'Cover'], ['open', 'Open']])}${sg('th', [['dark', 'Dark'], ['light', 'Light']])}<button class="s12r" role="switch"><span>Reduce Motion</span><i></i></button><button class="s12a">Again</button></div><div class="s12s"><div class="s12f"></div></div></div>`;
  const q = (s) => host.querySelector(s), qa = (s) => [...host.querySelectorAll(s)];
  function build() {
    if (api) api.off(); const z = KIN12[k], f = q('.s12f'); f.textContent = ''; f.className = 's12f f-' + k; const r = document.createElement('div'); r.className = 'app k-' + k; r.style.cssText = `width:${z.W}px;height:${z.H}px;--pw:${z.pw}px`; f.append(r);
    const d = JSON.parse(JSON.stringify({ ...B, ...z, th, still, state: st })); if (st === 'launch') d.launch = 1; if (st === 'offline') d.status = z.off; api = app12(r, k, d);
    qa('[data-st]').forEach((b) => b.setAttribute('aria-current', b.dataset.st === st)); qa('[data-g] button').forEach((b) => b.setAttribute('aria-pressed', b.dataset.v === { k, th }[b.parentElement.dataset.g])); q('.s12r').setAttribute('aria-checked', still);
  }
  const set = (o) => { if (o.st) st = o.st; if (o.k) k = o.k; if (o.th) th = o.th; if (o.still != null) still = o.still; build(); };
  host.addEventListener('click', (e) => { const b = e.target.closest('.s12c button'); if (!b) return; if (b.dataset.st) set({ st: b.dataset.st }); else if (b.dataset.v) set({ [b.parentElement.dataset.g]: b.dataset.v }); else if (b.matches('.s12r')) set({ still: !still }); else set({}); });
  build(); return new Proxy({}, { get: (t, p) => (p === 'off' ? () => api.off() : p === 'set12' ? set : api[p]) });
}
