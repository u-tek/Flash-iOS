/*
 * Drill.swift — the exercises that came later, in one value: tones by ear, characters taken apart, sentences by
 * hand, falling words. Each needs a file or two of the language's data; what's missing takes only its own exercises with
 * it. Everything a learner is told here comes from those files and is held against them: where code can't be sure
 * that there's one right answer, the exercise isn't made.
 *
 *     let drills = Drills(pack, words, parts: parts, strokes: strokes, sentences: sentences)      // once, it takes a moment
 *     LanguageStudy(pack, words: words, …, activities: LanguageActivity.all + drills.activities)
 */

import Foundation

public struct Drills: Sendable {
    public let sounds: DrillSounds
    public let pieces: DrillPieces?
    public let sentences: DrillSentences?

    public init(_ pack: LanguagePack, _ words: any LanguageLexicon, parts: WordsParts? = nil, strokes: StrokeBook? = nil, sentences: ReadingSentences? = nil) {
        sounds = DrillSounds(pack, words)
        pieces = pack.short == "zh" ? parts.map { DrillPieces($0, strokes, words) } : nil
        self.sentences = pack.short == "zh" ? sentences.map { DrillSentences($0) } : nil
    }

    /// Those that can be made with what's there. `rain` and `mine` need no file.
    public var activities: [LanguageActivity] {
        (sounds.isEmpty ? [] : [.ear(sounds)]) + (pieces.map { [.missingPiece($0), .aboutWhat($0), .soundAndMeaning($0)] } ?? []) + (sentences.map { [.putIn($0), .oneTooMany($0), .build($0)] } ?? []) + [.rain, .mine]
    }
}

/// Chance that comes out the same for the same seed.
struct DrillDice: Sendable {
    private var s: UInt64
    init(_ seed: UInt64) { s = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed; for _ in 0..<3 { s = LanguageTasks.next(s) } }
    init(_ text: String) { self.init(LanguageTasks.number(text)) }
    /// 0 up to `n`, without it.
    mutating func roll(_ n: Int) -> Int { s = LanguageTasks.next(s); return n < 2 ? 0 : Int((s >> 11) % UInt64(n)) }
    mutating func mix<T>(_ a: [T]) -> [T] {
        var a = a
        for i in a.indices.reversed() where i > 0 { a.swapAt(i, roll(i + 1)) }
        return a
    }
    /// The right one among the wrong ones, somewhere.
    mutating func place<T>(_ right: T, among others: [T]) -> (all: [T], at: Int) {
        let i = roll(others.count + 1)
        var a = others; a.insert(right, at: i)
        return (a, i)
    }
}
