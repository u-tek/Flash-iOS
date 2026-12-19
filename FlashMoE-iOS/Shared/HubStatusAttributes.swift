// HubStatusAttributes — what the Live Activity shows (Dynamic Island and Lock Screen)
// while a model loads or writes, or a model downloads, after the user leaves the app.
// Compiled into the app (which starts and updates it) and the widget extension (which draws it).

import ActivityKit
import SwiftUI

struct HubStatusAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// loading, reading, thinking, writing, download, done
        var kind: String
        /// "Writing", "Downloading Qwen3.5 35B"
        var title: String
        /// "120 of 340 tokens", "4.2 of 18 GB"
        var detail: String?
        /// the short number: "18.4 tok/s", "42%"
        var readout: String?
        /// 0...1 when known
        var progress: Double?
        /// when this state began (the Lock Screen counts up from it)
        var since: Date
    }

    /// what the work is on: "On this phone"
    var place: String
}

extension HubStatusAttributes.ContentState {
    /// The state's colour, the same as the app's status dot.
    var tint: Color {
        let hex: UInt32
        switch kind {
        case "loading": hex = 0xFF8A3D
        case "reading": hex = 0xFF4FA3
        case "thinking": hex = 0x8B6CFF
        case "writing": hex = 0x2ED3C6
        case "download": hex = 0x5B8CFF
        default: hex = 0x5BE38A
        }
        return Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// A few characters for the island's compact side: "18.4", "42%".
    var short: String? {
        readout?.replacingOccurrences(of: " tok/s", with: "")
    }

    var isDone: Bool { kind == "done" }
}
