/*
 * SentLog.swift — the outbox: what left the phone, when, where to and from which chat.
 *
 * Two files for each stretch of time: a list with a short line for every request, and the words
 * themselves, added to and never rewritten. A chat sends all it said again with every message;
 * words that are in the file already are pointed at, not written twice. A month or 40 MB are
 * kept, whichever is less. It's all done on a queue of its own, after the request has gone its
 * way, and whatever goes wrong here is let go: the log may miss a line, a message may not.
 *
 * Nothing but the page that shows it reads this. No model and no tool is given it. What's behind
 * the journal's lock is in files of its own, which can't be read while the phone is locked.
 * (The computer's outbox in PCMail.swift is something else: replies that wait for the phone.)
 */

import Foundation

/// What kind of thing it was.
public enum SentKind: String, Codable, Sendable, CaseIterable {
    case model, picture, voice, search, page, map, weather, code, computer, server, shortcut, message, other
    public init(from decoder: Decoder) throws { self = SentKind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other }

    public var title: String {
        switch self {
        case .model: return "Model"
        case .picture: return "Picture"
        case .voice: return "Voice"
        case .search: return "Search"
        case .page: return "Web page"
        case .map: return "Map"
        case .weather: return "Weather"
        case .code: return "GitHub"
        case .computer: return "Computer"
        case .server: return "Connected tool"
        case .shortcut: return "Shortcut"
        case .message: return "Message"
        case .other: return "Other"
        }
    }
}

/// How far it goes.
public enum SentPlace: String, Codable, Sendable, CaseIterable {
    /// Nowhere: something that runs on the phone.
    case phone
    /// A service on the internet.
    case cloud
    /// The user's own PC, the one that's paired.
    case pc
    /// Another machine on the user's own network.
    case near
    public init(from decoder: Decoder) throws { self = SentPlace(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .cloud }

    /// A machine on the user's own network or tailnet.
    public static func isNear(_ rawHost: String) -> Bool {
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.isEmpty || host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".ts.net") || host == "::1" { return true }
        let o = host.split(separator: ".").compactMap { Int($0) }
        guard o.count == 4 else { return host.contains(":") && (host.hasPrefix("fd") || host.hasPrefix("fe80")) }   // IPv6 ULA / link-local
        switch (o[0], o[1]) {
        case (10, _), (127, _), (192, 168), (169, 254): return true
        case (172, 16...31): return true
        case (100, 64...127): return true    // Tailscale / carrier-grade NAT
        default: return false
        }
    }

    /// The phone itself: a page or an engine it runs.
    public static func isPhone(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return h == "localhost" || h == "::1" || h.hasPrefix("127.")
    }
}

/// The chat or the page something is sent from. Set around the work, and everything it starts has it.
public struct SentFrom: Equatable, Sendable {
    public var chat: UUID?
    public var page: String
    /// It's from behind the journal's lock.
    public var isShut: Bool
    /// What's struck out of what's noted, like a key: Health's figures may go to the user's own PC, but aren't kept anywhere.
    public var hides: [String]
    public init(chat: UUID? = nil, page: String = "", isShut: Bool = false, hides: [String] = []) { self.chat = chat; self.page = page; self.isShut = isShut; self.hides = hides }

    @TaskLocal public static var now: SentFrom?
}

/// A model that's asked something for a chat or a page: what goes out for it is known to come from there.
public struct AskedFrom: ChatProvider {
    let from: SentFrom
    let provider: ChatProvider
    public init(_ from: SentFrom, _ provider: ChatProvider) { self.from = from; self.provider = provider }
    public func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> { SentFrom.$now.withValue(from) { provider.stream(request) } }
}

/// One request that left.
public struct SentEntry: Codable, Identifiable, Equatable, Hashable, Sendable {
    /// A piece of it, by where its words are.
    public struct Piece: Codable, Equatable, Hashable, Sendable {
        public var kind: SentPart.Kind
        public var at: Int
        public var size: Int
    }
    public var id: UUID
    public var date: Date
    /// The name people know it by.
    public var name: String
    public var host: String
    public var place: SentPlace
    public var kind: SentKind
    public var chat: UUID?
    /// The chat's or the page's name at the time.
    public var from: String
    /// The last thing asked, in a line.
    public var line: String
    public var pieces: [Piece]
    /// It's from behind the journal's lock: not to be shown or searched while that's shut.
    public internal(set) var isShut = false
    /// The file its words are in.
    var file = ""

    enum CodingKeys: String, CodingKey { case id, date, name, host, place, kind, chat, from, line, pieces }
}

