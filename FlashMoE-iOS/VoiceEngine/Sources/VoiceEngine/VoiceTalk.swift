/*
 * VoiceTalk.swift: says a text. The network makes ten codes a step, each a frame later than the one before
 * it, and the drawer turns the finished frames into sound while the next ones are made.
 */

import Foundation
import MLX
import MLXRandom

/// How a text is said.
public struct VoiceManner: Sendable, Equatable {
    /// Doses by control, such as "delivery.conversational": 2.
    public var controls: [String: Double]
    /// Words a second, from 0 (slow) to 29 (fast). Nil leaves it to the voice.
    public var pace: Int?
    public init(_ controls: [String: Double] = [:], pace: Int? = nil) {
        self.controls = controls
        self.pace = pace
    }
}

/// It had to stop halfway.
public struct VoicePaused: Error { public init() {} }

public final class VoiceTalk {
    public static let rate = VoiceDrawer.rate
    /// The files in its folder: the network, the drawer and the moods.
    public static let files = ["backbone-ptq.gguf", "zac-keep2.gguf", "steer.gguf"]
    /// The longest a piece can get: 90 seconds.
    static let longest = 1350

    let model: VoiceModel, drawer: VoiceDrawer, moods: VoiceMood
    /// Frames a second.
    private var frames: Double { Self.rate / Double(drawer.hop) }

    public init(_ folder: URL) throws {
        Memory.cacheLimit = min(Memory.cacheLimit, 64 << 20)   // the chat's model needs the room
        model = try VoiceModel(folder.appendingPathComponent(Self.files[0]))
        drawer = try VoiceDrawer(folder.appendingPathComponent(Self.files[1]))
        moods = try VoiceMood(folder.appendingPathComponent(Self.files[2]))
        guard drawer.books == model.books, drawer.codes == model.codes else { throw VoiceError("The voice's files don't belong together") }
    }

    public var controls: Set<String> { moods.names }

    /// After the last one is gone: gives back what MLX keeps for the next.
    public static func clean() { Memory.clearCache() }

    /// A voice's own numbers, from its `.npy` file.
    public static func voice(_ data: Data) throws -> [Float] {
        let bad = VoiceError("The voice's file is damaged")
        guard data.count > 10, data.prefix(6) == Data([0x93] + Array("NUMPY".utf8)) else { throw bad }
        let b = [UInt8](data), long = b[6] >= 2
        let size = long ? Int(b[8]) | Int(b[9]) << 8 | Int(b[10]) << 16 | Int(b[11]) << 24 : Int(b[8]) | Int(b[9]) << 8
        let start = (long ? 12 : 10) + size
        guard start <= b.count, String(decoding: b[(long ? 12 : 10)..<start], as: UTF8.self).contains("'<f4'"), (b.count - start) % 4 == 0 else { throw bad }
        return (0..<(b.count - start) / 4).map { i in
            let at = start + 4 * i
            return Float(bitPattern: UInt32(b[at]) | UInt32(b[at + 1]) << 8 | UInt32(b[at + 2]) << 16 | UInt32(b[at + 3]) << 24)
        }
    }

    /// The rows it starts from: a place for the voice and the three conditions, the words, and a moment of silence.
    func prompt(_ text: String) -> [Int32] {
        let pad = Int32(model.padCode), books = model.books
        var out: [Int32] = []
        for word in Array(repeating: model.textPad, count: 1 + model.conditions.count) + model.words.encode(text) {
            out += [Int32](repeating: pad, count: books) + [Int32(word)]
        }
        for row in 0..<Self.quiet { out += lead(row) + [Int32(model.textPad)] }
        return out
    }

    /// Rows of silence the text starts with.
    static let quiet = 3
    /// Row `row` of silence, each code a row later than the one before.
    private func lead(_ row: Int) -> [Int32] {
        (0..<model.books).map { $0 <= row ? Int32(model.silence[$0]) : Int32(model.padCode) }
    }

    /// Makes the sound of `text`, piece by piece. `heard` gets each piece and answers whether to go on.
    /// `mayRun` is asked before every step: a no ends it with `VoicePaused`.
    public func say(_ text: String, voice: [Float], manner: VoiceManner = VoiceManner(), seed: UInt64? = nil, mayRun: () -> Bool = { true },
                    heard: ([Float]) -> Bool) throws {
        // a line of its own, as the chat's model may be at work too, and nothing is left on it afterwards
        try Stream.withNewDefaultStream {
            defer { Stream.defaultStream.synchronize() }
            try make(text, voice, manner, seed, mayRun, heard)
        }
    }

