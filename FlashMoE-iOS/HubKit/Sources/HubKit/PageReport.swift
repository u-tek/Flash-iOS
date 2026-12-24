/*
 * PageReport.swift — trying out a page the model made: the scripts that watch it and press
 * its buttons, what they found, and how the model is told.
 */

import Foundation

public struct PageReport: Sendable, Equatable {
    public struct Problem: Sendable, Equatable {
        /// "TypeError: x is null, when “Start” is pressed"
        public var text: String
        /// Where, when it's known: a file and a line in it.
        public var file: String?
        public var line: Int?
        public init(_ text: String, file: String? = nil, line: Int? = nil) { self.text = text; self.file = file; self.line = line }
    }

    public var title = ""
    /// The start of what can be read on it.
    public var text = ""
    public var problems: [Problem] = []
    /// Buttons and links that were pressed.
    public var pressed = 0
    /// How it looks.
    public var picture: Attachment?
    /// Pictures it links that no photo was found for.
    public var noPhoto: [String] = []

    public init() {}
    public var isFine: Bool { problems.isEmpty }

    /// What the scripts found, as `PageProbe.look` returns it, with what the code itself shows.
    /// `files`: what can be read as text; `there`: everything in the folder.
    /// `online`: whether the phone has a connection (without one, what didn't load isn't the page's fault).
    public init(_ found: JSONValue, files: [String: String], there: Set<String> = [], online: Bool = true) {
        title = found["title"]?.stringValue ?? ""
        text = found["text"]?.stringValue ?? ""
        pressed = found["pressed"]?.intValue ?? 0
        let names = there.union(files.keys)
        var gone: Set<String> = []
        for (file, code) in files.sorted(by: { $0.key < $1.key }) where file.hasSuffix(".html") || file.hasSuffix(".htm") {
            for m in PageWriting.missing(code, having: names) where gone.insert(m).inserted { problems.append(Problem("\(m) is linked but doesn't exist", file: file)) }
        }
        for e in found["errors"]?.arrayValue ?? [] {
            let kind = e["kind"]?.stringValue, what = e["text"]?.stringValue ?? "", when = e["doing"]?.stringValue ?? ""
            if kind == "load" {
                if gone.contains(where: { what.hasSuffix("/" + $0) }) || !online || there.contains(where: { what.hasSuffix("/" + $0) }) { continue }
                problems.append(Problem("\(what) didn't load"))
                continue
            }
            var file = e["file"]?.stringValue, line = e["line"]?.intValue
            if file?.isEmpty != false || line == 0 { file = nil; line = nil }
            if let f = file, !names.contains(f) { file = f.isEmpty ? nil : f; if files[f] == nil { line = nil } }
            problems.append(Problem(what + (when.isEmpty ? "" : ", when \(when)"), file: file, line: line))
        }
        for s in PageWriting.slips(files) { problems.append(Problem(s.text, file: s.file, line: Self.line(of: s.at, in: files[s.file] ?? ""))) }
        if let words = found["overEarly"]?.stringValue {
            problems.append(Problem("“\(words)” already shows before anything is pressed. One screen at a time: what isn't in use gets display: none"))
        }
        if found["blank"]?.boolValue == true { problems.append(Problem("The page is empty: nothing can be seen on it")) }
        let width = found["width"]?.intValue ?? 390
        for w in found["wide"]?.arrayValue ?? [] {
            problems.append(Problem("\(w["what"]?.stringValue ?? "Something") sticks out on a phone: it reaches \(w["to"]?.intValue ?? 0) px on a screen \(width) px wide"))
        }
        for h in found["hidden"]?.arrayValue?.compactMap(\.stringValue) ?? [] { problems.append(Problem("Most of it can't be seen: \(h)")) }
        if let b = found["overAgain"]?.stringValue {
            problems.append(Problem("The game is over within half a second of pressing “\(b)”. Starting has to put everything back (positions, direction, score), and what moves in steps needs setInterval(step, 150), not requestAnimationFrame"))
        }
        let dead = found["dead"]?.arrayValue?.compactMap(\.stringValue) ?? []
        if !dead.isEmpty { problems.append(Problem((dead.count == 1 ? "This does nothing when pressed: " : "These do nothing when pressed: ") + dead.map { "“\($0)”" }.joined(separator: ", "))) }
        for l in found["lost"]?.arrayValue?.compactMap(\.stringValue) ?? [] { problems.append(Problem("A link goes to \(l), which isn't on the page")) }
        for f in found["faint"]?.arrayValue?.compactMap(\.stringValue) ?? [] { problems.append(Problem("Can't be read: \(f)")) }
        for (file, code) in files.sorted(by: { $0.key < $1.key }) {
            for l in PageWriting.leftOut(code) { problems.append(Problem("Something is left out: “\(l.prefix(90))”", file: file, line: Self.line(of: l, in: code))) }
        }
        if problems.count > 8 { problems = Array(problems.prefix(8)) }
    }

