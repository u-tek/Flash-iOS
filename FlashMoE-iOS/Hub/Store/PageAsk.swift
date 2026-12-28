/*
 * PageAsk.swift — a question asked right on a page: about one file, or one recording. The
 * answer lies over the ask box, and the page goes to where it stands.
 */

import AVFoundation
import Foundation
import Observation
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import HubKit

/// One question, and what has come back for it.
@MainActor @Observable
final class PageAsk {
    let question: String
    private(set) var text = ""
    private(set) var place: FileReading.Place?
    /// seconds into a recording
    private(set) var times: [Double] = []
    private(set) var isDone = false
    private(set) var error: String?
    private(set) var model: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    init(_ question: String) { self.question = question }

    var light: LightState { isDone ? (error == nil ? .rest : .error) : text.isEmpty ? .reading(2, of: 3) : .writing(0.6) }

    /// Asks the model that answers chats. `chat`: the one it belongs to, which may be sealed.
    /// `visible`: what may be shown while it writes; `done`: what's in it.
    func run(with picked: ModelRef? = nil, for chat: UUID? = nil, system: String, prompt: @escaping (Int) async -> String?, visible: @escaping (String) -> String,
             done: @escaping (String) -> (text: String, place: FileReading.Place?, times: [Double])) {
        let hub = HubServices.shared
        task = Seal.work(chat) { [self] in
            do {
                let conv = hub.store.conversation(chat)
                guard let ref = Seal.model(of: conv, asked: picked) else { throw ProviderError(conv?.sealed == true ? Sealing.word : "Pick a model first.") }
                if ref.providerId == ProviderStore.onDeviceId, hub.runner.isRunning { throw ProviderError("The model is busy with a chat. Ask again when it's done.") }
                let r = try ProviderFactory.make(ref, providers: hub.providers, engine: hub.engine)
                model = r.label
                guard let p = await prompt(r.provider is LocalEngineProvider ? 9_000 : r.provider is ForgeProvider ? 36_000 : 60_000) else { throw ProviderError("There's no text in this file.") }
                var out = ""
                for try await ev in r.provider.stream(ChatRequest(model: ref.model, system: system, messages: [.user(p)], maxTokens: 700, reasoning: .off)) {
                    out.collect(ev)
                    let v = visible(out)
                    if v != text { text = v }
                }
                let a = done(out)
                guard !a.text.isEmpty else { throw ProviderError("No answer came back.") }
                withAnimation(Theme.Motion.pop) { text = a.text; place = a.place; times = a.times; isDone = true }
                Feel.done()
            } catch {
                guard !Task.isCancelled else { return }
                withAnimation(Theme.Motion.quick) { self.error = error.localizedDescription; isDone = true }
            }
        }
    }

    func stop() {
        guard !isDone else { return }
        task?.cancel()
        if text.isEmpty { error = "Stopped" }
        isDone = true
    }

    /// Goes on in a chat, with the file or the recording in it.
    func toChat(_ chat: UUID, files: [Attachment], router: AppRouter) {
        let answer = text, by = model, question = question
        HubServices.shared.store.update(chat) { c in
            c.messages = [.user(question, attachments: files), Message(role: .assistant, parts: [.text(answer)], modelLabel: by)]
        }
        router.open(.chat(chat))
    }
}

extension AppRouter {
    /// Opens a file or a recording: beside the page when there's room for both, else over it.
    /// `closes`: the one that's open already is put away.
    @MainActor func openBeside(_ page: AppPage, room: Bool, closes: Bool = true) {
        guard room, let here = path.last, AppPage.hasRoomBeside(here) else { push(page); return }
        let ask = AskStage.shared.model(for: here)
        withAnimation(Theme.Motion.page) {
            ask.site = nil; ask.stop = nil; ask.drawn = nil; ask.aside = nil; ask.cameByOpening = false
            ask.beside = closes && ask.beside == page ? nil : page
        }
    }
}

extension AppPage {
    static func hasRoomBeside(_ p: AppPage) -> Bool {
        switch p {
        case .files, .folder, .chat: return true
        default: return false
        }
    }
    /// It can stand beside another page.
    var fitsBeside: Bool {
        switch self {
        case .file, .recording: return true
        default: return false
        }
    }
}

// MARK: - a file

/// A file that can be read on a page of its own.
struct FileRef: Hashable {
    let url: URL
    var name: String

