/*
 * LeftOff.swift — replies that were being written when the app was left or closed.
 *
 * iOS gives an app half a minute after it's left, then holds it still, and may close it
 * altogether. What was being written is noted on disk, so it goes on when the app is back:
 * followed from the PC if that wrote it, or else asked again.
 */

import SwiftUI
import HubKit

@MainActor
final class LeftOff {
    static let shared = LeftOff()

    private struct Entry: Codable {
        var model: ModelRef?
        var since = Date()
        /// The app wasn't in front when it was last heard of. If it was, something went wrong.
        var left = false
        var tries = 0
        /// A search from Home, and where it looked.
        var focus: String?
        var picture = false
        /// Someone else's words started it (a routine that got a message): it still asks before it acts.
        var outside: Bool?
    }

    private var entries: [UUID: Entry] = [:]
    /// Being written by this app right now.
    private var live: Set<UUID> = []
    /// Not at the start: iOS also starts the app in the background, when something arrives.
    private var isHere = false
    private var leftAt = Date.distantPast, backAt = Date.distantPast
    private var opened = false
    private static let file = HubPaths.root.appendingPathComponent("leftoff.plist")

    private init() {
        if let d = try? Data(contentsOf: Self.file), let e = try? PropertyListDecoder().decode([UUID: Entry].self, from: d) { entries = e }
    }

    private func save() { try? PropertyListEncoder().encode(entries).write(to: Self.file, options: .atomic) }

    // MARK: what's being written

    func began(_ chat: UUID, model: ModelRef?, focus: String? = nil, picture: Bool = false) {
        guard !UIDemo.isOn else { return }
        entries[chat] = Entry(model: model, left: !isHere, tries: live.contains(chat) ? entries[chat]?.tries ?? 0 : 0, focus: focus, picture: picture, outside: AppTools.startedOutside ? true : nil)
        live.insert(chat)
        save()
    }

    func ended(_ chat: UUID) {
        live.remove(chat)
        if entries.removeValue(forKey: chat) != nil { save() }
    }

    /// A message that came in while nothing could answer it: it's answered when the app is next opened.
    func owes(_ chat: UUID, model: ModelRef?) {
        guard !live.contains(chat) else { return }
        entries[chat] = Entry(model: model, left: true)
        save()
    }

    // MARK: leaving and coming back

    func changed(_ phase: ScenePhase) {
        if phase == .background { leftAt = Date() }
        if phase == .active, !isHere { backAt = Date() }
        isHere = phase == .active
        guard !entries.isEmpty else { return }
        for k in entries.keys where live.contains(k) { entries[k]?.left = !isHere }
        save()
    }

    /// The app was in the background at some time since then: a broken connection is no surprise.
    func wasLeft(since: Date) -> Bool { leftAt > since || !isHere }
    /// In front, and long enough for the connections to be back.
    var isSettled: Bool { isHere && Date().timeIntervalSince(backAt) > 20 }
    /// Waits until the app is in front.
    func front() async { while !isHere, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(300)) } }

    // MARK: going on

    /// Goes on with what an earlier run of the app was writing.
    func pickUp() {
        guard !UIDemo.isOn else { return }
        let hub = HubServices.shared, link = PCLink.shared
        let first = !opened
        if isHere { opened = true }
        for (chat, e) in entries.sorted(by: { $0.value.since > $1.value.since }) where !live.contains(chat) {
            guard let conv = hub.store.conversation(chat), let asked = conv.messages.last(where: { $0.role == .user }) else { ended(chat); continue }
            let job = e.focus == nil ? link.unfinished(in: chat, after: asked.id) : nil
            // closed by the user or by iOS: it goes on. Closed by a crash: not into the same one again.
            guard job != nil || (e.left && e.tries < 3 && !e.picture && e.since > Date().addingTimeInterval(-43_200)) else {
                ended(chat)
                DiagnosticsCenter.shared.log("left off: not going on, \(e.left ? "left" : "in front"), \(e.tries) tries")
                hub.store.update(chat, touch: false) { c in
                    let why = "The app closed before this was done."
                    if let i = c.messages.indices.last, c.messages[i].role == .assistant, c.messages[i].toolCalls.isEmpty { c.messages[i].error = c.messages[i].error ?? why }
                    else { c.messages.append(Message(role: .assistant, parts: [], error: why)) }
                }
                continue
            }
            if e.focus == nil, hub.runner.isRunning { continue }   // one at a time: when the app is next opened
            live.insert(chat)
            entries[chat]?.tries += 1
            entries[chat]?.left = !isHere
            save()
            DiagnosticsCenter.shared.log("left off: goes on, \(job != nil ? "from the PC" : e.focus != nil ? "a search" : conv.messages.last?.canGoOn == true ? "from its last word" : "asked again")")
            var page: AppPage = conv.companionId.map { .companion($0) } ?? .chat(chat)
            if let f = e.focus {
                guard let model = e.model ?? conv.model, let s = AnswerSession(goingOn: conv, focus: AnswerFocus(rawValue: f) ?? .web, model: model) else { ended(chat); continue }
                let id = UUID()
                hub.router.answers[id] = s
                page = .answer(id)
                if !first || !hub.router.path.isEmpty { hub.router.push(page); continue }
            } else {
                if let job { link.follows(job) }
                AppTools.$startedOutside.withValue(e.outside == true) { hub.runner.goOn(chat, model: e.model ?? conv.model, job: job) }
            }
            // the app starts where it was
            if first, isHere, hub.router.path.isEmpty, hub.router.pending == nil { hub.router.open(page) }
        }
    }
}
