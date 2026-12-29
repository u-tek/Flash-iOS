import XCTest
@testable import HubKit

/// A made-up voice with a known pitch: harmonics under two formants, a hiss for a consonant, a creak, a room.
struct MadeVoice {
    var middle = 200.0, rate = 16000.0, noise = 0.0
    private var dice: UInt64 = 88172645463325252
    private(set) var samples: [Float] = []
    /// What was put in, a hundred times a second; nil where there's no voice.
    private(set) var truth: [Double?] = []

    init(middle: Double = 200, rate: Double = 16000, noise: Double = 0) { self.middle = middle; self.rate = rate; self.noise = noise; quiet(0.2) }

    private mutating func random() -> Double { dice ^= dice << 13; dice ^= dice >> 7; dice ^= dice << 17; return Double(dice >> 11) / Double(1 << 53) * 2 - 1 }
    private mutating func put(_ x: Double, _ hertz: Double?) {
        if samples.count % Int(rate / 100) == 0 { truth.append(hertz) }
        samples.append(Float(x + noise * random()))
    }
    mutating func quiet(_ seconds: Double) { for _ in 0..<Int(seconds * rate) { put(0.0003 * random(), nil) } }
    mutating func hiss(_ seconds: Double) {
        var last = 0.0
        for _ in 0..<Int(seconds * rate) { let r = random(); put(0.06 * (r - last), nil); last = r }
    }
    /// A vowel along `course`, in semitones from the middle. `creak`: the part where the voice breaks into slow, uneven beats.
    mutating func vowel(_ course: [Double], _ seconds: Double = 0.35, loud: Double = 1, creak: ClosedRange<Double>? = nil) {
        let n = Int(seconds * rate)
        var phase = 0.0, beat = 0.0, ring = 0.0
        for i in 0..<n {
            let u = Double(i) / Double(n), x = u * Double(course.count - 1), k = min(course.count - 2, Int(x))
            let f = middle * pow(2, (course[k] + (course[k + 1] - course[k]) * (x - Double(k))) / 12), soft = min(1, min(u, 1 - u) * 12) * loud
            if let c = creak, c.contains(u) {
                beat -= 1 / rate
                if beat <= 0 { beat = (1 + 0.5 * random()) / 45; ring = 1 }
                ring *= exp(-1 / (0.004 * rate))
                put(0.2 * soft * ring * sin(2 * .pi * 700 * Double(i) / rate), nil)
                continue
            }
            phase += f / rate
            var s = 0.0, h = 1.0
            while h * f < min(3500, rate / 2) {
                let p = h * f, a = 1 / h + 1.2 * exp(-pow((p - 750) / 160, 2)) + 0.7 * exp(-pow((p - 1250) / 200, 2))
                s += a * sin(2 * .pi * h * phase); h += 1
            }
            put(0.06 * soft * s, f)
        }
    }
    /// m or n: the voice goes on, duller.
    mutating func hum(_ from: Double, _ to: Double, _ seconds: Double = 0.07) {
        let n = Int(seconds * rate); var phase = 0.0
        for i in 0..<n { let f = middle * pow(2, (from + (to - from) * Double(i) / Double(n)) / 12); phase += f / rate; put(0.05 * sin(2 * .pi * phase) + 0.02 * sin(4 * .pi * phase), f) }
    }
}

final class ToneTests: XCTestCase {
    let zh = LanguagePacks.pack("zh")!
    /// The four tones as they're said alone, in semitones.
    let alone: [Int: [Double]] = [1: [4.5, 4.5, 4.6], 2: [-2, -2, 0, 3.5], 3: [-2, -5, -6.5, -6, -1], 4: [5.5, 4, 0, -5]]

    // MARK: pitch

    func testFindsThePitchOfDeepAndHighVoices() {
        for (middle, rate) in [(85.0, 16000.0), (120, 24000), (200, 16000), (260, 48000), (380, 24000)] {
            for course in alone.values {
                var v = MadeVoice(middle: middle, rate: rate)
                v.hiss(0.08); v.vowel(course, 0.4); v.quiet(0.2)
                let t = ToneTrack.of(v.samples, rate: rate)
                var off: [Double] = [], jumps = 0
                for (i, m) in t.moments.enumerated() {
                    guard let h = m.hertz else { continue }
                    let near = (max(0, i - 2)...min(v.truth.count - 1, i + 6)).compactMap { v.truth[$0] }.map { abs(12 * log2(h / $0)) }
                    guard let d = near.min() else { XCTAssertLessThan(m.loud, t.peak - 8, "a pitch where there's no voice"); continue }
                    off.append(d); if d > 3 { jumps += 1 }
                }
                XCTAssertGreaterThan(off.count, 28, "\(middle) \(course)")
                XCTAssertEqual(jumps, 0, "\(middle) \(course)")
                XCTAssertLessThan(off.reduce(0, +) / Double(off.count), 0.25, "\(middle) \(course)")
            }
        }
    }

