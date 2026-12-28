/*
 * ToneListener.swift — what a page and the teacher ask: did they say the tones of this word right, what was off,
 * and the curves to draw, the learner's and the one it should have, on one scale. Only for languages with tones.
 *
 *     let ear = ToneListener(study.pack)                    // nil: this language has no tones
 *     let word = ToneWord("nǐ hǎo", of: "你好", study.pack)
 *     let heard = ear.hear(ToneTrack.of(samples, rate: 16000), word, voice: kept)
 *     heard.syllables[0].verdict, .sounds, .advice, .curve, .shape; keep heard.voice for the next word
 */

import Foundation

/// One dot of a curve. `x` goes from 0 to 1 along the word, a syllable the same share each; `y` from 0, low, to 1, high.
public struct ToneDot: Hashable, Sendable {
    public var x: Double, y: Double
    /// When it was said, in seconds; nil for the shape it should have.
    public var at: Double?
    public init(x: Double, y: Double, at: Double? = nil) { self.x = x; self.y = y; self.at = at }
}

/// What a tone did that it shouldn't.
public enum ToneAdvice: String, Codable, Hashable, Sendable, CaseIterable {
    case startsLow, startsHigh, endsHigh, fallsLittle, risesLittle, shouldFall, shouldRise, drops, rises, tooLow, tooHigh, notLow, tooLong

    /// Short enough to stand under a curve or to be said.
    public var words: String {
        switch self {
        case .startsLow: "Starts too low."
        case .startsHigh: "Starts too high."
        case .endsHigh: "Rises too much at the end."
        case .fallsLittle: "Doesn't fall far enough."
        case .risesLittle: "Doesn't rise enough."
        case .shouldFall: "Should fall."
        case .shouldRise: "Should rise."
        case .drops: "Drops. Should stay level."
        case .rises: "Rises. Should stay level."
        case .tooLow: "Too low."
        case .tooHigh: "Too high."
        case .notLow: "Doesn't go low enough."
        case .tooLong: "Too long."
        }
    }
}

public struct ToneHeard: Hashable, Sendable {
    /// Why there's nothing to say about it.
    public enum Trouble: String, Hashable, Sendable {
        /// No voice at all; too much noise around it; less said than there is to say.
        case nothing, noisy, short
    }

    public struct Syllable: Hashable, Sendable {
        /// The one it should be.
        public var want: ToneWord.Syllable
        public var verdict: ToneVerdict
        /// The tone it sounds like. Nil: not sure.
        public var sounds: Int?
        /// How sure that is, 0 to 1.
        public var sure: Double
        /// What was off, the most important first; empty when it's right or nobody can tell.
        public var advice: [ToneAdvice]
        /// Where it is in the recording. Nil: it wasn't found.
        public var span: ToneSpan?
        /// The learner's curve, and the one it should have.
        public var curve: [ToneDot], shape: [ToneDot]
    }
    public var syllables: [Syllable]
    public var trouble: Trouble?
    /// What's known about the voice now. Keep it, for the next word.
    public var voice: ToneVoice

    /// The whole word: right when all of it is, wrong when one of it is.
    public var verdict: ToneVerdict {
        if syllables.contains(where: { $0.verdict == .wrong }) { return .wrong }
        return !syllables.isEmpty && syllables.allSatisfy({ $0.verdict == .right }) ? .right : .unsure
    }

    /// One or two plain sentences: "Hǎo sounds like the second tone. Doesn't go low enough."
    public func line(_ pack: LanguagePack) -> String {
        guard trouble == nil else { return trouble == .noisy ? "Too noisy to tell." : trouble == .short ? "That was too short to tell." : "Didn't hear anything." }
        guard let s = syllables.first(where: { $0.verdict == .wrong }) else { return verdict == .right ? "Right." : "Not sure about that one." }
        let mark = pack.tones.first { $0.number == s.want.said }?.mark ?? "", name = ToneWord.mark(s.want.letters, mark)
        var out: [String] = []
        if let n = s.sounds, let t = pack.tones.first(where: { $0.number == n }) { out.append("\(name.prefix(1).uppercased() + name.dropFirst()) sounds like the \(t.name).") }
        if let a = s.advice.first { out.append(a.words) }
        return out.joined(separator: " ")
    }

