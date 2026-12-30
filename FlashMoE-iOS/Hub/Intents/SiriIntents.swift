/*
 * SiriIntents.swift — more of the app for Siri, Shortcuts, Spotlight and the Action button: open
 * a page, write in the journal (adding only: reading it is behind its lock), record, make a
 * picture, remember something, hear the last reply. Asking and talking are in HubIntents.swift.
 */

import AppIntents
import Foundation
import HubKit
import UIKit
import UniformTypeIdentifiers

/// What intents do with the chat engine.
@MainActor
enum SiriDesk {
    /// Free to answer. What the app started by itself makes room; someone's chat doesn't.
    static func engine() async throws -> ChatRunner {
        let r = HubServices.shared.runner
        RoutineRunner.isAsked = true
        defer { RoutineRunner.isAsked = false }
        for _ in 0..<40 where r.isRunning { try await Task.sleep(for: .milliseconds(200)) }
        guard !r.isRunning else { throw IntentError("The app is busy answering another chat.") }
        return r
    }

    /// A model on this phone would answer, or stand in for a PC that's off: that needs the app in front.
    static func needsFront(_ ref: ModelRef) async -> Bool {
        let pc = PCLink.shared
        guard pc.runs(ref) else { return ref.providerId == ProviderStore.onDeviceId }
        guard !(await pc.ready()) else { return false }
        return pc.phone?.providerId == ProviderStore.onDeviceId
    }

    /// Until the chat has its reply. Nobody is there to allow things, so nothing that asks is done.
    static func wait(for chat: UUID, most seconds: TimeInterval) async throws {
        let s = HubServices.shared, deadline = Date().addingTimeInterval(seconds)
        while s.runner.activeConversation == chat {
            if s.runner.approvalRequest != nil { s.runner.answerApproval(false) }
            if Date() > deadline { s.runner.stop(); break }
            try await Task.sleep(for: .milliseconds(200))
        }
        s.store.flush()
    }

    static func show(_ page: AppPage) { if !RecordingNow.isOn { HubServices.shared.router.open(page) } }

    static func mayLeave() throws { if RecordingNow.isOn { throw IntentError("It’s recording.") } }

    /// The app is on its way to the front: until it's there.
    static func untilInFront() async {
        for _ in 0..<50 where UIApplication.shared.applicationState != .active { try? await Task.sleep(for: .milliseconds(100)) }
    }
}

// MARK: - a model to ask

/// A model that can be asked, in the list Shortcuts shows.
struct SiriModel: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Model" }
    static var defaultQuery = SiriModelQuery()
    let id: String
    let name: String
    /// whose it is: "On this iPhone", "OpenAI"
    let from: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(from)") }
}

struct SiriModelQuery: EntityStringQuery {
    @MainActor private func all() async -> [SiriModel] {
        let p = HubServices.shared.providers
        if p.localModels.isEmpty { await p.refreshLocalModels() }
        return AppDesk.shared.models.map { m in
            SiriModel(id: AppDesk.key(m.ref), name: m.names.last ?? m.ref.model, from: p.provider(m.ref.providerId)?.name ?? "")
        }
    }
    @MainActor func entities(for identifiers: [String]) async throws -> [SiriModel] { await all().filter { identifiers.contains($0.id) } }
    @MainActor func entities(matching string: String) async throws -> [SiriModel] {
        await all().filter { $0.name.localizedCaseInsensitiveContains(string) || $0.id.localizedCaseInsensitiveContains(string) }
    }
    @MainActor func suggestedEntities() async throws -> [SiriModel] { await all() }
}

// MARK: - open a page

/// A page of the app, or one that was made for the profile that's on.
struct SiriPage: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Page" }
    static var defaultQuery = SiriPageQuery()
    static let newChat = "new"
    static let made = "made:"
    /// a place by the name it had before
    static let was = "was:"
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct SiriPageQuery: EntityQuery {
    @MainActor private var all: [SiriPage] {
        let places = AppPlace.allCases.map { SiriPage(id: $0.rawValue, name: $0.name) }
        let before = AppPlace.allCases.compactMap { p in p.was.map { SiriPage(id: SiriPage.was + p.rawValue, name: $0) } }
        let made = (ProfileShelf.shared.current?.pages ?? []).map { SiriPage(id: SiriPage.made + $0.id, name: $0.title) }
        return [SiriPage(id: SiriPage.newChat, name: "New chat")] + places + before + made
    }
    @MainActor func entities(for identifiers: [String]) async throws -> [SiriPage] { all.filter { identifiers.contains($0.id) } }
    @MainActor func suggestedEntities() async throws -> [SiriPage] { all }
}

struct OpenPageIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Page"
    static let description = IntentDescription("Open the app on one of its pages.")
    static let openAppWhenRun = true

    @Parameter(title: "Page")
    var page: SiriPage

    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$page)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        try SiriDesk.mayLeave()
        let desk = AppDesk.shared
        if page.id == SiriPage.newChat { desk.run(.newChat) }
        else if page.id.hasPrefix(SiriPage.made) { desk.run(.page(String(page.id.dropFirst(SiriPage.made.count)))) }
        else if let p = AppPlace(rawValue: page.id.replacingOccurrences(of: SiriPage.was, with: "")) { desk.run(.open(p)) }
        return .result()
    }
}