    init(_ url: URL, name: String? = nil) { self.url = url; self.name = name ?? url.lastPathComponent }
    init(_ a: Attachment) { url = AttachmentStore.url(a); name = a.displayName }

    /// A PDF, or plain text.
    static func reads(_ url: URL) -> Bool {
        guard let t = UTType(filenameExtension: url.pathExtension) else { return false }
        return t.conforms(to: .pdf) || t.conforms(to: .plainText) || t.conforms(to: .json)
    }
    static func reads(_ a: Attachment) -> Bool { a.kind == .pdf || a.kind == .text }
}

/// What the page of a file shows: where it is, what's marked, and the question about it.
@MainActor @Observable
final class FileDesk {
    let ref: FileRef
    /// each page's words (a text file is one page)
    private(set) var pages: [String] = []
    private(set) var isRead = false
    private(set) var count = 0
    var page = 1
    private(set) var asked: PageAsk?
    /// the chat it was opened from: when that's sealed, what's asked here stays too
    @ObservationIgnored var chat: UUID?

    /// Where to go: a page, or a sentence that gets marked. A new number each time.
    struct Stop: Equatable { let id = UUID(); var place: FileReading.Place; var smooth = true }
    private(set) var stop: Stop?

    @ObservationIgnored private(set) var pdf: PDFDocument?
    @ObservationIgnored private var loading: Task<Void, Never>?
    var isPDF: Bool { pdf != nil }

    private static var all: [URL: FileDesk] = [:]
    static func on(_ ref: FileRef) -> FileDesk {
        if let d = all[ref.url] { return d }
        let d = FileDesk(ref)
        all[ref.url] = d
        return d
    }
    static func close(_ ref: FileRef) { all.removeValue(forKey: ref.url)?.asked?.stop() }

    private init(_ ref: FileRef) {
        self.ref = ref
        if UTType(filenameExtension: ref.url.pathExtension)?.conforms(to: .pdf) == true {
            pdf = PDFDocument(url: ref.url)
            count = pdf?.pageCount ?? 0
        }
        let url = ref.url, isPDF = pdf != nil
        loading = Task {
            let words = await Task.detached(priority: .userInitiated) { FileDesk.words(url, isPDF: isPDF) }.value
            pages = words
            isRead = true
        }
    }

    /// Reads the words of each page (off the main thread: a book takes a while).
    nonisolated static func words(_ url: URL, isPDF: Bool) -> [String] {
        if isPDF {
            guard let d = PDFDocument(url: url) else { return [] }
            return (0..<d.pageCount).map { i in autoreleasepool { d.page(at: i)?.string ?? "" } }
        }
        guard let d = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        return [String(decoding: d.prefix(2_000_000), as: UTF8.self)]
    }

    func go(to page: Int, smooth: Bool = true) { stop = Stop(place: .init(page: page), smooth: smooth) }
    func show(_ place: FileReading.Place) { stop = Stop(place: place) }

    func ask(_ q: String) {
        asked?.stop()
        let a = PageAsk(q)
        withAnimation(Theme.Motion.pop) { asked = a }
        let name = ref.name, hasPages = isPDF
        a.run(for: chat, system: FileReading.system, prompt: { [weak self] limit in
            _ = await self?.loading?.value
            guard let pages = self?.pages, pages.contains(where: { !$0.allSatisfy(\.isWhitespace) }) else { return nil }
            return await Task.detached(priority: .userInitiated) {
                let b = BookNotes(title: name, pages: pages, hasPages: hasPages)
                return FileReading.prompt(q, document: FileReading.document(b, pages: pages, question: q, limit: limit))
            }.value
        }, visible: FileReading.visible, done: { [weak self] said in
            let r = FileReading.read(said, pages: self?.pages ?? [])
            if let p = r.place { self?.show(p) }
            return (r.text, r.place, [])
        })
    }

    func forget() { asked?.stop(); withAnimation(Theme.Motion.pane) { asked = nil } }

    func toChat(_ router: AppRouter) {
        guard let a = asked, let d = try? Data(contentsOf: ref.url),
              let file = AttachmentStore.save(d, mimeType: isPDF ? "application/pdf" : "text/plain", displayName: ref.name) else { return }
        let hub = HubServices.shared
        let from = hub.store.conversation(self.chat)
        let chat = hub.store.create(model: Seal.model(of: from), toolsEnabled: true)
        hub.store.update(chat) { $0.title = TitleMaker.plainTitle(a.question) }
        if from?.sealed == true { Seal.close(chat, like: from) }
        a.toChat(chat, files: [file], router: router)
    }

