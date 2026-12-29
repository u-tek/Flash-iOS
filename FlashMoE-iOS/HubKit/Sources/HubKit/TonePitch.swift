/*
 * TonePitch.swift — how high somebody speaks, a hundred times a second, from a phone's microphone. The way is
 * YIN (de Cheveigné and Kawahara, 2002): the sound is laid over itself, moved a little further each time, until
 * it fits. Each moment keeps the few fits that are possible, and the best path through all of them is taken, as
 * Praat does (Boersma, 1993), which is what keeps it from jumping an octave. It runs while someone speaks.
 */

import Foundation

/// The pitch of a recording, moment by moment.
public struct ToneTrack: Hashable, Sendable {
    /// Seconds from one moment to the next.
    public static let step = 0.01

    public struct Moment: Hashable, Sendable {
        /// Nil: no voice there, or none that can be followed.
        public var hertz: Double?
        /// How well the sound repeats, 0 to 1.
        public var clear: Double
        /// How loud, in decibels below full.
        public var loud: Double
        /// The same without the low part: it drops at m, n and l, where the voice goes on.
        public var open: Double
        public init(hertz: Double?, clear: Double = 1, loud: Double = -20, open: Double = -30) { self.hertz = hertz; self.clear = clear; self.loud = loud; self.open = open }
        /// Semitones above 100 Hz, the scale everything here is measured on.
        var high: Double? { hertz.map(ToneTrack.semitones) }
    }
    public var moments: [Moment]
    /// How loud it is when nobody speaks.
    public var quiet: Double

    public init(_ moments: [Moment], quiet: Double = -70) { self.moments = moments; self.quiet = quiet }

    public var seconds: Double { Double(moments.count) * Self.step }
    /// The loudest there is.
    public var peak: Double { moments.map(\.loud).max() ?? quiet }
    /// How far the voice is above the noise, in decibels.
    public var above: Double {
        let v = moments.filter { $0.hertz != nil }.map(\.loud).sorted()
        return v.isEmpty ? 0 : v[v.count * 3 / 4] - quiet
    }
    /// Seconds with a voice in them.
    public var voiced: Double { Double(moments.filter { $0.hertz != nil }.count) * Self.step }

    public static func semitones(_ hertz: Double) -> Double { 12 * log2(hertz / 100) }
    public static func hertz(_ semitones: Double) -> Double { 100 * pow(2, semitones / 12) }

    /// A whole recording at once.
    public static func of(_ samples: [Float], rate: Double) -> ToneTrack {
        var ear = ToneEar(rate: rate)
        ear.hear(samples)
        ear.end()
        return ear.track
    }
}

/// Listens to samples as they come from the microphone, in pieces of any size.
public struct ToneEar: Sendable {
    /// The voices it can follow, in hertz: from a creaking man to a child.
    static let low = 55.0, high = 600.0

    /// One way the sound could repeat.
    struct Fit: Sendable { var hertz: Double, clear: Double }
    struct Heard: Sendable { var fits: [Fit], loud: Double, open: Double }

    let every: Int, rate: Double, filter: [Float], window: Int, longest: Int, shortest: Int, hop: Double
    private var raw: [Float] = [], slow: [Float] = [], dropped = 0, next = 0.0
    private var before: Float = 0, after: Float = 0, isOn = false
    private(set) var heard: [Heard] = []

    public init(rate given: Double) {
        // a microphone that isn't there says its rate is 0
        let rate = given.isFinite && given >= 4000 ? given : 16000
        every = max(1, Int(rate / 7900)); self.rate = rate / Double(every)
        // below half of the slower rate, or what's above comes back as something else
        let half = 8 * every, cut = 0.42 / Double(every)
        var f = every == 1 ? [1] : (-half...half).map { i -> Double in
            let x = Double(i), s = i == 0 ? 2 * cut : sin(2 * .pi * cut * x) / (.pi * x)
            return s * (0.54 + 0.46 * cos(.pi * x / Double(half)))
        }
        let sum = f.reduce(0, +)
        f = f.map { $0 / sum }
        filter = f.map(Float.init)
        window = Int(self.rate * 0.025); longest = Int((self.rate / Self.low).rounded(.up)) + 1; shortest = max(2, Int(self.rate / Self.high))
        hop = self.rate * ToneTrack.step
    }

    /// The track so far. Cheap enough to ask for after every piece.
    public var track: ToneTrack { Self.path(heard) }
    public var seconds: Double { Double(heard.count) * ToneTrack.step }

    public mutating func hear(_ samples: [Float]) {
        // a minute is more than any word: a microphone nobody turned off doesn't fill the memory
        guard heard.count < 6000 else { return }
        raw += samples.map { $0.isFinite ? $0 : 0 }
        // a microphone that isn't at 0 when nobody speaks doesn't begin with a knock
        if !isOn, let first = raw.first { before = first; isOn = true }
        var at = 0
        raw.withUnsafeBufferPointer { r in
            filter.withUnsafeBufferPointer { f in
                while at + f.count <= r.count {
                    var s: Float = 0
                    for i in 0..<f.count { s += r[at + i] * f[i] }
                    // without the hum below every voice
                    let y = s - before + 0.97 * after
                    before = s; after = y
                    slow.append(y)
                    at += every
                }
            }
        }
        raw.removeFirst(min(at, raw.count))
        look()
    }

