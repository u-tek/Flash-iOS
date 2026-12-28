/*
 * SkillStore.swift — the skills the user taught (Skills.swift in HubKit), and the tools a chat's
 * model keeps and reads them with. A model with room is told their names and reads one when it
 * needs it; one on the phone or the user's computer gets the one that fits, whole. Something
 * taught that the model didn't keep itself is written down after its reply, by a model on the
 * phone or the user's computer, or else as it was said: never by asking a cloud model again.
 */

import Foundation
import Observation
import HubKit

@MainActor
@Observable
final class SkillStore {
    static let shared = SkillStore()

    private(set) var skills: [Skill] = []
    /// The file is there and can't be read (a locked phone): nothing is written over it.
    @ObservationIgnored private var isShut = false
    private static let file = HubPaths.root.appendingPathComponent("skills.json")

    private init() { load() }

    private func load() {
        guard FileManager.default.fileExists(atPath: Self.file.path) else { return }
        if let d = try? Data(contentsOf: Self.file), let all = try? JSONDecoder().decode([Skill].self, from: d) { skills = all; isShut = false } else { isShut = true }
    }

    private func change(_ how: ([Skill]) -> [Skill]) {
        if isShut { load() }   // it may be open by now
        skills = how(skills)
        guard !isShut else { return }
        do { try JSONEncoder().encode(skills).write(to: Self.file, options: .atomic) }
        catch { DiagnosticsCenter.shared.recordError("skills", "saving failed (\((error as NSError).code))") }
    }

    // MARK: by hand

    func save(_ s: Skill) { change { Skills.saving(s, into: $0) } }
    func delete(_ id: UUID) { change { $0.filter { $0.id != id } } }

    // MARK: what a chat's model gets

    /// The ones a model may read: cloud models only those that are for them too.
    func usable(by model: ModelRef?) -> [Skill] {
        let isPrivate = model.map { JournalMind.isPrivate($0) } ?? false
        return skills.filter { $0.isOn && ($0.isOpen || isPrivate) }
    }

    /// At the end of the prompt, so what a model on the phone has read of it before stays true.
    /// `stays`: the one that fits the question goes along with that instead (`aside`).
    func section(for conv: Conversation, model: ModelRef?, tools: [String], small: Bool, stays: Bool = false) -> String? {
        guard !PhoneLock.isShut(conv.id) else { return nil }
        let all = usable(by: model)
        if tools.contains(SkillReadTool.name) { return Skills.list(all, reads: SkillReadTool.name) }
        if stays { return nil }
        return Skills.best(for: conv.messages.filter { $0.role == .user }.map(\.text), in: all).map { Skills.whole($0, room: small ? 1500 : Skill.longest) }
    }

    /// For a cloud model that can't go and read one: the skill the question is about.
    func aside(for messages: [Message], model: ModelRef?, tools: [String]) -> Aside? {
        guard !tools.contains(SkillReadTool.name) else { return nil }
        return Skills.best(for: messages.filter { $0.role == .user }.map(\.text), in: usable(by: model)).map { Aside(.skill, Skills.whole($0, room: Skill.longest)) }
    }

    /// The same, unless the skill was changed, switched off or deleted since.
    func still(_ a: Aside, model: ModelRef?) -> Aside? {
        a.kind != .skill || usable(by: model).contains { Skills.whole($0, room: Skill.longest) == a.text } ? a : nil
    }

