import XCTest
@testable import HubKit

final class BuildingTests: XCTestCase {
    func testAModelMadeForPages() {
        XCTAssertTrue(Building.isDesigner("CCORE-Web-Coder-4B"))
        XCTAssertTrue(Building.isDesigner("ccore-web-coder-Q4_K_M"))
        XCTAssertFalse(Building.isDesigner("Qwen3.5 4B"))
        for deck in ["make a slide deck about whales", "create an infographic on sleep", "make a presentation for my team"] {
            XCTAssertTrue(Building.isAsked(deck, designer: true), deck)
            XCTAssertFalse(Building.isAsked(deck), deck)
        }
        XCTAssertFalse(Building.isAsked("what do you think of my slides?", designer: true))
    }

    func testWhatIsAskedFor() {
        for yes in ["hey, can you make a website?", "Can you make me a website for my bakery", "build a snake game", "I want a landing page for my band", "make an app that tracks my water",
                    "create a simple calculator", "code me a to-do list", "Design a portfolio site for a photographer", "could you build me a tic tac toe", "I need a dashboard with my sales",
                    "make a clone of the Wordle game", "ok cool. now make a quiz about space", "Write an HTML page that shows a clock", "can you do a website for me", "make a react component with a chart",
                    "I'd like you to make a really beautiful website about whales"] {
            XCTAssertTrue(Building.isAsked(yes), yes)
        }
        for no in ["what's the best website for flights", "make a logo for my website", "how do I make a website?", "write a review of the app", "make a list of apps for running", "find me an app",
                   "make a game plan for the meeting", "make an app icon", "I want to go to the site tomorrow", "create a poem about the sea", "write a story", "summarise this web page", "do you like games",
                   "make a reservation on their website", "I need help with my site", "generate a picture of a snake", "write to the site manager"] {
            XCTAssertFalse(Building.isAsked(no), no)
        }
        XCTAssertEqual(Building.slug("Can you make me a website for my bakery?"), "bakery")
        XCTAssertFalse(Building.slug("make a website").isEmpty)
        XCTAssertEqual(Building.slug("Build a Snake game"), "snake-game")
    }

    let page = "<!DOCTYPE html>\n<html>\n<head><title>Crumb &amp; Co. | Bread in Leeds</title></head>\n<body>\n  <h1>Hi</h1>\n  <button onclick=\"go()\">Go</button>\n</body>\n</html>"

    func testReadingAReply() {
        let r = PageWriting.pieces("Here it is:\n\n```html\n\(page)\n```\nA bakery page.")
        XCTAssertEqual(r, [.words("Here it is:"), .file(name: nil, language: "html", code: page, closed: true), .words("A bakery page.")])
        XCTAssertEqual(PageWriting.files(r).map(\.name), ["index.html"])
        XCTAssertEqual(PageWriting.title(page), "Crumb & Co.")
        // still being written
        guard case .file(_, _, let code, false)? = PageWriting.pieces("```html\n<!DOCTYPE html>\n<html>\n<bo").last else { return XCTFail() }
        XCTAssertEqual(code, "<!DOCTYPE html>\n<html>\n<bo")
        XCTAssertTrue(PageWriting.isCut("```html\n<!DOCTYPE html>\n<html>\n<bo"))
        XCTAssertFalse(PageWriting.isCut("```html\n\(page)\n```"))
        // a snippet and a shell command are words
        XCTAssertEqual(PageWriting.pieces("Use:\n```html\n<b>x</b>\n```\nthen\n```bash\nls\n```").filter(\.isCode), [])
        // three files, one named on the line above it
        let three = PageWriting.pieces("**index.html**\n```html\n\(page)\n```\n**style.css**\n```css\nbody{}\n```\n```js app.js\ngo()\n```", changing: true)
        XCTAssertEqual(PageWriting.files(three).map(\.name), ["index.html", "style.css", "app.js"])
        XCTAssertFalse(three.contains { !$0.isCode })
    }

