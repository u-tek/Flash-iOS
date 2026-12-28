/*
 * DarkDesk.swift — After dark: flirting and explicit talk in a chat, in words. Its switch in
 * Settings, which chats and models have the slider from Reserved to Flirty, and what a reply in
 * such a chat may be. What a model is told, and the words that end it, are in HubKit (AfterDark).
 *
 * Only a finger turns the switch, after the age check that companions have. A chat that has been
 * off Reserved is sealed for good (Conversation.isDark), and no way out of it asks this desk:
 * they ask Sealing, which knows such chats by themselves.
 */

import SwiftUI
import Observation
import HubKit

@MainActor
@Observable
final class DarkDesk {
    static let shared = DarkDesk()

    private static let key = "hub.afterDark"
    private var switched = UserDefaults.standard.bool(forKey: DarkDesk.key)
    /// Off until it's switched on, and without the age check.
    var isOn: Bool { switched && CompanionStore.shared.isAdult }

    /// From its own switch and nowhere else: SettingsDesk doesn't turn it on, whoever asks.
    func turn(byHand on: Bool) {
        guard !on || CompanionStore.shared.isAdult else { return }
        switched = on
        UserDefaults.standard.set(on, forKey: Self.key)
    }

    // MARK: who has it

    private static var hub: HubServices { .shared }

    /// Not where there are rules of their own (companions, widgets, profiles, Create), nor in a routine's chat, which sends its words out.
    private static func fits(_ c: Conversation) -> Bool { Seal.fits(c) && !RoutineStore.shared.routines.contains { $0.conversationId == c.id } }

    /// It runs on this phone or on the user's own PC, and answers for itself (Apple's doesn't).
    static func can(_ ref: ModelRef) -> Bool {
        let r = PCLink.shared.now(ref) ?? ref, place = Seal.place(of: r)
        return r.providerId != ProviderStore.appleId && (place == .phone || place == .pc)
    }

    /// The model that answers off Reserved: the chat's own, or else the one that takes over.
    static func model(for c: Conversation) -> ModelRef? {
        if let m = Seal.model(of: c), can(m) { return m }
        if let m = Seal.own, can(m) { return m }
        return hub.providers.localModels.first { $0.fit.runs }.map { ModelRef(providerId: ProviderStore.onDeviceId, model: $0.name) }
    }

    /// This chat has the slider.
    func offers(_ c: Conversation?) -> Bool {
        guard isOn, let c, Self.fits(c) else { return false }
        return Self.model(for: c) != nil
    }

    // MARK: moving it

    /// Off Reserved the chat is sealed, with a model that stays here. `MoodPanel` has asked before.
    func move(_ chat: UUID, to asked: Double) {
        let hub = Self.hub, level = AfterDark.level(asked)
        guard level > 0 else { hub.store.flirt(chat, 0); return }
        guard let c = hub.store.conversation(chat), offers(c), let ref = Self.model(for: c) else { return }
        Seal.close(chat)
        if hub.store.conversation(chat)?.model.map({ Self.can($0) }) != true {
            hub.store.update(chat, touch: false) { $0.model = ref }
            AskStage.shared.say(Seal.word(ref))
        }
        hub.store.flirt(chat, level)
    }

    // MARK: a reply

    /// What the next reply in this chat may be. Nil: it's a chat like any other.
    static func turn(_ c: Conversation, _ ref: ModelRef?) -> AfterDark.Turn? {
        guard c.isDark else { return nil }
        let counts = shared.isOn && fits(c) && ref.map { can($0) } == true
        return AfterDark.turn(counts ? c.flirt : 0, c.messages, instructions: c.systemPrompt ?? "")
    }
}

/// After dark's switch: the one thing that turns it on.
struct DarkSwitch: View {
    @State private var desk = DarkDesk.shared
    @State private var askingAge = false

    var body: some View {
        Toggle(SettingsDesk.name(AfterDark.setting), isOn: Binding(get: { desk.isOn }, set: { on in
            if on, !CompanionStore.shared.isAdult { askingAge = true } else { desk.turn(byHand: on) }
        }))
        .toggleStyle(InkSwitch())
        .sheet(isPresented: $askingAge) { AgeSheet { desk.turn(byHand: true) } }
    }
}

extension EnvironmentValues {
    /// The page belongs to a chat that's After dark: words only, and nothing that hands them on.
    @Entry var isAfterDark = false
}
