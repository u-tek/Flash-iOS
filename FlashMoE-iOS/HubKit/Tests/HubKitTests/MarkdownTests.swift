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
