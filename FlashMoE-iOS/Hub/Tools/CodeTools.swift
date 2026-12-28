/*
 * CodeTools.swift — run_javascript and run_python.
 *
 * Both run inside WebKit's sandboxed web process. Python is Pyodide (CPython compiled to
 * WebAssembly). It and its packages are kept on the phone (PythonShelf), and its state persists
 * between calls like a notebook. A package it doesn't have is installed once the user says yes.
 */

import Foundation
import WebKit
import HubKit

@MainActor
final class PythonRuntime: NSObject, WKNavigationDelegate {
    static let shared = PythonRuntime()
    private var webView: WKWebView?
    /// Packages came or went: the next run starts Python again.
    var isStale = false
    private var running = 0
    /// Handing Python over from the phone didn't work: straight from the web, without packages
    /// from PyPI, until the app is started again.
    private var fromWeb = false

    private func ensureWebView() -> WKWebView {
        if let v = webView { return v }
        isStale = false
        let v: WKWebView
        if fromWeb {
            v = HeadlessWeb.makeWebView()
            v.navigationDelegate = self
            let html = """
            <!doctype html><html><head><meta charset="utf-8"><script src="\(PythonPage.cdn)pyodide.js"></script></head><body><script>
            window.pyReady = (async () => {
              const py = await loadPyodide({ indexURL: "\(PythonPage.cdn)" });
              py.runPython("import os; os.environ['MPLBACKEND'] = 'AGG'; os.makedirs('/workspace', exist_ok=True); os.chdir('/workspace')");
              window.pyodide = py;
              return true;
            })();
            </script></body></html>
            """
            v.loadHTMLString(html, baseURL: URL(string: PythonPage.cdn))
        } else {
            let files = PythonFiles(PythonShelf.shared.packages)
            files.gone = { [weak self] in self?.closed($0) }
            v = files.page()
        }
        webView = v
        return v
    }

    /// What the interpreter's /workspace holds, by the disk file it was copied from.
    private var synced: [String: Workspace.Stamp] = [:]

    /// Throw away the interpreter (stops runaway code, clears state).
    func reset() {
        webView?.stopLoading()
        webView = nil
        synced = [:]
    }

    /// iOS closes the page Python lives in when memory is short. A page that's gone answers nothing
    /// any more, not even print("hello"): the next run gets a new one.
    func webViewWebContentProcessDidTerminate(_ v: WKWebView) { closed(v) }
    private func closed(_ v: WKWebView) {
        guard v === webView else { return }
        DiagnosticsCenter.shared.log("python: iOS closed its page")
        reset()
    }

    /// The page is gone. WebKit has a name for that, but a script sent to such a page fails with
    /// "a result of an unsupported type" (nsErrorFromExceptionDetails without details, WKWebView.mm).
    private static func isGone(_ e: Error) -> Bool {
        let e = e as NSError
        let codes: [WKError.Code] = [.javaScriptResultTypeIsUnsupported, .webContentProcessTerminated, .webViewInvalidated]
        return e.domain == WKError.errorDomain && codes.contains { $0.rawValue == e.code }
    }
    private static func words(_ e: Error) -> String {
        let e = e as NSError
        return String("\(e.userInfo["WKJavaScriptExceptionMessage"] as? String ?? e.localizedDescription)".prefix(300))
    }

    /// The page with the interpreter in it, started again when the last one is gone.
    private func ready() async throws -> WKWebView {
        if isStale, running == 1 { reset() }
        var again = false
        while true {
            let v = ensureWebView()
            do {
                try await PythonFiles.started(v)
                return v
            } catch {
                try Task.checkCancellation()
                if webView === v { reset() }
                if Self.isGone(error), !again {
                    again = true
                    DiagnosticsCenter.shared.log("python: its page was gone, a new one")
                } else if !fromWeb {
                    DiagnosticsCenter.shared.log("python: didn't start from the phone: \(error is TimeoutError ? "too slow" : Self.words(error))")
                    fromWeb = true
                } else {
                    fromWeb = false
                    throw ProviderError("Python didn’t start (\(error is TimeoutError ? "too slow" : Self.words(error))). It needs the internet the first time.")
                }
            }
        }
    }

