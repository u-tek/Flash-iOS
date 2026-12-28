/*
 * JournalStore.swift — the journal, kept on the phone: one JSON file for each entry, readable
 * only while the phone is unlocked, and what it remembers and its settings beside them.
 */

import CoreTransferable
import Foundation
import HubKit
import Observation
import UIKit
import UniformTypeIdentifiers
import UserNotifications

@MainActor
@Observable
final class JournalStore {
    static let shared = JournalStore()

    struct Settings: Codable, Equatable {
        /// Minutes after midnight at which it asks; nil: it doesn't.
        var asksAt: Int?
        var locked = false
        var companions = false
        /// Sleep and steps from Health stand beside the days.
        var health = false
        /// Nil: the model on this phone that answers anyway.
        var model: ModelRef?

        init() {}
        // a field added later mustn't make an older file unreadable
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            asksAt = try? c.decodeIfPresent(Int.self, forKey: .asksAt)
            locked = (try? c.decodeIfPresent(Bool.self, forKey: .locked)) ?? false
            companions = (try? c.decodeIfPresent(Bool.self, forKey: .companions)) ?? false
            health = (try? c.decodeIfPresent(Bool.self, forKey: .health)) ?? false
            model = try? c.decodeIfPresent(ModelRef.self, forKey: .model)
        }
    }

    private struct About: Codable {
        var known: [Remembered] = []
        var settings = Settings()
        /// Entries no model has gone through yet.
        var unread: [UUID] = []
        /// The question a model wrote for one day.
        var question: String?
        var asked: Date?
        /// What a model on this phone said about a month ("2026-12"), and what was written when it did.
        var months: [String: Told] = [:]
        struct Told: Codable { var stamp: String, text: String }

        init() {}
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            known = try c.decodeIfPresent([Remembered].self, forKey: .known) ?? []
            settings = try c.decodeIfPresent(Settings.self, forKey: .settings) ?? Settings()
            unread = (try? c.decodeIfPresent([UUID].self, forKey: .unread)) ?? []
            question = try? c.decodeIfPresent(String.self, forKey: .question)
            asked = try? c.decodeIfPresent(Date.self, forKey: .asked)
            months = (try? c.decodeIfPresent([String: Told].self, forKey: .months)) ?? [:]
        }
    }

    /// Newest first.
    private(set) var entries: [JournalEntry] = []
    /// The one being written, before it's done.
    private(set) var draft: JournalEntry?
    private(set) var counts = JournalCounts([])
    private(set) var series: [JournalSeries] = []
    /// Words written on each day.
    private(set) var days: [Date: Int] = [:]
    private var about = About()
    /// The files can't be read while the phone is locked: nothing is shown or saved until they have been.
    private(set) var isOpen = false
    /// The write page starts listening right away.
    @ObservationIgnored var talks = false

    private static let folder = HubPaths.dir("journal")
    private static func file(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).json") }
    private static let aboutFile = folder.appendingPathComponent("about.json")
    private static let draftFile = folder.appendingPathComponent("draft.json")
    @ObservationIgnored private var saving: Task<Void, Never>?

    /// Something's written, without reading it.
    static var isKept: Bool { FileManager.default.fileExists(atPath: aboutFile.path) || FileManager.default.fileExists(atPath: draftFile.path) }

    private init() { open() }

    // MARK: reading and writing the files

    func open() {
        guard !UIDemo.isOn, UIApplication.shared.isProtectedDataAvailable else { return }
        if isOpen { takeIn(); return }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        do {
            if FileManager.default.fileExists(atPath: Self.aboutFile.path) { about = try d.decode(About.self, from: Data(contentsOf: Self.aboutFile)) }
            var all: [JournalEntry] = []
            for f in try FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)
            where f.pathExtension == "json" && UUID(uuidString: f.deletingPathExtension().lastPathComponent) != nil {
                do { all.append(try d.decode(JournalEntry.self, from: Data(contentsOf: f))) }
                catch { DiagnosticsCenter.shared.log("journal: one entry can't be read (\((error as NSError).code))") }
            }
            entries = all.sorted { $0.at > $1.at }
            draft = try? d.decode(JournalEntry.self, from: Data(contentsOf: Self.draftFile))
            isOpen = true
            takeIn()
            count()
            schedule()
        } catch {
            DiagnosticsCenter.shared.log("journal: can't be opened now (\((error as NSError).code))")
        }
    }

    // MARK: written from outside

    private static let arrived = "arrived-"

    /// Written down from Siri or a shortcut, without opening the journal. With the phone locked it
    /// waits in a file that can be written then, but not read, until the journal is opened.
    func add(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !UIDemo.isOn else { return false }
        let e = JournalEntry(at: Date(), text: t), coder = JSONEncoder()
        coder.dateEncodingStrategy = .iso8601
        do {
            try coder.encode(e).write(to: Self.folder.appendingPathComponent("\(Self.arrived)\(e.id.uuidString).json"), options: .completeFileProtectionUnlessOpen)
        } catch {
            DiagnosticsCenter.shared.recordError("journal", "adding failed (\((error as NSError).code))")
            return false
        }
        open()
        return true
    }

    /// What was written from outside becomes entries like the others.
    private func takeIn() {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        var isNew = false
        for f in files where f.lastPathComponent.hasPrefix(Self.arrived) {
            guard let e = try? d.decode(JournalEntry.self, from: Data(contentsOf: f)) else { continue }
            if !entries.contains(where: { $0.id == e.id }) {
                write(e, to: Self.file(e.id))
                guard FileManager.default.fileExists(atPath: Self.file(e.id).path) else { continue }
                entries.append(e)
                about.unread.append(e.id)
                about.months[JournalMonth.key(of: e.at)] = nil
                isNew = true
            }
            try? FileManager.default.removeItem(at: f)
        }
        guard isNew else { return }
        entries.sort { $0.at > $1.at }
        saveAbout()
        count()
        schedule()
    }

    private func write<T: Encodable>(_ value: T, to file: URL) {
        guard isOpen, !UIDemo.isOn else { return }
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        do { try e.encode(value).write(to: file, options: [.atomic, .completeFileProtection]) }
        catch {
            DiagnosticsCenter.shared.recordError("journal", "saving failed (\((error as NSError).code))")
            AskStage.shared.say("The journal couldn't be saved")
        }
    }

    /// Again when the page is opened: the run and "today" depend on what day it is.
    func count() {
        counts = JournalCounts(entries)
        series = JournalSeries.all(entries, health: HealthDays.shared.days)
        days = entries.reduce(into: [:]) { $0[JournalCounts.day($1.at), default: 0] += max(1, $1.words) }
    }

    // MARK: entries

    func entry(_ id: UUID?) -> JournalEntry? { id == nil ? nil : draft?.id == id ? draft : entries.first { $0.id == id } }

    /// The page to write on: the one left halfway, or an empty one.
    func page() -> UUID {
        if let d = draft {
            if d.text.isEmpty, d.photos.isEmpty { draft?.at = Date() }
            return d.id
        }
        let new = JournalEntry(at: Date(), text: "")
        draft = new
        return new.id
    }

    /// While it's being written. Saved a moment later, so nothing is lost if the app closes.
    func type(_ text: String, in id: UUID) {
        guard var e = entry(id), e.text != text else { return }
        e.text = text
        set(e)
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.8))
            if !Task.isCancelled { self?.keep(id) }
        }
    }

    func update(_ id: UUID, _ change: (inout JournalEntry) -> Void) {
        guard var e = entry(id) else { return }
        change(&e)
        set(e)
        keep(id)
        if draft?.id != id { count() }
    }

    private func set(_ e: JournalEntry) {
        if draft?.id == e.id { draft = e } else if let i = entries.firstIndex(where: { $0.id == e.id }) { entries[i] = e }
    }

    private func keep(_ id: UUID) {
        saving?.cancel()
        if let d = draft, d.id == id { write(d, to: Self.draftFile) } else if let e = entry(id) { write(e, to: Self.file(id)) }
    }

    /// The page is done: it's an entry from here on. False when there's nothing on it.
    @discardableResult
    func finish(_ id: UUID) -> Bool {
        guard var e = entry(id) else { return false }
        e.text = e.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !e.text.isEmpty || !e.photos.isEmpty else { return false }
        if draft?.id == id {
            // one begun on another day belongs to the day it's finished
            if JournalCounts.day(e.at) != JournalCounts.day(Date()) { e.at = Date() }
            entries.insert(e, at: 0)
            entries.sort { $0.at > $1.at }
            draft = nil
            try? FileManager.default.removeItem(at: Self.draftFile)
        } else { set(e) }
        write(e, to: Self.file(id))
        if !about.unread.contains(id), !e.text.isEmpty { about.unread.append(id) }
        // what was due today or yesterday has been asked about
        for i in about.known.indices where !about.known[i].isYearly && (-1...0).contains(Remembering.days(until: about.known[i], from: Date()) ?? 99) {
            about.known[i].followedUp = true
        }
        about.months[JournalMonth.key(of: e.at)] = nil
        saveAbout()
        count()
        schedule()
        return true
    }

    /// Just deleted, and still to be had back.
    private(set) var gone: JournalEntry?
    @ObservationIgnored private var goes: Task<Void, Never>?

    /// Deletes an entry, with a few seconds to change your mind.
    func take(_ id: UUID) {
        guard let e = entries.first(where: { $0.id == id }) else { return }
        letGo()
        remove(id, photos: false)
        gone = e
        goes = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { self?.letGo() }
        }
    }

    func bringBack() {
        guard let e = gone else { return }
        goes?.cancel()
        gone = nil
        entries.insert(e, at: 0)
        entries.sort { $0.at > $1.at }
        write(e, to: Self.file(e.id))
        if e.numbers.isEmpty, e.did.isEmpty, e.topics.isEmpty, !e.text.isEmpty { about.unread.append(e.id); saveAbout() }
        count()
        schedule()
    }

    private func letGo() {
        goes?.cancel()
        gone?.photos.forEach(AttachmentStore.remove)
        gone = nil
    }

    func remove(_ id: UUID, photos: Bool = true) {
        saving?.cancel()
        if photos { entry(id)?.photos.forEach(AttachmentStore.remove) }
        if draft?.id == id {
            draft = nil
            try? FileManager.default.removeItem(at: Self.draftFile)
        } else {
            // the words about its month may be about it
            if let e = entry(id) { about.months[JournalMonth.key(of: e.at)] = nil }
            entries.removeAll { $0.id == id }
            try? FileManager.default.removeItem(at: Self.file(id))
            Task { await FindShelf.journal.drop(FindThing.id(entry: id)) }
        }
        about.unread.removeAll { $0 == id }
        saveAbout()
        count()
        schedule()
    }

    /// A photo beside the text, as hard to get at as the text is.
    func add(_ a: Attachment, to id: UUID) {
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: AttachmentStore.url(a).path)
        update(id) { $0.photos.append(a) }
    }

    // MARK: what it remembers

    var known: [Remembered] { about.known }
    var unread: [UUID] { about.unread }

    func remember(_ new: [Remembered]) {
        about.known = Remembering.merge(new, into: about.known, most: 400)
        saveAbout()
    }

    func forget(_ text: String) {
        about.known.removeAll { $0.text == text }
        saveAbout()
    }

    /// What a model made of an entry. What the user said themselves about it stays.
    func note(_ n: JournalReading.Notes, on id: UUID) {
        about.unread.removeAll { $0 == id }
        update(id) { e in
            if e.mood == nil { e.mood = n.mood }
            e.numbers = n.numbers; e.did = n.did; e.topics = n.topics
        }
        remember(n.keep)
    }

    func skip(_ id: UUID) { about.unread.removeAll { $0 == id }; saveAbout() }

    // MARK: what was said about a month

    /// Only while the month says what it said then.
    func words(about m: JournalMonth) -> String? { about.months[m.key].flatMap { $0.stamp == m.stamp ? $0.text : nil } }

    func keep(_ words: String, about m: JournalMonth) {
        // an entry was changed or deleted in the meantime
        guard JournalMonth(m.first, of: entries).stamp == m.stamp else { return }
        about.months[m.key] = About.Told(stamp: m.stamp, text: words)
        saveAbout()
    }

    private func saveAbout() { write(about, to: Self.aboutFile) }

    // MARK: today's question

    var question: String {
        if let q = about.question, let d = about.asked, JournalCounts.day(d) == JournalCounts.day(Date()) { return q }
        return JournalQuestions.today(known)
    }
    var hasQuestion: Bool { about.question != nil && about.asked.map { JournalCounts.day($0) == JournalCounts.day(Date()) } == true }
    func ask(_ q: String) { about.question = q; about.asked = Date(); saveAbout() }

    // MARK: settings

    var settings: Settings {
        get { about.settings }
        set {
            let asks = newValue.asksAt != about.settings.asksAt
            about.settings = newValue
            saveAbout()
            if asks { schedule() }
        }
    }

    /// The names it counts and the subjects, as they've been written so far.
    var names: [String] { series.map(\.name).filter { $0 != JournalSeries.mood } + more }
    /// Counted once or twice so far: not charts yet, but the same name should be used again.
    private var more: [String] {
        let have = Set(series.map(\.name))
        var out: [String] = []
        for n in entries.prefix(60).flatMap({ $0.numbers.map(\.name) + $0.did }) where !have.contains(n) && !out.contains(n) { out.append(n) }
        return out
    }
    var topics: [String] { counts.topics.map(\.name) }

    var markdown: String {
        JournalEntry.markdown(entries) { $0.formatted(date: .complete, time: .shortened) }
    }

    // MARK: asking at a set time

    /// One notification a day for the next two weeks, none on a day that's written already.
    /// It never says what's in the journal.
    private func schedule() {
        guard !UIDemo.isOn else { return }
        let center = UNUserNotificationCenter.current(), c = Calendar.current, days = 0..<14
        center.removePendingNotificationRequests(withIdentifiers: days.map { "journal-\($0)" })
        guard let at = settings.asksAt else { return }
        for n in days {
            guard let day = c.date(byAdding: .day, value: n, to: c.startOfDay(for: Date())),
                  let when = c.date(bySettingHour: at / 60, minute: at % 60, second: 0, of: day), when > Date(),
                  !entries.contains(where: { JournalCounts.day($0.at) == JournalCounts.day(when) }) else { continue }
            let content = UNMutableNotificationContent()
            content.title = "Journal"
            content.body = JournalQuestions.today([], now: when)
            content.sound = .default
            content.userInfo = ["journal": true]
            center.add(UNNotificationRequest(identifier: "journal-\(n)", content: content, trigger: UNCalendarNotificationTrigger(
                dateMatching: c.dateComponents([.year, .month, .day, .hour, .minute], from: when), repeats: false)))
        }
    }

    /// Screenshot mode: made-up entries, in memory only.
    func demo(_ all: [JournalEntry], known: [Remembered], draft: JournalEntry? = nil) {
        guard UIDemo.isOn else { return }
        entries = all.sorted { $0.at > $1.at }
        about.known = known
        self.draft = draft
        isOpen = true
        count()
    }
}

/// The whole journal as a Markdown file, written when it's shared.
struct JournalExport: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { (_: JournalExport) in Data(await JournalStore.shared.markdown.utf8) }
            .suggestedFileName("Journal.md")
    }
}

extension JournalEntry {
    static let moods = ["Rough", "Low", "Okay", "Good", "Great"]
    var moodName: String? { mood.flatMap { (1...5).contains($0) ? Self.moods[$0 - 1] : nil } }

    /// "Mood Good", "Sleep 7 h", "Run": what's noted about it, for the page and the end.
    struct Noted: Identifiable {
        let name: String, value: String
        var id: String { name }
    }
    var noted: [Noted] {
        var out: [Noted] = []
        if let m = moodName { out.append(Noted(name: "Mood", value: m)) }
        for n in numbers { out.append(Noted(name: n.name, value: JournalAsk.short(n.value) + (n.unit.isEmpty ? "" : " \(n.unit)"))) }
        for d in did { out.append(Noted(name: d, value: "Yes")) }
        return out
    }
}
