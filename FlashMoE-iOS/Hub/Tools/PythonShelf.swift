/*
 * PythonShelf.swift — Python's own files and the packages the user said yes to, kept on the phone:
 * Application Support/Hub/python, "full" (Python and the packages it brings, fetched once) and
 * "wheels" (those installed from PyPI). Every chat has them. The logic is in HubKit
 * (PythonPackages, PythonPage); run_python is in CodeTools.
 */

import CryptoKit
import HubKit
import Observation
import WebKit
import os

@MainActor @Observable
final class PythonShelf {
    static let shared = PythonShelf()

    private(set) var packages: PythonPackages
    /// The one that's being installed right now.
    private(set) var installing: String?

    nonisolated static var folder: URL { HubPaths.dir("python") }
    nonisolated static var wheels: URL { sub("wheels") }
    nonisolated static var full: URL { sub("full") }
    nonisolated private static func sub(_ name: String) -> URL {
        let u = folder.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    nonisolated private static var list: URL { folder.appendingPathComponent("packages.json") }
    /// The same packages for tools, which ask away from the main thread.
    nonisolated private static let seen = OSAllocatedUnfairLock(initialState: read())

    nonisolated private static func read() -> PythonPackages {
        guard let d = try? Data(contentsOf: list), let p = try? JSONDecoder().decode(PythonPackages.self, from: d) else { return PythonPackages() }
        return p
    }

    private init() {
        let p = Self.seen.withLock { $0 }
        packages = p
        // what was taken out the last time the app was open
        let keep = p.files
        Task.detached(priority: .utility) {
            for f in (try? FileManager.default.contentsOfDirectory(atPath: Self.wheels.path)) ?? [] where !keep.contains(f) {
                try? FileManager.default.removeItem(at: Self.wheels.appendingPathComponent(f))
            }
        }
    }

    /// The packages a call of run_python needs and that aren't here: the user is asked for them.
    nonisolated static func wants(_ arguments: JSONValue) -> [String] {
        guard let code = arguments["code"]?.stringValue else { return [] }
        var asked = arguments["packages"]?.arrayValue?.compactMap(\.stringValue) ?? []
        if let s = arguments["packages"]?.stringValue { asked = s.split { $0 == "," || $0 == " " }.map(String.init) }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: Workspace.root.path)) ?? []
        let own = Set(files.map { ($0 as NSString).deletingPathExtension })
        return seen.withLock { $0 }.missing(for: code, asked: asked, own: own)
    }

    /// One after the other. What couldn't be installed, and why.
    func install(_ names: [String]) async -> [String: String] {
        var failed: [String: String] = [:]
        for n in names {
            while installing != nil { try? await Task.sleep(for: .milliseconds(300)) }   // another chat's
            installing = n
            do {
                try await one(n)
                DiagnosticsCenter.shared.log("python: installed \(n)")
            } catch {
                failed[n] = error.localizedDescription
                DiagnosticsCenter.shared.log("python: \(n) not installed: \(error.localizedDescription.prefix(200))")
            }
            installing = nil
        }
        return failed
    }

    private func one(_ name: String) async throws {
        let files = PythonFiles(packages, installs: true), page = files.page()
        defer { page.stopLoading() }
        try await PythonFiles.started(page)
        let script = """
        const py = window.pyodide;
        await py.loadPackage('micropip');
        py.globals.set('wanted', wanted);
        return await py.runPythonAsync(code);
        """
        let raw = try await withTimeout(240) {
            try await page.callAsyncJavaScript(script, arguments: ["wanted": name, "code": PythonPage.installer], in: nil, contentWorld: .page) as? String ?? ""
        }
        guard let found = JSONValue.parse(raw) else { throw ProviderError("The installer gave no answer.") }
        if let why = found["failed"]?.stringValue { throw ProviderError(why) }
        var next = packages
        next.add(name, found, bytes: 0)
        // every file has to be here, or the next start of Python fails
        var bytes = 0
        for f in next.files.subtracting(packages.files) {
            let size = (try? FileManager.default.attributesOfItem(atPath: Self.wheels.appendingPathComponent(f).path)[.size] as? Int) ?? 0
            guard size > 0 else { throw ProviderError("\(f) didn’t arrive.") }
            bytes += size
        }
        next = packages
        next.add(name, found, bytes: bytes)
        keep(next)
    }

    func remove(_ name: String) {
        var next = packages
        next.remove(name)
        keep(next)
    }

    /// As it was before one was taken out: its files stay until the app starts again.
    func restore(_ before: PythonPackages) { keep(before) }

    private func keep(_ next: PythonPackages) {
        packages = next
        Self.seen.withLock { $0 = next }
        do { try JSONEncoder().encode(next).write(to: Self.list, options: .atomic) }
        catch { DiagnosticsCenter.shared.recordError("python", "saving the packages failed (\((error as NSError).code))") }
        PythonRuntime.shared.isStale = true
    }
}

/// What the page Python runs in gets, and all it gets: python://phone/… There's no way out of it.
@MainActor
final class PythonFiles: NSObject, WKURLSchemeHandler, WKNavigationDelegate {
    private let packages: PythonPackages
    private let installs: Bool
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// iOS closed the page.
    var gone: ((WKWebView) -> Void)?

    init(_ packages: PythonPackages, installs: Bool = false) {
        self.packages = packages
        self.installs = installs
    }

