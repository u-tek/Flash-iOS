import XCTest
@testable import HubKit

final class FileReadingTests: XCTestCase {
    private let pages = [
        "Tenancy agreement\nBetween Hausverwaltung Kern and the tenant, for flat 3, second floor.",
        "7 Notice\nThe tenancy runs without an end date. The tenant may give three months’ notice in writing,\nby the third working day of a month. Notice by email is not valid.",
        "11 Repairs\nThe landlord keeps the flat in working order. Small repairs up to €100 each are paid by the tenant, at most €300 a year.",
    ]

    func testAnswerAndItsSentence() {
        let a = FileReading.read("Three months, in writing.\nQUOTE: \"The tenant may give three months' notice in writing, by the third working day of a month.\"", pages: pages)
        XCTAssertEqual(a.text, "Three months, in writing.")
        XCTAssertEqual(a.place?.page, 2)
        XCTAssertTrue(pages[1].contains(a.place?.sentence ?? "-"), "it's the page's own text, line break and all")
    }

    func testAChangedQuoteStillFindsThePlace() {
        let a = FileReading.read("Repairs up to €100.\n**QUOTE:** Small repairs of up to €100 are to be paid by the tenant", pages: pages)
        XCTAssertEqual(a.place?.page, 3)
        XCTAssertTrue(a.place?.sentence?.hasPrefix("Small repairs") == true)
    }

    func testNoQuoteNoPlace() {
        let a = FileReading.read("The document doesn't say.", pages: pages)
        XCTAssertNil(a.place)
        XCTAssertEqual(a.text, "The document doesn't say.")
    }

    func testTheQuoteIsNeverShownOnItsWayIn() {
        XCTAssertEqual(FileReading.visible("Three months.\nQUO"), "Three months.")
        XCTAssertEqual(FileReading.visible("Three months.\n**QUOTE"), "Three months.")
        XCTAssertEqual(FileReading.visible("Three months.\nQUOTE: The ten"), "Three months.")
        XCTAssertEqual(FileReading.visible("Three months"), "Three months")
        XCTAssertEqual(FileReading.visible("Q"), "Q", "a first word isn't a quote")
    }

    func testPlaceOfALongReply() {
        let reply = "You can end the lease whenever you like, but you need to do it in writing with three months' notice, and it has to reach them by the third working day of a month. An email isn't enough for that."
        XCTAssertEqual(FileReading.place(of: reply, in: pages)?.page, 2)
        XCTAssertNil(FileReading.place(of: "The weather in Lisbon is warm today.", in: pages))
        XCTAssertNil(FileReading.place(of: "Yes", in: pages))
    }

    func testWholeWhenItFits() {
        let b = BookNotes(title: "Lease", pages: pages)
        XCTAssertTrue(FileReading.document(b, pages: pages, question: "notice", limit: 9000).hasPrefix("[page 1]\n"))
        XCTAssertLessThanOrEqual(FileReading.document(b, pages: pages, question: "notice", limit: 200).count, 200)
    }

    func testMarks() {
        XCTAssertEqual(FileReading.marks(pages: 3), [1, 2, 3])
        let m = FileReading.marks(pages: 300)
        XCTAssertEqual(m.count, 40); XCTAssertEqual(m.first, 1); XCTAssertEqual(m.last, 300)
        XCTAssertEqual(FileReading.marks(pages: 0), [])
    }
}
