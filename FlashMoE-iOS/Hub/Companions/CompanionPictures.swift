/*
 * CompanionPictures.swift — portraits and photos of a companion, drawn on the phone, one at a time.
 *
 * The first portrait is drawn from words. After that MOSS-Image is shown a small cut-out of the
 * portrait's face with every prompt, so it's the same person each time. A phone holds one big model
 * at a time: pictures wait until no reply is being written, and stop when one is asked for.
 */

import Foundation
import HubKit
import UIKit
import Vision

@MainActor @Observable
final class CompanionPictures {
    static let shared = CompanionPictures()

    struct Job: Identifiable {
        let id = UUID()
        let companion: UUID
        let prompt: String
        let size: PictureSize
        let seed: UInt32
        /// Drawn from the portrait's face.
        let sameFace: Bool
        /// The image model that was picked for it.
        var pack: String?
        /// A portrait, with what was picked for it. Nil: a photo.
        var look: Portrait?
        /// A small, quick one while they're still being made.
        var isDraft = false
        /// How often it stopped for a reply.
        var stops = 0
        /// It's for the chat the user is looking at.
        var awaited = true
        let deliver: @MainActor (Data) -> Void
    }

    private(set) var jobs: [Job] = []
    private(set) var now: UUID?
    private(set) var problems: [UUID: String] = [:]
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var unwanted: Set<UUID> = []
    /// Portraits that are drawn again once the picks have rested for a moment.
    @ObservationIgnored private var resting: [UUID: Task<Void, Never>] = [:]
    /// The portraits here that were drawn small and quick.
    @ObservationIgnored private var drafts: Set<String> = []

    /// MOSS-Image and its add-on are here: photos of someone who already has a face.
    static var canDraw: Bool { ComfyPacks.moss.map { ComfyPacks.isInstalled($0) && $0.drawsPeople } ?? false }
    /// Something can make photos of them: here or on the user's computer.
    static func canSend(_ c: Companion) -> Bool { painter(for: c, photos: true) != nil }
    /// What draws someone new.
    static var painter: ComfyPack? { packs.first }
    private static var packs: [ComfyPack] { ["comfy-zimage-turbo", "comfy-moss-image"].compactMap(ComfyPacks.pack).filter(ComfyPacks.isInstalled) }

    // MARK: which image model

    static let pc = "pc"

    struct Painter: Identifiable, Hashable { let id: String; let name: String; let isHere: Bool }

    /// What their pictures can be made with. The user's computer only makes photos.
    static func painters(photos: Bool) -> [Painter] {
        var all: [Painter] = []
        if photos, PCLink.shared.draws, let pc = PCLink.shared.pc { all.append(Painter(id: Self.pc, name: "MOSS-Image on \(pc.name)", isHere: true)) }
        for id in ["comfy-moss-image", "comfy-zimage-turbo"] {
            guard let p = ComfyPacks.pack(id) else { continue }
            all.append(Painter(id: id, name: p.name, isHere: ComfyPacks.isInstalled(p)))
        }
        return all
    }

    /// The one that was picked, when it's there; else the one that keeps the face best.
    static func painter(for c: Companion, photos: Bool) -> String? {
        let here = painters(photos: photos).filter(\.isHere).map(\.id)
        if let by = c.photos.by, here.contains(by) { return by }
        // only MOSS-Image is shown their face, so nothing else is used unless it was picked
        return photos ? here.first { $0 == Self.pc || $0 == "comfy-moss-image" && canDraw } : painter?.id
    }

    func portrait(of id: UUID) -> Job? { jobs.first { $0.companion == id && $0.look != nil } }
    func photo(of id: UUID) -> Job? { jobs.first { $0.companion == id && $0.look == nil && $0.awaited } }
    /// How far a picture is, 0...1; nil while it waits.
    func progress(_ job: Job?) -> Double? {
        guard let job, job.id == now else { return nil }
        let art = LocalDiffusion.shared
        return Double(art.step) / Double(max(1, art.stepCount))
    }

    // MARK: asking

