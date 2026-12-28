/*
 * PCVideos.swift — videos, made by ComfyUI on the user's computer (pc/video.go) and kept here.
 *
 * What's asked for goes through VideoRules first: the words, and the words the picture it starts
 * from was made with. The computer checks them once more. A finished one is fetched, and wiped
 * there. While the app is closed, the computer's outbox says that it's done (PCLink).
 */

import AVFoundation
import Foundation
import HubKit
import Observation
import UIKit
import UserNotifications

@MainActor @Observable
final class VideoMaker {
    static let shared = VideoMaker()

    /// One that was asked for. The picture it starts from isn't kept with it.
    private struct Waiting: Codable { var ask: PCVideo.Ask; var chat: UUID?; var sealed: Bool? }

    /// What's kept on the phone, the newest first.
    private(set) var videos: [KeptVideo] = []
    /// What the computer has for it, once it has answered.
    private(set) var films: PCVideo.Films?
    /// Why it hasn't.
    private(set) var trouble: String?
    /// How far the one that's being made is.
    private(set) var clip: PCVideo.Clip?
    /// What went wrong with the last one.
    var problem: String?
    private var waiting: Waiting?
    private var sending: Task<Void, Never>?
    @ObservationIgnored private var follows: Task<Void, Never>?
    @ObservationIgnored private var fetching: String?

    private static let list = HubPaths.dir("videos").appendingPathComponent("videos.json")
    private static let asked = HubPaths.dir("videos").appendingPathComponent("asked.json")

    private init() {
        guard !UIDemo.isOn else { return }
        videos = (try? Data(contentsOf: Self.list)).flatMap { try? JSONDecoder().decode([KeptVideo].self, from: $0) } ?? []
        waiting = (try? Data(contentsOf: Self.asked)).flatMap { try? JSONDecoder().decode(Waiting.self, from: $0) }
    }

    static func url(_ v: KeptVideo) -> URL { HubPaths.dir("videos").appendingPathComponent(v.file) }
    static func still(_ v: KeptVideo) -> URL { HubPaths.dir("videos").appendingPathComponent(v.still) }

    // MARK: the computer

    var isReady: Bool { PCLink.shared.pc != nil && PCLink.shared.use && trouble == nil && films?.standing == .ready }

    /// Asks it what's there.
    func look() async {
        guard PCLink.shared.pc != nil, PCLink.shared.use, !UIDemo.isOn else { return }
        do {
            let r = try await PCLink.shared.call("GET", "pc/video")
            guard r.code == 200, let f = try? JSONDecoder().decode(PCVideo.Films.self, from: r.data) else { trouble = PCSaid.problem(r.code, r.data); return }
            if films != f { films = f }
            trouble = nil
        } catch is CancellationError {} catch { trouble = error.localizedDescription }
    }

    /// Has it fetch the model. Its size was on the button.
    func download() async {
        problem = nil
        do {
            let r = try await PCLink.shared.call("POST", "pc/video/files", within: 30)
            if r.code != 200 { problem = PCSaid.problem(r.code, r.data) }
        } catch { problem = error.localizedDescription }
        try? await Task.sleep(for: .milliseconds(600))
        await look()
    }

    // MARK: making one

    var isBusy: Bool { waiting != nil || sending != nil }
    /// One is being made, and has to be fetched when it's done.
    var waits: Bool { waiting != nil }
    /// "Step 2 of 3"
    var line: String { sending != nil ? "Sending it" : clip?.line ?? "Waiting for your PC" }
    var share: Double? { sending == nil ? clip?.share : nil }
    /// The shape of the one that's being made.
    private(set) var making: PCVideo.Shape?