    func testChanges() {
        let r = PageWriting.pieces("Sure.\n```html\n<<<<<<< SEARCH\n  <h1>Hi</h1>\n=======\n  <h1>Hello</h1>\n>>>>>>> REPLACE\n```\n\n<<<<<<< SEARCH\n<button onclick=\"go()\">Go</button>\n=======\n<button onclick=\"start()\">Start</button>\n>>>>>>> REPLACE\nDone.", changing: true)
        XCTAssertEqual(r.count, 4, "\(r)")
        var now = page
        for case .change(let s, let n, true) in r { now = PageWriting.replacing(s, with: n, in: now) ?? "not found" }
        XCTAssertTrue(now.contains("  <h1>Hello</h1>\n  <button onclick=\"start()\">Start</button>"), now)
        // spacing that doesn't match, and nothing like it at all
        XCTAssertEqual(PageWriting.replacing("<h1>Hi</h1>\n<button   onclick=\"go()\">Go</button>", with: "<p>1</p>\n<p>2</p>", in: page),
                       page.replacingOccurrences(of: "  <h1>Hi</h1>\n  <button onclick=\"go()\">Go</button>", with: "  <p>1</p>\n  <p>2</p>"))
        XCTAssertNil(PageWriting.replacing("<h2>Other</h2>", with: "", in: page))
        XCTAssertEqual(PageWriting.closest(to: "<button onclick=\"go()\" class=\"x\">Go</button>", in: page)?.contains("onclick=\"go()\""), true)
        // still being written
        guard case .change(_, let n, false)? = PageWriting.pieces("<<<<<<< SEARCH\na\n=======\nb", changing: true).last else { return XCTFail() }
        XCTAssertEqual(n, "b")
    }

    func testGoingOnAfterACut() {
        let whole = "```html\n\(page)\n```\nThere."
        for cut in stride(from: 30, to: whole.count - 6, by: 7) {
            let a = String(whole.prefix(cut)), b = String(whole.dropFirst(cut))
            XCTAssertEqual(PageWriting.joined(a, b), whole)                                // straight on
            XCTAssertEqual(PageWriting.joined(a, String(a.suffix(12)) + b), whole)         // says a bit again
        }
        let a = "```html\n<!DOCTYPE html>\n<ul>\n  <li>One</li>\n  <li>Tw", rest = "o</li>\n</ul>\n```"
        XCTAssertEqual(PageWriting.joined(a, "Continuing:\n```html\n  <li>Two</li>\n</ul>\n```"), "```html\n<!DOCTYPE html>\n<ul>\n  <li>One</li>\n  <li>Two</li>\n</ul>\n```")
        XCTAssertEqual(PageWriting.joined(a, rest), a + rest)
        XCTAssertEqual(PageWriting.joined(a, "```html\n\(page)\n```"), "```html\n\(page)\n```")   // it started over
    }

    func testWhatsMissing() {
        XCTAssertEqual(PageWriting.leftOut("<p>Hi</p><!-- Rest of the sections here -->\n<script>// TODO: add sound\n</script>").count, 2)
        XCTAssertEqual(PageWriting.leftOut(page), [])
        XCTAssertEqual(PageWriting.missing("<link rel=\"stylesheet\" href=\"./style.css\"><script src='app.js'></script><img src=\"https://x.com/a.png\"><img src=\"data:image/png;base64,AA\">", having: ["style.css"]), ["app.js"])
    }

    func testJSONCutAnywhere() {
        let whole = #"{"path":"Sites/a/index.html","content":"<p class=\"x\">caf\u00e9 \n ok é</p>","n":[1,2,{"b":true}],"last":12}"#
        XCTAssertEqual(PartialJSON.closing(whole), whole)
        for n in 1..<whole.count {
            let cut = String(whole.prefix(n))
            guard let c = PartialJSON.closing(cut), let v = JSONValue.parse(c) else { XCTFail("\(cut) -> \(PartialJSON.closing(cut) ?? "nil")"); continue }
            if n > 60 { XCTAssertEqual(v["path"]?.stringValue, "Sites/a/index.html") }
            if n > 50, let s = v["content"]?.stringValue { XCTAssertTrue("<p class=\"x\">café \n ok é</p>".hasPrefix(s), s) }
        }
        XCTAssertNil(PartialJSON.closing("no"))
    }

    func testANameOnTheBlocksFirstLine() {
        let r = """
        ```html
        index.html
        <!DOCTYPE html>
        <html><head><link rel="stylesheet" href="look.css"></head><body><script src="game.js"></script></body></html>
        ```
        ```css
        /* look.css */
        body { margin: 0 }
        ```
        ```js game.js

        **game.js**
        let a = 1
        ```
        """
        let files = PageWriting.files(PageWriting.pieces(r))
        XCTAssertEqual(files.map(\.name), ["index.html", "look.css", "game.js"])
        XCTAssertTrue(files[0].code.hasPrefix("<!DOCTYPE html>"))
        XCTAssertEqual(files[1].code, "/* look.css */\nbody { margin: 0 }")
        XCTAssertEqual(files[2].code, "let a = 1")
    }

