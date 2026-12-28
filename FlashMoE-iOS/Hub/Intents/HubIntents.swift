/*
 * HubIntents.swift — Siri, Shortcuts, Spotlight and the Action button.
 *
 *  - Ask AI: answers a question without opening the app (cloud models or Apple
 *    Intelligence; on-device Qwen needs the app open) and saves it as a chat.
 *  - Start voice chat: opens the app in voice mode (a good Action button choice).
 *  - New chat: opens the app on a new chat, optionally sending a message.
 */

import AppIntents
import Foundation
import HubKit

struct AskAIIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask AI"
    static let description = IntentDescription("Ask your default AI model a question and get the answer back. The question and answer are saved as a chat.")

    @Parameter(title: "Question", requestValueDialog: "What do you want to ask?")
    var question: String

    static var parameterSummary: some ParameterSummary { Summary("Ask AI \(\.$question)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let s = HubServices.shared
        guard var ref = s.providers.resolvedDefault() else {
            throw IntentError("Open the app and add an API key or a model first.")
        }
        if ref.providerId == ProviderStore.onDeviceId {
            // the on-device engine needs the app in front (memory, load time)
            guard AppleIntelligence.unavailableReason == nil else {
                throw IntentError("Your default model runs on this iPhone, which Shortcuts can't use in the background. Pick a cloud model or Apple Intelligence as the default, or use Start Voice Chat.")
            }
            ref = ModelRef(providerId: ProviderStore.appleId, model: "Apple Intelligence")
        }
        guard !s.runner.isRunning else { throw IntentError("The app is busy answering another chat.") }
        let id = s.store.create(model: ref, toolsEnabled: s.newChatTools)
        s.runner.send(question, attachments: [], in: id)
        let deadline = Date().addingTimeInterval(110)
        while s.runner.activeConversation == id {
            if s.runner.approvalRequest != nil { s.runner.answerApproval(false) }  // nobody to ask
            if Date() > deadline { s.runner.stop(); break }
            try await Task.sleep(for: .milliseconds(200))
        }
        s.store.flush()
        let msgs = s.store.conversation(id)?.messages ?? []
        let replies = msgs.filter { $0.role == .assistant }
        let answer = replies.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        if answer.isEmpty {
            throw IntentError(replies.last?.error ?? "No answer came back.")
        }
        return .result(value: answer, dialog: IntentDialog(stringLiteral: Self.speakable(answer)))
    }

    /// Siri reads the dialog: keep it short and without Markdown.
    static func speakable(_ s: String) -> String {
        let t = Speakable.text(s)
        return t.count > 1200 ? String(t.prefix(1200)) + "…" : t
    }
}

struct StartVoiceChatIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Voice Chat"
    static let description = IntentDescription("Open a new chat in hands-free voice mode.")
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
        AppShortcut(intent: AskAIIntent(), phrases: [
            "Ask \(.applicationName)",
            "Ask \(.applicationName) a question",
        ], shortTitle: "Ask AI", systemImageName: "sparkles")
        AppShortcut(intent: StartVoiceChatIntent(), phrases: [
            "Start a voice chat in \(.applicationName)",
            "Talk to \(.applicationName)",
        ], shortTitle: "Voice Chat", systemImageName: "waveform")
        AppShortcut(intent: NewChatIntent(), phrases: [
            "New chat in \(.applicationName)",
        ], shortTitle: "New Chat", systemImageName: "square.and.pencil")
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

/// Runs a routine now: put it in a Shortcuts "Time of Day" automation to run it exactly on time.
struct RunRoutineIntent: AppIntent {
    static let title: LocalizedStringResource = "Run Routine"
    static let description = IntentDescription("Run one of your AI routines now and get its result as a notification. Add it to a Time of Day automation to run the routine exactly on time.")

    @Parameter(title: "Routine")
    var routine: RoutineEntity

    static var parameterSummary: some ParameterSummary { Summary("Run \(\.$routine)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let o = await RoutineRunner.run(routine.id, background: true)
        guard let text = o.text else { throw IntentError(o.error ?? "No answer came back.") }
        return .result(value: text, dialog: IntentDialog(stringLiteral: RoutineRunner.summary(text)))
    }
}