    private static func line(of s: String, in code: String) -> Int? {
        code.range(of: s).map { code[..<$0.lowerBound].reduce(1) { $1 == "\n" ? $0 + 1 : $0 } }
    }

    /// The problems, numbered, each with the lines of code around it.
    public func list(_ files: [String: String]) -> String {
        problems.enumerated().map { i, p in
            var s = "\(i + 1). \(p.text)"
            if let f = p.file { s += p.line.map { " (\(f), line \($0))" } ?? " (\(f))" }
            if let f = p.file, let n = p.line, let lines = files[f]?.components(separatedBy: "\n"), n <= lines.count {
                let around = max(1, n - 1)...min(lines.count, n + 1)
                s += ":\n" + around.map { "   " + lines[$0 - 1].prefix(200) }.joined(separator: "\n")
            }
            return s
        }.joined(separator: "\n")
    }

    /// Told to a model that writes files with tools, along with its tools' results.
    public func forTools(_ files: [String: String]) -> String {
        if isFine { return "The app opened the page at phone size\(pressed > 0 ? " and pressed \(pressed) button\(pressed == 1 ? "" : "s")" : ""): it works." }
        return "The app opened the page at phone size. Not right yet:\n" + list(files) + "\nFix this with edit_file."
    }

    /// Told to a model that writes the page into its reply.
    public func forReply(_ files: [String: String], more: String = "") -> String {
        "The app opened the page on a phone and tried it. This has to be fixed:\n" + ([list(files), more].filter { !$0.isEmpty }.joined(separator: "\n")) + """
        \n
        Reply only with the changes, each as a block like this, with the lines to replace copied exactly from your page:
        <<<<<<< SEARCH
        old lines
        =======
        new lines
        >>>>>>> REPLACE
        """
    }
}

