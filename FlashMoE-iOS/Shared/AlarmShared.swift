// AlarmShared — what an alarm or timer set by the app carries to its Live Activity, and the
// buttons on it. Compiled into the app (which sets alarms, and runs the buttons) and the
// widget extension (which draws the countdown).

import AlarmKit
import AppIntents
import Foundation

struct HubAlarmMetadata: AlarmMetadata {
    var label: String
    var isTimer: Bool
}

/// Pause, resume or end, from the Lock Screen or the Dynamic Island.
struct AlarmButtonIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Alarm button"
    static let isDiscoverable = false

    @Parameter(title: "Alarm") var alarm: String
    @Parameter(title: "Action") var action: String

    init() {}
    init(_ id: UUID, _ action: String) {
        self.alarm = id.uuidString
        self.action = action
    }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarm) {
            switch action {
            case "pause": try AlarmManager.shared.pause(id: id)
            case "resume": try AlarmManager.shared.resume(id: id)
            default: try AlarmManager.shared.stop(id: id)   // a repeating alarm stays set for its next day
            }
        }
        return .result()
    }
}
