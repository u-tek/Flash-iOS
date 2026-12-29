/*
 * CompanionChat.swift — what a model is sent in a companion's chat, and the tools that are theirs.
 */

import AVFoundation
import Foundation
import HubKit

@MainActor
enum CompanionChat {
    /// What a notification says. Explicit talk isn't for the Lock Screen.
    static func banner(_ c: Companion, _ text: String) -> String { c.explicit ? "New message" : CompanionVoice.shown(text) }

    /// `onPhone`: the model runs here, or on the user's own computer, and answers for itself. Explicit talk needs that.
    static func shape(_ conv: Conversation, _ request: inout ChatRequest, _ tools: inout [AgentTool], registry: ToolRegistry,
                      canCall: Bool, onPhone: Bool, spoken: Bool) {
        guard var c = CompanionStore.shared.companion(conv.companionId) else { return }
        let said = request.messages.filter { $0.role == .user }.map(\.text)
        let sends = c.skills.contains(.photos) && c.face != nil && CompanionPictures.canSend(c)
        if spoken || !sends { c.skills.remove(.photos) }
        if spoken || NaturalVoice.otherLanguage(said.last ?? "") != nil { c.skills.remove(.voiceNotes) }
        if !canCall { c.skills = c.skills.filter { $0.tools.isEmpty } }

        // what has come up in this chat decides which tools go along: it only grows, so what a
        // model on the phone has read of the prompt stays true
        let topics = said.suffix(30).joined(separator: "\n")
        let there = own(c.id) + registry.enabledTools()
        let names = Set(CompanionSkill.tools(c.skills, for: topics, from: there.map(\.spec.name)))
        tools = canCall ? there.filter { names.contains($0.spec.name) } : []

        let day = DateFormatter(), time = DateFormatter()
        day.dateStyle = .full
        time.dateFormat = "EEEE HH:mm"
        let adult = CompanionStore.shared.isAdult, minor = said.suffix(3).contains(where: Companion.readsAsMinor)
        let explicit = !minor && c.mayBeExplicit(adult: adult, onPhone: onPhone)
        if c.explicit { DiagnosticsCenter.shared.log("companion: explicit \(explicit ? "on" : "off, " + (minor ? "the talk is about someone young" : c.explicitBlock(adult: adult, onPhone: onPhone)?.lowercased() ?? ""))") }
        request.system = Prompts.companion(c, now: day.string(from: Date()), said: topics, explicit: explicit, spoken: spoken)
        request.tools = tools.map(\.spec)
        request.lively = true
        let knows = Remembering.fitting(c.memories, to: said.last ?? "", today: Date(), most: onPhone ? 10 : 20)
            + (onPhone ? JournalMind.shared.forCompanions(said.last ?? "") : [])
        let last = said.last ?? "", now = Date()
        let turn = PhotoAsk.wanted(last)
            ? !sends ? "They asked for a photo. You can't take one right now: say so in a few words, in your own way."
                : spoken ? "They asked for a photo. It's on its way: say so in a few words." : "They asked for a photo of you. Send one now with a [photo: …] line, and one short line of text."
            : CompanionVoice.turn(c, said: said, now: now, explicit: explicit)
        // what they're doing is news once in a while, not in every message
        let quiet = request.messages.dropLast().last.map { now.timeIntervalSince($0.createdAt) > 45 * 60 } ?? true
        let doing = quiet || last.range(of: #"(?i)\b(doing|up to|wyd|busy|where are you)\b"#, options: .regularExpression) != nil ? c.doing(at: now) : nil
        // a reply where the model stepped out of the chat would be what it goes on from
        let kept = request.messages.filter { !($0.role == .assistant && $0.toolCalls.isEmpty && CompanionVoice.isRefusal($0.text)) }
        request.messages = CompanionTalk.noted(CompanionTalk.readable(kept), Prompts.companionNote(now: time.string(from: now), doing: doing, knows: knows, turn: turn, worn: CompanionVoice.worn(request.messages)))
    }

    static func own(_ id: UUID) -> [AgentTool] {
        [RememberAboutUser(companion: id), ForgetAboutUser(companion: id), WriteLater(companion: id), SendVoiceNote(companion: id)]
    }

    /// Their reply is there: lines they've said before go, and a photo they send, or the user asked for, is made.
    static func finish(_ chat: UUID, _ id: UUID) {
        let store = HubServices.shared.store
        guard let c = CompanionStore.shared.companion(id), let conv = store.conversation(chat), let asked = conv.messages.lastIndex(where: { $0.role == .user }) else { return }
        let earlier = conv.messages[..<asked].filter { $0.role == .assistant }.suffix(12).map(\.text)
        var said: [String] = []
        store.update(chat) { conv in
            for i in conv.messages.indices where i > asked && conv.messages[i].role == .assistant && conv.messages[i].modelLabel != CompanionTalk.first {
                let was = conv.messages[i].text
                guard !was.isEmpty else { continue }
                let now = CompanionVoice.fresh(was, after: earlier)
                if now != was.trimmingCharacters(in: .whitespacesAndNewlines), conv.messages[i].toolCalls.isEmpty, conv.messages[i].parts.allSatisfy({ if case .text = $0 { true } else { false } }) {
                    conv.messages[i].parts = [.text(now)]
                }
                said.append(now)
            }
        }
        let words = said.joined(separator: "\n"), request = conv.messages[asked].text
        // the PC makes the photo that goes with its own reply
        let link = PCLink.shared, there = CompanionVoice.photo(in: words).scene != nil || PhotoAsk.wanted(request)
        link.replied(id, sends: there)
        if there, link.awaitsPhoto(of: id) { return }
        guard c.skills.contains(.photos), c.face != nil, CompanionPictures.canSend(c), CompanionPictures.shared.photo(of: id) == nil else { return }
        var ask = PhotoAsk(c.photos, hour: Calendar.current.component(.hour, from: Date()))
        ask.fill(from: request)
        let sent = CompanionVoice.photo(in: words).scene
        guard sent != nil || PhotoAsk.wanted(request) || CompanionVoice.promisesPhoto(words) else { return }
        CompanionPictures.shared.photo(id, ask, written: sent)
    }

    /// Adds something they sent by themselves.
    static func send(_ parts: [ContentPart], from id: UUID, at: Date = Date()) {
        guard let chat = CompanionStore.shared.chat(with: id) else { return }
        let store = HubServices.shared.store
        store.update(chat) { c in
            c.messages.append(Message(role: .assistant, parts: parts, createdAt: at, modelLabel: CompanionTalk.first))
        }
        store.arrived(chat)
        store.flush()
    }
}

// MARK: - Their tools

private func text(_ a: JSONValue, _ key: String) -> String? {
    a[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
}

private extension String { var nonEmpty: String? { isEmpty ? nil : self } }

private func object(_ properties: JSONValue, required: [JSONValue]) -> JSONValue {
    .object(["type": "object", "properties": properties, "required": .array(required)])
}

struct RememberAboutUser: AgentTool {
    let companion: UUID
    var spec: ToolSpec {
        ToolSpec(name: "companion_remember", description: "Keep one thing about the user that will still matter in weeks.",
                 parameters: object(["what": ["type": "string", "description": "8 words at most, e.g. Sister Ida is a nurse"],
                                     "day": ["type": "string", "description": "YYYY-MM-DD if it's about one day, MM-DD if it returns every year"],
                                     "weight": ["type": "integer", "description": "1 small, 2 worth knowing, 3 never forget"]], required: ["what"]))
    }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let what = text(arguments, "what") else { return .error("Missing what") }
        let new = Remembering.read("\(what.replacingOccurrences(of: "|", with: ",")) | \(text(arguments, "day") ?? "-") | \(arguments["weight"]?.intValue ?? 2)")
        guard !new.isEmpty else { return .error("Not kept: one short line, no passwords or numbers of cards or IDs.") }
        await MainActor.run { CompanionStore.shared.update(companion) { $0.memories = Remembering.merge(new, into: $0.memories) } }
        return ToolOutput("Kept.")
    }
}

struct ForgetAboutUser: AgentTool {
    let companion: UUID
    var spec: ToolSpec {
        ToolSpec(name: "companion_forget", description: "Forget something you know about the user, when they ask you to.",
                 parameters: object(["what": ["type": "string", "description": "What to forget, in a few words"]], required: ["what"]))
    }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let what = text(arguments, "what") else { return .error("Missing what") }
        let gone = await MainActor.run { () -> [String] in
            var gone: [String] = []
            CompanionStore.shared.update(companion) { c in (c.memories, gone) = Remembering.without(what, c.memories) }
            return gone
        }
        return gone.isEmpty ? ToolOutput("You didn't know anything about that.") : ToolOutput("Forgotten: \(gone.joined(separator: "; ")).")
    }
}

