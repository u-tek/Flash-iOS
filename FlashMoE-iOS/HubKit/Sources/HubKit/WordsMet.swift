/*
 * WordsMet.swift — where the learner met a word: in a chat, a story, on a sign. From a sealed chat or the journal only
 * that it was there is kept, never the sentence.
 */

import Foundation

public struct WordsMet: Codable, Hashable, Sendable {
    /// Open: a page may have another place.
    public struct Place: RawRepresentable, Hashable, Codable, Sendable, ExpressibleByStringLiteral {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(stringLiteral value: String) { rawValue = value }
        public init(from d: Decoder) throws { rawValue = try d.singleValueContainer().decode(String.self) }
        public func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(rawValue) }
        public static let chat: Self = "chat"
        public static let story: Self = "story"
        public static let talk: Self = "talk"
        /// Something a photo was taken of: a sign, a menu.
        public static let sign: Self = "sign"
        public static let page: Self = "page"
    }
    public var place: Place
    public var at: Date
    /// The chat or the story, to go back to it, and to forget with it.
    public var of: String
    /// The sentence it stood in. Empty: it isn't kept.
    public var sentence: String

    /// `isPrivate`: a sealed chat, the journal, a companion.
    public init(_ place: Place, of: String = "", sentence: String = "", isPrivate: Bool, at: Date = Date()) {
        self.place = place; self.at = at
        self.of = isPrivate ? "" : of
        self.sentence = isPrivate ? "" : String(sentence.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        place = try c.decode(Place.self, forKey: .place)
        at = c.or(.at, .distantPast); of = c.or(.of, ""); sentence = c.or(.sentence, "")
    }
}

public extension WordsMet {
    /// The sentence of a text a word stands in.
    static func sentence(_ word: String, in text: String) -> String {
        let w = LanguageText.fold(word)
        return Sentences.split(text).first { LanguageText.fold($0).contains(w) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}
