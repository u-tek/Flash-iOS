/*
 * PCLink.swift — the user's own computer (pc/): pairing, and what arrives from it.
 *
 * While the app is open it waits on the computer's outbox itself. When it's left, iOS waits
 * instead: a few background downloads that each finish with the next message, and wake the app.
 */

import Foundation
import HubKit
import SwiftUI
import UserNotifications

@MainActor @Observable
final class PCLink {
    static let shared = PCLink()

    struct PC: Codable, Equatable {
        var provider: UUID
        var name: String
        var base: URL
        var model: String
        var pictures: Bool
    }
    /// A reply being written there.
    private struct Waiting: Codable { var chat: UUID; var companion: UUID?; var asked: UUID; var label: String }
    /// A photo being made there. It's only certain to come once the reply says so.
    private struct Coming: Codable { var companion: UUID; var sure: Bool; var since: Date; var said: String?; var takenAs: String?; var outfit: String? }
    private struct Box: Codable {
        var pc: PC?
        var last: Int64 = 0
        var waiting: [String: Waiting] = [:]
        var photos: [String: Coming] = [:]
    }

    private var box = Box()
    var pc: PC? { box.pc }
    /// Nil until it's been asked.
    private(set) var answers: Bool?
    /// A pairing link was opened: the user is asked first.
    var asking: PCAddress?
    private(set) var problem: String?
    /// Replies this app is following itself.
    @ObservationIgnored private var live: Set<String> = []
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private let web: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 90
        return URLSession(configuration: c)
    }()
    private static let file = HubPaths.dir("pc").appendingPathComponent("box.plist")

    private init() {
        if let d = try? Data(contentsOf: Self.file), let b = try? PropertyListDecoder().decode(Box.self, from: d) { box = b }
    }

    private func save() { try? PropertyListEncoder().encode(box).write(to: Self.file, options: .atomic) }
    private var key: String? { box.pc.flatMap { HubServices.shared.providers.apiKey($0.provider) } }

    func runs(_ ref: ModelRef?) -> Bool { ref != nil && ref?.providerId == box.pc?.provider }
    func isPC(_ provider: UUID) -> Bool { provider == box.pc?.provider }
    /// It makes companions' photos.
    var draws: Bool { box.pc?.pictures == true && answers != false }

    // MARK: pairing

    /// True when the link was for this.
    func open(_ link: String) -> Bool {
        guard link.lowercased().hasPrefix("flashmoe://pc") else { return false }
        problem = nil
        if let a = PCAddress(link: link) { asking = a } else { problem = "That isn't a pairing link from the PC app." }
        return true
    }

    func pair(_ a: PCAddress) async {
        problem = nil
        do {
            let h = try await hello(a.base, a.key)
            let hub = HubServices.shared
            if let old = box.pc { hub.providers.remove(old.provider) }
            let model = h.model.isEmpty ? "PC" : h.model
            var config = ProviderConfig(kind: .openAICompatible, name: h.name.isEmpty ? a.name : h.name, baseURL: a.base.appendingPathComponent("v1").absoluteString, models: [model])
            config.imageInput = [model: false]
            hub.providers.add(config, apiKey: a.key)
            box = Box(pc: PC(provider: config.id, name: config.name, base: a.base, model: model, pictures: h.pictures))
            answers = true
            save()
            companions(use: ModelRef(providerId: config.id, model: model))
            listen()
            DiagnosticsCenter.shared.log("pc: paired, pictures \(h.pictures ? "on" : "off")")
        } catch {
            problem = error.localizedDescription
        }
    }

    func unpair() {
        guard let old = box.pc else { return }
        listening?.cancel(); listening = nil
        PCPost.shared.disarm()
        box = Box()
        answers = nil
        save()
        HubServices.shared.providers.remove(old.provider)
        companions(use: HubServices.shared.providers.resolvedDefault())
    }

    private func companions(use ref: ModelRef?) {
        let store = HubServices.shared.store
        for c in CompanionStore.shared.shown { if let chat = store.chat(with: c.id) { store.update(chat.id, touch: false) { $0.model = ref } } }
    }

    private struct Hello: Decodable { var name: String, model: String, ready: Bool, pictures: Bool }

    private func hello(_ base: URL, _ key: String) async throws -> Hello {
        var r = URLRequest(url: base.appendingPathComponent("pc/hello"), timeoutInterval: 10)
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        do {
            let (d, resp) = try await web.data(for: r)
            switch (resp as? HTTPURLResponse)?.statusCode {
            case 200: return try JSONDecoder().decode(Hello.self, from: d)
            case 401: throw ProviderError("Your PC has a new pairing code. Pair again.")
            default: throw ProviderError("Your PC answered with an error.")
            }
        } catch let e as ProviderError { throw e } catch { throw ProviderError(Self.away) }
    }

    nonisolated static let away = "Your PC isn't answering. Check that Flash-MoE and Tailscale are on."

    /// What it has right now: another model may have been picked there.
    func refresh() async {
        guard let was = box.pc, let key else { return }
        guard let h = try? await hello(was.base, key) else { answers = false; return }
        answers = true
        guard box.pc?.provider == was.provider else { return }
        box.pc?.pictures = h.pictures
        if !h.model.isEmpty, h.model != was.model {
            box.pc?.model = h.model
            let providers = HubServices.shared.providers
            if var p = providers.provider(was.provider) { p.models = [h.model]; p.imageInput = [h.model: false]; providers.update(p) }
            companions(use: ModelRef(providerId: was.provider, model: h.model))
        }
        save()
    }

    // MARK: asking it for things

    /// A chat's reply, as a job there.
    func provider(_ p: PCProvider, for conv: Conversation, asked: UUID, label: String) -> PCProvider {
        var p = p
        guard let c = CompanionStore.shared.companion(conv.companionId) else {
            p.job = .init(chat: conv.id, companion: nil, asked: asked, label: label)
            return p
        }
        var job = PCProvider.Job(chat: conv.id, companion: c.id, asked: asked, label: label)
        let said = conv.messages.last { $0.role == .user }?.text ?? ""
        if draws, CompanionPictures.painter(for: c, photos: true) == CompanionPictures.pc, c.skills.contains(.photos), c.face != nil { job.photo = photo(c, said: said, wanted: PhotoAsk.wanted(said)) }
        job.then = CompanionLife.shared.ahead(c.id)
        p.job = job
        return p
    }

    /// How a photo of them is drawn. What a reply says it shows is filled in there.
    func photo(_ c: Companion, said: String = "", wanted: Bool = false) -> PCMail.Photo? {
        guard let prompt = CompanionPhoto.prompt(c, scene: "{scene}") else { return nil }
        var ask = PhotoAsk(c.photos, hour: Calendar.current.component(.hour, from: Date()))
        ask.fill(from: said)
        let open = ask.parts(for: c, written: "x")
        var p = PCMail.Photo(prompt: prompt, fallback: ask.scene(for: c), wanted: wanted, width: ask.isTall ? 832 : 768, height: ask.isTall ? 1216 : 960)
        p.frame = open.frame; p.outfit = open.outfit; p.light = [open.face, open.light].joined(separator: " ")
        p.about(c)
        p.takenAs = ask.takenAs; p.wears = ask.outfit(for: c); p.said = ask.short()
        return p
    }

    /// One now: the user picked what's in it, or a reply promised it.
    func makePhoto(_ id: UUID, prompt: String, ask: PhotoAsk, said: String) {
        guard let c = CompanionStore.shared.companion(id) else { return }
        let job = UUID().uuidString
        var p = PCMail.Photo(prompt: prompt, fallback: said, width: ask.isTall ? 832 : 768, height: ask.isTall ? 1216 : 960)
        box.photos[job] = Coming(companion: id, sure: true, since: Date(), said: said, takenAs: ask.takenAs, outfit: ask.outfit(for: c))
        save()
        Task {
            p.face = await CompanionPictures.head(of: id)
            struct Ask: Encodable { var id: String, companion: String, photo: PCMail.Photo }
            do { try await post("pc/photo", JSONEncoder().encode(Ask(id: job, companion: id.uuidString, photo: p))) }
            catch { lost(job, error.localizedDescription) }
        }
    }

    /// Messages for later, without a reply before them.
    func write(_ a: PCMail.Ahead) {
        guard a.isWorthwhile else { return }
        Task { do { try await post("pc/ahead", JSONEncoder().encode(a)) } catch { DiagnosticsCenter.shared.log("pc: nothing written ahead, it isn't answering") } }
    }

    func post(_ path: String, _ body: Data) async throws {
        guard let pc = box.pc, let key else { throw ProviderError("Pair your PC again in Settings.") }
        var r = URLRequest(url: pc.base.appendingPathComponent(path), timeoutInterval: 12)
        r.httpMethod = "POST"
        r.httpBody = body
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let resp: URLResponse
        do { (_, resp) = try await web.data(for: r) } catch is CancellationError { throw CancellationError() } catch let e as URLError where e.code == .cancelled { throw CancellationError() } catch {
            answers = false
            throw ProviderError(Self.away)
        }
        answers = true
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw ProviderError(code == 401 ? "Your PC has a new pairing code. Pair again." : "Your PC answered with an error.") }
    }

    // MARK: a reply this app follows

    func started(_ id: String, _ job: PCProvider.Job) {
        live.insert(id)
        box.waiting[id] = Waiting(chat: job.chat, companion: job.companion, asked: job.asked, label: job.label)
        // a reply can take several jobs (their tools run here): only the last one's photo counts
        box.photos = box.photos.filter { $0.value.sure || $0.value.companion != job.companion }
        if let p = job.photo, let c = job.companion { box.photos[id] = Coming(companion: c, sure: false, since: Date(), said: p.said, takenAs: p.takenAs, outfit: p.wears) }
        save()
    }

    /// It has all of it, or the user stopped it.
    func ended(_ id: String, stopped: Bool = false) {
        live.remove(id)
        box.waiting[id] = nil
        if stopped { box.photos[id] = nil }
        save()
    }

    // MARK: photos on their way

    func awaitsPhoto(of id: UUID) -> Bool { box.photos.values.contains { $0.companion == id && $0.sure && $0.since > Date().addingTimeInterval(-1800) } }

    /// The reply is there, and with it whether a photo is.
    func replied(_ id: UUID, sends: Bool) {
        for (job, p) in box.photos where p.companion == id && !p.sure { if sends { box.photos[job]?.sure = true } else { box.photos[job] = nil } }
        save()
    }

    private func lost(_ job: String, _ why: String) {
        guard let p = box.photos.removeValue(forKey: job) else { return }
        save()
        if p.sure { CompanionPictures.shared.failed(p.companion, why) }
    }

    // MARK: what arrives

    /// The app is in front: it waits by itself.
    func listen() {
        guard box.pc != nil, listening == nil, !UIDemo.isOn else { return }
        PCPost.shared.disarm()
        listening = Task { [weak self] in
            await self?.refresh()
            var pause = 3.0
            while !Task.isCancelled, let self, let r = self.outbox(count: 1, wait: 50) {
                do {
                    let (d, resp) = try await self.web.data(for: r)
                    guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                    self.answers = true
                    pause = 3
                    await self.receive(d)
                } catch {
                    if Task.isCancelled { return }
                    self.answers = false
                    try? await Task.sleep(for: .seconds(pause))
                    pause = min(60, pause * 2)
                }
            }
        }
    }

    /// The app is being left: iOS waits from here on. This has to happen while the app is still in
    /// front, because downloads started later may be put off for hours.
    func leave() {
        listening?.cancel(); listening = nil
        guard box.pc != nil else { return }
        let life = CompanionStore.shared.shown.contains { c in c.textsFirst && c.writes != .never }
        guard !box.waiting.isEmpty || !box.photos.isEmpty || life else { return }
        PCPost.shared.arm((1...6).compactMap { outbox(count: $0, wait: 40 * 3600) })
    }

    private func outbox(count: Int, wait: Int) -> URLRequest? {
        guard let pc = box.pc, let key, var u = URLComponents(url: pc.base.appendingPathComponent("pc/outbox"), resolvingAgainstBaseURL: false) else { return nil }
        u.queryItems = [URLQueryItem(name: "after", value: "\(box.last)"), URLQueryItem(name: "count", value: "\(count)"), URLQueryItem(name: "wait", value: "\(wait)")]
        guard let url = u.url else { return nil }
        var r = URLRequest(url: url, timeoutInterval: TimeInterval(max(80, wait)))
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return r
    }

    func receive(_ data: Data) async {
        guard let got = try? JSONDecoder().decode(PCMail.Delivery.self, from: data) else { return }
        for i in got.items.sorted(by: { $0.seq < $1.seq }) where i.seq > box.last {
            box.last = i.seq   // before anything waits: two deliveries can overlap
            save()
            switch i.kind {
            case "reply": await reply(i)
            case "photo": photo(i)
            case "ahead": if let slot = UUID(uuidString: i.job) { CompanionLife.shared.written(slot, i.text ?? "") }
            case "failed": if box.waiting[i.job] != nil { await reply(i) } else { lost(i.job, i.text ?? "The photo didn't work.") }
            default: break
            }
        }
        box.photos = box.photos.filter { $0.value.since > Date().addingTimeInterval(-86_400) }
        save()
    }

    /// A reply nobody was there to follow.
    private func reply(_ i: PCMail.Item) async {
        // this app may be picking it up again itself, now that it's awake
        for _ in 0..<30 where live.contains(i.job) { try? await Task.sleep(for: .milliseconds(500)) }
        guard !live.contains(i.job), let w = box.waiting.removeValue(forKey: i.job) else { return }
        save()
        let hub = HubServices.shared, bad = i.kind == "failed"
        guard let conv = hub.store.conversation(w.chat),
              let now = PCMail.placing(bad ? [] : [.text(i.text ?? "")], error: bad ? i.text : nil, after: w.asked, in: conv.messages, label: w.label) else { return }
        hub.store.update(w.chat) { $0.messages = now }
        if let c = w.companion, !bad { CompanionChat.finish(w.chat, c) }
        hub.store.arrived(w.chat)
        hub.store.flush()
        guard UIApplication.shared.applicationState != .active else { return }
        let who = w.companion.flatMap { CompanionStore.shared.companion($0) }
        notify(who?.name ?? conv.title, bad ? i.text ?? "" : who.map { CompanionChat.banner($0, i.text ?? "") } ?? i.text ?? "", chat: w.chat)
    }

    private func photo(_ i: PCMail.Item) {
        // what a reply said it shows, or a few words for what was picked
        let text = i.text ?? "", mine = box.photos[i.job]?.said
        guard let d = i.picture, let a = AttachmentStore.save(d, mimeType: "image/jpeg", displayName: text.isEmpty || text.count > 160 ? mine ?? "Photo" : String(text.prefix(120))) else { return }
        if let slot = UUID(uuidString: i.job), CompanionLife.shared.photographed(slot, a) { return }
        guard let p = box.photos.removeValue(forKey: i.job), let c = CompanionStore.shared.companion(p.companion) else { AttachmentStore.remove(a); return }
        save()
        if let k = p.takenAs, let o = p.outfit {
            var ask = PhotoAsk(c.photos)
            ask.takenAs = k
            CompanionStore.shared.update(c.id) { $0.photos.made(ask, outfit: o) }
        }
        CompanionChat.later(.attachment(a), from: c.id)
        guard UIApplication.shared.applicationState != .active, let chat = CompanionStore.shared.chat(with: c.id) else { return }
        notify(c.name, "Photo", chat: chat, picture: a)
    }

    private func notify(_ title: String, _ text: String, chat: UUID, picture: Attachment? = nil) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = String(text.prefix(180))
        content.sound = .default
        content.userInfo = ["conversation": chat.uuidString]
        if let picture {
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")   // iOS moves the file it's given
            if (try? FileManager.default.copyItem(at: AttachmentStore.url(picture), to: copy)) != nil, let x = try? UNNotificationAttachment(identifier: "photo", url: copy) { content.attachments = [x] }
        }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