    /// For the framework. Nil: it couldn't be told, so nothing is learned from it.
    public func result(_ activity: String, _ item: LanguageItem, seconds: Double? = nil, at: Date = Date()) -> LanguageResult? {
        guard trouble == nil, verdict != .unsure else { return nil }
        let wrong = syllables.filter { $0.verdict == .wrong }.count, how: LanguageResult.How = wrong == 0 ? .right : wrong < syllables.count && syllables.count > 2 ? .almost : .wrong
        return LanguageResult(activity, item, .tone, how, said: syllables.map { $0.sounds.map(String.init) ?? "?" }.joined(separator: " "), want: syllables.map { String($0.want.said) }.joined(separator: " "), seconds: seconds, at: at)
    }
}

public struct ToneListener: Sendable {
    public let pack: LanguagePack
    let shapes: ToneShapes
    /// The shapes come from real recordings, not only from how the tones are described.
    public let isMeasured: Bool
    /// Semitones from the lowest to the highest a curve is drawn.
    static let tall = 16.0

    /// Nil: a language without tones.
    public init?(_ pack: LanguagePack) {
        guard !pack.tones.isEmpty else { return nil }
        self.pack = pack
        isMeasured = pack.short == "zh" && Set(pack.tones.map(\.number)) == Set(ToneShapes.mandarin.shapes.map(\.number))
        shapes = isMeasured ? .mandarin : ToneShapes(drawn: pack.tones.map { ($0.number, $0.course) }, as: .mandarin)
    }

    /// The curves a word should have, for before anybody says it.
    public func shape(_ word: ToneWord) -> [[ToneDot]] { ideal(word).enumerated().map { Self.smooth($1, $0, word.syllables.count) } }

    /// What's been said so far, to draw while someone speaks: from left to right in seconds.
    public func live(_ track: ToneTrack, voice: ToneVoice = .init()) -> [ToneDot] {
        let v = track.moments.compactMap(\.high).sorted()
        guard !v.isEmpty else { return [] }
        let middle = voice.isKnown ? ToneTrack.semitones(voice.middle) : v[v.count / 2], range = Self.range(voice.range)
        return track.moments.enumerated().compactMap { i, m in
            m.high.map { let t = Double(i) * ToneTrack.step; return ToneDot(x: track.seconds > 0 ? t / track.seconds : 0, y: Self.height(($0 - middle) / range), at: t) }
        }
    }

