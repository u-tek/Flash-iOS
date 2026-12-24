/*
 * PhotoWords.swift — a companion's portrait and photos in whole sentences.
 *
 * Picture models follow a description better than a list of words, and draw what isn't said the
 * same way every time. So each photo says who took it and from where, what they're doing, what
 * exactly they wear, their face, the place and the light. What the user leaves open is picked
 * from the photo's seed. The person is described as in the portrait that's shown, not as the
 * picks are now.
 */

import Foundation

/// The same picks for the same seed.
struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func one(_ a: [String]) -> String { a.randomElement(using: &self) ?? "" }
}

/// She, he or they, with the verb that goes with it.
struct Pronoun {
    let they: String, them: String, their: String, are: String, plural: Bool
    init(_ kind: String) {
        switch kind.lowercased() {
        case "woman": (they, them, their, are, plural) = ("she", "her", "her", "is", false)
        case "man": (they, them, their, are, plural) = ("he", "him", "his", "is", false)
        default: (they, them, their, are, plural) = ("they", "them", "their", "are", true)
        }
    }
    var They: String { they.prefix(1).uppercased() + they.dropFirst() }
    func does(_ verb: String) -> String { plural ? verb : verb + "s" }
    /// A companion writes "I'm in my kitchen"; the picture model is told about her.
    func third(_ t: String) -> String {
        var s = t.replacingOccurrences(of: "’", with: "'")
        func r(_ a: String, _ b: String) { s = s.replacingOccurrences(of: a, with: b, options: .regularExpression) }
        r(#"\b[Ii]('m| am)\b"#, "\(they) \(are)"); r(#"\b[Ii]('ve got|'ve| have)\b"#, "\(they) \(plural ? "have" : "has")")
        r(#"\bI (wear|hold|sit|stand|lean|look|smile|walk|drink|read|cook|eat|wait|work|take|make|sip|laugh|rest|point|wave)\b"#, "\(they) $1\(plural ? "" : "s")")
        r(#"\b[Mm]yself\b"#, plural ? "themselves" : them == "him" ? "himself" : "herself"); r(#"\b[Mm]y\b"#, their); r(#"\b[Mm]e\b"#, them); r(#"\bI\b"#, they)
        // every sentence starts with a capital again
        var out = "", start = true
        for c in s { if start, c.isLetter { out += c.uppercased(); start = false } else { out.append(c); if ".!?".contains(c) { start = true } else if !c.isWhitespace { start = false } } }
        return out
    }
    /// "{their} hands" → "her hands"
    func fill(_ t: String) -> String {
        t.replacingOccurrences(of: "{they}", with: they).replacingOccurrences(of: "{They}", with: They).replacingOccurrences(of: "{them}", with: them)
            .replacingOccurrences(of: "{their}", with: their).replacingOccurrences(of: "{are}", with: are)
    }
}

func listed(_ a: [String]) -> String {
    a.count < 2 ? a.first ?? "" : a.dropLast().joined(separator: ", ") + " and " + a[a.count - 1]
}

// MARK: - Who

extension Portrait {
    /// The person in a sentence, without clothes, place or light.
    public func person(age: Int) -> String {
        let years = max(Companion.youngest, age)
        let mine = own?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let k = mine.isEmpty ? kind.lowercased() : Self.kind(in: mine) ?? kind.lowercased()
        let who = ["woman", "man"].contains(k) ? k : "androgynous person"
        var has: [String]
        if mine.isEmpty {
            let said = Self.features(in: words)
            let hair = hairLength.lowercased() == "shaved" ? "a shaved head"
                : ([hairLength, hairCurl].filter { !$0.isEmpty }.map { $0.lowercased() == "shoulder" ? "shoulder-length" : $0.lowercased() } + [hairColour.lowercased()]).joined(separator: ", ") + " hair"
            has = [hair, "\(eyes.lowercased()) eyes", "\(skin.lowercased()) skin"]
            // what was typed for the portrait comes after the picks, and wins
            for s in said { if let last = s.split(separator: " ").last, let i = has.firstIndex(where: { $0.hasSuffix(" \(last)") && ["hair", "eyes", "skin"].contains(last) }) { has[i] = s } else { has.append(s) } }
            has += extras.map { ["earrings": "small earrings", "beard": "a short beard", "moustache": "a moustache", "tattoos": "tattoos on the arms", "make-up": "light make-up"][$0.lowercased()] ?? $0.lowercased() }.filter { !has.contains($0) }
        } else {
            has = Self.features(in: mine)
        }
        let b = mine.isEmpty && !build.isEmpty && build.lowercased() != "average" ? build.lowercased() + " " : ""
        return "\(b.isEmpty ? Self.article(years) : b.hasPrefix("a") ? "an" : "a") \(b)\(years)-year-old \(who)" + (has.isEmpty ? "" : " with \(listed(has))")
    }

    static func article(_ n: Int) -> String { n == 18 || (80...89).contains(n) ? "an" : "a" }

    static func kind(in own: String) -> String? {
        let w = Set(own.lowercased().components(separatedBy: CharacterSet.letters.inverted))
        if !w.isDisjoint(with: ["woman", "female", "lady", "she", "her"]) { return "woman" }
        if !w.isDisjoint(with: ["man", "male", "guy", "he", "his"]) { return "man" }
        return nil
    }

    /// What someone's own words say about hair, eyes, skin and the like: "a woman with long red
    /// hair in a café" → "long red hair".
    static func features(in own: String) -> [String] {
        let looks: Set<String> = ["short", "long", "straight", "wavy", "curly", "coily", "thick", "thin", "messy", "shoulder-length", "dark", "light", "pale", "deep", "bright", "black", "brown", "blonde", "blond",
                                  "red", "copper", "ginger", "auburn", "chestnut", "silver", "grey", "gray", "white", "platinum", "blue", "green", "hazel", "olive", "tan", "warm", "soft", "big", "narrow"]
        let stops: Set<String> = ["with", "and", "a", "an", "the", "her", "his", "their", "has", "have", "having", "of", "in", "on", "to", "is", "are", "she", "he", "they", "woman", "man", "person", "make", "give", "but"]
        let alone = ["freckles": "freckles", "glasses": "glasses", "beard": "a beard", "moustache": "a moustache", "stubble": "stubble", "dimples": "dimples", "tattoos": "tattoos", "tattoo": "a tattoo",
                     "earrings": "earrings", "braids": "braids", "fringe": "a fringe", "bangs": "bangs", "ponytail": "a ponytail", "bald": "a bald head", "hijab": "a hijab", "turban": "a turban"]
        let words = own.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        func bare(_ w: String) -> String { w.trimmingCharacters(in: CharacterSet.alphanumerics.inverted) }
        var out: [String] = []
        for (i, raw) in words.enumerated() {
            let w = bare(raw)
            var found: String?
            if ["hair", "eyes", "skin", "piercing", "ring", "scar"].contains(w) {
                var before: [String] = []
                var j = i - 1
                while j >= 0, before.count < 4 {
                    let b = bare(words[j])
                    let ends = words[j].last.map { ".;:!?".contains($0) } == true || (words[j].hasSuffix(",") && !looks.contains(b))
                    if ends || stops.contains(b) || b.isEmpty { break }
                    before.insert(b, at: 0); j -= 1
                }
                // "her hair is copper red"
                if before.isEmpty, i + 2 < words.count, ["is", "are"].contains(bare(words[i + 1])) {
                    before = words[(i + 2)...].prefix(3).map(bare).prefix { looks.contains($0) }.map { $0 }
                }
                if !before.isEmpty { found = (["piercing", "ring", "scar"].contains(w) ? "a " : "") + (before + [w]).joined(separator: " ") }
            } else { found = alone[w] }
            if let found, !out.contains(found) { out.append(found) }
        }
        return Array(out.prefix(7))
    }

    /// The prompt as the user sees it.
    public func prompt(age: Int) -> String {
        if let o = own?.trimmingCharacters(in: .whitespacesAndNewlines), !o.isEmpty { return o }
        let p = Pronoun(kind)
        let drawn = ["painted", "drawn"].contains(style.lowercased())
        let made = ["phone photo": "A candid phone photo", "film": "A 35mm film photo with fine grain", "studio light": "A studio photo with one soft key light", "black and white": "A black and white photo",
                    "painted": "An oil painting with visible brush strokes", "drawn": "A detailed pencil drawing"][style.lowercased()] ?? "A \(style.lowercased())"
        let wears = ["shirt": "a loose cotton shirt with the top button open", "t-shirt": "a plain T-shirt", "knitwear": "a chunky knitted jumper", "suit": "a well-cut suit over a fine-knit top", "dress": "a simple long-sleeved dress",
                     "leather jacket": "a worn leather jacket over a T-shirt", "coat": "a long wool coat with a scarf", "sportswear": "a zipped running jacket"][clothes.lowercased()] ?? clothes.lowercased()
        let at = ["studio": "The background is a plain studio backdrop that fades into shadow", "home": "Behind {them} is a lived-in living room, softly out of focus", "café": "Behind {them} is a small café with wooden tables, softly out of focus",
                  "city": "Behind {them} is a city street with people and shop windows, softly out of focus", "beach": "Behind {them} are the sea and a wide beach, softly out of focus", "forest": "Behind {them} is a forest path between tall trees, softly out of focus",
                  "plain": "The background is one plain, soft grey"][place.lowercased()] ?? "The place is \(place.lowercased())"
        return p.fill("\(made) of \(person(age: age)), from the chest up. {They} \(p.does("wear")) \(wears) and \(p.does("look")) straight into the camera with a relaxed, open face. \(at). "
            + "\(light.prefix(1).uppercased() + light.dropFirst()) falls on one side of {their} face.\(drawn ? "" : " Natural skin with visible texture, sharp eyes.")\(words.isEmpty ? "" : " \(words).")")
    }
}

extension Companion {
    /// The picks behind the portrait that's shown: photos start from its face.
    var shownLook: Portrait { face.flatMap { looks[$0] } ?? portrait }
}

// MARK: - A photo

/// The checklist that opens when the user asks for a photo.
public struct PhotoAsk: Hashable, Sendable {
    public var takenAs: String, wearing: String, place: String, light: String
    public var mood: [String] = [], extras: [String] = []
    public var note = ""
    /// What's left open is picked from this.
    public var seed: UInt64 = .random(in: 1...UInt64.max)

    /// One of what they usually send, but not taken the way the last ones were.
    public init(_ s: PhotoStyle, hour: Int? = nil) {
        var d = Dice(state: seed)
        let kinds = s.takenAs.isEmpty ? ["selfie"] : s.takenAs, new = kinds.filter { k in !(s.recent ?? []).suffix(max(1, kinds.count / 2)).contains(k) }
        takenAs = d.one(new.isEmpty ? kinds : new)
        wearing = d.one(s.wears.isEmpty ? ["everyday"] : s.wears); place = d.one(s.places.isEmpty ? ["home"] : s.places); light = s.light
        if let h = hour, s.light == "daylight" { light = h >= 20 || h < 6 ? "evening" : h >= 17 ? "golden hour" : light }
    }

    /// A few words for it: what the chat remembers of the photo.
    public func short(_ written: String? = nil) -> String {
        if let w = written?.trimmingCharacters(in: .whitespacesAndNewlines), !w.isEmpty { return String(w.prefix(120)) }
        return ([takenAs, place, wearing] + mood).filter { !$0.isEmpty }.joined(separator: ", ")
    }

    public var isTall: Bool { ["full length", "full-length", "full body", "head to toe", "head to shoes"].contains { takenAs.lowercased().contains($0) } }

    /// Everything at random, from the lists and from what the user added to them.
    public mutating func shuffle(_ s: PhotoStyle) {
        func one(_ of: PhotoStyle.Group, _ all: [String], but now: String = "") -> String {
            let every = all.map { $0.lowercased() }.filter { $0 != "same as last time" } + s.added(of)
            return every.filter { $0 != now }.randomElement() ?? now
        }
        takenAs = one(.takenAs, CompanionChoices.askKinds, but: takenAs); wearing = one(.wearing, CompanionChoices.askClothes, but: wearing)
        place = one(.place, CompanionChoices.askPlaces, but: place); light = one(.light, CompanionChoices.lights)
        mood = [one(.mood, CompanionChoices.askMoods, but: mood.first ?? "")]
        extras = Int.random(in: 0..<3) == 0 ? [CompanionChoices.askExtras.randomElement()!.lowercased()] : []
        seed = .random(in: 1...UInt64.max)
    }

    /// What they wear, in full.
    public func outfit(for c: Companion) -> String {
        if wearing == "same as last time", let last = c.photos.last { return Self.clothes[last] == nil ? last : outfit(last, c) }
        return outfit(wearing == "same as last time" ? "everyday" : wearing, c)
    }

    private func outfit(_ pick: String, _ c: Companion) -> String {
        var d = Dice(state: seed ^ 0xC10)
        if pick == "dressed up" {
            switch c.shownLook.kind.lowercased() {
            case "woman": return d.one(["a dark green midi dress with long sleeves", "a black velvet blazer over a silk blouse and wide trousers", "a deep red wrap dress and small gold earrings"])
            case "man": return d.one(["a navy suit and a white shirt with an open collar", "a charcoal blazer over a black roll-neck", "a dark waistcoat over a pressed shirt with the sleeves rolled up"])
            default: return d.one(["a black tailored suit over a fine-knit top", "a midnight blue velvet blazer and pressed trousers", "a silk shirt buttoned to the collar and wide trousers"])
            }
        }
        return Self.clothes[pick].map { d.one($0) } ?? pick
    }

    private static let clothes: [String: [String]] = [
        "everyday": ["a faded grey sweatshirt and blue jeans", "a white T-shirt under an open checked shirt, and jeans", "a navy long-sleeved top and loose linen trousers", "an oversized oatmeal cardigan over a T-shirt, and jeans"],
        "workwear": ["a canvas work jacket over a T-shirt, a little dusty", "a denim apron over a shirt with rolled-up sleeves", "a dark overshirt with a pen in the pocket and sturdy trousers"],
        "sportswear": ["a loose running T-shirt, joggers and trainers", "a zipped running jacket, leggings and trainers", "a hooded training top and track trousers"],
        "knitwear": ["a chunky cream cable-knit jumper and jeans", "a rust-coloured roll-neck jumper", "a dark blue fisherman's jumper with the sleeves pushed up"],
        "streetwear": ["a boxy black hoodie, wide cargo trousers and white trainers", "a bomber jacket over a hooded top, and loose jeans", "a colourful vintage windbreaker and dark jeans"],
        "leather jacket": ["a worn black leather jacket over a white T-shirt, and jeans", "a brown leather jacket with a wool collar over a jumper"],
        "coat": ["a long camel wool coat with a thick scarf", "a navy duffle coat, buttoned up", "a yellow raincoat with the hood down"],
        "a dress": ["a long-sleeved floral dress", "a plain dark blue knee-length dress with a cardigan"], "a suit": ["a well-cut dark grey suit", "a navy suit over a fine-knit top"], "a coat": ["a long wool coat with a scarf"],
    ]

    private struct Place { let at: String, behind: String, doing: [String], indoors: Bool? }

    private static func at(_ place: String, _ c: Companion) -> Place {
        let work = c.work?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let city = c.city.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : " in \($0)" } ?? ""
        switch place.lowercased() {
        case "home": return Place(at: "at home", behind: "a lived-in room with a full bookshelf, a floor lamp and a plant", doing: ["sitting on the living room floor with {their} back against the sofa, a mug in both hands", "curled up in an armchair with an open book on {their} lap", "standing by the kitchen counter, chopping vegetables", "watering the plants on the windowsill", "sitting cross-legged on the sofa with headphones around {their} neck", "crouching in front of a shelf of records, pulling one out"], indoors: true)
        case "work": return Place(at: "at work", behind: work.isEmpty ? "a desk full of papers and a cork board" : "the place where {they} \(Pronoun(c.shownLook.kind).does("work")) as a \(work), with the tools of the job around", doing: work.isEmpty ? ["leaning over a desk full of papers, pencil in hand", "standing by a whiteboard, halfway through explaining something"] : ["in the middle of {their} work as a \(work), hands busy", "taking a short break from {their} work as a \(work), leaning on the bench"], indoors: true)
        case "café": return Place(at: "in a small café", behind: "wooden tables, a chalkboard menu and a steamed-up window", doing: ["sitting by the window with both hands around a cup", "stirring a coffee and laughing at something", "writing in a notebook next to a half-eaten slice of cake", "waiting at the counter, reading the menu"], indoors: true)
        case "city": return Place(at: "on a street\(city)", behind: "a busy street\(city) with shop windows, bicycles and people passing", doing: ["crossing the street with a bag over one shoulder", "leaning against a brick wall, waiting for someone", "looking into a bookshop window", "walking with {their} hands in {their} pockets"], indoors: false)
        case "outdoors": return Place(at: "outdoors", behind: "low hills, tall grass and a wide sky", doing: ["sitting on a dry stone wall above a valley", "walking along a path through tall grass", "tying a shoelace on a rock, looking up"], indoors: false)
        case "beach": return Place(at: "on a windy beach", behind: "grey-blue waves, wet sand and a few gulls", doing: ["walking along the waterline with {their} shoes in one hand", "sitting on a driftwood log, holding {their} hair out of {their} face", "skimming a stone over the water"], indoors: false)
        case "forest": return Place(at: "on a forest path", behind: "tall trees, ferns and light falling through the leaves", doing: ["walking between the trees with a small backpack", "sitting on a fallen trunk with a flask", "holding a branch aside and looking back"], indoors: false)
        case "kitchen": return Place(at: "in the kitchen", behind: "open shelves, hanging pans and a window over the sink", doing: ["stirring a steaming pot", "rolling out dough with flour on {their} hands", "tasting something from a wooden spoon"], indoors: true)
        case "park": return Place(at: "in a park", behind: "a lawn, old trees and people on benches", doing: ["sitting on a bench with a paper bag of pastries", "lying back on {their} elbows on a picnic blanket", "walking under the trees"], indoors: false)
        case "travelling": return Place(at: "on a trip", behind: "an old station with a departures board and suitcases", doing: ["leaning on a railing above an old harbour", "sitting on a suitcase on a platform, checking a paper map", "looking out of a train window at the hills"], indoors: false)
        default:   // the user's own words: "on a rooftop at night", "Paris", "greenhouse"
            let first = place.split(separator: " ").first.map(String.init) ?? "", low = first.lowercased()
            let at = ["in", "on", "at", "by", "near", "under", "inside", "outside", "next", "behind", "aboard", "beside", "between", "above", "along"].contains(low) ? place
                : ["a", "an", "the", "his", "her", "their", "my", "our"].contains(low) ? "at " + place
                : first.first?.isUppercase == true ? "in " + place : ("aeiou".contains(low.prefix(1)) ? "at an " : "at a ") + place
            return Place(at: at, behind: "", doing: ["taking a moment", "looking around", "laughing at something", "talking to someone"], indoors: nil)
        }
    }

    /// Everything in the photo but who it is. `written`: what the companion's model says it
    /// shows; what it leaves out is filled in.
    public func scene(for c: Companion, written: String? = nil) -> String {
        let s = parts(for: c, written: written)
        return [s.frame, s.shows, s.outfit, s.face, s.light, s.rest].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The same in pieces, for the user's computer, where the model's words come later.
    public func parts(for c: Companion, written: String? = nil) -> (frame: String, shows: String, outfit: String, face: String, light: String, rest: String) {
        var d = Dice(state: seed)
        let p = Pronoun(c.shownLook.kind), here = Self.at(place, c), said = p.third(Self.cleaned(written ?? ""))
        let low = said.lowercased()
        // the light may be in the user's own words for the place already
        let lit = said.isEmpty && here.indoors == nil ? place.lowercased() + " " + note.lowercased() : low + " " + note.lowercased()
        func says(_ words: String) -> Bool { low.range(of: #"\b(\#(words))"#, options: .regularExpression) != nil }
        let doing = d.one(here.doing), hand = d.one(["is waving at the camera", "pushes a strand of hair back", "holds a takeaway cup", "rests on the strap of a bag", "is tucked in a pocket", "holds up a book to show the cover"])
        let behind = !said.isEmpty ? "" : here.behind.isEmpty ? takenAs == "selfie" ? " {They} {are} \(here.at), and the place shows clearly behind {them}." : " The place shows clearly behind {them}." : " Behind {them}\(takenAs == "selfie" ? ", \(here.at)" : ""): \(here.behind)."
        var frame: String, shows = said.isEmpty ? "" : said.prefix(1).uppercased() + said.dropFirst() + (said.hasSuffix(".") ? "" : ".")
        switch takenAs {
        case "selfie":
            frame = "It is a selfie from the front camera, held in one hand at arm's length and a little above the eyes, so {their} head and shoulders fill the frame at a slight angle. Only the shoulder and upper arm on that side are in the picture."
                + (said.isEmpty ? " {Their} other hand \(hand)." : "") + behind
        case "mirror":
            frame = "It is a mirror photo: {they} \(p.does("hold")) the phone in one hand at chest height so {their} whole face can be seen, with the other hand \(d.one(["in a pocket", "on {their} hip", "holding a coat", "hanging loose"])), and {they} \(p.does("look")) at {their} own reflection. The mirror's frame is in the picture." + (said.isEmpty ? " The mirror is \(here.at)." : "")
        case "by a friend":
            frame = "A friend took it from a few steps away" + (said.isEmpty ? " \(here.at), while {they} {are} \(doing)." : ".") + " {They} \(p.does("look")) up at the camera." + behind
        case "self-timer":
            frame = "The phone stood on a shelf with the timer on, so the picture is level and a little wide" + (said.isEmpty ? ": {they} {are} \(here.at), \(doing)." : ".") + behind
        case "full length":
            frame = "It shows {them} from head to shoes, taken by someone a few metres away" + (said.isEmpty ? " \(here.at), while {they} {are} \(doing)." : ".") + behind
        case "across the table":
            frame = "It was taken by the person across a small table, at eye level: {their} elbows are on the table and {they} \(p.does("lean")) forward a little, listening." + (said.isEmpty ? " {They} {are} \(here.at)." : "") + behind
        case "candid":
            frame = "It is a candid shot, and {they} didn't notice the camera" + (said.isEmpty ? ": {they} {are} \(here.at), \(doing), with {their} eyes on that." : ".") + behind
        case "close-up":
            frame = "It is a close portrait by someone sitting next to {them}, from the shoulders up, with {their} face turned slightly to the side and {their} eyes on the camera." + (said.isEmpty ? " {They} {are} \(here.at)." : "") + behind
        default:   // the user's own words
            frame = "How the photo is taken: \(Self.sentence(takenAs))" + (said.isEmpty ? " {They} {are} \(here.at)." : "") + behind
        }
        let faces = ["relaxed": "a relaxed face and a quiet half smile", "laughing": "a real laugh, eyes nearly closed", "cheeky": "a cheeky grin with one eyebrow up", "serious": "a calm, serious look", "sleepy": "sleepy eyes and a soft smile", "smiling": "a warm smile"]
        let mine = mood.isEmpty ? [d.one(["a small, real smile", "a wide grin", "a thoughtful look", "a face caught mid-sentence", "a calm, open face"])] : mood.compactMap { faces[$0] }
        let looks = mood.filter { faces[$0] == nil }
        let face = says("smil|laugh|grin|serious|sleepy|frown|expression|cheeky|tired") ? "" : [mine.isEmpty ? "" : "{They} \(p.does("have").replacingOccurrences(of: "haves", with: "has")) \(listed(mine)).", looks.isEmpty ? "" : "{They} \(p.does("look")) \(listed(looks))."].filter { !$0.isEmpty }.joined(separator: " ")
        let wears = says("wear|jumper|sweater|shirt|t-shirt|tee|dress|jacket|coat|hoodie|cardigan|jeans|suit|blazer|apron|blouse|scarf|trousers|skirt|knit") ? "" : "{They} {are} wearing \(outfit(for: c))."
        let lights = ["daylight": here.indoors == nil ? "The daylight is soft and comes from one side." : here.indoors! ? "Soft daylight comes in from a window on one side and leaves the other side of the room darker." : "It is an overcast day with soft, even light and hardly any shadows.",
                      "golden hour": "The sun is low and golden and comes from the side, with long shadows and a warm edge of light on {their} hair.",
                      "evening": here.indoors == nil ? "It is evening, with a few warm lights and dark corners." : here.indoors! ? "It is evening, and one warm lamp lights the room while the corners stay dark." : "It is after dark, lit by street lamps and shop windows, with a little noise in the shadows.",
                      "flash": "The phone's flash is on: bright on {them}, with a hard shadow and a darker background."]
        let shine = lit.range(of: #"\b(light|sun|evening|night|dusk|dawn|morning|lamp|golden|flash|dark|candle|overcast|rain|snow)"#, options: .regularExpression) != nil ? "" : lights[light] ?? "The light is \(light)."
        let more = extras.map { ["coffee": "There is a cup of coffee in the picture.", "glasses": "{They} {are} wearing glasses.", "pet": "A small grey cat is right beside {them}.", "messy hair": "{Their} hair is messy.", "black and white": "The photo is black and white."][$0] ?? "With \($0)." }
        let own = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = (more + (own.isEmpty ? [] : [own.prefix(1).uppercased() + own.dropFirst() + (".!?".contains(own.last!) ? "" : ".")])).joined(separator: " ")
        func f(_ t: String) -> String { p.fill(t.replacingOccurrences(of: "{Their}", with: p.their.prefix(1).uppercased() + p.their.dropFirst())) }
        if !shows.isEmpty { shows = f(shows) }
        return (f(frame), shows, f(wears), f(face), f(shine), f(rest))
    }

    static func sentence(_ t: String) -> String { t.hasSuffix(".") ? t : t + "." }

    /// What a model wrote, without how it was taken: that's said in full elsewhere.
    static func cleaned(_ t: String) -> String {
        t.replacingOccurrences(of: #"(?i)\b(a |an |another |quick |cute )*(mirror |bathroom )?selfies?\b( of (me|myself))?\s*[,:–-]?\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-–\n"))
    }
}
