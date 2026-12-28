/*
 * WhereItGoes.swift — before anything is sent, Home says where it will go and what it will
 * cost: "Stays on your phone", "Goes to Claude, about 4¢". These are the choices behind
 * that line: which model answers, or when and where research runs. The words and the sums
 * are HubKit's SendPlan and ResearchBudget; the views are in Views/WhereItGoesView.swift.
 */

import Foundation
import HubKit

/// When and where deep research runs.
enum ResearchPlace: String { case tonight, now, cloud }

@MainActor
enum WhereItGoes {
    struct Choice: Identifiable, Hashable {
        let id: String
        /// "Qwen4 35B", "Tonight, on your phone"
        var name: String
        /// "Stays on your phone", "About 8 minutes"
        var detail: String
        /// "Free", "About 2¢"; nil when it isn't known
        var price: String?
        /// what Home's line says once this is picked and there's something to send
        var line: String
        /// it leaves the phone
        var leaves: Bool
        var model: ModelRef?
        var place: ResearchPlace?
    }

    // MARK: a question

    /// Where a question goes with this model.
    static func answer(_ ref: ModelRef, draft: String = "", images: Int = 0, mode: AskMode, focus: AnswerFocus, tools: Bool,
                       _ providers: ProviderStore) -> Choice {
        let name = ModelTitle.short(providers.label(ref))
        let place = Self.place(of: ref, providers)
        let web = mode == .search && focus != .offline
        let onPhone = place == .phone
        let mayLook = mode == .chat && tools && (!onPhone || HubSettings.localTools)
        // the web pages it reads for an answer, or the tools' descriptions, are sent too
        let extra = mode == .search ? 5_600 : mayLook ? 3_200 : 600
        let cost = place == .phone ? 0 : price(ref, providers).map {
            SendPlan.estimate(price: $0, history: [], draft: draft, images: images, system: extra, reply: mode == .search ? 450 : 600)
        }
        let plan = SendPlan(place: place, cost: cost, searches: web)
        var line = plan.text
        if onPhone, mayLook { line = "Answers on your phone, can search the web" }
        else if onPhone, !web { line = "\(name), stays on your phone" }
        return Choice(id: "\(ref.providerId)|\(ref.model)", name: name,
                      detail: onPhone ? (web || mayLook ? "Answers on your phone" : "Stays on your phone") : "Goes to \(account(ref, providers))",
                      price: cost.map { capital(SendPlan.money($0)) }, line: line, leaves: !onPhone, model: ref)
    }

    /// The models worth offering in a short list: the phone's own, then the cloud ones in
    /// use or starred. The one that's picked is always in it.
    static func models(_ current: ModelRef?, _ providers: ProviderStore) -> [ModelRef] {
        var phone = providers.localModels.filter { $0.fit.runs }.prefix(3).map { ModelRef(providerId: ProviderStore.onDeviceId, model: $0.name) }
        if phone.count < 3, AppleIntelligence.unavailableReason == nil, let a = providers.provider(ProviderStore.appleId), let m = a.models.first {
            phone.append(ModelRef(providerId: a.id, model: m))
        }
        var cloud: [ModelRef] = []
        func add(_ r: ModelRef) { if !cloud.contains(r) { cloud.append(r) } }
        if let d = providers.defaultModel, providers.provider(d.providerId)?.isCloud == true { add(d) }
        for p in providers.cloudProviders where p.enabled { (p.favoriteModels.isEmpty ? Array(p.models.prefix(1)) : p.favoriteModels).forEach { add(ModelRef(providerId: p.id, model: $0)) } }
        var out = phone + cloud.prefix(3)
        if let c = current, !out.contains(where: { $0 == c || providers.provider(c.providerId) == nil && $0.model == c.model }) { out.insert(c, at: 0) }
        return out
    }

    // MARK: research

