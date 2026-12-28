/*
 * Interpreter.swift — two people who don't share a language, with the phone between them.
 * What each part of the phone calls a language (the recognizer, the translator, the voice),
 * who has which, whose turn it is, and where the two halves of the screen lie. The app does
 * the hearing, translating and speaking (Hub/Interpreter); what comes next is decided here.
 */

import Foundation

/// The half of the screen, and who sits there: the phone's owner, or the person across.
public enum InterpreterSide: String, Codable, CaseIterable, Sendable {
    case near, far
    public var other: InterpreterSide { self == .near ? .far : .near }
}

// MARK: - languages

/// A language a side can have: all the phone can hear and translate.
public struct InterpreterLanguage: Identifiable, Hashable, Sendable {
    /// the translator's code
    public let id: String
    /// the recognizer's locale, as "pt-BR"
    public let hear: String
    /// only the simpler of the two recognizers has it
    public let dictation: Bool
    /// what it's read aloud in; nil when the phone has no voice for it
    public let voice: String?
    /// its name in the language itself
    public let name: String

    public var isRightToLeft: Bool {
        ["ar", "he", "iw", "fa", "ur", "ps", "yi", "sd", "ug", "ckb", "dv"].contains(InterpreterLanguages.parts(id).first ?? "")
    }
}

public enum InterpreterLanguages {
    /// What can be chosen. The lists are codes like "pt-BR": what the translator has, the two
    /// recognizers and the voices. `phone`: the owner's own languages, most wanted first; they
    /// say which English it is.
    public static func offered(translator: [String], speech: [String], dictation: [String], voices: [String], phone: [String]) -> [InterpreterLanguage] {
        // one English: the two only differ in how a few words are spelled
        let english = translator.filter { same($0, "en") }
        let kept = Set(translator).subtracting(english).union([spelling(english, phone)].compactMap { $0 })
        return kept.compactMap { code -> InterpreterLanguage? in
            let good = locale(for: code, among: speech, phone: phone)
            guard let hear = good ?? locale(for: code, among: dictation, phone: phone) else { return nil }
            let several = kept.filter { same($0, code) }.count > 1
            return InterpreterLanguage(id: code, hear: hear, dictation: good == nil, voice: locale(for: code, among: voices, phone: phone), name: name(code, region: several))
        }
        .sorted { ($0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil), $0.id) < ($1.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil), $1.id) }
    }

    /// The one of `offered` that serves `code`: spoken the way the owner speaks it, then the
    /// way of the code itself, then the usual one.
    public static func locale(for code: String, among offered: [String], phone: [String]) -> String? {
        let close = offered.filter { same($0, code) }.sorted()
        guard !close.isEmpty else { return nil }
        let own = same(code, "en") ? nil : region(code)
        let wanted = [own, phone.first { same($0, code) }.flatMap(region), region(code), usual(code)].compactMap { $0 }
        for r in wanted { if let hit = close.first(where: { region($0) == r }) { return hit } }
        return close[0]
    }

    /// "Português", "Español"; with the country when there are two of it.
    static func name(_ code: String, region with: Bool) -> String {
        let base = parts(code).first ?? code
        if base == "zh" { return script(code) == "Hant" ? "繁體中文" : "简体中文" }
        let l = Locale(identifier: base)
        let plain = l.localizedString(forLanguageCode: base) ?? LanguageNames.name(code)
        let first = plain.prefix(1).uppercased(with: l) + plain.dropFirst()
        guard with, let r = region(code) ?? usual(code), let country = l.localizedString(forRegionCode: r) else { return first }
        return "\(first) (\(country))"
    }

    /// "Portuguese", for the owner.
    public static func plainName(_ code: String, locale: Locale = .current) -> String {
        locale.localizedString(forLanguageCode: parts(code).first ?? code) ?? LanguageNames.name(code, locale: locale)
    }

    /// The same to a reader; Chinese only in the same characters.
    static func same(_ a: String, _ b: String) -> Bool { LanguageNames.same(plain(a), plain(b)) }

    static func parts(_ code: String) -> [String] { code.replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init) }

    /// "pt_BR" as "pt-BR", and Norwegian under one name.
    private static func plain(_ code: String) -> String {
        var p = parts(code)
        if p.first == "no" { p[0] = "nb" }
        return p.joined(separator: "-")
    }

    private static func region(_ code: String) -> String? {
        parts(code).dropFirst().first { $0.count == 2 || $0.count == 3 && $0.allSatisfy(\.isNumber) }?.uppercased()
    }

    private static func full(_ code: String) -> Locale.Language { Locale.Language(identifier: Locale.Language(identifier: plain(code)).maximalIdentifier) }
    private static func usual(_ code: String) -> String? { full(code).region?.identifier }
    private static func script(_ code: String) -> String? { full(code).script?.identifier }

    /// The English the owner writes.
    private static func spelling(_ english: [String], _ phone: [String]) -> String? {
        let mine = phone.first { same($0, "en") }.flatMap(region) ?? "US"
        let british = !["US", "CA", "PH", "PR"].contains(mine)
        return english.sorted().first { (region($0) ?? "US" != "US") == british } ?? english.min()
    }
}

