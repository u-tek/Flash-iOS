import XCTest
@testable import HubKit

final class SongSoundTests: XCTestCase {
    // MARK: the sound while it's made

    func testSoundCanBeReadWhileItIsMade() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("song-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pcm = try SongPCM(rate: 100, in: folder)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [], "it has no name, so nothing stays behind")
        XCTAssertEqual(pcm.read(from: 0, count: 10).left, [])
        try pcm.add((0..<100).flatMap { i -> [Float] in [Float(i) / 200, -Float(i) / 200] })
        XCTAssertEqual(pcm.frames, 100)
        XCTAssertEqual(pcm.seconds, 1, accuracy: 1e-9)
        XCTAssertFalse(pcm.isDone)
        try pcm.add([2, -2, .nan, 0.25])
        let end = pcm.read(from: 98, count: 50)
        XCTAssertEqual(end.left.count, 4)
        for (a, b) in zip(end.left, [0.49, 0.495, 1, 0]) { XCTAssertEqual(Double(a), b, accuracy: 1e-4) }
        for (a, b) in zip(end.right, [-0.49, -0.495, -1, 0.25]) { XCTAssertEqual(Double(a), b, accuracy: 1e-4) }
        XCTAssertEqual(pcm.read(from: 102, count: 5).left, [])
        XCTAssertEqual(pcm.read(from: -1, count: 5).left, [])
        pcm.finish()
        XCTAssertTrue(pcm.isDone)
        try pcm.add([0.5, 0.5])
        XCTAssertEqual(pcm.frames, 102, "nothing after the end")
        XCTAssertEqual(pcm.read(from: 0, count: 102).right.count, 102)
    }

    func testReadingFromAnotherThread() throws {
        let pcm = try SongPCM(rate: 48_000)
        let made = expectation(description: "made")
        DispatchQueue.global().async {
            for part in 0..<40 { try? pcm.add([Float](repeating: Float(part) / 40, count: 2_000)) }
            pcm.finish()
            made.fulfill()
        }
        var at = 0
        while !pcm.isDone || at < pcm.frames {
            let got = pcm.read(from: at, count: 700)
            // never anything that isn't written yet: each part has its own loudness
            for (i, v) in got.left.enumerated() { XCTAssertEqual(v, Float((at + i) / 1_000) / 40, accuracy: 1e-3) }
            at += got.left.count
        }
        wait(for: [made], timeout: 20)
        XCTAssertEqual(at, 40_000)
    }

    // MARK: the wave

    func testHowManyBarsFit() {
        XCTAssertEqual(SongWave.fits(310), 57)
        XCTAssertEqual(SongWave.fits(444), SongBars.count)
        XCTAssertEqual(SongWave.fits(258, bar: 3, gap: 2), 52)
        XCTAssertEqual(SongWave.fits(1), 1)
        XCTAssertEqual(SongWave.fits(0), 0)
        XCTAssertEqual(SongWave.fits(.nan), 0)
    }

    func testSpreading() {
        let bars = (0..<80).map { Float($0) / 80 }
        XCTAssertEqual(SongWave.spread(bars, of: 80, to: 80), bars)
        XCTAssertEqual(SongWave.spread(bars, of: 80, to: 8), (0..<8).map { bars[$0 * 10 + 9] })
        // a quarter is there
        let some = SongWave.spread(Array(bars[..<20]), of: 80, to: 40)
        XCTAssertEqual(some.filter { $0 != nil }.count, 10)
        XCTAssertNotNil(some[9]); XCTAssertNil(some[10])
        // stopped early: what there is is the whole of it
        XCTAssertFalse(SongWave.spread(Array(bars[..<20]), of: 20, to: 57).contains(nil))
        XCTAssertEqual(SongWave.spread([], of: 80, to: 5), [nil, nil, nil, nil, nil])
        XCTAssertEqual(SongWave.spread([], of: 0, to: 3), [nil, nil, nil])
        XCTAssertEqual(SongWave.spread(bars, of: 80, to: 0), [])
    }

