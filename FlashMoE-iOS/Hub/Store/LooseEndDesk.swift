/*
 * LooseEndDesk.swift — loose ends: what the user said they'd do. When nothing else is on, a model
 * on the phone or the PC reads their own words in chats, recordings and the journal for it; for
 * chats and recordings plain rules do without one (LooseReading, HubKit). Never a cloud model.
 *
 * What was found in the journal is kept beside it, readable only while the phone is unlocked, and
 * is only shown behind its lock. The one message a day is off until it's switched on, and never
 * comes from the journal. The log gets counts, never words.
 */

import Foundation
import HubKit
import Observation
import SwiftUI
import UserNotifications

@MainActor
@Observable
final class LooseEndDesk {
    static let shared = LooseEndDesk()
    static let findKey = "hub.loose.find", atKey = "hub.loose.at"
    static var finds: Bool { UserDefaults.standard.object(forKey: findKey) as? Bool ?? true }

    private struct Kept: Codable {
        var ends = LooseEnds()
        /// chat or recording → how far it was read
        var read: [String: Date] = [:]

        init(ends: LooseEnds, read: [String: Date]) { self.ends = ends; self.read = read }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            ends = try c.decodeIfPresent(LooseEnds.self, forKey: .ends) ?? LooseEnds()
            read = try c.decodeIfPresent([String: Date].self, forKey: .read) ?? [:]
        }
    }
    private struct KeptOwn: Codable {
        var ends = LooseEnds()
        /// entry → how many letters of it were read
        var read: [String: Int] = [:]
    }

    /// From chats and recordings.
    private(set) var ends = LooseEnds()
    /// From the journal.
    private(set) var own = LooseEnds()
    /// Minutes after midnight for the one message a day; nil: there's none.
    private(set) var tellsAt: Int?

    @ObservationIgnored private var readTo: [String: Date] = [:]
    @ObservationIgnored private var ownRead: [String: Int] = [:]
    /// The file is there and can't be read: nothing is written over it.
    @ObservationIgnored private var isShut = false
    @ObservationIgnored private var hasOwn = false
    @ObservationIgnored private var waits: Task<Void, Never>?
    /// The chat's own model, for a phone without Apple Intelligence.
    @ObservationIgnored private var near: ModelRef?
    @ObservationIgnored private var readsJournal = false

    private static let file = HubPaths.root.appendingPathComponent("loose.plist")
    private static let ownFile = HubPaths.dir("journal").appendingPathComponent("loose.json")
    /// How far back it looks the first time.
    private static let firstLook = 14 * 86_400.0

    private init() {
        tellsAt = UserDefaults.standard.object(forKey: Self.atKey) as? Int
        load()
    }

    /// Before the phone was unlocked for the first time the file can't be read yet: it's tried again when the app is opened.
    private func load() {
        isShut = false
        guard !UIDemo.isOn, FileManager.default.fileExists(atPath: Self.file.path) else { return }
        guard let d = try? Data(contentsOf: Self.file) else { isShut = true; return }
        if let k = try? PropertyListDecoder().decode(Kept.self, from: d) { ends = k.ends; readTo = k.read } else { HubPaths.putAside(Self.file) }
    }

    private func save() {
        guard !isShut, !UIDemo.isOn else { return }
        do { try PropertyListEncoder().encode(Kept(ends: ends, read: readTo)).write(to: Self.file, options: .atomic) }
        catch { DiagnosticsCenter.shared.recordError("loose ends", "saving failed (\((error as NSError).code))") }
    }

    /// With the journal: its files can only be read while the phone is unlocked.
    func openOwn() {
        guard !hasOwn, !UIDemo.isOn, JournalStore.shared.isOpen else { return }
        guard FileManager.default.fileExists(atPath: Self.ownFile.path) else { hasOwn = true; return }
        guard let d = try? Data(contentsOf: Self.ownFile) else { return }
        if let k = try? JSONDecoder().decode(KeptOwn.self, from: d) { own = k.ends; ownRead = k.read } else { HubPaths.putAside(Self.ownFile) }
        hasOwn = true
    }

    private func saveOwn() {
        guard hasOwn, !UIDemo.isOn else { return }
        do { try JSONEncoder().encode(KeptOwn(ends: own, read: ownRead)).write(to: Self.ownFile, options: [.atomic, .completeFileProtection]) }
        catch { DiagnosticsCenter.shared.recordError("loose ends", "saving the journal's failed (\((error as NSError).code))") }
    }

    // MARK: the list

    /// What's due now and isn't from the journal, for Home.
    var due: LooseEnd? { ends.groups().due.first }
    /// Whether one was said to a private model: on Home no cloud model gets to see that either.
    func staysHere(_ id: UUID) -> Bool {
        guard let p = ends[id]?.place else { return true }
        return p.kind == .journal || p.kind == .chat && AppPage.chat(p.id).staysHere
    }

    private func isOwn(_ e: LooseEnd) -> Bool { e.place.kind == .journal }

    private func change(_ e: LooseEnd, _ how: (inout LooseEnds) -> Void) {
        if isOwn(e) { how(&own); saveOwn() } else { how(&ends); plan() }
    }

    func close(_ e: LooseEnd, as state: LooseEnd.State = .done) {
        change(e) { $0.close(e.id, as: state) }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: e.told.map { Self.notice($0) })
    }

    func put(_ e: LooseEnd, off days: Int) {
        let c = Calendar.current, day = c.date(byAdding: .day, value: days, to: Date()) ?? Date()
        change(e) { $0.put(e.id, off: NamedDay.written(day, c)) }
    }

    func restore(_ e: LooseEnd) { change(e) { $0.restore(e) } }

    /// Adds it to Reminders, after the user said yes to it.
    func remind(_ e: LooseEnd) async throws {
        var said: [String: JSONValue] = ["title": .string(e.text)]
        if let due = Self.time(for: e) { said["due"] = .string(due) }
        let out = try await RemindersAddTool().run(.object(said), context: ToolContext(conversationId: e.place.id))
        if out.isError { throw ProviderError(out.text) }
        close(e)
    }

    /// When a reminder comes: at nine on its day, or in an hour when that's today or gone.
    private static func time(for e: LooseEnd) -> String? {
        guard let due = e.due else { return nil }
        let today = NamedDay.written(Date())
        if due > today { return "\(due) 09:00" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: Date().addingTimeInterval(3600))
    }

    // MARK: one message a day

    static let category = UNNotificationCategory(identifier: "loose", actions: [
        UNNotificationAction(identifier: "looseDone", title: "Done", options: []),
        UNNotificationAction(identifier: "looseLater", title: "Tomorrow", options: []),
    ], intentIdentifiers: [], options: [])

    func tell(at minutes: Int?) {
        tellsAt = minutes
        if let minutes { UserDefaults.standard.set(minutes, forKey: Self.atKey) } else { UserDefaults.standard.removeObject(forKey: Self.atKey) }
        plan()
    }

    private static func notice(_ day: String) -> String { "loose-\(day)" }

    /// Sets the messages of the next two weeks: LooseEnds picks one for a day at most, or none.
    private func plan() {
        guard !UIDemo.isOn, !isShut else { return }
        let c = Calendar.current, now = Date()
        ends.plan(from: now, minutes: tellsAt)
        save()
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: (0..<15).compactMap { c.date(byAdding: .day, value: $0, to: now) }.map { Self.notice(NamedDay.written($0, c)) })
        for p in ends.planned {
            guard let e = ends[p.end] else { continue }
            let content = UNMutableNotificationContent()
            content.title = e.text
            content.body = e.reason(on: p.at)
            content.sound = .default
            content.categoryIdentifier = Self.category.identifier
            content.userInfo = ["loose": e.id.uuidString]
            center.add(UNNotificationRequest(identifier: Self.notice(NamedDay.written(p.at, c)), content: content, trigger: UNCalendarNotificationTrigger(
                dateMatching: c.dateComponents([.year, .month, .day, .hour, .minute], from: p.at), repeats: false)))
        }
    }

    /// The message, or a button on it.
    func tapped(_ action: String, _ id: String) {
        let e = UUID(uuidString: id).flatMap { ends[$0] }
        switch action {
        case "looseDone": if let e { close(e) }
        case "looseLater": if let e { put(e, off: 1) }
        case UNNotificationDismissActionIdentifier: break
        default: HubServices.shared.router.open(.looseEnds)
        }
    }

    // MARK: when it reads

    /// Its page: what was said in a chat or an entry that's gone isn't on it.
    func opened() {
        openOwn()
        guard !isShut, !UIDemo.isOn else { return }
        tidy()
    }

    func changed(_ phase: ScenePhase) {
        if isShut, phase == .active { load() }
        guard !UIDemo.isOn, !isShut else { return }
        switch phase {
        case .active: tidy(); plan(); soon(20)
        // a chat that was deleted doesn't come up again in a message
        case .background: tidy(); plan()
        default: break
        }
    }

    /// A chat was sealed until now: what was said in it by then isn't read.
    func passOver(_ chat: UUID) {
        guard !isShut else { return }
        readTo[chat.uuidString] = Date()
        save()
    }

    /// A reply ended.
    func replied(model: ModelRef) {
        if JournalMind.isPrivate(model) { near = model }
        soon(AppleIntelligence.unavailableReason == nil ? 15 : 60)
    }

    /// Someone in a recording got a name: what they said may be the user's now, or somebody else's.
    func named() {
        guard !isShut, !UIDemo.isOn else { return }
        tidy()
        soon(20)
    }

    /// The journal is open: its entries may be read too, by the model that reads it anyway.
    func journalOpened() {
        openOwn()
        readsJournal = true
        soon(30)
    }

    /// Once it's quiet. Memory and the journal's own reading go first.
    private func soon(_ seconds: Double) {
        guard Self.finds, !UIDemo.isOn, !isShut else { return }
        waits?.cancel()
        waits = Task {
            try? await Task.sleep(for: .seconds(seconds))
            for _ in 0..<30 {
                if Task.isCancelled { return }
                if self.isFree {
                    WorkAhead.shared.start { await self.read() }
                    return
                }
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    private var isFree: Bool {
        let s = PhoneState.now
        return s.heat < .hot && !s.lowPower && !HubServices.shared.runner.isRunning && !WorkAhead.shared.isBusy
            && !PhoneWork.isMaking && !Tonight.shared.isRunning
    }

    /// Whether what's said in a chat may stand on a page of its own and come up in a message. A sealed
    /// chat's words stay in it; a companion's, a widget's and a profile's chat isn't the user's own list.
    private static func mayRead(_ c: Conversation) -> Bool {
        !c.isPictureStudio && Sealing.may(c.sealed, .share) && MemoryStore.chat(c.id) != nil
    }

    /// What was said in a chat or a recording that's gone goes, and so does what's in a chat that was
    /// sealed since, or said by somebody else now that the voices have names.
    func tidy() {
        let hub = HubServices.shared, recordings = RecordingStore.shared, was = ends
        ends.tidy { p in
            switch p.kind {
            case .chat:
                if let c = hub.store.conversation(p.id) { return Self.mayRead(c) }
                return hub.store.conversations.isEmpty && FileManager.default.fileExists(atPath: HubPaths.conversations.appendingPathComponent("\(p.id.uuidString).json").path)
            case .recording:
                if let r = recordings.recording(p.id) { return r.talk == nil && LooseReading.isMine(r.lines, at: p.start) }
                return recordings.items.isEmpty && FileManager.default.fileExists(atPath: RecordingStore.dir.appendingPathComponent("\(p.id.uuidString).m4a").path)
            case .journal: return false
            }
        }
        if ends != was {
            let gone = Set(was.all.map(\.id)).subtracting(ends.all.map(\.id))
            let days = was.all.filter { gone.contains($0.id) }.flatMap(\.told) + was.planned.filter { gone.contains($0.end) }.map { NamedDay.written($0.at) }
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: days.map { Self.notice($0) })
            plan()
        }
        guard hasOwn, JournalStore.shared.isOpen else { return }
        let before = own
        own.tidy { p in JournalStore.shared.entry(p.id) != nil }
        if own != before { saveOwn() }
    }

    // MARK: reading

    private struct Source {
        let key: String
        let last: Date
        let lines: [LooseReading.Line]
    }

    private func read() async {
        let new = sources()
        // a chat's own model has to put that chat aside, so only for what's worth it; Apple's doesn't
        let model = (AppleIntelligence.unavailableReason == nil ? HubServices.shared.providers.appleModel : nil) ?? near
        var found = 0
        for group in Self.packed(new) {
            let from = group.map { readTo[$0.key] }
            guard let f = await find(group.flatMap(\.lines), open: ends.open, with: model, from: SentFrom(page: AppPlace.loose.name)) else { return }
            guard Self.finds, from == group.map({ readTo[$0.key] }) else { continue }
            ends.take(f)
            tidy()   // a chat may have been sealed or deleted meanwhile
            for s in group { readTo[s.key] = s.last }
            found += f.new.count
            save()
        }
        if found > 0 { plan() }
        if !new.isEmpty { DiagnosticsCenter.shared.log("loose ends: read \(new.count), \(found) found, \(ends.open.count) open") }
        near = nil
        if readsJournal { await readJournal() }
    }

    /// Chats and recordings with something new in them.
    private func sources() -> [Source] {
        let hub = HubServices.shared, first = Date().addingTimeInterval(-Self.firstLook)
        var out: [Source] = []
        for c in hub.store.conversations {
            let key = c.id.uuidString, from = max(readTo[key] ?? first, first)
            guard c.updatedAt > from, let last = c.messages.last?.createdAt, last > from, Self.mayRead(c) else { continue }
            let lines = LooseReading.lines(in: CompanionVoice.calm(c.messages), after: from, place: .init(.chat, c.id, title: c.title))
            out.append(Source(key: key, last: last, lines: lines))
        }
        let recordings = RecordingStore.shared
        // two voices talking a text through aren't the user; who says what may still be on its way
        for r in recordings.items where r.date > first && r.segments != nil && r.talk == nil && recordings.transcribing[r.id] == nil && !recordings.finding.contains(r.id) {
            // read again once the voices are told apart and one of them is theirs
            let key = r.id.uuidString + ((r.speakers?.count ?? 0) > 1 ? " me" : "")
            guard readTo[key] == nil, let said = LooseReading.mine(r.lines) else { continue }
            out.append(Source(key: key, last: r.date, lines: LooseReading.lines(in: said, said: r.date, place: .init(.recording, r.id, title: r.title))))
        }
        return out.sorted { $0.last < $1.last }
    }

    /// Short chats together, as many as a small model reads at once.
    private static func packed(_ all: [Source], letters: Int = 3000) -> [[Source]] {
        var out: [[Source]] = [], room = 0
        for s in all {
            let n = s.lines.reduce(0) { $0 + $1.text.count }
            if out.isEmpty || n > room { out.append([s]); room = letters - n } else { out[out.count - 1].append(s); room -= n }
        }
        return out
    }

    /// nil when something of the user's came first.
    private func find(_ lines: [LooseReading.Line], open: [LooseEnd], with ref: ModelRef?, from: SentFrom) async -> LooseReading.Found? {
        let hub = HubServices.shared
        let (worth, ruled) = await Self.aside { (LooseReading.worth(lines, done: !open.isEmpty), LooseReading.byRule(lines, open: open)) }
        guard !Task.isCancelled else { return nil }
        guard !worth.isEmpty, let ref, JournalMind.isPrivate(ref), let r = try? ProviderFactory.make(ref, providers: hub.providers, engine: hub.engine) else { return ruled }
        let one = OneShot(provider: AskedFrom(from, r.provider), model: ref.model), known = Array(open.prefix(26))
        var out = LooseReading.Found(closed: ruled.closed)
        // a meeting of hours: the rules read what's left of it
        for (i, part) in LooseReading.portions(worth).enumerated() {
            let said = Set(part.map(\.text)), plain = ruled.new.filter { said.contains($0.sentence) }
            guard i < 6 else { out.new += plain; continue }
            let reply = try? await one.ask(LooseReading.prompt(part, open: known), system: "You keep a list of what someone said they would do. Reply with the lines only.", maxTokens: 240)
            guard !Task.isCancelled else { return nil }
            guard let f = await Self.aside({ LooseReading.read(reply ?? "", lines: part, all: lines, open: known) }) else { out.new += plain; continue }
            out.new += f.new
            out.closed += f.closed.filter { !out.closed.contains($0) }
        }
        return out
    }

    /// The rules take a moment over hours of talk: not where the screen is drawn.
    private nonisolated static func aside<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await Task.detached(priority: .utility) { work() }.value
    }

    /// The journal is only for a private model: without one it isn't read at all.
    private func readJournal() async {
        readsJournal = false
        let store = JournalStore.shared, first = Date().addingTimeInterval(-Self.firstLook)
        guard hasOwn, store.isOpen, let ref = JournalMind.shared.model, JournalMind.isPrivate(ref) else { return }
        var found = 0
        for e in store.entries.filter({ $0.at > first }).reversed() {
            let text = ([e.text] + e.debrief.map(\.answer)).joined(separator: "\n"), key = e.id.uuidString
            guard ownRead[key] != text.count else { continue }
            // a hard day is no list of things to do
            let lines = JournalReading.isWorrying(text) ? [] : LooseReading.lines(in: [(nil, text)], said: e.at, place: .init(.journal, e.id, title: NavItem.journal.title))
            guard let f = await find(lines, open: own.open, with: ref, from: SentFrom(page: NavItem.journal.title, isShut: true)) else { return }
            guard Self.finds, store.entry(e.id) != nil else { continue }
            own.take(f)
            ownRead[key] = text.count
            found += f.new.count
            saveOwn()
        }
        if found > 0 { DiagnosticsCenter.shared.log("loose ends: \(found) found in the journal") }
    }
}
