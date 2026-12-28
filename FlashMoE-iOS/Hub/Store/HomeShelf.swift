/*
 * HomeShelf.swift — the tiles on Home: what the phone has right now that's worth doing
 * something with (HubKit's NextThings picks and orders them). It never asks for permission:
 * photos and the calendar are only looked at when that's allowed already, and of what was
 * copied only whether it's a link is known until its tile is tapped.
 */

import EventKit
import HubKit
import Observation
import Photos
import SwiftUI
import UIKit

@MainActor @Observable
final class HomeShelf {
    static let shared = HomeShelf()

    private(set) var things: [NextThing] = []
    /// the screenshot itself, small
    private(set) var shot: UIImage?
    /// the picture that's being edited, as it is now
    private(set) var picture: Attachment?
    /// which of the last seven days have something written, today last
    private(set) var week: [Bool] = []

    private var phone = PhoneNow()
    @ObservationIgnored private var shotId: String?
    @ObservationIgnored private var gone: [String]
    private static let key = "home.putAway"

    private init() { gone = UserDefaults.standard.stringArray(forKey: Self.key) ?? [] }

    // MARK: looking

    func refresh() async {
        if UIDemo.isOn { demo(); return }
        async let screenshot = Self.newestShot()
        async let event = Self.nextEvent()
        async let isLink = Self.copiedALink()
        var p = PhoneNow()
        p.link = await isLink ? UIPasteboard.general.changeCount : nil
        p.event = await event
        p.shot = await screenshot
        p.isNew = HubServices.shared.store.conversations.allSatisfy(\.isBlank)
        p.tonight = Tonight.shared.isRunning ? 0 : Tonight.shared.planned.count
        p.loose = LooseEndDesk.shared.due.map { .init(id: $0.id, text: $0.text) }
        p.quiz = QuizStore.shared.due
        if let u = PictureSessions.shared.unfinished {
            p.picture = .init(id: u.session.id, versions: u.session.versions.count, changed: u.changed)
            picture = u.session.current.picture
        }
        if JournalStore.isKept {
            let j = JournalStore.shared, today = JournalCounts.day(Date()), c = Calendar.current
            if j.isOpen {
                p.journal = .init(days: j.days.count, wroteToday: j.days[today] != nil, halfway: j.draft.map { !$0.text.isEmpty || !$0.photos.isEmpty } ?? false)
                week = (0..<7).reversed().map { n in c.date(byAdding: .day, value: -n, to: today).map { j.days[$0] != nil } ?? false }
            }
        }
        guard !Task.isCancelled else { return }
        if let s = p.shot, s.id != shotId {
            shot = await PhotoIndexer.thumbnail(s.id, side: 220)
            shotId = s.id
        }
        phone = p
        order()
    }

    private func order() {
        let next = NextThings.all(phone, putAway: Set(gone))
        if next != things { withAnimation(Theme.Motion.page) { things = next } }
    }

    /// Gone until its thing is another one.
    func putAway(_ t: NextThing) {
        gone = Array((gone + [t.id]).suffix(40))
        UserDefaults.standard.set(gone, forKey: Self.key)
        order()
    }

    /// Only with all photos allowed: with some of them, iOS asks for more by itself.
    private nonisolated static func newestShot() async -> PhoneNow.Shot? {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return nil }
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        o.predicate = NSPredicate(format: "mediaType == %d AND (mediaSubtypes & %d) != 0",
                                  PHAssetMediaType.image.rawValue, PHAssetMediaSubtype.photoScreenshot.rawValue)
        o.fetchLimit = 1
        guard let a = PHAsset.fetchAssets(with: o).firstObject, let at = a.creationDate else { return nil }
        return .init(id: a.localIdentifier, taken: at)
    }

    private nonisolated static func nextEvent() async -> PhoneNow.Event? {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        let s = PersonalData.store, now = Date()
        let near = s.events(matching: s.predicateForEvents(withStart: now.addingTimeInterval(-300), end: now.addingTimeInterval(4 * 3600), calendars: nil))
        guard let e = near.filter({ !$0.isAllDay && $0.startDate > now.addingTimeInterval(-300) && $0.status != .canceled }).min(by: { $0.startDate < $1.startDate }) else { return nil }
        return .init(id: "\(e.eventIdentifier ?? e.title ?? "") \(Int(e.startDate.timeIntervalSince1970))", title: e.title ?? "", starts: e.startDate)
    }

    /// Doesn't read it, so iOS has nothing to ask.
    private nonisolated static func copiedALink() async -> Bool {
        if UIPasteboard.general.hasURLs { return true }
        guard UIPasteboard.general.hasStrings else { return false }
        let web: Set<UIPasteboard.DetectionPattern> = [.probableWebURL]
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            UIPasteboard.general.detectPatterns(for: web) { found in
                c.resume(returning: ((try? found.get()) ?? []).contains(.probableWebURL))
            }
        }
    }

    // MARK: what a tile sends

    /// A question and what it's about, to start a chat with.
    struct Ask { var text: String; var attachments: [Attachment] = [] }

    /// The screenshot, or the words on it for a model that can't see.
    func askAboutShot(_ id: String, sees: Bool) async -> Ask? {
        let words = sees ? nil : await Task.detached(priority: .userInitiated) { () -> String? in
            guard let a = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
            return PhotoIndexer.recognize(a, accurate: true)
        }.value
        if let words {
            guard !words.isEmpty, let a = AttachmentStore.save(Data(words.utf8), mimeType: "text/plain", displayName: "Screenshot.txt") else { return nil }
            return Ask(text: "Explain this screenshot. This is the text on it.", attachments: [a])
        }
        guard sees, let jpeg = await PhotoIndexer.thumbnail(id, side: 1600)?.jpegData(compressionQuality: 0.85),
              let a = AttachmentStore.save(jpeg, mimeType: "image/jpeg", displayName: "Screenshot.jpg") else { return nil }
        return Ask(text: "Explain this screenshot", attachments: [a])
    }

    /// Now it's read, which iOS may ask about; then the page itself is fetched.
    func askAboutLink() async -> Ask? {
        let board = UIPasteboard.general
        guard let url = board.url ?? board.string.flatMap(Self.link) else { return nil }
        if let page = await AnswerSession.fetchText(url), page.count > 200,
           let a = AttachmentStore.save(Data("\(url.absoluteString)\n\n\(page)".utf8), mimeType: "text/plain", displayName: "\(url.host() ?? "Page").txt") {
            return Ask(text: "Sum up this page", attachments: [a])
        }
        return Ask(text: "Sum up \(url.absoluteString)")
    }

    private static func link(in text: String) -> URL? {
        let found = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue).firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        guard let u = found?.url, ["http", "https"].contains(u.scheme?.lowercased() ?? "") else { return nil }
        return u
    }

    // MARK: for screenshots of the app

    private func demo() {
        var p = PhoneNow()
        p.event = .init(id: "demo", title: "Flat viewing", starts: Date().addingTimeInterval(50 * 60))
        p.link = 1
        p.journal = .init(days: 214, wroteToday: false, halfway: true)
        week = [true, true, false, true, true, true, false]
        p.tonight = 2
        phone = p
        things = NextThings.all(p)
    }
}