    func testFilesWithoutNamesOrLinks() {
        let html = "<!DOCTYPE html>\n<html><head><link rel=\"stylesheet\" href=\"css/main.css\"></head><body><p>Hi</p></body></html>"
        let long = String(repeating: "p { color: #111; }\n", count: 15), js = String(repeating: "go(1);\n", count: 40)
        let f = PageWriting.files(PageWriting.pieces("```html\n\(html)\n```\n```css\n\(long)\n```\n```javascript\n\(js)\n```"))
        XCTAssertEqual(f.map(\.name), ["index.html", "css/main.css", "app.js"])
        XCTAssertTrue(f[0].code.contains("<script src=\"app.js\"></script>\n</body>"), f[0].code)
        let site = Dictionary(uniqueKeysWithValues: f.map { ($0.name, $0.code) })
        let r = PageWriting.applying(PageWriting.pieces("style:\n<<<<<<< SEARCH\np { color: #111; }\n=======\np { color: #222; }\n>>>>>>> REPLACE\n<<<<<<< SEARCH\nnope nope\n=======\nx\n>>>>>>> REPLACE", changing: true), to: site)
        XCTAssertTrue(r.files["css/main.css"]!.hasPrefix("p { color: #222; }"))
        XCTAssertEqual(r.missed, ["nope nope"])
        XCTAssertEqual(PageWriting.plain("./a/../b//c.css"), "b/c.css")
    }

    func testPicturesASiteNeeds() {
        let html = "<img src=\"images/sourdough-loaf.jpg\" alt=\"A loaf\"><img class='x' src='images/hero.jpg' alt='Golden wheat field at sunset'><img src=\"https://images.unsplash.com/photo-123?w=800\" alt=\"Croissant on a plate\"><img src=\"have.png\"><img src=\"${p.img}\">"
        let (files, list) = SitePictures.wanted(["index.html": html, "css/style.css": ".h{background:url('../images/bakery-front.jpg')} .b{background:url(https://x.org/a/oven.jpg)}", "app.js": "const p=[{img:'images/rye-bread.jpg'},{img:\"images/sourdough-loaf.jpg\"}]"], having: ["have.png"])
        XCTAssertEqual(Set(list.map(\.file)), ["images/sourdough-loaf.jpg", "images/hero.jpg", "images/croissant-plate.jpg", "images/bakery-front.jpg", "images/oven.jpg", "images/rye-bread.jpg"], "\(list)")
        XCTAssertTrue(files["index.html"]!.contains("src=\"images/croissant-plate.jpg\""))
        XCTAssertTrue(files["css/style.css"]!.contains("url(../images/oven.jpg)"))
        let by = Dictionary(uniqueKeysWithValues: list.map { ($0.file, $0) })
        XCTAssertEqual(by["images/sourdough-loaf.jpg"]?.words.first, "sourdough loaf")
        XCTAssertEqual(by["images/hero.jpg"]?.words.first, "golden wheat field")
        XCTAssertEqual(by["images/croissant-plate.jpg"]?.words.first, "croissant plate")
        XCTAssertEqual(by["images/croissant-plate.jpg"]?.from, "https://images.unsplash.com/photo-123?w=800")
    }

    func testWhatToSearchFor() {
        XCTAssertEqual(SitePictures.words("images/sourdough-loaf-on-a-wooden-board.jpg", ""), ["sourdough loaf wooden board", "sourdough loaf", "loaf", "sourdough"])
        XCTAssertEqual(SitePictures.words("images/baker-kneading-dough.jpg", ""), ["baker kneading dough", "kneading dough", "dough"])
        XCTAssertEqual(SitePictures.words("images/yoga-class.jpg", ""), ["yoga class", "yoga"])
        XCTAssertEqual(SitePictures.words("images/bread-closeup.jpg", ""), ["bread"])
        XCTAssertEqual(SitePictures.words("images/chocolate-cake.jpg", ""), ["chocolate cake", "cake", "chocolate"])
        XCTAssertEqual(SitePictures.words("images/hero.jpg", "Golden wheat field at sunset").first, "golden wheat field")
        XCTAssertFalse(SitePictures.words("images/img1.jpg", "").isEmpty)
    }

