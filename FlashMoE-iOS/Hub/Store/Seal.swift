/*
 * Seal.swift — a sealed chat: nothing of it leaves the phone, except to the user's own PC. What
 * that means is decided in one place (Sealing in HubKit); this is how the app asks. Whatever
 * doesn't ask is still stopped on its way out (SentLog.leaves).
 *
 * Only the switch in the chat's menu opens it again: `Conversation.sealed` can't be written from
 * anywhere else, and the app's own hands may only close it (AppGuard).
 */

import Foundation
import HubKit

@MainActor
enum Seal {
    private static var hub: HubServices { .shared }

    // MARK: asking

    /// Where a model runs.
    static func place(of ref: ModelRef) -> SentPlace {
        let ref = PCLink.shared.now(ref) ?? ref   // this phone stands in for a PC that's off
        if PCLink.shared.runs(ref) { return .pc }
        if JournalMind.isPrivate(ref) { return .phone }
        if case .computer = WhereItGoes.place(of: ref, hub.providers) { return .near }
        return .cloud
    }

    static func may(_ c: Conversation?, _ ref: ModelRef?) -> Bool {
        guard let c, c.sealed || c.isDark, let ref else { return true }
        return Sealing.may(true, dark: c.isDark, .model(place(of: ref))) && (c.flirt == 0 || DarkDesk.can(ref))
    }

    /// May its model have this tool?
    static func may(_ c: Conversation, use tool: String) -> Bool {
        tool == "generate_image" ? mayDraw(c) : Sealing.may(c.sealed, dark: c.isDark, .tool(tool))
    }

    /// The sealed chat that has one of these pictures.
    static func chat(with pictures: [UUID]) -> UUID? {
        hub.store.conversations.first { c in
            c.sealed && c.messages.contains { m in
                m.parts.contains { p in
                    switch p {
                    case .generatedImage(let a), .attachment(let a): return pictures.contains(a.id)
                    default: return false
                    }
                }
            }
        }?.id
    }

    /// May pictures be made in it, with the maker that's set?
    static func mayDraw(_ c: Conversation?) -> Bool {
        guard let c, c.sealed || c.isDark else { return true }
        let p: SentPlace = switch ImageGen.maker(hub.providers).place {
        case .phone: .phone
        case .computer: ownComputer
        case .cloud: .cloud
        }
        return Sealing.may(true, dark: c.isDark, .picture(p))
    }

    /// The picture server that's set: on the paired PC, or on some other machine.
    private static var ownComputer: SentPlace {
        guard PCLink.shared.pc != nil, let source = UserDefaults.standard.string(forKey: ImageGen.sourceKey), let s = ImageServers.server(source: source) else { return .near }
        return SentLog.shared.place(of: URL(string: s.baseURL)?.host() ?? "")
    }

    /// The model that answers it: the one it has, or the one `asked` for this time. nil: a sealed
    /// chat, and there's none on this phone or the PC.
    static func model(of c: Conversation?, asked: ModelRef? = nil) -> ModelRef? {
        if let asked, may(c, asked) { return asked }
        if let m = c?.model, may(c, m) { return m }
        return c?.sealed == true ? own : hub.providers.resolvedDefault()
    }

    /// The model that takes over a chat when it's sealed: the PC's, or else this phone's.
    static var own: ModelRef? {
        if PCLink.shared.isOn, let r = PCLink.shared.ref { return r }
        return PCLink.shared.phone.flatMap { JournalMind.isPrivate($0) ? $0 : nil }
    }

    /// Where something is sent from, for the outbox. Everything done for a chat runs in this.
    static func from(_ chat: UUID?) -> SentFrom {
        let c = hub.store.conversation(chat)
        // a companion may have been told what's in the journal
        return SentFrom(chat: chat, page: c?.title ?? "", isShut: c?.companionId != nil && (JournalStore.shared.settings.companions || !JournalStore.shared.isOpen))
    }
    static func work(_ chat: UUID?, _ todo: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        guard let chat else { return Task { await todo() } }
        return SentFrom.$now.withValue(from(chat)) { Task { await todo() } }
    }

    /// The same model, asked for that chat from somewhere else.
    static func asked(by chat: UUID?, _ provider: ChatProvider) -> ChatProvider { chat == nil ? provider : AskedFrom(from(chat), provider) }

    // MARK: listening

    /// May what's said now be heard by Apple's servers, for a language this phone can't make out by itself?
    static var mayHear: Bool { Sealing.may(hub.store.conversation(talk)?.sealed ?? false, .send(.cloud)) }

    /// They're listening. What was said isn't known yet, so that it was is all there is to note.
    static func heard() {
        SentFrom.$now.withValue(from(talk)) {
            _ = try? SentLog.shared.leaves(.voice, to: "", name: "Apple") { [SentPart(.you, "[Voice]")] }
        }
    }

    private static var talk: UUID? { VoiceStage.shared.chat ?? hub.router.openChat }

    // MARK: the switch

    /// Chats with a menu that has it. A companion's, a widget's and a profile's own chat have rules of their own.
    static func fits(_ c: Conversation) -> Bool { c.companionId == nil && c.widgetId == nil && c.profileId == nil && !c.isPictureStudio }

    /// Closes a chat, also when the app is asked to. What's being written for it by a cloud model stops, and so does
    /// research: that lives on the web. `from`: the chat its words are out of, when it's sealed for those.
    static func close(_ chat: UUID, like from: Conversation? = nil) {
        guard let c = hub.store.conversation(chat), !c.sealed, fits(c) else { return }
        if from?.isDark == true { hub.store.darken(chat) }
        let answers = c.model ?? hub.providers.resolvedDefault(), stays = answers.map { Sealing.may(true, .model(place(of: $0))) } ?? false
        if !stays || ResearchCenter.shared.isRunning, hub.runner.isRunning, hub.runner.activeConversation == chat { hub.runner.stop() }
        let to = stays ? answers : own
        hub.store.seal(chat, model: to)
        LooseEndDesk.shared.tidy()
        TrialDesk.shared.sealed(chat)
        QuizStore.shared.keepHere(from: chat)
        ExamStore.shared.keepHere(from: chat)
        if to != nil { if !stays { say(to) }; return }
        // right after the app was opened, the ones on this phone aren't known yet
        Task {
            if hub.providers.localModels.isEmpty { await hub.providers.refreshLocalModels() }
            guard let c = hub.store.conversation(chat), c.sealed, c.model == nil else { return }
            let found = own
            if let found { hub.store.update(chat, touch: false) { $0.model = found } }
            say(found)
        }
    }

    private static func say(_ to: ModelRef?) {
        AskStage.shared.say(to.map { word($0) } ?? "Sealed. There’s no model on this phone")
    }
    /// That a chat has another model now.
    static func word(_ to: ModelRef) -> String { "\(ModelTitle.short(hub.providers.label(to))) answers this chat" }

    /// Opens it again: a finger on its switch, and nothing else. One that's After dark stays as it is.
    static func open(byHand chat: UUID) {
        guard hub.store.conversation(chat)?.isDark != true else { AskStage.shared.say("This chat stays sealed"); return }
        MemoryStore.shared.passOver(chat)
        LooseEndDesk.shared.passOver(chat)
        hub.store.openAgain(chat)
    }
}