public final class SentLog: @unchecked Sendable {
    public static let shared = SentLog()

    /// What's kept: whichever runs out first.
    public struct Limits: Sendable {
        public var days = 30
        public var bytes = 40_000_000
        /// A new file after this many bytes of words, so that what's old can go a piece at a time.
        public var file = 4_000_000
        /// The most of one message.
        public var part = 2_000_000
        public init() {}
    }

    private let queue = DispatchQueue(label: "sent", qos: .utility)
    // only on that queue
    private var open: Roll?, shut: Roll?

    // read on every request, from any thread
    private let lock = NSLock()
    private var names: [String: String] = [:]
    private var pc: Set<String> = []
    private var sealed: Set<UUID> = []
    private var screen = ""

    public init() {}

    // MARK: what the app tells it

    /// Where it's kept. Until then nothing is written.
    public func open(_ dir: URL, limits: Limits = Limits()) {
        queue.async {
            var few = limits
            few.bytes /= 4
            self.open = Roll(dir, limits, isShut: false)
            self.shut = Roll(dir.appendingPathComponent("shut", isDirectory: true), few, isShut: true)
            self.rolls.forEach { $0.prune(Date()) }
        }
    }

    /// What people call the service at an address.
    public func call(_ host: String, _ name: String) {
        guard !host.isEmpty, !name.isEmpty else { return }
        lock.withLock { names[host.lowercased()] = name }
    }

    /// The addresses of the user's own PC.
    public func own(_ hosts: [String]) { lock.withLock { pc = Set(hosts.map { $0.lowercased() }) } }

    /// The page on screen: where something comes from when nothing else says so.
    public func show(_ page: String) { lock.withLock { screen = page } }

    /// The chats nothing may leave from.
    public func seal(_ chats: Set<UUID>) { lock.withLock { sealed = chats } }
    public func seal(_ chat: UUID, _ on: Bool) { lock.withLock { if on { sealed.insert(chat) } else { sealed.remove(chat) } } }
    public func isSealed(_ chat: UUID) -> Bool { lock.withLock { sealed.contains(chat) } }

    public func place(of host: String) -> SentPlace {
        let h = host.lowercased()
        if h.isEmpty { return .cloud }   // no address, like another app's message: nobody knows how far that goes
        if SentPlace.isPhone(h) { return .phone }
        if lock.withLock({ pc.contains(h) }) { return .pc }
        return SentPlace.isNear(h) ? .near : .cloud
    }

    public func name(of host: String) -> String {
        let h = host.lowercased()
        return lock.withLock { names[h] } ?? Self.known(h)
    }

    // MARK: writing

    /// Notes something that's about to leave, and stops it when it comes from a sealed chat and
    /// goes anywhere but the user's own PC. `parts` is worked out later, off the caller's thread.
    public func leaves(_ kind: SentKind, to host: String, name: String? = nil, date: Date = Date(), parts: @escaping @Sendable () -> [SentPart]) throws {
        let from = SentFrom.now, place = place(of: host)
        if let c = from?.chat, !Sealing.may(isSealed(c), .send(place)) { throw ProviderError(Sealing.word) }
        guard place != .phone else { return }
        let name = name ?? self.name(of: host), page = from?.page ?? ""
        let shown = page.isEmpty && from?.chat == nil ? lock.withLock { screen } : page
        queue.async {
            let parts = parts().map { SentPart($0.kind, SentWords.clean($0.text, from?.hides ?? [])) }
            (from?.isShut == true ? self.shut : self.open)?
                .write(SentEntry(id: UUID(), date: date, name: name, host: host, place: place, kind: kind, chat: from?.chat, from: shown,
                                 line: SentWords.line(parts), pieces: []), parts)
        }
    }

    // MARK: reading, for its own page

    private var rolls: [Roll] { [open, shut].compactMap { $0 } }

    /// Everything that left, newest first.
    public func entries() async -> [SentEntry] {
        await run { self.rolls.flatMap { $0.list().reversed() }.sorted { $0.date > $1.date } }
    }

    /// One of them word for word.
    public func words(of e: SentEntry) async -> [SentPart] {
        await run { (e.isShut ? self.shut : self.open)?.words(of: e) ?? [] }
    }

    /// The ones that hold all of these words, in what was sent, where it went or where it came from.
    /// `all`: also what's behind the journal's lock.
    public func search(_ text: String, all: Bool = true) async -> [UUID] {
        let wanted = text.split(whereSeparator: \.isWhitespace).map { Roll.plain(String($0)) }
        guard !wanted.isEmpty else { return [] }
        return await run { (all ? self.rolls : [self.open].compactMap { $0 }).flatMap { $0.search(wanted) } }
    }