/// Who has which language, and whose half reads aloud. Kept between talks.
public struct InterpreterSetup: Codable, Equatable, Sendable {
    public private(set) var near: String?
    public private(set) var far: String?
    public var nearAloud: Bool
    public var farAloud: Bool
    /// the ones chosen last, newest first
    public private(set) var recent: [String]

    public init() { nearAloud = true; farAloud = true; recent = [] }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        near = try c.decodeIfPresent(String.self, forKey: .near)
        far = try c.decodeIfPresent(String.self, forKey: .far)
        nearAloud = try c.decodeIfPresent(Bool.self, forKey: .nearAloud) ?? true
        farAloud = try c.decodeIfPresent(Bool.self, forKey: .farAloud) ?? true
        recent = try c.decodeIfPresent([String].self, forKey: .recent) ?? []
    }

    public subscript(_ side: InterpreterSide) -> String? { side == .near ? near : far }
    public func aloud(_ side: InterpreterSide) -> Bool { side == .near ? nearAloud : farAloud }

    public mutating func setAloud(_ on: Bool, _ side: InterpreterSide) {
        if side == .near { nearAloud = on } else { farAloud = on }
    }

    /// Gives a side its language. When the other one has it, they swap.
    public mutating func choose(_ code: String, _ side: InterpreterSide) {
        let before = self[side]
        if let o = self[side.other], InterpreterLanguages.same(o, code) {
            put(before.flatMap { InterpreterLanguages.same($0, code) ? nil : $0 }, side.other)
        }
        put(code, side)
        recent.removeAll { $0 == code }
        recent.insert(code, at: 0)
        if recent.count > 6 { recent.removeLast(recent.count - 6) }
    }

    /// Fits it to what the phone has: the near side starts with the owner's own language.
    public mutating func fit(_ offered: [InterpreterLanguage], phone: [String]) {
        guard !offered.isEmpty else { return }
        for side in InterpreterSide.allCases {
            guard let code = self[side], !offered.contains(where: { $0.id == code }) else { continue }
            put(offered.first { InterpreterLanguages.same($0.id, code) }?.id, side)
        }
        guard near == nil else { return }
        let mine = phone.lazy.compactMap { p in offered.first { InterpreterLanguages.same($0.id, p) }?.id }.first
        if let mine, mine != far { near = mine }
    }

    /// The side's own first, then the ones chosen last, then the rest as they come.
    public func ordered(_ offered: [InterpreterLanguage], for side: InterpreterSide) -> [InterpreterLanguage] {
        let first = ([self[side]].compactMap { $0 } + recent).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let top = first.compactMap { c in offered.first { $0.id == c } }
        return top + offered.filter { !first.contains($0.id) }
    }

    private mutating func put(_ code: String?, _ side: InterpreterSide) { if side == .near { near = code } else { far = code } }
}

// MARK: - turns

