/*
 * LearnStore.swift — what's kept of learning a language, all of it on the phone: which language, what the learner knows
 * (HubKit's LanguageFiles), what happened each day (LearnDays), an exercise that's half done (LearnRound), and the
 * language's own word data, which is downloaded once after a yes and compared with its checksum.
 */

import CryptoKit
import Foundation
import HubKit
import Observation

@MainActor @Observable
final class LearnStore {
    static let shared = LearnStore()

    /// What was chosen. Anything missing in an older file is what it is without it.
    struct Choices: Codable, Equatable {
        var language: String?
        /// A voice for a language, by its identifier; none: the best one the iPhone has.
        var voices: [String: String] = [:]
        /// The model that teaches; nil: the best on the phone or the PC.
        var model: ModelRef?
        /// How high and how wide the learner's voice goes, so its tones are heard from the first word on.
        var tone: ToneVoice?

        init() {}
        private enum CodingKeys: String, CodingKey { case language, voices, model, tone }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            language = (try? c.decodeIfPresent(String.self, forKey: .language)) ?? nil
            voices = ((try? c.decodeIfPresent([String: String].self, forKey: .voices)) ?? nil) ?? [:]
            model = (try? c.decodeIfPresent(ModelRef.self, forKey: .model)) ?? nil
            tone = (try? c.decodeIfPresent(ToneVoice.self, forKey: .tone)) ?? nil
        }
    }

    private(set) var choices = Choices()
    /// Of the language that's open.
    private(set) var days = LearnDays()
    private(set) var round: LearnRound?

    /// The screenshots have a folder of their own.
    @ObservationIgnored let folder = UIDemo.isOn ? FileManager.default.temporaryDirectory.appendingPathComponent("learn", isDirectory: true) : HubPaths.dir("learn")
    var files: LanguageFiles { LanguageFiles(folder) }
    var pack: LanguagePack? { choices.language.flatMap { LanguagePacks.pack($0) } }
    /// The languages somebody began with.
    private(set) var begun: [String] = []

    @ObservationIgnored private var writing: Task<Void, Never>?

    private init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let c: Choices = read("choices.json") { choices = c }
        begun = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix("language-") && $0.hasSuffix(".json") }
            .map { String($0.dropFirst(9).dropLast(5)) }.sorted()
        open()
    }

    private func name(_ what: String) -> String { "\(what)-\((choices.language ?? "none").filter { $0.isLetter || $0.isNumber || $0 == "-" }).json" }

    /// Reads what belongs to the chosen language. Home asks for this one, so the days wait until the page is there.
    private func open() {
        days = LearnDays(); hasDays = false; round = nil
        if choices.language != nil, let r: LearnRound = read(name("round")) { round = r }
    }
    /// What couldn't be opened when the app began is tried again.
    func lookAgain() {
        if shut.contains("choices.json"), let c: Choices = read("choices.json") { choices = c; open() }
        else if shut.contains(name("round")), let r: LearnRound = read(name("round")) { round = r }
    }
    @ObservationIgnored private var hasDays = false
    func readDays() {
        guard !hasDays, choices.language != nil else { return }
        if let d: LearnDays = read(name("days")) { days = d }
        hasDays = !shut.contains(name("days"))
    }

    func choose(language: String) {
        guard choices.language != language else { return }
        choices.language = language
        keep(choices, "choices.json")
        open()
    }
    func choose(voice: String?) { if let l = choices.language { choices.voices[l] = voice; keep(choices, "choices.json") } }
    func heard(_ v: ToneVoice) { choices.tone = v; keep(choices, "choices.json") }
    func choose(model: ModelRef?) { choices.model = model; keep(choices, "choices.json") }

    // MARK: what happens

    func keep(_ l: LanguageLearner) {
        if !begun.contains(l.language) { begun = (begun + [l.language]).sorted() }
        let all = files
        later { var l = l; l.tidy(); try all.write(l) }
    }
    func add(_ e: LearnEvent) { readDays(); days.add(e); keep(days, name("days")) }
    func add(_ r: [LanguageResult], _ s: LanguageStudy) { readDays(); days.add(r, s); keep(days, name("days")) }
    func remove(_ e: LearnEvent) {
        readDays()
        days.remove(e.id); keep(days, name("days"))
        if !e.file.isEmpty { try? FileManager.default.removeItem(at: folder.appendingPathComponent(e.file)) }
        if e.tape != nil, let l = choices.language { LearnTakes.delete(e.id, l) }
    }
    /// The learner's voice goes with the talk that's put away; what they kept, and what's going on, stays.
    func tidyTakes() {
        guard let l = choices.language, hasDays, !shut.contains(name("round")) else { return }
        var kept: [UUID: Set<String>] = [:]
        for e in days.events { if let t = e.tape { kept[e.id, default: []].formUnion(t.turns.flatMap(\.takes).map(\.id)) } }
        if let r = round, let t = try? JSONDecoder().decode(LearnTalked.self, from: Data(r.kept.utf8)) { kept[t.id, default: []].formUnion(t.told.flatMap { $0.takes ?? [] }.map(\.id)) }
        LearnTakes.tidy(l, but: kept)
    }
    /// Written down after every answer.
    func half(_ r: LearnRound?) {
        round = r
        if let r { keep(r, name("round")) } else { let f = folder.appendingPathComponent(name("round")); later { if FileManager.default.fileExists(atPath: f.path) { try FileManager.default.removeItem(at: f) } } }
    }

    /// Everything about one language goes: what they know, the notes, the days, the photos. The word data stays.
    func forget() {
        guard let l = choices.language else { return }
        readDays()
        for e in days.events where !e.file.isEmpty { try? FileManager.default.removeItem(at: folder.appendingPathComponent(e.file)) }
        days = LearnDays(); round = nil
        begun.removeAll { $0 == l }
        LearnTakes.tidy(l, but: [:])
        let all = files, own = [name("days"), name("round")].map { folder.appendingPathComponent($0) }, gone = own + own.map(HubPaths.aside)
        later { all.delete(l); for f in gone { try? FileManager.default.removeItem(at: f) } }
    }

    /// What was written down so far is on the disk.
    func settled() async { await writing?.value }

    // MARK: files

    /// There, but it couldn't be opened, as on a locked phone: nothing is written over it until it could be read.
    @ObservationIgnored private var shut: Set<String> = []

    private func read<T: Decodable>(_ name: String) -> T? {
        let f = folder.appendingPathComponent(name)
        shut.remove(name)
        guard let d = try? Data(contentsOf: f) else {
            if FileManager.default.fileExists(atPath: f.path) { shut.insert(name) }
            return nil
        }
        if let v = try? JSONDecoder().decode(T.self, from: d) { return v }
        HubPaths.putAside(f)
        return nil
    }
    private func keep<T: Encodable>(_ v: T, _ name: String) {
        let f = folder.appendingPathComponent(name)
        guard !shut.contains(name), let d = try? JSONEncoder().encode(v) else { return }
        later { try d.write(to: f, options: .atomic) }
    }
    /// One after another and away from the screen, so a later state never lands before an earlier one.
    private func later(_ work: @escaping @Sendable () throws -> Void) {
        let before = writing
        writing = Task.detached(priority: .utility) {
            await before?.value
            do { try work() } catch { await DiagnosticsCenter.shared.recordError("learn", error.localizedDescription) }
        }
    }
}

