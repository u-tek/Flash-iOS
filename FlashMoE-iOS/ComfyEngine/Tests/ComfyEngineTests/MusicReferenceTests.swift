// Checks the phone's music engine against mlx-audio's own code for ACE Music V1 Flash:
// tools/comfy/reference_music.py builds a tiny random model with the real layout and runs it.
// CI points COMFYENGINE_MUSIC_REF at its folder; without it the tests skip.
import Foundation
import MLX
import XCTest
@testable import ComfyEngine

final class MusicReferenceTests: XCTestCase {
    var dir: URL!
    var refs: [String: MLXArray] = [:]
    var meta: [String: Any] = [:]

    override func setUpWithError() throws {
        guard let d = ProcessInfo.processInfo.environment["COMFYENGINE_MUSIC_REF"].map({ URL(fileURLWithPath: $0) }) else { throw XCTSkip("COMFYENGINE_MUSIC_REF not set") }
        dir = d
        refs = try loadArrays(url: d.appendingPathComponent("ref.safetensors"))
        meta = try JSONSerialization.jsonObject(with: Data(contentsOf: d.appendingPathComponent("ref.json"))) as! [String: Any]
    }

    @discardableResult
    func assertClose(_ a: MLXArray, _ b: MLXArray, _ name: String, rtol: Float = 1e-3, file: StaticString = #filePath, line: UInt = #line) -> Float {
        XCTAssertEqual(a.shape, b.shape, "\(name): shape", file: file, line: line)
        guard a.shape == b.shape else { return .infinity }
        let diff = (a.asType(.float32) - b.asType(.float32)).abs().max().item(Float.self), scale = max(b.asType(.float32).abs().max().item(Float.self), 1e-6)
        print(String(format: "CHECK %@: max|diff| %.3g, max|ref| %.3g, rel %.3g %@", name, diff, scale, diff / scale, diff / scale <= rtol ? "OK" : "FAIL"))
        XCTAssertLessThanOrEqual(diff / scale, rtol, name, file: file, line: line)
        return diff / scale
    }

    func testPrompts() throws {
        let chat = meta["chat"] as! [String: String]
        XCTAssertEqual(MusicText.chat(style: chat["style"]!, lyrics: chat["lyrics"]!), chat["text"]!)
        let p = meta["plan"] as! [String: Any]
        var plan = try XCTUnwrap(MusicText.Plan(p["text"] as! String))
        plan.set(seconds: 45)
        XCTAssertEqual(plan.text, p["after"] as! String)
        for (k, v) in p["fields"] as! [String: String] where k != "duration" { XCTAssertEqual(plan.value(k), v, k) }
    }

    func testDice() {
        let scores = refs["dice_scores"]!.asArray(Float.self), expected = refs["dice_probs"]!.asArray(Float.self)
        var got = [Float](repeating: 0, count: scores.count)
        for c in TokenDice(seed: 0, temperature: 1, topK: 100, topP: 0.95, penalty: 1.2, window: 50).choices(scores, played: meta["dice_played"] as! [Int]) { got[c.index] = Float(c.p) }
        XCTAssertLessThan(zip(got, expected).map { abs($0 - $1) }.max()!, 1e-5)
    }

    /// The loop's first state is drawn from a seed: the phone has to draw the numbers it was trained with.
    func testTheLoopStartsWhereItWasTrained() {
        let t = MusicLanguage.start(width: 2048).asType(.float32)
        assertClose(concatenated([t[0..<3, 0..<8], t[20000..<20003, 100..<108]], axis: 0), refs["loop_start"]!, "loop start", rtol: 1e-6)
    }

    func testLanguageModel() throws {
        let model = try MusicLanguage(folder: dir.appendingPathComponent("lm"), dtype: .float32), ids = meta["lm_ids"] as! [Int]
        model.forget()
        let all = model.head(nil)(model.read(ids))[0]
        assertClose(all, refs["lm_logits"]!, "language model, all at once")
        model.forget()
        var parts = [model.head(nil)(model.read(Array(ids[..<9])))]
        for t in ids[9...] { parts.append(model.head(nil)(model.read([t]))) }
        assertClose(concatenated(parts, axis: 1)[0], refs["lm_logits_cached"]!, "language model, token by token")
        let few = (meta["lm_allow"] as! [Int]).sorted()
        model.forget()
        assertClose(model.head(few)(model.read(ids))[0], refs["lm_logits"]![0..., MLXArray(few.map(Int32.init))], "language model, some tokens only")
    }

