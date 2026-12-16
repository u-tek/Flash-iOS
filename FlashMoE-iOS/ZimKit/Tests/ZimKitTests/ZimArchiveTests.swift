import XCTest
@testable import ZimKit

/// Runs against openzim/zim-testing-suite (set ZIM_TESTDATA to its data/ folder).
final class ZimArchiveTests: XCTestCase {
    private func file(_ rel: String) throws -> URL {
        guard let root = ProcessInfo.processInfo.environment["ZIM_TESTDATA"] else {
            throw XCTSkip("ZIM_TESTDATA not set")
        }
        let u = URL(fileURLWithPath: root).appendingPathComponent(rel)
        guard FileManager.default.fileExists(atPath: u.path) else { throw XCTSkip("missing \(rel)") }
        return u
    }

    func testNewSchemeSmall() throws {
        let z = try ZimArchive(url: file("nons/small.zim"))
        XCTAssertEqual(z.header.majorVersion, 6)
        XCTAssertEqual(z.contentNamespace, "C")
        let main = try XCTUnwrap(try z.mainPage())
        XCTAssertEqual(main.title, "Test ZIM file")
        XCTAssertEqual(z.mimeType(main), "text/html")
        let html = String(decoding: try z.content(main), as: UTF8.self)
        XCTAssertTrue(html.lowercased().contains("<html") || html.lowercased().contains("<body"), html)
        XCTAssertNotNil(z.metadata("Language"))
        XCTAssertEqual(try z.titles(startingWith: "test zim").first?.title, "Test ZIM file")
        XCTAssertEqual(try z.article(titled: "test ZIM file")?.path, "main.html")
    }

    /// Old namespace scheme ('A' articles) and xz-compressed clusters.
    func testOldSchemeSmallXZ() throws {
        let z = try ZimArchive(url: file("withns/small.zim"))
        XCTAssertEqual(z.header.majorVersion, 5)
        XCTAssertEqual(z.contentNamespace, "A")
        let main = try XCTUnwrap(try z.mainPage())
        XCTAssertEqual(main.namespace, "A")
        XCTAssertEqual(main.title, "Test ZIM file")
        let html = String(decoding: try z.content(main), as: UTF8.self)
        XCTAssertFalse(html.isEmpty)
        XCTAssertEqual(try z.titles(startingWith: "Test").map(\.title), ["Test ZIM file"])
        XCTAssertEqual(z.metadata("Language")?.isEmpty, false)
    }

    func testWikipediaMini() throws {
        let z = try ZimArchive(url: file("nons/wikipedia_en_climate_change_mini_2024-06.zim"))
        XCTAssertEqual(try z.titleCount(), 3821)
        XCTAssertEqual(z.metadata("Language"), "eng")

        let hits = try z.titles(startingWith: "greenhouse", limit: 30)
        XCTAssertFalse(hits.isEmpty)
        for h in hits { XCTAssertTrue(h.title.lowercased().hasPrefix("greenhouse"), h.title) }
        XCTAssertTrue(hits.contains { $0.title == "Greenhouse Development Rights" })

        let gdr = try XCTUnwrap(try z.article(titled: "greenhouse development rights"))
        XCTAssertEqual(gdr.title, "Greenhouse Development Rights")
        let text = ZimText.plainText(html: String(decoding: try z.content(gdr), as: UTF8.self))
        XCTAssertTrue(text.contains("justice-based effort-sharing framework"), String(text.prefix(400)))
        XCTAssertFalse(text.contains(".mw-parser-output"))
        XCTAssertFalse(text.contains("<"))

        // a redirect title, which the front-article index leaves out
        let r = try XCTUnwrap(try z.article(titled: "10:10 Campaign"))
        XCTAssertFalse(r.isRedirect)
        XCTAssertTrue(z.isArticle(r))

        let main = try XCTUnwrap(try z.mainPage())
        XCTAssertTrue(z.isArticle(main))

        XCTAssertNil(try z.article(titled: "Definitely not an article title 123"))
    }

    func testPassagesAndRanking() throws {
        let z = try ZimArchive(url: file("nons/wikipedia_en_climate_change_mini_2024-06.zim"))
        let a = try XCTUnwrap(try z.article(titled: "Greenhouse Development Rights"))
        let text = ZimText.plainText(html: String(decoding: try z.content(a), as: UTF8.self))
        let ps = ZimText.passages(text, size: 600)
        XCTAssertGreaterThan(ps.count, 1)
        let top = ZimText.best(ps, for: "How are fair shares of climate costs calculated?", limit: 3)
        XCTAssertEqual(top.count, min(3, ps.count))
        XCTAssertTrue(top.joined().lowercased().contains("fair"))
    }

    func testOtherFiles() throws {
        let z = try ZimArchive(url: file("nons/wikibooks_be_all_nopic_2017-02.zim"))
        let main = try XCTUnwrap(try z.mainPage())
        XCTAssertTrue(z.isArticle(main))
        XCTAssertFalse(try z.content(main).isEmpty)
    }

    /// Damaged files must fail with an error, never crash.
    func testInvalidFilesDoNotCrash() throws {
        guard let root = ProcessInfo.processInfo.environment["ZIM_TESTDATA"] else { throw XCTSkip("ZIM_TESTDATA not set") }
        var checked = 0
        for dir in ["nons", "withns"] {
            let d = URL(fileURLWithPath: root).appendingPathComponent(dir)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []
            for n in names.sorted() where n.hasPrefix("invalid.") {
                checked += 1
                guard let z = try? ZimArchive(url: d.appendingPathComponent(n)) else { continue }
                _ = try? z.mainPage()
                _ = try? z.titleCount()
                _ = try? z.titles(startingWith: "a")
                _ = try? z.article(titled: "main")
                for i in 0..<min(z.header.entryCount, 64) {
                    if let e = try? z.entry(at: i) { _ = try? z.content(e) }
                }
            }
        }
        XCTAssertGreaterThan(checked, 10)
    }

    func testEntities() {
        XCTAssertEqual(ZimText.decodeEntities("a &amp; b &#233; &#x41; &nbsp;&bogus; &"), "a & b é A  &bogus; &")
        let t = ZimText.plainText(html: "<html><head><title>x</title></head><body><h2>Intro<span class=\"mw-editsection\">edit</span></h2><p>Hello<sup class=\"reference\">[1]</sup> world.</p><script>var x=1;</script><ul><li>One</li><li>Two</li></ul><table><tr><th>Population</th><td>5</td></tr></table></body></html>")
        XCTAssertEqual(t, "## Intro\n\nHello world.\n\n• One\n• Two\n\nPopulation | 5")
    }
}
