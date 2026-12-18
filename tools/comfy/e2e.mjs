// Drives the real ComfyUI frontend against the ComfyKit dev server in a headless
// browser: the page loads, the default workflow queues, progress and previews
// arrive over the WebSocket, and the saved picture comes back.
import { chromium } from 'playwright';

const base = process.env.COMFY_URL || 'http://127.0.0.1:8188/';
const shot = process.env.SHOT || 'comfy-e2e.png';
const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: 1400, height: 900 } });
const problems = [];
const api = [];
page.on('console', m => {
  if (m.type() !== 'error' && m.type() !== 'warning') return;
  const l = m.location();
  problems.push(`console.${m.type()}: ${m.text().slice(0, 400)} @ ${(l.url || '').split('/').pop()}:${l.lineNumber}`);
});
page.on('pageerror', e => problems.push('pageerror: ' + (e.stack || e.message).slice(0, 1200)));
page.on('response', async r => {
  const u = new URL(r.url());
  if (u.pathname.endsWith('/prompt') && r.status() >= 400) {
    try { problems.push('prompt refused: ' + (await r.text()).slice(0, 1500)); } catch {}
  }
  if (u.pathname.startsWith('/api') || r.status() >= 400) api.push(`${r.status()} ${r.request().method()} ${u.pathname}${u.search}`);
});

let ok = true;
function fail(msg) { console.log('FAIL ' + msg); ok = false; }

try {
  await page.goto(base, { waitUntil: 'domcontentloaded' });
  await page.waitForFunction(() => {
    const g = window.app?.graph;
    return g && (g._nodes ?? g.nodes ?? []).length > 0;
  }, null, { timeout: 90000 });
  console.log('PASS frontend loaded with the default workflow');

  const result = await page.evaluate(async () => {
    const app = window.app;
    const api = app.api ?? window.comfyAPI?.api?.api;
    const seen = { progress: 0, previews: 0, executed: null, errors: [] };
    // queue only once the page's live connection is open (as a person would)
    for (let i = 0; i < 300 && !(api.socket?.readyState === 1 && api.clientId); i++) await new Promise(r => setTimeout(r, 100));
    seen.socket = api.socket?.readyState ?? null;
    api.addEventListener('progress', () => seen.progress++);
    api.addEventListener('b_preview', () => seen.previews++);
    api.addEventListener('b_preview_with_metadata', () => seen.previews++);
    api.addEventListener('executed', e => { seen.executed = e.detail; });
    api.addEventListener('execution_error', e => seen.errors.push(JSON.stringify(e.detail).slice(0, 400)));
    const nodes = app.graph._nodes ?? app.graph.nodes;
    for (const n of nodes) {
      const w = name => n.widgets?.find(x => x.name === name);
      if (n.type === 'CheckpointLoaderSimple') seen.ckpt = w('ckpt_name').value;
      if (n.type === 'EmptyLatentImage') { w('width').value = 256; w('height').value = 256; }
      if (n.type === 'KSampler') w('steps').value = 6;
    }
    try {
      const p = await app.graphToPrompt();
      seen.sent = JSON.stringify(p.output).slice(0, 1500);
    } catch (e) { seen.sent = 'graphToPrompt failed: ' + e.message; }
    await app.queuePrompt(0, 1);
    for (let i = 0; i < 600 && !seen.executed && seen.errors.length === 0; i++) await new Promise(r => setTimeout(r, 100));
    return seen;
  });
  console.log('events', JSON.stringify(result));
  if (result.ckpt !== 'standin-v1.safetensors') fail('default workflow checkpoint is ' + result.ckpt);
  if (!result.executed) fail('no "executed" event reached the frontend');
  else console.log('PASS the frontend got the saved picture: ' + JSON.stringify(result.executed.output));
  if (result.progress < 6) fail(`only ${result.progress} progress events`);
  else console.log(`PASS ${result.progress} progress events`);
  if (result.previews < 1) fail('no live previews');
  else console.log(`PASS ${result.previews} live previews`);
  if (result.errors.length) fail('execution errors: ' + result.errors.join(' | '));

  const img = result.executed?.output?.images?.[0];
  if (img) {
    const r = await page.request.get(`${base}api/view?filename=${encodeURIComponent(img.filename)}&type=${img.type}&subfolder=${img.subfolder}`);
    const b = await r.body();
    if (r.status() === 200 && b[0] === 0x89 && b[1] === 0x50) console.log(`PASS /view returned the PNG (${b.length} bytes)`);
    else fail(`/view gave ${r.status()}`);
  }
  await page.waitForTimeout(1500);
} catch (e) {
  fail('exception: ' + e.message.split('\n')[0]);
  const state = await page.evaluate(() => ({
    hasApp: !!window.app, hasGraph: !!window.app?.graph,
    nodes: (window.app?.graph?._nodes ?? window.app?.graph?.nodes ?? []).length,
    title: document.title, body: document.body.innerText.slice(0, 600),
  })).catch(err => ({ evalError: err.message }));
  console.log('page state: ' + JSON.stringify(state));
}
await page.screenshot({ path: shot });
console.log('--- API requests the frontend made ---');
for (const a of [...new Set(api)]) console.log(a);
console.log('--- page problems ---');
for (const p of problems) console.log(p);
await browser.close();
process.exit(ok ? 0 : 1);