    private func condition() -> MusicText.Condition {
        let c = meta["condition"] as! [String: Any]
        return .init(caption: c["caption"] as! String, lyrics: c["lyrics"] as! String, seconds: c["duration_seconds"] as! Double, bpm: "\(c["bpm"]!)",
                     meter: c["timesignature"] as? String, key: c["keyscale"] as? String, language: c["vocal_language"] as! String)
    }

    func testReaders() async throws {
        let c = condition(), dit = dir.appendingPathComponent("dit")
        XCTAssertEqual(c.captionText, meta["caption_text"] as! String); XCTAssertEqual(c.lyricText, meta["lyric_text"] as! String)
        let tokenizer = try await QwenTokenizer(folder: dit.appendingPathComponent("tokenizer"))
        XCTAssertEqual(tokenizer.encode(c.captionText), meta["caption_ids"] as! [Int]); XCTAssertEqual(tokenizer.encode(c.lyricText), meta["lyric_ids"] as! [Int])
        let text = try musicConfig(dit.appendingPathComponent("config.json"))["text_tower"] as! [String: Any], file = MusicFiles.part("caption", in: dit)
        assertClose(try MusicReader(file: file, prefix: "prompt_encoder.", config: text, dtype: .float32)(meta["caption_ids"] as! [Int]), refs["prompt_states"]!, "caption reader")
        assertClose(try MusicReader(file: file, prefix: "lyrics_encoder.", config: text, dtype: .float32)(meta["lyric_ids"] as! [Int]), refs["lyric_states"]!, "words reader")
    }

    /// Two windows, joined: the sound model with its reference frames, the decoder and the seam.
    func testSong() throws {
        let dit = dir.appendingPathComponent("dit"), tower = try musicConfig(dit.appendingPathComponent("config.json"))["tower"] as! [String: Any]
        let sound = try MusicSound(file: MusicFiles.part("sound", in: dit), config: tower, dtype: .float32)
        let decoder = try MusicDecoder(folder: dir.appendingPathComponent("decoder"), dtype: .float32), codes = meta["codes"] as! [Int]
        var timeline = MusicTimeline(), all: [Float] = [], n = 0
        while let w = timeline.next(available: codes.count, closed: true) {
            let latent = try sound.frames(of: w, codes: codes, caption: refs["prompt_states"]!, words: refs["lyric_states"]!, reference: timeline.reference(w),
                                          seed: 0, steps: meta["steps"] as! Int, noise: refs["noise_\(n)"]![0..<w.frames]) {}
            assertClose(MLXArray(latent, [w.frames, 128]), refs["latent_\(n)"]!, "sound model, window \(n + 1)")
            all += timeline.accept(w, latent: latent, sound: try decoder.sound(refs["latent_\(n)"]!.asArray(Float.self)))
            n += 1
        }
        all += timeline.finish()
        XCTAssertEqual(n, meta["windows"] as! Int)
        assertClose(MLXArray(all, [all.count / 2, 2]), refs["song"]!, "song")
        assertClose(MLXRandom.normal([768, 128], key: MLXRandom.key(11)), refs["noise_0"]!, "noise from a seed")
    }

    func testPacking() throws {
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("music-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: dir, to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }
        XCTAssertFalse(MusicFiles.isPacked(copy))
        try MusicFiles.pack(copy) { _ in }
        XCTAssertTrue(MusicFiles.isPacked(copy))
        let dit = copy.appendingPathComponent("dit"), config = try musicConfig(dit.appendingPathComponent("config.json"))
        let got = try MusicReader(file: MusicFiles.part("words", in: dit), prefix: "lyrics_encoder.", config: config["text_tower"] as! [String: Any], dtype: .float32)(meta["lyric_ids"] as! [Int])
        assertClose(got, refs["lyric_states"]!, "words reader at 8 bits", rtol: 0.08)
        _ = try MusicSound(file: MusicFiles.part("sound", in: dit), config: config["tower"] as! [String: Any], dtype: .bfloat16)
    }
}
