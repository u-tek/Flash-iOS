// The Live Activity, the same card on the Lock Screen and in the open Dynamic Island: what it's
// about, what's happening, how far it is, and Stop and Open. Closed, the island has the picture
// and the percent. Once it's done, the card holds the answer's first lines.
// iOS moves each change by itself; nothing else moves.

import ActivityKit
import AppIntents
import HubKit
import SwiftUI
import WidgetKit

@main
struct StatusWidgets: WidgetBundle {
    var body: some Widget {
        HubStatusActivity()
        AlarmActivity()
        HubWidget()
        VoiceControl()
    }
}

struct HubStatusActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: HubStatusAttributes.self) { ctx in
            StatusCard(state: ctx.state)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .activityBackgroundTint(Color.black.opacity(0.8))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(ctx.state.link)
        } dynamicIsland: { ctx in
            let s = ctx.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { StatusTile(state: s) }
                DynamicIslandExpandedRegion(.trailing) { StatusPercent(state: s).frame(height: StatusTile.side) }
                DynamicIslandExpandedRegion(.center) { StatusWords(state: s, lines: 2) }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) {
                        StatusMarks(state: s)
                        StatusButtons(state: s)
                    }
                    .padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: s.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).padding(.leading, 3)
            } compactTrailing: {
                StatusCompact(state: s).padding(.trailing, 3)
            } minimal: {
                if let p = s.progress, !s.isOver {
                    ProgressView(value: p).progressViewStyle(.circular).tint(.white)
                } else {
                    Image(systemName: s.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                }
            }
            .widgetURL(s.link)
        }
    }
}

/// The closed island's right side: how far it is, or how long it's been at it.
struct StatusCompact: View {
    let state: HubStatusAttributes.ContentState

    var body: some View {
        Group {
            if state.kind == .asking {
                Circle().fill(StatusTile.asks).frame(width: 8, height: 8)
            } else if state.isOver {
                Text(state.kind == .done ? "Done" : "Stopped")
            } else if let p = state.percent {
                Text(p).monospacedDigit().contentTransition(.numericText(value: state.progress ?? 0))
            } else {
                Text(state.since, style: .timer).monospacedDigit().multilineTextAlignment(.trailing).frame(maxWidth: 44)
            }
        }
        .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
    }
}

struct StatusCard: View {
    let state: HubStatusAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: state.said == nil ? .center : .top, spacing: 12) {
                StatusTile(state: state)
                StatusWords(state: state, lines: 3)
                StatusPercent(state: state)
            }
            .frame(minHeight: 44)
            StatusMarks(state: state).padding(.top, 12)
            StatusButtons(state: state).padding(.top, 12)
        }
    }
}

struct StatusTile: View {
    let state: HubStatusAttributes.ContentState
    static let side: CGFloat = 40
    static let asks = Color(red: 1, green: 0.76, blue: 0.3)

    var body: some View {
        let done = state.kind == .done
        Image(systemName: state.symbol).font(.system(size: 18, weight: done ? .bold : .medium))
            .foregroundStyle(done ? .black : .white)
            .frame(width: Self.side, height: Self.side)
            .background(.white.opacity(done ? 1 : 0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if state.kind == .asking { Circle().fill(Self.asks).frame(width: 9, height: 9).offset(x: 2, y: -2) }
            }
            .accessibilityHidden(true)
    }
}

struct StatusWords: View {
    let state: HubStatusAttributes.ContentState
    /// how much of the answer there's room for
    let lines: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(state.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
            if let t = state.said ?? state.line {
                Text(t).font(.system(size: 15)).foregroundStyle(.white.opacity(0.74))
                    .lineLimit(state.said == nil ? 1 : lines).monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct StatusPercent: View {
    let state: HubStatusAttributes.ContentState

    var body: some View {
        if let p = state.percent {
            Text(p).font(.system(size: 22, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                .contentTransition(.numericText(value: state.progress ?? 0)).lineLimit(1).fixedSize()
        }
    }
}

/// The pages read so far, one mark each, or a bar.
struct StatusMarks: View {
    let state: HubStatusAttributes.ContentState

    var body: some View {
        if state.isOver {
            EmptyView()
        } else if let p = state.pages, !p.isBar {
            HStack(spacing: 3) {
                ForEach(0..<p.of, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(.white.opacity(i < p.done ? 1 : 0.2)).frame(height: 6)
                }
            }
            .accessibilityElement().accessibilityLabel("\(p.done) of \(p.of) pages")
        } else if let v = state.pages?.share ?? state.progress {
            ProgressView(value: v).tint(.white)
        }
    }
}

struct StatusButtons: View {
    let state: HubStatusAttributes.ContentState

    var body: some View {
        HStack(spacing: 8) {
            if !state.isOver {
                Button(intent: StopIntent()) { word(state.kind == .download ? "Pause" : "Stop", .white, .white.opacity(0.16)) }
                    .buttonStyle(.plain)
            }
            Link(destination: state.link) { word("Open", .black, .white) }
        }
    }

    private func word(_ s: String, _ ink: Color, _ fill: Color) -> some View {
        Text(s).font(.system(size: 15, weight: .semibold)).foregroundStyle(ink)
            .frame(maxWidth: .infinity).frame(height: 40)
            .background(fill, in: Capsule())
    }
}