    /// Workspace files the interpreter lacks or has an old copy of, and ones it should drop.
    private func pendingSync() async -> (put: [[String: String]], remove: [String], disk: [String: Workspace.Stamp]) {
        let had = synced
        return await Task.detached {
            let disk = Workspace.manifest()
            var put: [[String: String]] = []
            var budget = 64_000_000
            for (path, stamp) in disk.sorted(by: { $0.key < $1.key }) where had[path] != stamp {
                guard budget >= stamp.size, let d = try? Data(contentsOf: Workspace.root.appendingPathComponent(path)) else { continue }
                budget -= d.count
                put.append(["path": path, "data": d.base64EncodedString()])
            }
            return (put, had.keys.filter { disk[$0] == nil }, disk)
        }.value
    }

    func run(_ code: String, timeout: Double = 90) async throws -> (output: String, images: [Data]) {
        running += 1
        defer { running -= 1 }
        let v = try await ready()
        let sync = await pendingSync()
        let script = """
        const py = window.pyodide;
        const FS = py.FS, W = '/workspace';
        const toBytes = b => Uint8Array.from(atob(b), c => c.charCodeAt(0));
        const toB64 = u => { let s = ''; for (let i = 0; i < u.length; i += 0x8000) s += String.fromCharCode.apply(null, u.subarray(i, i + 0x8000)); return btoa(s); };
        const walk = (dir, acc) => {
          for (const n of FS.readdir(dir)) {
            if (n === '.' || n === '..') continue;
            const p = dir + '/' + n, st = FS.stat(p);
            if (FS.isDir(st.mode)) walk(p, acc); else acc[p.slice(W.length + 1)] = (+st.mtime) + ':' + st.size;
          }
          return acc;
        };
        // bring the interpreter's copy of the workspace up to date
        for (const f of put) {
          const p = W + '/' + f.path;
          FS.mkdirTree(p.slice(0, p.lastIndexOf('/')));
          FS.writeFile(p, toBytes(f.data));
          FS.utime(p, 0, 0);   // anything the code writes later gets a newer time
        }
        for (const r of remove) { try { FS.unlink(W + '/' + r); } catch (e) {} }
        try { FS.mkdirTree(W); } catch (e) {}
        const before = walk(W, {});
        const out = [];
        py.setStdout({ batched: s => out.push(s) });
        py.setStderr({ batched: s => out.push(s) });
        let result = null, error = null, images = [];
        try {
          await py.loadPackagesFromImports(code);
          const r = await py.runPythonAsync(code);
          if (r !== undefined && r !== null) { result = String(r); if (r.destroy) r.destroy(); }
        } catch (e) { error = String(e); }
        try {
          const imgs = py.runPython(`
        import sys
        _imgs = []
        if 'matplotlib.pyplot' in sys.modules:
            import io, base64
            import matplotlib.pyplot as _plt
            for _n in _plt.get_fignums():
                _b = io.BytesIO()
                _plt.figure(_n).savefig(_b, format='png', dpi=110, bbox_inches='tight')
                _imgs.append(base64.b64encode(_b.getvalue()).decode())
            _plt.close('all')
        _imgs
        `);
          images = imgs.toJs();
          imgs.destroy();
        } catch (e) {}
        // files the code created or changed, and ones it deleted
        const changed = [], deleted = [];
        try {
          const after = walk(W, {});
          let budget = 64000000;
          for (const k of Object.keys(after)) {
            if (before[k] === after[k]) continue;
            const data = FS.readFile(W + '/' + k);
            if (data.length > budget) continue;
            budget -= data.length;
            changed.push({ path: k, data: toB64(data) });
          }
          for (const k of Object.keys(before)) if (!(k in after)) deleted.push(k);
        } catch (e) {}
        return JSON.stringify({ out: out.join('\\n'), result, error, images, changed, deleted });
        """
        let raw: String
        do {
            raw = try await withTimeout(timeout) {
                try await v.callAsyncJavaScript(script, arguments: ["code": code, "put": sync.put, "remove": sync.remove],
                                                in: nil, contentWorld: .page) as? String ?? "{}"
            }
        } catch is TimeoutError {
            reset()
            throw ProviderError("Python timed out after \(Int(timeout)) s (the interpreter was restarted).")
        } catch where Self.isGone(error) {
            reset()
            DiagnosticsCenter.shared.log("python: its page went away while code ran")
            throw ProviderError("Python ran out of memory while this ran and was restarted. It works again, but variables are gone and files this code wrote weren't saved. Do it in smaller steps, with fewer packages at once.")
        }
        let j = JSONValue.parse(raw) ?? .object([:])
        // save what the code wrote back to the workspace
        var saved: [String] = []
        for f in j["changed"]?.arrayValue ?? [] {
            guard let path = f["path"]?.stringValue, let b64 = f["data"]?.stringValue, let d = Data(base64Encoded: b64) else { continue }
            if (try? Workspace.write(d, to: path)) != nil { saved.append(path) }
        }
        var removed: [String] = []
        for p in j["deleted"]?.arrayValue?.compactMap(\.stringValue) ?? [] {
            if let url = try? Workspace.resolve(p), (try? FileManager.default.removeItem(at: url)) != nil { removed.append(p) }
        }
        synced = Workspace.manifest()
        var text = j["out"]?.stringValue ?? ""
        if let r = j["result"]?.stringValue, !r.isEmpty { text += (text.isEmpty ? "" : "\n") + r }
        if let e = j["error"]?.stringValue { text += (text.isEmpty ? "" : "\n") + e }
        let images = (j["images"]?.arrayValue ?? []).compactMap { $0.stringValue.flatMap { Data(base64Encoded: $0) } }
        if !saved.isEmpty { text += (text.isEmpty ? "" : "\n") + "[saved to workspace: \(saved.sorted().joined(separator: ", "))]" }
        if !removed.isEmpty { text += (text.isEmpty ? "" : "\n") + "[deleted from workspace: \(removed.sorted().joined(separator: ", "))]" }
        return (text, images)
    }
}