// MARK: - While the app is closed

/// One background session per download: iOS wakes the app when everything in a session is done,
/// so together in one, the first message would wait for the last.
final class PCPost: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = PCPost()
    static let prefix = "com.flashmoe.pc."
    private let lock = NSLock()
    private var sessions: [String: URLSession] = [:]
    private var work: [String: Task<Void, Never>] = [:]
    private var finish: [String: () -> Void] = [:]

    private func session(_ id: String) -> URLSession {
        lock.lock(); defer { lock.unlock() }
        if let s = sessions[id] { return s }
        let c = URLSessionConfiguration.background(withIdentifier: id)
        c.sessionSendsLaunchEvents = true
        c.isDiscretionary = false
        c.timeoutIntervalForRequest = 48 * 3600
        c.timeoutIntervalForResource = 48 * 3600
        let s = URLSession(configuration: c, delegate: self, delegateQueue: nil)
        sessions[id] = s
        return s
    }

    func arm(_ requests: [URLRequest]) {
        for (i, r) in requests.enumerated() {
            let s = session(Self.prefix + "\(i + 1)")
            let new = s.downloadTask(with: r)
            s.getAllTasks { old in
                old.filter { $0.taskIdentifier != new.taskIdentifier }.forEach { $0.cancel() }
            }
            new.resume()
        }
    }

    func disarm() {
        for i in 1...6 { session(Self.prefix + "\(i)").getAllTasks { $0.forEach { $0.cancel() } } }
    }

    /// iOS started or woke the app for one of them.
    func wake(_ id: String, _ done: @escaping () -> Void) {
        lock.lock(); finish[id] = done; lock.unlock()
        _ = session(id)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = session.configuration.identifier, (downloadTask.response as? HTTPURLResponse)?.statusCode == 200, let d = try? Data(contentsOf: location) else { return }
        let t = Task { @MainActor in await PCLink.shared.receive(d) }
        lock.lock(); work[id] = t; lock.unlock()
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        guard let id = session.configuration.identifier else { return }
        lock.lock()
        let t = work.removeValue(forKey: id), done = finish.removeValue(forKey: id)
        lock.unlock()
        Task { @MainActor in await t?.value; done?() }
    }
}
