/*
 * MemoryUse.swift — which memories a reply leans on. The app knows which ones the model was
 * given; whether it did something with them shows in the reply: words of the memory that nobody
 * else had said, neither the user nor a page, a file or a tool. That can miss one, and says so
 * of none that it can't show: a word alone counts only when it's a name, or is said of the user.
 *
 * WordForms is what that and the skills (Skills.swift) compare words with.
 */

import Foundation

public extension Memories {
    /// The memories the last reply in `messages` leans on, of those that were given to the model.
    /// `prompt`: the system prompt it had; `also`: what else it read, like the text of attached files.
    static func used(_ given: [Remembered], in messages: [Message], prompt: String = "", also: [String] = []) -> [UUID] {
        guard !given.isEmpty, let asked = messages.lastIndex(where: { $0.role == .user }), asked + 1 < messages.count else { return [] }
        let own = given.map { WordForms.telling($0.text) }
        let lines = Set(given.map { line($0)[...] })
        let rest = prompt.split(separator: "\n").filter { !lines.contains($0) }.joined(separator: "\n")
        let said = messages[(asked + 1)...].map { $0.role == .assistant ? sentences(of: $0) : [] }
        var out: [UUID] = []
        for (m, words) in zip(given, own) where !words.isEmpty {
            // looked for first in the reply, which is short, and only then in all the rest
            guard said.contains(where: { $0.contains { s in words.contains { w in s.words.contains { WordForms.same($0.low, w.low) } } } }) else { continue }
            var known = [rest] + also
            for x in messages[...asked] where !(x.role == .assistant && x.memories?.contains(m.id) == true) { known.append(everything(x)) }
            var left = words.filter { w in !known.contains { WordForms.mentions(w.low, in: $0) } }
            for (x, sentences) in zip(messages[(asked + 1)...], said) {
                guard !left.isEmpty else { break }
                if x.role == .assistant {
                    if sentences.contains(where: { leans($0, on: left, of: words.count) }) { out.append(m.id); break }
                } else {   // what a tool found, the reply may have from there
                    let found = everything(x)
                    left.removeAll { WordForms.mentions($0.low, in: found) }
                }
            }
        }
        return out
    }

    // MARK: a sentence at a time

    internal struct Sentence {
        var words: [WordForms.Word]
        var low: String
        /// Asked of a tool, not told to the user.
        var isCall = false
        /// In a language where a capital says nothing (German).
        var capitals = false
        /// A title, With Capitals Like These.
        var isTitle = false
    }

    private static func leans(_ s: Sentence, on words: [WordForms.Word], of all: Int) -> Bool {
        let shared = words.filter { w in s.words.contains { WordForms.same($0.low, w.low) } }
        guard !shared.isEmpty else { return false }
        if shared.count >= 3 || shared.count == 2 && all <= 4 { return true }
        if s.isCall { return shared.contains { !WordForms.wellKnown.contains($0.low) } }
        for w in shared {
            let there = s.words.filter { WordForms.same($0.low, w.low) }
            if !s.capitals, !WordForms.wellKnown.contains(w.low), w.isCapital, there.contains(where: { $0.isCapital && (w.at > 0 || $0.at > 0 && !s.isTitle) }) { return true }
            if there.contains(where: { s.words[max(0, $0.at - 3)..<$0.at].contains { yours.contains($0.low) } }) { return true }
        }
        return aboutYou.contains { s.low.contains($0) } && !conditions.contains { s.low.contains($0) }
    }

    /// "Your sister", in the languages people write to it in.
    private static let yours: Set<String> = ["your", "dein", "deine", "deiner", "deinem", "deinen", "deines", "ton", "tes", "votre", "vos", "tus", "tuo", "tua", "tuoi", "tue", "jouw", "tu"]
    private static let aboutYou = [" you're ", " you are ", " you've ", " you mentioned ", " you said ", " you told ", " you like ", " you love ", " you enjoy ", " you prefer ", " you hate ", " you avoid ", " you live ", " you work ",
                                   " you don't eat ", " you don't like ", " you don't drink ", " you can't eat ", " you can't have ", " you cannot eat ", " you cannot have ", " since you ", " because you ", " for you as ", " knowing you ",
                                   " du bist ", " du hast ", " du magst ", " du liebst ", " da du ", " weil du ", " tu es ", " tu aimes ", " vous êtes ", " vous aimez ", " te gusta ", " eres ", " ti piace ", " je houdt ", " omdat je "]
    private static let conditions = [" if you", " whether you", " unless you", " wenn du ", " falls du ", " si tu ", " si vous ", " se ti ", " als je "]