    func page() -> WKWebView {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        c.setURLSchemeHandler(self, forURLScheme: PythonPage.scheme)
        let v = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: c)
        v.navigationDelegate = self
        if let u = URL(string: PythonPage.root) { v.load(URLRequest(url: u)) }
        return v
    }

    /// Waits until Python is there.
    static func started(_ v: WKWebView) async throws {
        try await withTimeout(150) {
            var tries = 0
            while try await v.evaluateJavaScript("typeof window.pyReady !== 'undefined'") as? Bool != true {
                tries += 1
                if tries > 200 { throw ProviderError("The page with Python didn’t open.") }
                try await Task.sleep(for: .milliseconds(100))
            }
            _ = try await v.callAsyncJavaScript("return await window.pyReady", arguments: [:], in: nil, contentWorld: .page)
        }
    }

    func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        a.request.url?.scheme == PythonPage.scheme ? .allow : .cancel
    }

    func webViewWebContentProcessDidTerminate(_ v: WKWebView) { gone?(v) }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let key = ObjectIdentifier(task), packages = packages, installs = installs
        running[key] = Task { [weak self] in
            var answer: Answer?
            var trouble: Error = URLError(.fileDoesNotExist)
            do { answer = try await Self.load(url.path(percentEncoded: false), packages, installs) } catch { trouble = error }
            // stopped in the meantime: WebKit doesn't want to hear about it any more
            guard let self, self.running.removeValue(forKey: key) != nil else { return }
            guard let answer, let head = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: [
                "Content-Type": answer.type, "Content-Length": "\(answer.data.count)", "Cache-Control": "no-store", "Access-Control-Allow-Origin": "*",
            ]) else {
                task.didFailWithError(trouble)
                return
            }
            task.didReceive(head)
            task.didReceive(answer.data)
            task.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) { running.removeValue(forKey: ObjectIdentifier(task))?.cancel() }

    // MARK: the files

    private struct Answer: Sendable { var status = 200; let data: Data; let type: String }

    /// What the packages Python brings have to be, by file: from its own list.
    nonisolated private static let sums = OSAllocatedUnfairLock(initialState: [String: String]())

    nonisolated private static func load(_ path: String, _ packages: PythonPackages, _ installs: Bool) async throws -> Answer {
        if path.isEmpty || path == "/" { return Answer(data: Data(PythonPage.html(installs: installs).utf8), type: "text/html; charset=utf-8") }
        if path == "/lock.json" {
            guard let base = JSONValue.parse(try await part("pyodide-lock.json")) else { throw URLError(.cannotParseResponse) }
            return Answer(data: Data(packages.lock(base).jsonString.utf8), type: "application/json")
        }
        if path.hasPrefix("/full/") {
            let name = String(path.dropFirst(6))
            let type = name.hasSuffix(".js") ? "text/javascript" : name.hasSuffix(".wasm") ? "application/wasm" : name.hasSuffix(".json") ? "application/json" : "application/octet-stream"
            return Answer(data: try await part(name), type: type)
        }
        if path.hasPrefix("/wheel/"), let f = PythonPage.wheel(path), packages.files.contains(f) {
            return Answer(data: try Data(contentsOf: PythonShelf.wheels.appendingPathComponent(f)), type: "application/octet-stream")
        }
        if installs, let u = PythonPage.outside(path) {
            let (d, r) = try await URLSession.shared.data(for: URLRequest(url: u).leaving(.page, to: "PyPI"))
            let status = (r as? HTTPURLResponse)?.statusCode ?? 0
            // the installer compares it with PyPI's checksum, and Python with the list again when it loads it
            if status == 200, let f = PythonPage.wheel(u.path) { try d.write(to: PythonShelf.wheels.appendingPathComponent(f), options: .atomic) }
            return Answer(status: status, data: d, type: path.hasSuffix("/json") ? "application/json" : "application/octet-stream")
        }
        return Answer(status: 404, data: Data(), type: "text/plain")
    }

    /// A file of Python's own: from the phone, or fetched once and compared with what it has to be.
    nonisolated private static func part(_ name: String) async throws -> Data {
        guard !name.contains("/"), !name.hasPrefix(".") else { throw URLError(.fileDoesNotExist) }
        let file = PythonShelf.full.appendingPathComponent(name)
        var sum = PythonPage.core[name]
        if sum == nil {
            if sums.withLock({ $0.isEmpty }), let all = JSONValue.parse(try await part("pyodide-lock.json"))?["packages"]?.objectValue {
                var read: [String: String] = [:]
                for p in all.values { if let f = p["file_name"]?.stringValue, let s = p["sha256"]?.stringValue { read[f] = s } }
                sums.withLock { [read] in $0 = read }
            }
            sum = sums.withLock { $0[name] }
        }
        guard let sum else { throw URLError(.fileDoesNotExist) }
        if let d = try? Data(contentsOf: file) { return d }
        guard let u = URL(string: PythonPage.cdn + name) else { throw URLError(.badURL) }
        let (d, r) = try await URLSession.shared.data(for: URLRequest(url: u).leaving(.page, to: "Python"))
        guard (r as? HTTPURLResponse)?.statusCode == 200, SHA256.hash(data: d).map({ String(format: "%02x", $0) }).joined() == sum else { throw URLError(.cannotDecodeContentData) }
        try? d.write(to: file, options: .atomic)
        return d
    }
}
