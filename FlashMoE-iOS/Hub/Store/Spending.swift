/*
 * Spending.swift — what each cloud API key has cost. Every paid cloud reply's token
 * usage is recorded here (ProviderFactory wraps those providers in a
 * MeteredChatProvider) and priced with OpenRouter's public price list, or a price
 * the user typed in. Local servers (no key) and on-device models are free and not counted.
 */

import Foundation
import Observation
import UserNotifications
import HubKit

struct SpendEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var date: Date
    var providerId: UUID
    var provider: String
    var host: String?
    var model: String
    var input: Int
    var output: Int
    /// Priced when recorded (nil: no price was known then).
    var usd: Double?
    var estimated = false
    /// Of the input: read from what the service had kept, and kept by it.
    var cacheRead: Int?
    var cacheWrite: Int?

    var usage: Usage { Usage(inputTokens: input, outputTokens: output, cacheRead: cacheRead, cacheWrite: cacheWrite) }
}

@MainActor
@Observable
final class SpendLedger {
    static let shared = SpendLedger()

    private(set) var entries: [SpendEntry] = []
    private(set) var book = PriceBook()
    private(set) var refreshing = false
    var refreshError: String?

    /// "providerId|model" → price the user typed in.
    private(set) var overrides: [String: ModelPrice] = [:]

    static let budgetKey = "hub.spend.budget"
    var monthlyBudget: Double? {
        get { let v = UserDefaults.standard.double(forKey: Self.budgetKey); return v > 0 ? v : nil }
        set { UserDefaults.standard.set(newValue ?? 0, forKey: Self.budgetKey) }
    }

