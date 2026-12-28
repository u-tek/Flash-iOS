/*
 * ProfileData.swift — looks up what a profile's page may see of the user's own, once that's been
 * allowed to it (ProfileShelf.permit), and hands it over small and plain (PageData). Whoever is
 * given something private is marked first: ProfileBridge.hasPrivate.
 */

import EventKit
import Foundation
import UIKit
import UniformTypeIdentifiers
import HubKit

@MainActor
enum ProfileData {
    static func find(_ w: PageData.Wish, for page: ProfileBridge) async throws -> JSONValue {
        let found = try await look(w, page)
        if w.kind.isPrivate { page.hasPrivate() }
        return found
    }

    private static func look(_ w: PageData.Wish, _ page: ProfileBridge) async throws -> JSONValue {
        let hub = HubServices.shared
        switch w.kind {
        case .calendar: return PageData.calendar(try await events(w), w)
        case .reminders: return PageData.reminders(try await reminders(), w)
        case .chats:
            let all = hub.store.conversations.filter { !$0.isBlank && $0.companionId == nil && Sealing.may($0.sealed, .share) }.sorted { $0.updatedAt > $1.updatedAt }.prefix(w.most)
            if all.contains(where: { AppPage.chat($0.id).staysHere }) { page.hasPrivate() }
            return PageData.chats(all.map { PageData.Chat(title: $0.title, started: $0.createdAt, at: $0.updatedAt) }, w)
        case .files: return PageData.files(await files(), w)
        case .recordings:
            return try PageData.recordings(RecordingStore.shared.items.map { r in
                PageData.Recording(id: r.id.uuidString, title: r.title, at: r.date, seconds: r.duration, text: (r.segments ?? []).map(\.text).joined(separator: " "), notes: r.notes)
            }, w)
        case .pictures: return PageData.pictures(await pictures(w.most, for: page))
        case .songs:
            var kept: Set<UUID> = []   // from a sealed chat: not even its name is handed on
            for c in hub.store.conversations where !Sealing.may(c.sealed, .share) {
                for m in c.messages { for r in m.toolResults { if let id = SongNote.id(in: r.content) { kept.insert(id) } } }
            }
            let songs = Array(SongShelf.shared.songs.filter { !kept.contains($0.id) }.sorted { $0.date > $1.date }.prefix(w.most))
            if songs.contains(where: { $0.isPrivate == true }) { page.hasPrivate() }
            return PageData.songs(songs, w)
        case .spending:
            let ledger = SpendLedger.shared
            return PageData.spending(ledger.entries.map { PageData.Cost(at: $0.date, account: $0.provider, usd: $0.usd ?? 0) }, budget: ledger.monthlyBudget, w)
        case .journal:
            JournalStore.shared.open()   // whether it's locked is in it too
            guard !JournalLock.shared.isShut, JournalStore.shared.isOpen else { throw ProviderError("The journal is locked.") }
            return PageData.journal(JournalStore.shared.entries, w)
        }
    }

    // MARK: the calendar and reminders

    private nonisolated static func events(_ w: PageData.Wish) async throws -> [PageData.Event] {
        try await PersonalData.calendarAccess()
        let c = Calendar.current, from = w.from ?? c.startOfDay(for: Date()), s = PersonalData.store
        guard let to = c.date(byAdding: .day, value: w.days, to: from) else { return [] }
        return s.events(matching: s.predicateForEvents(withStart: from, end: to, calendars: nil)).map { e in
            PageData.Event(title: e.title, start: e.startDate, end: e.endDate, isAllDay: e.isAllDay, place: e.location, calendar: e.calendar.title)
        }
    }

    private nonisolated static func reminders() async throws -> [PageData.Reminder] {
        try await PersonalData.remindersAccess()
        let s = PersonalData.store, open = s.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        return await withCheckedContinuation { cont in
            _ = s.fetchReminders(matching: open) { found in
                let all = (found ?? []).map { r in
                    PageData.Reminder(title: r.title, due: r.dueDateComponents.flatMap { Calendar.current.date(from: $0) }, hasTime: r.dueDateComponents?.hour != nil, list: r.calendar.title)
                }
                cont.resume(returning: all)
            }
        }
    }