    private func make(_ text: String, _ voice: [Float], _ manner: VoiceManner, _ seed: UInt64?, _ mayRun: () -> Bool, _ heard: ([Float]) -> Bool) throws {
        guard voice.count == model.speakerWidth else { throw VoiceError("This isn't a voice of this model") }
        let ids = prompt(text), width = model.books + 1
        guard ids.count / width + 32 < model.context else { throw VoiceError("That's too long to say at once") }
        let speaker = MLXArray(try moods.speaker(voice, manner.controls))
        let push = try moods.push(manner.controls, width: model.width)
        let steady = push.steady.mapValues { MLXArray($0) }, fading = push.fading.mapValues { MLXArray($0) }
        func mood(_ frame: Int) -> [Int: MLXArray] {
            guard !steady.isEmpty || !fading.isEmpty else { return [:] }
            let k = moods.share(frame, rate: frames)
            var out = steady
            for (s, v) in fading { out[s] = out[s].map { $0 + v * k } ?? v * k }
            return out
        }
        var steps = model.conditions   // each one past the last step: not said
        if let pace = manner.pace, let last = steps.indices.last { steps[last] = min(max(pace, 0), steps[last] - 1) }

        var key = MLXRandom.key(seed ?? UInt64.random(in: 0...UInt64.max))
        let memory = VoiceMemory(), sound = VoiceSound(drawer)
        var rows = Rows(model, quiet: (0..<Self.quiet).map(lead))
        var logits = model(MLXArray(ids, [ids.count / width, width]), memory, speaker: speaker, steps: steps)
        asyncEval([logits] + memory.arrays)
        var skip = Self.quiet * drawer.hop, sent = 0

        func give(_ made: [Float]) -> Bool {
            let drop = min(skip, made.count)
            skip -= drop
            return drop == made.count || heard(drop == 0 ? made : Array(made[drop...]))
        }

        for step in 0..<Self.longest {
            guard mayRun() else { throw VoicePaused() }
            let (now, next) = MLXRandom.split(key: key)
            key = next
            let noise = -log(MLXRandom.uniform(low: Float(1e-10), high: Float(1), [model.books, model.soundWords], key: now))
            let row = pick(logits, noise: noise, step: step, before: rows.made)
            asyncEval(row)
            // the next step starts while this one's numbers are read
            logits = model(concatenated([row, MLXArray([Int32(model.textPad)])])[.newAxis], memory, mood: mood(step + 1))
            asyncEval([logits] + memory.arrays)
            rows.add(row.asArray(Int32.self))
            let (codes, over) = rows.next(sent)
            if !codes.isEmpty {
                sent += codes.count / model.books
                if !give(sound.add(codes)) { return }
            }
            if over { break }
        }
        let rest = rows.rest(sent)
        if !rest.isEmpty, !give(sound.add(rest)) { return }
        _ = give(sound.finish())
    }

    /// The next code of each book. The defaults are the makers'.
    func pick(_ logits: MLXArray, noise: MLXArray, step: Int, before: [[Int32]]) -> MLXArray {
        let n = model.books, wide = model.soundWords, none = MLXArray(-Float.infinity)
        let names = MLXArray(0..<wide)
        var x = MLX.where((names .>= model.codes) .&& (names .!= model.endCode), none, logits)
        // said a moment ago: less likely again, in the first six books
        if !before.isEmpty {
            var again = [Bool](repeating: false, count: n * wide)
            for row in before.suffix(96) { for b in 0..<min(6, n) where row[b] >= 0 && row[b] < Int32(model.codes) { again[b * wide + Int(row[b])] = true } }
            x = MLX.where(MLXArray(again, [n, wide]), MLX.where(x .> 0, x / Float(2.4), x * Float(2.4)), x)
        }
        x = x / Float(0.75)
        let floor = top(x, k: 80, axis: -1).min(axis: -1, keepDims: true)
        x = MLX.where(x .< floor, none, x)
        let p = softmax(x, axis: -1)
        let order = argSort(-p, axis: -1)
        var ranked = takeAlong(p, order, axis: -1)
        ranked = MLX.where(cumsum(ranked, axis: -1) - ranked .> Float(0.69), MLXArray(Float(0)), ranked)
        let kept = putAlong(MLXArray.zeros(like: p), order, values: ranked, axis: -1)
        return argMax(kept / noise, axis: -1).asType(.int32)
    }

    /// The rows made so far, and which frames are whole.
    struct Rows {
        private let books: Int, pad: Int32, end: Int32, quiet: Int
        private var all: [[Int32]]
        private(set) var made: [[Int32]] = []
        private var last: Int?

        init(_ m: VoiceModel, quiet: [[Int32]]) {
            books = m.books
            pad = Int32(m.padCode)
            end = Int32(m.endCode)
            self.quiet = quiet.count
            all = quiet
        }

        mutating func add(_ row: [Int32]) {
            all.append(row)
            made.append(row)
            if let b = row.lastIndex(of: end) { last = min(last ?? .max, max(0, all.count - 1 - b)) }
        }

        /// Frames that are whole: code `b` of frame `f` is in row `f + b`.
        private var whole: Int { max(0, min(all.count - (books - 1), last ?? .max)) }

        private func frames(_ a: Int, _ b: Int) -> [Int32] {
            guard b > a else { return [] }
            return (a..<b).flatMap { f in (0..<books).map { all[f + $0][$0] } }
        }

        /// The silence first, then 1, 2, 4, 8 and from there 15 frames at a time.
        func next(_ sent: Int) -> (codes: [Int32], over: Bool) {
            let over = last.map { whole >= $0 } ?? false
            guard whole > quiet else { return ([], over) }
            guard whole - max(sent, quiet) >= min(15, 1 + max(0, sent - quiet)) else { return ([], over) }
            return (frames(sent, whole), over)
        }

        func rest(_ sent: Int) -> [Int32] { frames(sent, whole) }
    }
}
