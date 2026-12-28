# Stands in for the app (Hub/Tools/PythonShelf.swift): hands a browser the page Python runs in and its files,
# as HubKit/PythonPage.swift writes them, only with http://127.0.0.1 where the app has python://phone.
import http.server, os, re, sys, json, urllib.request
here, keep, port = os.path.dirname(os.path.abspath(__file__)), sys.argv[1], int(sys.argv[2])
swift = open(here + '/../../../FlashMoE-iOS/HubKit/Sources/HubKit/PythonPage.swift').read()
at = f'http://127.0.0.1:{port}/'
text = lambda after: re.search(re.escape(after) + r'.*?"""\n(.*?)\n\s*"""', swift, re.S).group(1)
version = re.search(r'version = "(v[\d.]+)"', swift).group(1)
def html(installs):
    s = re.search(r'return """\n(.*?)\n\s*"""', swift, re.S).group(1)
    s = s.replace('\\(installs ? ways : "")', text('let ways') if installs else '')
    return s.replace('\\(root)', at).replace('src \\(scheme):', 'src ' + at).replace('\\(scheme):', at)
installer, state = text('static let installer'), {'mine': {}, 'internet': True, 'asked': []}
def get(u, name):
    f = os.path.join(keep, re.sub(r'[^\w.+-]', '_', name))
    if os.path.exists(f): return open(f, 'rb').read()
    if not state['internet']: return None
    b = urllib.request.urlopen(urllib.request.Request(u, headers={'User-Agent': 'python'}), timeout=60).read()
    open(f, 'wb').write(b); return b
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def answer(self, b, t='application/octet-stream'):
        self.send_response(404 if b is None else 200); self.send_header('Content-Type', t); self.end_headers(); self.wfile.write(b or b'')
    def do_GET(self):
        p = self.path
        try:
            if p in ('/', '/install'): return self.answer(html(p == '/install').encode(), 'text/html; charset=utf-8')
            if p == '/installer': return self.answer(installer.encode())
            if p == '/offline': state['internet'] = False; return self.answer(b'ok')
            if p == '/lock.json':
                l = json.loads(get(f'https://cdn.jsdelivr.net/pyodide/{version}/full/pyodide-lock.json', 'pyodide-lock.json'))
                for k, e in state['mine'].items(): l['packages'][k] = {**e, 'file_name': at + 'wheel/' + e['file_name'].split('/')[-1]}
                return self.answer(json.dumps(l).encode(), 'application/json')
            if p.startswith('/full/'):
                t = {'js': 'text/javascript', 'wasm': 'application/wasm'}.get(p.split('.')[-1], 'application/octet-stream')
                return self.answer(get(f'https://cdn.jsdelivr.net/pyodide/{version}{p}', p[6:]), t)
            if p.startswith('/wheel/'): return self.answer(open(os.path.join(keep, p[7:]), 'rb').read())
            if p.startswith('/pypi/pypi/'):
                state['asked'].append(p)
                return self.answer(urllib.request.urlopen('https://pypi.org' + p[5:], timeout=60).read() if state['internet'] else None, 'application/json')
            if p.startswith('/files/packages/'): return self.answer(get('https://files.pythonhosted.org' + p[6:], p.split('/')[-1]))
        except Exception as e: pass
        self.answer(None)
    def do_POST(self):
        state['mine'].update(json.loads(self.rfile.read(int(self.headers['Content-Length'])))); self.answer(b'ok')
http.server.ThreadingHTTPServer(('127.0.0.1', port), H).serve_forever()
