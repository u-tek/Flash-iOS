/*
 * CodeTools.swift — run_javascript and run_python.
 *
 * Both run inside WebKit's sandboxed web process. Python is Pyodide (CPython
 * compiled to WebAssembly) with numpy, pandas, matplotlib etc. loaded on demand
 * from the jsDelivr CDN; its state persists between calls like a notebook.
 */

import Foundation
import WebKit
import HubKit

@MainActor
final class PythonRuntime: NSObject, WKNavigationDelegate {
    static let shared = PythonRuntime()
    static let pyodideVersion = "v0.27.7"
    private var webView: WKWebView?

    private var indexURL: String { "https://cdn.jsdelivr.net/pyodide/\(Self.pyodideVersion)/full/" }

    private func ensureWebView() -> WKWebView {
        if let v = webView { return v }
        let v = HeadlessWeb.makeWebView()
        let html = """
        <!doctype html><html><head><meta charset="utf-8"><script src="\(indexURL)pyodide.js"></script></head><body><script>
        window.pyReady = (async () => {
          const py = await loadPyodide({ indexURL: "\(indexURL)" });
          py.runPython("import os; os.environ['MPLBACKEND'] = 'AGG'");
          window.pyodide = py;
          return true;
        })();
        </script></body></html>
        """
        v.loadHTMLString(html, baseURL: URL(string: indexURL))
        webView = v
        return v
    }

    /// Throw away the interpreter (stops runaway code, clears state).
    func reset() {
        webView?.stopLoading()
        webView = nil
    }

    func run(_ code: String, timeout: Double = 90) async throws -> (output: String, images: [Data]) {
        let v = ensureWebView()
        // the page script may not have started yet right after load
        for _ in 0..<100 {
            let ready = (try? await v.evaluateJavaScript("typeof window.pyReady !== 'undefined'")) as? Bool ?? false
            if ready { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let script = """
        await window.pyReady;
        const py = window.pyodide;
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
        return JSON.stringify({ out: out.join('\\n'), result, error, images });
        """
        let raw: String
        do {
            raw = try await withTimeout(timeout) {
                try await v.callAsyncJavaScript(script, arguments: ["code": code], in: nil, contentWorld: .page) as? String ?? "{}"
            }
        } catch is TimeoutError {
            reset()
            throw ProviderError("Python timed out after \(Int(timeout)) s (the interpreter was restarted).")
        }
        let j = JSONValue.parse(raw) ?? .object([:])
        var text = j["out"]?.stringValue ?? ""
        if let r = j["result"]?.stringValue, !r.isEmpty { text += (text.isEmpty ? "" : "\n") + r }
        if let e = j["error"]?.stringValue { text += (text.isEmpty ? "" : "\n") + e }
        let images = (j["images"]?.arrayValue ?? []).compactMap { $0.stringValue.flatMap { Data(base64Encoded: $0) } }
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
        numpy, pandas, matplotlib, scipy, sympy and other pure-Python packages load automatically from imports. \
        matplotlib figures are returned as images. Variables persist between calls. No network or file access to the user's device.
        """, parameters: ["type": "object",
                          "properties": ["code": ["type": "string", "description": "Python source"]],
                          "required": ["code"]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let code = arguments["code"]?.stringValue else { return .error("Missing code") }
        let (out, images) = try await PythonRuntime.shared.run(code)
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
