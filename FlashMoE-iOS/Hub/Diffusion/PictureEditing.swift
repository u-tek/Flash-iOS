/*
 * PictureEditing.swift — changing a picture on the phone. A PictureSession holds a picture's
 * versions; every change adds one, made from the version that's shown, and none is lost until
 * it's deleted. FLUX.2 klein makes the changes that need something drawn; cropping, cutting out
 * (Apple's Vision) and sharpening (Real-ESRGAN, in the app) need no download.
 *
 * What the page looks like is PictureEditor.swift.
 */

import ComfyEngine
import ComfyKit
import HubKit
import Observation
import SwiftUI
import UIKit
import Vision

struct PictureVersion: Codable, Identifiable, Equatable {
    var picture: Attachment
    /// what was done: "Make it night", "Removed"
    var said: String
    /// the version it was made from
    var from: UUID?
    var width: Int
    var height: Int
    /// only what's in front is left
    var cutOut = false
    /// nil: from before this was kept
    var made: Date?

    var id: UUID { picture.id }
    var ratio: CGFloat { CGFloat(width) / CGFloat(max(1, height)) }
}

/// A stroke of the brush, in parts of the picture: 0…1 across and down.
struct BrushStroke: Equatable {
    var points: [CGPoint]
    /// how thick, in parts of the picture's width
    var width: CGFloat

    /// The line in a picture of w×h, rounded between its points: a quick finger leaves few of them.
    func path(_ w: CGFloat, _ h: CGFloat) -> CGPath {
        let line = CGMutablePath(), at = points.map { CGPoint(x: $0.x * w, y: $0.y * h) }
        guard let first = at.first, let last = at.last else { return line }
        line.move(to: first)
        for (a, b) in zip(at.dropFirst(), at.dropFirst(2)) { line.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a) }
        line.addLine(to: at.count == 1 ? CGPoint(x: first.x + 0.1, y: first.y) : last)
        return line
    }

    /// Something so wide touches it there, on a picture of this size.
    func isTouched(at p: CGPoint, wide: CGFloat, on size: CGSize) -> Bool {
        path(size.width, size.height)
            .copy(strokingWithWidth: width * size.width + wide, lineCap: .round, lineJoin: .round, miterLimit: 1)
            .contains(CGPoint(x: p.x * size.width, y: p.y * size.height))
    }
}

@MainActor @Observable
final class PictureSession: Identifiable {
    let id: UUID
    private(set) var versions: [PictureVersion]
    var shown: UUID { didSet { if shown != oldValue { PictureSessions.shared.save(self) } } }
    /// versions that are among Create's pictures
    fileprivate(set) var kept: Set<UUID>
    private(set) var work: Work?
    var problem: String?
    @ObservationIgnored private var job: Task<Void, Never>?
    /// The page was left while a change was being made: what to do once it's there.
    @ObservationIgnored var whenDone: (() -> Void)?

    /// A change being made.
    struct Work: Equatable {
        var said: String
        var step = 0
        var steps = 0
        /// what's there so far, and where in the picture it goes (nil: all of it), under a soft edge
        var preview: UIImage?
        var area: CGRect?
        var edge: UIImage?
        /// the new picture's shape
        var ratio: CGFloat?
    }

    fileprivate init(id: UUID, versions: [PictureVersion], shown: UUID, kept: Set<UUID>) {
        self.id = id; self.versions = versions; self.shown = shown; self.kept = kept
    }

    var current: PictureVersion { versions.first { $0.id == shown } ?? versions[0] }
    var isBusy: Bool { work != nil }

    /// The version to hold the shown one against: the nearest one before it with the same shape.
    var before: PictureVersion? {
        var v = current
        while let from = v.from, let p = versions.first(where: { $0.id == from }) {
            if abs(p.ratio / current.ratio - 1) < 0.02, !p.cutOut { return p }
            v = p
        }
        return nil
    }

    // MARK: Changes

    /// The longest side a picture is worked on at.
    nonisolated private static let longest = 3072