    /// The tools that go with a chat, with those for skills only where there's something to read or to keep.
    func fitting(_ tools: [AgentTool], for conv: Conversation, _ messages: [Message], model: ModelRef, small: Bool) -> [AgentTool] {
        let plain = conv.companionId == nil && conv.widgetId == nil && conv.profileId == nil, isPrivate = JournalMind.isPrivate(model)
        let runsItself = Self.runsItself(conv.id)
        return tools.compactMap { t -> AgentTool? in
            switch t.spec.name {
            case SkillReadTool.name: return plain && !small && !usable(by: model).isEmpty ? SkillReadTool(isPrivate: isPrivate) : nil
            case SkillSaveTool.name:
                // a small one hears of it once the user teaches something here
                guard plain, !runsItself, !small || messages.contains(where: { $0.role == .user && Teaching($0.text) != nil }) else { return nil }
                return SkillSaveTool(isPrivate: isPrivate, isTaught: Self.taught(messages) != nil, hasOutside: Self.hasOutside(messages))
            default: return t
            }
        }
    }

    /// A routine that runs now: nobody teaches it anything, and what it reads mustn't be kept with a yes that was given ahead.
    private static func runsItself(_ chat: UUID) -> Bool {
        let all = RoutineStore.shared
        return all.running.flatMap { all.routine($0) }?.conversationId == chat
    }

    /// What the user's last message teaches.
    private static func taught(_ messages: [Message]) -> Teaching? { messages.last { $0.role == .user }.flatMap { Teaching($0.text) } }

    /// A page, a file or something else that isn't the user's own words is in the chat.
    private static func hasOutside(_ messages: [Message]) -> Bool {
        AppTools.hasReadOutside(messages.flatMap(\.toolResults).map(\.name)) || messages.contains { $0.role == .user && !$0.attachments.isEmpty }
    }

    // MARK: taught in a chat

    /// Keeps it, and says so with a way back. One with that name is only written over when who wrote
    /// this down had `seen` it; otherwise this stands beside it.
    func learn(_ s: Skill, seen: (Skill) -> Bool) {
        let was = skills.first { Skills.same($0.name, s.name) && $0.isOn && seen($0) }
        change { was == nil ? Skills.saving(s, into: $0) : Skills.putting(s, into: $0) }
        guard let new = skills.first(where: { $0.id == was?.id ?? s.id }) else { return }
        AppDesk.shared.did("the skill “\(new.name)”") {
            if let was { SkillStore.shared.change { Skills.putting(was, into: $0) } } else { SkillStore.shared.delete(new.id) }
        }
        AskStage.shared.say("Learned “\(new.name)”") { _ = AppDesk.shared.undo() }
    }

    /// A reply ended: what the user taught in the message before it, when the model didn't keep it.
    func untaught(_ chat: UUID) -> Teaching? {
        guard let conv = MemoryStore.chat(chat), !Self.runsItself(chat), HubServices.shared.tools.isEnabled(SkillSaveTool.name),
              let asked = conv.messages.lastIndex(where: { $0.role == .user }), let said = Teaching(conv.messages[asked].text), said.saysHow,
              let t = conv.messages[..<asked].contains(where: { $0.role == .assistant && !$0.text.isEmpty }) ? said : said.alone else { return nil }
        let kept = conv.messages[asked...].flatMap(\.toolResults).contains { r in
            // "remember how I like my coffee: black" is as well kept as a memory
            r.name == SkillSaveTool.name && (!r.isError || r.content.contains("declined")) || r.name == "remember" && !r.isError && t.rest.count < 80
        }
        return kept || conv.messages.last?.error != nil ? nil : t
    }

