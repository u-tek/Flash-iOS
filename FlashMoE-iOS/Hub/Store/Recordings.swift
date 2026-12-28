/*
 * Recordings.swift — meetings, lectures and voice notes: the audio, its
 * transcript (made on the phone), who says what (SpeakerModel) and AI-written
 * notes. A talk two voices had about a text (TalkMaker) is kept as one too. Files
 * live in Hub/recordings/<id>.m4a with one recordings.json index.
 */

import Foundation
import Observation
import SwiftUI
import HubKit

struct Recording: Codable, Identifiable, Hashable {
    var id = UUID()
    var date: Date
    var duration: Double
    var title: String
    var segments: [Transcriber.Segment]?
    var notes: String?
    var notesModel: String?
    var error: String?
    /// nil: not looked for yet; empty: it has none
    var chapters: [RecordingReading.Chapter]?
    /// Who says which line. nil: not looked for yet; empty: there's one voice
    var speakers: RecordingReading.Speakers?
    /// Two voices talking a text through; nil: it was recorded
    var talk: Talk?

    struct Talk: Codable, Hashable {
        /// What it's about is only for a model on the phone or the PC.
        var isPrivate: Bool
        /// How much of the text it's about, when that isn't all of it: 0...1
        var covers: Double?
        /// Its sound is still a wav that can get longer.
        var isOpen: Bool?
    }

    /// It still has the name it got from the clock.
    var isUnnamed: Bool { title.hasPrefix(Self.plainName) }
    static let plainName = "Recording, "
    var lines: [RecordingReading.Line] {
        let s = segments ?? [], who = speakers?.each(of: s.count) ?? []
        return s.indices.map { i in RecordingReading.Line(start: s[i].start, text: s[i].text, who: i < who.count ? who[i] : nil) }
    }
    /// Notes and words, to hand on.
    var shared: String {
        "# \(title)\n\(date.formatted(date: .complete, time: .shortened))\n\n" + (notes.map { $0 + "\n\n" } ?? "") + "## Transcript\n\n" + transcript
    }

    var fileName: String { "\(id.uuidString).\(talk?.isOpen == true ? "wav" : "m4a")" }
    var transcript: String { RecordingReading.outline(lines, most: .max) }
}

@MainActor
@Observable
final class RecordingStore {
    static let shared = RecordingStore()

    private(set) var items: [Recording] = []
    /// Recordings being transcribed, with the text so far.
    private(set) var transcribing: [UUID: String] = [:]
    /// Recordings whose notes are being written, with the text so far.
    private(set) var writing: [UUID: String] = [:]
    /// Recordings a model is naming and finding the chapters of.
    private(set) var naming: Set<UUID> = []
    /// Recordings whose speakers are being told apart.
    private(set) var finding: Set<UUID> = []
    @ObservationIgnored private var lastFind: Task<Void, Never>?

    static var dir: URL { HubPaths.dir("recordings") }
    private var index: URL { Self.dir.appendingPathComponent("recordings.json") }

    private init() {
        if let d = try? Data(contentsOf: index), let list = try? JSONDecoder().decode([Recording].self, from: d) {
            items = list
        }
        if items.contains(where: { $0.talk?.isOpen == true }) { Task { await TalkMaker.shared.tidyUp() } }
    }

    func url(_ r: Recording) -> URL { Self.dir.appendingPathComponent(r.fileName) }
    func recording(_ id: UUID) -> Recording? { items.first { $0.id == id } }

    /// Takes a finished recording file, keeps it and starts the transcript.
    @discardableResult
    func add(file: URL, duration: Double, date: Date) -> UUID {
        let df = DateFormatter(); df.dateStyle = .medium; df.timeStyle = .short
        let r = Recording(date: date, duration: duration, title: Recording.plainName + df.string(from: date))
        try? FileManager.default.moveItem(at: file, to: url(r))
        items.insert(r, at: 0)
        save()
        transcribe(r.id)
        return r.id
    }

    /// A talk that's going to be made.
    func add(talk r: Recording) { items.insert(r, at: 0); save() }

    func update(_ id: UUID, _ change: (inout Recording) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
        save()
    }

    func delete(_ id: UUID) {
        guard let r = recording(id) else { return }
        TalkMaker.shared.forget(id)
        try? FileManager.default.removeItem(at: url(r))
        items.removeAll { $0.id == id }
        save()
    }