    /// False when it isn't sent: `problem` says why.
    func make(_ words: String, shape: PCVideo.Shape, seconds: Int, large: Bool, fine: Bool, from picture: Attachment?) -> Bool {
        guard !isBusy else { return false }
        problem = nil
        let source = picture.flatMap { Self.source(of: $0) }
        let plain = PCVideo.Ask(id: UUID(), words: words, shape: shape, seconds: seconds, large: large, fine: fine, seed: Int.random(in: 1..<1_000_000_000), pictureWords: source?.words)
        guard plain.isAllowed else { problem = VideoRules.refusal; return false }
        let sealed = picture.flatMap { Seal.chat(with: [$0.id]) }, chat = sealed ?? source?.chat
        making = shape
        clip = nil
        waiting = Waiting(ask: plain, chat: chat, sealed: sealed == nil ? nil : true)   // before it leaves: the app can be closed at any time
        saveAsked()
        BackgroundRun.requestNotifications()
        sending = Seal.work(chat) { [self] in
            var ask = plain, said: String?
            if let picture { ask.picture = await Self.start(AttachmentStore.url(picture)) }
            if picture != nil, ask.picture == nil { said = "The picture can't be read." } else {
                do {
                    let r = try await PCLink.shared.call("POST", "pc/video", JSONEncoder().encode(ask), within: 90, noted: .picture)
                    if r.code == 200 { clip = try? JSONDecoder().decode(PCVideo.Clip.self, from: r.data) } else { said = PCSaid.problem(r.code, r.data) }
                } catch { said = error.localizedDescription }
            }
            sending = nil
            if Task.isCancelled { forget(ask.id); return }   // it may have got there after all
            guard let said else { follow(); return }
            over(said)
            await look()
        }
        return true
    }

    func stop() {
        sending?.cancel()
        if let w = waiting { forget(w.ask.id) }
        over(nil)
    }

    private func forget(_ id: String) { Task { _ = try? await PCLink.shared.call("DELETE", "pc/video/\(id)") } }

    /// It's gone from the computer, or didn't work.
    private func over(_ why: String?) {
        follows?.cancel(); follows = nil
        waiting = nil; clip = nil; making = nil
        problem = why
        saveAsked()
    }

    // MARK: how far it is

    /// Asks every few seconds, for as long as one is being made.
    func follow() {
        guard waiting != nil, sending == nil, follows == nil, !UIDemo.isOn else { return }
        follows = Task { [weak self] in
            while !Task.isCancelled, let self, let w = self.waiting {
                await self.check(w)
                try? await Task.sleep(for: .seconds(UIApplication.shared.applicationState == .active ? 2 : 8))
            }
            if !Task.isCancelled { self?.follows = nil }
        }
    }

    /// The computer's outbox named it.
    func arrived(_ job: String) async {
        guard let w = waiting, w.ask.id == job else { return }
        await check(w)
    }

    private func check(_ w: Waiting) async {
        let id = w.ask.id
        guard fetching != id, let r = try? await PCLink.shared.call("GET", "pc/video/\(id)"), waiting?.ask.id == id else { return }
        if r.code == 404 { over("Your PC doesn't have this video any more."); return }
        guard r.code == 200, let c = try? JSONDecoder().decode(PCVideo.Clip.self, from: r.data) else { return }
        if clip != c { clip = c }
        making = w.ask.shape
        if c.isDone { await fetch(w) } else if c.hasFailed {
            forget(id)
            over(c.line)
            tell("The video didn't work", c.line)
        }
    }

    private func fetch(_ w: Waiting) async {
        let id = w.ask.id
        guard fetching != id else { return }
        fetching = id
        defer { fetching = nil }
        guard let r = try? await PCLink.shared.call("GET", "pc/video/\(id)/clip", within: 120), r.code == 200, waiting?.ask.id == id else { return }
        let v = KeptVideo(w.ask, id: UUID(uuidString: id) ?? UUID(), bytes: r.data.count, chat: w.chat, sealed: w.sealed == true)
        do { try r.data.write(to: Self.url(v), options: .atomic) } catch { over("There's no room for the video on this phone."); return }
        if let jpeg = await Self.first(of: Self.url(v)) { try? jpeg.write(to: Self.still(v), options: .atomic) }
        guard waiting?.ask.id == id else { remove(v); return }   // it was stopped meanwhile
        videos.insert(v, at: 0)
        save()
        forget(id)
        over(nil)
        Feel.done()
        tell("Your video is ready", v.sealed == true ? "" : v.title)
    }

    /// Only while the app isn't in front.
    private func tell(_ title: String, _ text: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        PCSaid.notify(title, text, opens: "videos")
    }

    // MARK: what's kept

    func delete(_ v: KeptVideo) {
        videos.removeAll { $0.id == v.id }
        save()
        remove(v)
    }

    private func remove(_ v: KeptVideo) {
        try? FileManager.default.removeItem(at: Self.url(v))
        try? FileManager.default.removeItem(at: Self.still(v))
    }