    /// The whole picture, as the words say; `name` is what the version's called, if not that.
    func change(_ words: String, name: String? = nil) {
        start(name ?? words, steps: 4) { [self] from in
            let file = AttachmentStore.url(from.picture)
            guard let klein = ComfyPacks.klein else { throw DiffusionError("The picture engine didn't start.") }
            let data = try await ComfyHost.shared.picture(klein, ComfyPicture(prompt: words, start: Data(contentsOf: file)),
                                                          onStep: step, onPreview: preview)
            return (data, false)
        }
    }

    /// The whole picture again in another style; a LoRA's as strong as this.
    func restyle(_ s: PictureStyle, strength: Double) {
        guard s.draws else { return }
        start(s.name, steps: 4) { [self] from in
            guard let klein = ComfyPacks.klein else { throw DiffusionError("The picture engine didn't start.") }
            var ask = ComfyPicture(prompt: s.prompt, start: try Data(contentsOf: AttachmentStore.url(from.picture)))
            if let l = s.lora { ask.loras = [ComfyPicture.Lora(file: l.file, strength: strength)] }
            return (try await ComfyHost.shared.picture(klein, ask, onStep: step, onPreview: preview), false)
        }
    }

    /// What was painted over: something else there, or nothing (nil).
    func redraw(_ strokes: [BrushStroke], as words: String?) {
        start(words ?? "Removed", steps: 4) { [self] from in
            let part = try await Self.work {
                let (p, _) = try ImageCodec.decode(Data(contentsOf: AttachmentStore.url(from.picture)), longest: Self.longest)
                guard let part = PictureRedraw(p, painted: Self.mask(strokes, p.width, p.height)) else { throw DiffusionError("Paint over something first.") }
                return part
            }
            return (try await draw(part, words.map(KleinFlow.put) ?? KleinFlow.remove), false)
        }
    }

    /// Another frame, in parts of the picture: inside it cuts, outside it draws what would be there.
    func reframe(_ f: CGRect) {
        let grows = f.minX < -0.002 || f.minY < -0.002 || f.maxX > 1.002 || f.maxY > 1.002
        start(grows ? "Extended" : "Cropped", steps: grows ? 4 : 0, ratio: f.width * current.ratio / max(0.01, f.height)) { [self] from in
            let (p, new, holes) = try await Self.work {
                let (p, clear) = try ImageCodec.decode(Data(contentsOf: AttachmentStore.url(from.picture)), longest: Self.longest)
                let w = Double(p.width), h = Double(p.height)
                let x = grows ? f.minX : max(0, f.minX), y = grows ? f.minY : max(0, f.minY)
                let across = Double(grows ? f.width : min(1 - x, f.width)), down = Double(grows ? f.height : min(1 - y, f.height))
                let to = PictureArea(x: Int((Double(x) * w).rounded()), y: Int((Double(y) * h).rounded()),
                                     width: max(16, Int((across * w).rounded())), height: max(16, Int((down * h).rounded())))
                guard let (cut, new) = PictureEdit.reframe(p, to: to) else { throw DiffusionError("There's nothing in that frame.") }
                return (cut, new, new == nil ? clear.map { PictureEdit.crop($0, to) } : nil)
            }
            guard let new else { return (try await Self.work { ImageCodec.png(p, alpha: holes?.values.map { 1 - $0 }) }, from.cutOut) }
            guard let part = PictureRedraw(p, painted: new) else { throw DiffusionError("There's nothing in that frame.") }
            return (try await draw(part, KleinFlow.extend, extending: true), false)
        }
    }

    /// Only what's in front.
    func cutOut() {
        start("Cut out") { from in
            let data = try await Self.work {
                let (p, _) = try ImageCodec.decode(Data(contentsOf: AttachmentStore.url(from.picture)), longest: Self.longest)
                return ImageCodec.png(p, alpha: try Self.front(p))
            }
            return (data, true)
        }
    }

