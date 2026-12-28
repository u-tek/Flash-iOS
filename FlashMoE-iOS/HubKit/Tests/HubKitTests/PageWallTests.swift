import XCTest
@testable import HubKit

/// Pages made for a profile have no internet. What the policy and the scripts do in a web view was
/// tried in WebKitGTK; this holds on to what they say.
final class PageWallTests: XCTestCase {
    func testThePolicyLetsNothingLoad() {
        var rules: [String: String] = [:]
        for r in PageWall.policy.components(separatedBy: ";") {
            let w = r.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1).map(String.init)
            XCTAssertEqual(w.count, 2, r)
            XCTAssertNil(rules.updateValue(w[1], forKey: w[0]), "\(w[0]) twice: the second one wouldn't count")
        }
        for k in ["default-src", "connect-src", "frame-src", "child-src", "worker-src", "object-src", "media-src", "manifest-src", "base-uri", "form-action"] { XCTAssertEqual(rules[k], "'none'", k) }
        XCTAssertEqual(rules["img-src"], "data: blob:")
        XCTAssertEqual(rules["font-src"], "data:")
        XCTAssertEqual(rules["script-src"], "'unsafe-inline' 'unsafe-eval'")
        XCTAssertEqual(rules["style-src"], "'unsafe-inline'")
        for net in ["http", "https:", "ws:", "wss:", "*", "'self'"] { XCTAssertFalse(PageWall.policy.contains(net), net) }
    }

    /// The policy is the first thing in the document, whatever the page starts with.
    func testNothingComesBeforeThePolicy() {
        for page in ["<h1>Hi</h1>", "<!doctype html><html><head><title>x</title></head><body></body></html>", "<img src=\"https://a.b/c\"><html><head></head>", "<!-- <head> --><head><script src=x></script></head>",
                     "<script>1</script><HEAD>", "--></style></script>"] {
            let d = PageWall.document(page, head: "<style>p{}</style>")
            let policy = d.range(of: PageWall.policy)!, own = d.range(of: page)!
            XCTAssertLessThan(policy.upperBound, own.lowerBound)
            XCTAssertTrue(d.hasPrefix("<!doctype html><html><head><meta http-equiv=\"x-dns-prefetch-control\" content=\"off\"><meta http-equiv=\"Content-Security-Policy\" content=\""))
            XCTAssertLessThan(d.range(of: "<style>p{}")!.upperBound, own.lowerBound)
        }
        XCTAssertFalse(PageWall.policy.contains("\""))
    }

    func testAPageGoesNowhere() {
        XCTAssertTrue(PageWall.mayOpen("about:blank"))
        XCTAssertTrue(PageWall.mayOpen("about:blank#part"))
        for a in ["https://example.com/?what=mine", "http://x", "HTTPS://X", "//x", "tel:112", "mailto:a", "sms:1", "data:text/html,x", "blob:null/1", "about:srcdoc", "about:blankx", "javascript:1", "file:///x", "flashmoe://x", "itms-apps://x", ""] {
            XCTAssertFalse(PageWall.mayOpen(a), a)
        }
        XCTAssertFalse(PageWall.mayOpen(nil))
    }

    func testWhatCouldConnectIsTakenAway() {
        for n in ["XMLHttpRequest", "WebSocket", "WebTransport", "EventSource", "RTCPeerConnection", "webkitRTCPeerConnection", "Worker", "SharedWorker", "sendBeacon", "share", "'fetch'", "'open'"] { XCTAssertTrue(PageWall.script.contains(n), n) }
        XCTAssertTrue(PageWall.script.contains(PageWall.no))
        for n in ["iframe", "object", "embed", "link", "base"] { XCTAssertTrue(PageWall.watch.contains(n), n) }
    }

    /// `watch` doesn't see into a shadow tree, and a frame in one can be a window `script` never ran
    /// in: they're only made by the page's `attachShadow`, which looks after them, never by HTML.
    func testShadowTreesHoldNoFrames() {
        let d = PageWall.document("<div><template ShadowRootMode=closed><iframe src=\"javascript:1\"></iframe></template></div>", head: "")
        XCTAssertNil(d.range(of: "shadowrootmode", options: .caseInsensitive))
        XCTAssertTrue(d.contains("<template data-shadow=closed>"))
        for n in ["'attachShadow'", "'setHTMLUnsafe'", "'parseHTMLUnsafe'", "'write', 'writeln'"] { XCTAssertTrue(PageWall.script.contains(n), n) }
    }

    /// A model is told what in its page can't work.
    func testWhatNeedsTheInternetIsFound() {
        XCTAssertEqual(PageWall.wants("<script>const r = await hub.fetch('https://a.b')</script>"), ["loading or sending from a script"])
        XCTAssertEqual(PageWall.wants("<script>fetch(url).then(r => r.json())</script>"), ["loading or sending from a script"])
        XCTAssertEqual(PageWall.wants("<script>new WebSocket('wss://a.b')</script>"), ["loading or sending from a script"])
        XCTAssertEqual(PageWall.wants("<script src=\"https://cdn.x/chart.js\"></script>"), ["scripts, styles or fonts from elsewhere"])
        XCTAssertEqual(PageWall.wants("<style>@import url(https://fonts.x/a.css)</style>"), ["scripts, styles or fonts from elsewhere"])
        XCTAssertEqual(PageWall.wants("<img src='https://a.b/c.png'>"), ["pictures or sound from an address"])
        XCTAssertEqual(PageWall.wants("<div style=\"background:url(//a.b/c.png)\">"), ["pictures or sound from an address"])
        XCTAssertEqual(PageWall.wants("<iframe></iframe>"), ["frames"])
        XCTAssertEqual(PageWall.wants("<a class=x href=\"https://a.b\">x</a>"), ["links"])
        // what works is left alone
        let fine = """
        <h1>Week</h1><a href="#top">Up</a><img id="p"><svg xmlns="http://www.w3.org/2000/svg"></svg>
        <script>const r = await hub.data('calendar'); p.src = r[0].src; img.src = 'data:image/png;base64,AA'; prefetch(1); document.createElementNS('http://www.w3.org/2000/svg', 'svg'); hub.say('open files')</script>
        """
        XCTAssertEqual(PageWall.wants(fine), [])
    }
}
