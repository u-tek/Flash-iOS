/*
 * Seals.swift — which of a model's earlier thoughts may be sent back to it. Claude signs each one,
 * and on the newest models the signature holds only for the conversation it was thought in: the
 * instructions, the tools and every message before it, letter for letter. Sent back behind
 * anything else, the whole request fails. So the app writes a sum of all that beside each signature
 * and leaves out a thought whose sum no longer fits: an old message was edited, a tool was switched
 * off, a memory forgotten. Leaving thoughts out is allowed, changing them isn't.
 */

import Foundation

/// A running sum over what a request says, in the order it's said (FNV-1a; about a billionth of a second a byte).
struct Sum: Equatable {
    private var h: UInt64 = 0xcbf2_9ce4_8422_2325
    /// Who spoke last: two messages of the same side in a row are one to the service.
    private var side = ""

    private mutating func eat(_ b: UInt8) { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }

    mutating func add(_ s: String) {
        var s = s
        s.withUTF8 { for b in $0 { eat(b) } }
        eat(0xff)   // no letter: "ab", "c" isn't "a", "bc"
    }

    mutating func add(_ v: JSONValue) {
        switch v {
        case .string(let s): eat(1); add(s)
        case .array(let a): eat(2); a.forEach { add($0) }; eat(0xfe)
        case .object(let o): eat(3); for k in o.keys.sorted() { add(k); add(o[k]!) }; eat(0xfd)
        default: eat(4); add(v.jsonString)
        }
    }

    mutating func turn(_ side: String) {
        guard side != self.side else { return }
        self.side = side
        add(side)
    }

    var text: String { String(h, radix: 36) }
}

/// A signature as the app keeps it: with the sum of all that came before the thought, and of the thought.
struct Sealed: Equatable {
    var sum: String
    /// What the service gave, and wants back.
    var signature: String
    /// It came locked, with nothing to read: Claude's `redacted_thinking`.
    var isLocked = false

    init(sum: String, signature: String, isLocked: Bool = false) { self.sum = sum; self.signature = signature; self.isLocked = isLocked }

    var kept: String { "\(isLocked ? "~~" : "~")\(sum)~\(signature)" }

    /// Nil: from before there were sums. It can't be known what it was thought behind.
    init?(_ kept: String?) {
        guard let kept, kept.hasPrefix("~") else { return nil }
        let isLocked = kept.hasPrefix("~~"), rest = kept.dropFirst(isLocked ? 2 : 1)
        guard let end = rest.firstIndex(of: "~") else { return nil }
        self.init(sum: String(rest[..<end]), signature: String(rest[rest.index(after: end)...]), isLocked: isLocked)
        guard !sum.isEmpty, !signature.isEmpty else { return nil }
    }

    /// The thought as it goes back, or nil when something before it isn't what it was. Adds it to the sum.
    static func block(_ text: String, _ signature: String?, in sum: inout Sum) -> JSONValue? {
        guard let s = Sealed(signature) else { return nil }
        let b = s.isLocked ? locked(s.signature) : thought(text, s.signature)
        var now = sum
        now.add(b)
        guard now.text == s.sum else { return nil }
        sum = now
        return b
    }

    static func thought(_ text: String, _ signature: String) -> JSONValue { ["type": "thinking", "thinking": .string(text), "signature": .string(signature)] }
    static func locked(_ data: String) -> JSONValue { ["type": "redacted_thinking", "data": .string(data)] }
}