struct TimeoutError: Error {}

/// Run `op`, failing with TimeoutError after `seconds`.
@MainActor
func withTimeout<T: Sendable>(_ seconds: Double, _ op: @escaping @MainActor () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { @MainActor in try await op() }
        group.addTask { try await Task.sleep(for: .seconds(seconds)); throw TimeoutError() }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}

struct RunPythonTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "run_python", description: """
        Run Python 3 (Pyodide, in a sandbox on the phone) and return printed output and the value of the last line. \
        numpy, pandas, matplotlib, scipy, sympy, Pillow and many more are there: just import them. Import any other package from PyPI the same \
        way: the user is asked whether to install it, and it stays for every chat. None that needs a system library, like cairo. \
        matplotlib figures are returned as images. Variables persist between calls. The current directory is /workspace, \
        the user's workspace folder: files there can be read, and files written there are saved for the user. No network access.
        """, parameters: ["type": "object",
                          "properties": ["code": ["type": "string", "description": "Python source"],
                                         "packages": ["type": "array", "items": ["type": "string"], "description": "names on PyPI, only where they aren't the import's: python-docx for docx"]],
                          "required": ["code"]])
    }

    /// Only before something is installed.
    func asksFirst(_ arguments: JSONValue, after: [String]) -> Bool { !PythonShelf.wants(arguments).isEmpty }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let code = arguments["code"]?.stringValue else { return .error("Missing code") }
        // the user has said yes to these (asksFirst)
        let wants = PythonShelf.wants(arguments)
        if !wants.isEmpty {
            let failed = await PythonShelf.shared.install(wants)
            try Task.checkCancellation()
            if !failed.isEmpty {
                let why = failed.sorted { $0.key < $1.key }.map { "\($0.key) can't be installed on the phone: \($0.value)" }
                return .error((why + ["The code wasn't run. Do it with what's there, or with another package."]).joined(separator: "\n"))
            }
        }
        let (said, images) = try await PythonRuntime.shared.run(code)
        var out = said
        if !wants.isEmpty { out = "[installed for good: \(wants.joined(separator: ", ")). Python was restarted: variables from before are gone]\n" + out }
        else if let m = out.firstMatch(of: #/No module named '([A-Za-z0-9_]+)/#)?.output.1, !PythonCode.isBuiltIn(String(m)) {
            out += "\n[\(m) isn't installed. Import it at the top, outside try, and the user is asked whether to install it.]"
        }
        let atts = images.compactMap { AttachmentStore.save($0, mimeType: "image/png", displayName: "Plot.png") }
        var text = out.isEmpty ? "(no output)" : out
        if text.count > 20_000 { text = String(text.prefix(20_000)) + "\n…[truncated]" }
        if !atts.isEmpty { text += "\n[\(atts.count) figure(s) shown to the user]" }
        return ToolOutput(text, isError: out.contains("Traceback"), images: atts)
    }
}

