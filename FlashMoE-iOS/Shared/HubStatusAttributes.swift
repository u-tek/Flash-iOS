// HubStatusAttributes — what the Live Activity shows (Dynamic Island and Lock Screen) while a
// reply is written, research reads its pages or a model downloads, after the user leaves the app.
// Compiled into the app (which starts and updates it) and the widget extension (which draws it).

import ActivityKit
import HubKit
import SwiftUI

struct HubStatusAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Kind: String, Codable { case working, asking, download, done, failed }
        var kind: Kind
        /// The chat's name, or the model that's downloading.
        var title: String
        /// "Reading 5 of 12 pages", "4.2 of 18 GB"
        var line: String?
        var symbol: String
        /// 0...1 when known
        var progress: Double?
        /// Research marks each page it has read.
        var pages: PageMarks?
        /// The answer's first words, once it's there.
        var said: String?
        var chat: UUID?
        /// When it began.
        var since: Date
    }
}

extension HubStatusAttributes.ContentState {
    var isOver: Bool { kind == .done || kind == .failed }

    /// "42%"
    var percent: String? { isOver || kind == .asking ? nil : progress.map { "\(Int(($0 * 100).rounded()))%" } }

    /// Where a tap goes: its chat, the models, or just the app as it was left.
    var link: URL {
        if kind == .download { return WidgetLink.page("models").url }
        return chat.map { WidgetLink.chat($0).url } ?? WidgetLink.page("here").url
    }
}