    /// A photo of them, sent in their chat unless `deliver` does something else with it.
    /// `written`: what the companion said it shows. `words`: the whole prompt, by the user.
    func photo(_ id: UUID, _ ask: PhotoAsk, written: String? = nil, words: String? = nil, deliver: (@MainActor (Attachment) -> Void)? = nil) {
        guard let c = CompanionStore.shared.companion(id), c.face != nil, var by = Self.painter(for: c, photos: true) else { return }
        // what a model wrote may not be something that's drawn: then the usual one
        let full = written.flatMap { CompanionPhoto.prompt(c, scene: ask.scene(for: c, written: $0)) }
        guard let prompt = words.map({ CompanionPhoto.own(c, $0) }) ?? full ?? CompanionPhoto.prompt(c, scene: ask.scene(for: c)) else { return }
        problems[id] = nil
        if by == ComfyPacks.moss?.id, !Self.canDraw {
            DownloadManager.shared.fetchAdditions()
            problems[id] = "MOSS-Image is still getting what it needs for this. Try again in a few minutes."
            return
        }
        let said = ask.short(full == nil ? nil : written), outfit = ask.outfit(for: c)
        if by == Self.pc {
            if deliver == nil { PCLink.shared.makePhoto(id, prompt: prompt, ask: ask, said: said) { Self.shared.photo(id, ask, written: written, words: words) }; return }
            guard let p = Self.canDraw ? ComfyPacks.moss?.id : Self.painter?.id else { return }
            by = p
        }
        var job = Job(companion: id, prompt: prompt, size: ask.isTall ? PictureSize(832, 1216) : PictureSize(768, 960), seed: .random(in: 1...999_999_999),
                      sameFace: ComfyPacks.pack(by)?.drawsPeople == true) { png in
            guard let a = AttachmentStore.save(png, mimeType: "image/png", displayName: said) else { return }
            CompanionStore.shared.update(id) { $0.photos.made(ask, outfit: outfit) }
            if let deliver { deliver(a) } else { CompanionChat.later(.attachment(a), from: id) }
        }
        job.pack = by
        job.awaited = deliver == nil
        add(job)
    }

