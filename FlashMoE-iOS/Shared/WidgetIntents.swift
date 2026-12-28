// WidgetIntents — choosing which widget to show, ticking a line, saying yes to what the AI
// asks, stopping what it does, and the voice button for the Lock Screen and Control Center. Compiled into the app and the widget extension.

import AppIntents
import Foundation
import HubKit

extension Notification.Name {
    /// a line was ticked in this process
    static let widgetTicked = Notification.Name("hub.widgetTicked")
}

/// One of the user's widgets, in the list iOS shows under Edit Widget.
struct WidgetChoice: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Widget"
    static let defaultQuery = WidgetChoiceQuery()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(_ d: WidgetDoc) { id = d.id.uuidString; name = d.name }
}

struct WidgetChoiceQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [WidgetChoice] {
        WidgetStorage.docs().filter { identifiers.contains($0.id.uuidString) }.map { WidgetChoice($0) }
    }
    func suggestedEntities() async throws -> [WidgetChoice] { WidgetStorage.docs().map { WidgetChoice($0) } }
    /// the one just made
    func defaultResult() async -> WidgetChoice? { WidgetStorage.docs().first.map { WidgetChoice($0) } }
}

struct PickWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Widget"
    static let isDiscoverable = false

    @Parameter(title: "Widget")
    var widget: WidgetChoice?
}

/// Ticks a reminder or a line of a list without opening the app.
struct TickIntent: AppIntent {
    static let title: LocalizedStringResource = "Tick"
    static let isDiscoverable = false

    @Parameter(title: "Widget") var widget: String
    @Parameter(title: "Line") var row: String
    @Parameter(title: "Reminder") var reminder: Bool

    init() {}
    init(widget: UUID, row: String, reminder: Bool) {
        self.widget = widget.uuidString
        self.row = row
        self.reminder = reminder
    }

    func perform() async throws -> some IntentResult {
        if reminder { WidgetRefresh.tickReminder(row) }
        else if let id = UUID(uuidString: widget) { WidgetStorage.tick(widget: id, row: row) }
        await MainActor.run { NotificationCenter.default.post(name: .widgetTicked, object: nil) }
        return .result()
    }
}

/// Stops what the Live Activity shows. Runs in the app, in the background.
struct StopIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop"
    static let isDiscoverable = false

    /// set by the app
    @MainActor static var stop: (() -> Void)?

    @MainActor
    func perform() async throws -> some IntentResult {
        Self.stop?()
        return .result()
    }
}

/// Says yes to the question a widget shows. Runs in the app, once the phone is unlocked.
struct ApproveIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Allow"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    /// The very question that was shown: a yes to an old one does nothing.
    @Parameter(title: "Question") var question: String

    init() {}
    init(_ question: String) { self.question = question }

    /// set by the app
    @MainActor static var approve: ((String) async -> Void)?

    @MainActor
    func perform() async throws -> some IntentResult {
        await Self.approve?(question)
        return .result()
    }
}

/// Voice mode, listening at once: the button for the Action button, the lock screen and Control
/// Center. With the phone locked, iOS unlocks it first.
struct TalkIntent: AppIntent {
    static let title: LocalizedStringResource = "Speak"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    /// set by the app, where this runs
    @MainActor static var talk: (() -> Void)?

    @MainActor
    func perform() async throws -> some IntentResult {
        Self.talk?()
        return .result()
    }
}
