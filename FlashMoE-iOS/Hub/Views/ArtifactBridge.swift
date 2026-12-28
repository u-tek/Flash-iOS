/*
 * ArtifactBridge.swift — "living" artifacts: pages and React components the AI
 * writes can call back into the app, so an artifact can be a small AI app of its own.
 *
 *   await hub.ask(prompt, {system})   → the default model's reply (string)
 *   await hub.storage.get(key) / set(key, value) / remove(key)   → kept between opens
 *   await hub.fetch(url, {method, headers, body})   → {ok, status, text(), json()}, no CORS limits
 *   await claude.complete(prompt)   → same as hub.ask (code written for Claude artifacts runs as is)
 *
 * A page gets at most `maxAsks` AI replies per opening, so a buggy loop can't run up a bill.
 */

import Foundation
import Observation
import WebKit
import HubKit

@MainActor
@Observable
final class ArtifactActivity {
    var asking = 0
    var asked = 0
    var lastError: String?
}

@MainActor
final class ArtifactBridge: NSObject, WKScriptMessageHandler {
    static let maxAsks = 40
    let storageKey: String
    let activity: ArtifactActivity
    /// the chat it was made in: when that's sealed, the page stays on the phone too
    private let chat: @MainActor () -> UUID?

    init(storageKey: String, activity: ArtifactActivity, chat: @escaping @MainActor () -> UUID? = { nil }) {
        self.storageKey = storageKey
        self.activity = activity
        self.chat = chat
    }

    private var isSealed: Bool { HubServices.shared.store.conversation(chat())?.sealed == true }
    /// The one that answers the page.
    var model: ModelRef? { isSealed ? Seal.model(of: HubServices.shared.store.conversation(chat())) : HubServices.shared.providers.resolvedDefault() }

    /// Install the page API into a web view configuration.
    func install(in config: WKWebViewConfiguration) {
        let ucc = config.userContentController
        ucc.add(self, contentWorld: .page, name: "hub")
        ucc.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
    }

    static let script = """
    (() => {
      const pending = new Map(); let next = 1;
      window.__hubReply = (id, ok, value) => {
        const p = pending.get(id); if (!p) return; pending.delete(id);
        ok ? p.resolve(value) : p.reject(new Error(value));
      };
      const call = (op, args) => new Promise((resolve, reject) => {
        const id = next++; pending.set(id, { resolve, reject });
        window.webkit.messageHandlers.hub.postMessage(Object.assign({ op, id }, args || {}));
      });
      const asText = p => typeof p === 'string' ? p
        : Array.isArray(p) ? p.map(m => (m && m.role ? m.role + ': ' : '') + (m && typeof m.content === 'string' ? m.content : JSON.stringify(m && m.content !== undefined ? m.content : m))).join('\\n\\n')
        : JSON.stringify(p);
      const hub = {
        ask: (prompt, options) => call('ask', { prompt: asText(prompt), system: options && options.system ? String(options.system) : '' }),
        storage: {
          get: key => call('get', { key: String(key) }).then(v => v == null ? null : JSON.parse(v)),
          set: (key, value) => call('set', { key: String(key), value: JSON.stringify(value === undefined ? null : value) }),
          remove: key => call('set', { key: String(key), value: '' }),
        },
        fetch: (url, options) => {
          const o = options || {};
          return call('fetch', { url: String(url), method: o.method || 'GET', body: o.body == null ? '' : String(o.body), headers: o.headers || {} })
            .then(r => ({ ok: r.status >= 200 && r.status < 300, status: r.status, text: async () => r.body, json: async () => JSON.parse(r.body) }));
        },
      };
      window.hub = hub;
      window.__hubCall = call;   // for more of it (ProfileBridge)
      if (!window.claude) window.claude = { complete: p => hub.ask(p) };
    })();
    """

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body as? [String: Any] ?? [:]
        let id = (body["id"] as? NSNumber)?.intValue ?? 0
        let op = body["op"] as? String ?? ""
        let strings = body.compactMapValues { $0 as? String }
        let headers = (body["headers"] as? [String: Any])?.compactMapValues { $0 as? String } ?? [:]
        Task { @MainActor [weak self, weak webView = message.webView] in
            guard let self else { return }
            var ok = true
            var value: Any = NSNull()
            do {
                switch op {
                case "ask": value = try await self.ask(strings["prompt"] ?? "", system: strings["system"] ?? "")
                case "get": if let v = self.load()[strings["key"] ?? ""] { value = v }
                case "set": self.store(strings["key"] ?? "", strings["value"] ?? "")
                case "fetch":
                    if self.isSealed { throw ProviderError(Sealing.word) }
                    value = try await Self.fetch(strings["url"] ?? "", method: strings["method"] ?? "GET",
                                                 body: strings["body"] ?? "", headers: headers)
                default: throw ProviderError("Unknown request \(op)")
                }
            } catch {
                ok = false
                value = error.localizedDescription
                self.activity.lastError = error.localizedDescription
            }
            _ = try? await webView?.callAsyncJavaScript("window.__hubReply(id, ok, value)",
                                                        arguments: ["id": id, "ok": ok, "value": value],
                                                        in: nil, contentWorld: .page)
        }
    }

    // MARK: AI

    private func ask(_ prompt: String, system: String) async throws -> String {
        guard activity.asked < Self.maxAsks else {
            throw ProviderError("This page has asked the AI \(Self.maxAsks) times. Close and reopen it to continue.")
        }
        let s = HubServices.shared
        guard let ref = model else {
            throw ProviderError(isSealed ? Sealing.word : "Choose a default model in Settings first.")
        }
        if ref.providerId == ProviderStore.onDeviceId && s.runner.isRunning {
            throw ProviderError("The on-device model is busy with a chat. Try again when it's done.")
        }
        let resolved = try ProviderFactory.make(ref, providers: s.providers, engine: s.engine)
        activity.asked += 1
        activity.asking += 1
        defer { activity.asking -= 1 }
        let request = ChatRequest(model: ref.model, system: system.isEmpty ? nil : system,
                                  messages: [.user(prompt)], maxTokens: 4000)
        var out = ""
        for try await ev in Seal.asked(by: chat(), resolved.provider).stream(request) {
            out.collect(ev)
        }
        return out
    }

    // MARK: Storage (per artifact, kept between opens)

    private var defaultsKey: String { "hub.artifactData.\(storageKey)" }

    private func load() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
    }

    private func store(_ key: String, _ value: String) {
        var d = load()
        d[key] = value.isEmpty ? nil : value
        UserDefaults.standard.set(d, forKey: defaultsKey)
    }

    // MARK: Fetch (no CORS: the app makes the request)

    static func fetch(_ url: String, method: String, body: String, headers: [String: String]) async throws -> [String: Any] {
        guard let u = URL(string: url), let scheme = u.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            throw ProviderError("hub.fetch needs an http(s) URL.")
        }
        var r = URLRequest(url: u)
        r.httpMethod = method.uppercased()
        r.timeoutInterval = 30
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        if !body.isEmpty { r.httpBody = Data(body.utf8) }
        let (data, resp) = try await URLSession.shared.data(for: r.leaving(.page))
        let text = String(decoding: data.prefix(5_000_000), as: UTF8.self)
        return ["status": (resp as? HTTPURLResponse)?.statusCode ?? 0, "body": text]
    }
}
