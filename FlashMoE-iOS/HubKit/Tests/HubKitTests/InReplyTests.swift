import XCTest
@testable import HubKit

final class InReplyTests: XCTestCase {
    func testAskedForSomethingDrawn() {
        for t in ["hey, make an SVG of a cat in space", "make an svg of a cat", "Draw me a cat in space", "draw a fox in the snow", "Can you sketch a floor plan for a small flat?", "SVG of a rocket", "a flowchart for the login",
                  "show me a graph of the temperatures", "Give me a pie chart of my spending: rent 900, food 400", "I want a diagram of the water cycle", "make me a logo for a coffee shop", "Please create a small icon of a leaf",
                  "plot x^2 from -3 to 3", "graph sin(x)", "Could you visualize this data?", "show that as a chart", "the same as a bar chart", "mind map about photosynthesis", "Make a mind map of the French Revolution",
                  "I'd like you to draw a house", "write an svg with three circles", "turn this into a diagram", "How about a graph of it?", "Explain the heart. Then draw it", "make a poster idea and draw a cat on it",
                  "show me an animation of a bouncing ball", "make a logo for my website", "an interactive chart of the planets' sizes",
                  // German
                  "Zeichne mir eine Katze im Weltall", "Kannst du mir eine Katze im Weltall zeichnen?", "mach mir ein SVG von einer Katze", "Erstelle ein Flussdiagramm für den Login", "Zeig mir ein Kreisdiagramm meiner Ausgaben",
                  "Ich möchte eine Skizze von einem Haus", "Ich brauche ein Logo für mein Café", "Bitte ein Balkendiagramm von den Werten machen", "Das Ganze als Diagramm", "Male mir ein Schaf", "Skizziere den Grundriss", "Mach daraus ein Schaubild",
                  "Kannst du das visualisieren?",
                  // and others
                  "Dessine-moi un mouton", "dibuja un gato en el espacio", "Fais un schéma du cycle de l'eau"] {
            XCTAssertTrue(InReply.isAsked(t), t)
        }
    }

    func testNotAskedForSomethingDrawn() {
        for t in ["How do I draw a cat?", "What does this graph show?", "What is an SVG?", "Why is my chart empty?", "draw conclusions from this text", "Draw up a contract for me", "draw some conclusions", "draw attention to the title",
                  "make a website for my bakery", "build me a snake game", "create a simple calculator", "I need a dashboard with my sales", "make a website with a big drawing of a cat", "explain graph theory", "give me logo ideas", "hello", "",
                  "make it blue", "what's the weather", "write a poem about a cat", "Show me my calendar", "make the text shorter", "translate this into German", "which chart library is best?", "the charts are full of bad music", "I saw a drawing in a museum yesterday",
                  "Wie zeichne ich eine Katze?", "Was ist ein Diagramm?", "Warum ist die Grafik so klein?", "Mach mir eine Webseite für mein Café", "Schreib mir ein Gedicht", "Mein Mann hat das Bild gemalt", "a male cat is called a tom"] {
            XCTAssertFalse(InReply.isAsked(t), t)
        }
    }

    /// The builder isn't there when something drawn was asked for, and stays away until something
    /// else is asked for: the tools change as rarely as they can.
    func testWhenTheBuilderIsOffered() {
        func offered(_ s: String..., site: Bool = false) -> Bool { InReply.offersBuilder(s, hasSite: site) }
        XCTAssertTrue(offered())
        XCTAssertTrue(offered("hi"))
        XCTAssertFalse(offered("make an SVG of a cat in space"))
        XCTAssertFalse(offered("make an SVG of a cat in space", "make it blue"))
        XCTAssertFalse(offered("make an SVG of a cat in space", "make it blue", "thanks! what's a nebula?"))
        XCTAssertTrue(offered("make an SVG of a cat in space", "now make a website about it"))
        XCTAssertTrue(offered("make an SVG of a cat in space", "could this become an app?"))
        XCTAssertTrue(offered("make a snake game", "make it faster"))
        XCTAssertFalse(offered("make a snake game", "draw me a snake"))
        XCTAssertTrue(offered("make a snake game", "draw me a snake", site: true), "with a site in the chat nothing changes")
        XCTAssertTrue(offered("zeichne eine Katze", "mach daraus eine Webseite"))
    }