    private static func sentences(of m: Message) -> [Sentence] {
        var out: [Sentence] = [], fenced = false, plain = ""
        for l in m.text.split(separator: "\n") {
            if l.drop(while: \.isWhitespace).hasPrefix("```") { fenced.toggle(); continue }
            if !fenced { plain += l + "\n" }
        }
        for s in plain.split(whereSeparator: { ".!?\n。！？".contains($0) }) {
            let w = WordForms.words(s)
            if !w.isEmpty { out.append(Sentence(words: w, low: low(s))) }
        }
        let inside = out.flatMap { $0.words.dropFirst() }
        let many = inside.count >= 12 && inside.filter(\.isCapital).count * 6 > inside.count
        for i in out.indices {
            out[i].capitals = many
            out[i].isTitle = out[i].words.dropFirst().allSatisfy { $0.isCapital || WordForms.light.contains($0.low) || $0.low.count < 3 }
        }
        // what it asked a tool, when that's a few words and not a page it wrote
        for c in m.toolCalls where c.argumentsJSON.count <= 200 {
            let w = WordForms.words(c.argumentsJSON[...])
            if !w.isEmpty { out.append(Sentence(words: w, low: "", isCall: true)) }
        }
        return out
    }

    private static func low(_ s: Substring) -> String {
        " " + s.lowercased().replacingOccurrences(of: "’", with: "'").split { !$0.isLetter && !$0.isNumber && $0 != "'" }.joined(separator: " ") + " "
    }

    /// All there is to read in a message.
    private static func everything(_ m: Message) -> String {
        (m.parts.compactMap { p -> String? in
            switch p {
            case .text(let t): t
            case .toolResult(let r): r.content
            case .attachment(let a), .generatedImage(let a): a.displayName
            case .artifact(_, let title): title
            case .toolCall, .reasoning: nil
            }
        }).joined(separator: "\n")
    }
}

/// Words, and whether two of them are one word in two forms.
public enum WordForms {
    public struct Word: Hashable, Sendable {
        /// Without accents and capitals.
        public var low: String
        public var isCapital: Bool
        /// Which word of its text it is.
        public var at: Int
    }