    func learn(_ t: Teaching, from chat: UUID, model: ModelRef, approve: @MainActor (ToolCall) async -> Bool) async {
        guard let conv = MemoryStore.chat(chat) else { return }
        // like memories: nothing explicit is written down
        let calm = CompanionVoice.calm(conv.messages)
        guard calm.last(where: { $0.role == .user })?.id == conv.messages.last(where: { $0.role == .user })?.id else { return }
        let hub = HubServices.shared, isPrivate = JournalMind.isPrivate(model), talk = Skills.talk(calm, t, letters: 5000)
        // taught before: what isn't said again stays
        let known = Skills.best(for: t.pointsBack ? calm.filter { $0.role == .user }.map(\.text) : [t.rest], in: usable(by: model).filter { $0.steps.count < 2000 })
        var found: Skill?
        if let ref = (AppleIntelligence.unavailableReason == nil ? hub.providers.appleModel : nil) ?? (isPrivate ? model : nil), JournalMind.isPrivate(ref),
           let r = try? ProviderFactory.make(ref, providers: hub.providers, engine: hub.engine),
           let said = try? await OneShot(provider: r.provider, model: ref.model)
                .ask(Skills.prompt(talk, known: known), system: "You write down how things are done. Reply in the form asked for only.", maxTokens: known == nil ? 600 : 1100) {
            found = Skills.read(said, from: talk + (known.map { "\n" + Skills.form($0) } ?? ""))
        }
        guard !Task.isCancelled else { return }
        guard var s = found ?? Skills.plain(t) else { AskStage.shared.say("Couldn’t learn that"); return }
        s.steps = Skill.withoutSecrets(s.steps)
        s.isOpen = !isPrivate
        s.chat = chat
        guard let new = s.tidied else { AskStage.shared.say("Couldn’t learn that"); return }
        if Self.hasOutside(conv.messages) {
            let what: JSONValue = ["name": .string(new.name), "when": .string(new.when), "steps": .string(new.steps)]
            guard await approve(ToolCall(id: UUID().uuidString, name: SkillSaveTool.name, argumentsJSON: what.jsonString)), !Task.isCancelled else { return }
        }
        learn(new) { old in found != nil && old.id == known?.id }
    }
}

// MARK: - the tools

/// Made anew for each reply (`SkillStore.fitting`), so it knows whether the user taught something.
struct SkillSaveTool: AgentTool {
    static let name = "skill_save"
    var isPrivate = true
    var isTaught = false
    var hasOutside = true

    var spec: ToolSpec {
        ToolSpec(name: Self.name, description: "Keep how the user wants something done for the next time, when they teach it or ask you to learn it. One with the same name is replaced: give all of its steps again.",
                 parameters: AppTools.takes(["name": AppTools.says("1 to 4 words: “Invoices”"), "when": AppTools.says("What they’d ask for when it applies, in a few words"),
                                             "steps": AppTools.says("Every step and rule they gave, one on each line")], ["name", "when", "steps"]))
    }

    /// Only what the user just taught, in a chat with nothing from outside in it, is kept without asking.
    func asksFirst(_ arguments: JSONValue, after: [String]) -> Bool { !isTaught || hasOutside || AppTools.hasReadOutside(after) }

    func run(_ a: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let steps = a["steps"]?.stringValue ?? (a["steps"]?.arrayValue ?? []).compactMap(\.stringValue).map { "- \($0)" }.joined(separator: "\n")
        guard let s = Skill(name: a["name"]?.stringValue ?? "", when: a["when"]?.stringValue ?? "", steps: Skill.withoutSecrets(steps),
                            isOpen: !isPrivate, chat: context.conversationId).tidied else { return .error("It needs a name and the steps, without passwords or card numbers.") }
        let mine = isPrivate
        await MainActor.run { SkillStore.shared.learn(s) { mine || $0.isOpen } }
        return ToolOutput("Learned “\(s.name)”.")
    }
}

struct SkillReadTool: AgentTool {
    static let name = "skill_read"
    var isPrivate = false

    var spec: ToolSpec {
        ToolSpec(name: Self.name, description: "Read how the user wants something done: one of the skills they taught you, by its name.", parameters: AppTools.takes(["name": AppTools.words], ["name"]))
    }

    func run(_ a: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let kept = await MainActor.run { SkillStore.shared.skills }
        let all = kept.filter { $0.isOn && ($0.isOpen || isPrivate) }
        guard let s = Skills.find(a["name"]?.stringValue ?? "", in: all) else { return .error("There’s no skill called that. There are: \(all.map(\.name).joined(separator: ", ")).") }
        return ToolOutput(Skills.text(s))
    }
}