    /// Something else behind what was cut out.
    func putBehind(_ words: String) {
        start(words, steps: 4) { [self] from in
            let whole = versions.first { $0.id == from.from }
            let part = try await Self.work {
                let (p, clear) = try ImageCodec.decode(Data(contentsOf: AttachmentStore.url(from.picture)), longest: Self.longest)
                // the colours at its edges come from the picture it was cut out of, when that's the same size
                let full = whole.flatMap { w in try? ImageCodec.decode(Data(contentsOf: AttachmentStore.url(w.picture)), longest: Self.longest).0 }
                let same = full.flatMap { $0.width == p.width && $0.height == p.height ? $0 : nil } ?? p
                let front = clear.map { ComfyMask(width: $0.width, height: $0.height, values: $0.values.map { 1 - $0 }) }
                guard let front, let part = PictureRedraw(same, behind: front) else { throw DiffusionError("Nothing is cut out here.") }
                return part
            }
            return (try await draw(part, KleinFlow.behind(words)), false)
        }
    }

    /// Twice the size, or the same size when it's large already, with the detail brought out.
    func sharpen() {
        start("Sharpened") { [self] from in
            guard let model = Bundle.main.url(forResource: "RealESRGAN-general-x4v3", withExtension: "safetensors") else {
                throw DiffusionError("This build doesn't include the sharpening model.")
            }
            await OnDeviceRuntimes.makeRoomForPictures()
            let tell: @Sendable (Int, Int) -> Void = { n, of in Task { @MainActor in self.step(n, of) } }
            let data = try await Self.work {
                let (p, clear) = try ImageCodec.decode(Data(contentsOf: AttachmentStore.url(from.picture)), longest: Self.longest / 2)
                let big = try PictureUpscaler(file: model).upscale(p, by: 2) { n, of in
                    try Task.checkCancellation()
                    tell(n, of)
                }
                return ImageCodec.png(big, alpha: clear.map { PictureEdit.scale($0, big.width, big.height).values.map { 1 - $0 } })
            }
            return (data, from.cutOut)
        }
    }

    func stop() { job?.cancel() }

    // MARK: How they run

