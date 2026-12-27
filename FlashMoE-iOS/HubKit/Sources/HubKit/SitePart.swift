/*
 * SitePart.swift — a part of a made page that was tapped: what to call it, what can be done
 * with it in one tap, and what the model is told about it. Also the script that finds it.
 */

import Foundation

public struct SitePart: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case headline, words, button, picture, list, menu, header, footer, form, drawing, section }

    /// Where it is in the page, as CSS says it.
    public var selector: String
    public var kind: Kind
    /// What it reads.
    public var text: String

    public init(selector: String, kind: Kind, text: String) { self.selector = selector; self.kind = kind; self.text = text }

    /// From what the page's script says about the tapped element.
    public init?(selector: String, tag: String, role: String = "", text: String = "") {
        let s = selector.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s.count < 600 else { return nil }
        self.init(selector: s, kind: Self.kind(tag.lowercased(), role.lowercased()),
                  text: String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(160)))
    }

    static func kind(_ tag: String, _ role: String) -> Kind {
        if role == "button" { return .button }
        if role == "img" { return .picture }
        if role == "navigation" { return .menu }
        switch tag {
        case "h1", "h2", "h3", "h4", "h5", "h6": return .headline
        case "p", "blockquote", "span", "label", "small", "strong", "em", "figcaption", "pre", "code", "address", "time": return .words
        case "a", "button", "summary": return .button
        case "img", "picture", "video", "svg", "figure": return .picture
        case "ul", "ol", "dl", "table", "li": return .list
        case "nav": return .menu
        case "header": return .header
        case "footer": return .footer
        case "form", "input", "textarea", "select", "fieldset": return .form
        case "canvas": return .drawing
        default: return .section
        }
    }

    /// "Headline"
    public var name: String {
        switch kind {
        case .headline: return "Headline"
        case .words: return "Text"
        case .button: return "Button"
        case .picture: return "Picture"
        case .list: return "List"
        case .menu: return "Menu"
        case .header: return "Top"
        case .footer: return "Foot"
        case .form: return "Form"
        case .drawing: return "Picture"
        case .section: return "Section"
        }
    }

    /// "the headline"
    public var theName: String { "the " + name.lowercased() }

    /// What a tap can ask for.
    public var changes: [String] {
        switch kind {
        case .headline: return ["Shorter", "Bigger", "Say it differently"]
        case .words: return ["Shorter", "Say it differently", "Remove"]
        case .button: return ["Bigger", "Another colour", "Remove"]
        case .picture: return ["Another picture", "Bigger", "Remove"]
        case .list: return ["Add one", "Shorter", "Remove"]
        case .menu: return ["Simpler", "Keep it on top", "Remove"]
        case .header: return ["Darker", "Simpler", "Another picture"]
        case .footer: return ["Add a map", "Simpler", "Remove"]
        case .form: return ["Simpler", "Add a field", "Remove"]
        case .drawing: return ["Bigger", "Other colours"]
        case .section: return ["More space", "Another colour", "Remove"]
        }
    }

    /// What can be asked for with nothing tapped.
    public static func changes(_ kind: Building.Kind) -> [String] {
        switch kind {
        case .website: return ["Make it dark", "Other colours", "Add pictures", "Add a map"]
        case .app: return ["Make it dark", "Simpler", "Keep what I enter"]
        case .game: return ["Harder", "Easier", "Add sound", "Keep the best score"]
        case .dashboard: return ["Make it dark", "Another chart", "Bigger numbers"]
        }
    }

    /// How the change stands in the chat: "Headline: shorter".
    public func said(_ words: String) -> String {
        let w = words.trimmingCharacters(in: .whitespacesAndNewlines)
        // "Say it differently" → "say it differently", but "NASA in blue" stays
        let first = w.prefix(1).lowercased(), rest = w.dropFirst()
        let isName = rest.first?.isUppercase == true || w.hasPrefix("I ") || w.hasPrefix("I’") || w.hasPrefix("I'")
        return "\(name): " + (isName ? w : first + rest)
    }

    /// What the model is told besides, so it changes the right thing.
    public var note: String {
        "\n\n(The user tapped \(theName) in the page and means it: the element at `\(selector)`"
            + (text.isEmpty ? "" : ", which reads “\(text)”") + ". Change that and leave the rest as it is.)"
    }

    // MARK: In the page

    /// Runs apart from the page's own scripts. `hubPick.on(true)`: a tap chooses a part instead
    /// of pressing it. The outline is in the page, so it scrolls with it.
    public static let script = #"""
    (() => {
      if (globalThis.hubPick) return;
      let on = false, box = null, el = null;
      const tell = v => { try { webkit.messageHandlers.part.postMessage(v); } catch (e) {} };
      const rect = e => { const r = e.getBoundingClientRect(); return { x: r.left + scrollX, y: r.top + scrollY, w: r.width, h: r.height }; };
      const layer = css => { const d = document.createElement('div'); d.setAttribute('aria-hidden', 'true');
        d.style.cssText = 'all:initial;position:absolute;pointer-events:none;z-index:2147483647;box-sizing:border-box;' + css; document.documentElement.appendChild(d); return d; };
      const place = (d, e, pad) => { const r = rect(e), w = document.documentElement.clientWidth + scrollX, x = Math.max(scrollX + 5, r.x - pad), y = Math.max(5, r.y - pad);
        d.style.left = x + 'px'; d.style.top = y + 'px'; d.style.width = Math.min(w - 5, r.x + r.w + pad) - x + 'px'; d.style.height = r.y + r.h + pad - y + 'px'; };
      const spec = e => {
        const out = [];
        while (e && e.nodeType === 1 && e !== document.body && e !== document.documentElement) {
          if (e.id && document.querySelectorAll('#' + CSS.escape(e.id)).length === 1) { out.unshift('#' + CSS.escape(e.id)); break; }
          const t = e.tagName.toLowerCase(), same = e.parentElement ? [...e.parentElement.children].filter(x => x.tagName === e.tagName) : [];
          const c = [...e.classList].find(x => /^[a-z][\w-]*$/i.test(x));
          out.unshift(t + (c ? '.' + c : '') + (same.length > 1 ? ':nth-of-type(' + (same.indexOf(e) + 1) + ')' : ''));
          e = e.parentElement;
        }
        return out.join(' > ');
      };
      const words = e => [...e.childNodes].some(n => n.nodeType === 3 && n.textContent.trim());
      const pick = t => {
        if (!t || t.nodeType !== 1) return null;
        const whole = t.closest('svg,button,a,select,canvas,video,picture,img');
        if (whole) return whole;
        const list = t.closest('ul,ol,dl,table');
        if (list) return list;
        for (let e = t; e && e !== document.body && e !== document.documentElement; e = e.parentElement) {
          if (/^(H[1-6]|P|BLOCKQUOTE|PRE|NAV|HEADER|FOOTER|SECTION|ARTICLE|ASIDE|FORM|INPUT|TEXTAREA|LABEL|FIGURE|ADDRESS)$/.test(e.tagName)) return e;
          if (/^(DIV|LI|TD)$/.test(e.tagName) && words(e)) return e;
        }
        const last = t.closest('div');
        return last && last.parentElement !== document.body ? last : null;
      };
      const clear = () => { el = null; const b = box; box = null; if (b) { b.style.opacity = '0'; setTimeout(() => b.remove(), 220); } };
      const show = e => {
        const fresh = !box;
        if (fresh) box = layer('border-radius:10px;opacity:0;box-shadow:0 0 0 2px #fff,0 0 0 4.5px rgba(0,0,0,.86);transition:left .3s cubic-bezier(.2,.9,.3,1.1),top .3s cubic-bezier(.2,.9,.3,1.1),width .3s cubic-bezier(.2,.9,.3,1.1),height .3s cubic-bezier(.2,.9,.3,1.1),opacity .18s');
        el = e; place(box, e, fresh ? 14 : 5);
        requestAnimationFrame(() => { if (box && el === e) { box.style.opacity = '1'; place(box, e, 5); } });
      };
      const own = e => { if (!on) return; e.preventDefault(); e.stopImmediatePropagation(); };
      addEventListener('click', e => {
        if (!on) return;
        own(e);
        const t = pick(e.target);
        if (!t || t === el) { clear(); tell(null); return; }
        show(t);
        tell({ selector: spec(t), tag: t.tagName, role: t.getAttribute('role') || '', text: (t.innerText || t.getAttribute('alt') || t.getAttribute('aria-label') || t.value || '').slice(0, 300) });
      }, true);
      for (const k of ['submit', 'dblclick', 'contextmenu']) addEventListener(k, own, true);
      addEventListener('resize', () => { if (box && el) place(box, el, 5); });
      globalThis.hubPick = {
        on: v => { on = v; if (!v) clear(); },
        clear,
        // a light runs over what was changed
        sweep: s => {
          let e = null; try { e = s ? document.querySelector(s) : null; } catch (x) {}
          if (matchMedia('(prefers-reduced-motion: reduce)').matches) return;
          const whole = !e;
          if (e) { const r = e.getBoundingClientRect(); if (r.top < 40 || r.bottom > innerHeight - 40) e.scrollIntoView({ block: 'center', behavior: 'smooth' }); }
          const d = layer('border-radius:10px;background:linear-gradient(' + (whole ? 180 : 100) + 'deg,transparent 34%,rgba(140,140,140,.28) 43%,rgba(255,255,255,.78) 50%,rgba(140,140,140,.28) 57%,transparent 66%);background-size:100% 100%;background-repeat:no-repeat;overflow:hidden');
          if (whole) { d.style.left = '0'; d.style.top = scrollY + 'px'; d.style.width = '100%'; d.style.height = innerHeight + 'px'; } else place(d, e, 6);
          d.style.backgroundSize = whole ? '100% 300%' : '300% 100%';
          const a = whole ? [{ backgroundPosition: '0 100%' }, { backgroundPosition: '0 0%' }] : [{ backgroundPosition: '100% 0' }, { backgroundPosition: '0% 0' }];
          const m = d.animate(a, { duration: whole ? 1100 : 900, delay: whole ? 0 : 260, easing: 'ease-in-out', fill: 'both' });
          m.onfinish = m.oncancel = () => d.remove();
        }
      };
    })();
    """#
}
