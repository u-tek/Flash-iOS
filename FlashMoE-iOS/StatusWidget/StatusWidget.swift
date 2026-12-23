// The Live Activity: a status dot in the state's colour, what's happening, and its number.
// Quiet on purpose: black, one colour at a time, no animation beyond the progress line.

import ActivityKit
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
            LockScreenStatus(state: ctx.state, place: ctx.attributes.place)
                .activityBackgroundTint(Color.black.opacity(0.82))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { ctx in
            let s = ctx.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        StatusDot(color: s.tint)
                        Text(s.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Readout(state: s, size: 17).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        if let p = s.progress, !s.isDone { ProgressView(value: p).tint(s.tint) }
                        Text(s.detail ?? ctx.attributes.place)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                StatusDot(color: s.tint)
            } compactTrailing: {
                if let r = s.short {
                    Text(r).font(.caption2.weight(.medium)).monospacedDigit().foregroundStyle(s.tint)
                } else {
                    Text(s.since, style: .timer).font(.caption2.weight(.medium)).monospacedDigit()
                        .foregroundStyle(s.tint).frame(maxWidth: 40)
                }
            } minimal: {
                if let p = s.progress, !s.isDone {
                    ProgressView(value: p).progressViewStyle(.circular).tint(s.tint)
                } else {
                    StatusDot(color: s.tint)
                }
            }
            .keylineTint(s.tint)
        }
    }
}

struct StatusDot: View {
    let color: Color
    var body: some View {
        Circle().fill(color).frame(width: 8, height: 8).shadow(color: color.opacity(0.8), radius: 3)
    }
}

/// The number on the right: speed, tokens, percent, or a clock counting up.
struct Readout: View {
    let state: HubStatusAttributes.ContentState
    var size: CGFloat = 22
    var body: some View {
        Group {
            if state.isDone {
                Image(systemName: "checkmark").font(.system(size: size * 0.8, weight: .semibold))
            } else if let r = state.readout {
                Text(r)
            } else {
                Text(state.since, style: .timer).multilineTextAlignment(.trailing)
            }
        }
        .font(.system(size: size, weight: .light))
        .monospacedDigit()
        .foregroundStyle(state.tint)
        .lineLimit(1)
    }
}

struct LockScreenStatus: View {
    let state: HubStatusAttributes.ContentState
    let place: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                StatusDot(color: state.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    Text(state.detail ?? place).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
                Spacer(minLength: 8)
                Readout(state: state).frame(maxWidth: 120, alignment: .trailing)
            }
            if let p = state.progress, !state.isDone {
                ProgressView(value: p).tint(state.tint)
            }
        }
        .padding(16)
    }
}