    /// The budget's alerts need permission: asked once you've finished typing a budget.
    func askForBudgetAlerts() {
        guard monthlyBudget != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private var ledgerURL: URL { HubPaths.root.appendingPathComponent("spending.json") }
    private var pricesURL: URL { HubPaths.root.appendingPathComponent("prices.json") }
    private var overridesURL: URL { HubPaths.root.appendingPathComponent("price-overrides.json") }

    private init() {
        let dec = JSONDecoder()
        if let d = try? Data(contentsOf: ledgerURL), let e = try? dec.decode([SpendEntry].self, from: d) { entries = e }
        if let d = try? Data(contentsOf: pricesURL), let b = try? dec.decode(PriceBook.self, from: d) { book = b }
        if let d = try? Data(contentsOf: overridesURL), let o = try? dec.decode([String: ModelPrice].self, from: d) { overrides = o }
    }

    // MARK: Recording

    /// The provider wrapper for a paid cloud account (nil: not metered).
    static func meter(_ provider: ChatProvider, config p: ProviderConfig, hasKey: Bool) -> ChatProvider {
        guard hasKey else { return provider }
        let id = p.id, name = p.name, host = URL(string: p.baseURL)?.host
        return MeteredChatProvider(provider) { model, usage, estimated in
            Task { @MainActor in
                SpendLedger.shared.record(providerId: id, provider: name, host: host, model: model, usage: usage, estimated: estimated)
            }
        }
    }

    func record(providerId: UUID, provider: String, host: String?, model: String, usage: Usage, estimated: Bool) {
        guard usage.inputTokens + usage.outputTokens > 0 else { return }
        let before = monthTotal()
        var e = SpendEntry(date: Date(), providerId: providerId, provider: provider, host: host, model: model,
                           input: usage.inputTokens, output: usage.outputTokens, estimated: estimated,
                           cacheRead: usage.cacheRead, cacheWrite: usage.cacheWrite)
        e.usd = price(providerId: providerId, model: model, host: host)?.cost(usage)
        entries.append(e)
        // keep about 13 months
        let cutoff = Calendar.current.date(byAdding: .day, value: -400, to: Date()) ?? .distantPast
        if entries.first.map({ $0.date < cutoff }) == true { entries.removeAll { $0.date < cutoff } }
        save()
        warnIfOverBudget(before: before, after: monthTotal())
        if book.prices.isEmpty { Task { await refreshPrices() } }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(entries) { try? d.write(to: ledgerURL, options: .atomic) }
    }

    func reset() {
        entries = []
        save()
    }

    // MARK: Prices

    func price(providerId: UUID, model: String, host: String?) -> ModelPrice? {
        (overrides["\(providerId.uuidString)|\(model)"] ?? book.price(model: model, host: host))?.filled(for: model, host: host)
    }

    func override(providerId: UUID, model: String) -> ModelPrice? { overrides["\(providerId.uuidString)|\(model)"] }

    /// Set (or clear, with nil) the user's own price; entries without a recorded price use it.
    func setOverride(_ price: ModelPrice?, providerId: UUID, model: String) {
        overrides["\(providerId.uuidString)|\(model)"] = price
        if let d = try? JSONEncoder().encode(overrides) { try? d.write(to: overridesURL, options: .atomic) }
        if let price {
            // reprice this model's history with the user's price
            for i in entries.indices where entries[i].providerId == providerId && entries[i].model == model {
                entries[i].usd = price.filled(for: model, host: entries[i].host).cost(entries[i].usage)
            }
            save()
        }
    }

    /// Refreshes OpenRouter's price list when it's older than three days (or `force`).
    func refreshPrices(force: Bool = false) async {
        if !force, let f = book.fetched, Date().timeIntervalSince(f) < 3 * 86400 { return }
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            var req = URLRequest(url: PriceBook.sourceURL)
            req.timeoutInterval = 30
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw ProviderError("The price list didn't load.") }
            let prices = PriceBook.parseOpenRouter(data)
            guard !prices.isEmpty else { throw ProviderError("The price list was empty.") }
            book = PriceBook(prices: prices, fetched: Date())
            if let d = try? JSONEncoder().encode(book) { try? d.write(to: pricesURL, options: .atomic) }
            refreshError = nil
            // price entries recorded before a price was known
            var changed = false
            for i in entries.indices where entries[i].usd == nil {
                if let p = price(providerId: entries[i].providerId, model: entries[i].model, host: entries[i].host) {
                    entries[i].usd = p.cost(entries[i].usage)
                    changed = true
                }
            }
            if changed { save() }
        } catch {
            refreshError = "Couldn't update prices: \(error.localizedDescription)"
        }
    }

    // MARK: Totals

    static func monthInterval(offset: Int = 0, from now: Date = Date()) -> DateInterval {
        let cal = Calendar.current
        let start = cal.dateInterval(of: .month, for: now)?.start ?? now
        let s = cal.date(byAdding: .month, value: offset, to: start) ?? start
        let e = cal.date(byAdding: .month, value: 1, to: s) ?? s
        return DateInterval(start: s, end: e)
    }

    func entries(in interval: DateInterval) -> [SpendEntry] {
        entries.filter { interval.contains($0.date) && $0.date < interval.end }
    }

    func monthTotal(offset: Int = 0) -> Double {
        var total: Double = 0
        for e in entries(in: Self.monthInterval(offset: offset)) { total += e.usd ?? 0 }
        return total
    }

    struct Group: Identifiable {
        var id: String
        var title: String
        var subtitle: String?
        var usd: Double
        var input: Int
        var output: Int
        var unpriced: Int        // replies without a price
        var replies = 0
        var reused = 0           // of the input: what the service still had
        var providerId: UUID?
        var model: String?
    }

    func byProvider(_ list: [SpendEntry]) -> [Group] {
        var buckets: [UUID: [SpendEntry]] = [:]
        for e in list { buckets[e.providerId, default: []].append(e) }
        var out: [Group] = []
        for (id, es) in buckets {
            var g = Self.sum(es)
            g.id = id.uuidString
            g.title = es.last?.provider ?? "?"
            g.providerId = id
            out.append(g)
        }
        return Self.sorted(out)
    }

    func byModel(_ list: [SpendEntry]) -> [Group] {
        var buckets: [String: [SpendEntry]] = [:]
        for e in list { buckets[e.providerId.uuidString + "|" + e.model, default: []].append(e) }
        var out: [Group] = []
        for (key, es) in buckets {
            var g = Self.sum(es)
            g.id = key
            g.title = es.last?.model ?? "?"
            g.subtitle = es.last?.provider
            g.providerId = es.last?.providerId
            g.model = es.last?.model
            out.append(g)
        }
        return Self.sorted(out)
    }

    nonisolated static func totals(_ es: [SpendEntry]) -> (usd: Double, input: Int, output: Int) {
        var usd: Double = 0, input = 0, output = 0
        for e in es { usd += e.usd ?? 0; input += e.input; output += e.output }
        return (usd, input, output)
    }

    private static func sum(_ es: [SpendEntry]) -> Group {
        var g = Group(id: "", title: "", subtitle: nil, usd: 0, input: 0, output: 0, unpriced: 0, providerId: nil, model: nil)
        for e in es {
            g.replies += 1
            g.input += e.input
            g.reused += e.cacheRead ?? 0
            g.output += e.output
            if let usd = e.usd { g.usd += usd } else { g.unpriced += 1 }
        }
        return g
    }

    private static func sorted(_ groups: [Group]) -> [Group] {
        groups.sorted { a, b in
            if a.usd != b.usd { return a.usd > b.usd }
            return a.title < b.title
        }
    }

    struct DaySpend: Identifiable { let day: Date; let usd: Double; var id: Date { day } }

    /// Spend per day for the `days` days up to `end`, oldest first; one account's, or all.
    func daily(days: Int = 30, until end: Date = Date(), account: UUID? = nil) -> [DaySpend] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: end)
        var sums: [Date: Double] = [:]
        for e in entries where account == nil || e.providerId == account { sums[cal.startOfDay(for: e.date), default: 0] += e.usd ?? 0 }
        return (0..<days).reversed().compactMap { back in
            cal.date(byAdding: .day, value: -back, to: today).map { DaySpend(day: $0, usd: sums[$0] ?? 0) }
        }
    }

    // MARK: Budget

    private func warnIfOverBudget(before: Double, after: Double) {
        guard let budget = monthlyBudget else { return }
        for share in [0.8, 1.0] where before < budget * share && after >= budget * share {
            let c = UNMutableNotificationContent()
            c.title = share >= 1 ? "Monthly AI budget reached" : "80% of your AI budget used"
            c.body = "\(Self.money(after)) of \(Self.money(budget)) spent on cloud models this month."
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "budget-\(share)", content: c, trigger: nil))
        }
    }

    static func money(_ v: Double) -> String {
        if v > 0 && v < 0.01 { return "<$0.01" }
        return v.formatted(.currency(code: "USD").precision(.fractionLength(v < 10 ? 2 : 0)))
    }

    static func tokens(_ n: Int) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1_000_000)
            : n >= 1000 ? String(format: "%.1fk", Double(n) / 1000) : "\(n)"
    }
}

extension SpendLedger {
    /// Sample replies for the simulator screenshots (three accounts over two weeks).
    func seedDemo() {
        guard entries.isEmpty else { return }
        let accounts: [(String, Double, String)] = [("OpenRouter", 0.25, "qwen4-35b-a3b"), ("Anthropic", 0.07, "claude-sonnet-5-6"), ("OpenAI", 0.02, "gpt-5")]
        let day: TimeInterval = 86_400
        let ids = accounts.map { _ in UUID() }
        for d in 0..<14 {
            for (i, a) in accounts.enumerated() where (d + i) % 3 != 2 {
                var e = SpendEntry(date: Date().addingTimeInterval(-Double(d) * day - 3_600), providerId: ids[i],
                                   provider: a.0, host: nil, model: a.2,
                                   input: 4_000 + d * 300, output: 900 + d * 40, estimated: false)
                e.usd = a.1 * (1 + Double((d * 7 + i * 3) % 5) / 4)
                entries.append(e)
            }
        }
        UserDefaults.standard.set(10.0, forKey: Self.budgetKey)
    }
}