    /// Empties it.
    public func clear() async { await run { self.rolls.forEach { $0.clear() } } }

    private func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { c in queue.async(qos: .userInitiated) { c.resume(returning: work()) } }
    }

    /// The services the app knows by itself.
    static func known(_ host: String) -> String {
        let table: [(String, String)] = [
            ("api.anthropic.com", "Claude"), ("generativelanguage.googleapis.com", "Gemini"), ("api.openai.com", "OpenAI"), ("chatgpt.com", "ChatGPT"),
            ("openrouter.ai", "OpenRouter"), ("api.x.ai", "Grok"), ("api.deepseek.com", "DeepSeek"), ("api.mistral.ai", "Mistral"), ("api.groq.com", "Groq"),
            ("duckduckgo.com", "DuckDuckGo"), ("search.brave.com", "Brave Search"), ("api.tavily.com", "Tavily"), ("github.com", "GitHub"),
            ("open-meteo.com", "Open-Meteo"), ("huggingface.co", "Hugging Face"), ("openverse.org", "Openverse"), ("wikimedia.org", "Wikimedia Commons"),
            ("wikipedia.org", "Wikipedia"), ("kiwix.org", "Kiwix"),
        ]
        if let t = table.first(where: { host == $0.0 || host.hasSuffix("." + $0.0) }) { return t.1 }
        let short = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return short.isEmpty ? "Internet" : short
    }
}

/// The files of the log, in one folder. Only used on the log's queue.
private final class Roll {
    private let dir: URL, limits: SentLog.Limits, isShut: Bool
    private var file = "", day = 0, words = 0
    /// Where this file has words already: how long they are and a sum over them, to where they start.
    private var known: [Key: Int] = [:]
    private struct Key: Hashable { var sum: UInt64, other: UInt64, size: Int }

    init(_ dir: URL, _ limits: SentLog.Limits, isShut: Bool) { self.dir = dir; self.limits = limits; self.isShut = isShut }

    func write(_ entry: SentEntry, _ parts: [SentPart]) {
        let today = Self.day(entry.date)
        if today != day || words > limits.file {
            prune(entry.date)   // also in the middle of a busy day
            day = today
            words = 0
            known = [:]
            file = next(today)
        }
        var e = entry, fresh = Data()
        for p in parts {
            let d = cut(p.text)
            let key = Self.key(d)
            if let at = known[key] { e.pieces.append(.init(kind: p.kind, at: at, size: d.count)); continue }
            known[key] = words + fresh.count
            e.pieces.append(.init(kind: p.kind, at: words + fresh.count, size: d.count))
            fresh.append(d)
        }
        // the words first: a line without its words would be worse than none
        guard fresh.isEmpty || add(fresh, to: dir.appendingPathComponent(file + ".words")) else { known = [:]; day = 0; return }
        words += fresh.count
        guard var line = try? Self.encoder.encode(e) else { return }
        line.append(0x0A)
        _ = add(line, to: dir.appendingPathComponent(file + ".list"))
    }

    private func cut(_ s: String) -> Data {
        let d = Data(s.utf8)
        guard d.count > limits.part else { return d }
        return Data((String(decoding: d.prefix(limits.part), as: UTF8.self) + "\n[+ \(SentWords.size(d.count - limits.part))]").utf8)
    }