    func transcribe(_ id: UUID) {
        guard let r = recording(id), r.talk == nil, transcribing[id] == nil else { return }
        transcribing[id] = ""
        update(id) { $0.error = nil }
        let file = url(r)
        Task {
            do {
                let segments = try await Transcriber.transcribe(file) { [weak self] soFar in self?.transcribing[id] = soFar }
                let unnamed = recording(id)?.isUnnamed ?? false
                update(id) { r in
                    r.segments = segments
                    r.chapters = nil
                    r.speakers = nil
                    if segments.isEmpty { r.error = "No speech was found in this recording." }
                    if r.isUnnamed, let t = RecordingReading.plainTitle(r.lines) { r.title = t }
                }
                readChapters(id, names: unnamed)
                findSpeakers(id, like: r)
            } catch {
                update(id) { $0.error = error.localizedDescription }
            }
            transcribing[id] = nil
        }
    }

    /// Who says each line, worked out on the phone. By itself after the transcript; `asked`: from the menu.
    /// `old`: the recording before it was written down again, for the names given there.
    func findSpeakers(_ id: UUID, like old: Recording? = nil, asked: Bool = false) {
        guard let r = recording(id), r.talk == nil, let said = r.segments, !said.isEmpty, asked || said.count > 1, !finding.contains(id), !UIDemo.isOn else { return }
        finding.insert(id)
        let before = lastFind, file = url(r), lines = r.lines, from = old ?? r
        lastFind = Task {
            await before?.value
            defer { finding.remove(id) }
            do {
                guard let heard = try await SpeakerPack.heard(in: file, length: r.duration, asked: asked) else { return }
                let had = from.speakers ?? RecordingReading.Speakers(), then = from.lines
                let found = await Task.detached(priority: .userInitiated) {
                    RecordingReading.speakers(lines, heard: heard).named(like: had, then, lines)
                }.value
                guard recording(id)?.segments == said else { return }   // written down again meanwhile
                withAnimation(Theme.Motion.pane) { update(id) { $0.speakers = found } }
                if asked, found.count < 2 { AskStage.shared.say(Set(heard.map(\.voice)).count < 2 ? "Only one voice was heard" : "The voices couldn't be told apart") }
            } catch {
                DiagnosticsCenter.shared.log("[speakers] \(error.localizedDescription)")
                if asked { AskStage.shared.say(error.localizedDescription) }
            }
        }
    }

    /// Gives a speaker a name, everywhere in the recording.
    func rename(_ id: UUID, speaker: Int, to name: String) {
        update(id) { r in
            guard let c = r.speakers?.rename(speaker, name) else { return }
            r.title = RecordingReading.renamed(r.title, from: c.old, to: c.new)
            r.notes = r.notes.map { RecordingReading.renamed($0, from: c.old, to: c.new) }
            r.chapters = r.chapters?.map { RecordingReading.Chapter(title: RecordingReading.renamed($0.title, from: c.old, to: c.new), start: $0.start) }
        }
        LooseEndDesk.shared.named()
    }

    /// The user's own first (what "Me" says can be a loose end), then the names people have in the other recordings, newest first.
    func knownNames(besides id: UUID) -> [String] {
        ["Me"] + items.filter { $0.id != id && $0.talk == nil }.flatMap { r in (r.speakers?.names ?? [:]).sorted { $0.key < $1.key }.map(\.value) }
    }

    /// Its chapters, and a better name with `names`, from a model on the phone or the user's own
    /// computer. Without one the recording stays as it is: it never goes to a cloud model by itself.
    func readChapters(_ id: UUID, names: Bool = false) {
        guard let r = recording(id), r.chapters == nil, r.talk?.isOpen != true, !r.lines.isEmpty, !naming.contains(id),
              !UIDemo.isOn, let ref = JournalMind.shared.model else { return }
        let hub = HubServices.shared, plain = r.title, was = r.speakers ?? RecordingReading.Speakers()
        naming.insert(id)
        Task {
            defer { naming.remove(id) }
            if hub.providers.localModels.isEmpty { await hub.providers.refreshLocalModels() }
            while hub.runner.isRunning || PhoneWork.isMaking { try? await Task.sleep(for: .seconds(1)) }
            guard let m = try? ProviderFactory.make(ref, providers: hub.providers, engine: hub.engine) else { return }
            let words = RecordingReading.outline(r.lines, most: 9_000)
            guard let said = try? await OneShot(provider: AskedFrom(SentFrom(page: "Recordings"), m.provider), model: ref.model).ask(words, system: RecordingReading.system, maxTokens: 260) else { return }
            let found = RecordingReading.read(said, lines: r.lines)
            withAnimation(Theme.Motion.pane) {
                update(id) { r in
                    // someone may have got a name meanwhile
                    r.chapters = found.chapters.map { RecordingReading.Chapter(title: r.speakers?.caughtUp($0.title, from: was) ?? $0.title, start: $0.start) }
                    if names, r.title == plain, let t = found.title { r.title = t }   // unless it was renamed meanwhile
                }
            }
        }
    }

