/*
 * SmallPage.swift — a small thing to play with that a model wrote as HTML right in its reply. It
 * runs there by itself when it needs nothing from anywhere: no address, no file, nothing of the
 * app's. It gets no internet whatever it tries: the policy stands before anything of its own,
 * what could connect is taken away in every frame, and it can go nowhere (the app adds a proxy
 * that isn't there).
 */

import Foundation

public struct SmallPage: Equatable, Sendable {
    public let code: String
    public let title: String?
    /// It's as high as what it's given, so it has to be given a height.
    public let fills: Bool
    public let look: Look

    /// Where it stands: on a ground of its own, on nothing (the chat's page and colours), or on
    /// white, because it has colours that count on that.
    public enum Look: String, Sendable { case own, bare, light }

    /// Nil for a page that needs something it hasn't got, and for a bit of HTML that is only an
    /// example: that stays code.
    public init?(_ html: String) {
        guard html.utf8.count < 200_000, Self.runs(html), !Self.needsOutside(html) else { return nil }
        code = html
        title = PageWriting.title(html) ?? Self.heading(html)
        look = Self.has(html, #"(^|[\s,}>])(html|body|:root|\*)(?![\w-])[^{}<>]{0,60}\{[^{}]*\bbackground(-color|-image)?\s*:|<(body|html)\b[^>]*\b(background|bgcolor)"#) ? .own
            : Self.has(html, #"\bbackground(-color)?\s*[:=]|[\s;{"']color\s*:\s*(#|rgb|hsl|black|dark|navy|white)|\bfillStyle\b|\bstrokeStyle\b|\bbgcolor\b"#) ? .light : .bare
        fills = Self.has(html, #"\b100[dsl]?vh\b|(html|body)[^{}<>]{0,40}\{[^{}]*\bheight\s*:\s*100%|innerHeight"#)
    }

    private static func has(_ s: String, _ pattern: String) -> Bool { s.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }

    /// Something happens in it, or it was given a look.
    static func runs(_ html: String) -> Bool {
        has(html, #"<script\b|<canvas\b|<style\b|<svg\b|\son(click|input|change|pointer\w+|touch\w+|mouse\w+|key\w+)\s*="#) || html.components(separatedBy: "style=").count > 4
    }

    /// It loads something, or wants what the app doesn't give it.
    public static func needsOutside(_ html: String) -> Bool {
        has(html, #"<script\b[^>]*\bsrc\s*=|<link\b[^>]*\bhref\s*=(?!\s*["']?data:)|@import\b|<(iframe|frame|object|embed|portal)\b"#)
            || has(html, #"<(img|audio|video|source|track|input)\b[^>]*\bsrc\s*=(?!\s*(["']\s*)?(data:|#)|\s*(""|''))"#)
            || has(html, #"\burl\(\s*["']?\s*(https?:)?//|\.src\s*=\s*["'`]\s*(?!data:)[^"'`\s]|<image\b[^>]*href\s*=\s*["']?\s*(https?:)?//"#)
            || has(html, #"\bfetch\s*\(|\bnew\s+(XMLHttpRequest|WebSocket|EventSource|Worker|SharedWorker|WebTransport)\b|\bimportScripts\b|\bsendBeacon\b"#)
            || has(html, #"\bimport\s*\(|\bimport\s+[\w{*"'][^;\n]*["']|<script\b[^>]*\btype\s*=\s*["']?(importmap|text/babel)"#)
            || has(html, #"\bhub\s*\.\s*(ai|ask|fetch|storage|complete)|\bwindow\.(hub|claude)\b|\bclaude\.complete\b"#)
    }

    private static func heading(_ html: String) -> String? {
        guard let r = html.range(of: #"<h[23]\b[^>]*>[^<]+"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let t = html[r].drop { $0 != ">" }.dropFirst().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return t.isEmpty ? nil : String(t.prefix(60))
    }

    /// It's a drawing, too: what's in it is checked like one.
    public var draws: Bool { Self.has(code, #"<(svg|canvas)\b"#) }

    /// What stands in it to read, and what its parts are called.
    public var words: String {
        let bare = code.replacingOccurrences(of: #"<(script|style)\b[\s\S]*?(</\1\s*>|$)"#, with: " ", options: [.regularExpression, .caseInsensitive])
        return bare.replacingOccurrences(of: #"<!--|-->"#, with: " ", options: .regularExpression).replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
    }

    // MARK: closed off

    /// No sound or film by address either: a playlist in the page can name one on the internet.
    public static let policy = "default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; media-src 'none'; "
        + "connect-src 'none'; frame-src 'none'; child-src 'none'; worker-src 'none'; object-src 'none'; manifest-src 'none'; base-uri 'none'; form-action 'none'"

    /// The whole document: the policy and `head` first, then the page as it was written. Its own
    /// <html> and <head> after that are read as part of this one.
    public static func document(_ html: String, head: String = "") -> String {
        "<!doctype html><html><head><meta charset=\"utf-8\"><meta http-equiv=\"x-dns-prefetch-control\" content=\"off\"><meta http-equiv=\"Content-Security-Policy\" content=\"\(policy)\">"
            + "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\(head)\n" + html
    }

    /// Where it may take its web view: only the empty address it was opened at.
    public static func mayOpen(_ address: String?) -> Bool {
        guard let a = address?.lowercased() else { return false }
        return a == "about:blank" || a.hasPrefix("about:blank#")
    }

    /// Runs before anything of its own, in every frame. What it keeps is gone when it is.
    public static let wall = #"""
    (() => {
      const w = window, put = (o, n, value) => { try { Object.defineProperty(o, n, { value, writable: false, enumerable: false, configurable: false }); } catch (e) { try { o[n] = value; } catch (x) {} } };
      for (const n of ['XMLHttpRequest', 'WebSocket', 'WebSocketStream', 'WebTransport', 'EventSource', 'RTCPeerConnection', 'webkitRTCPeerConnection', 'Worker', 'SharedWorker', 'PaymentRequest', 'ApplePaySession']) put(w, n, undefined);
      put(w, 'fetch', () => Promise.reject(new TypeError('No internet here')));
      put(w, 'open', () => null);
      if (w.Navigator) for (const n of ['sendBeacon', 'share', 'canShare', 'serviceWorker', 'credentials', 'geolocation', 'mediaDevices']) put(Navigator.prototype, n, n === 'sendBeacon' || n === 'canShare' ? () => false : undefined);
      // while a model on the phone needs it, what moves waits
      const ask = w.requestAnimationFrame.bind(w), later = [], held = []; let rests = false;
      put(w, 'requestAnimationFrame', f => { if (!rests) return ask(f); later.push(f); return 0; });
      put(w, '__rest', on => {
        rests = !!on;
        // only what this stopped goes on: some wait for a tap
        if (rests) for (const a of document.getAnimations ? document.getAnimations() : []) { if (a.playState === 'running') { try { a.pause(); held.push(a); } catch (e) {} } }
        else for (const a of held.splice(0)) { try { a.play(); } catch (e) {} }
        if (!rests) for (const f of later.splice(0)) ask(f);
      });
      for (const n of ['localStorage', 'sessionStorage']) {
        const m = new Map();
        put(w, n, { getItem: k => m.has(String(k)) ? m.get(String(k)) : null, setItem: (k, v) => { m.set(String(k), String(v)); }, removeItem: k => { m.delete(String(k)); }, clear: () => m.clear(), key: i => [...m.keys()][i] ?? null, get length() { return m.size; } });
      }
    })();
    """#
}
