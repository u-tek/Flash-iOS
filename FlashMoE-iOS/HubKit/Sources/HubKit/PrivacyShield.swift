/*
 * PrivacyShield.swift — keep personal details on the phone when chatting with a cloud model.
 *
 * Before a request leaves the phone, names, email addresses, phone numbers, street
 * addresses, card and account numbers (and, if the user wants, places and organisations)
 * are swapped for placeholders such as [NAME_1]. The cloud model works with the
 * placeholders; as its reply streams back, the phone swaps the real values in again,
 * including inside tool calls, so tools still act on the real details.
 *
 * Detection runs on the phone with Apple's NaturalLanguage name tagger, NSDataDetector
 * and a few checked patterns (Luhn for cards, mod-97 for IBANs). No model, no network.
 *
 * Each request gets a fresh vault. The whole conversation is shielded in the same order
 * every time, so a request always sees one consistent set of placeholders.
 */

import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

public enum ShieldKind: String, Codable, CaseIterable, Sendable {
    case name = "NAME", email = "EMAIL", phone = "PHONE", address = "ADDRESS"
    case card = "CARD", iban = "IBAN", idNumber = "ID", ip = "IP"
    case place = "PLACE", org = "ORG"

    /// What the user sees in settings.
    public var label: String {
        switch self {
        case .name: return "Names of people"
        case .email: return "Email addresses"
        case .phone: return "Phone numbers"
        case .address: return "Street addresses"
        case .card: return "Card numbers"
        case .iban: return "Bank account numbers (IBAN)"
        case .idNumber: return "ID numbers (like US SSNs)"
        case .ip: return "IP addresses"
        case .place: return "Places (cities, countries)"
        case .org: return "Organisations and companies"
        }
    }

    /// Places and organisations are off by default: hiding "Paris" breaks too many questions.
    public static let defaults: Set<ShieldKind> = [.name, .email, .phone, .address, .card, .iban, .idNumber, .ip]
}

public struct ShieldEntity: Hashable, Sendable, Codable {
    public let placeholder: String
    public let value: String
    public let kind: ShieldKind
}

public struct ShieldSpan: Sendable {
    public var range: Range<String.Index>
    public var kind: ShieldKind
    public init(range: Range<String.Index>, kind: ShieldKind) { self.range = range; self.kind = kind }
}

/// One request's two-way mapping between personal details and placeholders.
public final class ShieldVault: @unchecked Sendable {
    public private(set) var entities: [ShieldEntity] = []
    private var byValue: [String: Int] = [:]          // value -> index in entities
    private var byPlaceholder: [String: Int] = [:]    // "NAME_1" -> index
    private var counters: [ShieldKind: Int] = [:]
    private let detect: @Sendable (String) -> [ShieldSpan]
    private let lock = NSLock()

    public init(detector: @escaping @Sendable (String) -> [ShieldSpan]) { self.detect = detector }

    public var isEmpty: Bool { lock.lock(); defer { lock.unlock() }; return entities.isEmpty }

    /// Replace personal details with placeholders. `find` looks for new details (the user's
    /// own words); without it only details already in the vault are replaced (model replies,
    /// web pages and other tool output, so public names there stay readable).
    public func shield(_ text: String, find: Bool) -> String {
        guard !text.isEmpty else { return text }
        lock.lock(); defer { lock.unlock() }
        if find {
            for span in detect(text) {
                let value = String(text[span.range]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard value.count >= 2, byValue[value] == nil else { continue }
                // a placeholder the model wrote earlier is not a new detail
                if Self.isPlaceholderLike(value) { continue }
                let n = (counters[span.kind] ?? 0) + 1
                counters[span.kind] = n
                let token = "\(span.kind.rawValue)_\(n)"
                entities.append(ShieldEntity(placeholder: "[\(token)]", value: value, kind: span.kind))
                byValue[value] = entities.count - 1
                byPlaceholder[token] = entities.count - 1
            }
        }
        guard !entities.isEmpty else { return text }
        var out = text
        // longest first, so "Sam Smith" goes before "Sam"
        for e in entities.sorted(by: { $0.value.count > $1.value.count }) where out.contains(e.value) {
            out = Self.replaceWhole(e.value, with: e.placeholder, in: out)
        }
        return out
    }

    /// Put the real values back. Also accepts a placeholder written without its brackets.
    public func restore(_ text: String) -> String {
        lock.lock(); defer { lock.unlock() }
        guard !entities.isEmpty, text.contains("_") else { return text }
        let ns = text as NSString
        var out = ""
        var last = 0
        for m in Self.placeholderRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let token = ns.substring(with: m.range(at: 1))
            guard let i = byPlaceholder[token] else { continue }
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += entities[i].value
            last = m.range.location + m.range.length
        }
        if last == 0 { return text }
        out += ns.substring(from: last)
        return out
    }

