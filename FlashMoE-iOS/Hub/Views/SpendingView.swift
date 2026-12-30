/*
 * SpendingView.swift — what the cloud API keys cost: this month or last, all accounts or one
 * (tap it), day by day, with a monthly budget and what each model's tokens cost.
 */

import SwiftUI
import Charts
import HubKit

struct SpendingView: View {
    @AppStorage(SpendLedger.budgetKey) private var budget = 0.0
    @State private var month = 0
    /// the only account that's shown; nil = all
    @State private var account: UUID?
    @State private var day: Date?
    @State private var confirmReset = false
    private let ledger = SpendLedger.shared

    var body: some View {
        let all = ledger.entries(in: SpendLedger.monthInterval(offset: month)), accounts = ledger.byProvider(all)
        let one = accounts.first { $0.providerId == account }
        let list = one == nil ? all : all.filter { $0.providerId == account }
        SettingsPage(title: SettingEntry.Page.spending.name) {
            Seg(all: [(0, "This month"), (-1, "Last month")], picked: month) { month = $0 }
            amount(list, title: one?.title ?? "All accounts")
            if !ledger.entries.isEmpty { days(one?.providerId) }
            if !accounts.isEmpty {
                RowGroup {
                    ForEach(accounts) { g in
                        PickRow(title: g.title, detail: "\(Self.replies(g.replies)), \(Self.cost(g))", isOn: account == g.providerId) {
                            account = account == g.providerId ? nil : g.providerId
                        }
                        .padding(.vertical, Theme.Space.xs)
                    }
                }
                RowGroup(title: "Models") { ForEach(ledger.byModel(list)) { model($0) } }
            }
            estimate
            if !ledger.entries.isEmpty {
                RowGroup { ActRow(title: SettingsDesk.name("spend.clear"), danger: true) { confirmReset = true }.setting("spend.clear") }
            }
        }
        .onChange(of: month) { day = nil }
        .task { await ledger.refreshPrices() }
        .confirmationDialog("Clear the spending history?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { ledger.reset() }
        }
    }

