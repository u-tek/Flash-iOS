/*
 * PageWall.swift — a page that was made for a profile (or came with one from someone else) has
 * no internet at all: nothing it loads, opens or sends gets off the phone. That matters because
 * a page can be given the user's own things (PageData). There's more than one wall:
 *
 *   - the policy, which stands before anything of the page's own, wherever its <head> is
 *   - `script`, which takes away what could connect before the page's scripts run, in every frame
 *   - `watch`, from a world the page can't reach: a frame inside the page is taken out again. It
 *     doesn't see into shadow trees, so `script` watches over those as they're made, and they can
 *     only be made by a script: a frame in one can be a window `script` never ran in
 *   - where it may go (`mayOpen`): nowhere. A link does nothing, an address can carry things out
 *   - in the app, a proxy that isn't there for whatever would still find a way (ProfileWeb)
 */

import Foundation

public enum PageWall {
    /// No sound or film by address: a playlist in the page itself can name one on the internet.
    public static let policy = "default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; media-src 'none'; "
        + "connect-src 'none'; frame-src 'none'; child-src 'none'; worker-src 'none'; object-src 'none'; manifest-src 'none'; base-uri 'none'; form-action 'none'; webrtc 'block'"

    /// What a script is told when it tries.
    public static let no = "Pages have no internet"

    /// The whole document: the policy and `head` first, then the page as it was written. A page's
    /// own <html> and <head> after that are read as part of this one, so nothing of it, not even
    /// what stands before its <head>, comes before the policy.
    public static func document(_ html: String, head: String) -> String {
        "<!doctype html><html><head><meta http-equiv=\"x-dns-prefetch-control\" content=\"off\"><meta http-equiv=\"Content-Security-Policy\" content=\"\(policy)\">\(head)\n"
            + html.replacingOccurrences(of: "shadowrootmode", with: "data-shadow", options: [.caseInsensitive, .literal])
    }

    /// Where a page may take its web view: only the empty address it was opened at.
    public static func mayOpen(_ address: String?) -> Bool {
        guard let a = address?.lowercased() else { return false }
        return a == "about:blank" || a.hasPrefix("about:blank#")
    }

    /// Runs before anything of the page's own, in the page and in frames it might make.
    public static let script = #"""
    (() => {
      const w = window, put = (o, n, value) => { try { Object.defineProperty(o, n, { value, writable: false, enumerable: false, configurable: false }); } catch (e) { try { o[n] = value; } catch (x) {} } };
      for (const n of ['XMLHttpRequest', 'WebSocket', 'WebSocketStream', 'WebTransport', 'EventSource', 'RTCPeerConnection', 'webkitRTCPeerConnection', 'mozRTCPeerConnection', 'RTCIceGatherer', 'Worker', 'SharedWorker', 'XSLTProcessor', 'PresentationRequest', 'ApplePaySession', 'PaymentRequest']) put(w, n, undefined);
      put(w, 'fetch', () => Promise.reject(new TypeError('Pages have no internet')));
      put(w, 'open', () => null);
      if (w.Navigator) for (const n of ['sendBeacon', 'share', 'canShare', 'registerProtocolHandler', 'serviceWorker', 'credentials']) put(Navigator.prototype, n, n === 'sendBeacon' || n === 'canShare' ? () => false : undefined);
      // no frames in shadow trees. What this needs is taken before the page can change it.
      const run = Reflect.apply, E = Element.prototype, shadow = E.attachShadow, find = DocumentFragment.prototype.querySelector, drop = E.remove, Watch = MutationObserver, look = Watch.prototype.observe;
      put(E, 'attachShadow', w !== w.top ? undefined : function (o) {   // a frame's own would stop watching when the frame goes
        const root = run(shadow, this, [{ mode: o.mode, delegatesFocus: !!o.delegatesFocus, slotAssignment: o.slotAssignment || 'named' }]);
        run(look, new Watch(() => { let x; while ((x = run(find, root, ['iframe,frame,object,embed']))) run(drop, x, []); }), [root, { childList: true, subtree: true }]);
        return root;
      });
      // these would make them out of HTML
      for (const o of [E, w.ShadowRoot && ShadowRoot.prototype]) if (o) put(o, 'setHTMLUnsafe', function (h) { this.innerHTML = h; });
      put(Document, 'parseHTMLUnsafe', undefined);
      const low = String.prototype.toLowerCase, has = String.prototype.includes, ends = String.prototype.endsWith;
      for (const n of ['write', 'writeln']) {
        const old = Document.prototype[n];
        put(Document.prototype, n, function (...a) {
          let t = '', p = '';
          for (let i = 0; i < a.length; i++) t += a[i];
          const l = run(low, t, []);
          if (run(has, l, ['<template'])) return;
          for (let i = 0; i < 8; i++) { p += '<template'[i]; if (run(ends, l, [p])) return; }
          run(old, this, [t]);
        });
      }
    })();
    """#

    /// Runs in a world of its own: the page can't stop it or see it.
    public static let watch = #"""
    (() => {
      const bad = 'iframe,frame,frameset,object,embed,portal,fencedframe,link,base';
      const clean = n => { if (n.nodeType !== 1) return; if (n.matches(bad)) { n.remove(); return; } n.querySelectorAll(bad).forEach(x => x.remove()); };
      new MutationObserver(all => { for (const m of all) for (const n of m.addedNodes) clean(n); }).observe(document, { childList: true, subtree: true });
      if (document.documentElement) clean(document.documentElement);
    })();
    """#

    static let elsewhere = "scripts, styles or fonts from elsewhere"
    public static let scripts = "loading or sending from a script"

    /// What in a page counts on the internet, in words a model can act on.
    public static func wants(_ html: String) -> [String] {
        func has(_ pattern: String) -> Bool { html.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        var out: [String] = []
        if has(#"\bhub\s*\.\s*fetch\s*\("#) || has(#"(^|[^.\w])(window\.)?fetch\s*\("#) || has(#"\bnew\s+(XMLHttpRequest|WebSocket|EventSource|WebTransport|(webkit)?RTCPeerConnection)\b|\bsendBeacon\s*\("#) { out.append(scripts) }
        if has(#"<script[^>]+\bsrc\s*=|<link\b[^>]+\bhref\s*=|@import\b"#) { out.append(elsewhere) }
        if has(#"\bsrc\s*=\s*["']?\s*(https?:)?//|url\(\s*["']?\s*(https?:)?//|\.src\s*=\s*["'`]\s*(https?:)?//"#), !out.contains(elsewhere) { out.append("pictures or sound from an address") }
        if has(#"<(iframe|object|embed)\b"#) { out.append("frames") }
        if has(#"<a\b[^>]+\bhref\s*=\s*["']?\s*(https?:)?//|\blocation(\.href)?\s*=\s*["'`]\s*https?:"#) { out.append("links") }
        return out
    }
}