    func testPiecesGiveTheSameAsTheWhole() {
        var v = MadeVoice(middle: 180, rate: 24000)
        v.hiss(0.05); v.vowel(alone[4]!); v.quiet(0.1); v.vowel(alone[2]!); v.quiet(0.2)
        var ear = ToneEar(rate: 24000), at = 0, size = 1
        while at < v.samples.count { let e = min(v.samples.count, at + size); ear.hear(Array(v.samples[at..<e])); at = e; size = size * 7 % 2051 + 1 }
        ear.end()
        XCTAssertEqual(ear.track, ToneTrack.of(v.samples, rate: 24000))
        XCTAssertEqual(ear.seconds, Double(v.samples.count) / 24000, accuracy: 0.1)
    }

    func testNothingAndNoiseHaveNoPitch() {
        XCTAssertEqual(ToneTrack.of([], rate: 16000).voiced, 0)
        XCTAssertEqual(ToneTrack.of([Float](repeating: 0, count: 16000), rate: 16000).voiced, 0)
        var v = MadeVoice(); v.hiss(0.8)
        XCTAssertLessThan(ToneTrack.of(v.samples, rate: 16000).voiced, 0.06)
        XCTAssertEqual(ToneTrack.of([Float](repeating: .nan, count: 9000), rate: 16000).voiced, 0)
    }

    func testNoMicrophoneAndOneLeftOn() {
        XCTAssertEqual(ToneTrack.of([Float](repeating: 0.1, count: 4000), rate: 0).voiced, 0)
        XCTAssertEqual(ToneTrack.of([Float](repeating: 0.1, count: 4000), rate: .nan).voiced, 0)
        var ear = ToneEar(rate: 8000)
        for _ in 0..<70 { ear.hear([Float](repeating: 0, count: 8000)) }
        XCTAssertLessThanOrEqual(ear.seconds, 62)
    }

    func testStillFollowsThroughNoise() {
        var v = MadeVoice(middle: 210, noise: 0.03)
        v.hiss(0.05); v.vowel(alone[4]!, 0.4); v.quiet(0.3)
        let t = ToneTrack.of(v.samples, rate: 16000), h = t.moments.compactMap(\.hertz)
        XCTAssertGreaterThan(h.count, 25)
        XCTAssertGreaterThan(h.prefix(5).max()!, 250); XCTAssertLessThan(h.suffix(4).min()!, 180)
    }

    // MARK: words

    func testWordsAsTheyAreSaid() {
        func said(_ r: String, _ t: String) -> String? { ToneWord(r, of: t, zh)?.line(zh) }
        XCTAssertEqual(said("nǐ hǎo", "你好"), "ní hǎo")
        XCTAssertEqual(said("ni3hao3", "你好"), "ní hǎo")
        XCTAssertEqual(said("nǐhǎo", "你好"), "ní hǎo")
        XCTAssertEqual(said("bù shì", "不是"), "bú shì")
        XCTAssertEqual(said("bù hǎo", "不好"), "bù hǎo")
        XCTAssertEqual(said("yī tiān", "一天"), "yì tiān")
        XCTAssertEqual(said("yī gè", "一个"), "yí gè")
        XCTAssertEqual(said("yī", "一"), "yī")
        XCTAssertEqual(said("xī'ān", "西安"), "xī ān")
        XCTAssertEqual(said("xiānsheng", "先生"), "xiān sheng")
        XCTAssertEqual(said("péngyou", "朋友"), "péng you")
        XCTAssertEqual(said("zhōngguórén", "中国人"), "zhōng guó rén")
        XCTAssertEqual(said("nǚ'ér", "女儿"), "nǚ ér")
        XCTAssertEqual(said("lu:4", "绿"), "lǜ")
        XCTAssertEqual(ToneWord("diǎnr", of: "点儿", zh)?.syllables.first?.character, "点儿")
        XCTAssertEqual(ToneWord("dōng xi5", of: "东西", zh)?.tones, [1, 5])
        XCTAssertNil(ToneWord("", zh)); XCTAssertNil(ToneWord("123", zh))
        XCTAssertNil(ToneWord("hola", LanguagePacks.pack("es")!))
    }