    /// Tonight on the phone, now on the phone, or now with a cloud model: the ones that can run.
    static func research(_ current: ModelRef?, _ providers: ProviderStore) -> [Choice] {
        var out: [Choice] = []
        let services = HubServices.shared
        if let n = services.nightModel() {
            out.append(Choice(id: "tonight", name: "Tonight, on your phone", detail: "\(ModelTitle.short(n.plan.name)), \(NightPlan.about(n.plan.seconds))",
                              price: "Free", line: "Tonight on your phone, free", leaves: false, model: n.ref, place: .tonight))
        }
        if let n = services.nightModel(hours: 0.75, budgets: [.slowNight]) {
            let time = NightPlan.about(n.plan.seconds)
            out.append(Choice(id: "now", name: "Now, on your phone", detail: "\(ModelTitle.short(n.plan.name)), \(time)",
                              price: "Free", line: "Now on your phone, \(time)", leaves: false, model: n.ref, place: .now))
        }
        if let ref = cloudModel(current, providers) {
            let who = account(ref, providers)
            let usd = price(ref, providers).map { $0.cost(ResearchBudget.cloud.usage) }
            // each prompt is one page read or one part written, one after another
            let time = NightPlan.about(Double(ResearchBudget.cloud.prompts) * 6)
            out.append(Choice(id: "cloud", name: "Now, with \(who)", detail: capital(time), price: usd.map { capital(SendPlan.money($0)) },
                              line: SendPlan(place: .cloud(who), cost: usd).text, leaves: true, model: ref, place: .cloud))
        }
        return out
    }

    private static func cloudModel(_ current: ModelRef?, _ providers: ProviderStore) -> ModelRef? {
        if let c = current, providers.provider(c.providerId)?.isCloud == true { return c }
        return models(nil, providers).first { providers.provider($0.providerId)?.isCloud == true }
    }

    // MARK: pictures

    /// The picture maker chosen in Settings.
    static func picture(_ providers: ProviderStore) -> Choice {
        let m = ImageGen.maker(providers)
        return Choice(id: "picture", name: m.name, detail: "", price: nil,
                      line: m.place == .phone ? "\(m.name), stays on your phone" : SendPlan(place: m.place).text, leaves: m.place != .phone)
    }

    // MARK: who gets it

    static func place(of ref: ModelRef, _ providers: ProviderStore) -> SendPlan.Place {
        guard let p = providers.provider(ref.providerId) else { return UIDemo.isOn ? .phone : .cloud(ref.model) }   // (the pictures' sample model)
        guard p.isCloud else { return .phone }
        if PrivacyShieldSettings.isPrivateHost(URL(string: p.baseURL)?.host() ?? "") { return .computer(p.name) }
        return .cloud(account(ref, providers))
    }

    /// The name people know the account by.
    static func account(_ ref: ModelRef, _ providers: ProviderStore) -> String {
        guard let p = providers.provider(ref.providerId) else { return ref.model }
        switch p.kind {
        case .anthropic: return "Claude"
        case .gemini: return "Gemini"
        default: return p.name
        }
    }

    /// Looking a price up goes through the whole price list, and Home asks on every key.
    private static var prices: [ModelRef: ModelPrice] = [:]
    private static func price(_ ref: ModelRef, _ providers: ProviderStore) -> ModelPrice? {
        if let p = prices[ref] { return p }
        guard let p = providers.provider(ref.providerId), !p.isPlan else { return nil }
        let found = SpendLedger.shared.price(providerId: ref.providerId, model: ref.model, host: URL(string: p.baseURL)?.host())
        prices[ref] = found
        return found
    }

    /// US dollars for an everyday question, when it's known.
    static func about(_ ref: ModelRef, _ providers: ProviderStore) -> Double? {
        price(ref, providers).map { SendPlan.estimate(price: $0, history: [], draft: "", images: 0, system: 1500, reply: 600) }
    }

    /// The choice that leaves it to the app.
    static let autoId = "auto"
    static var auto: Choice { Choice(id: autoId, name: "Auto", detail: "The smallest model that will do", price: nil, line: "Auto", leaves: false) }

    private static func capital(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
}
