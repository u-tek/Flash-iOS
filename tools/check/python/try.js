// Installs packages the way the app does, starts Python again without the internet and uses them.
const { chromium } = require('playwright'), at = `http://127.0.0.1:${process.argv[2]}/`;
let bad = 0; const say = (ok, what, more = '') => { if (!ok) bad++; console.log(ok ? 'ok  ' : 'BAD ', what, more); };
(async () => {
  const b = await chromium.launch(), code = await (await fetch(at + 'installer')).text();
  const open = async path => { const p = await (await b.newContext()).newPage(); await p.goto(at + path); await p.evaluate(() => window.pyReady); return p; };
  const install = async name => {
    const p = await open('install');
    const r = JSON.parse(await p.evaluate(async ([code, wanted]) => { const py = window.pyodide; await py.loadPackage('micropip'); py.globals.set('wanted', wanted); return await py.runPythonAsync(code); }, [code, name]));
    await p.context().close();
    if (r.packages) await fetch(at + 'mine', { method: 'POST', body: JSON.stringify(r.packages) });
    return r;
  };
  for (const n of ['pypdf', 'openpyxl', 'python-docx', 'qrcode', 'requests']) { const r = await install(n); say(r.version, n, r.failed || `${r.version} with ${Object.keys(r.packages).join(', ')}`); }
  for (const n of ['cairosvg', 'no-such-thing-xyz1']) { const r = await install(n); say(r.failed, n + ' is refused:', r.failed || 'installed'); }
  await fetch(at + 'offline');
  const p = await open('');
  const run = c => p.evaluate(async c => { const o = [], py = window.pyodide; py.setStdout({ batched: s => o.push(s) }); try { await py.loadPackagesFromImports(c); await py.runPythonAsync(c); } catch (e) { o.push(String(e).trim().split('\n').pop()); } return o.pop(); }, c);
  say(await run('import docx, openpyxl\nd = docx.Document(); d.add_paragraph("hi"); d.save("a.docx"); openpyxl.Workbook().save("a.xlsx")\nimport os; print(os.path.getsize("a.docx") > 9000)') === 'True', 'Word and Excel, without the internet');
  say(await run('import pypdf\nw = pypdf.PdfWriter(); w.add_blank_page(100, 100); w.write("a.pdf"); print(len(pypdf.PdfReader("a.pdf").pages))') === '1', 'PDF, without the internet');
  say(await run('import qrcode\nq = qrcode.QRCode(); q.add_data("x"); q.make(); print(q.modules_count)') === '21', 'QR code, without the internet');
  say(await run('import requests; print(requests.__name__)') === 'requests', 'a package that needs a part of Python kept apart');
  const out = await p.evaluate(async () => { try { await fetch('https://example.com/?secret'); return 'reached'; } catch (e) { return 'blocked'; } });
  say(out === 'blocked', 'the page reaches nothing outside');
  say(/blocked|Error/.test(await run('from pyodide.http import pyfetch\nawait pyfetch("https://pypi.org/pypi/pip/json"); print("reached")')), 'neither does Python');
  await b.close(); process.exit(bad ? 1 : 0);
})().catch(e => { console.log('BAD ', e.message); process.exit(1); });