    func testOneKeepsItsToneWhereItCounts() {
        func said(_ r: String, _ t: String) -> String? { ToneWord(r, of: t, zh)?.line(zh) }
        XCTAssertEqual(said("dì yī cì", "第一次"), "dì yī cì")
        XCTAssertEqual(said("yī yuè", "一月"), "yī yuè")
        XCTAssertEqual(said("shí yī yuè", "十一月"), "shí yī yuè")
        XCTAssertEqual(said("yī hào", "一号"), "yī hào")
        XCTAssertEqual(said("yī nián jí", "一年级"), "yī nián jí")
        XCTAssertEqual(said("yī nián", "一年"), "yì nián")
        XCTAssertEqual(said("yī bǎi yī shí", "一百一十"), "yì bǎi yī shí")
        XCTAssertEqual(said("tǒng yī zhàn xiàn", "统一战线"), "tǒng yī zhàn xiàn")
        XCTAssertEqual(said("shǔ yī shǔ èr", "数一数二"), "shǔ yī shǔ èr")
        XCTAssertEqual(ToneWord("dì yī cì", of: "第一次", zh)?.syllables[1].right, [1, 2])   // both are heard
        XCTAssertEqual(said("yī tiān yī tiān", "一天一天"), "yì tiān yì tiān")
    }

    func testLightBetweenTheSameWordTwice() {
        func said(_ r: String, _ t: String) -> String? { ToneWord(r, of: t, zh)?.line(zh) }
        XCTAssertEqual(said("kàn yī kàn", "看一看"), "kàn yi kàn")
        XCTAssertEqual(said("shì bù shì", "是不是"), "shì bu shì")
        XCTAssertEqual(said("yī dòng bù dòng", "一动不动"), "yí dòng bú dòng")
        XCTAssertEqual(Set(ToneWord("shì bù shì", of: "是不是", zh)!.syllables[1].right), [5, 2, 4])
        XCTAssertEqual(Set(ToneWord("duì bu qǐ", of: "对不起", zh)!.syllables[1].right), [5, 4])
        XCTAssertEqual(said("xiǎo jie", "小姐"), "xiáo jie"); XCTAssertEqual(said("jiě jie", "姐姐"), "jiě jie")
    }

    func testTheRAtTheEndIsNoSyllable() {
        XCTAssertEqual(ToneWord("yi1 dian3 r5", of: "一点儿", zh)?.line(zh), "yì diǎnr")
        XCTAssertEqual(ToneWord("yi1 dian3 r5", of: "一点儿", zh)?.syllables.last?.character, "点儿")
        XCTAssertEqual(ToneWord("zhèr", of: "这儿", zh)?.tones, [4]); XCTAssertEqual(ToneWord("nü3 er2", of: "女儿", zh)?.tones, [3, 2])
    }

    func testThirdTonesInARow() {
        let two = ToneWord("nǐ hǎo", of: "你好", zh)!.syllables
        XCTAssertEqual(two[0].right, [2]); XCTAssertEqual(two[1].right, [3]); XCTAssertFalse(two[1].isHalf)
        // 我很好: the middle one has to change, the first may
        let three = ToneWord("wǒ hěn hǎo", of: "我很好", zh)!.syllables
        XCTAssertEqual(three.map(\.said), [2, 2, 3]); XCTAssertEqual(three[0].also, [3]); XCTAssertEqual(three[1].also, [])
        // before any other tone it stays low
        let half = ToneWord("lǎo shī", of: "老师", zh)!.syllables
        XCTAssertTrue(half[0].isHalf); XCTAssertEqual(half[0].right, [3])
        // counted, 一 keeps its own tone
        XCTAssertEqual(ToneWord("yī yuè", of: "一月", zh)!.syllables[0].right, [1, 2])
        XCTAssertEqual(ToneWord("bù shì", of: "不是", zh)!.syllables[0].isGapped, true)
        XCTAssertEqual(ToneWord("mā ma", of: "妈妈", zh)!.syllables[0].isGapped, false)
    }

    // MARK: listening