/// Whose turn it is and what comes next. It's told what happens and answers with what to do.
/// Times are seconds on any clock that only goes forward.
public struct InterpreterTurns: Equatable, Sendable {
    /// One thing said.
    public struct Line: Identifiable, Equatable, Sendable {
        public let id: Int
        public let by: InterpreterSide
        public let from: String, to: String
        public let said: String
        public fileprivate(set) var translated: String?
        public fileprivate(set) var failed = false
        /// a call came in before it was translated: it's only shown
        fileprivate var quiet = false
    }

    public enum Mic: Equatable, Sendable {
        case off, opening(InterpreterSide), on(InterpreterSide)
        /// the last of what was said is being read
        case reading(InterpreterSide)

        public var side: InterpreterSide? {
            switch self {
            case .off: nil
            case .opening(let s), .on(let s), .reading(let s): s
            }
        }
    }

    public enum Order: Equatable, Sendable {
        /// open the microphone for this side, then `opened` or `failed`
        case listen(InterpreterSide)
        /// no more sound: read the rest, then `read`
        case finish
        /// stop listening; what was heard isn't wanted
        case drop
        case translate(Int)
        case say(Int)
        case hush
    }

    /// What a half shows: its own words small, the other's large in its language.
    public struct Shown: Identifiable, Equatable, Sendable {
        /// the line, also while it's still being said
        public let id: Int
        public let text: String
        public let large: Bool
        public let failed: Bool
    }

    /// A finger on the button for longer than this is holding it, and letting go ends the turn.
    public static let hold = 0.5
    /// Nothing said for this long, and the turn ends by itself.
    public static let patience = 8.0
    /// The other's tap this soon after the first was meant to be the first.
    static let tie = 0.5

    public private(set) var lines: [Line] = []
    public private(set) var mic = Mic.off
    /// the line that's being read aloud
    public private(set) var saying: Int?
    /// what's been heard of this turn so far
    public private(set) var live = ""

    private var next: InterpreterSide?
    private var finger: InterpreterSide?
    private var down = 0.0, since = 0.0, changed = 0.0
    private var count = 0

    public init() {}

    public var isEmpty: Bool { lines.isEmpty }

    // MARK: the buttons

    public mutating func press(_ side: InterpreterSide, at t: Double) -> [Order] {
        guard finger == nil || finger == side else { return [] }   // the other one is being held
        if let s = mic.side, s != side, isEarly(t) { return [] }
        finger = side
        down = t
        switch mic {
        case .off: return open(side, t)
        case .opening(let s):
            guard s == side else { return [.drop] + open(side, t) }
            if isEarly(t) { return [] }
            mic = .off
            return [.drop]
        case .on(let s):
            if s != side { next = side } else if isEarly(t) { return [] }
            return finish()
        case .reading:
            next = side
            return []
        }
    }

    public mutating func release(_ side: InterpreterSide, at t: Double) -> [Order] {
        guard finger == side else { return [] }
        finger = nil
        guard t - down >= Self.hold else { return [] }
        if next == side { next = nil; return [] }
        switch mic {
        case .opening(side): mic = .off; return [.drop]
        case .on(side): return finish()
        default: return []
        }
    }

    /// The side's button went away under the finger: nobody holds it now, and it isn't next.
    public mutating func left(_ side: InterpreterSide) {
        if finger == side { finger = nil }
        if next == side { next = nil }
    }

    private func isEarly(_ t: Double) -> Bool {
        if case .reading = mic { return false }
        return t - since < Self.tie && live.isEmpty
    }

    private mutating func open(_ side: InterpreterSide, _ t: Double) -> [Order] {
        mic = .opening(side)
        since = t
        live = ""
        next = nil
        return hushed() + [.listen(side)]
    }

    private mutating func finish() -> [Order] {
        guard case .on(let s) = mic else { return [] }
        mic = .reading(s)
        return [.finish]
    }

    private mutating func hushed() -> [Order] {
        guard saying != nil else { return [] }
        saying = nil
        return [.hush]
    }

    // MARK: listening

    public mutating func opened(at t: Double) {
        guard case .opening(let s) = mic else { return }
        mic = .on(s)
        since = t
        changed = t
    }

    /// The microphone or the recognizer wouldn't.
    public mutating func failed() {
        mic = .off
        next = nil
        live = ""
    }