    // MARK: files and pictures

    private static func files() async -> [PageData.File] {
        await Task.detached(priority: .userInitiated) {
            Workspace.manifest(maxSize: .max).map { path, f in
                let p = path as NSString
                return PageData.File(name: p.lastPathComponent, folder: p.deletingLastPathComponent, bytes: f.size, at: Date(timeIntervalSince1970: f.modified))
            }
        }.value
    }

    /// The words of one file the user picks. Nil: they didn't.
    static func pick(for page: ProfileBridge) async throws -> JSONValue? {
        guard let url = await FilePicker.pick() else { return nil }
        page.hasPrivate()
        let isPDF = UTType(filenameExtension: url.pathExtension)?.conforms(to: .pdf) == true
        let text = await Task.detached(priority: .userInitiated) { FileDesk.words(url, isPDF: isPDF).joined(separator: "\n") }.value
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ProviderError("There’s no text in \(url.lastPathComponent).") }
        return PageData.picked(url.lastPathComponent, text)
    }

    /// The newest ones made in the app, small. What it was made from only where the picture page made it.
    private static func pictures(_ most: Int, for page: ProfileBridge) async -> [PageData.Picture] {
        var all: [(file: URL, about: String?, at: Date, chat: UUID)] = []
        for c in HubServices.shared.store.conversations where Sealing.may(c.sealed, .share) {
            var asked: String?
            for m in c.messages {
                if m.role == .user { asked = c.isPictureStudio ? m.text.components(separatedBy: "\n").first : nil; continue }
                for p in m.parts { if case .generatedImage(let a) = p { all.append((AttachmentStore.url(a), asked, m.createdAt, c.id)) } }
            }
        }
        let newest = all.sorted { $0.at > $1.at }.prefix(most)
        if newest.contains(where: { AppPage.chat($0.chat).staysHere }) { page.hasPrivate() }
        let wanted = newest.map { (file: $0.file, about: $0.about, at: $0.at) }
        return await Task.detached(priority: .userInitiated) {
            wanted.compactMap { w in SmallPicture.jpeg(w.file, side: 320).map { PageData.Picture(about: w.about, at: w.at, jpeg: $0) } }
        }.value
    }

    // MARK: the weather

    /// Asked for again after half an hour at the soonest, however often a page wants it.
    static var weather: String? {
        get { sky.flatMap { Date().timeIntervalSince($0.at) < 1800 ? $0.text : nil } }
        set { sky = newValue.map { ($0, Date()) } }
    }
    private static var sky: (text: String, at: Date)?
}

/// Files' own sheet, for one file. Nil when it's closed without.
@MainActor
private final class FilePicker: NSObject, UIDocumentPickerDelegate {
    private static var current: FilePicker?   // kept while its sheet is up
    private var waiting: CheckedContinuation<URL?, Never>?

    static func pick() async -> URL? {
        // the question whether it may is still on its way off the screen
        for _ in 0..<15 where Composer.top is UIAlertController || Composer.top?.presentedViewController != nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard current == nil, let top = Composer.top else { return nil }
        let p = FilePicker(), v = UIDocumentPickerViewController(forOpeningContentTypes: [.text, .pdf], asCopy: true)
        v.delegate = p
        v.isModalInPresentation = true   // closed with its own buttons, which report back
        current = p
        return await withCheckedContinuation { c in
            p.waiting = c
            top.present(v, animated: true)
            Task { @MainActor [weak v] in   // iOS turns a sheet down silently while another is on its way in or out
                try? await Task.sleep(for: .seconds(2))
                if v?.presentingViewController == nil, v?.isBeingDismissed != true { p.finish(nil) }
            }
        }
    }

    private func finish(_ url: URL?) {
        guard let c = waiting else { return }
        waiting = nil
        Self.current = nil
        c.resume(returning: url)
    }

    nonisolated func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        MainActor.assumeIsolated { finish(urls.first) }
    }
    nonisolated func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        MainActor.assumeIsolated { finish(nil) }
    }
}