    private func start(_ said: String, steps: Int = 0, ratio: CGFloat? = nil,
                       _ make: @escaping @MainActor (PictureVersion) async throws -> (Data, Bool)) {
        guard work == nil else { return }
        let from = current
        problem = nil
        work = Work(said: said, steps: steps, ratio: ratio)
        UIApplication.shared.isIdleTimerDisabled = true
        DiagnosticsCenter.shared.log("picture: editing \(from.width)x\(from.height), \(steps > 0 ? "klein" : "no model")")
        job = Task {
            defer { work = nil; UIApplication.shared.isIdleTimerDisabled = false }
            do {
                let (data, cutOut) = try await make(from)
                try Task.checkCancellation()
                guard let size = UIImage(data: data).map({ CGSize(width: $0.size.width * $0.scale, height: $0.size.height * $0.scale) }),
                      let a = AttachmentStore.save(data, mimeType: "image/png", displayName: "Picture") else { throw DiffusionError("The picture couldn't be saved.") }
                let v = PictureVersion(picture: a, said: said, from: from.id, width: Int(size.width), height: Int(size.height), cutOut: cutOut, made: Date())
                withAnimation(Theme.Motion.page) {
                    versions.append(v)
                    shown = v.id
                }
                whenDone?()
            } catch is CancellationError {
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func step(_ n: Int, _ of: Int) { work?.step = n; work?.steps = of }
    private func preview(_ p: CGImage) { work?.preview = UIImage(cgImage: p) }

    /// klein on part of a picture, shown where it goes.
    private func draw(_ part: PictureRedraw, _ prompt: String, extending: Bool = false) async throws -> Data {
        let w = CGFloat(part.picture.width), h = CGFloat(part.picture.height)
        work?.area = CGRect(x: CGFloat(part.area.x) / w, y: CGFloat(part.area.y) / h, width: CGFloat(part.area.width) / w, height: CGFloat(part.area.height) / h)
        work?.edge = Self.soft(part.mask)
        let drawn = try await ComfyHost.shared.redraw(part, seen: extending ? part.green : part.hidden, prompt: prompt, lora: extending ? KleinFlow.extender : nil, onStep: step, onPreview: preview)
        return try await Self.work { ImageCodec.png(part.result(try ImageCodec.decode(drawn).0)) }
    }

    /// Pixel work, off the main thread, stopped along with the change.
    nonisolated private static func work<T: Sendable>(_ f: @escaping @Sendable () throws -> T) async throws -> T {
        let t = Task.detached(priority: .userInitiated) { try f() }
        return try await withTaskCancellationHandler { try await t.value } onCancel: { t.cancel() }
    }

    /// The strokes as a mask of the picture's size.
    nonisolated static func mask(_ strokes: [BrushStroke], _ w: Int, _ h: Int) -> ComfyMask {
        var px = [UInt8](repeating: 0, count: w * h)
        px.withUnsafeMutableBytes { b in
            guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: 1, y: -1)
            c.setStrokeColor(gray: 1, alpha: 1); c.setLineCap(.round); c.setLineJoin(.round)
            for s in strokes {
                c.setLineWidth(s.width * CGFloat(w))
                c.addPath(s.path(CGFloat(w), CGFloat(h)))
                c.strokePath()
            }
        }
        return ComfyMask(width: w, height: h, values: px.map { $0 >= 128 ? 1 : 0 })
    }

    /// 1 where something stands in front, soft at its edges.
    nonisolated private static func front(_ p: ComfyImage) throws -> [Float] {
        guard let cg = ImageCodec.cgImage(p) else { throw DiffusionError("That picture couldn't be read.") }
        let ask = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(cgImage: cg)
        do { try handler.perform([ask]) } catch {
            if UIDemo.isOn { return standIn(p.width, p.height) }   // the simulator can't
            throw error
        }
        guard let found = ask.results?.first, !found.allInstances.isEmpty else {
            if UIDemo.isOn { return standIn(p.width, p.height) }
            throw DiffusionError("Nothing stands out in this picture.")
        }
        let buffer = try found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
        guard let base = CVPixelBufferGetBaseAddress(buffer), CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float else {
            throw DiffusionError("Nothing stands out in this picture.")
        }
        var m = ComfyMask(width: w, height: h, values: [Float](repeating: 0, count: w * h))
        for y in 0..<h {
            let line = base.advanced(by: y * row).assumingMemoryBound(to: Float.self)
            for x in 0..<w { m.values[y * w + x] = line[x] }
        }
        return w == p.width && h == p.height ? m.values : PictureEdit.scale(m, p.width, p.height).values
    }

    nonisolated private static func standIn(_ w: Int, _ h: Int) -> [Float] {
        (0..<(w * h)).map { i in
            let x = (Double(i % w) / Double(w) - 0.5) / 0.3, y = (Double(i / w) / Double(h) - 0.5) / 0.36
            return Float(min(1, max(0, (1 - x * x - y * y) * 40)))
        }
    }

    /// The part that's being drawn, as an image to show it through.
    nonisolated private static func soft(_ m: ComfyMask) -> UIImage? {
        let soft = PictureEdit.soften(m, by: 24)
        return UIImage(data: ImageCodec.png(ComfyImage(width: m.width, height: m.height, pixels: [Float](repeating: 1, count: m.width * m.height * 3)), alpha: soft.values))
    }

    // MARK: Versions

    fileprivate func forget(_ id: UUID) {
        versions.removeAll { $0.id == id }
        kept.remove(id)
        if shown == id, let next = versions.last { shown = next.id }
    }

    /// For screenshots.
    func demo(_ more: [PictureVersion], shown: UUID, work: Work? = nil) {
        versions += more
        self.shown = shown
        self.work = work
    }
}

/// Every picture that has been changed, kept with its versions.
@MainActor
final class PictureSessions {
    static let shared = PictureSessions()
    private var all: [PictureSession] = []

    private struct Saved: Codable {
        var id: UUID
        var versions: [PictureVersion]
        var shown: UUID
        var kept: Set<UUID>
    }

    private static var folder: URL { HubPaths.dir("picture-edits") }
    private static func file(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".json") }

    private init() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.pathExtension == "json" {
            guard let d = try? Data(contentsOf: f), let s = try? JSONDecoder().decode(Saved.self, from: d) else { continue }
            let here = s.versions.filter { FileManager.default.fileExists(atPath: AttachmentStore.url($0.picture).path) }
            guard let last = here.last else { try? FileManager.default.removeItem(at: f); continue }
            all.append(PictureSession(id: s.id, versions: here, shown: here.contains { $0.id == s.shown } ? s.shown : last.id, kept: s.kept))
        }
    }

