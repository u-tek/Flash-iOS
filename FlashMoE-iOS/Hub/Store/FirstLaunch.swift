/*
 * FirstLaunch.swift — whether the opening (StartView) is on screen. It shows once, over
 * Home, and again from Settings → Appearance.
 */

import SwiftUI
import Observation

@MainActor @Observable
final class FirstLaunch {
    static let shared = FirstLaunch()

    enum Phase { case showing, leaving, done }
    var phase: Phase

    private static let key = "hub.start.done"

    private init() {
        let seen = UIDemo.isOn ? UIDemo.scene?.hasPrefix("start") != true : UserDefaults.standard.bool(forKey: Self.key)
        phase = seen ? .done : .showing
    }

    var isUp: Bool { phase != .done }

    /// It won't show again by itself.
    func seen() { if !UIDemo.isOn { UserDefaults.standard.set(true, forKey: Self.key) } }

    func again() { phase = .showing }
}

/// The app's icon, in the light's colour.
@MainActor
enum AppIcon {
    /// iOS says so in a message of its own, so call this once the colour is settled on.
    static func match(_ c: Appearance.GlowColour) {
        let app = UIApplication.shared
        let want = c == .teal ? nil : "AppIcon-\(c.name)"
        guard !UIDemo.isOn, app.supportsAlternateIcons, app.alternateIconName != want else { return }
        app.setAlternateIconName(want) { e in
            if let e { DiagnosticsCenter.shared.log("icon: \(e.localizedDescription)") }
        }
    }
}
