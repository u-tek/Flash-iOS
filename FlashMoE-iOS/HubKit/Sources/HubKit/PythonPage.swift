/*
 * PythonPage.swift — the page Python runs in, and the installer. The page gets everything from the
 * app (python://phone/…) and can reach nothing else: a package from the internet that runs in it
 * sees the workspace, and has no way to send any of it away. The installer has a page of its own,
 * which may fetch packages and never sees a file of the user's.
 */

import Foundation

public enum PythonPage {
    public static let version = "v0.27.7"
    public static let scheme = "python"
    public static let root = "python://phone/"
    public static let cdn = "https://cdn.jsdelivr.net/pyodide/\(version)/full/"

    /// Python itself, 14 MB, and what each of its files has to be.
    public static let core: [String: String] = [
        "pyodide.js": "b4cb23a53aba19c221659b9fb40a2f18281d685691dc06647fb0afd0681baf98",
        "pyodide.asm.js": "6b4c90de5b7172873f04f21884d0e9d2274e305fe32116558fe3e4fbe3618d51",
        "pyodide.asm.wasm": "a50dd1843f805a0b7c45b61037ee0d7b26dfe85efe0e18ef95a34ad24e401f5f",
        "python_stdlib.zip": "16611534726e5d8ac2bd8f926410b2dcb8d6f49aa24913463533b457a2115c16",
        "pyodide-lock.json": "9c45b916001a750f4102fc287494f3eab215909c7535c626a20db80fd6333e2c",
    ]

    /// A package's file, from its address: only a plain name.
    public static func wheel(_ address: String) -> String? {
        guard let f = address.split(separator: "/").last.map(String.init), f.hasSuffix(".whl"), !f.hasPrefix("."),
              f.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-+!".contains($0)) }) else { return nil }
        return f
    }

    /// Where a request of the installer's goes: PyPI and nowhere else.
    public static func outside(_ path: String) -> URL? {
        guard !path.contains("..") else { return nil }
        if path.hasPrefix("/pypi/pypi/"), path.hasSuffix("/json") { return URL(string: "https://pypi.org" + path.dropFirst(5)) }
        if path.hasPrefix("/files/packages/") { return URL(string: "https://files.pythonhosted.org" + path.dropFirst(6)) }
        return nil
    }

    public static func html(installs: Bool = false) -> String {
        // The installer only takes web addresses. The page asks the app for them instead.
        let ways = """
          const real = window.fetch.bind(window), to = { 'https://pypi.org/': '\(root)pypi/', 'https://files.pythonhosted.org/': '\(root)files/' };
          window.fetch = (u, o) => {
            u = String(u && u.url ? u.url : u);
            for (const k in to) if (u.startsWith(k)) u = to[k] + u.slice(k.length);
            return real(u, o);
          };
        """
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src \(scheme): 'unsafe-inline' 'unsafe-eval' 'wasm-unsafe-eval'; connect-src \(scheme):">
        <script>
          delete window.RTCPeerConnection; delete window.webkitRTCPeerConnection;
        \(installs ? ways : "")
        </script>
        <script src="\(root)full/pyodide.js"></script></head><body><script>
        window.pyReady = (async () => {
          const py = await loadPyodide({ indexURL: "\(root)full/", lockFileURL: "\(root)lock.json" });
          py.runPython("import os; os.environ['MPLBACKEND'] = 'AGG'; os.makedirs('/workspace', exist_ok=True); os.chdir('/workspace')");
          window.pyodide = py;
          return true;
        })();
        window.pyReady.catch(() => {});
        </script></body></html>
        """
    }

    /// Installs `wanted` and says what came with it, as JSON: {version, packages} or {failed}. It's
    /// tried before it's kept: some install well and then miss a library that a phone doesn't have.
    public static let installer = """
    import importlib, importlib.metadata as _md, json, re, micropip, pyodide_js

    def _name(s): return re.sub(r"[-_.]+", "-", s).lower()

    def _why(e):
        lines = [l for l in str(e).strip().splitlines() if l.strip()]
        return (lines[0] if lines else type(e).__name__)[:300]

    async def _install(wanted):
        try:
            await micropip.install(wanted, index_urls=["https://pypi.org/pypi/{package_name}/json"])
        except Exception as e:
            return {"failed": _why(e)}
        importlib.invalidate_caches()
        modules = {}
        for m, dists in _md.packages_distributions().items():
            if m.isidentifier():
                for d in dists: modules.setdefault(_name(d), []).append(m)
        also = []
        for m in modules.get(_name(wanted), []):
            if m in ("test", "tests", "doc", "docs", "example", "examples"): continue
            for _ in range(8):
                try:
                    importlib.import_module(m)
                    break
                except ModuleNotFoundError as e:
                    # a part of Python that Pyodide keeps apart (ssl, sqlite3 …)
                    part = (e.name or "").split(".")[0]
                    if not part or part in also: return {"failed": _why(e)}
                    try: await pyodide_js.loadPackage(part)
                    except Exception: return {"failed": _why(e)}
                    also.append(part)
                except BaseException as e:
                    return {"failed": _why(e)}
        packages = {}
        for key, p in json.loads(micropip.freeze())["packages"].items():
            if "/files.pythonhosted.org/" not in p["file_name"]: continue
            p["imports"] = modules.get(_name(p["name"]), p["imports"])
            if _name(p["name"]) == _name(wanted): p["depends"] = sorted(set(p["depends"]) | set(also))
            packages[key] = p
        return {"version": _md.version(wanted), "packages": packages}

    json.dumps(await _install(wanted))
    """
}
