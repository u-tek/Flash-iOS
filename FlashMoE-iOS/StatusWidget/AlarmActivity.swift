// The Live Activity of a timer counting down, or of an alarm that's snoozing: its name, the
// time left, pause and end. iOS draws the ringing alarm itself.

import ActivityKit
import AlarmKit
import AppIntents
import Foundation
import SwiftUI
import WidgetKit

struct AlarmActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<HubAlarmMetadata>.self) { ctx in
            HStack(spacing: 12) {
                AlarmName(attributes: ctx.attributes)
                Spacer(minLength: 8)
                AlarmTimeLeft(mode: ctx.state.mode, size: 28)
                    .foregroundStyle(ctx.attributes.tintColor)
                    .frame(maxWidth: 120, alignment: .trailing)
                AlarmButtons(state: ctx.state)
            }
            .padding(16)
            .activityBackgroundTint(Color.black.opacity(0.82))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    AlarmName(attributes: ctx.attributes).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    AlarmTimeLeft(mode: ctx.state.mode, size: 24)
                        .foregroundStyle(ctx.attributes.tintColor)
                        .frame(maxWidth: 110, alignment: .trailing)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    AlarmButtons(state: ctx.state)
                }
            } compactLeading: {
                AlarmSymbol(isTimer: ctx.attributes.metadata?.isTimer ?? true).foregroundStyle(ctx.attributes.tintColor)
            } compactTrailing: {
                AlarmTimeLeft(mode: ctx.state.mode, size: 14)
                    .foregroundStyle(ctx.attributes.tintColor)
                    .frame(maxWidth: 52, alignment: .trailing)
            } minimal: {
                AlarmSymbol(isTimer: ctx.attributes.metadata?.isTimer ?? true).foregroundStyle(ctx.attributes.tintColor)
            }
            .keylineTint(ctx.attributes.tintColor)
        }
    }
}

private struct AlarmSymbol: View {
    let isTimer: Bool
    var body: some View {
        Image(systemName: isTimer ? "timer" : "alarm").font(.system(size: 14, weight: .semibold))
    }
}

private struct AlarmName: View {
    let attributes: AlarmAttributes<HubAlarmMetadata>
    var body: some View {
        HStack(spacing: 8) {
            AlarmSymbol(isTimer: attributes.metadata?.isTimer ?? true).foregroundStyle(attributes.tintColor)
            Text(attributes.metadata?.label ?? "Timer")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
        }
    }
}

private struct AlarmTimeLeft: View {
    let mode: AlarmPresentationState.Mode
    let size: CGFloat

    var body: some View {
        Group {
            switch mode {
            case .countdown(let c):
                Text(timerInterval: c.startDate...max(c.startDate, c.fireDate), countsDown: true)
            case .paused(let p):
                Text(Self.clock(p.totalCountdownDuration - p.previouslyElapsedDuration))
            case .alert:
                Image(systemName: "bell.fill")
            @unknown default:
                EmptyView()
            }
        }
        .font(.system(size: size, weight: size > 16 ? .light : .medium))
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
        .lineLimit(1)
    }

    /// "4:05", "1:20:00"
    private static func clock(_ seconds: TimeInterval) -> String {
        let t = max(0, Int(seconds.rounded()))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t % 3600 / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}

private struct AlarmButtons: View {
    let state: AlarmPresentationState

    var body: some View {
        HStack(spacing: 4) {
            switch state.mode {
            case .countdown: button("pause", "pause.fill", "Pause")
            case .paused: button("resume", "play.fill", "Resume")
            default: EmptyView()
            }
            button("stop", "xmark", "End")
        }
    }

    private func button(_ action: String, _ symbol: String, _ title: String) -> some View {
        Button(intent: AlarmButtonIntent(state.alarmID, action)) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(.white.opacity(0.16), in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}
