import XCTest
@testable import HubKit

final class MarkdownTests: XCTestCase {
    func testMixedDocument() {
        let md = """
        # Title

        Some **bold** text
        on two lines.

        - one
        - two
          - nested
        - [x] done

        1. first
        2. second

        ```swift
        let x = 1
        ```

        > quoted
        > more

        | A | B |
        |:--|--:|
        | 1 | 2 |
        | 3 |

        ---
        Setext
        ===
        """
        let b = Markdown.parse(md)
        XCTAssertEqual(b, [
            .heading(level: 1, text: "Title"),
            .paragraph("Some **bold** text\non two lines."),
            .list([ListItem(text: "one", depth: 0, number: nil, checked: nil),
                   ListItem(text: "two", depth: 0, number: nil, checked: nil),
                   ListItem(text: "nested", depth: 1, number: nil, checked: nil),
                   ListItem(text: "done", depth: 0, number: nil, checked: true)]),
            .list([ListItem(text: "first", depth: 0, number: 1, checked: nil),
                   ListItem(text: "second", depth: 0, number: 2, checked: nil)]),
            .code(language: "swift", code: "let x = 1", closed: true),
            .quote([.paragraph("quoted\nmore")]),
            .table(header: ["A", "B"], alignments: [.leading, .trailing], rows: [["1", "2"], ["3", ""]]),
            .rule,
            .heading(level: 1, text: "Setext"),
        ])
    }

    /// Read piece by piece, or changed in the middle, it comes out as if read at once.
    func testReaderAgreesWithParse() {
        let texts = ["""
        # Title

        Some **bold** text [1]
        on two lines, *é* 👩‍💻.

        - one
        - two
          - nested
          more of it

          and more
        - [x] done
        1. first
        2. second
        a | b
        --|--
        1 | 2
        x

        ```swift
        let x = 1

        - not a list
        ```
        > quoted
        lazy
        > - more
        $$
        E = mc^2
        $$
        * * *
        Setext
        ---
        - item

        - item

        Last words
        ===
        """, "a\n-\n- b\n--\n---\n| x |\n|---|\n| 1 |\n\n~~~\n```\n~~~\n1. a\n- b\n1) c\n\n   d\n\ne", "one\r\ntwo\r\n\r\n- a\r\n- b\r\n\r\nend"]
        for t in texts {
            for step in [1, 3, 11] {
                let r = Markdown.Reader()
                for n in stride(from: 0, through: t.count + step, by: step) {
                    let part = String(t.prefix(n))
                    XCTAssertEqual(r.parse(part), Markdown.parse(part), "after \(n) letters")
                }
                // a source number becomes a link once it's closed, words go
                for cut in stride(from: 0, to: t.count, by: 7) {
                    let other = String(t.prefix(cut)) + "[[1]](cite:0)\n" + String(t.suffix(max(0, t.count - cut - 5)))
                    XCTAssertEqual(r.parse(other), Markdown.parse(other), "changed at \(cut)")
                    XCTAssertEqual(r.parse(t), Markdown.parse(t), "changed back at \(cut)")
                }
            }
        }
    }

    func testReaderIsQuick() {
        let t = String(repeating: "Some words of a paragraph with **bold** in it, and `code`.\n\n- one\n- two\n\n", count: 200)
        let r = Markdown.Reader()
        var (whole, piece) = (0.0, 0.0)
        for n in stride(from: t.count - 600, to: t.count, by: 6) {
            let part = String(t.prefix(n)), a = Date()
            _ = Markdown.parse(part)
            let b = Date()
            _ = r.parse(part)
            whole += b.timeIntervalSince(a); piece += Date().timeIntervalSince(b)
        }
        print(String(format: "markdown of %d letters: %.2f ms at once, %.2f ms going on", t.count, whole * 10, piece * 10))
        XCTAssertLessThan(piece, whole)
    }

    func testUnclosedFenceWhileStreaming() {
        XCTAssertEqual(Markdown.parse("Here:\n```html\n<b>hi</b>\n"),
                       [.paragraph("Here:"), .code(language: "html", code: "<b>hi</b>\n", closed: false)])
    }

    func testMathAndRules() {
        XCTAssertEqual(Markdown.parse("$$\nE = mc^2\n$$\n* * *\n$$a+b$$"), [.math("E = mc^2"), .rule, .math("a+b")])
    }

    func testListContinuationAndEnd() {
        let b = Markdown.parse("- item\n  more text\n\nAfter")
        XCTAssertEqual(b, [.list([ListItem(text: "item\nmore text", depth: 0, number: nil, checked: nil)]), .paragraph("After")])
    }

    func testPipeInCodeSpanDoesNotSplitCell() {
        let b = Markdown.parse("| c |\n|---|\n| `a|b` |")
        XCTAssertEqual(b, [.table(header: ["c"], alignments: [.leading], rows: [["`a|b`"]])])
    }

    func testPreviewable() {
        XCTAssertTrue(Markdown.isPreviewable(language: "HTML"))
        XCTAssertFalse(Markdown.isPreviewable(language: "python"))
        XCTAssertTrue(Markdown.isPreviewable(language: "jsx"))
        XCTAssertTrue(Markdown.isPreviewable(language: "tsx"))
    }
}
