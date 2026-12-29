import Foundation
@testable import HubKit

extension Calendar {
    /// The Western calendar in one place.
    static func gregorian(_ zone: String = "UTC") -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }
}

/// A piece of a reply, how likely it was and what else it could have been.
func t(_ s: String, _ p: Double = 0.99, _ rivals: [(String, Double)] = []) -> TokenScore {
    TokenScore(s, p, rivals: rivals.map { TokenScore.Rival($0.0, $0.1) })
}
