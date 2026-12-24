/*
 * CompanionChoices.swift — what can be picked while making a companion, in the order it's shown,
 * and what follows from the picks: what they're up to at some hour, their first words, and
 * someone made up at random.
 */

import Foundation

public enum CompanionChoices {
    public struct Colour: Hashable, Sendable { public let name: String; public let hex: UInt32 }

    public static let kinds = ["Woman", "Man", "Androgynous"]
    public static let traits = ["Warm", "Playful", "Dry", "Blunt", "Calm", "Curious", "Shy", "Romantic", "Confident", "Nerdy", "Protective", "Chaotic"]
    public static let bonds = ["Friends", "Partners", "Just met", "Old friends", "Mentor", "Rivals"]
    public static let into = ["Cooking", "Films", "Running", "Books", "Music", "Games", "Art", "Travel", "Science", "Fashion", "Football", "Plants"]

    // their portrait
    public static let hairColours = colours([("Black", 0x16141A), ("Dark brown", 0x3B2620), ("Chestnut", 0x6E4028), ("Copper", 0xB4532A),
                                             ("Blonde", 0xD9B071), ("Platinum", 0xECE3D2), ("Grey", 0x9C9CA4), ("Blue", 0x3E63C9)])
    public static let hairLengths = ["Shaved", "Short", "Shoulder", "Long"]
    public static let curls = ["Straight", "Wavy", "Curly", "Coily"]
    public static let builds = ["Slim", "Average", "Athletic", "Full"]
    public static let eyes = colours([("Dark", 0x221714), ("Brown", 0x5B3820), ("Hazel", 0x8A6A35), ("Green", 0x4F7A52), ("Blue", 0x4F7FB5), ("Grey", 0x8A96A0)])
    public static let skins = colours([("Porcelain", 0xF5DDCF), ("Light", 0xEBC4A9), ("Beige", 0xDDAE88), ("Olive", 0xC5976B),
                                       ("Tan", 0xAC7A50), ("Brown", 0x87573A), ("Deep", 0x5E3A28), ("Ebony", 0x3B2419)])
    public static let extras = ["Freckles", "Glasses", "Earrings", "Beard", "Moustache", "Dimples", "Tattoos", "Make-up"]
    public static let clothes = ["Shirt", "T-shirt", "Knitwear", "Suit", "Dress", "Leather jacket", "Coat", "Sportswear"]
    public static let places = ["Studio", "Home", "Café", "City", "Beach", "Forest", "Plain"]
    public static let styles = ["Phone photo", "Film", "Studio light", "Black and white", "Painted", "Drawn"]

    // their photos
    public static let photoKinds = ["Selfie", "Mirror", "By a friend", "Self-timer"]
    public static let photoClothes = ["Everyday", "Dressed up", "Workwear", "Sportswear", "Knitwear", "Streetwear"]
    public static let photoPlaces = ["Home", "Work", "Café", "City", "Outdoors", "Travelling"]
    public static let lights = ["Daylight", "Golden hour", "Evening", "Flash"]

    // the checklist when a photo is asked for
    public static let askKinds = ["Selfie", "Mirror", "Full length", "Across the table"]
    public static let askClothes = ["Everyday", "Dressed up", "Leather jacket", "Sportswear", "Knitwear", "Same as last time"]
    public static let askPlaces = ["Home", "Work", "Café", "City", "Beach", "Forest"]
    public static let askMoods = ["Relaxed", "Laughing", "Cheeky", "Serious", "Sleepy"]
    public static let askExtras = ["Coffee", "Glasses", "Pet", "Messy hair", "Black and white"]

    private static func colours(_ a: [(String, UInt32)]) -> [Colour] { a.map { Colour(name: $0.0, hex: $0.1) } }

    /// A pick in words a picture model follows better than its name.
    static func said(_ pick: String) -> String {
        let p = pick.lowercased()
        return ["phone photo": "Candid phone photo", "film": "35mm film photo", "studio light": "Studio photo, soft key light", "black and white": "Black and white photo",
                "painted": "Oil painting", "drawn": "Pencil drawing", "plain": "plain grey background", "mirror": "mirror selfie, phone in hand",
                "by a friend": "photo taken by a friend", "self-timer": "self-timer photo from a table", "full length": "full length photo",
                "across the table": "photo taken from across the table", "everyday": "everyday clothes", "city": "city street",
                "outdoors": "outdoors in nature", "travelling": "somewhere on a trip"][p] ?? p
    }