    static let questions = ["What is this about?", "Which dates matter?", "What do I have to do?"]
}

// MARK: - a recording

/// What the page of a recording shows: where it is, what's open, and the question about it.
@MainActor @Observable
final class RecordingDesk {
    let id: UUID
    let player = RecordingPlayer()
    /// which chapters are unfolded; -1 is the notes
    var open: Set<Int> = [0]
    /// how loud it is, in as many steps as the line has bars
    private(set) var levels: [Float] = []
    private(set) var question: PageAsk?
    /// the line that's being said (nil until it's played)
    private(set) var now: Int?
    /// the line an answer's time led to
    private(set) var asked: Int?

    /// Plays from a time an answer named, with its chapter open.
    func go(to t: Double, in r: Recording?) {
        guard let r else { return }
        let lines = r.lines, at = RecordingReading.line(at: t, in: lines) ?? 0
        if let k = RecordingReading.lines(lines, in: r.chapters ?? []).firstIndex(where: { $0.contains(at) }) {
            withAnimation(Theme.Motion.pane) { _ = open.insert(k) }
        }
        player.play(from: t)
        asked = nil
        Task { asked = at }   // once the chapter is there
    }

    /// Goes to a time without playing: a search led there, and the page is only on its way.
    func show(_ t: Double, in r: Recording?) {
        guard let r else { return }
        let lines = r.lines, at = RecordingReading.line(at: t, in: lines) ?? 0
        if let k = RecordingReading.lines(lines, in: r.chapters ?? []).firstIndex(where: { $0.contains(at) }) { open.insert(k) }
        player.seek(t)
        asked = nil
        Task { try? await Task.sleep(for: .milliseconds(450)); asked = at }
    }

    func turn(_ k: Int) {
        if open.contains(k) { open.remove(k) } else { open.insert(k) }
    }

    func follow(_ t: Double, _ lines: [RecordingReading.Line]) {
        let at = RecordingReading.line(at: t, in: lines)
        if at != now { now = at }
    }

    private static var all: [UUID: RecordingDesk] = [:]
    static func on(_ id: UUID) -> RecordingDesk {
        if let d = all[id] { return d }
        let d = RecordingDesk(id)
        all[id] = d
        return d
    }
    static func close(_ id: UUID) {
        guard let d = all.removeValue(forKey: id) else { return }
        d.question?.stop(); d.player.stop()
    }
    /// Its desk, if its page is open.
    static func open(_ id: UUID) -> RecordingDesk? { all[id] }
    static func hush() { for d in all.values where d.player.playing { d.player.pause() } }

    private init(_ id: UUID) {
        self.id = id
        guard let r = RecordingStore.shared.recording(id) else { return }
        let url = RecordingStore.shared.url(r)
        player.load(url)
        if TalkMaker.shared.making == id { player.expect(plays: false) }
        look(url)
    }

    /// A talk got longer (TalkMaker).
    func grew(_ url: URL, to seconds: Double, more: Bool) {
        player.grew(url, to: seconds, more: more)
        look(url)
    }

    @ObservationIgnored private var looking = false
    @ObservationIgnored private var next: URL?
    private func look(_ url: URL) {
        guard !looking else { next = url; return }
        looking = true
        Task {
            let l = await Task.detached(priority: .userInitiated) { RecordingDesk.read(url) }.value
            withAnimation(Theme.Motion.grow) { levels = l }
            looking = false
            if let n = next { next = nil; look(n) }
        }
    }

    static let bars = 64

