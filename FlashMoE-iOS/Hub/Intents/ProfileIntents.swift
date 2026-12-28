/*
 * ProfileIntents.swift — profiles and the app's own controls from outside it: Siri and Shortcuts
 * ("use my Night profile"), and a Focus that puts one on and takes it off again when it ends.
 */

import AppIntents
import Foundation
import HubKit

struct ProfileEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Profile" }
    static var defaultQuery = ProfileQuery()
    let id: UUID
    let name: String
    /// the app as it came
    static let standard = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct ProfileQuery: EntityQuery {
    @MainActor private var all: [ProfileEntity] {
        [ProfileEntity(id: ProfileEntity.standard, name: "Standard")] + ProfileShelf.shared.all.map { ProfileEntity(id: $0.id, name: $0.name) }
    }
    @MainActor func entities(for identifiers: [UUID]) async throws -> [ProfileEntity] { all.filter { identifiers.contains($0.id) } }
    @MainActor func suggestedEntities() async throws -> [ProfileEntity] { all }
}

struct UseProfileIntent: AppIntent {
    static let title: LocalizedStringResource = "Use Profile"
    static let description = IntentDescription("Change the whole app to one of your profiles.")

    @Parameter(title: "Profile")
    var profile: ProfileEntity

    static var parameterSummary: some ParameterSummary { Summary("Use \(\.$profile)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        ProfileShelf.shared.wear(profile.id == ProfileEntity.standard ? nil : profile.id)
        return .result(dialog: "\(profile.name)")
    }
}

/// "Turn on dark mode", "open my journal", "remember that …", or a command of your own.
struct TellAppIntent: AppIntent {
    static let title: LocalizedStringResource = "Tell the App"
    static let description = IntentDescription("Do something in the app by saying it, like “open my journal” or “turn on dark mode”, or one of your own commands.")
    static let openAppWhenRun = true

    @Parameter(title: "What to do", requestValueDialog: "What should it do?")
    var what: String

    static var parameterSummary: some ParameterSummary { Summary("Tell the app: \(\.$what)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let fact = SiriWords.toRemember(what) {
            try RememberIntent.keep(fact)
            AskStage.shared.say("I’ll remember that.")
            return .result()
        }
        try SiriDesk.mayLeave()
        guard AppDesk.shared.obey(what) != nil else { throw IntentError("The app doesn’t know how to do that by itself.") }
        return .result()
    }
}

/// In Settings → Focus: a profile for as long as the Focus is on.
struct ProfileFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Use a Profile"
    static let description: IntentDescription? = IntentDescription("Puts one of your profiles on while this Focus is on.")

    @Parameter(title: "Profile")
    var profile: ProfileEntity?

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(profile?.name ?? "No profile")") }

    private static let before = "hub.profile.beforeFocus"

    @MainActor
    func perform() async throws -> some IntentResult {
        let shelf = ProfileShelf.shared, saved = UserDefaults.standard
        if let profile {
            if saved.string(forKey: Self.before) == nil { saved.set(shelf.active?.uuidString ?? "", forKey: Self.before) }
            shelf.wear(profile.id == ProfileEntity.standard ? nil : profile.id)
        } else if let was = saved.string(forKey: Self.before) {
            saved.removeObject(forKey: Self.before)
            shelf.wear(UUID(uuidString: was))
        }
        return .result()
    }
}