    static let firstNames = ["Mara", "Theo", "June", "Noor", "Ines", "Sam", "Vera", "Kit", "Ada", "Felix", "Rosa", "Milo", "Thea", "Omar", "Lena", "Jonas", "Priya", "Hugo"]
    static let works = ["Potter", "Architect", "Bookseller", "Nurse", "Chef", "Carpenter", "Teacher", "Photographer", "Florist", "Marine biologist", "Bike mechanic", "Translator"]
    static let cities = ["Lisbon", "Copenhagen", "Melbourne", "Kyoto", "Glasgow", "Montreal", "Valencia", "Cape Town", "Ljubljana", "Oaxaca"]

    /// Fills everything in at random. A name that's there stays.
    public static func surprise<G: RandomNumberGenerator>(_ c: Companion, using g: inout G) -> Companion {
        var c = c
        func one(_ a: [String]) -> String { a.randomElement(using: &g) ?? a[0] }
        func some(_ a: [String], _ n: ClosedRange<Int>) -> [String] {
            let pick = Set(a.shuffled(using: &g).prefix(Int.random(in: n, using: &g)))
            return a.filter(pick.contains)
        }
        if c.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { c.name = one(firstNames) }
        c.setAge(Int.random(in: 24...58, using: &g))
        c.traits = some(traits, 2...3); c.into = some(into, 2...4); c.bond = one(["Friends", "Just met", "Old friends"])
        c.work = one(works); c.city = one(cities)
        c.texting.length = Texting.Length.allCases.randomElement(using: &g) ?? .short
        c.texting.emoji = [.never, .seldom, .often].randomElement(using: &g) ?? .seldom
        c.texting.disagreesOpenly = Bool.random(using: &g)
        var p = Portrait()
        p.kind = one(kinds).lowercased(); p.build = one(builds).lowercased()
        p.hairColour = one(hairColours.dropLast().map(\.name)).lowercased(); p.hairLength = one(hairLengths).lowercased(); p.hairCurl = one(curls).lowercased()
        p.eyes = one(eyes.map(\.name)).lowercased(); p.skin = one(skins.map(\.name)).lowercased()
        p.extras = some(p.kind == "man" ? extras.filter { $0 != "Make-up" } : extras.filter { !["Beard", "Moustache"].contains($0) }, 0...2).map { $0.lowercased() }
        p.clothes = one(clothes.filter { p.kind != "man" || $0 != "Dress" }).lowercased(); p.place = one(places).lowercased()
        p.seed = Int.random(in: 1...999_999, using: &g)
        c.portrait = p
        c.photos.takenAs = some(photoKinds, 1...2).map { $0.lowercased() }; c.photos.wears = some(photoClothes, 1...2).map { $0.lowercased() }
        c.photos.places = some(photoPlaces, 1...3).map { $0.lowercased() }; c.photos.light = one(lights).lowercased()
        return c
    }
}

public extension Companion {
    /// What they're up to, for under their name. It follows the hour, what they do and what they're into,
    /// and stays the same for the whole hour block of a day.
    func doing(at now: Date, calendar: Calendar = .current) -> String {
        let h = calendar.component(.hour, from: now), day = calendar.ordinality(of: .day, in: .era, for: now) ?? 0
        let free = calendar.isDateInWeekend(now) || (work ?? "").isEmpty
        var salt = day
        for u in id.uuidString.unicodeScalars { salt = (salt * 31 + Int(u.value)) % 100_003 }
        let does = ["Cooking": "Cooking", "Films": "Watching a film", "Running": "Out running", "Books": "Reading", "Music": "Listening to music", "Games": "Playing a game",
                    "Art": "Drawing", "Travel": "Planning a trip", "Science": "Reading", "Fashion": "Mending a coat", "Football": "Watching football", "Plants": "Watering the plants"]
        func likes(_ n: Int) -> String { into.isEmpty ? "At home" : does[into[(salt + n) % into.count]] ?? "At home" }
        switch h {
        case 0..<7: return "Asleep"
        case 7..<9: return "Having coffee"
        case 9..<12, 13..<17: return free ? likes(h < 12 ? 0 : 1) : "At work"
        case 12: return "At lunch"
        case 17..<19: return "Out for a walk"
        case 19..<22: return likes(2)
        default: return "Winding down"
        }
    }

    /// The first thing they say, when the two have just met.
    func hello(at now: Date, calendar: Calendar = .current) -> String {
        let h = calendar.component(.hour, from: now)
        let rest = switch h {
        case 5..<11: "I was about to make coffee, talk to me while I do."
        case 11..<17: "Good timing, I needed a break. How’s your day?"
        case 17..<22: "Just got in. How was your day?"
        default: "Can’t sleep either?"
        }
        return "Hey, I’m \(name). \(rest)"
    }
}
