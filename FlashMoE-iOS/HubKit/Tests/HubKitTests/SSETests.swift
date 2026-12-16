import XCTest
@testable import HubKit

final class SSETests: XCTestCase {
    func testBasicAndCRLF() {
        var p = SSEParser()
        let evs = p.feed("data: one\r\n\r\nevent: x\ndata: two\ndata: three\n\n: comment\n\ndata:four\r\r") + p.finish()
        XCTAssertEqual(evs, [SSEEvent(data: "one"), SSEEvent(event: "x", data: "two\nthree"), SSEEvent(data: "four")])
    }

    func testByteByByteAndMissingFinalBlank() {
        let body = "data: {\"a\":1}\r\n\r\ndata: [DONE]"
        var p = SSEParser()
        var evs: [SSEEvent] = []
        for b in Array(body.utf8) { evs += p.feed([b]) }
        evs += p.finish()
        XCTAssertEqual(evs.map(\.data), ["{\"a\":1}", "[DONE]"])
    }

    func testUTF8SplitAcrossChunks() {
        let bytes = Array("data: héllo 😀\n\n".utf8)
        var p = SSEParser()
        var evs = p.feed(bytes[0..<9])
        evs += p.feed(bytes[9...])
        XCTAssertEqual(evs.map(\.data), ["héllo 😀"])
    }
}