    /// Restore every string inside a JSON document (tool-call arguments), keeping it valid JSON.
    public func restoreJSON(_ json: String) -> String {
        guard !isEmpty else { return json }
        guard let v = JSONValue.parse(json) else { return restore(json) }
        let out = Self.map(v) { restore($0) }
        return out == v ? json : out.jsonString
    }

    /// Shield every string inside a JSON document.
    public func shieldJSON(_ json: String) -> String {
        guard !isEmpty else { return json }      // keep the exact bytes (prompt caching)
        guard let v = JSONValue.parse(json) else { return shield(json, find: false) }
        let out = Self.map(v) { shield($0, find: false) }
        return out == v ? json : out.jsonString   // the first name in a chat changes nothing in the calls without it
    }

    private static func map(_ v: JSONValue, _ f: (String) -> String) -> JSONValue {
        switch v {
        case .string(let s): return .string(f(s))
        case .array(let a): return .array(a.map { map($0, f) })
        case .object(let o): return .object(o.mapValues { map($0, f) })
        default: return v
        }
    }

    static let kindsPattern = ShieldKind.allCases.map(\.rawValue).joined(separator: "|")
    // [NAME_1], NAME_1 (word boundaries so NAME_12 isn't read as NAME_1)
    static let placeholderRegex = try! NSRegularExpression(pattern: "\\[?\\b((?:\(kindsPattern))_\\d+)\\b\\]?")

    static func isPlaceholderLike(_ s: String) -> Bool {
        let ns = s as NSString
        return placeholderRegex.firstMatch(in: s, range: NSRange(location: 0, length: ns.length))?.range.length == ns.length
    }

    /// Replace whole-word occurrences (so "Sam" doesn't hit "Samsung").
    static func replaceWhole(_ value: String, with replacement: String, in text: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: value)
        let startsWord = value.first.map { $0.isLetter || $0.isNumber } ?? false
        let endsWord = value.last.map { $0.isLetter || $0.isNumber } ?? false
        let pattern = (startsWord ? "(?<![\\p{L}\\p{N}])" : "") + escaped + (endsWord ? "(?![\\p{L}\\p{N}])" : "")
        guard let re = try? NSRegularExpression(pattern: pattern) else { return text.replacingOccurrences(of: value, with: replacement) }
        return re.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length),
                                           withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
    }
}

/// Restores placeholders in a streamed reply without breaking one that arrives split
/// across chunks ("[NA" + "ME_1]").
public struct ShieldStreamRestorer {
    private let vault: ShieldVault
    private var pending = ""
    public init(vault: ShieldVault) { self.vault = vault }

    public mutating func feed(_ chunk: String) -> String {
        pending += chunk
        let cut = Self.safeCut(pending)
        let ready = String(pending[..<cut])
        pending = String(pending[cut...])
        return vault.restore(ready)
    }

    public mutating func flush() -> String {
        defer { pending = "" }
        return vault.restore(pending)
    }

    /// Hold back a tail that could still grow into a placeholder.
    static func safeCut(_ s: String) -> String.Index {
        var i = s.endIndex
        var n = 0
        // trailing run of placeholder characters: letters A-Z, digits, '_' (at most ~16)
        while i > s.startIndex, n < 16 {
            let p = s.index(before: i)
            let c = s[p]
            if c == "_" || c.isNumber || (c.isUppercase && c.isASCII) { i = p; n += 1 } else { break }
        }
        if n == 16 { return s.endIndex }      // too long to be a placeholder
        if i > s.startIndex, s[s.index(before: i)] == "[" { i = s.index(before: i) }
        return i
    }
}