    /// Compares what was said with the word. `times`: where a recogniser heard each syllable, when there is one.
    /// The voice that plays the word goes through this too, with a `ToneVoice` of its own: its curves are on the same scale.
    public func hear(_ track: ToneTrack, _ word: ToneWord, voice: ToneVoice = .init(), times: [ToneSpan] = []) -> ToneHeard {
        let n = word.syllables.count, ideal = ideal(word)
        func none(_ t: ToneHeard.Trouble?) -> ToneHeard {
            ToneHeard(syllables: word.syllables.enumerated().map { i, s in .init(want: s, verdict: .unsure, sounds: nil, sure: 0, advice: [], span: nil, curve: [], shape: Self.smooth(ideal[i], i, n)) }, trouble: t, voice: voice)
        }
        guard track.voiced >= 0.05 else { return none(.nothing) }
        guard track.above >= 8 else { return none(.noisy) }
        // somebody forgot to stop: no word is that long, and looking for one would take seconds
        guard ToneCut.voice(track, of: n).map({ $0.count <= 1200 }) ?? true else { return none(nil) }
        let gaps = word.syllables.map(\.isGapped), light = word.syllables.map { s in shapes.shapes.first { $0.number == s.said }?.isLight ?? false }
        guard let parts = ToneCut.cut(track, zip(gaps, light).map { ToneCut.Known(isGapped: $0, isLight: $1) }, times: times) else { return none(.short) }
        let courses = ToneCut.courses(track, parts), known = gaps.map { $0 ?? true }
        let want = word.syllables.map { s in shapes.shapes.firstIndex { $0.number == s.said } }
        guard let h = shapes.hear(courses, gaps: known, expect: want, voice: voice) else { return none(.short) }
        var new = voice
        let range = Self.range(voice.isKnown ? voice.range : h.range)
        let out = word.syllables.enumerated().map { i, s -> ToneHeard.Syllable in
            var o = ToneHeard.Syllable(want: s, verdict: .unsure, sounds: nil, sure: 0, advice: [], span: nil, curve: [], shape: Self.smooth(ideal[i], i, n))
            guard let c = courses[i], let p = h.likely[i], let best = p.indices.max(by: { p[$0] < p[$1] }) else { return o }
            o.span = c.span
            o.curve = curve(track, c.span, i, n, h.middle, range)
            o.verdict = .of(p, want: s.right.compactMap { t in shapes.shapes.firstIndex { $0.number == t } }, clear: track.above, heard: c.heard)
            o.sure = p[best]
            let kind = Kind(pack.tones.first { $0.number == s.said }?.course ?? [])
            if o.verdict != .right, kind == .dipping {
                switch Self.low(c.points, voice: voice, middle: h.middle, isAlone: n == 1) {
                case true?: o.verdict = .right; o.sure = min(1, p[best] + (want[i].map { p[$0] } ?? 0))
                case nil: o.verdict = .unsure
                case false?: break
                }
            }
            if o.verdict == .right { o.sounds = s.right.contains(shapes.shapes[best].number) ? shapes.shapes[best].number : s.said }
            if o.verdict == .wrong {
                o.sounds = shapes.shapes[best].number
                o.advice = Self.advice(c.points.map { ($0 - h.middle) / range }, ideal[i], long: c.long, as: kind)
            }
            return o
        }
        // a voice is learned from words that were understood
        if out.contains(where: { $0.verdict != .unsure }) { new.learn(h.middle, h.range) }
        return ToneHeard(syllables: out, trouble: nil, voice: new)
    }

    /// A third tone that goes low and stays there is a good one: that's how it's said before other syllables, and mostly
    /// at the end too. What was measured alone is one voice that always comes back up. Nil: nobody can tell, for a single
    /// level syllable is high or low only for somebody who knows the voice.
    static func low(_ p: [Double], voice: ToneVoice, middle: Double, isAlone: Bool) -> Bool? {
        let n = Double(p.count), mean = p.reduce(0, +) / n, own = ToneTrack.semitones(voice.middle), isMine = voice.words >= 3 && abs(mean - own) < 10
        guard isMine || !isAlone else { return (p.max() ?? 0) - (p.min() ?? 0) < 6 ? nil : false }
        let m = isMine ? own : middle, end = p.dropFirst(2)
        return p[0] - m < 1 && (end.max() ?? 0) - m < -1.5 && end.reduce(0, +) / Double(end.count) - m < -2.5
    }

    // MARK: how it should be

    /// The six points each syllable should have, from the middle of the voice, with the others beside it.
    func ideal(_ word: ToneWord) -> [[Double]] {
        let n = word.syllables.count, gaps = word.syllables.map { $0.isGapped ?? true }
        var c = [ToneCourse?](repeating: ToneCourse(points: [Double](repeating: 0, count: ToneCourse.count), span: ToneSpan(0, 0), long: 0, loud: 0, creak: 0, heard: 0), count: n)
        for _ in 0..<4 {
            c = (0..<n).map { i in
                guard let s = shapes.shapes.first(where: { $0.number == word.syllables[i].said }) else { return c[i] }
                var o = c[i]
                o?.points = Array(ToneShapes.usual(s, ToneShapes.beside(c, gaps, i, 0)).prefix(ToneCourse.count))
                return o
            }
        }
        return c.map { $0?.points ?? [] }
    }

    /// What a tone does, as its language describes it. Beside other syllables a rising tone may hardly rise, and still
    /// nobody should hear that it stays level.
    enum Kind {
        case light, level, falling, rising, dipping
        init(_ c: [Double]) {
            guard let a = c.first, let z = c.last, let low = c.min() else { self = .light; return }
            self = a > low && z > low ? .dipping : z <= a - 2 ? .falling : z >= a + 1 ? .rising : .level
        }
    }

