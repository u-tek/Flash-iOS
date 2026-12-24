/*
 * CompanionLife.swift — what happens around a companion's chat: after a pause in it they note
 * what's worth remembering and write their next messages ahead, which iOS shows at their time.
 *
 * Something plain is ready at once, in case the app is closed right away. The chat's own model
 * then writes better ones while the app is open, and stops as soon as anything else is asked for. (iOS doesn't wake an app at a set time, and doesn't let it use the GPU while it's
 * in the background.)
 */

import Foundation
import HubKit
import UserNotifications

@MainActor
final class CompanionLife {
    static let shared = CompanionLife()

    /// A message for later.
    private struct Ahead: Codable {
        var id = UUID()
        var companion: UUID
        var at: Date
        var text: String
        /// The memory it asks about, which is then done with.
        var settles: UUID?
        var photo: Attachment?
        /// Written by a model, not the plain one that stands in for it.
        var written: Bool?
    }
    private struct Promise: Codable { var companion: UUID; var at: Date; var about: String }
    private struct Kept: Codable {
        var ahead: [Ahead] = [], promises: [Promise] = []
        /// Up to where each one has gone through the chat for things to remember.
        var learned: [String: Date] = [:]
    }

    private var kept = Kept()
    /// What each message ahead is about, by its id.
    private var plans: [UUID: FirstText] = [:]
    private var afterReply: [UUID: [() -> Void]] = [:]
    private var pause: Task<Void, Never>?
    private var watch: Task<Void, Never>?
    private static let file = HubPaths.dir("companions").appendingPathComponent("ahead.plist")

    private init() {
        if let d = try? Data(contentsOf: Self.file), let k = try? PropertyListDecoder().decode(Kept.self, from: d) { kept = k }
    }

    private func save() { try? PropertyListEncoder().encode(kept).write(to: Self.file, options: .atomic) }

    // MARK: around a reply

    /// The user wrote: what was going to be said without knowing that is taken back.
    func userWrote(to id: UUID) {
        pause?.cancel()
        deliver()
        plan(id)   // in place already, should the app be closed before there's a reply
    }

    func replied(_ id: UUID, well: Bool) {
        afterReply.removeValue(forKey: id)?.forEach { $0() }
        guard well else { return }
        if byPC(id) { deliver() } else { plan(id) }   // the PC had its plan with the question
        soon([id])
    }

    /// Does it now, or once the reply being written in their chat is done.
    func after(_ id: UUID, _ work: @escaping () -> Void) {
        let runner = HubServices.shared.runner
        if runner.isRunning, let chat = runner.activeConversation, chat == HubServices.shared.store.chat(with: id)?.id { afterReply[id, default: []].append(work) }
        else { work() }
    }

    func forget(_ id: UUID) {
        pause?.cancel()
        takeBack { $0.companion == id }
        kept.promises.removeAll { $0.companion == id }
        kept.learned[id.uuidString] = nil
        afterReply[id] = nil
        save()
    }

    /// They said they'd write at that time.
    func promise(_ id: UUID, at: Date, about: String) -> Bool {
        guard kept.promises.filter({ $0.companion == id }).count < 10 else { return false }
        kept.promises.append(Promise(companion: id, at: at, about: about))
        save()
        return true
    }

    // MARK: showing what was written

    /// The app came to the front.
    func woke() {
        guard !CompanionStore.shared.shown.isEmpty else { return }
        deliver()
        let bare = CompanionStore.shared.shown.filter { c in c.textsFirst && c.writes != .never && kept.ahead.filter { $0.companion == c.id }.min { $0.at < $1.at }?.written != true }.map(\.id)
        guard !bare.isEmpty else { return }
        Task {
            _ = await PCLink.shared.ready()
            let runner = HubServices.shared.runner
            for id in bare where byPC(id) && !(runner.isRunning && runner.activeConversation == HubServices.shared.store.chat(with: id)?.id) { if let a = ahead(id) { PCLink.shared.write(a) } }
            let here = bare.filter { !byPC($0) }
            here.forEach(plan)
            if !here.isEmpty { soon(here) }
        }
    }

