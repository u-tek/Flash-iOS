/*
 * CloudTalk.swift — a chat as it goes to a cloud model. Everything up to the last message is the
 * same, letter for letter, each time, so the service can read it from what it kept instead of
 * from the start (prompt caching). What does change goes with the message it belongs to (Asides).
 */

import Foundation
import HubKit

@MainActor
enum CloudTalk {
    /// Models on the phone and on the user's PC keep what they read by themselves, and go on as they are.
    static func isFor(_ p: ChatProvider, _ conv: Conversation) -> Bool {
        conv.companionId == nil && !(p is PCProvider || p is LocalEngineProvider || p is LocalModelProvider || p is ForgeProvider || p is AppleIntelligenceProvider)
    }

    /// The messages, with what the app tells the model along with the newest.
    static func told(_ messages: [Message], _ conv: Conversation, _ ref: ModelRef, _ resolved: ProviderFactory.Resolved, system: String, tools: [String],
                     desk: SiteDesk?, stays: Bool, goesOn: Bool, isAlone: Bool) -> [Message] {
        var out = messages
        guard stays else { out.asides { _ in nil }; return out }
        let skills = SkillStore.shared, isPrivate = JournalMind.isPrivate(ref)
        let sees = resolved.supportsAttachments && HubServices.shared.providers.takesImages(ref)
        // what was told before stays as it was, but for what the user has taken back since. Whoever asks on a
        // locked phone hears nothing of what it knows, and neither does a chat whose own prompt stands alone
        let shut = PhoneLock.isShut(conv.id), remembers = MemoryStore.enabled && !shut && !isAlone, known = MemoryStore.shared.memories
        out.asides { (was: Aside) -> Aside? in
            guard remembers || was.kind != .memory, !shut && !isAlone || was.kind != .skill, !isAlone || was.kind != .time, let kept = known.still(was, isPrivate: isPrivate),
                  let now = skills.still(kept, model: ref) else { return nil }
            return sees || now.picture == nil ? now : nil   // "this is how it looks" says nothing without the picture
        }
        // a reply that's written on goes with what its question had, if it had come that far
        guard let k = out.lastIndex(where: { $0.role == .user }), !goesOn || out[k].aside == nil else { return out }
        out[k].aside = nil
        guard conv.widgetId == nil, conv.profileId == nil else { return out }
        let now = DateFormatter()
        now.dateStyle = .full
        now.timeStyle = .short
        if !isAlone { out.tell(Aside(.time, "It's \(now.string(from: Date())).")) }
        if remembers, let m = known.more(isPrivate: isPrivate, about: out[k].text, had: system + "\n" + out.allTold, at: Date()) { out.tell(m) }
        if !shut, !isAlone, let s = skills.aside(for: out, model: ref, tools: tools) { out.tell(s) }
        if let before = out[..<k].last(where: { $0.role == .assistant })?.text, let note = TouchBook.shared.note(before) { out.tell(Aside(.card, note)) }
        for a in desk?.asides(after: Array(out[..<k])) ?? [] { out.tell(a) }
        return out
    }

    /// What the service is asked to keep. A widget's chat is over after a question or two.
    static func reuse(_ conv: Conversation, _ desk: SiteDesk?) -> Reuse? {
        guard conv.widgetId == nil else { return nil }
        // a model that writes a site into its reply gets the site with each message, which is new every time
        return Reuse(key: conv.reuseKey ?? UUID().uuidString, talk: !(desk?.way == .reply && desk?.isBuilding == true))
    }
}
