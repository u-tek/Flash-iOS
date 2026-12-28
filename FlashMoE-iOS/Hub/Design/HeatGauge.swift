/*
 * HeatGauge.swift — the iPhone Duo's thermometer: how warm the phone is, on its right edge.
 * Folded, it stands in the clock's column under the page's buttons (CoverThermometer);
 * unfolded, it runs down the rail beside the buttons (HeatTube, in NavRail).
 *
 * iOS tells apps one of four levels, never degrees, so it has four words and no numbers.
 */

import SwiftUI
import HubKit

/// The phone's heat, followed as it changes.
@MainActor
@Observable
final class HeatWatch {
    static let shared = HeatWatch()
    private(set) var heat: PhoneState.Heat
    /// a page has its own gauges in the cover's column (Diagnostics, Spending)
    var columnTaken = false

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
    static let levels: [PhoneState.Heat] = [.cool, .warm, .hot, .critical]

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

    /// how far up the tube it stands, over the bulb
    var level: CGFloat {
        switch self {
        case .cool: return 0.14
        case .warm: return 0.4
        case .hot: return 0.66
        case .critical: return 0.92
        }
    }
}

/// A thermometer's tube and bulb, as tall as the room it's given. For a black rail.
struct HeatTube: View {
    let heat: PhoneState.Heat
    var width: CGFloat = 6
    var bulb: CGFloat = 10

    var body: some View {
        GeometryReader { g in
            let filled = bulb + max(0, g.size.height - bulb) * heat.level
            ZStack(alignment: .bottom) {
                Capsule().fill(.white.opacity(0.16)).frame(width: width)
                Capsule().fill(heat.color).frame(width: width, height: filled)
                Circle().fill(heat.color).frame(width: bulb, height: bulb)
                    .background(GlowSpot(color: heat.color, opacity: 0.55).frame(width: bulb * 2.6, height: bulb * 2.6))
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .bottom)
        }
        .frame(width: bulb)
        .animation(Theme.Motion.pane, value: heat)
        .accessibilityHidden(true)
    }
}

/// The tube with its four words beside it, the one it's at lit.
private struct HeatScale: View {
    let heat: PhoneState.Heat
    private static let bulb: CGFloat = 16
    private static let line: CGFloat = 14

    var body: some View {
        HStack(spacing: 5) {
            GeometryReader { g in
                ZStack(alignment: .bottomTrailing) {
                    ForEach(PhoneState.Heat.levels, id: \.self) { h in
                        Text(h.word)
                            .font(.system(size: 11, weight: h == heat ? .semibold : .medium))
                            .foregroundStyle(.white.opacity(h == heat ? 1 : 0.45))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(height: Self.line)
                            .offset(y: Self.line / 2 - Self.bulb - max(0, g.size.height - Self.bulb) * h.level)
                    }
                }
                .frame(width: g.size.width, height: g.size.height, alignment: .bottomTrailing)
            }
            .frame(width: 41)
            HeatTube(heat: heat, width: 10, bulb: Self.bulb)
        }
        .animation(Theme.Motion.quick, value: heat)
    }
}

/// The folded Duo's thermometer: a black tab on the right edge, between the page's buttons and
/// the model's status (CoverStatus). It goes when the keyboard takes the room.
struct CoverThermometer: View {
    var enabled = true
    @State private var watch = HeatWatch.shared

    /// under a page's buttons when it has three, in the screen's own measure
    private static let top: CGFloat = 350
    /// as wide as the clock's column, less a hair
    private static let width: CGFloat = 82
    private static let least: CGFloat = 120
    private static let most: CGFloat = 210
    /// what the tab adds over and under the scale: its padding, and the curves into the edge
    private static let ends: CGFloat = 32 + BezelRail<EmptyView>.fillet * 2

    var body: some View {
        GeometryReader { g in
            if enabled, g.isDuoCover {
                let status = g.size.height - AskBar.gap(under: g.safeAreaInsets.bottom) - Theme.Size.footBar / 2 - 20
                let room = status + g.frame(in: .global).minY - Self.top - Self.ends
                let shows = room >= Self.least && !watch.columnTaken
                let tall = min(Self.most, max(Self.least, room))
                BezelRail(attached: true, width: Self.width) {
                    HeatScale(heat: watch.heat).frame(height: tall).padding(.leading, Theme.Space.s)   // the words keep clear of the round corner
                }
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Phone temperature")
                .accessibilityValue(watch.heat.word)
                .accessibilityHidden(!shows)
                .offset(x: shows ? 0 : Self.width + Theme.Space.l)
                .position(x: g.size.width + g.safeAreaInsets.trailing - Self.width / 2, y: status - (tall + Self.ends) / 2)
                .animation(Theme.Motion.page, value: shows)
            }
        }
        .allowsHitTesting(false)
    }
}
