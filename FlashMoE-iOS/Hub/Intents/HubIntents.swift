/*
 * HubIntents.swift — Siri, Shortcuts, Spotlight and the Action button.
 *
 *  - Ask AI: answers a question without opening the app and saves it as a chat, with the model
 *    that's picked, or named first ("With Opus: …"). A model on this phone needs the app in front.
 *  - Speak: voice mode, listening at once, from anywhere.
 *  - New chat: opens the app on a new chat, optionally sending a message.
 *  - Run Routine: also what an automation in Shortcuts starts a routine with.
 *
 * The rest is in SiriIntents.swift and ProfileIntents.swift. HubShortcuts has the ten things
 * that can be said to Siri without setting anything up: iOS allows no more.
 */

import AppIntents
import Foundation
import HubKit
import UIKit

struct AskAIIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask AI"
    static let description = IntentDescription("Ask one of your AI models a question and get the answer back. The question and answer are saved as a chat.")
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

    @Parameter(title: "Question", requestValueDialog: "What do you want to ask?")
    var question: String

    /// Nil: the one new chats get.
    @Parameter(title: "Model")
    var model: SiriModel?

    static var parameterSummary: some ParameterSummary { Summary("Ask \(\.$question) with \(\.$model)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let s = HubServices.shared
        if s.providers.localModels.isEmpty { await s.providers.refreshLocalModels() }
        let models = AppDesk.shared.models
        var asked = self.question, key = self.model?.id
        if key == nil, let named = SiriWords.addressed(asked, models.map { (id: AppDesk.key($0.ref), names: $0.names) }) {
            asked = named.question
            key = named.id
        }
        let picked = models.first { AppDesk.key($0.ref) == key }?.ref
        if key != nil, picked == nil { throw IntentError("That model isn’t there any more.") }
        guard var ref = picked ?? s.providers.resolvedDefault() else {
            throw IntentError("Open the app and add an API key or a model first.")
        }
        var isHere = await SiriDesk.needsFront(ref)
        if isHere, UIApplication.shared.applicationState == .background {
            if picked == nil, AppleIntelligence.unavailableReason == nil {
                ref = ModelRef(providerId: ProviderStore.appleId, model: "Apple Intelligence")
                isHere = false
            } else {
                // a model on the phone needs the app in front (memory, load time)
                guard systemContext.currentMode.canContinueInForeground else { throw IntentError("That model runs on this iPhone and needs the app open.") }
                try await continueInForeground(alwaysConfirm: false)
                await SiriDesk.untilInFront()
            }
        }
        let runner = try await SiriDesk.engine()
        let id = s.store.create(model: ref, toolsEnabled: s.newChatTools)
        PhoneLock.began(id)
        if isHere { SiriDesk.show(.chat(id)) }
        runner.send(asked, attachments: [], in: id)
        try await SiriDesk.wait(for: id, most: isHere ? 300 : 110)
        let msgs = s.store.conversation(id)?.messages ?? []
        let replies = msgs.filter { $0.role == .assistant }
        let answer = replies.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        if answer.isEmpty {
            throw IntentError(replies.last?.error ?? "No answer came back.")
        }
        return .result(value: answer, dialog: IntentDialog(stringLiteral: SiriWords.spoken(answer)))
    }
}

/// Voice mode, listening at once. The button for the lock screen, Control Center and the Action
/// button is TalkIntent's (Shared), which does the same.
struct StartVoiceChatIntent: AppIntent {
    static let title: LocalizedStringResource = "Speak"
    static let description = IntentDescription("Talk to the app: it listens at once.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        HubServices.shared.router.pending = .voice
        return .result()
    }
}

struct NewChatIntent: AppIntent {
    static let title: LocalizedStringResource = "New Chat"
    static let description = IntentDescription("Open the app on a new chat, optionally sending a first message.")
    static let openAppWhenRun = true

    @Parameter(title: "Message")
    var message: String?

    @MainActor
    func perform() async throws -> some IntentResult {
        HubServices.shared.router.pending = .newChat(prompt: message)
        return .result()
    }
}

struct IntentError: LocalizedError, CustomLocalizedStringResourceConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: message) }
}

