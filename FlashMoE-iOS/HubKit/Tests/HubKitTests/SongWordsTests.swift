import XCTest
@testable import HubKit

final class SongWordsTests: XCTestCase {
    private let words = SongWords("[verse]\nLast bell, cold platform,\nsteam on the glass.\n\n[chorus]\nNight train, take it slow,\nI know every field we pass.\n")

    func testOnlyWhatIsSung() {
        XCTAssertEqual(words.lines, ["Last bell, cold platform,", "steam on the glass.", "Night train, take it slow,", "I know every field we pass."])
        XCTAssertTrue(SongWords("").lines.isEmpty)
        XCTAssertTrue(SongWords("[verse]\n\n[chorus]").lines.isEmpty)
        XCTAssertNil(SongWords("[instrumental]").index(at: 5, of: 60))
    }

    func testTheyComeOneAfterTheOther() {
        XCTAssertNil(words.index(at: 0, of: 100))                 // music first
        var last = -1
        for t in stride(from: 6.0, through: 100, by: 0.5) {
            let i = words.index(at: t, of: 100)!
            XCTAssertTrue(i == last || i == last + 1)
            last = i
        }
        XCTAssertEqual(last, 3)
        XCTAssertNil(words.index(at: 10, of: 0))
    }

    func testALineIsSungWhereItIsLookedUp() {
        for i in words.lines.indices { XCTAssertEqual(words.index(at: words.time(of: i, in: 160) + 0.01, of: 160), i) }
        XCTAssertEqual(words.time(of: 0, in: 100), 6, accuracy: 0.001)
        XCTAssertEqual(words.time(of: 9, in: 100), 0)
        // the break before the chorus
        let gap = words.time(of: 2, in: 100) - words.time(of: 1, in: 100)
        XCTAssertGreaterThan(gap, words.time(of: 1, in: 100) - words.time(of: 0, in: 100))
    }
}
