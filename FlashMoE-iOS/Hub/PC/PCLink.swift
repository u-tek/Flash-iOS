/*
 * PCLink.swift — the user's own computer (pc/): pairing, and what arrives from it.
 *
 * It's used whenever it answers. When it doesn't, or the user's switch is off, a model on this
 * phone stands in, and the chats go back to the computer by themselves.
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
        /// Tokens a second, measured there.
        var speed: Double?
        /// Claude Code there may ask this phone for things (PCHelp).
        var asks: Bool?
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
        /// The model for new chats before the PC took that over.
        var before: ModelRef?
    }

    private var box = Box()
    var pc: PC? { box.pc }
    /// Nil until it's been asked.
    private(set) var answers: Bool?
    /// It has a model running.
    private(set) var thinks = true
    @ObservationIgnored private var heard = Date.distantPast
    /// The user's switch. Off, everything stays on this phone.
    var use = UserDefaults.standard.object(forKey: "pc.use") as? Bool ?? true {
        didSet {
            guard use != oldValue else { return }
            UserDefaults.standard.set(use, forKey: "pc.use")
            if use { companions(use: ref); listen() } else { hush() }
        }
    }
    /// The model on this phone that was picked to stand in.
    private var picked = UserDefaults.standard.string(forKey: "pc.standIn")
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
        if UIDemo.scene == "pc" {
            box.pc = PC(provider: UUID(), name: "DESKTOP", base: URL(string: "http://100.64.0.1:8799")!, model: "Qwen3.5-9B-Q4_K_M", pictures: true, speed: 52)
            answers = true
            return
        }
        if let d = try? Data(contentsOf: Self.file), let b = try? PropertyListDecoder().decode(Box.self, from: d) { box = b }
        told()
    }

    /// The outbox and sealed chats know the PC by its address.
    private func told() {
        SentLog.shared.own([box.pc?.base.host()].compactMap { $0 })
        if let pc = box.pc { SentLog.shared.call(pc.base.host() ?? "", pc.name) }
    }

    /// Right after the app opens, the connection may still be coming up.
    func comesBack() async -> Bool {
        let until = Date().addingTimeInterval(8)
        while Date() < until {
            if await ready() { return true }
            guard use, box.pc != nil, !Task.isCancelled else { return false }
            try? await Task.sleep(for: .seconds(1))
            await refresh()
        }
        return isOn
    }

    private func save() {
        told()
        try? PropertyListEncoder().encode(box).write(to: Self.file, options: .atomic)
    }
    private var key: String? { box.pc.flatMap { HubServices.shared.providers.apiKey($0.provider) } }

    func runs(_ ref: ModelRef?) -> Bool { ref != nil && ref?.providerId == box.pc?.provider }
    func isPC(_ provider: UUID) -> Bool { provider == box.pc?.provider }
    /// It makes companions' photos.
    var draws: Bool { use && box.pc?.pictures == true && answers != false }

    // MARK: this PC or this phone

    var ref: ModelRef? { box.pc.map { ModelRef(providerId: $0.provider, model: $0.model) } }
    /// It would answer now, as far as is known.
    var isOn: Bool { use && answers != false && thinks }

    /// The model on this phone that answers when the PC can't. Never one in the cloud.
    var phone: ModelRef? {
        get {
            let p = HubServices.shared.providers, here = ProviderStore.onDeviceId
            let apple = AppleIntelligence.unavailableReason == nil ? p.appleModel : nil
            if picked == ProviderStore.appleId.uuidString, let apple { return apple }
            let mine = p.localModels.filter { $0.fit.runs }.map(\.name)
            // the one that was picked, the one for new chats, the one that was used last
            if let picked, mine.contains(picked) { return ModelRef(providerId: here, model: picked) }
            if let d = p.defaultModel, d.providerId == here, mine.contains(d.model) { return d }
            let last = HubServices.shared.store.conversations.filter { c in c.model.map { $0.providerId == here && mine.contains($0.model) } == true }.max { $0.updatedAt < $1.updatedAt }
            return last?.model ?? mine.first.map { ModelRef(providerId: here, model: $0) } ?? apple
        }
        set {
            picked = newValue.map { $0.providerId == ProviderStore.appleId ? $0.providerId.uuidString : $0.model }
            UserDefaults.standard.set(picked, forKey: "pc.standIn")
        }
    }

    /// How fast a model on this phone runs, and whether that was measured.
    func speed(of ref: ModelRef?) -> (perSecond: Double, measured: Bool)? {
        guard let m = ref, let fit = HubServices.shared.providers.localModels.first(where: { $0.name == m.model })?.fit, let t = fit.tokensPerSecond else { return nil }
        return (t, fit.measured)
    }

    /// What a chat with this model is answered with now.
    func now(_ ref: ModelRef?) -> ModelRef? { !runs(ref) ? ref : isOn ? self.ref : phone ?? ref }

    /// Asks it, when that isn't known already. While it's away the app keeps asking by itself, so
    /// only the first message after it went waits for this.
    func ready() async -> Bool {
        guard use, box.pc != nil else { return false }
        if answers == false, listening != nil { return false }
        if answers == true, thinks, heard > Date().addingTimeInterval(-15) { return true }
        await refresh()
        return answers == true && thinks
    }

    /// A connection to it broke. True when it's the PC that is gone: while the app isn't in front,
    /// iOS may be holding the connection back.
    func isGone() async -> Bool {
        await refresh()
        return answers == false && UIApplication.shared.applicationState == .active
    }

    /// New chats start with it.
    var forNewChats: Bool {
        get { runs(HubServices.shared.providers.defaultModel) }
        set {
            let p = HubServices.shared.providers
            if newValue, !forNewChats { box.before = p.defaultModel; p.defaultModel = ref }
            if !newValue, forNewChats { p.defaultModel = box.before ?? phone; box.before = nil }
            save()
        }
    }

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
            let h = try await hello(a.base, a.key, within: 10)
            let hub = HubServices.shared
            if let old = box.pc { hub.providers.remove(old.provider) }
            let model = h.model.isEmpty ? "PC" : h.model
            var config = ProviderConfig(kind: .openAICompatible, name: h.name.isEmpty ? a.name : h.name, baseURL: a.base.appendingPathComponent("v1").absoluteString, models: [model])
            config.imageInput = [model: false]
            hub.providers.add(config, apiKey: a.key)
            box = Box(pc: PC(provider: config.id, name: config.name, base: a.base, model: model, pictures: h.pictures, speed: h.speed, asks: h.asks))
            answers = true; thinks = h.ready; heard = Date()
            save()
            use = true
            companions(use: ref)
            listen()
            DiagnosticsCenter.shared.log("pc: paired, pictures \(h.pictures ? "on" : "off")")
        } catch {
            problem = error.localizedDescription
        }
    }

    func unpair() {
        guard let old = box.pc else { return }
        hush()
        PCHelp.shared.clear()
        forNewChats = false
        box = Box()
        problem = nil
        save()
        VideoMaker.shared.left()
        ChangeDesk.shared.left()
        HubServices.shared.providers.remove(old.provider)
        companions(use: HubServices.shared.providers.resolvedDefault())
    }

    private func hush() {
        listening?.cancel(); listening = nil
        PCPost.shared.disarm()
        answers = nil; thinks = true
    }

    private func companions(use ref: ModelRef?) {
        guard let ref else { return }
        let store = HubServices.shared.store
        for c in CompanionStore.shared.shown { if let chat = store.chat(with: c.id) { store.update(chat.id, touch: false) { $0.model = ref } } }
    }

    private struct Hello: Decodable { var name: String, model: String, ready: Bool, pictures: Bool, speed: Double?, asks: Bool?
        /// when its app began, or the PC woke up
        var since: Int?
    }

    private func hello(_ base: URL, _ key: String, within: TimeInterval = 4) async throws -> Hello {
        var r = URLRequest(url: base.appendingPathComponent("pc/hello"), timeoutInterval: within)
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
        guard use, let was = box.pc, let key else { return }
        let h: Hello
        do { h = try await hello(was.base, key) } catch {
            guard use, box.pc?.provider == was.provider, !Task.isCancelled else { return }
            if answers != false { DiagnosticsCenter.shared.log("pc: not answering") }
            answers = false; heard = Date()
            problem = error.localizedDescription == Self.away ? nil : error.localizedDescription
            RoutineWatch.shared.pc(false)
            return
        }
        guard use, box.pc?.provider == was.provider else { return }
        if answers != true || thinks != h.ready { DiagnosticsCenter.shared.log("pc: answers, model \(h.ready ? "running" : "not running")") }
        answers = true; thinks = h.ready; heard = Date(); problem = nil
        box.pc?.pictures = h.pictures
        box.pc?.speed = h.speed
        if h.asks == true, was.asks != true { BackgroundRun.requestNotifications() }   // it asks while the app is closed too
        box.pc?.asks = h.asks
        if !h.model.isEmpty, h.model != was.model {
            box.pc?.model = h.model
            let providers = HubServices.shared.providers
            if var p = providers.provider(was.provider) { p.models = [h.model]; p.imageInput = [h.model: false]; providers.update(p) }
            for c in CompanionStore.shared.shown { if let chat = HubServices.shared.store.chat(with: c.id), runs(chat.model) { HubServices.shared.store.update(chat.id, touch: false) { $0.model = ref } } }
            if runs(providers.defaultModel) { providers.defaultModel = ref }
        }
        save()
        RoutineWatch.shared.pc(true, since: h.since)
    }

    // MARK: asking it for things

    /// A chat's reply, as a job there.
    /// `again`: one that was being written there when the app was closed.
    func provider(_ p: PCProvider, for conv: Conversation, asked: UUID, label: String, again: String? = nil) -> PCProvider {
        var p = p
        if let again {   // its photo and the messages after it were asked for with it
            p.job = .init(chat: conv.id, companion: conv.companionId, asked: asked, label: label, again: .init(again))
            return p
        }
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
    /// `here`: makes it on this phone, when the PC turns out to be away.
    func makePhoto(_ id: UUID, prompt: String, ask: PhotoAsk, said: String, here: @escaping @MainActor () -> Void) {
        guard let c = CompanionStore.shared.companion(id) else { return }
        let job = UUID().uuidString
        let plain = PCMail.Photo(prompt: prompt, fallback: said, width: ask.isTall ? 832 : 768, height: ask.isTall ? 1216 : 960)
        box.photos[job] = Coming(companion: id, sure: true, since: Date(), said: said, takenAs: ask.takenAs, outfit: ask.outfit(for: c))
        save()
        _ = Seal.work(HubServices.shared.store.chat(with: id)?.id) { [self] in
            var p = plain
            p.face = await CompanionPictures.head(of: id)
            struct Ask: Encodable { var id: String, companion: String, photo: PCMail.Photo }
            do { try await post("pc/photo", JSONEncoder().encode(Ask(id: job, companion: id.uuidString, photo: p))) }
            catch {
                guard answers == false, let c = CompanionStore.shared.companion(id), CompanionPictures.canSend(c) else { lost(job, error.localizedDescription); return }
                box.photos[job] = nil
                save()
                here()
            }
        }
    }

    /// Messages for later, without a reply before them.
    func write(_ a: PCMail.Ahead) {
        guard a.isWorthwhile else { return }
        let chat = UUID(uuidString: a.companion).flatMap { HubServices.shared.store.chat(with: $0)?.id }
        _ = Seal.work(chat) { [self] in do { try await post("pc/ahead", JSONEncoder().encode(a)) } catch { DiagnosticsCenter.shared.log("pc: nothing written ahead, it isn't answering") } }
    }

    func post(_ path: String, _ body: Data) async throws {
        let code = try await call("POST", path, body, noted: path == "pc/photo" ? .picture : .model).code
        guard code == 200 else { throw ProviderError(code == 401 ? "Your PC has a new pairing code. Pair again." : "Your PC answered with an error.") }
    }

    /// One request, whatever comes back. `within`: seconds until it counts as away. `noted`: what the
    /// outbox calls it, for one that has something of the user's in it; `name` and `files` go with that.
    func call(_ method: String, _ path: String, _ body: Data? = nil, query: [String: String] = [:], within: TimeInterval = 12,
              noted: SentKind? = nil, name: String? = nil, files: [Int: String] = [:]) async throws -> (code: Int, data: Data, said: HTTPURLResponse?) {
        guard let pc = box.pc, let key else { throw ProviderError("Pair your PC again in Settings.") }
        var url = pc.base.appendingPathComponent(path)
        if !query.isEmpty { url.append(queryItems: query.map { URLQueryItem(name: $0.key, value: $0.value) }) }
        var r = URLRequest(url: url, timeoutInterval: within)
        r.httpMethod = method
        r.httpBody = body
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if body != nil { r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let out = try noted.map { try r.leaving($0, to: name ?? pc.name, files: files) } ?? r, d: Data, resp: URLResponse
        do { (d, resp) = try await web.data(for: out) } catch is CancellationError { throw CancellationError() } catch let e as URLError where e.code == .cancelled { throw CancellationError() } catch {
            answers = false; heard = Date()
            throw ProviderError(Self.away)
        }
        let said = resp as? HTTPURLResponse, code = said?.statusCode ?? 0
        answers = code != 401; heard = Date()
        return (code, d, said)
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

    /// The job of a reply to this message that was being written when the app was closed.
    func unfinished(in chat: UUID, after asked: UUID) -> String? { box.waiting.first { $0.value.chat == chat && $0.value.asked == asked && !live.contains($0.key) }?.key }
    /// This app follows it from here on.
    func follows(_ id: String) { live.insert(id) }

    /// It has all of it, or the user stopped it.
    func ended(_ id: String, stopped: Bool = false) {
        live.remove(id)
        box.waiting[id] = nil
        if stopped { box.photos[id] = nil }
        save()
        if !stopped { Task { await refresh() } }   // its speed was measured again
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
        guard use, box.pc != nil, listening == nil, !UIDemo.isOn else { return }
        PCPost.shared.disarm()
        VideoMaker.shared.follow()
        listening = Task { [weak self] in
            var pause = 3.0
            if self?.answers == false { self?.answers = nil }   // it may be on again since the app was last open
            while !Task.isCancelled, let self {
                if self.answers != true || !self.thinks || pause > 3 { await self.refresh() }
                guard self.answers == true, let r = self.outbox(count: 1, wait: self.thinks ? 50 : 5) else {
                    try? await Task.sleep(for: .seconds(pause))
                    pause = min(20, pause * 1.5)
                    continue
                }
                do {
                    let (d, resp) = try await self.web.data(for: r)
                    guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                    self.heard = Date()
                    pause = 3
                    await self.receive(d)
                } catch {
                    if Task.isCancelled { return }
                    try? await Task.sleep(for: .seconds(pause > 3 ? pause : 1))
                    pause = min(20, max(3.1, pause * 1.5))   // above 3 it's asked first whether it's there
                }
            }
        }
    }

    /// The app is being left: iOS waits from here on. This has to happen while the app is still in
    /// front, because downloads started later may be put off for hours.
    func leave() {
        listening?.cancel(); listening = nil
        guard use, box.pc != nil else { return }
        let life = CompanionStore.shared.shown.contains { c in c.textsFirst && c.writes != .never }
        guard !box.waiting.isEmpty || !box.photos.isEmpty || life || box.pc?.asks == true || VideoMaker.shared.waits || ChangeDesk.shared.waits else { return }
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
            case "video": await VideoMaker.shared.arrived(i.job)
            case "change": ChangeDesk.shared.arrived(i.job, i.text ?? "")
            // its tools are here: the app was woken to run them
            case "calls": if box.waiting[i.job] != nil, !live.contains(i.job) { LeftOff.shared.pickUp() }
            case "ask", "unask": await PCHelp.shared.arrived(i)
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
        LeftOff.shared.ended(w.chat)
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
        let conv = HubServices.shared.store.conversation(chat), who = CompanionStore.shared.companion(conv?.companionId)
        let content = who.map { NoticeDesk.message(from: $0, String(text.prefix(300)), chat: chat, photo: picture) } ?? UNMutableNotificationContent()
        if who == nil {
            content.title = title
            content.body = conv?.isDark == true ? AfterDark.banner : Inbox.plain(String(InReply.plain(text).prefix(300)))
            content.sound = .default
            content.userInfo = ["conversation": chat.uuidString]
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
