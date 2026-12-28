/*
 * PCMail.swift — what goes between the phone and the app on the user's computer (pc/).
 *
 * A reply is a job there: the phone follows it while it's open, and what's finished while it
 * isn't waits in the computer's outbox.
 */

import Foundation

/// Where the computer is: what its pairing code holds.
public struct PCAddress: Codable, Equatable, Sendable {
    public var at: String
    public var key: String
    public var name: String

    /// `flashmoe://pc?at=100.90.1.2:8799&key=…&name=…`. Only addresses in a Tailscale network count,
    /// so a link from somewhere else can't have chats sent to a stranger.
    public init?(link: String) {
        guard let u = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              u.scheme?.lowercased() == "flashmoe", u.host == "pc" else { return nil }
        func value(_ n: String) -> String { u.queryItems?.first { $0.name == n }?.value?.replacingOccurrences(of: "+", with: " ") ?? "" }
        at = value("at"); key = value("key"); name = String(value("name").prefix(40))
        guard key.count == 64, key.allSatisfy(\.isHexDigit), Self.isTailscale(at) else { return nil }
        if name.isEmpty { name = "PC" }
    }

    public var base: URL { URL(string: "http://\(at)")! }

    static func isTailscale(_ at: String) -> Bool {
        if at.hasPrefix("[fd7a:115c:a1e0:") {
            guard let end = at.firstIndex(of: "]") else { return false }
            return at[at.index(after: at.startIndex)..<end].allSatisfy { $0.isHexDigit || $0 == ":" } && port(at[at.index(after: end)...])
        }
        guard let colon = at.firstIndex(of: ":") else { return false }
        let n = at[..<colon].split(separator: ".", omittingEmptySubsequences: false).map { Int($0) ?? -1 }
        return n.count == 4 && n[0] == 100 && (64...127).contains(n[1]) && (0...255).contains(n[2]) && (0...255).contains(n[3]) && port(at[colon...])
    }

    private static func port(_ t: Substring) -> Bool { t.first == ":" && (1...65_535).contains(Int(t.dropFirst()) ?? 0) }
}

public enum PCMail {
    /// Something made on the computer.
    public struct Item: Codable, Sendable {
        public var seq: Int64
        public var kind: String
        public var job: String
        public var text: String?
        public var picture: Data?
        /// What Claude Code wants from this phone, for "ask".
        public var ask: PCAsk?
    }
    public struct Delivery: Codable, Sendable { public var items: [Item] }

    /// How a photo is drawn there; `{scene}` in the prompt is what the reply says is in it.
    public struct Photo: Encodable, Sendable {
        public var prompt: String, fallback: String, wanted: Bool, face: Data?, width: Int, height: Int, seed: Int
        /// What goes around a scene the model writes: how it was taken, and the clothes, face and light it left out.
        public var frame = "", outfit = "", light = ""
        /// She, her, her, is: a model writes about itself, the picture is about them.
        public var they = "", them = "", their = "", are = ""
        public mutating func about(_ c: Companion) { let p = Pronoun(c.shownLook.kind); they = p.they; them = p.them; their = p.their; are = p.are }
        /// For the phone alone: what it remembers of the photo.
        public var takenAs = "", wears = "", said = ""
        private enum CodingKeys: String, CodingKey { case prompt, fallback, wanted, face, width, height, seed, frame, outfit, light, they, them, their, are }
        public init(prompt: String, fallback: String, wanted: Bool = false, face: Data? = nil, width: Int = 768, height: Int = 960, seed: Int = .random(in: 1...999_999_999)) {
            self.prompt = prompt; self.fallback = fallback; self.wanted = wanted; self.face = face; self.width = width; self.height = height; self.seed = seed
        }
    }

    /// Messages a companion writes first. The phone decides when; the words are written there.
    public struct Ahead: Encodable, Sendable {
        public struct Slot: Encodable, Sendable {
            public var id: String, ask: String, photo: Photo?
            public init(id: String, ask: String, photo: Photo? = nil) { self.id = id; self.ask = ask; self.photo = photo }
        }
        public var companion: String, name: String, system: String, talk: String, said: String
        /// The reply that comes first isn't something to go on from: these show on the Lock Screen.
        public var quiet: Bool
        public var slots: [Slot]
        public init(companion: String, name: String, system: String, talk: String, said: String, quiet: Bool, slots: [Slot]) {
            self.companion = companion; self.name = name; self.system = system; self.talk = talk; self.said = said; self.quiet = quiet; self.slots = slots
        }
        /// The computer takes 20 at most, and nothing to write is nothing to ask.
        public var isWorthwhile: Bool { !slots.isEmpty }
    }

    /// What a job is sent as. Messages and tools are as the usual API has them.
    public static func job(id: String, chat: String, companion: String?, request body: Data, lively: Bool, photo: Photo?, then: Ahead?) throws -> Data {
        guard let asked = try JSONSerialization.jsonObject(with: body) as? [String: Any], let messages = asked["messages"] else { throw ProviderError("That message couldn't be sent.") }
        var out: [String: Any] = ["id": id, "chat": chat, "companion": companion ?? "", "messages": messages, "lively": lively]
        if let t = asked["tools"] { out["tools"] = t }
        if let m = asked["max_tokens"] ?? asked["max_completion_tokens"] { out["max_tokens"] = m }
        func plain<T: Encodable>(_ v: T) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(v)) }
        if let photo { out["photo"] = try plain(photo) }
        if let then, then.isWorthwhile { out["then"] = try plain(then) }
        return try JSONSerialization.data(withJSONObject: out)
    }

    /// What one line of a job's stream says.
    public enum Event: Equatable, Sendable { case text(String), call(ToolCall), end, failed(String) }

    /// Nil for lines that only say it's still there.
    public static func event(_ line: String) -> Event? {
        guard line.hasPrefix("data:"), let v = try? JSONDecoder().decode(Raw.self, from: Data(line.dropFirst(5).utf8)) else { return nil }
        if let c = v.call { return .call(ToolCall(id: c["id"].flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString, name: c["name"] ?? "", argumentsJSON: c["arguments"].flatMap { $0.isEmpty ? nil : $0 } ?? "{}")) }
        if let e = v.error { return .failed(e) }
        return v.end == true ? .end : .text(v.text ?? "")
    }
    /// How fast it's writing, in tokens a second, when a line says so.
    public static func speed(_ line: String) -> Double? {
        guard line.hasPrefix("data:"), line.contains(#""speed""#), let v = try? JSONDecoder().decode(Raw.self, from: Data(line.dropFirst(5).utf8)), let s = v.speed, s > 0 else { return nil }
        return s
    }
    private struct Raw: Decodable { var text: String?, error: String?, end: Bool?, call: [String: String]?, speed: Double? }

    /// The chat with a reply that came while the app was closed, or nil when the user has gone on
    /// since. What had come through of it before gives way.
    public static func placing(_ parts: [ContentPart], error: String? = nil, after asked: UUID, in messages: [Message], label: String) -> [Message]? {
        guard let i = messages.lastIndex(where: { $0.role == .user }), messages[i].id == asked else { return nil }
        var out = messages
        while out.count > i + 1, let last = out.last, last.role == .assistant, last.toolCalls.isEmpty { out.removeLast() }
        out.append(Message(role: .assistant, parts: parts, modelLabel: label, error: error))
        return out
    }
}