    func session(_ id: UUID) -> PictureSession? { all.first { $0.id == id } }

    /// The one that was changed last, as long as what it shows hasn't been kept.
    var unfinished: (session: PictureSession, changed: Date)? {
        all.filter { $0.versions.count > 1 && !$0.kept.contains($0.shown) && !$0.isBusy }
            .compactMap { s in Self.changed(s).map { (s, $0) } }
            .max { $0.1 < $1.1 }
    }
    private static func changed(_ s: PictureSession) -> Date? {
        (try? file(s.id).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// The one this picture belongs to, showing it; or a new one.
    func open(_ a: Attachment) -> PictureSession {
        if let s = all.first(where: { $0.versions.contains { $0.id == a.id } }) {
            if !s.isBusy { s.shown = a.id }
            return s
        }
        let size = Self.size(AttachmentStore.url(a))
        let s = PictureSession(id: a.id, versions: [PictureVersion(picture: a, said: "Original", width: size.width, height: size.height)], shown: a.id, kept: [a.id])
        all.append(s)
        return s
    }

    /// A picture's size as it's seen, without reading all of it.
    private static func size(_ file: URL) -> PictureSize {
        guard let src = CGImageSourceCreateWithURL(file as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int else { return PictureSize(1, 1) }
        return (info[kCGImagePropertyOrientation] as? UInt32 ?? 1) >= 5 ? PictureSize(h, w) : PictureSize(w, h)
    }

    func save(_ s: PictureSession) {
        guard s.versions.count > 1 else { try? FileManager.default.removeItem(at: Self.file(s.id)); return }
        let d = try? JSONEncoder().encode(Saved(id: s.id, versions: s.versions, shown: s.shown, kept: s.kept))
        try? d?.write(to: Self.file(s.id), options: .atomic)
    }

    /// The version that's shown goes among Create's pictures (once).
    func keep(_ s: PictureSession, in store: ConversationStore) {
        let v = s.current
        guard !s.kept.contains(v.id) else { return }
        s.kept.insert(v.id)
        save(s)
        store.keepPicture(v.picture, prompt: v.said, label: "Edited · \(v.width) × \(v.height) px")
    }

    /// A picture was deleted. Its versions go with it once none of them is anywhere else.
    func deleted(_ id: UUID) {
        guard let s = all.first(where: { $0.versions.contains { $0.id == id } }) else { return }
        s.forget(id)
        if s.kept.isEmpty {
            for v in s.versions { AttachmentStore.remove(v.picture) }
            all.removeAll { $0 === s }
            try? FileManager.default.removeItem(at: Self.file(s.id))
        } else {
            save(s)
        }
    }

    /// Takes out one version, from Create too.
    func delete(_ v: PictureVersion, of s: PictureSession, in store: ConversationStore) {
        guard s.versions.count > 1 else { return }
        if s.kept.contains(v.id) { store.deletePicture(v.picture) } else { s.forget(v.id); AttachmentStore.remove(v.picture); save(s) }
    }
}

extension AppRouter {
    /// Opens a picture to change it.
    func edit(_ a: Attachment) { push(.edit(PictureSessions.shared.open(a).id)) }
}

extension ConversationStore {
    /// Puts a picture in the chat Create keeps its pictures in.
    func keepPicture(_ a: Attachment, prompt: String, label: String) {
        let id = conversations.first(where: \.isPictureStudio)?.id ?? add(Conversation(title: Conversation.pictureStudio, toolsEnabled: false))
        update(id) { c in
            c.messages.append(.user(prompt))
            c.messages.append(Message(role: .assistant, parts: [.generatedImage(a)], modelLabel: label))
        }
        flush()
    }
}