    /// Nothing more comes: what's left is listened to as well.
    public mutating func end() {
        hear([Float](repeating: raw.last ?? before, count: filter.count + Int(Double(window + longest) * Double(every))))
    }

    private mutating func look() {
        let span = window + longest
        slow.withUnsafeBufferPointer { x in
            while Int(next) - dropped + span + 1 < x.count {
                heard.append(Self.moment(x, Int(next) - dropped, window, longest, shortest, rate))
                next += hop
            }
        }
        // only what the next moments need is kept
        let old = min(max(0, Int(next) - dropped), slow.count)
        if old > 4000 { slow.removeFirst(old); dropped += old }
    }

    /// YIN for one moment: how much the sound differs from itself, moved by each length a voice can have.
    private static func moment(_ x: UnsafeBufferPointer<Float>, _ start: Int, _ window: Int, _ longest: Int, _ shortest: Int, _ rate: Double) -> Heard {
        let middle = start + (window + longest) / 2
        var power: Float = 0, open: Float = 0
        for i in (middle - window / 2)..<(middle + window / 2) { power += x[i] * x[i]; let d = x[i + 1] - x[i]; open += d * d }
        let loud = 10 * log10(Double(power) / Double(window) + 1e-10), bright = 10 * log10(Double(open) / Double(window) + 1e-10)
        guard loud > -90 else { return Heard(fits: [], loud: loud, open: bright) }
        var d = [Double](repeating: 1, count: longest + 1), sum = 0.0
        for lag in 1...longest {
            let a = middle - (window + lag) / 2
            var s: Float = 0
            for j in a..<(a + window) { let e = x[j] - x[j + lag]; s += e * e }
            sum += Double(s)
            d[lag] = sum > 0 ? Double(s) * Double(lag) / sum : 1
        }
        var fits: [Fit] = []
        for lag in shortest..<longest where d[lag] < 0.7 && d[lag] <= d[lag - 1] && d[lag] < d[lag + 1] {
            let l = d[lag - 1], m = d[lag], r = d[lag + 1], bend = l + r - 2 * m
            let off = bend > 1e-12 ? max(-0.5, min(0.5, (l - r) / (2 * bend))) : 0
            fits.append(Fit(hertz: rate / (Double(lag) + off), clear: 1 - max(0, m - (l - r) * off / 4)))
        }
        if fits.count > 6 { fits = Array(fits.sorted { $0.clear + 0.02 * log2($0.hertz) > $1.clear + 0.02 * log2($1.hertz) }.prefix(6)) }
        return Heard(fits: fits, loud: loud, open: bright)
    }

    // MARK: the path

    private static let noVoice = 0.42, perOctave = 0.02, jump = 0.4, change = 0.14

    /// The one way through all the possible fits that costs least: a jump costs, and so does a voice that comes or goes.
    static func path(_ all: [Heard]) -> ToneTrack {
        guard !all.isEmpty else { return ToneTrack([]) }
        let sorted = all.map(\.loud).sorted(), peak = sorted[sorted.count - 1 - sorted.count / 50]
        // digital silence before and after isn't how loud the room is
        let none = min(-80, peak - 60), real = sorted.filter { $0 > none }, quiet = real.isEmpty ? none : min(real[real.count / 12], peak - 6)
        let floor = max(peak - 34, quiet + 3)
        var score: [Double] = [0], from: [[Int]] = [], last: [Fit] = []
        for h in all {
            let soft = max(0, floor - h.loud) / 6
            var s = [Double](), f = [Int]()
            // 0: no voice
            var best = score[0], b = 0
            for i in last.indices where score[i + 1] - change > best { best = score[i + 1] - change; b = i + 1 }
            s.append(best + noVoice + soft); f.append(b)
            for fit in h.fits {
                var best = score[0] - change, b = 0
                for (i, l) in last.enumerated() {
                    let c = score[i + 1] - jump * abs(log2(fit.hertz / l.hertz))
                    if c > best { best = c; b = i + 1 }
                }
                s.append(best + fit.clear - perOctave * log2(high / fit.hertz)); f.append(b)
            }
            score = s; from.append(f); last = h.fits
        }
        var at = score.indices.max { score[$0] < score[$1] } ?? 0
        var out = all.map { ToneTrack.Moment(hertz: nil, clear: $0.fits.map(\.clear).max() ?? 0, loud: $0.loud, open: $0.open) }
        for i in all.indices.reversed() {
            if at > 0 { out[i].hertz = all[i].fits[at - 1].hertz; out[i].clear = all[i].fits[at - 1].clear }
            at = from[i][at]
        }
        tidy(&out)
        return ToneTrack(out, quiet: quiet)
    }

    /// A voice for less than three moments isn't one, and a single one that stands out is a slip.
    private static func tidy(_ m: inout [ToneTrack.Moment]) {
        var i = 0
        while i < m.count {
            guard m[i].hertz != nil else { i += 1; continue }
            var j = i
            while j < m.count, m[j].hertz != nil { j += 1 }
            if j - i < 3 { for k in i..<j { m[k].hertz = nil } }
            else {
                let h = m[i..<j].map { $0.hertz! }
                for k in 1..<(h.count - 1) { m[i + k].hertz = max(min(h[k - 1], h[k]), min(max(h[k - 1], h[k]), h[k + 1])) }
            }
            i = j
        }
    }
}