struct HubShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartVoiceChatIntent(), phrases: [
            "Talk to \(.applicationName)",
            "Speak with \(.applicationName)",
            "Start a voice chat in \(.applicationName)",
        ], shortTitle: "Speak", systemImageName: "waveform")
        AppShortcut(intent: AskAIIntent(), phrases: [
            "Ask \(.applicationName)",
            "Ask \(.applicationName) a question",
        ], shortTitle: "Ask AI", systemImageName: "sparkles")
        AppShortcut(intent: OpenPageIntent(), phrases: [
            "Open \(\.$page) in \(.applicationName)",
            "Show \(\.$page) in \(.applicationName)",
        ], shortTitle: "Open Page", systemImageName: "square.grid.2x2")
        AppShortcut(intent: AddToJournalIntent(), phrases: [
            "Add to my \(.applicationName) journal",
            "Write in my journal with \(.applicationName)",
        ], shortTitle: "Add to Journal", systemImageName: "book")
        AppShortcut(intent: StartRecordingIntent(), phrases: [
            "Record with \(.applicationName)",
            "Start a recording in \(.applicationName)",
        ], shortTitle: "Record", systemImageName: "record.circle")
        AppShortcut(intent: RunRoutineIntent(), phrases: [
            "Run \(\.$routine) in \(.applicationName)",
            "Run \(\.$routine) with \(.applicationName)",
        ], shortTitle: "Run Routine", systemImageName: "clock.arrow.circlepath")
        AppShortcut(intent: MakePictureIntent(), phrases: [
            "Make a picture with \(.applicationName)",
            "Draw something with \(.applicationName)",
        ], shortTitle: "Make a Picture", systemImageName: "photo")
        AppShortcut(intent: ReadLastReplyIntent(), phrases: [
            "Read the last reply in \(.applicationName)",
            "Read me what \(.applicationName) said",
        ], shortTitle: "Read Aloud", systemImageName: "speaker.wave.2")
        AppShortcut(intent: UseProfileIntent(), phrases: [
            "Use \(\.$profile) in \(.applicationName)",
            "Change \(.applicationName) to \(\.$profile)",
        ], shortTitle: "Use Profile", systemImageName: "theatermasks")
        AppShortcut(intent: TellAppIntent(), phrases: [
            "Tell \(.applicationName) what to do",
        ], shortTitle: "Tell the App", systemImageName: "slider.horizontal.3")
    }
}

// MARK: - Routines

struct RoutineEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Routine" }
    static var defaultQuery = RoutineQuery()
    let id: UUID
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct RoutineQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [RoutineEntity] {
        RoutineStore.shared.routines.filter { identifiers.contains($0.id) }.map { RoutineEntity(id: $0.id, name: $0.name) }
    }

    @MainActor
    func suggestedEntities() async throws -> [RoutineEntity] {
        RoutineStore.shared.routines.map { RoutineEntity(id: $0.id, name: $0.name) }
    }
}

/// Runs a routine now. In an automation of the Shortcuts app it runs exactly on time, or when
/// something happens that only Shortcuts is told: arriving somewhere, a Focus, a message.
struct RunRoutineIntent: AppIntent {
    static let title: LocalizedStringResource = "Run Routine"
    static let description = IntentDescription("Run one of your AI routines now and get its result as a notification. Add it to an automation to run it at an exact time, when you arrive somewhere, when a Focus turns on and so on.")

    @Parameter(title: "Routine")
    var routine: RoutineEntity

    /// What the automation was started with: the message, the e-mail.
    @Parameter(title: "Text")
    var given: String?

    static var parameterSummary: some ParameterSummary { Summary("Run \(\.$routine) with \(\.$given)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard let r = RoutineStore.shared.routine(routine.id) else { throw IntentError("No such routine.") }
        // switched off, it isn't started by its automation either
        if !r.enabled, r.start?.when.isSeen == false { return .result(value: "", dialog: "\(r.name) is off.") }
        // the app saw it too, and was first
        // a sealed chat's words aren't handed to a shortcut
        let isSealed = HubServices.shared.store.conversation(r.conversationId)?.sealed == true
        if RoutineWatch.shared.hasJustRun(r.id) { return .result(value: isSealed ? "" : r.lastResult ?? "", dialog: "\(r.name) has just run.") }
        _ = try await SiriDesk.engine()
        RoutineWatch.shared.ranOtherwise(r.id)
        let o = await RoutineRunner.run(r.id, background: true, given: given)
        RoutineWatch.shared.ranOtherwise(r.id)
        guard let text = o.text else { throw IntentError(o.error ?? "No answer came back.") }
        // nor said to whoever holds a locked phone: a routine reads calendars and mail
        let says = isSealed || PhoneLock.isLocked ? "\(r.name) has run." : RoutineRunner.summary(text)
        return .result(value: isSealed ? "" : text, dialog: IntentDialog(stringLiteral: says))
    }
}