    /// The month's total, and how far it is into the budget.
    private func amount(_ list: [SpendEntry], title: String) -> some View {
        let usd = SpendLedger.totals(list).usd, limited = month == 0 && budget > 0
        return VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(title).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
            Text(SpendLedger.money(usd)).font(Theme.Typography.hero).tracking(-2)
                .foregroundStyle(Theme.Palette.text)
                .lineLimit(1).minimumScaleFactor(0.5)
                .rolling(usd)
            if limited {
                ProgressLine(value: min(1, usd / budget), color: usd >= budget ? Theme.Palette.danger : Theme.Palette.text)
                    .padding(.vertical, Theme.Space.s)
            }
            Text(limited ? "of $\(budget.formatted()), \(Self.replies(list.count))" : Self.replies(list.count))
                .font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
        }
        .padding(.horizontal, Theme.Space.s)
        .accessibilityElement(children: .combine)
    }

    /// The last two weeks of the month that's shown.
    private func days(_ account: UUID?) -> some View {
        let end = month == 0 ? Date() : SpendLedger.monthInterval(offset: month).end.addingTimeInterval(-3600)
        return DayBars(days: ledger.daily(days: 14, until: end, account: account), selected: $day).padding(.horizontal, Theme.Space.s)
    }

    /// The budget, and where the prices are from.
    private var estimate: some View {
        RowGroup {
            TypedRow(title: "\(SettingsDesk.name("spend.budget")), $", value: budget > 0 ? String(format: "%g", budget) : "", prompt: "None", keys: .decimalPad) { t in
                ledger.monthlyBudget = Self.number(t)
                ledger.askForBudgetAlerts()
            }
            .setting("spend.budget")
            Button { Task { await ledger.refreshPrices(force: true) } } label: {
                RowLine(title: ledger.book.fetched.map { "Estimate, prices from \($0.formatted(.relative(presentation: .named)))" } ?? "Prices not loaded yet",
                        value: ledger.refreshing ? "Updating" : "Update")
            }
            .buttonStyle(RowStyle()).disabled(ledger.refreshing)
            .setting("spend.prices")
            if let e = ledger.refreshError { ErrorNotice(text: e).padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.m) }
        }
    }

    /// What went in and out of it, and its prices.
    private func model(_ g: SpendLedger.Group) -> some View {
        UnfoldRow(id: g.id, title: g.title, value: Self.cost(g)) {
            RowLine(title: "Tokens in", value: SpendLedger.tokens(g.input))
            if g.reused > 0 { RowLine(title: "Reused", value: SpendLedger.tokens(g.reused)) }
            RowLine(title: "Tokens out", value: SpendLedger.tokens(g.output))
            if let id = g.providerId, let m = g.model {
                let p = ledger.price(providerId: id, model: m, host: ledger.entries.last { $0.providerId == id }?.host)
                price("Price in, $ per 1M", p?.inputPerMillion) { ledger.setOverride(ModelPrice(inputPerMillion: $0, outputPerMillion: p?.outputPerMillion ?? 0), providerId: id, model: m) }
                price("Price out, $ per 1M", p?.outputPerMillion) { ledger.setOverride(ModelPrice(inputPerMillion: p?.inputPerMillion ?? 0, outputPerMillion: $0), providerId: id, model: m) }
                if ledger.override(providerId: id, model: m) != nil {
                    ActRow(title: "Use the OpenRouter price") { ledger.setOverride(nil, providerId: id, model: m) }
                }
            }
        }
    }

    private func price(_ title: String, _ now: Double?, save: @escaping (Double) -> Void) -> some View {
        TypedRow(title: title, value: now.map { String(format: "%g", $0) } ?? "", prompt: "0.00", keys: .decimalPad) { t in
            if let n = Self.number(t) { save(n) }
        }
    }

    private static func cost(_ g: SpendLedger.Group) -> String { g.unpriced > 0 && g.usd == 0 ? "No price" : SpendLedger.money(g.usd) }

    private static func replies(_ n: Int) -> String { "\(n) \(n == 1 ? "reply" : "replies")" }

    private static func number(_ s: String) -> Double? {
        Double(s.replacingOccurrences(of: ",", with: ".")).flatMap { $0 >= 0 ? $0 : nil }
    }
}

/// Two weeks of spending, a bar a day; tap or drag for a day's amount.
private struct DayBars: View {
    let days: [SpendLedger.DaySpend]
    @Binding var selected: Date?

    var body: some View {
        let pick = selected.flatMap { s in days.first { Calendar.current.isDate($0.day, inSameDayAs: s) } }
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Heading(title: "Last 14 days",
                    note: pick.map { "\($0.day.formatted(.dateTime.day().month(.abbreviated))), \(SpendLedger.money($0.usd))" })
            VStack(spacing: Theme.Space.s) {
                Chart(days) { d in
                    BarMark(x: .value("Day", d.day, unit: .day), y: .value("Spent", d.usd), width: .ratio(0.82))
                        .foregroundStyle(Theme.Palette.chart)
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                        .opacity(pick == nil || pick?.day == d.day ? 1 : 0.35)
                        .accessibilityLabel(Text(d.day.formatted(date: .abbreviated, time: .omitted)))
                        .accessibilityValue(Text(SpendLedger.money(d.usd)))
                }
                .chartXSelection(value: $selected)
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 120)
                HStack {
                    Text(days.first?.day.formatted(.dateTime.day().month(.abbreviated)) ?? "")
                    Spacer()
                    Text(days.last?.day.formatted(.dateTime.day().month(.abbreviated)) ?? "")
                }
                .font(Theme.Typography.label).foregroundStyle(Theme.Palette.textSecondary)
                .accessibilityHidden(true)
            }
        }
    }
}