// MARK: - the language's own data

/// A language's words, what its characters are made of, sentences people wrote with them, and how they're written.
struct LearnShelf: Sendable {
    var words: WordsFile?
    var parts: WordsParts?
    var sentences: ReadingSentences?
    var strokes: StrokeBook?
    /// What's asked with them. It takes a moment to make, so it's made once, with the files.
    var drills: Drills?
}

/// The files a language is learned with: the dictionary, and whatever else its pack lists with a size and a checksum.
@MainActor @Observable
final class LearnData {
    static let shared = LearnData()
    private(set) var progress: Double?
    private(set) var failed = false
    @ObservationIgnored private var work: Task<Void, Never>?

    nonisolated static func folder(_ p: LanguagePack) -> URL { HubPaths.dir("learn").appendingPathComponent("data-\(p.short)", isDirectory: true) }
    /// The ones that can be downloaded.
    nonisolated static func files(_ p: LanguagePack) -> [LanguageData] {
        p.data.filter { !$0.file.isEmpty && $0.bytes > 0 && $0.sha256.count == 64 }.reduce(into: []) { out, d in if !out.contains(where: { $0.file == d.file }) { out.append(d) } }
    }
    nonisolated static func address(_ d: LanguageData, _ p: LanguagePack) -> URL? {
        d.file.hasPrefix("https://") ? URL(string: d.file) : nil
    }
    nonisolated static func place(_ d: LanguageData, _ p: LanguagePack) -> URL { folder(p).appendingPathComponent((d.file as NSString).lastPathComponent) }
    /// By size: the checksum was compared when it came.
    nonisolated static func missing(_ p: LanguagePack) -> [LanguageData] {
        files(p).filter { d in ((try? FileManager.default.attributesOfItem(atPath: place(d, p).path))?[.size] as? Int) != d.bytes }
    }

