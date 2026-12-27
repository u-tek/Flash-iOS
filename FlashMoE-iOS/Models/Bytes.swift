/* Bytes.swift — sizes and speeds in words. */

import Foundation

/// Sizes and speeds in words.
enum Bytes {
    static func text(_ n: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(clamping: n), countStyle: .file) }

    /// "1.2 of 3.4 GB, 45 MB/s"
    static func progress(_ got: UInt64, of all: UInt64, perSecond: Double) -> String {
        guard all > 0 else { return text(got) }
        let speed = perSecond > 0 ? ", \(text(UInt64(perSecond)))/s" : ""
        return "\(text(got)) of \(text(all))\(speed)"
    }
}