// MARK: - Detection

public enum ShieldDetector {
    /// Finds personal details of the given kinds. Overlapping finds keep the more specific one.
    public static func spans(in text: String, kinds: Set<ShieldKind>) -> [ShieldSpan] {
        var found: [ShieldSpan] = []
        func add(_ r: Range<String.Index>, _ k: ShieldKind) {
            guard kinds.contains(k) else { return }
            if found.contains(where: { $0.range.overlaps(r) }) { return }
            found.append(ShieldSpan(range: r, kind: k))
        }
        // most specific first
        for (re, kind, check) in patterns {
            for r in matches(re, in: text) where check(String(text[r])) { add(r, kind) }
        }
        #if canImport(Darwin)
        if kinds.contains(.address) || kinds.contains(.phone) {
            var types: NSTextCheckingResult.CheckingType = []
            if kinds.contains(.address) { types.insert(.address) }
            if kinds.contains(.phone) { types.insert(.phoneNumber) }
            if let dd = try? NSDataDetector(types: types.rawValue) {
                for m in dd.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    guard let r = Range(m.range, in: text) else { continue }
                    if m.resultType == .address { add(r, .address) }
                    else if m.resultType == .phoneNumber, text[r].filter(\.isNumber).count >= 7 { add(r, .phone) }
                }
            }
        }
        #endif
        #if canImport(NaturalLanguage)
        if kinds.contains(.name) || kinds.contains(.place) || kinds.contains(.org) {
            let tagger = NLTagger(tagSchemes: [.nameType])
            tagger.string = text
            tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                                 options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, r in
                switch tag {
                case .personalName?: add(r, .name)
                case .placeName?: add(r, .place)
                case .organizationName?: add(r, .org)
                default: break
                }
                return true
            }
        }
        #endif
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private static func matches(_ re: NSRegularExpression, in text: String) -> [Range<String.Index>] {
        re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
    }

    private static let patterns: [(NSRegularExpression, ShieldKind, (String) -> Bool)] = [
        (try! NSRegularExpression(pattern: "[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}", options: .caseInsensitive), .email, { _ in true }),
        (try! NSRegularExpression(pattern: "\\b[A-Z]{2}\\d{2}(?: ?[A-Z0-9]){11,30}\\b"), .iban, ibanValid),
        (try! NSRegularExpression(pattern: "\\b(?:\\d[ -]?){12,18}\\d\\b"), .card, luhnValid),
        (try! NSRegularExpression(pattern: "\\b\\d{3}-\\d{2}-\\d{4}\\b"), .idNumber, { _ in true }),
        (try! NSRegularExpression(pattern: "\\b(?:(?:25[0-5]|2[0-4]\\d|1?\\d?\\d)\\.){3}(?:25[0-5]|2[0-4]\\d|1?\\d?\\d)\\b"), .ip,
         { s in !["127.0.0.1", "0.0.0.0"].contains(s) }),
    ]

    static func luhnValid(_ s: String) -> Bool {
        let digits = s.compactMap(\.wholeNumberValue)
        guard (13...19).contains(digits.count) else { return false }
        var sum = 0
        for (i, d) in digits.reversed().enumerated() {
            if i % 2 == 1 { let x = d * 2; sum += x > 9 ? x - 9 : x } else { sum += d }
        }
        return sum % 10 == 0
    }

    static func ibanValid(_ s: String) -> Bool {
        let compact = s.replacingOccurrences(of: " ", with: "").uppercased()
        guard (15...34).contains(compact.count) else { return false }
        let rearranged = compact.dropFirst(4) + compact.prefix(4)
        var rem = 0
        for c in rearranged {
            let v: Int
            if let d = c.wholeNumberValue { v = d }
            else if let a = c.asciiValue, (65...90).contains(a) { v = Int(a) - 55 }
            else { return false }
            for digit in String(v) { rem = (rem * 10 + digit.wholeNumberValue!) % 97 }
        }
        return rem == 1
    }
}

// MARK: - Provider wrapper

