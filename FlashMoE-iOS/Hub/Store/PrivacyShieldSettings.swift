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

    static func isPrivateHost(_ rawHost: String) -> Bool {
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.isEmpty || host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".ts.net") || host == "::1" { return true }
        let o = host.split(separator: ".").compactMap { Int($0) }
        guard o.count == 4 else { return host.hasPrefix("fd") || host.hasPrefix("fe80") }   // IPv6 ULA / link-local
        switch (o[0], o[1]) {
        case (10, _), (127, _), (192, 168), (169, 254): return true
        case (172, 16...31): return true
        case (100, 64...127): return true    // Tailscale / carrier-grade NAT
        default: return false
        }
    }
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