struct RunJavaScriptTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "run_javascript", description: "Run JavaScript in a sandboxed browser engine and return console output and the result. Supports await.",
                 parameters: ["type": "object",
                              "properties": ["code": ["type": "string", "description": "JavaScript source"]],
                              "required": ["code"]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let code = arguments["code"]?.stringValue else { return .error("Missing code") }
        let raw = try await RunJavaScriptTool.evaluate(code)
        let j = JSONValue.parse(raw) ?? .object([:])
        var text = j["logs"]?.stringValue ?? ""
        if let r = j["result"]?.stringValue { text += (text.isEmpty ? "" : "\n") + "=> " + r }
        if let e = j["error"]?.stringValue { text += (text.isEmpty ? "" : "\n") + "Error: " + e }
        return ToolOutput(text.isEmpty ? "(no output)" : String(text.prefix(20_000)), isError: j["error"]?.stringValue != nil)
    }
}

extension RunJavaScriptTool {
    /// A fresh blank web view per run: no state carries over between runs.
    @MainActor
    static func evaluate(_ code: String, timeout: Double = 30) async throws -> String {
        let webView = HeadlessWeb.makeWebView()
        let script = """
        const logs = [];
        const fmt = a => { try { return typeof a === 'string' ? a : JSON.stringify(a); } catch (e) { return String(a); } };
        for (const k of ['log', 'info', 'warn', 'error', 'debug']) console[k] = (...a) => logs.push(a.map(fmt).join(' '));
        let result, error = null;
        try {
          try { result = (0, eval)(code); }
          catch (e) {
            if (!(e instanceof SyntaxError)) throw e;
            const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
            result = new AsyncFunction(code)();
          }
          if (result instanceof Promise) result = await result;
        } catch (e) { error = String(e && e.stack ? e.stack : e); }
        let shown = null;
        if (result !== undefined) { try { shown = typeof result === 'string' ? result : JSON.stringify(result); } catch (e) { shown = String(result); } }
        return JSON.stringify({ logs: logs.join('\\n'), result: shown, error });
        """
        do {
            return try await withTimeout(timeout) {
                try await webView.callAsyncJavaScript(script, arguments: ["code": code], in: nil, contentWorld: .page) as? String ?? "{}"
            }
        } catch is TimeoutError {
            webView.stopLoading()
            throw ProviderError("JavaScript timed out after \(Int(timeout)) s.")
        }
    }
}