    func testOnlyWhatWasAskedFor() {
        func found(_ t: String, _ about: String = "", good: Bool = false) -> SitePictures.Found {
            var f = SitePictures.Found(url: "https://x.org/\(t)", title: t, by: "", license: "CC0", page: "", width: 2000)
            f.about = about; f.isGood = good
            return f
        }
        func titles(_ l: [SitePictures.Found], _ w: String) -> [String] { SitePictures.ranked(l, w).map(\.title) }
        XCTAssertEqual(titles([found("Joséphine Baker par Jean Chassaing", "Posters of France"), found("Baker kneading dough")], "baker"), ["Baker kneading dough"])
        XCTAssertEqual(titles([found("Rocky Mountain chocolates"), found("Slice of cake", "Chocolate cakes")], "chocolate cake"), ["Slice of cake"])
        XCTAssertEqual(titles([found("Playing cards"), found("Old cars"), found("A car at night", good: true)], "car"), ["A car at night", "Old cars"])
    }

    func testSlipsThatCanBeReadOffTheCode() {
        let html = "<link rel=\"stylesheet\" href=\"style.css\"><div class=\"screen active\"></div><script src=\"app.js\"></script>"
        let js = "function start() {\n  a.classList.remove('active');\n  b.classList.add(\"hidden\");\n  if (a.classList.contains('active')) return;\n}\nconst x = Math.floor(Math.random * 20);\nfunction start() {}\n"
        let bad = PageWriting.slips(["index.html": html, "app.js": js, "style.css": ".screen { color: red }"])
        XCTAssertEqual(bad.map(\.at), ["Math.random *", "function start", "classList.remove('active'"])
        XCTAssertTrue(bad[2].text.contains(".active, .hidden"))
        let r = PageReport(.object(["title": .string("T")]), files: ["index.html": html, "app.js": js, "style.css": ".screen { color: red }"])
        XCTAssertEqual(r.problems.first?.line, 6)

        // the same page put right, and things that only look like slips
        let good = js.replacingOccurrences(of: "random *", with: "random() *").replacingOccurrences(of: "\nfunction start() {}", with: "\nlet r = Math.random; c.classList.add('seen'); if (c.classList.contains('seen')) {}; document.querySelector('.go'); d.classList.add('go');")
        XCTAssertTrue(PageWriting.slips(["index.html": html, "app.js": good, "style.css": ".screen{}.screen.active{display:flex}.hidden { display: none }"]).isEmpty)
        XCTAssertTrue(PageWriting.slips(["index.html": "<style>.active, .hidden{}</style>" + html, "app.js": good]).isEmpty)
        XCTAssertTrue(PageWriting.slips(["index.html": "<script src=\"https://cdn.example.com/ui.js\"></script>" + html, "app.js": good]).isEmpty)
        XCTAssertEqual(PageWriting.slips(["index.html": html, "app.js": good, "style.css": ".hidden-x{} .inactive{}"]).count, 1)
    }

    func testWhatNothingEverShows() {
        func slips(_ html: String, _ js: String) -> [String] { PageWriting.slips(["index.html": html + "<script src=\"app.js\"></script>", "app.js": js, "style.css": ".hidden{display:none}"]).map(\.at) }
        let main = "<main id=\"game\" class=\"hidden\">"
        XCTAssertEqual(slips(main, "const box = document.getElementById('game');\nbox.getBoundingClientRect();"), [main])
        XCTAssertEqual(slips(main, ""), [main])
        XCTAssertEqual(slips("<div class=\"card hidden wide\" id=\"a-b\">", "let x = 1"), ["<div class=\"card hidden wide\" id=\"a-b\">"])
        for js in ["const box = document.getElementById('game');\nbox.classList.remove('hidden');", "document.getElementById('game').classList.toggle('hidden')", "document.querySelector(\"#game\").style.display = 'block'",
                   "const box = document.querySelector('#game');\nshow(box);", "const s = ['menu', 'game'];\ns.forEach(n => document.getElementById(n).classList.remove('hidden'))", "const ui = { box: document.getElementById('game') };\nui.box.hidden = false;"] {
            XCTAssertEqual(slips(main, js), [], js)
        }
        XCTAssertEqual(slips("<main id=\"game\" class=\"overflow-hidden\">", ""), [])
        let screen = "<section id=\"end\" class=\"screen hidden\">"
        XCTAssertEqual(slips(screen, "document.querySelectorAll('.screen').forEach(s => s.classList.remove('hidden'))"), [])
        XCTAssertEqual(slips(screen, "function go(name) { document.getElementById(`${name}`).classList.remove('hidden') }"), [])
        XCTAssertEqual(slips(screen, "title.textContent = `Score ${n}`; other.classList.remove('hidden')"), [screen])
        XCTAssertEqual(slips("<input id=\"t\" class=\"hidden\" type=\"checkbox\"><label for=\"t\">", ""), [])
    }