// MARK: - writing things down

struct AddToJournalIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to Journal"
    static let description = IntentDescription("Write something in your journal without opening it.")

    @Parameter(title: "Text", requestValueDialog: "What do you want to write?")
    var text: String

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$text) to the journal") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard JournalStore.shared.add(text) else { throw IntentError("It couldn’t be written down.") }
        return .result(dialog: "It’s in your journal.")
    }
}

struct RememberIntent: AppIntent {
    static let title: LocalizedStringResource = "Remember"
    static let description = IntentDescription("Something the app’s chats should know about you.")
    /// Every chat goes by it: not from whoever finds the phone.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "What to remember", requestValueDialog: "What should it remember?")
    var fact: String

    static var parameterSummary: some ParameterSummary { Summary("Remember \(\.$fact)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try Self.keep(SiriWords.toRemember(fact) ?? fact)
        return .result(dialog: "I’ll remember that.")
    }

    @MainActor
    static func keep(_ fact: String) throws {
        guard MemoryStore.enabled else { throw IntentError("Memory is off.") }
        guard let m = Remembering.told(fact, day: nil) else { throw IntentError("Not kept: no passwords or numbers of cards or IDs.") }
        MemoryStore.shared.change { $0.tell(m) }
    }
}

// MARK: - recording

struct StartRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Recording"
    static let description = IntentDescription("Record a meeting, a lecture or a note.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        HubServices.shared.router.pending = .record
        return .result()
    }
}

// MARK: - a picture

struct MakePictureIntent: AppIntent {
    static let title: LocalizedStringResource = "Make a Picture"
    static let description = IntentDescription("Make a picture with the picture maker from Settings. It’s kept in a chat.")
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

    @Parameter(title: "What it shows", requestValueDialog: "What should it show?")
    var prompt: String

    static var parameterSummary: some ParameterSummary { Summary("Make a picture of \(\.$prompt)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog {
        guard SiriWords.mayDraw(prompt) else { throw IntentError("The app doesn’t make pictures like that.") }
        let s = HubServices.shared
        // a picture made on the phone needs the app in front
        let isHere = ImageGen.maker(s.providers).place == .phone
        if isHere, UIApplication.shared.applicationState == .background {
            guard systemContext.currentMode.canContinueInForeground else { throw IntentError("Pictures are made on this iPhone, and that needs the app open.") }
            try await continueInForeground(alwaysConfirm: false)
            await SiriDesk.untilInFront()
        }
        let runner = try await SiriDesk.engine()
        let id = s.store.create(model: s.providers.resolvedDefault(), toolsEnabled: true)
        PhoneLock.began(id)
        if isHere { SiriDesk.show(.chat(id)) }
        runner.createImage(prompt, in: id)
        try await SiriDesk.wait(for: id, most: isHere ? 600 : 170)
        let last = s.store.conversation(id)?.messages.last { $0.role == .assistant }
        guard let a = ImageGen.recentImages(in: s.store.conversation(id)).last else { throw IntentError(last?.error ?? "No picture came back.") }
        let file = IntentFile(fileURL: AttachmentStore.url(a), filename: a.fileName, type: UTType(mimeType: a.mimeType))
        return .result(value: file, dialog: "Here it is.")
    }
}

// MARK: - reading aloud

/// Reads the last reply aloud, or stops reading. The phone has to be unlocked: it's a chat of yours.
struct ReadLastReplyIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Read the Last Reply"
    static let description = IntentDescription("Hear the newest reply in your chats. Again stops it.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor
    func perform() async throws -> some IntentResult {
        guard !PhoneLock.isLocked else { throw IntentError(PhoneLock.unlockFirst) }
        guard !VoiceStage.shared.isOn else { throw IntentError("You’re talking to the app right now.") }
        guard let reply = Self.last else { throw IntentError("There’s no reply yet.") }
        Speech.shared.speak(reply.text, sealed: reply.isSealed)
        return .result()
    }

    /// The newest reply in a chat of the user's. What companions say stays with them, and what's After dark in its chat.
    @MainActor
    private static var last: (text: String, isSealed: Bool)? {
        var newest: (at: Date, text: String, isSealed: Bool)?
        for c in HubServices.shared.store.conversations where c.companionId == nil && c.widgetId == nil && c.profileId == nil && !c.isPictureStudio && !c.isDark {
            guard let m = c.messages.last(where: { $0.role == .assistant && !$0.text.isEmpty }), m.createdAt > newest?.at ?? .distantPast else { continue }
            newest = (m.createdAt, m.text, c.sealed)
        }
        return newest.map { (text: $0.text, isSealed: $0.isSealed) }
    }
}