/// What a page is watched and tried with. Plain web code, so it runs in any browser.
public enum PageProbe {
    /// Goes in before anything of the page's own: notes what goes wrong and what listens to presses.
    public static let watch = #"""
    (() => {
      if (window.__probe) return;
      const p = window.__probe = { errors: [], doing: '', heard: new WeakSet(), everywhere: false };
      const presses = ['click', 'pointerdown', 'pointerup', 'mousedown', 'mouseup', 'touchstart', 'touchend', 'submit', 'change', 'input'];
      const place = f => { try { const u = new URL(f, location.href); return u.host === location.host && u.protocol === location.protocol ? decodeURIComponent(u.pathname).replace(/^\/+/, '') || 'index.html' : ''; } catch (e) { return ''; } };
      const add = (kind, text, file, line) => {
        text = String(text).replace(/^Uncaught (\(in promise\) )?/, '').slice(0, 300);
        const had = p.errors.find(e => e.kind === kind && e.text === text);
        if (had) { had.times++; return; }
        if (p.errors.length < 20) p.errors.push({ kind, text, file: file || '', line: line || 0, doing: p.doing, times: 1 });
      };
      const from = e => { // the page's own place in an error's stack
        for (const l of String(e && e.stack || '').split('\n')) { const m = l.match(/((?:[a-z-]+:)?\/\/[^\s()@]*?):(\d+)(?::\d+)?\)?$/i) || l.match(/@?([^\s()@]+):(\d+):\d+\)?$/); if (m) { const f = place(m[1]); if (f) return [f, +m[2]]; } }
        return ['', 0];
      };
      const words = e => e && e.message !== undefined ? (e.name || 'Error') + ': ' + e.message : typeof e === 'string' ? e : (() => { try { return JSON.stringify(e); } catch (x) { return String(e); } })();
      addEventListener('error', e => {
        const t = e.target;
        if (t && t !== window && t.tagName) { const u = t.currentSrc || t.src || t.href || ''; if (u && !String(u).startsWith('data:')) add('load', u); return; }
        let at = [place(e.filename || ''), e.lineno || 0];
        if (!at[0] || !at[1]) at = from(e.error);
        add('error', e.error ? words(e.error) : e.message || 'Script error', at[0], at[1]);
      }, true);
      addEventListener('unhandledrejection', e => { const at = from(e.reason); add('error', words(e.reason), at[0], at[1]); });
      const error = console.error.bind(console);
      console.error = (...a) => { const e = a.find(x => x && x.stack), at = from(e); add('error', a.map(words).join(' '), at[0], at[1]); error(...a); };
      const listen = EventTarget.prototype.addEventListener;
      EventTarget.prototype.addEventListener = function (type, ...rest) {
        if (presses.includes(type) && rest[0]) { if (this === window || this === document || this === document.documentElement) { if (type !== 'touchstart') p.everywhere = true; } else if (this) p.heard.add(this); }
        return listen.call(this ?? window, type, ...rest);
      };
      window.alert = () => {}; window.confirm = () => true; window.prompt = (m, d) => d ?? 'Test'; window.print = () => {}; window.open = () => null;
    })();
    """#

    /// Runs once the page has loaded (the body of an async function): looks at it, presses
    /// everything that can be pressed, and returns what it found as JSON.
    public static let look = #"""
    const p = window.__probe || { errors: [], heard: new WeakSet(), everywhere: true }, wait = ms => new Promise(r => setTimeout(r, ms));
    for (let i = 0, n = -1; i < 25 && (document.readyState !== 'complete' || n !== p.errors.length || i < 4); i++) { n = p.errors.length; await wait(120); }
    const width = innerWidth, body = document.body || document.documentElement;
    const seen = e => { const r = e.getBoundingClientRect(), s = getComputedStyle(e); return r.width > 1 && r.height > 1 && s.visibility !== 'hidden' && s.display !== 'none' && +s.opacity > 0.05; };
    const label = e => ((e.getAttribute('aria-label') || e.innerText || e.value || e.title || e.id || e.className || e.tagName) + '').replace(/\s+/g, ' ').trim().slice(0, 40);
    const what = e => e.tagName.toLowerCase() + (e.id ? '#' + e.id : typeof e.className === 'string' && e.className.trim() ? '.' + e.className.trim().split(/\s+/)[0] : '');
    const out = { title: document.title, text: (body.innerText || '').replace(/\s+/g, ' ').trim().slice(0, 500), width, pressed: 0, wide: [], dead: [], lost: [], faint: [] };
    const all = Array.from(body.querySelectorAll('*')).slice(0, 4000);
    out.blank = !out.text && !all.some(e => /^(canvas|svg|img|video|input|button|iframe)$/i.test(e.tagName) && seen(e));

    // wider than the screen, and nothing around it scrolls sideways or cuts it off
    if (document.documentElement.scrollWidth > width + 2) {
      const cut = e => { for (let q = e.parentElement; q && q !== document.documentElement; q = q.parentElement) { const o = getComputedStyle(q).overflowX; if (o !== 'visible' && q !== document.body) return true; } return false; };
      for (const e of all) {
        const r = e.getBoundingClientRect();
        if (r.right + scrollX > width + 2 && r.width > 1 && getComputedStyle(e).position !== 'fixed' && !out.wide.some(w => w.e.contains(e)) && !cut(e)) out.wide.push({ e, what: what(e), to: Math.round(r.right + scrollX) });
        if (out.wide.length === 3) break;
      }
      if (!out.wide.length) out.wide.push({ e: body, what: 'the page', to: document.documentElement.scrollWidth });
      out.wide = out.wide.map(w => ({ what: w.what, to: w.to }));
    }

    // letters in nearly the colour of what's behind them
    const rgb = c => { const m = c.match(/[\d.]+/g); return m && /^rgb/.test(c) ? m.map(Number) : null; };
    const bright = c => { const f = v => (v /= 255) <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; return 0.2126 * f(c[0]) + 0.7152 * f(c[1]) + 0.0722 * f(c[2]); };
    for (const e of all) {
      if (out.faint.length === 3) break;
      if (!Array.from(e.childNodes).some(n => n.nodeType === 3 && n.data.trim().length > 1) || /^(script|style|option|noscript)$/i.test(e.tagName) || !seen(e)) continue;
      const s = getComputedStyle(e), c = rgb(s.color);
      if (!c || (c[3] ?? 1) < 0.5 || s.webkitBackgroundClip === 'text' || s.backgroundClip === 'text' || s.mixBlendMode !== 'normal') continue;
      let back = null;
      for (let q = e; q; q = q.parentElement) {
        const t = getComputedStyle(q), b = rgb(t.backgroundColor);
        if (t.backgroundImage !== 'none' || t.position === 'absolute' || t.position === 'fixed' || t.backdropFilter && t.backdropFilter !== 'none') { back = undefined; break; }
        if (b && (b[3] ?? 1) > 0.95) { back = b; break; }
        if (b && (b[3] ?? 1) > 0.05) { back = undefined; break; }
      }
      if (back === undefined) continue;
      back = back || (matchMedia('(prefers-color-scheme: dark)').matches && /dark/.test(getComputedStyle(document.documentElement).colorScheme) ? [18, 18, 18] : [255, 255, 255]);
      const a = bright(c), b = bright(back), ratio = (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
      if (ratio < 1.6) out.faint.push('“' + label(e) + '” (' + what(e) + ') is ' + s.color + ' on rgb(' + back.slice(0, 3).join(', ') + ')');
    }

    // what a game says at its end, when it can be seen
    const shown = e => e.checkVisibility ? e.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true }) : seen(e);
    const over = () => Array.from(body.querySelectorAll('*')).find(e => Array.from(e.childNodes).some(n => n.nodeType === 3 && /\bgame over\b|\byou (lose|lost|died|crashed)\b/i.test(n.data)) && !/^(script|style)$/i.test(e.tagName) && seen(e) && shown(e));
    const early = over();
    if (early) out.overEarly = label(early);

    // press everything once, with the fields filled in; nothing may leave the page
    const everywhere = p.everywhere;   // before this script listens itself
    addEventListener('click', e => { const a = e.target.closest && e.target.closest('a[href]'); if (a && !(a.getAttribute('href') || '').startsWith('#') && !/^javascript:/i.test(a.getAttribute('href'))) e.preventDefault(); });
    addEventListener('submit', e => e.preventDefault());
    const alive = e => {
      if (everywhere || e.disabled || e.closest('summary,label,[popovertarget],[commandfor]') || (e.form && e.type !== 'button') || e.type === 'reset') return true;
      for (let q = e; q; q = q.parentElement) if (p.heard.has(q) || presses.some(t => q['on' + t])) return true;
      return Array.from(e.querySelectorAll('*')).some(k => p.heard.has(k) || k.onclick);
    };
    const presses = ['click', 'pointerdown', 'pointerup', 'mousedown', 'mouseup', 'touchstart', 'touchend'];
    for (const f of body.querySelectorAll('input,textarea')) {
      if (f.value || !seen(f) || /^(checkbox|radio|file|submit|button|hidden|range|color)$/.test(f.type)) continue;
      f.value = { number: '3', email: 'test@example.com', tel: '5550100', date: '2027-01-15', time: '10:00', url: 'https://example.com' }[f.type] ?? 'Test';
      f.dispatchEvent(new Event('input', { bubbles: true })); f.dispatchEvent(new Event('change', { bubbles: true }));
    }
    const done = new Set(), until = Date.now() + 6000;
    for (let round = 0; round < 2; round++) {   // the first presses may bring up more
      const list = Array.from(body.querySelectorAll('button,[onclick],[role=button],input[type=button],input[type=submit],input[type=checkbox],a[href^="#"]')).filter(e => !done.has(e) && seen(e)).slice(0, 30);
      for (const e of list) {
        if (Date.now() > until) break;
        done.add(e);
        if (!e.isConnected || e.disabled) continue;
        const name = label(e), href = e.getAttribute('href') || '';
        if (/^#./.test(href)) { if (!alive(e) && !document.getElementById(decodeURIComponent(href.slice(1))) && !document.getElementsByName(href.slice(1)).length && out.lost.length < 3) out.lost.push(href); }
        else if (!alive(e) && out.dead.length < 6 && !out.dead.includes(name)) out.dead.push(name);
        p.doing = '“' + name + '” is pressed';
        for (const t of ['pointerdown', 'mousedown', 'pointerup', 'mouseup']) e.dispatchEvent(new (t[0] === 'p' && window.PointerEvent ? PointerEvent : MouseEvent)(t, { bubbles: true, cancelable: true }));
        try { e.click(); } catch (x) {}
        out.pressed++;
        await wait(50);
      }
    }
    if (body.querySelector('canvas') || !out.pressed) for (const key of ['ArrowUp', 'ArrowLeft', 'ArrowDown', 'ArrowRight', ' ', 'Enter']) {
      p.doing = 'the ' + (key === ' ' ? 'space bar' : key) + ' key is pressed';
      for (const t of ['keydown', 'keyup']) (document.activeElement || body).dispatchEvent(new KeyboardEvent(t, { key, code: key === ' ' ? 'Space' : key, bubbles: true, cancelable: true }));
      await wait(40);
    }
    p.doing = '';
    await wait(250);

    // a game that's over: starting again has to last longer than a moment
    const end = !early && over();
    if (end) {
      const again = Array.from(body.querySelectorAll('button,[role=button],input[type=button]')).filter(e => seen(e) && shown(e) && !e.disabled)
        .find(e => /again|restart|retry|start|play|new game/i.test(label(e)));
      if (again) {
        const name = label(again);
        p.doing = '“' + name + '” is pressed';
        try { again.click(); } catch (x) {}
        await wait(500);
        if (over()) out.overAgain = name;
        p.doing = '';
      }
    }

    // or its start button, which goes away and is back at once
    if (!early && !out.overAgain) {
      const go = Array.from(body.querySelectorAll('button,[role=button]')).find(e => seen(e) && shown(e) && !e.disabled && /^\W*(start|play|again|restart|retry|new game|play again|try again)\b/i.test(label(e)));
      if (go) {
        const name = label(go);
        p.doing = '“' + name + '” is pressed';
        try { go.click(); } catch (x) {}
        await wait(60);
        const left = !go.isConnected || !seen(go) || !shown(go);
        await wait(440);
        if (left && go.isConnected && seen(go) && shown(go)) out.overAgain = name;
        p.doing = '';
      }
    }

    // a box that cuts off most of what's in it, like a game board whose squares lie under each other
    out.hidden = [];
    for (const e of Array.from(body.querySelectorAll('*')).slice(0, 4000)) {
      if (out.hidden.length === 2) break;
      if (e.clientHeight < 100 || e.scrollHeight < 3 * e.clientHeight || !/hidden|clip/.test(getComputedStyle(e).overflowY) || !seen(e)) continue;
      const kids = Array.from(e.children), one = kids[0], same = kids.filter(k => k.className === one?.className).length;
      const stacked = same > 8 && !/grid|flex/.test(getComputedStyle(e).display) && getComputedStyle(one).position === 'static';
      out.hidden.push(what(e) + ' is ' + e.clientHeight + ' px tall and hides the rest of the ' + e.scrollHeight + ' px in it'
        + (stacked ? '. Its ' + same + ' ' + what(one) + ' lie under each other: it needs display: grid with grid-template-columns' : ''));
    }
    out.errors = p.errors;
    return JSON.stringify(out);
    """#
}
