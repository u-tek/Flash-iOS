import Foundation

/// In-memory stand-in for the app's Keychain wrapper.
enum Keychain {
    nonisolated(unsafe) static var store: [String: String] = [:]
    static func set(_ value: String?, for account: String) { store[account] = value }
    static func get(_ account: String) -> String? { store[account] }
}