    private func add(_ d: Data, to url: URL) -> Bool {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            var how: [FileAttributeKey: Any] = [:]
            #if os(iOS)
            // replies go on behind the Lock Screen; the journal's files are as closed as the journal is
            how[.protectionKey] = isShut ? FileProtectionType.complete : FileProtectionType.completeUntilFirstUserAuthentication
            #endif
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard fm.createFile(atPath: url.path, contents: nil, attributes: how) else { return false }
        }
        guard let h = try? FileHandle(forWritingTo: url) else { return false }
        defer { try? h.close() }
        do { _ = try h.seekToEnd(); try h.write(contentsOf: d); return true } catch { return false }
    }

    /// The next free file of a day: `20815.3`.
    private func next(_ day: Int) -> String {
        let last = files().filter { Int($0.split(separator: ".")[0]) == day }.compactMap { Int($0.split(separator: ".").last ?? "") }.max() ?? 0
        return "\(day).\(last + 1)"
    }

    /// Every file there is, oldest first, without its ending.
    private func files() -> [String] {
        guard let all = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        let names = Set(all.compactMap { n -> String? in
            let p = n.split(separator: ".")
            return p.count == 3 && Int(p[0]) != nil && Int(p[1]) != nil ? "\(p[0]).\(p[1])" : nil
        })
        func order(_ n: String) -> (Int, Int) { let p = n.split(separator: ".").map { Int($0) ?? 0 }; return (p[0], p[1]) }
        return names.sorted { order($0) < order($1) }
    }

    private func remove(_ n: String) { for e in [".words", ".list"] { try? FileManager.default.removeItem(at: dir.appendingPathComponent(n + e)) } }

    func prune(_ now: Date) {
        let fm = FileManager.default, oldest = Self.day(now) - limits.days
        func size(_ n: String) -> Int {
            [".words", ".list"].reduce(0) { $0 + (((try? fm.attributesOfItem(atPath: dir.appendingPathComponent(n + $1).path))?[.size] as? NSNumber)?.intValue ?? 0) }
        }
        var left = files(), total = 0
        for n in left where (Int(n.split(separator: ".")[0]) ?? 0) < oldest { remove(n) }
        left.removeAll { (Int($0.split(separator: ".")[0]) ?? 0) < oldest }
        for n in left.reversed() {
            total += size(n)
            if total > limits.bytes { remove(n) }
        }
    }

    func clear() {
        files().forEach(remove)
        day = 0
        known = [:]
    }

    func list() -> [SentEntry] {
        var out: [SentEntry] = []
        for n in files() {
            guard let d = try? Data(contentsOf: dir.appendingPathComponent(n + ".list")) else { continue }
            for line in d.split(separator: 0x0A) {
                guard var e = try? Self.decoder.decode(SentEntry.self, from: line) else { continue }   // a line cut off halfway
                e.file = n
                e.isShut = isShut
                out.append(e)
            }
        }
        return out
    }

    func words(of e: SentEntry) -> [SentPart] {
        guard let h = try? FileHandle(forReadingFrom: dir.appendingPathComponent(e.file + ".words")) else { return [] }
        defer { try? h.close() }
        return e.pieces.compactMap { p in
            guard (try? h.seek(toOffset: UInt64(p.at))) != nil, let d = try? h.read(upToCount: p.size), d.count == p.size else { return nil }
            return SentPart(p.kind, String(decoding: d, as: UTF8.self))
        }
    }

    func search(_ wanted: [String]) -> [UUID] {
        var out: [UUID] = []
        for (file, entries) in Dictionary(grouping: list(), by: \.file) {
            let all = (try? Data(contentsOf: dir.appendingPathComponent(file + ".words"), options: .mappedIfSafe)) ?? Data()
            var has: [SentEntry.Piece: Set<Int>] = [:]   // which of the words each piece holds: many are in more than one request
            for e in entries {
                let about = Self.plain([e.name, e.host, e.from, e.kind.title].joined(separator: " "))
                var found = Set(wanted.indices.filter { about.contains(wanted[$0]) })
                for p in e.pieces where found.count < wanted.count {
                    if has[p] == nil {
                        let end = min(all.count, p.at + p.size)
                        let t = p.at < end ? Self.plain(String(decoding: all[(all.startIndex + p.at)..<(all.startIndex + end)], as: UTF8.self)) : ""
                        has[p] = Set(wanted.indices.filter { t.contains(wanted[$0]) })
                    }
                    found.formUnion(has[p]!)
                }
                if found.count == wanted.count { out.append(e.id) }
            }
        }
        return out
    }

    // MARK: small things

    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; return e }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }()

    static func plain(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    private static func day(_ d: Date) -> Int { Int((d.timeIntervalSince1970 / 86_400).rounded(.down)) }

    /// Two sums over the words, by different rules, and their length: enough to know them again.
    private static func key(_ d: Data) -> Key {
        var a: UInt64 = 0xcbf2_9ce4_8422_2325, b: UInt64 = 5381
        for x in d { a = (a ^ UInt64(x)) &* 0x100_0000_01b3; b = b &* 33 &+ UInt64(x) }
        return Key(sum: a, other: b, size: d.count)
    }
}

/// A day's worth of it.
public struct SentDay: Identifiable, Sendable {
    public var id: Date
    public var entries: [SentEntry]

    /// Newest first in, newest day first out.
    public static func split(_ all: [SentEntry], calendar: Calendar = .current) -> [SentDay] {
        var out: [SentDay] = []
        for e in all {
            let d = calendar.startOfDay(for: e.date)
            if out.last?.id == d { out[out.count - 1].entries.append(e) } else { out.append(SentDay(id: d, entries: [e])) }
        }
        return out
    }
}
