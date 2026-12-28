/*
 * GoingOn.swift — what stopped a reply, and going on with it from the same word.
 */

import Foundation

/// Why there's no answer, or only half of one, in a way that one button can put right.
public struct Trouble: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// the reply got as long as it may
        case limit
        /// it said the same again and again, and was stopped
        case circles
        /// the computer that wrote it went away
        case pcOff
        case noInternet
        /// the connection broke on the way
        case lost
        case noModel
        /// the model doesn't fit in this phone's memory
        case memory
        /// the chat is longer than what the model takes in at once
        case full
        case other

        // a kind from a newer version of the app must not take the chat with it
        public init(from d: Decoder) throws { self = Kind(rawValue: try d.singleValueContainer().decode(String.self)) ?? .other }
    }
    public var kind: Kind
    /// The computer's name.
    public var name: String?
    /// Bytes.
    public var needs: Double?
    public var free: Double?
    /// The context that would do, in tokens.
    public var fits: Int?

    public init(_ kind: Kind, name: String? = nil, needs: Double? = nil, free: Double? = nil, fits: Int? = nil) {
        self.kind = kind; self.name = name; self.needs = needs; self.free = free; self.fits = fits
    }

    /// What it says, or nil when the error's own words say it better.
    public var line: String? {
        switch kind {
        case .limit: return "Length limit reached"
        case .circles: return "Stopped, it was repeating itself"
        case .pcOff: return "\(name ?? "Your PC") is off"
        case .noInternet: return "No internet"
        case .lost: return "Connection lost"
        case .noModel: return "Get a model"
        case .memory:
            guard let needs, let free else { return "Not enough memory" }
            return "Needs \(Self.gb(needs)), \(Self.gb(free)) free"
        case .full: return "This chat is too long for the model"
        case .other: return nil
        }
    }

    /// A reply that's fine as far as it goes.
    public var isHalf: Bool { kind == .limit || kind == .circles }

    static func gb(_ bytes: Double) -> String { String(format: "%.1f GB", locale: Locale(identifier: "en_US_POSIX"), bytes / 1e9) }

    /// What an error from a connection comes down to.
    public static func from(_ error: Error) -> Trouble? {
        if let s = error as? Stopped { return s.trouble }
        guard let e = error as? URLError else { return nil }
        switch e.code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: return Trouble(.noInternet)
        case .networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .secureConnectionFailed: return Trouble(.lost)
        default: return nil
        }
    }
}

/// An error that says itself which button puts it right.
public struct Stopped: Error, LocalizedError, Sendable {
    public let trouble: Trouble
    public init(_ t: Trouble) { trouble = t }
    public var errorDescription: String? { trouble.line }
}

public extension Message {
    /// What went wrong with it, for one line.
    var problem: String? { trouble?.line ?? error }

    /// A reply with enough of it there to go on from.
    var canGoOn: Bool {
        guard role == .assistant, toolCalls.isEmpty, text.count >= 24 else { return false }
        return !parts.contains { if case .artifact = $0 { return true }; return false }
    }
}

/// A provider that can write on from the middle of a reply. The others are asked to.
public protocol GoesOnWriting {
    func canGoOn(_ request: ChatRequest) -> Bool
}

/// Where a reply stopped, and what's written after it. A model that's asked to go on says some
/// of the last words again, or opens the code block a second time: that's taken out here.
public struct Seam: Sendable {
    /// What stays of the reply so far: up to its last whole word, or the last whole line of code.
    public let kept: String
    private let inCode: Bool
    /// The last word, which may be half of one.
    private let lost: String
    private var held = ""
    private var joined = false

    /// The most words that are looked for a second time.
    static let most = 24

    public init(after text: String) {
        let fences = text.split(separator: "\n", omittingEmptySubsequences: false).filter { $0.drop { $0 == " " }.hasPrefix("```") }.count
        inCode = fences % 2 == 1
        if inCode, let nl = text.lastIndex(of: "\n") {
            kept = String(text[...nl])
            lost = ""
        } else if let l = text.last, l.isLetter || l.isNumber, let gap = text.lastIndex(where: \.isWhitespace) {
            kept = String(text[...gap])
            lost = String(text[text.index(after: gap)...])
        } else {
            kept = text
            lost = ""
        }
    }

    /// What a model is asked, after its own half reply.
    public var ask: String {
        let end = inCode ? String(kept.split(separator: "\n").last ?? "") : Self.words(kept).suffix(10).map(\.text).joined(separator: " ")
        return "Your reply was cut off. It ends with: “\(end)”. Write the rest of it, starting right after those words"
            + (inCode ? ", on the next line of the code, without opening the code block again" : "")
            + ". Don't repeat anything, don't start over, and don't mention that it was cut off."
    }

    /// Takes in what's written next. Gives what to add to `kept`: nothing as long as it can't
    /// tell whether words are being said twice.
    public mutating func add(_ s: String) -> String {
        if joined { return s }
        held += s
        guard Self.words(held).count > Self.most || held.count > 400 else { return "" }
        return join()
    }

    /// The end of what's written.
    public mutating func finish() -> String { joined ? "" : join() }

    private mutating func join() -> String {
        joined = true
        var new = Substring(held)
        held = ""
        if new.allSatisfy(\.isWhitespace) { return "" }
        if inCode {
            // the block is open already
            let start = new.drop { $0.isWhitespace }
            if start.hasPrefix("```"), let nl = start.firstIndex(of: "\n") { new = start[start.index(after: nl)...] }
            // whole lines said twice
            let old = kept.split(separator: "\n").map(Self.bare), lines = new.split(separator: "\n", omittingEmptySubsequences: false)
            for n in stride(from: min(8, old.count, lines.count), to: 0, by: -1) where !old.suffix(n).allSatisfy(\.isEmpty) && Array(old.suffix(n)) == lines.prefix(n).map(Self.bare) {
                return lines.dropFirst(n).joined(separator: "\n")
            }
            return String(new)
        }
        let old = Self.words(kept), said = Self.words(new)
        var twice = false
        for n in stride(from: min(Self.most, old.count, said.count), to: 0, by: -1)
        where old.suffix(n).map(\.bare) == said.prefix(n).map(\.bare) && old.suffix(n).contains(where: { !$0.bare.isEmpty }) {
            new = new[said[n - 1].end...]
            twice = true
            break
        }
        // some begin with dots, to show that it goes on
        if !twice { for dots in ["…", "..."] where new.drop(while: \.isWhitespace).hasPrefix(dots) { new = new.drop(while: \.isWhitespace).dropFirst(dots.count) } }
        guard let last = kept.last, let first = new.first else { return String(new) }
        let closes = first.isPunctuation && !"([“\"*_`#-".contains(first)
        if last.isWhitespace {   // a comma or a new line right away: the last word was whole
            return !lost.isEmpty && !twice && (closes || first.isNewline) ? lost + new : String(new.drop { $0 == " " })
        }
        return first.isWhitespace || closes ? String(new) : " " + new
    }

    private struct Word { var text: Substring, bare: String, end: Substring.Index }

    private static func words(_ s: some StringProtocol) -> [Word] {
        let s = Substring(s)
        return s.split(whereSeparator: \.isWhitespace).map { Word(text: $0, bare: bare($0), end: $0.endIndex) }
    }

    /// Without its marks and capitals, to compare.
    private static func bare(_ w: Substring) -> String { w.lowercased().filter { $0.isLetter || $0.isNumber || "+-=<>/%{}()[]".contains($0) } }
}
