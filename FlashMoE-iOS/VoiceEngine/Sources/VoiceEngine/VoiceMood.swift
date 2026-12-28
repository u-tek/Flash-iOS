/*
 * VoiceMood.swift: how something is said. Each control is a direction the makers measured: some change who
 * talks (pitch, age, room), the others how they talk (chatty, hesitant, lively, happy, calm).
 */

import Foundation
import MLX

final class VoiceMood {
    private struct Direction { let raw: Bool, source: Int, name: String }

    private let file: VoiceFile
    private var directions: [String: Direction] = [:]
    /// A mood is full for the first seconds, then lets go to this share: the voice copies what it already said.
    let full: Double, fade: Double, hold: Double
    private let steady: Set<String>

    var names: Set<String> { Set(directions.keys) }

    init(_ url: URL) throws {
        file = try VoiceFile(url)
        let p = "zonos3_steer."
        guard let sets = file.values[p + "set.names"]?.texts, let spaces = file.values[p + "set.spaces"]?.texts,
              let ids = file.values[p + "direction.ids"]?.texts, sets.count == spaces.count else {
            throw VoiceError("\(file.name) has no moods")
        }
        let sources = try file.ints(p + "set.sources")
        for (i, id) in ids.enumerated() {
            guard let set = sets.firstIndex(of: String(id.prefix { $0 != "." })), set < sources.count else { continue }
            directions[id] = Direction(raw: spaces[set] == "raw", source: sources[set], name: "steer.dir.\(i)")
        }
        let r = file.values[p + "steer_release"]?.text.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
        full = r["onset_seconds"] as? Double ?? 4
        fade = r["ramp_seconds"] as? Double ?? 1
        hold = r["hold"] as? Double ?? 1
        steady = Set(r["exempt"] as? [String] ?? [])
    }

    /// The voice with the controls that change who talks. It keeps its strength.
    func speaker(_ voice: [Float], _ controls: [String: Double]) throws -> [Float] {
        var moved = voice, any = false
        for (id, v) in controls.sorted(by: { $0.key < $1.key }) where v != 0 {
            guard let d = directions[id] else { throw VoiceError("No control called \(id)") }
            guard d.raw else { continue }
            let step = try file.floats(d.name)
            guard step.count == voice.count else { throw VoiceError("\(id) doesn't fit this voice") }
            for i in moved.indices { moved[i] += Float(v) * step[i] }
            any = true
        }
        guard any else { return voice }
        func size(_ x: [Float]) -> Float { x.reduce(0) { $0 + $1 * $1 }.squareRoot() }
        let k = size(voice) / max(size(moved), 1e-8)
        return moved.map { $0 * k }
    }

    /// What the other controls add to which source: all the time, and only until the mood lets go.
    func push(_ controls: [String: Double], width: Int) throws -> (steady: [Int: [Float]], fading: [Int: [Float]]) {
        var a: [Int: [Float]] = [:], b: [Int: [Float]] = [:]
        for (id, v) in controls.sorted(by: { $0.key < $1.key }) where v != 0 {
            guard let d = directions[id] else { throw VoiceError("No control called \(id)") }
            guard !d.raw else { continue }
            let step = try file.floats(d.name)
            guard step.count == width else { throw VoiceError("\(id) doesn't fit this voice") }
            func add(_ to: inout [Int: [Float]]) {
                var x = to[d.source] ?? [Float](repeating: 0, count: width)
                for i in x.indices { x[i] += Float(v) * step[i] }
                to[d.source] = x
            }
            if steady.contains(id) || hold == 1 { add(&a) } else { add(&b) }
        }
        return (a, b)
    }

    /// How much of the fading part is left at a frame.
    func share(_ frame: Int, rate: Double) -> Float {
        let on = Int((full * rate).rounded()), over = Int((fade * rate).rounded())
        if frame < on { return 1 }
        if frame >= on + over { return Float(hold) }
        return Float(1 + (hold - 1) * Double(frame - on) / Double(over))
    }
}
