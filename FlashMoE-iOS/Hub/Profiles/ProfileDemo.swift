/*
 * ProfileDemo.swift — sample profiles for the pictures CI takes (UIDemo). Written the way a
 * model writes them, so the pictures also show that what the guide describes is what comes out.
 */

import Foundation
import HubKit

@MainActor
enum ProfileDemo {
    static let paper = UUID(uuidString: "5C1E0000-0000-4000-8000-000000000901")!
    static let terminal = UUID(uuidString: "5C1E0000-0000-4000-8000-000000000902")!
    static let study = UUID(uuidString: "5C1E0000-0000-4000-8000-000000000903")!

    static func fill() {
        let shelf = ProfileShelf.shared
        guard shelf.all.isEmpty else { return }
        shelf.demo([(paper, paperDoc, ["habits": habits]), (terminal, terminalDoc, [:]), (study, studyDoc, [:])])
        shelf.keep(paper, "habits", #"[{"n":"Read 20 pages","d":[0,1,2,4]},{"n":"Walk before breakfast","d":[0,1,2,3,4,5]},{"n":"Water the plants","d":[1,4]}]"#)
    }

    private static let paperDoc: JSONValue = [
        "name": "Paper", "symbol": "book", "about": "A warm notebook, with a page for habits",
        "look": ["colors": ["background": ["light": "#F5EEDF", "dark": "#1C1813"], "card": ["light": "#FBF6EA", "dark": "#28221A"], "text": ["light": "#35291A", "dark": "#F0E6D2"], "accent": ["light": "#A64B2A", "dark": "#E08A63"]],
                 "glow": ["#E7A873", "#C9704A"], "font": "serif", "corners": 0.7, "motion": "calm", "backdrop": ["kind": "paper", "strength": 0.35]],
        "home": ["greeting": "{day}, {date}", "show": ["greeting", "page:habits", "waiting", "tiles"], "align": "top", "hint": "Write a thought"],
        "places": ["names": ["journal": "Notebook"], "order": ["journal", "habits", "files"], "hide": ["tonight"]],
        "pages": ["habits": ["title": "Habits", "symbol": "checkmark.circle", "height": 210]],
        "buttons": ["shorter": ["title": "Shorter", "symbol": "scissors", "on": "answer", "does": ["ask": "Say {answer} again in half the words."]]],
        "chat": ["instructions": "Answer in short, warm paragraphs."],
    ]

    private static let terminalDoc: JSONValue = [
        "name": "Terminal", "symbol": "terminal", "about": "An old green screen",
        "look": ["scheme": "dark", "colors": ["background": "#020803", "card": "#07150A", "text": "#6BFF8E", "accent": "#6BFF8E", "onAccent": "#021004", "line": "#1C5A2B"],
                 "glow": ["#1E7A3A", "#0B3D1C"], "font": "mono", "corners": 0, "space": 0.85, "motion": "still", "glass": "solid", "backdrop": ["kind": "lines", "angle": 0, "colors": ["#0B3D1C"], "strength": 0.4]],
        "home": ["greeting": "READY.", "show": ["clock", "greeting", "text:{day} {date}"], "align": "middle", "hint": "> _"],
    ]

    private static let studyDoc: JSONValue = [
        "name": "Study", "symbol": "graduationcap", "about": "Calm, with less in the way",
        "look": ["colors": ["background": ["light": "#EDF3EE", "dark": "#0F1613"], "text": ["light": "#1C2B24", "dark": "#E3EEE8"], "accent": ["light": "#2F6B4F", "dark": "#8FD0AE"]],
                 "glow": ["#8FD0AE", "#4C9A78"], "font": "rounded", "corners": 1.4, "backdrop": ["kind": "gradient", "colors": [["light": "#DDEBE1", "dark": "#14211B"], ["light": "#F6F9F6", "dark": "#0B100E"]], "angle": 180, "strength": 0.8]],
        "home": ["show": ["greeting", "buttons", "places"], "hint": "What are you stuck on?", "mode": "chat"],
        "places": ["hide": ["companions", "tonight", "browser"]],
        "buttons": ["quiz": ["title": "Quiz me", "symbol": "questionmark.bubble", "on": "home", "does": ["ask": "Quiz me on what I learned this week, one question at a time."]],
                    "focus": ["title": "Focus", "symbol": "timer", "on": "home", "does": ["say": ["turn on dark mode"]]]],
    ]

    private static let habits = """
    <h1>Habits</h1><section id="list"></section>
    <form id="f"><input id="new" placeholder="A new habit"><p></p><button>Add</button></form>
    <style>
      .row{display:flex;align-items:center;gap:12px;padding:10px 0;border-bottom:1px solid var(--line)} .row:last-child{border:0}
      .n{flex:1} .d{display:flex;gap:4px} .d i{width:9px;height:9px;border-radius:3px;background:var(--fill)} .d i.on{background:var(--accent)}
      .t{width:28px;height:28px;min-height:0;padding:0;border-radius:50%;background:var(--fill);color:transparent} .t.on{background:var(--accent);color:var(--on-accent)}
      html.card form{display:none}
    </style>
    <script>
      let all = [], today = 5;
      const list = document.getElementById('list');
      async function load(){ all = JSON.parse(await hub.storage.get('habits') || '[]'); draw(); }
      function draw(){
        list.innerHTML = all.length ? '' : '<p class="quiet">Nothing yet</p>';
        all.forEach(h => {
          const r = document.createElement('div'); r.className = 'row';
          const n = document.createElement('span'); n.className = 'n'; n.textContent = h.n;
          const d = document.createElement('span'); d.className = 'd';
          for (let i = 0; i < 7; i++) { const x = document.createElement('i'); if (h.d.includes(i)) x.className = 'on'; d.append(x); }
          const b = document.createElement('button'); b.className = 't' + (h.d.includes(today) ? ' on' : ''); b.textContent = '✓';
          b.onclick = async () => { h.d = h.d.includes(today) ? h.d.filter(x => x !== today) : [...h.d, today]; draw(); await hub.storage.set('habits', JSON.stringify(all)); };
          r.append(n, d, b); list.append(r);
        });
      }
      document.getElementById('f').onsubmit = async e => { e.preventDefault(); const i = document.getElementById('new'); if (!i.value.trim()) return; all.push({n: i.value.trim(), d: []}); i.value = ''; draw(); await hub.storage.set('habits', JSON.stringify(all)); };
      load();
    </script>
    """
}