    /// How loud each stretch is: a few short looks into it, so an hour is read in a moment.
    nonisolated static func read(_ url: URL) -> [Float] {
        guard let f = try? AVAudioFile(forReading: url), f.length > 0,
              let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 2048) else { return [] }
        let step = f.length / AVAudioFramePosition(bars)
        var out: [Float] = []
        for i in 0..<bars {
            var loud: Float = 0
            for k in 0..<3 {
                f.framePosition = min(f.length - 1, AVAudioFramePosition(i) * step + step * AVAudioFramePosition(k) / 3)
                guard (try? f.read(into: b, frameCount: 2048)) != nil, let x = b.floatChannelData?[0], b.frameLength > 0 else { continue }
                var sum: Float = 0
                for n in 0..<Int(b.frameLength) { sum += x[n] * x[n] }
                loud = max(loud, (sum / Float(b.frameLength)).squareRoot())
            }
            out.append(loud)
        }
        guard let top = out.max(), top > 0 else { return out }
        return out.map { ($0 / top).squareRoot() }
    }

    func ask(_ q: String) {
        guard AppPage.recording(id).staysHere else { ask(q, with: nil); return }
        Task {
            guard let ref = await JournalMind.shared.modelNow() else { AskStage.shared.say("That needs a model on this phone"); return }
            ask(q, with: ref)
        }
    }

    private func ask(_ q: String, with ref: ModelRef?) {
        guard let r = RecordingStore.shared.recording(id) else { return }
        question?.stop()
        let a = PageAsk(q), lines = r.lines
        withAnimation(Theme.Motion.pop) { question = a }
        a.run(with: ref, system: RecordingReading.answering, prompt: { limit in
            guard !lines.isEmpty else { return nil }
            return await Task.detached(priority: .userInitiated) {
                let whole = RecordingReading.outline(lines, most: .max)
                let text = whole.count <= limit ? whole : BookNotes(title: "Transcript", pages: [whole], hasPages: false, size: 1200).context(for: q, limit: limit)
                return "<transcript>\n\(text)\n</transcript>\n\nQuestion: \(q)"
            }.value
        }, visible: RecordingReading.withoutTimes, done: { said in
            // only times something was said at
            var seen = Set<Int>()
            let at = RecordingReading.times(in: said).compactMap { RecordingReading.line(at: $0, in: lines) }.filter { seen.insert($0).inserted }.map { lines[$0].start }
            return (RecordingReading.withoutTimes(said), nil, Array(at.prefix(4)))
        })
    }

    func forget() { question?.stop(); withAnimation(Theme.Motion.pane) { question = nil } }

    func toChat(_ router: AppRouter) {
        let hub = HubServices.shared, stays = AppPage.recording(id).staysHere, model = stays ? JournalMind.shared.model : hub.providers.resolvedDefault()
        // a chat without a model would go to the default one, which can be in the cloud
        if stays, model == nil { AskStage.shared.say("That needs a model on this phone"); return }
        guard let a = question, let chat = RecordingStore.shared.chat(about: id, store: hub.store, model: model) else { return }
        player.pause()
        a.toChat(chat, files: [], router: router)
    }

    static let questions = ["What was decided?", "What did they promise?", "What do I have to do?"]
}

// MARK: - the answer over the box

struct PageAnswer: View {
    let asked: PageAsk
    /// "Page 4", or a time
    struct Place: Identifiable {
        let name: String
        let go: () -> Void
        var id: String { name }
    }
    let places: [Place]
    let onChat: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text(asked.question).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
                .padding(.trailing, Theme.Size.iconButton)
            if asked.text.isEmpty, !asked.isDone {
                ProgressRow(text: "Reading")
            } else if !asked.text.isEmpty {
                Text(asked.text).font(Theme.Typography.title).foregroundStyle(Theme.Palette.text).lineLimit(12)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let e = asked.error { TroubleLine(text: e, trouble: nil, fix: nil) }
            if asked.isDone, asked.error == nil {
                Wrap(gap: Theme.Space.s) {
                    ForEach(places) { p in chip(p.name, p.go) }
                    chip("In a chat", onChat)
                }
                .transition(.opacity.combined(with: .offset(y: Theme.Space.m)))
            }
        }
        .padding(.horizontal, Theme.Space.xl).padding(.vertical, Theme.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .topTrailing) {
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.Palette.text)
                    .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .padding(Theme.Space.xs)
            .accessibilityLabel("Close")
        }
        .glassPane(Theme.Radius.askBox)
    }

    private func chip(_ name: String, _ run: @escaping () -> Void) -> some View {
        Button { Feel.tick(); run() } label: {
            Text(name).font(Theme.Typography.label).monospacedDigit().foregroundStyle(Theme.Palette.text)
                .padding(.horizontal, Theme.Space.l).frame(height: 34)
                .background(Theme.Palette.surfaceStrong, in: Pill())
                .padding(.vertical, 5).contentShape(Rectangle())
        }
        .buttonStyle(.press)
    }
}
