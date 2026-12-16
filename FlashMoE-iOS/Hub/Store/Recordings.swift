/*
 * Recordings.swift — meetings, lectures and voice notes: the audio, its
 * transcript (made on the phone) and AI-written notes. Files live in
 * Hub/recordings/<id>.m4a with one recordings.json index.
 */

import Foundation
import Observation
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

    var fileName: String { "\(id.uuidString).m4a" }
    var transcript: String { Transcriber.timestamped(segments ?? []) }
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

    static var dir: URL { HubPaths.dir("recordings") }
    private var index: URL { Self.dir.appendingPathComponent("recordings.json") }

    private init() {
        if let d = try? Data(contentsOf: index), let list = try? JSONDecoder().decode([Recording].self, from: d) {
            items = list
        }
    }

    func url(_ r: Recording) -> URL { Self.dir.appendingPathComponent(r.fileName) }
    func recording(_ id: UUID) -> Recording? { items.first { $0.id == id } }

    /// Takes a finished recording file, keeps it and starts the transcript.
    @discardableResult
    func add(file: URL, duration: Double, date: Date) -> UUID {
        let df = DateFormatter(); df.dateStyle = .medium; df.timeStyle = .short
        let r = Recording(date: date, duration: duration, title: "Recording, \(df.string(from: date))")
        try? FileManager.default.moveItem(at: file, to: url(r))
        items.insert(r, at: 0)
        save()
        transcribe(r.id)
        return r.id
    }

    func update(_ id: UUID, _ change: (inout Recording) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i]); save()
    }

    func delete(_ id: UUID) {
        guard let r = recording(id) else { return }
        try? FileManager.default.removeItem(at: url(r))
        items.removeAll { $0.id == id }
        save()
    }

    func transcribe(_ id: UUID) {
        guard let r = recording(id), transcribing[id] == nil else { return }
        transcribing[id] = ""
        update(id) { $0.error = nil }
        let file = url(r)
        Task {
            do {
                let segments = try await Transcriber.transcribe(file) { [weak self] soFar in self?.transcribing[id] = soFar }
                update(id) { $0.segments = segments; if segments.isEmpty { $0.error = "No speech was found in this recording." } }
            } catch {
                update(id) { $0.error = error.localizedDescription }
            }
            transcribing[id] = nil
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
                let limit = resolved.provider is LocalEngineProvider ? 24_000 : 400_000
                var cut = false
                if transcript.count > limit { transcript = String(transcript.prefix(limit)); cut = true }
                let request = ChatRequest(model: model.model, system: Self.notesPrompt,
                                          messages: [.user("Recording from \(r.date.formatted(date: .complete, time: .shortened)), \(Transcriber.clock(r.duration)) long\(cut ? " (transcript shortened to fit the model)" : ""):\n\n\(transcript)")],
                                          maxTokens: 3000)
                var out = ""
                for try await ev in resolved.provider.stream(request) {
                    if case .text(let t) = ev { out += t; writing[id] = out }
                }
                let notes = out.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !notes.isEmpty else { throw ProviderError("The model returned no notes.") }
                update(id) { rec in
                    rec.notes = Self.body(notes)
                    rec.notesModel = resolved.label
                    if let t = Self.title(notes) { rec.title = t }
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
        let chat = store.create(model: model, toolsEnabled: tools)
        var system = HubSettings.systemPrompt
        if !system.isEmpty { system += "\n\n" }
        system += "The user recorded \"\(r.title)\" on \(r.date.formatted(date: .complete, time: .shortened)) (\(Transcriber.clock(r.duration)) long) and wants to talk about it. Answer from the transcript and cite moments as [mm:ss].\n\n<transcript>\n\(r.transcript)\n</transcript>"
        if let n = r.notes { system += "\n\n<notes>\n\(n)\n</notes>" }
        store.update(chat) { c in c.systemPrompt = system; c.title = r.title }
        return chat
    }

    private func save() {
        if let d = try? JSONEncoder().encode(items) { try? d.write(to: index, options: .atomic) }
    }
}