    private func hear(_ v: MadeVoice, _ r: String, _ t: String, voice: ToneVoice = .init()) -> ToneHeard {
        ToneListener(zh)!.hear(ToneTrack.of(v.samples, rate: v.rate), ToneWord(r, of: t, zh)!, voice: voice)
    }

    func testTheFourTonesInEveryVoice() {
        let letters = [1: ("dā", "搭"), 2: ("dá", "答"), 3: ("dǎ", "打"), 4: ("dà", "大")]
        for middle in [90.0, 125, 190, 240, 330] {
            for noise in [0.0, 0.004] {
                for (tone, course) in alone {
                    var v = MadeVoice(middle: middle, noise: noise)
                    v.hiss(0.03); v.vowel(course, tone == 4 ? 0.3 : 0.45, creak: tone == 3 && middle < 200 ? 0.45...0.65 : nil); v.quiet(0.2)
                    let h = hear(v, letters[tone]!.0, letters[tone]!.1, voice: ToneVoice(middle: middle))
                    XCTAssertEqual(h.verdict, .right, "tone \(tone), \(middle) Hz, noise \(noise): \(h.syllables[0])")
                    XCTAssertEqual(h.syllables[0].sounds, tone)
                    // and it isn't taken for any other one
                    for (other, l) in letters where other != tone {
                        let o = hear(v, l.0, l.1, voice: ToneVoice(middle: middle))
                        XCTAssertEqual(o.verdict, .wrong, "tone \(tone) for \(other), \(middle) Hz")
                        XCTAssertEqual(o.syllables[0].sounds, tone, "tone \(tone) for \(other), \(middle) Hz")
                        XCTAssertFalse(o.syllables[0].advice.isEmpty, "tone \(tone) for \(other)")
                    }
                }
            }
        }
    }

    func testTwoSyllablesAreCutApart() {
        // 大门: no gap between them, only the m. 大口: a gap
        var a = MadeVoice(middle: 220)
        a.hiss(0.03); a.vowel([4, 3, 0, -2.5], 0.28); a.hum(-2.5, -2); a.vowel([-2, -2, 0, 2.5], 0.35); a.quiet(0.2)
        let one = hear(a, "dà mén", "大门")
        XCTAssertEqual(one.syllables.map(\.verdict), [.right, .right], "\(one)")
        XCTAssertEqual(one.syllables[0].span!.end, 0.51, accuracy: 0.06)
        var b = MadeVoice(middle: 110, rate: 24000)
        b.hiss(0.03); b.vowel([4, 3, 0, -2.5], 0.28); b.quiet(0.05); b.hiss(0.06); b.vowel([3, 3, 3], 0.35); b.quiet(0.2)
        let two = hear(b, "dà kē", "大科")
        XCTAssertEqual(two.syllables.map(\.verdict), [.right, .right], "\(two)")
        XCTAssertGreaterThan(two.syllables[1].span!.start, 0.58)
        XCTAssertTrue(two.voice.isKnown); XCTAssertEqual(two.voice.middle, 110, accuracy: 20)
    }

    func testARecognisersTimesHelp() {
        var v = MadeVoice(middle: 200)
        v.vowel([3, 3], 0.2); v.vowel([3, 2, -3], 0.5); v.quiet(0.2)
        let t = ToneTrack.of(v.samples, rate: 16000)
        let c = ToneCut.cut(t, [.init(isGapped: false), .init(isGapped: false)], times: [ToneSpan(0.2, 0.4), ToneSpan(0.4, 0.9)])!
        XCTAssertEqual(Double(c[1].lowerBound) * 0.01, 0.4, accuracy: 0.07)
    }

    func testSaysWhatWasOff() {
        let ear = ToneListener(zh)!
        func off(_ course: [Double], _ r: String, _ t: String) -> [ToneAdvice] {
            var v = MadeVoice(middle: 200); v.hiss(0.03); v.vowel(course, 0.4); v.quiet(0.2)
            return ear.hear(ToneTrack.of(v.samples, rate: 16000), ToneWord(r, of: t, zh)!, voice: ToneVoice(middle: 200)).syllables[0].advice
        }
        XCTAssertEqual(off([4.5, 4.5], "dà", "大").first, .fallsLittle)
        XCTAssertEqual(off([-2, -2, 0, 4], "dà", "大").first, .shouldFall)
        XCTAssertEqual(off([5.5, 4, 0, -5], "dá", "答").first, .shouldRise)
        XCTAssertEqual(off([5.5, 4, 0, -5], "dā", "搭").first, .drops)
        XCTAssertEqual(off([-2, -2, 0, 4], "dǎ", "打").first, .notLow)
        XCTAssertTrue(ToneAdvice.allCases.allSatisfy { $0.words.hasSuffix(".") && $0.words.count < 32 })
    }