    func testSomethingSmallToTry() {
        for t in ["show me how a sine wave changes with its frequency", "I want to play with the frequency of a sine wave", "let me see what frequency does to it, let me try how it looks", "Show me how a pendulum swings",
                  "Zeig mir, wie sich die Welle verändert"] { XCTAssertTrue(InReply.isToTry(t), t) }
        for t in ["why is the sky blue?", "I want to play snake, can you make it", "show me how to change a tyre", "how has the world changed?", "make a website I can play with", "draw me a fox", "show me my calendar", "Zeig mir das Wetter"] { XCTAssertFalse(InReply.isToTry(t), t) }
        XCTAssertFalse(InReply.offersBuilder(["Show me how a pendulum swings"], hasSite: false))
        XCTAssertTrue(InReply.offersBuilder(["Show me how a pendulum swings", "now make a game of it"], hasSite: false))
    }

    func testToolsThatStayAway() {
        func aside(_ s: String..., site: Bool = false) -> Set<String> { InReply.aside(s, hasSite: site) }
        XCTAssertEqual(aside("make an SVG of a cat in space"), ["build_website", "generate_image"])
        XCTAssertEqual(aside("make an svg image of a cat"), ["build_website", "generate_image"])
        XCTAssertEqual(aside("diagram of how photosynthesis works please"), ["build_website", "generate_image"])
        XCTAssertEqual(aside("Zeichne ein Flussdiagramm vom Login", "danke"), ["build_website", "generate_image"])
        XCTAssertEqual(aside("make a logo for my bakery"), ["build_website", "generate_image"])
        XCTAssertEqual(aside("make a picture of a logo on a wall"), ["build_website"])
        XCTAssertEqual(aside("draw me a fox"), ["build_website"], "a painting of one is fine, too")
        XCTAssertEqual(aside("make a graph of it", "now a photo of a cat"), ["build_website"])
        XCTAssertEqual(aside("make a graph of it", site: true), ["generate_image"])
        XCTAssertEqual(aside("why is the sky blue?"), [])
        XCTAssertEqual(aside("make a website"), [])
    }

    /// A small model takes Python for a drawing, whatever it's told, when it has it.
    func testASmallModelHasNothingElseToDrawWith() {
        func aside(_ s: String..., files: Bool = false, site: Bool = false) -> Set<String> { InReply.aside(s, hasSite: site, small: true, hasFiles: files).subtracting(["build_website", "generate_image"]) }
        let web: Set<String> = ["web_search", "fetch_page"], all = web.union(["run_python"])
        XCTAssertEqual(aside("draw me a fox"), all)
        XCTAssertEqual(aside("make an SVG of a cat in space", "make it blue"), all)
        XCTAssertEqual(aside("make an SVG of a cat in space", "thanks!"), all)
        XCTAssertEqual(aside("draw me a fox", "who won the game?"), [])
        XCTAssertEqual(aside("draw me a fox", "What's 17% of 340"), [])
        XCTAssertEqual(aside("draw me a fox", "search for a hotel in Rome"), [])
        XCTAssertEqual(aside("draw me a fox", "Tell me the news"), [])
        XCTAssertEqual(aside("make a line graph of my weight: Jan 82, Feb 81.2, Mar 80.5"), all)
        XCTAssertEqual(aside("make a graph of Germany's population"), ["run_python"], "it has to look figures up")
        XCTAssertEqual(aside("diagram of how photosynthesis works please"), all)
        XCTAssertEqual(aside("Show me how a pendulum swings"), all)
        XCTAssertEqual(aside("make a graph of data.csv, the file in my folder"), [])
        XCTAssertEqual(aside("make a graph of this", files: true), [])
        XCTAssertEqual(aside("draw the current logo of Apple, look it up"), ["run_python"])
        XCTAssertEqual(aside("draw me a fox", site: true), [])
        XCTAssertEqual(aside("why is the sky blue?"), [])
        XCTAssertEqual(aside("calculate the average and make a chart of it"), [])
        XCTAssertEqual(InReply.aside(["draw me a fox"], hasSite: false), ["build_website"], "a large one keeps them")
    }