    public mutating func heard(_ text: String, at t: Double) {
        guard case .on = mic else { return }
        if !Dictated.sameWords(text, live) { changed = t }
        live = Self.tidy(text)
    }

    /// Everything that was said this turn, from the recognizer: after `finish`, or because it
    /// stopped by itself.
    public mutating func read(_ text: String, from: String, to: String, at t: Double) -> [Order] {
        switch mic {
        case .on(let s), .reading(let s):
            let new = take(text, s, from, to)
            guard let n = next else { return new }
            return new + open(n, t)
        default: return []
        }
    }

    private mutating func take(_ text: String, _ side: InterpreterSide, _ from: String, _ to: String, quiet: Bool = false) -> [Order] {
        mic = .off
        live = ""
        let said = Self.tidy(text)
        guard said.contains(where: { $0.isLetter || $0.isNumber }) else { return [] }
        lines.append(Line(id: count, by: side, from: from, to: to, said: said, quiet: quiet))
        count += 1
        return [.translate(count - 1)]
    }

    /// A few times a second: silence ends a turn, unless the button is being held.
    public mutating func tick(at t: Double) -> [Order] {
        guard case .on(let s) = mic, finger != s else { return [] }
        if live.isEmpty { return t - since >= Self.patience ? finish() : [] }
        return t - changed >= Self.pause(after: live) ? finish() : []
    }

    /// Someone looking for a word gets longer than someone who has finished a sentence.
    static func pause(after s: String) -> Double {
        guard let c = s.last(where: { !"\"”’»」』)] ".contains($0) }) else { return 2.2 }
        return ".!?…。！？؟।".contains(c) ? 1.5 : 2.2
    }

    private static func tidy(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    // MARK: translating and reading aloud

    /// `aloud`: the half it's for reads aloud.
    public mutating func translated(_ id: Int, _ text: String, aloud: Bool) -> [Order] {
        guard let i = lines.firstIndex(where: { $0.id == id }) else { return [] }
        lines[i].translated = text
        lines[i].failed = false
        // someone's talking, or about to: it's only shown
        guard aloud, !lines[i].quiet, mic == .off, saying == nil, id == lines.last?.id else { return [] }
        saying = id
        return [.say(id)]
    }

    public mutating func untranslated(_ id: Int) {
        guard let i = lines.firstIndex(where: { $0.id == id }) else { return }
        lines[i].failed = true
    }

    /// Tapped: translated again when that went wrong, or read aloud again.
    public mutating func tapped(_ id: Int) -> [Order] {
        guard let i = lines.firstIndex(where: { $0.id == id }) else { return [] }
        if lines[i].failed { lines[i].failed = false; return [.translate(id)] }
        guard lines[i].translated != nil, mic == .off else { return [] }
        let same = saying == id, stop = hushed()
        if same { return stop }
        saying = id
        return stop + [.say(id)]
    }

    public mutating func said() { saying = nil }
    /// Reading aloud was turned off on the half that's being read to.
    public mutating func hush() -> [Order] { hushed() }

    // MARK: stopping

    /// A call, or another app in front: the microphone and the voice are gone. The words heard
    /// so far count, but nothing's read aloud when they're translated.
    public mutating func stop(from: (InterpreterSide) -> String, to: (InterpreterSide) -> String) -> [Order] {
        next = nil
        finger = nil
        var out = hushed()
        for i in lines.indices where lines[i].translated == nil { lines[i].quiet = true }
        switch mic {
        case .off: break
        case .opening: mic = .off; out.append(.drop)
        case .on(let s), .reading(let s): out += [.drop] + take(live, s, from(s), to(s), quiet: true)
        }
        return out
    }

    // MARK: on the halves

    public func shown(_ side: InterpreterSide) -> [Shown] {
        var out = lines.compactMap { l -> Shown? in
            if l.by == side { return Shown(id: l.id, text: l.said, large: false, failed: l.failed) }
            return l.translated.map { Shown(id: l.id, text: $0, large: true, failed: false) }
        }
        if mic.side == side, !live.isEmpty { out.append(Shown(id: count, text: live, large: false, failed: false)) }
        return out
    }
}

/// What a recognizer has heard: the pieces it's done with, and the last one, which may still change.
public struct HeardPieces: Equatable, Sendable {
    public private(set) var settled = ""
    private var open = ""

