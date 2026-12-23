/*
 * RepeatedWords.swift — guesses the next tokens from the chat itself: where the last three
 * stood before, what followed them then may follow now. Costs nothing to make, and is often
 * right when a reply quotes its sources, changes code or goes on with a list.
 */

import Foundation
import llama

struct RepeatedWords {
    private var text: [llama_token] = []
    /// Three tokens → where the one after them stood, the last time.
    private var after: [UInt64: Int32] = [:]
    /// Where that was for the three at the end now.
    private var found: Int?

    init(_ tokens: [llama_token]) {
        text.reserveCapacity(tokens.count + 1024)
        after.reserveCapacity(tokens.count + 1024)
        for t in tokens { add(t) }
    }

    mutating func add(_ token: llama_token) {
        text.append(token)
        let n = text.count
        guard n >= 3 else { return }
        // no vocabulary comes near 2^21 words
        let key = text[(n - 3)...].reduce(UInt64(0)) { $0 << 21 | UInt64(UInt32(bitPattern: $1) & 0x1F_FFFF) }
        found = after.updateValue(Int32(n), forKey: key).map(Int.init)
    }

    /// What followed the last time, at most `most` tokens; empty when they're new.
    func guess(most: Int) -> [llama_token] {
        guard let found, most > 0 else { return [] }
        return Array(text[found..<min(found + most, text.count)])
    }
}
