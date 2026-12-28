import XCTest
@testable import HubKit

final class SVGDrawingTests: XCTestCase {
    private let cat = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!-- A cat in space -->
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 300">
      <title>Cat in space</title>
      <defs>
        <radialGradient id="glow" cx="50%"><stop offset="0" stop-color="#fff"/><stop offset="1" stop-color="#123"/></radialGradient>
        <style>.star { fill: white; } @keyframes blink { 0% { opacity: 1 } 100% { opacity: .2 } } .star { animation: blink 2s infinite }</style>
      </defs>
      <rect width="400" height="300" fill="#0b1030"/>
      <circle class="star" cx="40" cy="30" r="2"/>
      <g id="catBody" transform="translate(200 150)">
        <path d="M0 0 L10 10 Z" fill='orange' stroke-width=2 />
        <text x="0" y="60">Meow &amp; more</text>
      </g>
    </svg>
    """

    func testReadsAWholeOne() throws {
        let d = try XCTUnwrap(SVGDrawing(cat))
        XCTAssertEqual(d.title, "Cat in space")
        XCTAssertEqual(d.width, 400); XCTAssertEqual(d.height, 300)
        XCTAssertTrue(d.isWhole)
        XCTAssertTrue(d.moves)
        XCTAssertEqual(d.shapes, 4)
        XCTAssertEqual(d.ground, .any, "its own sky is behind it")
        XCTAssertTrue(d.code.hasPrefix("<svg xmlns=\"http://www.w3.org/2000/svg\""))
        XCTAssertTrue(d.code.hasSuffix("</g></svg>"), d.code)
        XCTAssertTrue(d.code.contains("Meow &amp; more"))
        XCTAssertEqual(d.words, "Meow & more \n Cat in space")
        XCTAssertTrue(d.names.contains("cat Body"), d.names)
        assertBalanced(d.code)
    }

    /// Whatever it's cut off at, what's shown is whole.
    func testCutAnywhere() {
        let all = Array(cat)
        var last = 0
        for n in stride(from: 0, through: all.count, by: 3) {
            guard let d = SVGDrawing(String(all.prefix(n))) else { XCTAssertLessThan(n, 160); continue }
            assertBalanced(d.code)
            XCTAssertEqual(d.width, 400)
            XCTAssertGreaterThanOrEqual(d.shapes, last, "it only grows")
            last = d.shapes
        }
        XCTAssertEqual(last, 4)
    }

    func testCutPlaces() throws {
        func code(_ s: String) -> String { SVGDrawing("<svg viewBox='0 0 10 10'>" + s)?.code.components(separatedBy: "height=\"10\">").last ?? "nil" }
        XCTAssertNil(SVGDrawing("<svg viewBox=\"0 0 400"))
        XCTAssertNil(SVGDrawing("<svg"))
        XCTAssertEqual(code(""), "</svg>")
        XCTAssertEqual(code("<path d=\"M0 0 L5"), "</svg>")
        XCTAssertEqual(code("<rect width='3'/><cir"), "<rect width=\"3\"/></svg>")
        XCTAssertEqual(code("<g fill=\"red\"><circle r=\"3\""), "<g fill=\"red\"></g></svg>")
        XCTAssertEqual(code("<g style=\"fill:red;str"), "</svg>")
        XCTAssertEqual(code("<text>Hel"), "<text>Hel</text></svg>")
        XCTAssertEqual(code("<text>caf&eac"), "<text>caf</text></svg>")
        XCTAssertEqual(code("<!-- a body that is n"), "</svg>")
        XCTAssertEqual(code("<defs><style>.a { fill: red } .b { fi"), "<defs><style>.a { fill: red }</style></defs></svg>")
        XCTAssertEqual(code("<defs><linearGradient id=\"a\"><stop offset=\"0\"/><stop off"), "<defs><linearGradient id=\"a\"><stop offset=\"0\"/></linearGradient></defs></svg>")
        XCTAssertEqual(code("<g><rect width='1'/></g"), "<g><rect width=\"1\"/></g></svg>")
        XCTAssertEqual(code("<"), "</svg>")
        XCTAssertEqual(code("</"), "</svg>")
    }

    func testSloppyOnes() {
        func code(_ s: String) -> String { SVGDrawing(s)?.code.components(separatedBy: "height=\"10\">").last ?? "nil" }
        XCTAssertEqual(code("<SVG width=10 height=10px><RECT WIDTH=5 /><lineargradient gradientunits='x'></lineargradient></SVG>"), "<rect width=\"5\"/><linearGradient gradientUnits=\"x\"></linearGradient></svg>")
        XCTAssertEqual(code("<svg viewBox='0,0,10,10'><g><rect width='1'></svg>"), "<g><rect width=\"1\"></rect></g></svg>", "what was never closed is closed")
        XCTAssertEqual(code("<svg viewBox='0 0 10 10'><rect x='1' x='2'/></g></svg>"), "<rect x=\"1\"/></svg>")
        XCTAssertEqual(code("<svg viewBox='0 0 10 10'><text>1 < 2 & 3&nbsp;&copy;&what;</text></svg>"), "<text>1 &lt; 2 &amp; 3\u{A0}©&amp;what;</text></svg>")
        XCTAssertEqual(code("<svg viewBox='0 0 10 10'>Here it is<rect/></svg>"), "<rect/></svg>")
        XCTAssertNil(SVGDrawing("<svgs>"))
        XCTAssertNil(SVGDrawing("no drawing"))
        XCTAssertNil(SVGDrawing(""))
    }

    /// No scripts, no addresses, nothing to press.
    func testOnlyShapesGetThrough() throws {
        let bad = """
        <svg viewBox="0 0 10 10" onload="alert(1)" xmlns:evil="http://evil.example">
        <script>fetch('https://evil.example')</script><script href="https://evil.example/a.js"/>
        <foreignObject width="10"><body><iframe src="https://evil.example"></iframe></body></foreignObject>
        <a href="https://evil.example"><circle r="2" onclick="go()"/></a>
        <a xlink:href="javascript:alert(1)"><rect width="1" fill="url(https://evil.example/x.svg#a)"/></a>
        <image href="https://evil.example/pixel.png" width="1"/>
        <image href="data:image/png;base64,AAAA" width="1"/>
        <image href="data:image/svg+xml;base64,AAAA" width="1"/>
        <use href="https://evil.example/x.svg#a"/><use xlink:href="#ok"/>
        <animate attributeName="href" to="https://evil.example"/><set attributeName="xlink:href" to="javascript:alert(1)"/>
        <rect style="fill: u&#114;l('//evil.example/a'); background: \\75rl(//evil.example)"/>
        <style>@import url("https://evil.example/a.css"); @font-face { font-family: x; src: url(https://evil.example/f.woff) } .a { fill: url(#ok); background-image: URL( 'https://evil.example/b' ) } .b { background: image-set("https://evil.example/c" 1x) }</style>
        <feImage href="https://evil.example/d"/><animateMotion><mpath href="#ok"/></animateMotion>
        </svg>
        """
        let d = try XCTUnwrap(SVGDrawing(bad))
        XCTAssertFalse(d.code.contains("evil"), d.code)
        for w in ["script", "javascript", "onload", "onclick", "foreignObject", "iframe", "<a ", "<a>", "feImage", "image/svg"] { XCTAssertFalse(d.code.contains(w), w + ": " + d.code) }
        XCTAssertTrue(d.code.contains("<use xlink:href=\"#ok\"/>"))
        XCTAssertTrue(d.code.contains("data:image/png;base64,AAAA"))
        XCTAssertTrue(d.code.contains("fill: url(#ok)"), d.code)
        XCTAssertTrue(d.code.contains("<circle r=\"2\"/>"))
        XCTAssertTrue(d.isWhole)
        assertBalanced(d.code)
    }

    func testAScriptIsSkippedWhileItsWritten() throws {
        let d = try XCTUnwrap(SVGDrawing("<svg viewBox='0 0 10 10'><rect/><script>if (a < b) { document.write('<circle r=1/>"))
        XCTAssertEqual(d.shapes, 1)
        XCTAssertFalse(d.code.contains("circle"))
    }

    func testSizes() {
        func size(_ a: String) -> [Double] { SVGDrawing("<svg \(a)></svg>").map { [$0.width, $0.height] } ?? [] }
        XCTAssertEqual(size("viewBox='0 0 24 24' width='100%'"), [24, 24])
        XCTAssertEqual(size("viewBox='-50 -50 100 200'"), [100, 200])
        XCTAssertEqual(size("width='640' height='480'"), [640, 480])
        XCTAssertEqual(size("width='100%' height='100%'"), [300, 150])
        XCTAssertEqual(size("viewBox='0 0 0 0' width='20' height='10'"), [20, 10])
        XCTAssertEqual(size("viewBox='0 0 abc'"), [300, 150])
        XCTAssertEqual(size(" "), [300, 150])
    }

    func testWhatHasToBeBehindIt() {
        func ground(_ s: String) -> SVGDrawing.Ground? { SVGDrawing("<svg viewBox='0 0 100 100'>\(s)</svg>")?.ground }
        XCTAssertEqual(ground("<path d='M1 1 L 40 40' stroke='#000' fill='none'/>"), .light)
        XCTAssertEqual(ground("<circle r='20'/>"), .light, "black when nothing's said")
        XCTAssertEqual(ground("<circle r='20' fill='white'/><circle r='2' fill='#fafafa'/>"), .dark)
        XCTAssertEqual(ground("<circle r='20' fill='orange'/>"), .any)
        XCTAssertEqual(ground("<rect width='100%' height='100%' fill='url(#sky)'/><circle r='20'/>"), .any)
        XCTAssertEqual(ground("<rect width='100' height='100' fill='none' stroke='black'/><circle r='20'/>"), .light)
        XCTAssertEqual(ground("<g fill='none' stroke='currentColor'><circle r='20'/></g>"), .any)
        XCTAssertEqual(ground("<defs><rect width='100' height='100'/></defs><circle r='20' style='fill:#111'/>"), .light)
        XCTAssertEqual(SVGDrawing("<svg viewBox='0 0 9 9' style='background:#fff'><circle r='2'/></svg>")?.ground, .any)
        XCTAssertEqual(ground("<path d='M0 0H100V100H0z' fill='#eee'/><circle r='20'/>"), .any)
    }

    func testWhichBlocksAreDrawings() {
        XCTAssertTrue(SVGDrawing.isDrawing("svg", "<g>"))
        XCTAssertTrue(SVGDrawing.isDrawing("SVG title=cat", ""))
        XCTAssertTrue(SVGDrawing.isDrawing("xml", "<?xml version=\"1.0\"?>\n<svg viewBox='0 0 1 1'></svg>\n"))
        XCTAssertTrue(SVGDrawing.isDrawing("html", "<svg viewBox='0 0 1 1'>"))
        XCTAssertTrue(SVGDrawing.isDrawing("", "<!-- cat -->\n<svg></svg>"))
        XCTAssertFalse(SVGDrawing.isDrawing("html", "<svg></svg><p>and a page</p>"))
        XCTAssertFalse(SVGDrawing.isDrawing("html", "<!doctype html><svg></svg>"))
        XCTAssertFalse(SVGDrawing.isDrawing("xml", "<rss></rss>"))
        XCTAssertFalse(SVGDrawing.isDrawing("swift", "<svg></svg>"))
        XCTAssertFalse(SVGDrawing.isDrawing("", "<svgfoo>"))
    }

    func testGivingItAName() {
        XCTAssertEqual(SVGDrawing.titled("<svg viewBox='0 0 1 1'><g/></svg>", "A & B"), "<svg viewBox='0 0 1 1'><title>A &amp; B</title><g/></svg>")
        XCTAssertEqual(SVGDrawing.titled("<svg><title>Own</title></svg>", "x"), "<svg><title>Own</title></svg>")
        XCTAssertEqual(SVGDrawing.titled("", "x"), "")
    }

    /// A few lines that show each other again and again are billions of shapes.
    func testTooMuchToDraw() {
        func nested(_ n: Int) -> String {
            "<svg viewBox='0 0 9 9'><use href='#a\(n)'/><defs><g id='a0'><rect/></g>" + (1...n).map { i in "<g id='a\(i)'>" + String(repeating: "<use xlink:href='#a\(i - 1)'/>", count: 10) + "</g>" }.joined() + "</defs></svg>"
        }
        XCTAssertNotNil(SVGDrawing(nested(3)))
        XCTAssertNil(SVGDrawing(nested(9)))
        XCTAssertNil(SVGDrawing("<svg viewBox='0 0 9 9'>" + (1...9).map { i in "<pattern id='p\(i)'>" + String(repeating: "<rect fill='url(#p\(i - 1))'/>", count: 10) + "</pattern>" }.joined() + "<rect fill='url(#p9)'/></svg>"))
        let tens = String(repeating: "<use href='#a'/>", count: 300)
        XCTAssertNil(SVGDrawing("<svg viewBox='0 0 9 9'><defs><g id='a'>" + String(repeating: "<rect/>", count: 300) + "</g><g id='a'><rect/></g></defs>\(tens)</svg>"), "the browser shows the first of two with one name")
        XCTAssertNotNil(SVGDrawing("<svg viewBox='0 0 9 9'><g id='a'><use href='#b'/></g><g id='b'><use href='#a'/></g><use href='#gone'/></svg>"), "in a circle is nothing at all")
        XCTAssertNil(SVGDrawing("<svg viewBox='0 0 9 9'><use href='#a9000'/>" + (1...9000).map { "<g id='a\($0)'><use href='#a\($0 - 1)'/></g>" }.joined() + "</svg>"))
        XCTAssertEqual(SVGDrawing("<svg viewBox='0 0 1 100000'><rect/></svg>")?.aspect, 0.05)
    }

    func testALongOneIsQuick() {
        let many = "<svg viewBox='0 0 100 100'>" + (0..<4000).map { "<circle cx=\"\($0)\" cy=\"5\" r=\"1\" fill=\"#abc\"/>" }.joined() + "</svg>"
        let from = Date()
        XCTAssertEqual(SVGDrawing(many)?.shapes, 4000)
        XCTAssertLessThan(Date().timeIntervalSince(from), 3)
    }

    /// Every tag that opens is closed, in order.
    private func assertBalanced(_ code: String, line: UInt = #line) {
        var open: [String] = []
        let re = try! NSRegularExpression(pattern: #"<(/?)([A-Za-z]+)((?:\s[^<>"]*(?:"[^"<]*")?)*)(/?)>"#)
        for m in re.matches(in: code, range: NSRange(code.startIndex..., in: code)) {
            func g(_ i: Int) -> String { Range(m.range(at: i), in: code).map { String(code[$0]) } ?? "" }
            if g(1) == "/" { XCTAssertEqual(open.popLast(), g(2), code, line: line) } else if g(4) != "/", !g(3).hasSuffix("/") { open.append(g(2)) }
        }
        XCTAssertTrue(open.isEmpty, "\(open) \(code)", line: line)
    }
}