    /// Something about how they look was changed: they're drawn again when no more changes come for a moment.
    func changed(_ id: UUID, draft: Bool = false, after seconds: Double = 1.8) {
        guard Self.painter != nil else { return }
        resting[id]?.cancel()
        resting[id] = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            resting[id] = nil
            redraw(id, draft: draft)
        }
    }

    /// Draws them if the portrait that's there, or on its way, isn't what's picked.
    func redraw(_ id: UUID, draft: Bool = false) {
        resting.removeValue(forKey: id)?.cancel()
        guard Self.painter != nil, let c = CompanionStore.shared.companion(id), let prompt = CompanionPhoto.portrait(c) else { return }
        if let job = portrait(of: id) {
            if job.prompt == prompt, job.look?.seed == c.portrait.seed, job.isDraft == draft { return }
            cancel(job)
        } else if let f = c.face, c.looks[f] == c.portrait, draft || !drafts.contains(f) { return }
        portrait(id, newFace: false, draft: draft)
    }

    /// The first photo, which nobody asked for: once they've said hello and their portrait is done.
    func first(_ id: UUID) {
        guard let c = CompanionStore.shared.companion(id), c.owesPhoto, !c.isDraft, c.face != nil, portrait(of: id) == nil, photo(of: id) == nil,
              c.skills.contains(.photos), c.writes != .never, c.photos.sends != .never, Self.canSend(c),
              HubServices.shared.store.chat(with: id)?.messages.isEmpty == false else { return }
        CompanionStore.shared.update(id) { $0.owesPhoto = false }
        photo(id, PhotoAsk(c.photos, hour: Calendar.current.component(.hour, from: Date())))
    }

    /// Their portrait from what's picked. The face stays when it can, unless a new one is asked for.
    func portrait(_ id: UUID, newFace: Bool, draft: Bool = false) {
        guard portrait(of: id) == nil, let before = CompanionStore.shared.companion(id) else { return }
        if newFace { CompanionStore.shared.update(id) { $0.portrait.seed = Int.random(in: 1...999_999) } }
        guard let c = CompanionStore.shared.companion(id) else { return }
        guard let prompt = CompanionPhoto.portrait(c) else {
            problems[id] = c.problem == "Give them a name." ? "Give them a name first." : "Companions are adults, and dressed."
            return
        }
        let same = !newFace && Self.canDraw && before.face.flatMap { before.looks[$0] }.map(c.portrait.isSamePerson(as:)) == true
        var job = Job(companion: id, prompt: prompt, size: draft ? PictureSize(512, 640) : PictureSize(768, 960), seed: UInt32(c.portrait.seed), sameFace: same, look: c.portrait) { png in
            CompanionStore.shared.add(face: png, look: c.portrait, to: id, instead: Self.shared.drafts)
            if draft, let f = CompanionStore.shared.companion(id)?.face { Self.shared.drafts.insert(f) }
            Task { try? await Task.sleep(for: .seconds(1)); Self.shared.first(id) }
        }
        job.isDraft = draft
        job.pack = same ? ComfyPacks.moss?.id : Self.painter(for: c, photos: false)
        add(job)
    }

    func cancel(_ job: Job) {
        jobs.removeAll { $0.id == job.id }
        if now == job.id { unwanted.insert(job.id); LocalDiffusion.shared.cancel() }
    }

    func failed(_ id: UUID, _ why: String) { problems[id] = why }

    /// Their face, for the computer that draws them.
    static func head(of id: UUID) async -> Data? {
        guard let file = CompanionStore.shared.portrait(id) else { return nil }
        if let h = heads, h.file == file { return h.png }
        let png = await headOf(file)
        heads = png.map { (file, $0) }
        return png
    }
    private static var heads: (file: URL, png: Data)?

    func drop(_ id: UUID) { jobs.filter { $0.companion == id }.forEach(cancel) }

    // MARK: drawing

    private func add(_ job: Job) {
        problems[job.companion] = nil
        jobs.append(job)
        guard loop == nil else { return }
        loop = Task {
            while let next = jobs.first {
                if quiet { await draw(next) } else { try? await Task.sleep(for: .milliseconds(700)) }
            }
            loop = nil
        }
    }

    private var quiet: Bool {
        UIApplication.shared.applicationState == .active && !HubServices.shared.runner.isRunning && !LocalDiffusion.shared.isBusy && !Tonight.shared.isRunning
    }

    private func draw(_ job: Job) async {
        guard let pack = job.pack.flatMap(ComfyPacks.pack) ?? (job.sameFace ? ComfyPacks.moss : Self.painter) else {
            jobs.removeAll { $0.id == job.id }
            return
        }
        now = job.id
        defer { now = nil; unwanted.remove(job.id) }
        var face: Data?
        if job.sameFace, let file = CompanionStore.shared.portrait(job.companion) { face = await headOf(file) }
        guard quiet, !unwanted.contains(job.id) else { return }
        var r = DiffusionRequest(prompt: job.prompt, steps: job.isDraft ? min(4, pack.usual.steps) : pack.usual.steps, guidance: Float(pack.usual.guidance))
        r.seed = job.seed; r.size = job.size; r.face = face
        do {
            let made = try await LocalDiffusion.shared.generate(pack.model, r).first?.image.pngData()
            jobs.removeAll { $0.id == job.id }
            if let made, !unwanted.contains(job.id) { job.deliver(made) }
        } catch is CancellationError {
            // a reply was asked for: again when that's done
            if let i = jobs.firstIndex(where: { $0.id == job.id }) { jobs[i].stops += 1 }
        } catch {
            jobs.removeAll { $0.id == job.id }
            problems[job.companion] = error.localizedDescription
        }
    }

    /// A model on the phone is about to load. A picture that's nearly there, or has made way
    /// twice, is finished first.
    func giveWay() async {
        guard let now, let job = jobs.first(where: { $0.id == now }) else { return }
        let art = LocalDiffusion.shared
        if job.stops < 2, art.step * 2 <= art.stepCount { art.cancel() }
        while art.isBusy { try? await Task.sleep(for: .milliseconds(60)) }
    }

    // MARK: screenshots

    func demo(_ id: UUID) { jobs = [Job(companion: id, prompt: "", size: PictureSize(768, 960), seed: 1, sameFace: true) { _ in }]; now = jobs[0].id }
}

/// The head in a portrait, 256 pixels square: what MOSS-Image keeps a person from.
private func headOf(_ file: URL) async -> Data? {
    await Task.detached(priority: .userInitiated) { () -> Data? in
        guard let picture = UIImage(contentsOfFile: file.path)?.cgImage else { return nil }
        let w = CGFloat(picture.width), h = CGFloat(picture.height)
        let look = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: picture).perform([look])
        var side = min(w, h), x = (w - side) / 2, y: CGFloat = 0
        if let f = (look.results ?? []).max(by: { $0.boundingBox.width < $1.boundingBox.width })?.boundingBox {
            side = min(w, h, max(f.width * w, f.height * h) * 2)
            x = min(max(0, f.midX * w - side / 2), w - side)
            y = min(max(0, (1 - f.midY) * h - side * 0.55), h - side)
        }
        guard let cut = picture.cropping(to: CGRect(x: x, y: y, width: side, height: side).integral) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = true
        let small = CGSize(width: 256, height: 256)
        return UIGraphicsImageRenderer(size: small, format: format).pngData { _ in UIImage(cgImage: cut).draw(in: CGRect(origin: .zero, size: small)) }
    }.value
}
