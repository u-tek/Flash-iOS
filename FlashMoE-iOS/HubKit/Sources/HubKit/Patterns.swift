/*
 * Patterns.swift — regular expressions on a text. Each is compiled once.
 */

import Foundation

extension NSRegularExpression {
    private static let known = NSCache<NSString, NSRegularExpression>()

    static func of(_ pattern: String, _ options: Options = []) -> NSRegularExpression? {
        let key = NSString(string: "\(options.rawValue) \(pattern)")
        if let r = known.object(forKey: key) { return r }
        guard let r = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        known.setObject(r, forKey: key)
        return r
    }
}

extension String {
    func has(_ pattern: String) -> Bool { range(of: pattern, options: .regularExpression) != nil }

    /// Every match, as its groups: the whole of it at 0, "" for a group that took no part.
    func groups(_ pattern: String, _ options: NSRegularExpression.Options = []) -> [[String]] {
        guard let r = NSRegularExpression.of(pattern, options) else { return [] }
        return r.matches(in: self, range: NSRange(startIndex..., in: self)).map { m in
            (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: self).map { String(self[$0]) } ?? "" }
        }
    }
}
