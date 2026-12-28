import XCTest
@testable import HubKit

final class SongsTests: XCTestCase {
    func testTitles() {
        XCTAssertEqual(Songs.title(for: "Make me a song about the last train home, slow and warm"), "The last train home")
        XCTAssertEqual(Songs.title(for: "warm indie folk with brushed drums and a low voice"), "Warm indie folk with brushed drums")
        XCTAssertEqual(Songs.title(for: "  \n"), "Song")
        XCTAssertEqual(Songs.title(for: "song"), "Song")
        XCTAssertEqual(Songs.title(for: "Songbirds at dawn"), "Songbirds at dawn")
        XCTAssertEqual(Songs.title(for: "...and then"), "...and then")
    }

    func testLengthsAndClock() {
        XCTAssertEqual(Songs.lengths.map(Songs.name(length:)), ["30 s", "1 min", "2 min", "3 min", "5 min", "10 min"])
        XCTAssertEqual(Songs.nearest(160), 180)
        XCTAssertEqual(Songs.nearest(5), 30)
        XCTAssertEqual(Songs.clock(160.9), "2:40")
        XCTAssertEqual(Songs.clock(65), "1:05")
        XCTAssertEqual(Songs.clock(.nan), "0:00")
    }

    func testLine() {
        var s = Song(date: Date(timeIntervalSince1970: 0), title: "A", style: "b", lyrics: "", seconds: 160, bpm: "96", key: "A minor", seed: 1, bars: [])
        XCTAssertEqual(s.line, "2:40 · 96 BPM · A minor")
        s.bpm = "N/A"; s.key = nil
        XCTAssertEqual(s.line, "2:40")
    }

    func testKeptSongsStillLoad() throws {
        let old = #"[{"id":"3F2504E0-4F89-11D3-9A0C-0305E82C3301","date":0,"title":"A","style":"b","lyrics":"","seconds":160,"seed":18446744073709551615,"bars":[0.5]}]"#
        let song = try XCTUnwrap(JSONDecoder().decode([Song].self, from: Data(old.utf8)).first)
        XCTAssertEqual(song.seed, .max)
        XCTAssertNil(song.isPrivate)
        XCTAssertNil(song.bpm)
        var mine = song
        mine.isPrivate = true
        XCTAssertEqual(try JSONDecoder().decode(Song.self, from: JSONEncoder().encode(mine)), mine)
    }

    func testParts() {
        XCTAssertEqual(Songs.adding("verse", to: ""), "[verse]\n")
        XCTAssertEqual(Songs.adding("chorus", to: "[verse]\nOne line\n\n\n"), "[verse]\nOne line\n\n[chorus]\n")
    }

    func testProgressOnlyGoesUp() {
        var last = -1.0
        for stage in [Songs.Stage.planning, .composing, .sound] {
            for d in stride(from: 0.0, through: 1, by: 0.25) {
                let w = Songs.whole(stage, d)
                XCTAssertGreaterThanOrEqual(w, last); last = w
            }
        }
        XCTAssertEqual(last, 1, accuracy: 1e-9)
        XCTAssertEqual(Songs.whole(.sound, 7), 1, accuracy: 1e-9)
    }

    func testBars() {
        // two seconds at 800 a second, the second one twice as loud, handed over in uneven parts
        let sound = (0..<1600).flatMap { i -> [Float] in let v: Float = (i < 800 ? 0.25 : 0.5) * (i % 2 == 0 ? 1 : -1); return [v, v] }
        var b = SongBars(seconds: 2, rate: 800)
        XCTAssertEqual(b.bars, [])
        b.take(Array(sound[..<1000]))
        XCTAssertEqual(b.bars.count, 25)
        b.take(Array(sound[1000...]))
        XCTAssertEqual(b.bars.count, SongBars.count)
        XCTAssertEqual(b.bars.first!, 0.5, accuracy: 1e-4)
        XCTAssertEqual(b.bars.last!, 1, accuracy: 1e-4)
        // longer than asked for: it goes into the last bar; silence and broken numbers don't break it
        b.take([Float](repeating: .nan, count: 64))
        XCTAssertEqual(b.bars.count, SongBars.count)
        XCTAssertTrue(b.bars.allSatisfy { $0.isFinite && $0 <= 1 })
        var quiet = SongBars(seconds: 1, rate: 80)
        quiet.take([Float](repeating: 0, count: 160))
        XCTAssertEqual(Set(quiet.bars), [0.03])
    }
}
