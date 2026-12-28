// measure.swift: the app's own ear (HubKit/Tone*.swift) run over recordings on a computer. tones.sh builds it.
//   measure features LIST      a line for each syllable, for learn.py
//   measure test LIST APART    how often the tones are right, on the names in APART
//   measure pitch FILE...      the pitch of a recording, to look at
// LIST has a line for each recording: its name, its path and for each syllable the tone and g or v: 3g 4v. The first
// letter says whether it begins without a voice (g) or with one (v).
import Foundation

func wav(_ path: String) -> (samples: [Float], rate: Double)? {
    guard let d = FileManager.default.contents(atPath: path), d.count > 44 else { return nil }
    let b = [UInt8](d)
    func number(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24 }
    var i = 12, rate = 16000.0
    while i + 8 <= b.count {
        let id = String(decoding: b[i..<i + 4], as: UTF8.self), n = number(i + 4)
        if id == "fmt " { rate = Double(number(i + 12)) }
        if id == "data" { return (stride(from: i + 8, to: min(b.count, i + 8 + n) - 1, by: 2).map { Float(Int16(bitPattern: UInt16(b[$0]) | UInt16(b[$0 + 1]) << 8)) / 32768 }, rate) }
        i += 8 + n + (n & 1)
    }
    return nil
}

struct Line { var name: String, path: String, tones: [Int], gaps: [Bool] }
func lines(_ path: String) -> [Line] {
    ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").split(separator: "\n").map { l in
        let p = l.split(separator: " ").map(String.init)
        return Line(name: p[0], path: p[1], tones: p[2...].map { Int($0.prefix(1))! }, gaps: p[2...].map { $0.hasSuffix("g") })
    }
}
func courses(_ l: Line) -> (ToneTrack, [ToneCourse?])? {
    guard let s = wav(l.path) else { return nil }
    let t = ToneTrack.of(s.samples, rate: s.rate)
    guard let c = ToneCut.cut(t, zip(l.tones, l.gaps).map { ToneCut.Known(isGapped: $1, isLight: $0 == 5) }) else { return (t, l.tones.map { _ in nil }) }
    return (t, ToneCut.courses(t, c))
}
func out(_ x: Double) -> String { String(format: "%.2f", x) }

/// How many were taken for each tone, and what the learner would have been told.
struct Count {
    var tones = [[Int]](repeating: [Int](repeating: 0, count: 6), count: 6), unheard = 0, accepted = 0, corrected = 0, unsure = 0, noticed = 0, missed = 0, swapped = 0
    mutating func add(_ o: Count) {
        for a in 0..<6 { for b in 0..<6 { tones[a][b] += o.tones[a][b] } }
        unheard += o.unheard; accepted += o.accepted; corrected += o.corrected; unsure += o.unsure; noticed += o.noticed; missed += o.missed; swapped += o.swapped
    }
    func show(_ name: String) {
        let all = (1...5).map { tones[$0].reduce(0, +) }, right = (1...5).map { tones[$0][$0] }, n = all.reduce(0, +), told = accepted + corrected + unsure
        guard n > 0 else { return }
        func share(_ a: Int, _ b: Int) -> String { b == 0 ? "-" : String(format: "%.1f%%", 100 * Double(a) / Double(b)) }
        print("\(name): \(n) syllables, tone heard right \(share(right.reduce(0, +), n)); by tone", (1...5).map { "\($0): \(share(right[$0 - 1], all[$0 - 1])) of \(all[$0 - 1])" }.joined(separator: ", "))
        print("  said right: accepted \(share(accepted, told)), not sure \(share(unsure, told)), wrongly corrected \(share(corrected, told)); no pitch found in \(unheard)")
        print("  another tone was asked for: noticed \(share(noticed, swapped)), let pass \(share(missed, swapped)), of \(swapped)")
        for a in 1...5 { print("  ", a, "->", tones[a][1...5].map { String($0) }.joined(separator: " ")) }
    }
}

let a = CommandLine.arguments
switch a.count > 2 ? a[1] : "" {
case "pitch":
    for p in a[2...] {
        guard let s = wav(p) else { continue }
        let t = ToneTrack.of(s.samples, rate: s.rate)
        print(p, t.moments.enumerated().filter { $0.offset % 2 == 0 }.map { m in m.element.hertz.map { String(Int($0)) } ?? (m.element.loud > t.quiet + 12 ? "x" : ".") }.joined(separator: " "))
    }
case "features":
    for l in lines(a[2]) {
        guard let (_, c) = courses(l) else { continue }
        for (i, x) in c.enumerated() {
            print(l.name, i, l.tones.count, l.tones[i], l.gaps[i] ? 1 : 0, x.map { x in (x.points + [x.long, x.loud, x.creak]).map(out).joined(separator: " ") } ?? "-")
        }
    }
case "test" where a.count > 3:
    let apart = Set(((try? String(contentsOfFile: a[3], encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)), all = lines(a[2]).filter { apart.contains($0.name) }
    let shapes = ToneShapes.mandarin
    func index(_ t: Int) -> Int? { shapes.shapes.firstIndex { $0.number == t } }
    // each speaker once without anything known of the voice, and once after what they said before
    for isKnown in [false, true] {
        var count: [String: Count] = [:], voices: [Substring: ToneVoice] = [:]
        for (n, l) in all.enumerated() {
            guard let (t, c) = courses(l) else { continue }
            let who = l.name.hasPrefix("one/") ? "one" : l.name.prefix(7), voice = isKnown ? voices[who] ?? .init() : .init()
            let kind = l.tones.count == 1 ? "one syllable" : l.tones.count == 2 ? "two syllables" : "three or four syllables"
            var k = Count()
            guard let h = shapes.hear(c, gaps: l.gaps, expect: l.tones.map(index), voice: voice) else { continue }
            // and as if one of its tones had been another one
            let j = n % l.tones.count, other = [1, 2, 3, 4].filter { $0 != l.tones[j] }[(n / 4) % 3]
            let swapped = l.tones[j] == 5 ? nil : shapes.hear(c, gaps: l.gaps, expect: l.tones.enumerated().map { index($0 == j ? other : $1) }, voice: voice)
            for (i, tone) in l.tones.enumerated() {
                guard let p = h.likely[i] else { k.unheard += 1; continue }
                k.tones[tone][shapes.shapes[p.indices.max { p[$0] < p[$1] }!].number] += 1
                switch ToneVerdict.of(p, want: [index(tone)!], clear: t.above, heard: c[i]!.heard) { case .right: k.accepted += 1; case .wrong: k.corrected += 1; case .unsure: k.unsure += 1 }
                if i == j, let s = swapped, let q = s.likely[i] {
                    k.swapped += 1
                    switch ToneVerdict.of(q, want: [index(other)!], clear: t.above, heard: c[i]!.heard) { case .right: k.missed += 1; case .wrong: k.noticed += 1; case .unsure: break }
                }
            }
            count[kind, default: Count()].add(k)
            voices[who, default: .init()].learn(h.middle, h.range)
        }
        print(isKnown ? "\nTHE VOICE KNOWN FROM WHAT WAS SAID BEFORE" : "THE VOICE HEARD FOR THE FIRST TIME")
        for k in count.keys.sorted() { count[k]!.show(k) }
    }
default: print("measure features LIST | measure test LIST APART | measure pitch FILE...")
}