    func testSlipsThatNeedNoAsking() {
        let html = #"<link rel="stylesheet" href="style.css"><canvas id="c" width="400"></canvas><div id="over" class="panel hidden">Game Over</div><script src="app.js"></script>"#
        let js = #"over.classList.remove("hidden")"#
        func css(_ s: String, _ html: String = html, _ js: String = js) -> String { PageWriting.mended(["index.html": html, "style.css": s, "app.js": js])["style.css"]! }
        let all = css("""
        @import url(//fonts.example/a.css);
        /* a note
        // in a note */
        #over { display: flex; } // over the game
          // Phones
        @media (max-width: 480px) { .panel { width: 100%; background: url(//x.example/a.png); } }
        """)
        XCTAssertTrue(all.hasPrefix("@import url(//fonts.example/a.css);\ncanvas { max-width: 100%; height: auto; }\n"), all)
        XCTAssertTrue(all.contains("/* a note\n// in a note */"), all)
        XCTAssertTrue(all.contains("#over { display: flex; } /* over the game */\n  /* Phones */\n@media"), all)
        XCTAssertTrue(all.contains("url(//x.example/a.png)"), all)
        XCTAssertTrue(all.hasSuffix("\n.hidden { display: none !important; }\n"), all)
        // done once, it's done
        XCTAssertEqual(css(all), all)
        let ok = "canvas { max-width: 100%; }\n"
        // a rule for one thing only, or one that another rule beats
        XCTAssertTrue(css(ok + ".menu.hidden { display: none; }").hasSuffix(".hidden { display: none !important; }\n"))
        XCTAssertTrue(css(ok + ".hidden { display: none; }").hasSuffix("\n.hidden { display: none !important; }\n"))
        // left alone: one that fades, one shown by its style, one shown as it's scrolled to
        XCTAssertEqual(css(ok + ".hidden { opacity: 0; }"), ok + ".hidden { opacity: 0; }")
        XCTAssertEqual(css(ok + ".hidden { display: none; }", html, js + "\nover.style.display = 'flex'"), ok + ".hidden { display: none; }")
        XCTAssertTrue(css(ok, html, js + "\nover.style.display = 'flex'").hasSuffix(".hidden { display: none; }\n"))
        XCTAssertEqual(css(ok, html, js + "\nnew IntersectionObserver(f)"), ok)
        // someone else's styles
        XCTAssertEqual(css(ok, html + #"<script src="https://cdn.tailwindcss.com"></script>"#), ok)
        // styles in the page itself
        let one = PageWriting.mended(["index.html": "<style>\n// top\n#a { display: grid }\n</style><div id=\"a\" hidden>x</div>"])["index.html"]!
        XCTAssertEqual(one, "<style>\n/* top */\n#a { display: grid }\n\n[hidden] { display: none !important; }\n</style><div id=\"a\" hidden>x</div>")
    }

    func testArrowKeysTakeSwipes() {
        let js = "addEventListener('keydown', e => { if (e.key === 'ArrowUp') up(); if (e.key === 'ArrowLeft') left(); });"
        func mend(_ html: String, _ js: String) -> [String: String] { PageWriting.mended(["index.html": html, "app.js": js]) }
        let one = mend("<p>Use the arrow keys to move</p>", js)
        XCTAssertEqual(one["index.html"], "<p>Swipe or use the arrow keys to move</p>")
        XCTAssertTrue(one["app.js"]!.hasPrefix(js + "\n\n// Swipes work like the arrow keys\n(() => {"))
        XCTAssertEqual(PageWriting.mended(one), one)
        // it has buttons, or takes touches, or the keys go through a list
        XCTAssertEqual(mend(#"<button id="btn-left" aria-label="Left">←</button>"#, js)["app.js"], js)
        XCTAssertEqual(mend("", js + "\naddEventListener('touchstart', f)")["app.js"], js + "\naddEventListener('touchstart', f)")
        let list = "addEventListener('keydown', e => { if (e.key === 'ArrowUp') i--; if (e.key === 'ArrowDown') i++; });"
        XCTAssertEqual(mend("", list)["app.js"], list)
        // a page with its script inside
        XCTAssertTrue(PageWriting.mended(["index.html": "<body><script>\(js)</script></body>"])["index.html"]!.contains("</script><script>\n// Swipes"))
    }
}