struct WriteLater: AgentTool {
    let companion: UUID
    var spec: ToolSpec {
        ToolSpec(name: "companion_write_later", description: "Write to the user by yourself at a later time, e.g. to ask how something went.",
                 parameters: object(["when": ["type": "string", "description": "Local date and time, YYYY-MM-DD HH:MM"],
                                     "about": ["type": "string", "description": "What to write about, in a few words"]], required: ["when", "about"]))
    }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let about = text(arguments, "about"), let when = text(arguments, "when").flatMap({ CompanionTalk.moment($0) }) else { return .error("Give when as YYYY-MM-DD HH:MM, and about.") }
        guard when > Date().addingTimeInterval(120), when < Date().addingTimeInterval(60 * 86_400) else { return .error("Pick a time from a few minutes to 60 days from now.") }
        return await CompanionLife.shared.promise(companion, at: when, about: String(about.prefix(120)))
            ? ToolOutput("You'll write to them then.") : .error("There's enough planned already.")
    }
}

struct SendVoiceNote: AgentTool {
    let companion: UUID
    var spec: ToolSpec {
        ToolSpec(name: "companion_voice", description: "Send the user a voice note in your own voice.",
                 parameters: object(["words": ["type": "string", "description": "What you say, 60 words at most, as it's spoken"]], required: ["words"]))
    }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let words = text(arguments, "words"), words.count < 600 else { return .error("Give words, 60 at most.") }
        var voice: NaturalVoice.Config?
        if let c = await MainActor.run(body: { CompanionStore.shared.companion(companion) }) { voice = await NaturalVoice.voice(of: c) }
        if voice?.onDevice == false { voice = await NaturalVoice.current(sealed: true) }   // never one that's paid for by the minute
        var samples: [Float] = []
        if let voice {
            for try await s in NaturalVoice.samples(words, voice) { samples += s }
        } else {
            for await s in await Self.phone.samples(words, language: NaturalVoice.otherLanguage(words) ?? "en") { samples += s }
        }
        guard let wav = Self.wav(samples),
              let a = AttachmentStore.save(wav, mimeType: "audio/wav", displayName: "Voice note.wav") else { return .error("The voice note didn't work.") }
        try? words.write(to: HubPaths.attachments.appendingPathComponent(a.fileName + ".txt"), atomically: true, encoding: .utf8)
        await CompanionChat.later(.attachment(a), from: companion)
        return ToolOutput("Sent as a voice note. Don't write the same words again.")
    }

    /// The iPhone's voice, until Phonon is there. Its own, so reading aloud isn't cut off.
    @MainActor private static let phone = SystemVoice()

    /// 24 kHz mono samples as a WAV file.
    static func wav(_ samples: [Float]) -> Data? {
        guard !samples.isEmpty else { return nil }
        var d = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let rate = UInt32(NaturalVoice.sampleRate), bytes = UInt32(samples.count * 2)
        d.append(contentsOf: "RIFF".utf8); put(36 + bytes); d.append(contentsOf: "WAVEfmt ".utf8)
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(rate); put(rate * 2); put(UInt16(2)); put(UInt16(16))
        d.append(contentsOf: "data".utf8); put(bytes)
        for s in samples { put(Int16(max(-1, min(1, s)) * 32_767)) }
        return d
    }
}

extension CompanionChat {
    /// Sent once the reply being written is done, so the two don't write over each other.
    static func later(_ part: ContentPart, from id: UUID) { CompanionLife.shared.after(id) { send([part], from: id) } }
}