    func testWhatIsPlayed() {
        XCTAssertEqual(SongWave.lit(0, of: 160, 58), 0)
        XCTAssertEqual(SongWave.lit(80, of: 160, 58), 29)
        XCTAssertEqual(SongWave.lit(160, of: 160, 58), 58)
        XCTAssertEqual(SongWave.lit(900, of: 160, 58), 58)
        XCTAssertEqual(SongWave.lit(3, of: 0, 58), 0)
        XCTAssertEqual(SongWave.lit(.nan, of: 10, 58), 0)
    }

    func testWhereAFingerIs() {
        XCTAssertEqual(SongWave.time(at: 50, of: 200, long: 160, made: 160), 40)
        XCTAssertEqual(SongWave.time(at: 150, of: 200, long: 160, made: 60), 60, "no further than it has come")
        XCTAssertEqual(SongWave.time(at: -20, of: 200, long: 160, made: 60), 0)
        XCTAssertEqual(SongWave.time(at: 500, of: 200, long: 160, made: 160), 160)
        XCTAssertEqual(SongWave.time(at: 5, of: 0, long: 160, made: 160), 0)
    }

    // MARK: words

    private func song(_ seconds: Double = 160) -> Song {
        Song(date: Date(timeIntervalSince1970: 0), title: "Night train home", style: "Slow indie folk", lyrics: "", seconds: seconds, bpm: "96", key: "A minor", seed: 1, bars: [])
    }

    func testLines() {
        XCTAssertEqual(song().line(at: 58.4), "0:58 / 2:40 · 96 BPM · A minor")
        XCTAssertEqual(song().line(at: 400), "2:40 / 2:40 · 96 BPM · A minor")
        XCTAssertEqual(Songs.status(.planning, 0.5, made: 0, of: 180), "Planning")
        XCTAssertEqual(Songs.status(.composing, 0.404, made: 0, of: 180), "Composing 40%")
        XCTAssertEqual(Songs.status(.sound, 0.3, made: 21.7, of: 180), "0:21 of 3:00 made")
        XCTAssertEqual(Songs.percent(.nan), "0%")
    }

    func testHowLongWhenNobodySaid() {
        XCTAssertEqual(Songs.usual(for: ""), 120)
        XCTAssertEqual(Songs.usual(for: "[intro]\n\n"), 120)
        XCTAssertEqual(Songs.usual(for: "[verse]\nOne\nTwo"), 60)
        XCTAssertEqual(Songs.usual(for: "[verse]\n" + Array(repeating: "A line", count: 24).joined(separator: "\n")), 130)
        XCTAssertEqual(Songs.usual(for: Array(repeating: "A line", count: 200).joined(separator: "\n")), 300)
    }

    func testFileNames() {
        XCTAssertEqual(Songs.fileName("Night train home"), "Night train home")
        XCTAssertEqual(Songs.fileName("AC/DC: live?"), "AC DC live")
        XCTAssertEqual(Songs.fileName("../../etc"), "etc")
        XCTAssertEqual(Songs.fileName(" . "), "Song")
        XCTAssertEqual(Songs.fileName(String(repeating: "a", count: 300)).count, 80)
    }

    func testTheChatFindsTheSong() {
        let s = song(), said = SongNote.said(s, asked: 160)
        XCTAssertEqual(SongNote.id(in: said), s.id)
        XCTAssertTrue(said.contains("“Night train home”, 2:40 · 96 BPM · A minor"))
        XCTAssertFalse(said.contains("stopped"))
        XCTAssertTrue(SongNote.said(song(42), asked: 180).contains("stopped after 0:42 of 3:00"))
        XCTAssertNil(SongNote.id(in: "A song is already being made. [\(s.id.uuidString)]"))
        XCTAssertNil(SongNote.id(in: "Song made: nothing"))
        // a title can't pass for the number
        var odd = s; odd.title = "[0]"
        XCTAssertEqual(SongNote.id(in: SongNote.said(odd, asked: 160)), s.id)
    }

    func testASongCanStandWithoutWords() {
        let call = ToolCall(id: "1", name: "make_song", argumentsJSON: "{}")
        XCTAssertNotNil(SongNote.id(in: ToolResult(callId: call.id, name: call.name, content: SongNote.said(song(), asked: 160)).content))
    }