    func testAThirdToneThatStaysLowIsRight() {
        // as it's mostly said at the end and before other syllables: low, without coming back up
        for course in [[-1, -4, -6, -6.5, -6.5], [-4, -5, -5, -5, -5], [-1, -4, -6, -7, -3]] as [[Double]] {
            for middle in [110.0, 210] {
                var v = MadeVoice(middle: middle); v.hiss(0.03); v.vowel(course, 0.4); v.quiet(0.2)
                let h = hear(v, "dǎ", "打", voice: ToneVoice(middle: middle))
                XCTAssertEqual(h.verdict, .right, "\(course) \(middle): \(h.syllables[0])"); XCTAssertEqual(h.syllables[0].sounds, 3)
                // level is high or low only for who knows the voice
                if course[0] == -4 { XCTAssertEqual(hear(v, "dǎ", "打").verdict, .unsure) }
            }
        }
        var high = MadeVoice(middle: 210); high.hiss(0.03); high.vowel([4.5, 4.5], 0.4); high.quiet(0.2)
        XCTAssertEqual(hear(high, "dǎ", "打", voice: ToneVoice(middle: 210)).verdict, .wrong)
        XCTAssertEqual(hear(high, "dǎ", "打", voice: ToneVoice(middle: 210)).syllables[0].advice.first, .startsHigh)
    }

    func testAdviceNeverSaysWhatTheToneIsnt() {
        // beside other syllables a rising tone may hardly rise: still nobody is told that it should stay level
        let flat = [Double](repeating: 0, count: 6)
        for said in [[4, 3, 2, 0, -2, -4], [5, 5, 5, 5, 5, 5], [-3, -3, -2, 0, 2, 4]] as [[Double]] {
            XCTAssertTrue(Set(ToneListener.advice(said, flat, long: 0, as: .init([3, 5]))).isDisjoint(with: [.drops, .rises, .shouldFall, .fallsLittle, .notLow]))
            XCTAssertTrue(Set(ToneListener.advice(said, flat, long: 0, as: .init([5, 1]))).isDisjoint(with: [.drops, .rises, .shouldRise, .risesLittle, .notLow]))
            XCTAssertTrue(Set(ToneListener.advice(said, flat, long: 0, as: .init([2, 1, 4]))).isDisjoint(with: [.drops, .rises, .shouldFall, .fallsLittle]))
        }
        XCTAssertEqual(ToneListener.advice([4, 3, 2, 0, -2, -4], flat, long: 0, as: .init([3, 5])).first, .shouldRise)
    }

    func testSaidTwiceSoftlyOrBesideTheMiddle() {
        func word(_ v: inout MadeVoice) { v.hiss(0.03); v.vowel([4, 3, 0, -2.5], 0.28); v.quiet(0.05); v.hiss(0.06); v.vowel([3, 3, 3], 0.35) }
        var twice = MadeVoice(middle: 150); word(&twice); twice.quiet(0.6); let from = Double(twice.samples.count) / twice.rate; word(&twice); twice.quiet(0.3)
        let h = hear(twice, "dà kē", "大科")
        XCTAssertEqual(h.verdict, .right, "\(h)"); XCTAssertGreaterThan(h.syllables[0].span!.start, from - 0.05)
        // one syllable after the other, slowly, is still one word
        var slow = MadeVoice(middle: 150); slow.hiss(0.03); slow.vowel([5, 4, 0, -5], 0.35); slow.quiet(0.6); slow.hiss(0.03); slow.vowel([3.5, 3.5], 0.4); slow.quiet(0.2)
        XCTAssertLessThan(hear(slow, "dà kē", "大科").syllables[0].span!.end, 0.7)
        var once = MadeVoice(middle: 150); word(&once); once.quiet(0.3)
        for (loud, beside) in [(1.0, 0.1), (0.02, 0), (0.02, 0.02)] as [(Float, Float)] {
            let t = ToneTrack.of(once.samples.map { $0 * loud + beside }, rate: once.rate)
            XCTAssertEqual(ToneListener(zh)!.hear(t, ToneWord("dà kē", of: "大科", zh)!).verdict, .right, "\(loud) \(beside)")
        }
    }