    /// Its first picture comes from a chat that's sealed, now or when it was made.
    func isSealed(_ v: KeptVideo) -> Bool { v.sealed == true || HubServices.shared.store.conversation(v.chat)?.sealed == true }

    /// The file under a name of its own, for sharing it.
    static func named(_ v: KeptVideo) -> URL {
        let fm = FileManager.default, folder = fm.temporaryDirectory.appendingPathComponent("shared-\(v.id.uuidString)"), to = folder.appendingPathComponent(v.fileName)
        if fm.fileExists(atPath: to.path) { return to }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.linkItem(at: url(v), to: to)
            return to
        } catch { return url(v) }
    }

    static func saveToPhotos(_ v: KeptVideo) {
        let path = url(v).path
        if UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(path) { UISaveVideoAtPathToSavedPhotosAlbum(path, nil, nil, nil) }
    }

    /// The PC isn't paired any more. What's kept stays.
    func left() { over(nil); films = nil; trouble = nil }

    private func save() { try? JSONEncoder().encode(videos).write(to: Self.list, options: .atomic) }
    private func saveAsked() {
        if let waiting { try? JSONEncoder().encode(waiting).write(to: Self.asked, options: .atomic) } else { try? FileManager.default.removeItem(at: Self.asked) }
    }

    // MARK: pictures

    /// The words a picture was made with, and the chat it's in. Nil: it's a photo, or it isn't in a chat.
    private static func source(of a: Attachment) -> (words: String, chat: UUID)? {
        for c in HubServices.shared.store.conversations {
            guard let i = c.messages.firstIndex(where: { $0.parts.contains(.generatedImage(a)) }) else { continue }
            let asked = (c.messages[...i].last { $0.role == .user }?.text ?? "").components(separatedBy: "\nLeave out: ")[0]
            // what the chat's model wrote for it
            let start = c.messages[...i].lastIndex { $0.role == .user } ?? 0
            let written = c.messages[start...i].flatMap(\.toolCalls).filter { $0.name == "generate_image" }.map(\.argumentsJSON)
            let words = ([asked] + written).joined(separator: "\n")
            return (String(words.prefix(4000)), c.id)
        }
        return nil
    }

    /// The picture as it's sent: no larger than a video is.
    private static func start(_ file: URL) async -> Data? {
        await Task.detached(priority: .userInitiated) { () -> Data? in
            guard let img = UIImage(contentsOfFile: file.path), img.size.width > 0, img.size.height > 0 else { return nil }
            let k = min(1, 1600 / max(img.size.width, img.size.height))
            let size = CGSize(width: (img.size.width * k).rounded(), height: (img.size.height * k).rounded())
            let format = UIGraphicsImageRendererFormat.default(); format.scale = 1
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }.jpegData(compressionQuality: 0.92)
        }.value
    }

    private static func first(of file: URL) async -> Data? {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        g.appliesPreferredTrackTransform = true
        guard let picture = try? await g.image(at: .zero).image else { return nil }
        return UIImage(cgImage: picture).jpegData(compressionQuality: 0.86)
    }
}

extension AppRouter {
    /// Create, with this picture as the one a video starts from.
    func film(_ a: Attachment) {
        WidgetShelf.shared.side = .videos
        AskStage.shared.model(for: .create).attachments = [a]
        if path.last != .create { if path.contains(.create) { open(.create) } else { push(.create) } }
    }
}

/// What the computer's answers and messages come to here.
@MainActor
enum PCSaid {
    /// It says itself what's wrong, in a line of plain text.
    static func problem(_ code: Int, _ data: Data) -> String {
        let said = String(decoding: data.prefix(400), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        switch code {
        case 401: return "Your PC has a new pairing code. Pair again."
        case 404 where said.hasPrefix("404"): return "The app on your PC needs an update."
        case 400, 404, 409, 429: return said.isEmpty || said.hasPrefix("<") ? "Your PC answered with an error." : said
        default: return "Your PC answered with an error."
        }
    }

    /// `opens`: "videos", or a change by its id.
    static func notify(_ title: String, _ text: String, opens page: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = text
        c.sound = .default
        c.userInfo = ["pcPage": page]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    /// One of those was tapped.
    static func tapped(_ page: String) {
        if page == "videos" { AppDesk.shared.run(.open(.videos)) } else { HubServices.shared.router.open(.change(page), in: .changes) }
    }
}