    func testOldSongsStillLoad() throws {
        let was = #"[{"id":"5C1E0000-0000-4000-8000-000000000001","date":0,"title":"A","style":"b","lyrics":"","seconds":12,"seed":7,"bars":[1]}]"#
        let all = try JSONDecoder().decode([Song].self, from: Data(was.utf8))
        XCTAssertEqual(all.first?.id.uuidString, "5C1E0000-0000-4000-8000-000000000001")
        XCTAssertNil(all.first?.bpm)
    }

    // MARK: whose voice

    func testAskingForSomeonesVoice() {
        for yes in ["Slow ballad in the voice of Ada Lark", "pop, voice like Ada Lark", "a voice that sounds just like Ada", "sung by the singer Ada Lark", "rock sung by Ada Lark",
                    "Piano ballad, Ada Lark's voice", "Ada Lark’s singing voice over strings", "imitating Ada Lark", "a singer who sounds exactly like Ada", "Clone of Ada Lark", "vocals by Ada Lark"] {
            XCTAssertTrue(Songs.asksForSomeonesVoice(yes), yes)
        }
        for no in ["Warm indie folk, brushed drums, a low voice close to the microphone", "sung by a children's choir", "in the voice of a tired sailor", "Women's voices in close harmony",
                   "a voice like gravel", "Sounds like Sunday morning", "Japanese city pop with a woman singing", "Men’s choir, Icelandic, slow", "It imitates the sea", "vocals by a duet", "Lo-fi hip hop, no voice"] {
            XCTAssertFalse(Songs.asksForSomeonesVoice(no), no)
        }
    }

    // MARK: only the words

    func testWritingOnlyTheWords() {
        XCTAssertEqual(PromptBuilder.words(in: "Here you go:\n\n```\n**[verse]**\nLast train out\n\n\n\n[chorus]\nTake me home\n```\n---\nI kept it short."), "[verse]\nLast train out\n\n[chorus]\nTake me home")
        XCTAssertEqual(PromptBuilder.words(in: "Lyrics:\nLast train out\nTake me home"), "Last train out\nTake me home")
        XCTAssertEqual(PromptBuilder.words(in: "Last train out"), "Last train out")
        XCTAssertNil(PromptBuilder.words(in: "[instrumental]"))
        XCTAssertNil(PromptBuilder.words(in: " \n"))
        XCTAssertTrue(PromptBuilder.wording(seconds: 180).contains("3:00"))
        XCTAssertTrue(PromptBuilder.wordsAsked(style: "folk", have: "").hasSuffix("The song: folk"))
        XCTAssertTrue(PromptBuilder.wordsAsked(style: " ", have: "[verse]\nA line").contains("you choose"))
        XCTAssertTrue(PromptBuilder.wordsAsked(style: "folk", have: "[verse]\nA line").hasSuffix("[verse]\nA line"))
    }

    // MARK: around the app

    func testGettingThere() {
        let app = AppSpeech(settings: SettingsIndex.all, choices: [:], models: [], own: [])
        for s in ["Open songs", "open my songs", "go to the songs page", "show me my songs"] { XCTAssertEqual(app.read(s)?.steps, [.open(.songs)], s) }
        XCTAssertEqual(app.read("open pictures")?.steps, [.open(.create)])
        XCTAssertEqual(AppPlace.songs.name, "Songs")
    }

    func testAskingForASong() {
        for yes in ["make me a song about the last train home", "Can you create a short jingle for my bakery?", "generate a lullaby for my son"] { XCTAssertTrue(Errand.isAsked(yes), yes) }
        for no in ["make a song list for the wedding", "what is the song in the advert", "who wrote the song Yesterday", "I want the name of a song about trains"] { XCTAssertFalse(Errand.isAsked(no), no) }
        XCTAssertEqual(Inbox.question("Making a song…"), "Make a song?")
        XCTAssertTrue(Prompts.tools(["make_song"])?.contains("make_song") == true)
        XCTAssertTrue(Prompts.tools(["make_song"], short: true)?.contains("only when they ask") == true)
    }
}
