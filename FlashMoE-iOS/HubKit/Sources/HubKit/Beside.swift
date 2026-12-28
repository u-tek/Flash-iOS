/*
 * Beside.swift — what goes with a chat on the other half of the opened Duo: the page being made
 * in it, a file, the sources of its answers, or what was asked on the side. Which of them comes
 * up by itself when the phone is opened follows from the chat: the one it was last about.
 */

import Foundation

public enum BesideKind: String, CaseIterable, Sendable {
    case page, file, sources, aside

    /// The one that comes up when the phone is opened. `at` has for each thing in the chat the
    /// place of the message it belongs to; two in the same message go in the order above.
    public static func first(_ at: [BesideKind: Int]) -> BesideKind? {
        var out: BesideKind?
        for k in allCases {
            guard let i = at[k] else { continue }
            if let o = out, let best = at[o], best >= i { continue }
            out = k
        }
        return out
    }

    /// The same when it was open once in this chat before: that one, as long as it's still there.
    public static func first(_ at: [BesideKind: Int], after was: BesideKind?) -> BesideKind? {
        if let was, at[was] != nil { return was }
        return first(at)
    }
}