    /// What's off about a syllable, by how it differs from the shape it should have. In semitones, from the middle.
    static func advice(_ said: [Double], _ want: [Double], long: Double, as kind: Kind) -> [ToneAdvice] {
        guard said.count == want.count, said.count > 2, let low = want.min() else { return [] }
        let n = said.count, off = zip(said, want).map { $0 - $1 }, start = (off[0] + off[1]) / 2, all = off.reduce(0, +) / Double(n)
        let move = said[n - 1] - said[0], should = want[n - 1] - want[0], deep = want.firstIndex(of: low)!, lowest = said[1...].min()!
        var out: [ToneAdvice] = []
        switch kind {
        case .light:
            if long > 0.1 { out.append(.tooLong) }
            if all > 2.5 { out.append(.tooHigh) } else if all < -2.5 { out.append(.tooLow) }
        case .dipping:
            // one that goes down and stays there, or comes back
            if start > 4 { out.append(.startsHigh) }
            if lowest > low + 1.5 { out.append(.notLow) }
            if start > 2.5, start <= 4 { out.append(.startsHigh) }
            if deep >= n - 2, said[n - 1] - lowest > 3 { out.append(.endsHigh) }
            if deep < n - 2, should > -1, said[n - 1] - lowest < (want[n - 1] - low) * 0.4 { out.append(.risesLittle) }
        case .falling:
            if move > 1 { out.append(.shouldFall) } else if move > min(should, -2) * 0.6 { out.append(.fallsLittle) }
            if start < -2 { out.append(.startsLow) }
        case .rising:
            let rise = said[n - 1] - said[..<(n - 1)].min()!
            if move < -1.5, rise < 1 { out.append(.shouldRise) } else if rise < max(1, want[n - 1] - low) * 0.6 { out.append(.risesLittle) }
            if start > 2 { out.append(.startsHigh) }
        case .level:
            if move < -2.5 { out.append(.drops) } else if move > 2.5 { out.append(.rises) }
            if all < -2 { out.append(.tooLow) } else if all > 3 { out.append(.tooHigh) }
        }
        if out.isEmpty { if all < -2.5 { out.append(.tooLow) } else if all > 2.5 { out.append(.tooHigh) } }
        return out
    }

    // MARK: curves

    private static func range(_ r: Double) -> Double { max(0.75, min(1.6, r)) }
    static func height(_ semitones: Double) -> Double { max(0, min(1, 0.5 + semitones / tall)) }

    private func curve(_ t: ToneTrack, _ s: ToneSpan, _ i: Int, _ n: Int, _ middle: Double, _ range: Double) -> [ToneDot] {
        let a = Int((s.start / ToneTrack.step).rounded()), b = min(t.moments.count, Int((s.end / ToneTrack.step).rounded()))
        guard b > a else { return [] }
        var last: Double?
        return (a..<b).compactMap { k in
            // a creak at half the pitch isn't drawn, the line goes over it
            guard let h = t.moments[k].high, last.map({ abs(h - $0) <= 7 }) ?? true else { return nil }
            last = h
            return ToneDot(x: (Double(i) + Double(k - a) / Double(max(1, b - a - 1))) / Double(n), y: Self.height((h - middle) / range), at: Double(k) * ToneTrack.step)
        }
    }

    /// Six points as a soft line through them.
    private static func smooth(_ p: [Double], _ i: Int, _ n: Int) -> [ToneDot] {
        guard p.count > 1 else { return [] }
        return (0...20).map { k in
            let u = Double(k) / 20, x = u * Double(p.count - 1), j = min(p.count - 2, Int(x)), f = x - Double(j)
            let a = p[max(0, j - 1)], b = p[j], c = p[j + 1], d = p[min(p.count - 1, j + 2)]
            let y = b + 0.5 * f * (c - a + f * (2 * a - 5 * b + 4 * c - d + f * (3 * (b - c) + d - a)))
            return ToneDot(x: (Double(i) + u) / Double(n), y: height(y))
        }
    }
}
