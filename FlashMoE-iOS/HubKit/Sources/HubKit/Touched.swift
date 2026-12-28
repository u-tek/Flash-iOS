/*
 * Touched.swift — something on the screen was held and something said about it ("smaller",
 * "why this number?"): whether that's a change to the app or a question, and how it's put to a
 * model.
 */

import Foundation

public enum Touched {
    /// Words for the app itself: how a thing looks, where it is, whether it's there.
    private static let looks: Set<String> = ["bigger", "smaller", "larger", "tiny", "huge", "hide", "remove", "gone", "away", "move", "colour", "color", "darker", "lighter", "brighter",
                                             "rounder", "round", "square", "corners", "bold", "bolder", "thinner", "font", "icon", "button", "background", "swap", "wider", "narrower",
                                             "higher", "lower", "taller", "spacing", "closer", "transparent", "border", "glow", "rename"]
    /// Words for what's written there: on a page of text those are about the text.
    private static let texts: Set<String> = ["shorter", "longer", "simpler", "translate", "rewrite", "funnier", "summarize", "summarise", "explain", "continue", "friendlier", "clearer"]
    private static let asks: Set<String> = ["why", "what", "who", "whose", "how", "when", "where", "which", "is", "are", "does", "do", "did", "was", "were", "explain", "tell", "check"]
    private static let does: Set<String> = ["send", "share", "copy", "save", "remind", "call", "open", "look", "find", "search", "read"]

    /// Whether it's the app that should be different. `inText`: a chat, an answer, a file.
    public static func isChange(_ said: String, inText: Bool) -> Bool {
        let words = said.lowercased().components(separatedBy: CharacterSet.letters.union(CharacterSet(charactersIn: "’'")).inverted).filter { !$0.isEmpty }
        guard let first = words.first else { return false }
        if asks.contains(first) || said.hasSuffix("?") { return false }
        if does.contains(first) { return false }
        if inText { return words.contains(where: looks.contains) && !words.contains(where: texts.contains) }
        return true
    }

    /// `near`: the words where the finger was, nearest first; `isKept`: this model isn't told them.
    public static func say(_ said: String, near: [String], page: String, side: String, hasPicture: Bool, isKept: Bool = false) -> String {
        let near = isKept ? [] : near, hasPicture = hasPicture && !isKept
        var s = said.trimmingCharacters(in: .whitespacesAndNewlines)
        s += "\n\n(Said while holding a finger on "
        s += near.first.map { "“\($0.prefix(120))”" } ?? (isKept ? "something private, which you aren’t shown" : "something without words")
        s += ", \(side) of the screen, on \(page) in this app."
        let rest = near.dropFirst().prefix(5).map { "“\($0.prefix(60))”" }
        if !rest.isEmpty { s += " Around it: \(rest.joined(separator: ", "))." }
        if hasPicture { s += " The picture shows the screen, with a ring around what was held." }
        return s + ")"
    }

    /// What was said, without where the finger was: that's for the model.
    public static func shown(_ text: String) -> String {
        guard text.hasSuffix(")"), let r = text.range(of: "\n\n(Said while holding a finger on ", options: .backwards) else { return text }
        return String(text[..<r.lowerBound])
    }

    /// Where a point is, in words: "at the top right".
    public static func side(x: Double, y: Double) -> String {
        let v = y < 0.3 ? "top" : y > 0.7 ? "bottom" : "", h = x < 0.33 ? "left" : x > 0.67 ? "right" : ""
        switch (v, h) {
        case ("", ""): return "in the middle"
        case ("", _): return "at the \(h)"
        case (_, ""): return "at the \(v)"
        default: return "at the \(v) \(h)"
        }
    }
}