    /// Notes (summary, decisions, action items) from the transcript, by the chosen model.
    func writeNotes(_ id: UUID, model: ModelRef) {
        guard let r = recording(id), writing[id] == nil, !(r.segments ?? []).isEmpty else { return }
        let s = HubServices.shared
        writing[id] = ""
        update(id) { $0.error = nil }
        Task {
            defer { writing[id] = nil }
            do {
                if model.providerId == ProviderStore.onDeviceId && s.runner.isRunning {
                    throw ProviderError("The on-device model is busy with a chat. Try again when it's done.")
                }
                let resolved = try ProviderFactory.make(model, providers: s.providers, engine: s.engine)
                var transcript = r.transcript
                let limit = resolved.provider is LocalEngineProvider || resolved.provider is ForgeProvider ? 24_000 : 400_000
                var cut = false
                if transcript.count > limit { transcript = String(transcript.prefix(limit)); cut = true }
                let request = ChatRequest(model: model.model, system: Self.notesPrompt,
                                          messages: [.user("Recording from \(r.date.formatted(date: .complete, time: .shortened)), \(Transcriber.clock(r.duration)) long\(cut ? " (transcript shortened to fit the model)" : ""):\n\n\(transcript)")],
                                          maxTokens: 3000)
                var out = ""
                for try await ev in AskedFrom(SentFrom(page: "Recordings"), resolved.provider).stream(request) {
                    out.collect(ev); writing[id] = out
                }
                let notes = out.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !notes.isEmpty else { throw ProviderError("The model returned no notes.") }
                update(id) { rec in
                    rec.notes = rec.speakers?.caughtUp(Self.body(notes), from: r.speakers ?? RecordingReading.Speakers()) ?? Self.body(notes)
                    rec.notesModel = resolved.label
                    if rec.isUnnamed, let t = Self.title(notes) { rec.title = t }
                }
            } catch {
                update(id) { $0.error = error.localizedDescription }
            }
        }
    }

    static let notesPrompt = """
    You turn a recording's transcript into notes. The transcript may have recognition mistakes; fix obvious ones silently. Use only what was said.
    Reply in Markdown in the transcript's language:
    - First line: "# " and a short title (at most 8 words).
    - **Summary**: 3 to 6 bullets.
    - **Decisions**: bullets, or leave the section out if there were none.
    - **Action items**: "- [ ] who: what (when)" when said, or leave it out.
    - **Open questions**: bullets, or leave it out.
    For a lecture or talk, use **Key points** and **Terms** instead of Decisions and Action items.
    Cite moments as [mm:ss] from the transcript when useful.
    When each line starts with who says it, write those names exactly as they stand there, "Speaker 1" too.
    """

    /// The title line, if the model wrote one.
    static func title(_ notes: String) -> String? {
        guard let first = notes.split(separator: "\n", maxSplits: 1).first, first.hasPrefix("# ") else { return nil }
        let t = first.dropFirst(2).trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : String(t.prefix(80))
    }

    /// Notes without the title line.
    static func body(_ notes: String) -> String {
        guard title(notes) != nil, let nl = notes.firstIndex(of: "\n") else { return notes }
        return notes[notes.index(after: nl)...].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A chat that knows the recording, ready for questions.
    func chat(about id: UUID, store: ConversationStore, model: ModelRef?) -> UUID? {
        guard let r = recording(id), !(r.segments ?? []).isEmpty else { return nil }
        let tools = UserDefaults.standard.object(forKey: HubSettings.toolsDefaultKey) as? Bool ?? true
        let chat = store.create(model: model, toolsEnabled: tools && r.talk?.isPrivate != true)
        let own = SavedPrompt.told(chat: nil, alone: false, every: HubSettings.systemPrompt, everyAlone: HubSettings.promptAlone)
        var system = own.text
        if !system.isEmpty { system += "\n\n" }
        let what = r.talk == nil ? "recorded \"\(r.title)\" on \(r.date.formatted(date: .complete, time: .shortened))" : "listened to two voices talk \"\(r.title)\" through"
        system += "The user \(what) (\(Transcriber.clock(r.duration)) long) and wants to talk about it. Answer from the transcript and cite moments as [mm:ss].\n\n<transcript>\n\(r.transcript)\n</transcript>"
        if let n = r.notes { system += "\n\n<notes>\n\(n)\n</notes>" }
        store.update(chat) { c in c.systemPrompt = system; c.promptAlone = own.alone; c.title = r.title }
        return chat
    }

    private func save() {
        if let d = try? JSONEncoder().encode(items) { try? d.write(to: index, options: .atomic) }
    }
}