    public static func words(_ s: Substring) -> [Word] {
        var out: [Word] = []
        for p in s.replacingOccurrences(of: "’", with: "'").split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }) {
            // "Ida's" is Ida
            let bare = p.split(separator: "'").first ?? p
            if bare.unicodeScalars.contains(where: { $0.value >= 0x2E80 && !(0xAC00...0xD7AF).contains($0.value) }) {
                for r in runs(bare) { out.append(Word(low: r, isCapital: false, at: out.count)) }
            } else { out.append(Word(low: fold(bare), isCapital: bare.first?.isUppercase == true, at: out.count)) }
        }
        return out
    }

    /// The words of it that say what it's about.
    public static func telling(_ text: String) -> [Word] {
        var seen: Set<String> = []
        return words(text[...]).filter { w in
            let short = w.low.count == 2 && w.isCapital && w.at > 0 && w.low.first?.isLetter == true
            let far = w.low.unicodeScalars.contains { $0.value >= 0x2E80 }
            return (w.low.count > 2 || short || far) && w.low.contains(where: \.isLetter) && !light.contains(w.low) && seen.insert(w.low).inserted
        }
    }

    static func fold(_ s: some StringProtocol) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased() }

    /// Japanese and Chinese have no spaces: runs of characters that carry meaning stand for words.
    private static func runs(_ s: Substring) -> [String] {
        var out: [String] = [], now = "", kind = 0
        func end() { if now.count >= 2 { out.append(now) }; now = "" }
        for c in s {
            let v = c.unicodeScalars.first?.value ?? 0
            let k = (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) ? 1 : (0x30A0...0x30FF).contains(v) ? 2 : 0
            if k != kind { end(); kind = k }
            if k > 0 { now.append(c) }
        }
        end()
        return out
    }

    private static let endings: Set<String> = ["", "s", "es", "e", "ed", "d", "er", "ers", "r", "or", "ors", "ing", "ings", "ic", "ics", "y", "ies", "n", "en", "in", "innen", "ern", "te", "ns"]

    /// "Nurse" and "nurses", "allergy" and "allergic".
    public static func same(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let shared = zip(a, b).prefix { $0 == $1 }.count
        let x = String(a.dropFirst(shared)), y = String(b.dropFirst(shared))
        if shared >= 4 { return endings.contains(x) && endings.contains(y) }
        return shared == 3 && (x.isEmpty && y == "s" || y.isEmpty && x == "s")
    }

    /// Whether a word is in a text, in one form or another.
    public static func mentions(_ w: String, in text: String) -> Bool {
        let far = w.unicodeScalars.contains { $0.value >= 0x2E80 }
        if far { return text.contains(w) }
        let start = w.count <= 3 ? w : String(w.prefix(max(3, w.count - 4)))
        var from = text.startIndex
        while let r = text.range(of: start, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex) {
            if r.lowerBound == text.startIndex || !text[text.index(before: r.lowerBound)].isLetter,
               same(fold(text[r.lowerBound...].prefix { $0.isLetter || $0.isNumber }), w) { return true }
            from = r.upperBound
        }
        return false
    }

    /// Written with a capital by everyone, so nobody has to remember them.
    static let wellKnown: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january", "february", "march", "april", "june", "july", "august", "september", "october", "november", "december",
                                         "english", "german", "french", "spanish", "italian", "dutch", "portuguese", "chinese", "japanese", "american", "british", "european", "europe", "america", "python", "javascript", "typescript", "swift", "java", "rust",
                                         "excel", "word", "google", "apple", "microsoft", "iphone", "ipad", "mac", "windows", "linux", "android", "internet", "github", "youtube", "christmas", "easter", "god", "pdf", "usa", "app", "api"]

    /// Words that are in every other sentence, or in every other memory.
    static let light: Set<String> = Set("""
    the and for with has had have her his him she they them their you your from into onto that this these those than then there here not never always often sometimes usually mostly every each any all some none
    are was were been being can could will would should shall may might must does did doing done what when where which who whom whose why how about after again also because before between both but down during few
    get gets got getting give gives gave given keep keeps kept let lets make makes made making put puts say says said see sees seen set take takes took taking tell tells told use uses used using
    like likes liked love loves loved hate hates prefer prefers want wants wanted need needs needed enjoy enjoys know knows learn learns learning try tries trying plan plans planned planning start starts started starting stop
    live lives living work works worked working home house job day days week weeks month months year years time times today tomorrow yesterday morning evening night
    good great best better bad new old big small large long short high low more most less least lot lots much many very really quite just only still even well own other another same next last first second
    one two three four five six seven eight nine ten thing things something anything nothing everything someone people person man woman user users name names named called way ways kind part place
    answer answers reply replies question questions sentence sentences word words list lists write writes writing written read reads reading talk talks think thinks eat eats eating play plays playing going goes went come comes look looks looking
    der die das den dem des ein eine einen einem einer und oder ist sind war hat haben mit von fur auf aus nicht kein keine auch mag liebt wohnt lebt arbeitet als bei zum zur sich sein seine ihre ihr sehr gern gerne immer nie oft heute morgen tag tage jahr jahre isst neue neuen
    les une est sont avec pour dans sur pas aime habite travaille son ses elle ils mais plus tres que qui los las una con por para vive trabaja gusta sus pero muy het een van met niet woont werkt houdt che con non per vive lavora
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}
