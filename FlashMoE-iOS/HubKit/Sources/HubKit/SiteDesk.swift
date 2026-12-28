/*
 * SiteDesk.swift — where a chat's website is made. It takes the files out of what the model
 * writes (or watches its file tools), saves them in the site's folder, gets the photos,
 * opens the page, and sends the model back to what's broken. What the chat keeps is the
 * finished site and a sentence, never code.
 */

import Foundation

public final class SiteDesk: @unchecked Sendable {
    /// How the model writes: with file tools, or into its reply.
    public enum Way: Sendable { case tools, reply }

    public enum Stage: Sendable, Equatable {
        /// The file being written, and how many lines it has so far.
        case writing(file: String, lines: Int)
        case pictures(Int)
        case trying
        case fixing(Int)
        case done(problems: Int)
    }

    /// What the app does for the desk.
    public struct Doors: Sendable {
        /// Opens the page in the folder and tries it: what `PageProbe.look` returned, and a
        /// picture of it. Nil when it can't be opened now.
        public var open: @Sendable (URL) async -> (found: JSONValue, picture: Attachment?)?
        /// Finds photos: file name → bytes, and lines that say who made them.
        public var pictures: @Sendable ([SitePictures.Wanted]) async -> (pictures: [String: Data], credits: [String])
        public var online: @Sendable () -> Bool
        /// The site changed: a version to keep. Called once per answer, when it's done.
        public var made: @Sendable (_ title: String, _ problems: [PageReport.Problem]) -> Void
        public var stage: @Sendable (Stage) -> Void
        /// How the files look so far, for a small picture of the page while it's written: told
        /// when one is finished, and now and then while the page itself is written.
        public var draft: @Sendable ([String: String]) -> Void

        public init(open: @escaping @Sendable (URL) async -> (found: JSONValue, picture: Attachment?)?,
                    pictures: @escaping @Sendable ([SitePictures.Wanted]) async -> (pictures: [String: Data], credits: [String]) = { _ in ([:], []) },
                    online: @escaping @Sendable () -> Bool = { true },
                    made: @escaping @Sendable (String, [PageReport.Problem]) -> Void = { _, _ in },
                    stage: @escaping @Sendable (Stage) -> Void = { _ in },
                    draft: @escaping @Sendable ([String: String]) -> Void = { _ in }) {
            self.open = open; self.pictures = pictures; self.online = online; self.made = made; self.stage = stage; self.draft = draft
        }
    }

    public let id: UUID
    public let folder: URL
    /// The folder as the model names it ("Sites/bakery").
    public let name: String
    public let way: Way
    /// The model's context, when it's small enough to matter.
    public let context: Int?
    public let seesPictures: Bool
    /// The model was made for web pages: it gets the brief it knows, and time to think.
    private let designer: Bool
    /// Its instructions when the model starts building in the middle of an answer.
    private let system: String
    /// Room for a reply with files in it, for services that want a limit and default to a short one.
    private let output: Int?
    private let doors: Doors
    /// The part of the page the message is about, when it was tapped.
    private let part: SitePart?

    /// Times the model is sent back to fix what broke, and to go on with a cut-off file.
    private let mends = 3, goes = 5

    // the state of one answer; `lock` guards it, the agent uses it from one task at a time
    private let lock = NSLock()
    private var kept = ""                 // code from replies that were cut off, to be gone on with
    private var words: [String] = []      // what the chat shows besides the site
    private var aside: [Message] = []     // sent to the model, kept out of the chat
    private var rounds = 0, went = 0
    private var building = false
    private var last: [PageReport.Problem] = []
    private var title = ""
    private var showedPicture = false, drafting = false
    private var card: UUID?               // the message the site's card is in
    private var kind: Building.Kind
    private var called: String?           // what the model asked the builder for
    private var pushed = false            // told once to stop planning and write
    private var draft = ""                // the reply as it's coming in
    private var sketched = 0              // how far the page was when the app was last given it
    private var written: [String: String] = [:]   // files the model is writing with its tools

    public init(id: UUID, folder: URL, name: String, way: Way, context: Int? = nil, seesPictures: Bool = false, building: Bool,
                kind: Building.Kind = .website, designer: Bool = false, system: String = "", output: Int? = nil, part: SitePart? = nil, doors: Doors) {
        self.kind = kind; self.designer = designer; self.system = system; self.output = output; self.part = part
        self.id = id; self.folder = folder; self.name = name; self.way = way; self.context = context
        self.seesPictures = seesPictures; self.doors = doors
        let there = Self.read(folder)
        self.building = building || Self.page(there.keys) != nil
        title = there["index.html"].flatMap(PageWriting.title) ?? ""
    }