    func testAForgottenMicrophoneIsNoWord() {
        // half a minute of talking: the track is made up, only the cutting is at stake
        var m: [ToneTrack.Moment] = []
        for i in 0..<3000 {
            let isOn = i % 25 < 18, high = 200 + 20 * sin(Double(i) / 9)
            m.append(ToneTrack.Moment(hertz: isOn ? high : nil, clear: 1, loud: isOn ? -20 : -50, open: isOn ? -30 : -55))
        }
        let t = ToneTrack(m), began = Date()
        let h = ToneListener(zh)!.hear(t, ToneWord("yī lù píng ān", of: "一路平安", zh)!)
        XCTAssertEqual(h.verdict, .unsure); XCTAssertNil(h.trouble); XCTAssertLessThan(Date().timeIntervalSince(began), 1)
    }

    func testNotSureWhenItCantBe() {
        let word = ToneWord("dà", of: "大", zh)!, ear = ToneListener(zh)!
        XCTAssertEqual(ear.hear(ToneTrack.of([], rate: 16000), word).trouble, .nothing)
        var short = MadeVoice(); short.vowel([4, -2], 0.03); short.quiet(0.2)
        XCTAssertNotEqual(ear.hear(ToneTrack.of(short.samples, rate: 16000), word).verdict, .wrong)
        var loud = MadeVoice(noise: 0.2); loud.vowel([4, -2], 0.3); loud.quiet(0.3)
        let h = ear.hear(ToneTrack.of(loud.samples, rate: 16000), word)
        XCTAssertEqual(h.verdict, .unsure); XCTAssertNil(h.syllables[0].sounds); XCTAssertNil(h.result("saytones", .word("大")))
        // four syllables asked for and hardly one said
        var one = MadeVoice(); one.vowel([4, -2], 0.15); one.quiet(0.3)
        XCTAssertEqual(ear.hear(ToneTrack.of(one.samples, rate: 16000), ToneWord("yī lù píng ān", of: "一路平安", zh)!).trouble, .short)
    }

