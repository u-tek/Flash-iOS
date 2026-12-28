/*
 * AutoPick.swift — "Auto": the app picks the model for each question, the smallest one that
 * will do (AutoModel in HubKit has the rule), and says why. What it knows of each model: how
 * fast it was on this phone, how clever it is for its size, what it can read and hold.
 */

import Foundation
import Observation
import HubKit

@MainActor
@Observable
final class AutoPick {
    static let shared = AutoPick()
    static let onKey = "hub.auto", cloudKey = "hub.autoCloud"

    struct Pick: Equatable { var ref: ModelRef; var why: String }

    /// For new chats and for Home.
    var isOn: Bool { didSet { UserDefaults.standard.set(isOn, forKey: Self.onKey) } }
    /// Why the last reply of a chat came from the model it came from.
    private(set) var why: [UUID: String] = [:]
    /// The phone's own model that answered last: most likely it's still in memory.
    @ObservationIgnored private var last: (model: String, at: Date)?
    @ObservationIgnored private var kept: (key: String, pick: Pick?)?

    private init() { isOn = UserDefaults.standard.bool(forKey: Self.onKey) }

    private var mayCloud: Bool { UserDefaults.standard.bool(forKey: Self.cloudKey) }
    private var hub: HubServices { .shared }

    /// A model has started on a reply.
    func used(_ ref: ModelRef) { if ref.providerId == ProviderStore.onDeviceId { last = (ref.model, Date()); kept = nil } }
    func isReady(_ ref: ModelRef) -> Bool {
        if ref.providerId == ProviderStore.appleId { return true }
        guard ref.providerId == ProviderStore.onDeviceId else { return false }
        if let p = hub.engine.loadedPath, hub.providers.localModels.first(where: { $0.name == ref.model })?.path == p { return true }
        return last.map { $0.model == ref.model && Date().timeIntervalSince($0.at) < 600 } ?? false
    }

    // MARK: picking

    /// For what's in Home's box now: a new chat.
    func now(_ text: String, _ files: [Attachment], tools: Bool) -> Pick? {
        let key = "\(text.hashValue) \(files.map(\.id)) \(tools) \(hub.providers.localModels.count)"
        if let kept, kept.key == key { return kept.pick }
        let p = pick(need(text, files, tokens: 0, tools: tools), last: nil)
        kept = (key, p)
        return p
    }

    /// For the question a chat ends with.
    func pick(for c: Conversation) -> Pick? {
        guard let q = c.messages.last(where: { $0.role == .user }) else { return nil }
        let tokens = c.messages.reduce(0) { $0 + $1.text.count } / 3
        let answered = c.messages.contains { $0.role == .assistant && $0.error == nil }
        let was: SendPlan.Place? = !answered ? nil : c.wentOut == true ? .cloud("") : c.model.map { WhereItGoes.place(of: $0, hub.providers) }
        return pick(need(q.text, q.attachments, tokens: tokens, tools: c.toolsEnabled && Self.looksUp(q.text)), last: was, for: c)
    }

    func chose(_ p: Pick, for chat: UUID) { why[chat] = p.why }

    private func need(_ text: String, _ files: [Attachment], tokens: Int, tools: Bool) -> AutoModel.Need {
        let pictures = files.filter { $0.kind == .image }.count
        return AutoModel.need(text, pictures: pictures, files: files.count - pictures, tokens: tokens, tools: tools)
    }

    private static func looksUp(_ t: String) -> Bool {
        t.range(of: #"(?i)\b(today|tonight|tomorrow|now|latest|news|weather|price|search|look up|remind|calendar|timer|alarm|open|send|find)\b"#, options: .regularExpression) != nil
    }

    private func pick(_ need: AutoModel.Need, last: SendPlan.Place?, for c: Conversation? = nil) -> Pick? {
        let all = candidates().filter { Seal.may(c, $0.ref) && (c?.isDark != true || DarkDesk.can($0.ref)) }
        guard let p = AutoModel.pick(need, from: all.map(\.what), last: last, mayCloud: mayCloud), let ref = all.first(where: { $0.what.id == p.id })?.ref else { return nil }
        return Pick(ref: ref, why: p.why)
    }

    /// Every model that could answer right now.
    private func candidates() -> [(ref: ModelRef, what: AutoModel.Candidate)] {
        let providers = hub.providers, pc = PCLink.shared
        var out: [(ref: ModelRef, what: AutoModel.Candidate)] = []
        func add(_ ref: ModelRef, _ c: AutoModel.Candidate) { if !out.contains(where: { $0.ref == ref }) { out.append((ref, c)) } }
        func id(_ r: ModelRef) -> String { "\(r.providerId)|\(r.model)" }
        for m in providers.localModels where m.fit.runs {
            let ref = ModelRef(providerId: ProviderStore.onDeviceId, model: m.name), again = 0.15 * Double(min(4, ModelRatings.shared.redos[m.name] ?? 0))
            add(ref, .init(id: id(ref), place: .phone, wit: ModelWit.of(repo: m.repo, name: m.repo ?? m.name, spec: m.plainSpec) - again, speed: m.fit.tokensPerSecond,
                           context: m.spec.contextTokens, sees: m.takesImages, tools: HubSettings.localTools, isReady: isReady(ref)))
        }
        if AppleIntelligence.unavailableReason == nil, let ref = providers.appleModel {
            add(ref, .init(id: id(ref), place: .phone, wit: 1.6, speed: 30, context: 4096, tools: false, isReady: true))
        }
        if pc.use, pc.isOn, let ref = pc.ref {
            add(ref, .init(id: id(ref), place: .computer(pc.pc?.name ?? "PC"), wit: max(3, ModelWit.of(name: ref.model)), speed: pc.pc?.speed, sees: pc.pc?.pictures ?? false, isReady: true))
        }
        guard mayCloud else { return out }
        for ref in WhereItGoes.models(nil, providers) where providers.provider(ref.providerId)?.isCloud == true && !pc.runs(ref) {
            add(ref, .init(id: id(ref), place: WhereItGoes.place(of: ref, providers), wit: AutoModel.cloudWit(ref.model), sees: providers.takesImages(ref), price: WhereItGoes.about(ref, providers)))
        }
        return out
    }
}