    /// It's making or changing a site, not just answering.
    public var isBuilding: Bool { locked { building } }

    /// The file that is the page: index.html, or a React component the app wraps in one.
    public static func page(_ names: some Sequence<String>) -> String? {
        let all = Set(names)
        return ["index.html", "App.jsx", "App.tsx"].first(where: all.contains)
    }

    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }

    // MARK: The folder

    private static let kinds: Set<String> = ["html", "htm", "css", "js", "mjs", "jsx", "tsx", "json", "svg", "md", "txt", "csv"]

    /// The site's files that can be read as text (not the photos' credits).
    public static func read(_ folder: URL) -> [String: String] {
        var out: [String: String] = [:]
        for f in names(folder) where kinds.contains(f.split(separator: ".").last?.lowercased() ?? "") && f != "images/credits.txt" {
            if let d = try? Data(contentsOf: folder.appendingPathComponent(f)), d.count < 2_000_000 { out[f] = String(decoding: d, as: UTF8.self) }
        }
        return out
    }

    public static func names(_ folder: URL) -> [String] {
        let base = folder.standardizedFileURL.path
        guard let e = FileManager.default.enumerator(atPath: base) else { return [] }
        return e.compactMap { $0 as? String }.filter { p in
            var dir: ObjCBool = false
            return !p.split(separator: "/").contains { $0.hasPrefix(".") } && FileManager.default.fileExists(atPath: base + "/" + p, isDirectory: &dir) && !dir.boolValue
        }.sorted()
    }

    private func write(_ files: [String: String], over old: [String: String]) {
        for (f, code) in files where old[f] != code { put(Data(code.utf8), f) }
    }

    private func put(_ data: Data, _ file: String) {
        let clean = PageWriting.plain(file)
        guard !clean.isEmpty else { return }
        let u = folder.appendingPathComponent(clean)
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: u, options: .atomic)
    }

    /// The page first, then the rest.
    private static func ordered(_ files: [String: String]) -> [(name: String, code: String)] {
        files.sorted { a, b in (a.key == "index.html" ? "" : a.key) < (b.key == "index.html" ? "" : b.key) }.map { ($0.key, $0.value) }
    }

    // MARK: What the model gets

    public var workshop: Workshop {
        Workshop(prepare: { [self] in prepare(&$0) }, live: { [self] in live($0) }, draft: { [self] in draft($0, $1) }, reply: { [self] in await reply($0, $1) },
                 tools: { [self] in await tools($0, $1) }, steps: { [self] in isBuilding ? 40 : 0 })
    }

    /// How to build, once there's something to build. Until then the model only knows the
    /// builder is there (`tool`), and gets this when it calls it.
    public func guidance() -> String? { isBuilding ? instructions() : nil }

    /// The same for a cloud model with file tools, to go with its next question: how to build
    /// once in a chat, and the files whenever they aren't what it knows.
    public func asides(after messages: [Message]) -> [Aside] {
        guard way == .tools else { return [] }
        let note = part.map { [Aside(.part, $0.note.trimmingCharacters(in: .whitespacesAndNewlines))] } ?? []
        guard isBuilding else { return note }
        let files = Self.read(folder), start = "You're building in \(name)/"
        // from the app with an earlier question, or from the builder when the model called it
        let knows = messages.contains { m in
            m.aside?.contains { $0.kind == .site && $0.text.contains(start) } == true || m.toolResults.contains { $0.name == Self.toolName && $0.content.contains(start) }
        }
        return (knows ? [] : [Aside(.site, Building.toolGuidance(nil, folder: name, kind: locked { kind }))])
            + (Building.filesNow(.init(folder: name, files: Self.ordered(files).map { ($0.name, $0.code.utf8.count) })).map { [Aside(.files, $0)] } ?? []) + note
    }

    private func instructions() -> String {
        let files = Self.read(folder), kind = locked { self.kind }
        switch way {
        case .tools:
            return Building.toolGuidance(files.isEmpty ? nil : .init(folder: name, files: Self.ordered(files).map { ($0.name, $0.code.utf8.count) }), folder: name, kind: kind)
        case .reply:
            let there = Self.page(files.keys) != nil
            return designer && !there ? Building.designerGuidance() : Building.replyGuidance(changing: there, kind: kind)
        }
    }

    // MARK: The builder as a tool

    public static let toolName = "build_website"

    public static let toolSpec = ToolSpec(name: toolName, description: InReply.Told.builderTool, parameters: ["type": "object", "required": ["brief"], "properties": [
            "brief": ["type": "string", "description": "What to build or change, in one to three sentences, with everything the user said about it"],
            "kind": ["type": "string", "enum": .array(Building.Kind.allCases.map { .string($0.rawValue) })],
        ]])

    private struct Tool: AgentTool {
        let desk: SiteDesk
        var spec: ToolSpec { SiteDesk.toolSpec }
        func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput { ToolOutput(desk.begin(arguments)) }
    }

    /// The website builder, for the model to call.
    public var tool: AgentTool { Tool(desk: self) }

    /// The model called the builder: from here on this answer makes a site.
    private func begin(_ a: JSONValue) -> String {
        let brief = a["brief"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", was = isBuilding
        locked {
            if !was { kind = a["kind"]?.stringValue.flatMap(Building.Kind.init) ?? Building.kind(brief) }
            building = true; drafting = true; called = brief
        }
        doors.stage(.writing(file: "index.html", lines: 0))
        // the chat's instructions hold them already, or this is them
        return way == .tools && !was ? instructions() : "Go ahead."
    }

    private static func isBuilder(_ p: ContentPart) -> Bool {
        switch p {
        case .toolCall(let c): return c.name == toolName
        case .toolResult(let r): return r.name == toolName
        default: return false
        }
    }

    private func prepare(_ r: inout ChatRequest) {
        let (extra, on, brief) = locked { (aside, building, called) }
        if on, r.maxTokens == nil, let output { r.maxTokens = output }
        if way == .reply, on, let brief {
            // it reads the job as the user's, not as a call of its own
            if !system.isEmpty { r.system = system + "\n\n" + instructions() }
            if context != nil { r.tools = [] } else { r.tools.removeAll { $0.name == Self.toolName } }
            if !brief.isEmpty, let i = r.messages.lastIndex(where: { $0.role == .user }) { r.messages[i].parts.append(.text("\n\n(What to build: \(brief))")) }
        }
        if way == .reply, on {
            let asked = r.messages.lastIndex { $0.role == .user } ?? 0
            r.messages = r.messages.enumerated().compactMap { i, m in
                guard m.parts.contains(where: Self.isBuilder) else { return m }
                var m = m
                m.parts.removeAll(where: Self.isBuilder)
                // what it said before calling the builder goes with the call: a request that ends
                // with the model's own words has nothing to answer
                if i > asked, m.role == .assistant, m.toolCalls.isEmpty { return nil }
                return m.parts.isEmpty || m.saysNothing && m.role == .assistant ? nil : m
            }
        } else if way == .tools, r.system?.contains("Website builder. You're building in \(name)/") == true {
            // the instructions an earlier answer got from the builder are the chat's own by now
            for i in r.messages.indices where r.messages[i].role == .tool {
                r.messages[i].parts = r.messages[i].parts.map {
                    guard case .toolResult(var t) = $0, t.name == Self.toolName, !t.isError else { return $0 }
                    t.content = "Go ahead."
                    return .toolResult(t)
                }
            }
        }
        r.messages = r.messages.map { m in
            // the model knows it made the site; the code it wrote then is the site as it is now
            guard m.role == .assistant, m.parts.contains(where: { if case .artifact = $0 { return true }; return false }), m.toolCalls.isEmpty else { return m }
            var m = m
            m.parts = m.parts.compactMap { if case .artifact(_, let t) = $0 { return .text("(The site “\(t)” is open for the user.)\n") }; return $0 }
            return m
        }
        if way == .reply, let part, let i = r.messages.lastIndex(where: { $0.role == .user && !$0.text.hasPrefix("(From the app") }) { r.messages[i].parts.append(.text(part.note)) }
        guard way == .reply, on else { return }
        let files = Self.ordered(Self.read(folder))
        if Self.page(files.map(\.name)) != nil, extra.isEmpty, let i = r.messages.lastIndex(where: { $0.role == .user }) {
            r.messages[i].parts.insert(.text(Building.shown(files) + "\n\n"), at: 0)
        }
        r.messages += extra
        if !designer || Self.page(files.map(\.name)) != nil { r.reasoning = .off }
        if let context {
            func used() -> Int { TokenCount.estimate(r.system ?? "") + r.messages.reduce(0) { $0 + TokenCount.estimate($1.text) + 8 } }
            // no room to write: only the site as it is, and what has to change
            if context - used() < 2500, let say = extra.last(where: { $0.role == .user }), locked({ kept.isEmpty }) {
                r.messages = [.user(Building.shown(files) + "\n\n" + say.text)]
            } else if context - used() < 2500, let i = r.messages.lastIndex(where: { $0.role == .user }), extra.isEmpty {
                r.messages = [r.messages[i]]
            }
            r.maxTokens = max(1024, context - used() - 64)
        }
    }

    // MARK: While it writes

    /// What a reply is made of. Nobody asked for a site: a small thing to play with stays in the
    /// reply, where it runs by itself (`SmallPage`), instead of becoming one.
    private func pieces(_ text: String, changing on: Bool) -> [PageWriting.Piece] {
        let all = PageWriting.pieces(text, changing: on)
        guard !on, !designer, all.contains(where: \.isCode), all.allSatisfy({ p in
            switch p {
            case .words: true
            case .file(nil, let language, let code, let closed): language.hasPrefix("htm") && code.utf8.count < 8000 && (closed ? SmallPage(code) != nil : !SmallPage.needsOutside(code))
            default: false
            }
        }) else { return all }
        return [.words(text)]
    }

    private func isMine(_ path: String) -> Bool { ("/" + PageWriting.plain(path)).contains("/" + name + "/") }

    /// Gives the app the page as far as it is: each time a file (or a change to one) is
    /// finished, and every 60 lines of the page itself once there's something to see.
    private func sketch(done: Int, open: String?, _ files: () -> [String: String]) {
        let lines = open.flatMap { $0.range(of: "<body", options: .caseInsensitive) == nil ? nil : $0.components(separatedBy: "\n").count } ?? 0
        let now = done * 1000 + min(999, lines / 60)
        guard now > 0, locked({ defer { sketched = max(sketched, now) }; return now > sketched }) else { return }
        let f = files()
        if Self.page(f.keys) != nil { doors.draft(f) }
    }

    /// A file tool's call on its way.
    private func draft(_ tool: String, _ json: String) {
        if tool == Self.toolName, way == .tools, !locked({ drafting }) {
            locked { drafting = true }
            doors.stage(.writing(file: "index.html", lines: 0))
            return
        }
        guard way == .tools, tool == "write_file", let j = PartialJSON.value(json), let path = j["path"]?.stringValue, isMine(path) else { return }
        let code = j["content"]?.stringValue ?? ""
        if path.hasSuffix(".html"), let t = PageWriting.title(code) { locked { title = t } }
        locked { building = true; drafting = true }
        doors.stage(.writing(file: String(path.split(separator: "/").last ?? ""), lines: code.isEmpty ? 0 : code.components(separatedBy: "\n").count))
        let plain = "/" + PageWriting.plain(path)
        guard let r = plain.range(of: "/" + name + "/"), !code.isEmpty else { return }
        let file = String(plain[r.upperBound...])
        let (before, soFar) = locked { () -> (Int, [String: String]) in
            written[file] = code
            return (written.count - 1, written)
        }
        sketch(done: before, open: file.hasSuffix(".html") ? code : nil) { Self.read(folder).merging(soFar) { $1 } }
    }

    /// What the chat shows of a reply that's being written: its words, and the site in
    /// place of the code.
    private func live(_ m: Message) -> [ContentPart] {
        let (before, said, on) = locked { (kept, words, building) }
        if way == .tools {
            // one card in the answer, from the first file on
            return locked({ if drafting, card == nil { card = m.id }; return card == m.id }) ? m.parts + shown([]) : m.parts
        }
        let text = m.text
        locked { draft = text }
        let rest = m.parts.filter { if case .text = $0 { return false }; return true }
        let pieces = pieces(before.isEmpty ? text : PageWriting.joined(before, text), changing: on)
        guard pieces.contains(where: \.isCode) || !before.isEmpty || !said.isEmpty || locked({ rounds > 0 || called != nil }) else { return m.parts }
        switch pieces.last {
        case .file(let n, let language, let code, false)?:
            if let t = PageWriting.title(code) { locked { title = t } }
            doors.stage(.writing(file: n ?? (language == "css" ? "style.css" : language.hasPrefix("j") ? "app.js" : "index.html"), lines: code.isEmpty ? 0 : code.components(separatedBy: "\n").count))
        default: break
        }
        var there = pieces
        if case .file(let n, let language, _, false)? = pieces.last, n?.hasSuffix(".html") != true, language != "html" { there.removeLast() }   // half a stylesheet isn't worth a look
        let open: String? = if case .file(_, _, let code, false)? = there.last { code } else { nil }
        sketch(done: there.filter(\.isFinished).count, open: open) { PageWriting.applying(there, to: Self.read(folder)).files }
        return rest + shown(said + Self.words(pieces))
    }

    /// The words around the code, without the ones that only lead up to it ("Here's the page:").
    private static func words(_ pieces: [PageWriting.Piece]) -> [String] {
        var out: [String] = []
        for (i, p) in pieces.enumerated() {
            guard case .words(let t) = p else { continue }
            var lines = t.components(separatedBy: "\n")
            if i + 1 < pieces.count, pieces[i + 1].isCode {
                while let l = lines.last?.trimmingCharacters(in: .whitespaces), l.isEmpty || l.hasSuffix(":") || l.hasSuffix(":**") || l.hasPrefix("#") || l.hasPrefix("<<<") || l.hasPrefix("**") { lines.removeLast() }
            }
            let s = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { out.append(s) }
        }
        return out
    }

    private func shown(_ words: [String]) -> [ContentPart] {
        let name = locked { title.isEmpty ? Self.plainName(self.name) : title }
        return [.artifact(id: id, title: name)] + (words.isEmpty ? [] : [.text(words.joined(separator: "\n\n"))])
    }

    /// "Sites/snake-game" → "Snake game"
    private static func plainName(_ s: String) -> String {
        let w = (s.split(separator: "/").last ?? "").replacingOccurrences(of: "-", with: " ")
        return w.prefix(1).uppercased() + w.dropFirst()
    }

    // MARK: A reply has ended

    private func reply(_ m: Message, _ stop: StopReason) async -> Workshop.Outcome {
        guard way == .reply else { return .asItIs }
        let (before, on) = locked { (kept, building) }
        let text = before.isEmpty ? m.text : PageWriting.joined(before, m.text)
        if stop == .maxTokens, PageWriting.isCut(text), locked({ went += 1; return went <= goes }) {
            locked {
                building = true
                kept = text
                aside = aside.filter { $0.role == .user && $0.id == aside.first?.id && rounds > 0 }
                aside += [Message(role: .assistant, parts: [.text(text)]), .user(PageWriting.goOn(text))]
            }
            return .again(shown(locked { words }))
        }
        let pieces = pieces(text, changing: on)
        guard pieces.contains(where: \.isCode) else {
            // a plan or a question where the first files should be: told once to go ahead
            if on, Self.page(Self.names(folder)) == nil, !m.saysNothing, locked({ rounds == 0 && !pushed }) {
                locked { pushed = true; aside = [Message(role: .assistant, parts: [.text(text)]), .user(Building.now)] }
                return .again(shown([]))
            }
            // nothing to do with the site, or an answer to being sent back that changes nothing
            return locked({ rounds > 0 }) ? await finish(adding: []) : .asItIs
        }
        locked { building = true; kept = "" }
        let old = Self.read(folder)
        let done = PageWriting.applying(pieces, to: old)
        write(done.files, over: old)
        let report = await open()
        let said = Self.words(pieces)
        locked { if rounds == 0 { words = said } }

        let same = locked { report?.problems == last && rounds > 0 && done.missed.isEmpty }
        let broken = (report.map { !$0.isFine } ?? false) || !done.missed.isEmpty
        guard broken, !same, locked({ rounds += 1; return rounds <= mends }) else { return await finish(adding: []) }
        locked { last = report?.problems ?? [] }
        doors.stage(.fixing((report?.problems.count ?? 0) + done.missed.count))

        let now = Self.read(folder)
        var more = ""
        for s in done.missed.prefix(3) {
            more += "These lines to replace aren't in the site:\n\(s.prefix(400))\n"
            if let f = now.values.lazy.compactMap({ PageWriting.closest(to: s, in: $0) }).first { more += "The nearest there is:\n\(f)\n" }
        }
        let tell: String
        if let report, !report.isFine { tell = report.forReply(now, more: more) }
        else { tell = more + "Write those changes again, with the lines to replace copied exactly from the site." }
        locked { aside += [Message(role: .assistant, parts: [.text(text)]), .user(tell)] }
        return .again(shown(locked { words }))
    }

    /// The answer is done, whatever its last round found.
    public func ended() { doors.stage(.done(problems: locked { last.count })) }

    /// The answer was stopped. A site that was still being written for the first time is kept
    /// as far as it got.
    public func stopped() {
        let (text, on, t) = locked { (kept.isEmpty ? draft : PageWriting.joined(kept, draft), building, title) }
        defer { doors.stage(.done(problems: 0)) }
        let old = Self.read(folder)
        guard way == .reply, Self.page(old.keys) == nil else { return }
        let new = PageWriting.applying(pieces(text, changing: on), to: old).files
        guard Self.page(new.keys) != nil else { return }
        write(new, over: old)
        doors.made(t.isEmpty ? Self.plainName(name) : t, [])
    }

    private func finish(adding: [String]) async -> Workshop.Outcome {
        let (w, p, t) = locked { (words + adding, last, title) }
        doors.stage(.done(problems: p.count))
        doors.made(t.isEmpty ? Self.plainName(name) : t, p)
        return .made(shown(w))
    }

    /// Gets the photos the site links, opens it and tries it.
    private func open() async -> PageReport? {
        var files = Self.read(folder)
        guard Self.page(files.keys) != nil else { return nil }
        if way == .reply {
            let mended = PageWriting.mended(files)
            write(mended, over: files)
            files = mended
        }
        let have = Set(Self.names(folder))
        let w = SitePictures.wanted(files, having: have)
        write(w.files, over: files)
        files = w.files
        if !w.pictures.isEmpty, doors.online() {
            doors.stage(.pictures(w.pictures.count))
            let got = await doors.pictures(w.pictures)
            for (f, d) in got.pictures { put(d, f) }
            if !got.credits.isEmpty {
                let u = folder.appendingPathComponent("images/credits.txt")
                let old = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
                put(Data((old + got.credits.joined(separator: "\n") + "\n").utf8), "images/credits.txt")
            }
        }
        if let t = files["index.html"].flatMap(PageWriting.title) { locked { title = t } }
        doors.stage(.trying)
        guard let seen = await doors.open(folder) else { return nil }
        // photos that weren't found are a gap in the page, not a mistake in its code
        let gone = Set(w.pictures.map(\.file)).subtracting(Self.names(folder))
        var r = PageReport(seen.found, files: files, there: have.union(Self.names(folder)).union(gone), online: doors.online())
        r.picture = seen.picture
        r.noPhoto = gone.sorted()
        locked { last = r.problems }
        return r
    }

    // MARK: File tools

    private static let writers: Set<String> = ["write_file", "edit_file", "delete_file", "run_python"]

    /// After a round of tools: when they changed the site, it's opened, and the model hears how it is.
    private func tools(_ calls: [ToolCall], _ results: [ToolResult]) async -> Workshop.AfterTools {
        guard way == .tools, calls.contains(where: { c in
            Self.writers.contains(c.name) && (c.arguments["path"]?.stringValue.map { isMine($0) } ?? (c.name == "run_python"))
        }), Self.page(Self.names(folder)) != nil else { return .init() }
        if calls.last.map({ $0.name == "write_file" && $0.arguments["unfinished"]?.boolValue == true }) == true { return .init() }
        locked { building = true; rounds += 1 }
        guard let r = await open() else { return .init() }
        let files = Self.read(folder)
        doors.stage(r.isFine ? .done(problems: 0) : .fixing(r.problems.count))
        doors.made(locked { title.isEmpty ? Self.plainName(name) : title }, r.problems)
        var tell = r.forTools(files)
        if !r.noPhoto.isEmpty { tell += "\nNo photo was found for \(r.noPhoto.joined(separator: ", ")): give the file a plainer name, or do without." }
        var also: Aside?
        if r.isFine, seesPictures, let p = r.picture, locked({ defer { showedPicture = true }; return !showedPicture }) {
            also = Aside(.look, "(From the app, not the user: this is how the page looks on a phone. If something looks off, fix it; if it looks good, finish.)", picture: p)
        }
        return .init(tell: tell, parts: locked({ defer { card = card ?? id }; return card == nil }) ? shown([]) : [], also: also)
    }
}