    public init() {}
    public var text: String { Self.join(settled, open) }

    public mutating func add(_ piece: String, final: Bool) {
        if final { settled = Self.join(settled, piece); open = "" } else { open = piece }
    }

    /// With a space between them, where the language has any.
    static func join(_ a: String, _ b: String) -> String {
        guard let x = a.unicodeScalars.last, let y = b.unicodeScalars.first else { return a + b }
        func isTight(_ u: Unicode.Scalar) -> Bool { u.value >= 0x2E80 && !(0xAC00...0xD7AF).contains(u.value) || (0x0E00...0x0EFF).contains(u.value) }
        let spaced = CharacterSet.whitespacesAndNewlines.contains(x) || CharacterSet.whitespacesAndNewlines.contains(y)
        return spaced || isTight(x) || isTight(y) || ",.;:!?…".unicodeScalars.contains(y) ? a + b : a + " " + b
    }
}

/// A translation in the pieces it's said in.
public enum InterpreterVoice {
    /// The phone's English voices take a sentence at a time. A voice in another language gets it
    /// whole: cutting it up is made for English replies, and would drop the day from "3. Mai".
    public static func pieces(_ text: String, in voice: String) -> [String] {
        guard LanguageNames.same(voice, "en") else { return [text] }
        var cutter = SpeechCutter()
        let cut = cutter.take(text, final: true)
        return cut.isEmpty ? [text] : cut
    }
}

/// The talk as a chat keeps it.
public enum InterpreterLog {
    /// Each thing said after its language, and what it became under it.
    public static func markdown(_ lines: [InterpreterTurns.Line], name: (String) -> String) -> String {
        lines.map { l in "**\(name(l.from)):** \(l.said)" + (l.translated.map { "\n\n> \($0)" } ?? "") }.joined(separator: "\n\n")
    }
}

// MARK: - the two halves

/// Where the halves lie. The screen is halved across its long side, as the fold does it, and
/// the page is laid out standing up: when the window lies down, the whole page is turned.
public struct InterpreterHalves: Equatable, Sendable {
    public struct Edges: Equatable, Sendable {
        public var top, left, bottom, right: Double
        public init(top: Double = 0, left: Double = 0, bottom: Double = 0, right: Double = 0) {
            self.top = top; self.left = left; self.bottom = bottom; self.right = right
        }
    }

    /// The page, standing up.
    public let width: Double, height: Double
    /// Degrees it's turned by, clockwise.
    public let turn: Double
    /// What to keep clear of in each half, as the person sitting there sees it. The top is the fold.
    public let near: Edges, far: Edges

    /// `width`, `height` and `insets` are the window's. `leftDown`: lying down, the phone's own
    /// bottom is on the left. `swapped`: the near half is at the other end.
    public init(width: Double, height: Double, insets: Edges, leftDown: Bool = false, swapped: Bool = false) {
        let lies = width > height
        self.width = min(width, height)
        self.height = max(width, height)
        var i = insets, t = 0.0
        if lies, leftDown {
            t = 90
            i = Edges(top: insets.right, left: insets.top, bottom: insets.left, right: insets.bottom)
        } else if lies {
            t = -90
            i = Edges(top: insets.left, left: insets.bottom, bottom: insets.right, right: insets.top)
        }
        if swapped {
            t += 180
            i = Edges(top: i.bottom, left: i.right, bottom: i.top, right: i.left)
        }
        turn = t
        near = Edges(left: i.left, bottom: i.bottom, right: i.right)
        far = Edges(left: i.right, bottom: i.top, right: i.left)
    }

    /// How large the other's words are: long ones a little smaller, all of it smaller on a phone.
    public static func size(of text: String, width: Double) -> Double {
        let n = text.unicodeScalars.reduce(0) { $0 + ($1.value >= 0x2E80 ? 2 : 1) }   // Chinese and the like are twice as wide
        let step = n < 100 ? 0 : n < 220 ? 1 : 2
        return (width >= 560 ? [32, 27, 23] : [28, 24, 21])[step]
    }
}
