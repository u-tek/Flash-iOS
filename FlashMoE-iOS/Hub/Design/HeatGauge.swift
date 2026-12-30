/*
 * HeatGauge.swift — how warm the phone is, for the model's menu and Diagnostics. iOS tells apps
 * one of four levels, never degrees, so it has four words and no numbers.
 */

import SwiftUI
import HubKit

/// The phone's heat, followed as it changes.
@MainActor
@Observable
final class HeatWatch {
    static let shared = HeatWatch()
    private(set) var heat: PhoneState.Heat

    private init() {
        heat = PhoneState.now.heat
        NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in HeatWatch.shared.look() }
        }
    }

    private func look() {
        let now = PhoneState.now.heat
        if now != heat { heat = now }
    }
}

extension PhoneState.Heat {
    var word: String {
        switch self {
        case .cool: return "Cool"
        case .warm: return "Warm"
        case .hot: return "Hot"
        case .critical: return "Too hot"
        }
    }

    var color: Color {
        switch self {
        case .cool: return Theme.Palette.working
        case .warm: return Theme.Palette.needsYou
        case .hot: return Theme.Palette.fitWarn
        case .critical: return Theme.Palette.danger
        }
    }

    /// how much of the ring it fills
    var level: CGFloat {
        switch self {
        case .cool: return 0.14
        case .warm: return 0.4
        case .hot: return 0.66
        case .critical: return 0.92
        }
    }
}
