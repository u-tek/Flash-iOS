/*
 * PrivacyShieldSettings.swift — whether cloud requests go through HubKit's
 * ShieldedChatProvider, which details it hides, and what it hid last time (for the UI).
 */

import Foundation
import Observation
import HubKit

enum PrivacyShieldSettings {
    static let enabledKey = "hub.shield.on"
    private static let kindsKey = "hub.shield.kinds"

    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    static var kinds: Set<ShieldKind> {
        get {
            guard let raw = UserDefaults.standard.stringArray(forKey: kindsKey) else { return ShieldKind.defaults }
            return Set(raw.compactMap(ShieldKind.init(rawValue:)))
        }
        set { UserDefaults.standard.set(newValue.map(\.rawValue).sorted(), forKey: kindsKey) }
    }

    /// Shield this provider's requests? Only cloud services: a server on the user's own
    /// network or tailnet (LM Studio, Ollama on their PC) already keeps data at home.
    static func applies(to p: ProviderConfig) -> Bool {
        guard enabled, !kinds.isEmpty else { return false }
        return !isPrivateHost(URL(string: p.baseURL)?.host() ?? "")
    }

    static func isPrivateHost(_ host: String) -> Bool { SentPlace.isNear(host) }
}

/// What the shield hid in the most recent cloud request.
@MainActor
@Observable
final class PrivacyShieldStatus {
    static let shared = PrivacyShieldStatus()
    private(set) var lastHidden: [ShieldEntity] = []
    private(set) var lastDate: Date?

    func update(_ hidden: [ShieldEntity]) {
        lastHidden = hidden
        lastDate = Date()
    }
}