/// Wraps a cloud provider: shields each request, restores the streamed reply.
public struct ShieldedChatProvider: ChatProvider {
    /// Builds the real provider with a loader that returns shielded text attachments.
    public let make: @Sendable (@escaping AttachmentLoader) -> ChatProvider
    public let loader: AttachmentLoader
    public let kinds: Set<ShieldKind>
    /// Told what was hidden in each request (for the UI).
    public let report: @Sendable ([ShieldEntity]) -> Void

    public init(kinds: Set<ShieldKind>, loader: @escaping AttachmentLoader,
                report: @escaping @Sendable ([ShieldEntity]) -> Void = { _ in },
                make: @escaping @Sendable (@escaping AttachmentLoader) -> ChatProvider) {
        self.kinds = kinds; self.loader = loader; self.report = report; self.make = make
    }

    public static let note = """
    Privacy note: on the user's device, personal details in this conversation (names, contact details, \
    numbers) are replaced with placeholders such as [NAME_1] or [EMAIL_1]. Use the placeholders exactly \
    as written whenever you refer to those details, including inside tool calls; the device puts the real \
    values back before the user sees your reply or a tool runs. Don't ask the user what they stand for.
    """

    /// The request as it leaves the phone, plus the vault to restore the reply with.
    public func shield(_ request: ChatRequest) -> (ChatRequest, ShieldVault, [UUID: Data]) {
        let kinds = self.kinds
        let vault = ShieldVault { ShieldDetector.spans(in: $0, kinds: kinds) }
        var req = request
        if let s = req.system { req.system = vault.shield(s, find: true) }
        var files: [UUID: Data] = [:]
        req.messages = request.messages.map { msg in
            var m = msg
            let mine = msg.role == .user || msg.role == .system
            m.parts = msg.parts.map { part in
                switch part {
                case .text(let t): return .text(vault.shield(t, find: mine))
                case .toolCall(var c): c.argumentsJSON = vault.shieldJSON(c.argumentsJSON); return .toolCall(c)
                case .toolResult(var r): r.content = vault.shield(r.content, find: false); return .toolResult(r)
                case .attachment(let a) where mine && (a.kind == .text || a.kind == .other):
                    if let d = loader(a), let t = String(data: d, encoding: .utf8) {
                        files[a.id] = Data(vault.shield(t, find: true).utf8)
                    }
                    return part
                default: return part   // images, PDFs, signed reasoning: sent as they are
                }
            }
            return m
        }
        // from the first message on: put in when the first name comes up, it would make everything before it new
        req.system = (req.system.map { $0 + "\n\n" } ?? "") + Self.note
        return (req, vault, files)
    }

    public func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
        let (req, vault, files) = shield(request)
        report(vault.entities)
        let base = loader
        let inner = make { a in files[a.id] ?? base(a) }
        return AsyncThrowingStream { continuation in
            let task = Task {
                var restorer = ShieldStreamRestorer(vault: vault)
                do {
                    for try await ev in inner.stream(req) {
                        switch ev {
                        case .text(let t):
                            let out = restorer.feed(t)
                            if !out.isEmpty { continuation.yield(.text(out)) }
                        case .reasoning, .reasoningSignature:
                            // what was held back of the words stands before the thought
                            let rest = restorer.flush()
                            if !rest.isEmpty { continuation.yield(.text(rest)) }
                            continuation.yield(ev)
                        case .startOver:
                            _ = restorer.flush()
                            continuation.yield(ev)
                        case .toolCall(var c):
                            let rest = restorer.flush()
                            if !rest.isEmpty { continuation.yield(.text(rest)) }
                            c.argumentsJSON = vault.restoreJSON(c.argumentsJSON)
                            continuation.yield(.toolCall(c))
                        case .done:
                            let rest = restorer.flush()
                            if !rest.isEmpty { continuation.yield(.text(rest)) }
                            continuation.yield(ev)
                        default:
                            continuation.yield(ev)
                        }
                    }
                    let rest = restorer.flush()
                    if !rest.isEmpty { continuation.yield(.text(rest)) }
                    continuation.finish()
                } catch {
                    let rest = restorer.flush()
                    if !rest.isEmpty { continuation.yield(.text(rest)) }
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