    func testCurvesAreOnOneScale() {
        // a deep and a high voice saying the same draw the same
        func curve(_ middle: Double) -> [ToneDot] {
            var v = MadeVoice(middle: middle); v.hiss(0.03); v.vowel(alone[4]!, 0.4); v.quiet(0.2)
            return hear(v, "dà", "大", voice: ToneVoice(middle: middle)).syllables[0].curve
        }
        let low = curve(100), high = curve(300)
        XCTAssertGreaterThan(low.count, 20)
        for q in [0.2, 0.5, 0.8] {
            func at(_ c: [ToneDot]) -> Double { c.min { abs($0.x - q) < abs($1.x - q) }!.y }
            XCTAssertEqual(at(low), at(high), accuracy: 0.08)
        }
        XCTAssertTrue((low + high).allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        let ear = ToneListener(zh)!, shape = ear.shape(ToneWord("lǎo shī", of: "老师", zh)!)
        XCTAssertEqual(shape.count, 2)
        XCTAssertLessThan(shape[0].map(\.y).max()!, shape[1].map(\.y).min()! + 0.1)   // low, then high
        XCTAssertLessThanOrEqual(shape[0].last!.x, 0.5); XCTAssertGreaterThanOrEqual(shape[1].first!.x, 0.5)
        var v = MadeVoice(); v.vowel(alone[2]!); v.quiet(0.1)
        let live = ear.live(ToneTrack.of(v.samples, rate: 16000))
        XCTAssertLessThan(live.first!.y, live.last!.y)
    }

    func testTheShapesAreTheOnesInTheBooks() {
        let ear = ToneListener(zh)!
        XCTAssertTrue(ear.isMeasured)
        func ideal(_ r: String, _ t: String) -> [Double] { ear.ideal(ToneWord(r, of: t, zh)!)[0] }
        let one = ideal("dā", "搭"), two = ideal("dá", "答"), three = ideal("dǎ", "打"), four = ideal("dà", "大")
        XCTAssertLessThan(one.max()! - one.min()!, 1); XCTAssertGreaterThan(one.min()!, 1)
        XCTAssertGreaterThan(two[5] - two[0], 2)
        XCTAssertGreaterThan(four[0] - four[5], 6)
        XCTAssertGreaterThan(three[5] - three.min()!, 1.5); XCTAssertLessThan(three.min()!, -3)
        let half = ideal("lǎo shī", "老师")
        XCTAssertLessThan(half[5] - half.min()!, 1); XCTAssertLessThan(half[5], -1)
    }

    func testAnotherLanguageWithTones() {
        let pack = LanguagePacks.read(#"{"id":"th","name":"Thai","has":["tones","readingAid"],"aid":{"name":"x"},"tones":[{"number":1,"name":"mid","course":[3,3]},{"number":2,"name":"low","mark":"\u0300","course":[2,1]},{"number":3,"name":"falling","mark":"\u0302","course":[4,5,1]},{"number":4,"name":"high","mark":"\u0301","course":[4,5]},{"number":5,"name":"rising","mark":"\u030C","course":[2,1,5]}]}"#)!
        let ear = ToneListener(pack)!
        XCTAssertFalse(ear.isMeasured)
        var v = MadeVoice(middle: 200); v.hiss(0.03); v.vowel([2.4, 4.8, -4.8], 0.45); v.quiet(0.2)
        let t = ToneTrack.of(v.samples, rate: 16000)
        XCTAssertEqual(ear.hear(t, ToneWord("dâa", pack)!, voice: ToneVoice(middle: 200)).verdict, .right)
        XCTAssertNotEqual(ear.hear(t, ToneWord("dǎa", pack)!, voice: ToneVoice(middle: 200)).verdict, .right)
    }

    // MARK: the framework

    func testOnlyWhereThereAreTones() throws {
        XCTAssertNil(ToneListener(LanguagePacks.pack("es")!)); XCTAssertNil(ToneListener(LanguagePacks.pack("ja")!))
        let list = LanguageWordList([LanguageWord("你好", reading: "nǐ hǎo", meanings: ["hello"], rank: 1), LanguageWord("老师", reading: "lǎo shī", meanings: ["teacher"], rank: 2)])
        let phone: Set<LanguageNeed> = [.voice, .microphone, .finger], all = LanguageActivity.all + [.sayTones]
        let zh = LanguageStudy(self.zh, words: list, phone: phone, activities: all), es = LanguageStudy(LanguagePacks.pack("es")!, words: list, phone: phone, activities: all)
        XCTAssertTrue(zh.possible.contains { $0.id == "saytones" }); XCTAssertFalse(es.possible.contains { $0.id == "saytones" })
        let task = try XCTUnwrap(LanguageActivity.sayTones.task(.word("你好"), zh))
        XCTAssertEqual(task.answer, "ní hǎo"); XCTAssertEqual(task.side, .tone)
        XCTAssertEqual(zh.words(tones: [2, 3]).map(\.text), ["你好"]); XCTAssertEqual(zh.words(tones: [3, 1]).map(\.text), ["老师"])
        XCTAssertEqual(es.words(tones: [2, 3]), [])
        var v = MadeVoice(middle: 200); v.hiss(0.03); v.vowel([5, 4, 0, -4], 0.4); v.quiet(0.2)
        let r = try XCTUnwrap(hear(v, "dá", "答", voice: ToneVoice(middle: 200)).result("saytones", .word("答")))
        XCTAssertEqual(r.how, .wrong); XCTAssertEqual(r.said, "4"); XCTAssertEqual(r.want, "2"); XCTAssertEqual(r.side, .tone)
        XCTAssertEqual(hear(v, "dá", "答", voice: ToneVoice(middle: 200)).line(self.zh), "Dá sounds like the fourth tone. Should rise.")
    }

    func testVoiceIsKept() throws {
        var v = ToneVoice()
        XCTAssertFalse(v.isKnown)
        for _ in 0..<5 { v.learn(ToneTrack.semitones(220), 1.2) }
        XCTAssertEqual(v.middle, 220, accuracy: 0.01); XCTAssertEqual(v.words, 5)
        XCTAssertEqual(try JSONDecoder().decode(ToneVoice.self, from: JSONEncoder().encode(v)), v)
        XCTAssertEqual(try JSONDecoder().decode(ToneVoice.self, from: Data(#"{"middle":180}"#.utf8)).range, 1)
        XCTAssertFalse(try JSONDecoder().decode(ToneVoice.self, from: Data("{}".utf8)).isKnown)
    }
}
