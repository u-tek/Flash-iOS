import XCTest
@testable import HubKit

final class SafeFileTests: XCTestCase {
    private let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    override func setUp() { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testWhatWasKeptComesBack() throws {
        for name in ["a.json", "a.plist"] {
            var f = SafeFile<[String: Int]>(dir.appendingPathComponent(name))
            XCTAssertNil(f.read()); XCTAssertFalse(f.isShut, "there's no file yet, so one may be written")
            try f.write(["x": 1])
            XCTAssertEqual(f.read(), ["x": 1])
        }
        XCTAssertEqual(try PropertyListDecoder().decode([String: Int].self, from: Data(contentsOf: dir.appendingPathComponent("a.plist"))), ["x": 1])
    }

    func testWhatMakesNoSenseIsPutAside() throws {
        let url = dir.appendingPathComponent("a.json")
        try Data("not this".utf8).write(to: url)
        var f = SafeFile<[Int]>(url)
        XCTAssertNil(f.read()); XCTAssertFalse(f.isShut); XCTAssertTrue(f.isAside)
        try f.write([1])
        XCTAssertEqual(f.read(), [1]); XCTAssertEqual(try String(contentsOf: url.aside, encoding: .utf8), "not this")
    }

    func testWhatIsShutIsLeftAlone() throws {
        // a folder in its place: it's there and can't be opened, like a file on a locked phone
        let url = dir.appendingPathComponent("a.json")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var f = SafeFile<[Int]>(url)
        XCTAssertNil(f.read()); XCTAssertTrue(f.isShut)
        try f.write([2])
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path)); XCTAssertFalse(FileManager.default.fileExists(atPath: url.aside.path))
        // it's open by now
        try FileManager.default.removeItem(at: url)
        try Data("[1]".utf8).write(to: url)
        XCTAssertEqual(f.read(), [1]); XCTAssertFalse(f.isShut)
    }

    func testAListWithoutTheOnesThatCannotBeRead() throws {
        let url = dir.appendingPathComponent("a.json")
        try Data(#"[1, "two", 3]"#.utf8).write(to: url)
        var f = SafeFile<[Int]>(url) { try JSONDecoder().decode([Kept<Int>].self, from: $0).compactMap(\.value) }
        XCTAssertEqual(f.read(), [1, 3])
    }
}