    /// Puts messages whose time has come into their chats.
    private func deliver() {
        let runner = HubServices.shared.runner, store = HubServices.shared.store
        let due = kept.ahead.filter { a in
            a.at <= Date() && !(runner.isRunning && runner.activeConversation == store.chat(with: a.companion)?.id)
        }.sorted { $0.at < $1.at }
        for a in due {
            CompanionChat.send((a.photo.map { [.attachment($0)] } ?? []) + [.text(a.text)], from: a.companion, at: a.at)
            if let m = a.settles {
                CompanionStore.shared.update(a.companion) { c in
                    if let i = c.memories.firstIndex(where: { $0.id == m }) { c.memories[i].followedUp = true }
                }
            }
        }
        let done = Set(due.map(\.id))
        kept.ahead.removeAll { done.contains($0.id) }
        kept.promises.removeAll { $0.at <= Date() }
        save()
        watch?.cancel()
        guard let next = kept.ahead.map(\.at).filter({ $0 > Date() }).min() else { return }
        watch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(next.timeIntervalSinceNow + 0.5))
            if !Task.isCancelled { self?.deliver() }
        }
    }

    private func takeBack(_ which: (Ahead) -> Bool) {
        let out = kept.ahead.filter(which)
        guard !out.isEmpty else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: out.map { "companion-\($0.id)" })
        let ids = Set(out.map(\.id))
        kept.ahead.removeAll { ids.contains($0.id) }
        save()
    }

    // MARK: remembering and writing ahead

    /// When they write next, with something to say already in place.
    private func plan(_ id: UUID) {
        guard let c = CompanionStore.shared.companion(id), let chat = HubServices.shared.store.chat(with: id) else { return }
        takeBack { $0.companion == id }
        let mine = kept.promises.filter { $0.companion == id && $0.at > Date() }.map { FirstText(at: $0.at, why: .promised($0.about)) }
        let talked = chat.messages.last { $0.role == .user }?.createdAt
        let now = Date()
        let first = WritingFirst.plan(c, now: now, unanswered: CompanionTalk.unanswered(chat.messages, since: now.addingTimeInterval(-36 * 3600)), talked: talked)
        let day = Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
        for (i, t) in (first + mine).sorted(by: { $0.at < $1.at }).prefix(12).enumerated() {
            var a = Ahead(companion: id, at: t.at, text: CompanionVoice.spare(c, t, nth: day + i))
            if case .after(let m) = t.why { a.settles = m.id }
            kept.ahead.append(a)
            plans[a.id] = t
            Task { await notify(a, from: c, chat: chat.id) }
        }
        save()
        deliver()
        let next = kept.ahead.filter { $0.companion == id }.map(\.at).min().map { Int($0.timeIntervalSince(now) / 60) }
        DiagnosticsCenter.shared.log("companion: \(first.count) messages planned, the next in \(next.map { "\($0) min" } ?? "never")")
    }

    /// When they write next.
    func next(_ id: UUID) -> Date? { kept.ahead.filter { $0.companion == id && $0.at > Date() }.map(\.at).min() }

    private func soon(_ ids: [UUID]) {
        pause?.cancel()
        pause = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            let s = PhoneState.now
            guard !Task.isCancelled, s.heat < .hot, !s.lowPower, !HubServices.shared.runner.isRunning, !WorkAhead.shared.isBusy,
                  !LocalDiffusion.shared.isBusy, !Tonight.shared.isRunning else { return }
            WorkAhead.shared.start { for id in ids where !Task.isCancelled { await self?.think(id) } }
        }
    }

    private func think(_ id: UUID) async {
        let hub = HubServices.shared
        guard let chat = hub.store.chat(with: id), let ref = chat.model ?? hub.providers.resolvedDefault(),
              let r = try? ProviderFactory.make(ref, providers: hub.providers, engine: hub.engine) else { return }
        let model = OneShot(provider: r.provider, model: ref.model)
        await learn(id, chat, model)
        guard !Task.isCancelled else { return }
        if !byPC(id) { await writeAhead(id, chat, model) }
        DiagnosticsCenter.shared.log("companion: \(CompanionStore.shared.companion(id)?.memories.count ?? 0) kept, \(kept.ahead.filter { $0.companion == id }.count) written ahead")
    }

    private func learn(_ id: UUID, _ chat: Conversation, _ model: OneShot) async {
        guard let c = CompanionStore.shared.companion(id), c.skills.contains(.remember), let last = chat.messages.last?.createdAt else { return }
        let from = kept.learned[id.uuidString]
        let new = chat.messages.filter { $0.role == .user && $0.createdAt > (from ?? .distantPast) }
        guard new.reduce(0, { $0 + $1.text.count }) > 60 else { return }
        let talk = CompanionTalk.transcript(c.explicit ? CompanionVoice.calm(chat.messages) : chat.messages, name: c.name, after: from)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEEE yyyy-MM-dd"
        guard !talk.isEmpty, let said = try? await model.ask(Remembering.prompt(today: f.string(from: Date()), known: c.memories, talk: talk),
                                                            system: "You keep notes. Reply with the list only.", maxTokens: 300), !Task.isCancelled else { return }
        let found = Remembering.read(said)
        CompanionStore.shared.update(id) { $0.memories = Remembering.merge(found, into: $0.memories) }
        kept.learned[id.uuidString] = last
        save()
    }

    // MARK: written on the user's computer

    private func byPC(_ id: UUID) -> Bool { PCLink.shared.isOn && PCLink.shared.runs(HubServices.shared.store.chat(with: id)?.model) }

    /// Plans their next messages, for the PC to write. Plain ones are in place until it has.
    func ahead(_ id: UUID) -> PCMail.Ahead? {
        plan(id)
        guard var c = CompanionStore.shared.companion(id), let chat = HubServices.shared.store.chat(with: id) else { return nil }
        let slots = kept.ahead.filter { $0.companion == id && $0.at > Date() }.compactMap { a in plans[a.id].map { (a.id, $0) } }.sorted { $0.1.at < $1.1.at }.prefix(8)
        guard !slots.isEmpty else { return nil }
        let sends = c.skills.contains(.photos) && c.face != nil && PCLink.shared.draws
        let photo = { () -> PCMail.Photo? in sends ? PCLink.shared.photo(c) : nil }
        let photos = slots.map { $0.1.photo ? photo() : nil }
        c.skills = []
        let day = DateFormatter(), time = DateFormatter()
        day.dateStyle = .full
        time.dateFormat = "EEEE HH:mm"
        let talk = CompanionTalk.transcript(c.explicit ? CompanionVoice.calm(chat.messages) : chat.messages, name: c.name, most: 10, letters: 2500)
        let said = chat.messages.filter { $0.role == .assistant && $0.modelLabel == CompanionTalk.first }.suffix(3).map { CompanionVoice.shown($0.text) }.filter { !$0.isEmpty }
        return PCMail.Ahead(companion: id.uuidString, name: c.name, system: Prompts.companion(c, now: day.string(from: Date())), talk: talk,
                            said: said.joined(separator: " / "), quiet: c.explicit, slots: zip(slots, photos).map { slot, photo in
            let knows = Remembering.fitting(c.memories, to: talk, today: slot.1.at, most: 6).map(\.text).joined(separator: "; ")
            return PCMail.Ahead.Slot(id: slot.0.uuidString, ask: (knows.isEmpty ? "" : "What you know about the user: \(knows).\n") + Prompts.firstText(slot.1.why, at: time.string(from: slot.1.at)), photo: photo)
        })
    }

    /// The PC wrote one. It counts if it's still wanted.
    func written(_ slot: UUID, _ raw: String) {
        guard let i = kept.ahead.firstIndex(where: { $0.id == slot }), kept.ahead[i].at > Date(), let c = CompanionStore.shared.companion(kept.ahead[i].companion),
              let chat = HubServices.shared.store.chat(with: c.id), let text = CompanionTalk.clean(raw, name: c.name) else { return }
        kept.ahead[i].text = text
        kept.ahead[i].written = true
        let a = kept.ahead[i]
        save()
        Task { await notify(a, from: c, chat: chat.id) }
    }

    /// The PC made the photo for one. False when it isn't for any of these.
    func photographed(_ slot: UUID, _ a: Attachment) -> Bool {
        guard let i = kept.ahead.firstIndex(where: { $0.id == slot }), kept.ahead[i].at > Date(), let c = CompanionStore.shared.companion(kept.ahead[i].companion),
              let chat = HubServices.shared.store.chat(with: c.id) else { return false }
        kept.ahead[i].photo = a
        let m = kept.ahead[i]
        save()
        Task { await notify(m, from: c, chat: chat.id) }
        return true
    }

    // MARK: written on the phone

    private func writeAhead(_ id: UUID, _ chat: Conversation, _ model: OneShot) async {
        guard var c = CompanionStore.shared.companion(id) else { return }
        let slots = kept.ahead.filter { $0.companion == id && $0.written != true && $0.at > Date() }.compactMap { a in plans[a.id].map { (a.id, $0) } }.sorted { $0.1.at < $1.1.at }.prefix(5)
        guard !slots.isEmpty else { return }
        c.skills = []
        let day = DateFormatter(), time = DateFormatter()
        day.dateStyle = .full
        time.dateFormat = "EEEE HH:mm"
        // what they write first shows on the Lock Screen, so it's never explicit
        let system = Prompts.companion(c, now: day.string(from: Date()))
        let talk = CompanionTalk.transcript(c.explicit ? CompanionVoice.calm(chat.messages) : chat.messages, name: c.name, most: 10, letters: 2500)
        var said = chat.messages.filter { $0.role == .assistant && $0.modelLabel == CompanionTalk.first }.suffix(3).map(\.text)
        for (slot, t) in slots {
            let knows = Remembering.fitting(c.memories, to: talk, today: t.at, most: 6).map(\.text).joined(separator: "; ")
            var ask = talk.isEmpty ? "" : "Your latest talk:\n\(talk)\n\n"
            if !knows.isEmpty { ask += "What you know about the user: \(knows).\n" }
            if !said.isEmpty { ask += "You already wrote: \(said.joined(separator: " / ")). Write something else.\n" }
            ask += Prompts.firstText(t.why, at: time.string(from: t.at))
            guard let raw = try? await model.ask(ask, system: system, maxTokens: 120, lively: true), !Task.isCancelled else { return }
            guard let text = CompanionTalk.clean(raw, name: c.name), let i = kept.ahead.firstIndex(where: { $0.id == slot }), kept.ahead[i].at > Date() else { continue }
            said.append(text)
            kept.ahead[i].text = text
            kept.ahead[i].written = true
            let a = kept.ahead[i]
            save()
            await notify(a, from: c, chat: chat.id)
            if t.photo, PhoneState.now.heat < .warm { photo(for: a.id, chat: chat.id) }
        }
        deliver()
    }

    /// A photo made now for a message that's shown later.
    private func photo(for ahead: UUID, chat: UUID) {
        guard let a = kept.ahead.first(where: { $0.id == ahead }), let c = CompanionStore.shared.companion(a.companion) else { return }
        CompanionPictures.shared.photo(c.id, PhotoAsk(c.photos, hour: Calendar.current.component(.hour, from: a.at))) { [weak self] made in
            guard let self, let i = self.kept.ahead.firstIndex(where: { $0.id == ahead }) else { AttachmentStore.remove(made); return }
            self.kept.ahead[i].photo = made
            self.save()
            let a = self.kept.ahead[i]
            Task { await self.notify(a, from: c, chat: chat) }
        }
    }

    private func notify(_ a: Ahead, from c: Companion, chat: UUID) async {
        guard kept.ahead.contains(where: { $0.id == a.id }) else { return }   // taken back meanwhile
        let content = UNMutableNotificationContent()
        content.title = c.name
        content.body = a.text
        content.sound = .default
        content.threadIdentifier = "companion-\(c.id)"
        content.userInfo = ["conversation": chat.uuidString]
        if let p = a.photo {
            // iOS moves the file it's given
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("companion-\(a.id).png")
            try? FileManager.default.removeItem(at: copy)
            if (try? FileManager.default.copyItem(at: AttachmentStore.url(p), to: copy)) != nil, let x = try? UNNotificationAttachment(identifier: "photo", url: copy) { content.attachments = [x] }
        }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, a.at.timeIntervalSinceNow), repeats: false)
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "companion-\(a.id)", content: content, trigger: trigger))
    }
}