    /// What's on the phone of it, opened. The files are searched where they lie, not read into memory.
    nonisolated static func shelf(_ p: LanguagePack) -> LearnShelf {
        func file(_ part: LanguageNeed) -> URL? {
            files(p).first { $0.part == part }.map { place($0, p) }.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        }
        var all = LearnShelf(words: file("words").flatMap { try? WordsFile($0) }, parts: file("parts").flatMap { try? WordsParts($0) },
                          sentences: file("sentences").flatMap { try? ReadingSentences($0) },
                          strokes: file("strokes").flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }.flatMap { try? StrokeBook($0) })
        var words: any LanguageLexicon = LanguageWordList()
        if let w = all.words { words = w }
        all.drills = Drills(p, words, parts: all.parts, strokes: all.strokes, sentences: all.sentences)
        return all
    }

    func get(_ p: LanguagePack, done: @escaping @MainActor () -> Void) {
        guard work == nil else { return }
        failed = false; progress = 0
        work = Task {
            let ok = await fetch(p)
            work = nil; progress = nil; failed = !ok && !Task.isCancelled
            if ok { done() }
        }
    }
    func cancel() { work?.cancel() }

    private func fetch(_ p: LanguagePack) async -> Bool {
        let all = Self.missing(p), whole = Double(max(1, all.reduce(0) { $0 + $1.bytes }))
        var had = 0.0
        for d in all {
            guard let u = Self.address(d, p) else { return false }
            let before = had
            do { try await Self.load(d, from: u, to: Self.place(d, p)) { n in await MainActor.run { self.progress = min(1, (before + Double(n)) / whole) } } } catch {
                if !Task.isCancelled { DiagnosticsCenter.shared.recordError("learn data", error.localizedDescription) }
                return false
            }
            had += Double(d.bytes)
        }
        return true
    }

    nonisolated private static func load(_ d: LanguageData, from u: URL, to file: URL, told: @Sendable (Int) async -> Void) async throws {
        let (bytes, r) = try await URLSession.shared.bytes(for: URLRequest(url: u).leaving(.page, to: "GitHub"))
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        var data = Data(capacity: d.bytes), part: [UInt8] = []
        part.reserveCapacity(1 << 18)
        for try await b in bytes {
            part.append(b)
            guard part.count == 1 << 18 else { continue }
            data.append(contentsOf: part); part.removeAll(keepingCapacity: true)
            guard data.count <= d.bytes else { throw URLError(.dataLengthExceedsMaximum) }
            await told(data.count)
        }
        data.append(contentsOf: part)
        guard data.count == d.bytes, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == d.sha256.lowercased() else { throw URLError(.cannotDecodeContentData) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }
}