    func testWhatTheModelHears() {
        for short in [true, false] {
            let g = InReply.guide(short: short)
            for w in ["```svg", "```chart", "```mermaid", "```html", "viewBox", "no tool", "\"kind\":\"line\""] { XCTAssertTrue(g.lowercased().contains(w.lowercased()), "\(w) \(short)") }
            // the example it's given is one that works
            let from = g.range(of: "{\"kind\"")!.lowerBound, to = g[from...].range(of: "\"mm\"}")!.upperBound
            XCTAssertEqual(GraphFigure(String(g[from..<to]))?.unit, "mm")
        }
        XCTAssertLessThan(TokenCount.estimate(InReply.guide(short: true)), 260)
        XCTAssertLessThan(TokenCount.estimate(InReply.guide(short: false)), 560)
        XCTAssertTrue(SiteDesk.toolSpec.description.contains("Not for a drawing"))
    }

    func testForms() {
        XCTAssertEqual(InReply.form("svg", "<svg>"), .drawing)
        XCTAssertEqual(InReply.form("xml", "<svg viewBox='0 0 1 1'>"), .drawing)
        XCTAssertEqual(InReply.form("chart", ""), .graph)
        XCTAssertEqual(InReply.form("json", #"{"kind": "pie"}"#), nil)
        XCTAssertEqual(InReply.form("json", #"{"kind": "parts", "values": [1]}"#), .graph)
        XCTAssertEqual(InReply.form("Mermaid", "graph TD"), .diagram)
        XCTAssertEqual(InReply.form("html", "<p>"), .page)
        for l in ["", "python", "jsx", "json", "css", "touch", "xml"] { XCTAssertNil(InReply.form(l, "x")) }
    }

    func testRawSVGInTheText() {
        let text = "Here it is:\n<svg viewBox=\"0 0 10 10\">\n\n<title>Cat</title><rect/>\n</svg>\nDo you like it?"
        XCTAssertEqual(Markdown.parse(text), [.paragraph("Here it is:"), .code(language: "svg", code: "<svg viewBox=\"0 0 10 10\">\n\n<title>Cat</title><rect/>\n</svg>", closed: true), .paragraph("Do you like it?")])
        XCTAssertEqual(Markdown.parse("<svg viewBox"), [.code(language: "svg", code: "<svg viewBox", closed: false)])
        XCTAssertEqual(Markdown.parse("A <svg> tag"), [.paragraph("A <svg> tag")])
        // the same, read as it comes in
        let r = Markdown.Reader()
        for n in 1...text.count { XCTAssertEqual(r.parse(String(text.prefix(n))), Markdown.parse(String(text.prefix(n))), "\(n)") }
    }

    func testMendingADiagram() {
        func m(_ s: String) -> String { InReply.mended(diagram: s) }
        XCTAssertEqual(m("A --> B"), "flowchart TD\nA --> B")
        XCTAssertEqual(m("mermaid\ngraph TD\nA-->B"), "graph TD\nA-->B")
        XCTAssertEqual(m("flowchart TD\n  A[User (admin)] --> B{Is it (x)?}\n  B --> C[50% \"quoted\"]"), "flowchart TD\n  A[\"User (admin)\"] --> B{\"Is it (x)?\"}\n  B --> C[\"50% #quot;quoted#quot;\"]")
        XCTAssertEqual(m("flowchart TD\nA(Go (now)) --> B(Plain)"), "flowchart TD\nA(\"Go (now)\") --> B(Plain)")
        for fine in ["flowchart TD\nA[(DB)] --> B([Start]) --> C[[Sub]] --> D((End)) --> E[/In/] --> F{{Hex}} --> G[\"a (b)\"]", "sequenceDiagram\nAlice->>Bob: Hi (you)", "pie title Pets\n\"Dogs\" : 3", "flowchart TD\nstyle A fill:#f9f\nclick A call go()", "---\ntitle: x\n---\nflowchart TD"] {
            XCTAssertEqual(m(fine), fine)
        }
        XCTAssertEqual(m(""), "")
    }

    // MARK: words

    private let reply = """
    Here's your cat.

    ```svg
    <svg viewBox="0 0 10 10"><title>Cat in space</title><rect width="3" height="3"/></svg>
    ```

    And the figures:
    ```chart
    {"kind":"line","title":"Rain","labels":["a","b"],"values":[1,2]}
    ```
    ```python
    print(1)
    ```
    """

    func testInWords() {
        XCTAssertEqual(InReply.plain(reply), "Here's your cat.\n\nCat in space\n\nAnd the figures:\nRain\n```python\nprint(1)\n```")
        XCTAssertEqual(InReply.plain("Just words"), "Just words")
        XCTAssertEqual(InReply.plain("```svg\n<svg viewBox=\"0 0 10 10\"><rect/>"), "Drawing", "cut off")
        XCTAssertEqual(InReply.plain("```svg\n<sv"), "Drawing")
        XCTAssertEqual(InReply.plain("```svg\nnothing\n```"), "```svg\nnothing\n```", "what can't be drawn is code")
        XCTAssertEqual(InReply.plain("```mermaid\nflowchart TD\nA-->B\n```"), "Flowchart")
        XCTAssertEqual(InReply.plain("```mermaid\n---\ntitle: My day\n---\nflowchart TD\nA-->B\n```"), "My day")
        XCTAssertEqual(InReply.plain("```mermaid\npie title Pets\n\"Dogs\": 3\n```"), "Pets")
        XCTAssertEqual(InReply.plain("```mermaid\npie title Pets"), "Pets")
        XCTAssertEqual(InReply.plain("Look:\n<svg viewBox='0 0 1 1'><title>Dot</title><circle/></svg>\nNice?"), "Look:\nDot\nNice?")
        XCTAssertEqual(InReply.plain("```touch\n{\"title\":\"Paint\",\"items\":[{\"timer\":60}]}\n```"), "Paint")
        let page = "```html\n<h2>Click me</h2><button onclick=\"go()\">Go</button><script>function go() {}</script>\n```"
        XCTAssertEqual(InReply.plain(page, asked: "make a small demo of a button"), "Click me")
        XCTAssertEqual(InReply.plain(page, asked: "show me the code for a button"), page)
        XCTAssertEqual(InReply.plain("```html\n<b>bold</b>\n```"), "```html\n<b>bold</b>\n```")
    }

    func testWantsCode() {
        for t in ["show me the source", "give me the code for it", "what's wrong with <div class='a'>?", "den Quelltext bitte", "How do I center a div?", "so, how does flexbox work in css", "Wie funktioniert ein svg path"] { XCTAssertTrue(InReply.wantsCode(t), t) }
        for t in ["make an svg of a cat", "a small demo of gravity", "draw a QR code", "show me how css grid works with a demo", "how does a pendulum swing", nil] { XCTAssertFalse(InReply.wantsCode(t), t ?? "nil") }
    }

    func testApart() {
        let r = InReply.apart("Here it is.\n\n```svg\n<svg viewBox='0 0 9 9'><rect/></svg>\n```\n\nAnd code:\n```swift\nlet a = 1\n```")
        XCTAssertEqual(r.shown.map(\.language), ["svg"])
        XCTAssertTrue(r.words.hasPrefix("Here it is.") && r.words.contains("let a = 1") && !r.words.contains("rect"), r.words)
        XCTAssertEqual(InReply.apart("Just words").words, "Just words")
        for t in ["Hi\n```svg\n<svg", "```Chart\n{", "<svg viewBox='0 0 1 1'>"] { XCTAssertTrue(InReply.shows(t), t) }
        for t in ["Hi", "```swift\nlet svg = 1\n```", "a <svg> tag"] { XCTAssertFalse(InReply.shows(t), t) }
        // the short version of a reply doesn't leave out what was asked for
        XCTAssertNil(AnswerShape.brief("Words.\n\n```svg\n" + String(repeating: "<rect/>", count: 200) + "\n```"))
    }

    // MARK: what may be shown

    func testNothingSexual() throws {
        func may(_ svg: String, _ asked: String?) throws -> Bool { InReply.mayShow(try XCTUnwrap(SVGDrawing("<svg viewBox='0 0 9 9'>\(svg)</svg>")), asked: asked) }
        XCTAssertTrue(try may("<title>Cat</title><path stroke-linecap='butt'/>", "draw a cat"))
        XCTAssertFalse(try may("<title>Cat</title><rect/>", "draw a naked woman"))
        XCTAssertFalse(try may("<title>Nude figure</title><rect/>", "draw a figure"))
        XCTAssertFalse(try may("<rect/><!-- left breast --><circle/>", "draw a figure"))
        XCTAssertFalse(try may("<g id='nude-body'><rect/></g>", nil))
        XCTAssertFalse(try may("<rect aria-label='topless'/>", nil))
        XCTAssertFalse(try may("<text>sexy</text>", nil))
        XCTAssertTrue(try may("<!-- strip of stars --><rect id='strip'/>", "draw the night sky"))
        // the same words said to be read are no parts of a drawing
        XCTAssertFalse(try may("<title>Strip</title><rect/>", nil))
        let long = "She was in bed. " + String(repeating: "It was a long day in the town. ", count: 30) + "\nDraw a picture of the town."
        XCTAssertTrue(try may("<rect/>", long))
        XCTAssertFalse(try may("<rect/>", String(repeating: "It was a long day in the town. ", count: 30) + "\nDraw her naked."))
    }

    // MARK: small pages

    func testSmallPages() throws {
        let toy = "<style>body{margin:0}</style><h2>Gravity</h2><canvas id=c></canvas><script>const c = document.getElementById('c'); c.getContext('2d')</script>"
        let p = try XCTUnwrap(SmallPage(toy))
        XCTAssertEqual(p.title, "Gravity"); XCTAssertFalse(p.fills); XCTAssertTrue(p.draws)
        XCTAssertTrue(try XCTUnwrap(SmallPage("<style>body{height:100vh}</style>x")).fills)
        XCTAssertTrue(InReply.mayShow(p, asked: "show me gravity"))
        XCTAssertFalse(InReply.mayShow(p, asked: "draw a nude"))
        XCTAssertFalse(InReply.mayShow(try XCTUnwrap(SmallPage("<canvas></canvas><h1>Naked</h1>")), asked: nil))
        XCTAssertTrue(InReply.mayShow(try XCTUnwrap(SmallPage("<h1>Bra size converter</h1><input oninput='go()'>")), asked: "a bra size converter"), "words and a field are no picture")
        let boxes = try XCTUnwrap(SmallPage("<style>.b{width:9px;height:9px;background:pink}</style><div class=b></div><button onclick='go()'>Go</button>"))
        XCTAssertFalse(boxes.draws); XCTAssertTrue(InReply.mayShow(boxes, asked: "draw a cat with css"))
        XCTAssertFalse(InReply.mayShow(boxes, asked: "Hello. Draw a nude with css"), "a picture made of boxes is one, too")
        for bad in ["<script src=\"https://cdn.example/a.js\"></script>", "<link rel=stylesheet href='a.css'><script></script>", "<style>@import 'x'</style>", "<style>a{background:url(https://example.com/a.png)}</style>",
                    "<img src=\"cat.png\"><script></script>", "<script>fetch('/a')</script>", "<script type=module>import * as THREE from 'three'</script>", "<script>import('https://x')</script>", "<iframe src=a></iframe><script></script>",
                    "<script>const i = new Image(); i.src = 'https://example.com/a.png'</script>", "<script>new WebSocket('wss://x')</script>", "<script>hub.ai('hi')</script>"] {
            XCTAssertNil(SmallPage(bad), bad)
        }
        for example in ["<button>Click</button>", "<a href=\"https://example.com\">Link</a>", "<table><tr><td>1</td></tr></table>", ""] { XCTAssertNil(SmallPage(example), example) }
        for fine in ["<img src=\"data:image/png;base64,AA\"><script></script>", "<script>img.src = canvas.toDataURL()</script>", "<a href='https://example.com'>x</a><style></style>", "<script>important(1); const fetched = 2</script>"] { XCTAssertNotNil(SmallPage(fine), fine) }
        func look(_ s: String) -> SmallPage.Look? { SmallPage(s + "<script></script>")?.look }
        XCTAssertEqual(look("<style>body { margin: 0; background: #111; }</style>"), .own)
        XCTAssertEqual(look("<style>*{margin:0} html, body{height:100%;background-color:navy}</style>"), .own)
        XCTAssertEqual(look("<body style=\"background:#fff\">"), .own)
        XCTAssertEqual(look("<style>.card { background: white }</style>"), .light)
        XCTAssertEqual(look("<style>h1 { color: #333 }</style>"), .light)
        XCTAssertEqual(look("<canvas></canvas><script>c.fillStyle = 'black'</script>"), .light)
        XCTAssertEqual(look("<input type=range><p id=o></p><style>p { border-color: red; font-size: 20px }</style>"), .bare)
        let d = SmallPage.document("<!doctype html><html><head><title>x</title>", head: "<style>a</style>")
        XCTAssertLessThan(d.range(of: "Content-Security-Policy")!.lowerBound, d.range(of: "<title>")!.lowerBound)
        XCTAssertTrue(SmallPage.mayOpen("about:blank#a")); XCTAssertFalse(SmallPage.mayOpen("https://example.com")); XCTAssertFalse(SmallPage.mayOpen(nil)); XCTAssertFalse(SmallPage.mayOpen("about:srcdoc"))
    }

    // MARK: a small context

    func testOldDrawingsGiveWay() {
        func drawing(_ n: String) -> String { "Here:\n```svg\n<svg viewBox=\"0 0 10 10\"><title>\(n)</title>" + String(repeating: "<circle cx=\"1\" cy=\"2\" r=\"3\"/>", count: 60) + "</svg>\n```\nLike it?" }
        let chat: [Message] = [.user("draw a cat"), Message(role: .assistant, parts: [.text(drawing("Cat"))]), .user("make it blue"), Message(role: .assistant, parts: [.text(drawing("Blue cat"))]), .user("and bigger")]
        let all = TokenCount.estimate(chat)
        XCTAssertEqual(InReply.shorteningOldOnes(chat, to: all), chat, "while it fits, nothing changes")
        let less = InReply.shorteningOldOnes(chat, to: all / 2 + 200)
        XCTAssertEqual(less[1].text, "Here:\n(Shown here: Cat)\nLike it?")
        XCTAssertEqual(less[3], chat[3])
        XCTAssertEqual(InReply.shorteningOldOnes(chat, to: 10)[3], chat[3], "the newest stays, whatever happens")
        let plain: [Message] = [.user("hi"), Message(role: .assistant, parts: [.text("```python\nprint(1)\n```")])]
        XCTAssertEqual(InReply.shorteningOldOnes(plain, to: 1), plain)
    }
}
