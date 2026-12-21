/*
 * SpendingView.swift — Settings → Spending: what the cloud API keys cost this month,
 * by account and by model, a 30-day chart and a monthly budget. Styling comes from
 * Theme / Components.
 */

import SwiftUI
import Charts
import HubKit

struct SpendingView: View {
    @State private var ledger = SpendLedger.shared
    @State private var month = 0
    @State private var budgetText = ""
    @State private var budgetEdited = false
    @FocusState private var typingBudget: Bool
    @State private var selectedDay: Date?
    @State private var editing: SpendLedger.Group?
    @State private var confirmReset = false
    @State private var railSlot = BezelRailSlot()

    var body: some View {
        let list = ledger.entries(in: SpendLedger.monthInterval(offset: month))
        let totals = SpendLedger.totals(list)
        let total = totals.usd
        let unpriced = list.filter { $0.usd == nil }.count
        let budget = Double(budgetText.replacingOccurrences(of: ",", with: "."))
        Form {
            // the month total in thin numbers, each account's share as rings on the rail at
            // the screen edge
            let shares = accountShares(list)
            Section {
                HStack(alignment: .top, spacing: Theme.Space.m) {
                    VStack(alignment: .leading, spacing: Theme.Space.l) {
                        Picker("Month", selection: $month) {
                            Text("This month").tag(0)
                            Text("Last month").tag(-1)
                        }
                        .pickerStyle(.segmented)
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text(SpendLedger.monthInterval(offset: month).start.formatted(.dateTime.month(.wide)))
                                .monoLabel()
                            Text(SpendLedger.money(total)).font(Theme.Typography.hero).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.5)
                            Text("\(list.count) cloud replies\n\(SpendLedger.tokens(totals.input)) tokens in, \(SpendLedger.tokens(totals.output)) out")
                                .font(Theme.Typography.meta).foregroundStyle(.secondary)
                        }
                        if month == 0, let budget, budget > 0 {
                            VStack(alignment: .leading, spacing: Theme.Space.s) {
                                GlowBar(value: min(1, total / budget),
                                        color: total >= budget ? Theme.Palette.danger : Theme.Palette.accent)
                                Text("of your \(SpendLedger.money(budget)) budget")
                                    .font(Theme.Typography.meta).foregroundStyle(.secondary)
                            }
                        }
                        if unpriced > 0 {
                            Text("\(unpriced) \(unpriced == 1 ? "reply has" : "replies have") no price yet. Tap the model below to set one.")
                                .font(Theme.Typography.meta).foregroundStyle(Theme.Palette.fitWarn)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if total > 0, !shares.isEmpty {
                        BezelRailSpace(slot: railSlot) { shareRings(shares, total: total) }
                    }
                }
                .bezelRailRow(railSlot)
                .padding(.vertical, Theme.Space.xs)
            }
            .listRowBackground(Color.clear)

            if month == 0 && !ledger.entries.isEmpty {
                Section("Last 30 days") { DailyChart(days: ledger.daily(), selected: $selectedDay) }
            }

            let accounts = ledger.byProvider(list)
            if !accounts.isEmpty {
                Section("By account") {
                    ForEach(accounts) { GroupRow(group: $0) }
                }
                Section {
                    ForEach(ledger.byModel(list)) { g in
                        Button { editing = g } label: { GroupRow(group: g) }.buttonStyle(.plain)
                    }
                } header: { Text("By model") } footer: { Text("Tap a model to type in its price yourself.") }
            }

            Section {
                HStack {
                    Text("$")
                    TextField("No budget", text: $budgetText).keyboardType(.decimalPad).focused($typingBudget)
                }
                .onChange(of: budgetText) { _, v in
                    guard typingBudget else { return }   // filled in when the page opens: not an edit
                    let n = Double(v.replacingOccurrences(of: ",", with: "."))
                    ledger.monthlyBudget = (n ?? 0) > 0 ? n : nil
                    budgetEdited = true
                }
                .onChange(of: typingBudget) { _, typing in if !typing { budgetDone() } }
            } header: { Text("Monthly budget") } footer: {
                Text("You get a notification at 80% and at 100% of it.")
            }

            Section {
                HStack {
                    if let f = ledger.book.fetched {
                        Text("Prices updated \(f.formatted(.relative(presentation: .named)))")
                    } else {
                        Text("Prices not loaded yet")
                    }
                    Spacer()
                    if ledger.refreshing { ProgressView() } else {
                        Button("Update") { Task { await ledger.refreshPrices(force: true) } }
                    }
                }
                if let e = ledger.refreshError { ErrorNotice(text: e) }
            } footer: {
                Text("Costs are estimates from token counts and OpenRouter's public price list (or the prices you set), so the provider's bill can differ a little, for example with cached prompts or discounts. Image generation and web-search fees aren't counted. On-device models and computers on your network are free.")
            }

            if !ledger.entries.isEmpty {
                Section {
                    Button("Clear spending history", role: .destructive) { confirmReset = true }
                }
            }
        }
        .bezelRail(railSlot) { if total > 0 { shareRings(accountShares(list), total: total) } }
        .screenBackground()
        .navigationTitle("Spending")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { budgetText = ledger.monthlyBudget.map { String(format: "%g", $0) } ?? "" }
        .onDisappear { budgetDone() }
        .task { await ledger.refreshPrices() }
        .sheet(item: $editing) { PriceEditor(group: $0) }
        .confirmationDialog("Clear the spending history?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { ledger.reset() }
        }
    }

    /// The keyboard went away (or the page did) after a new budget was typed.
    private func budgetDone() {
        guard budgetEdited else { return }
        budgetEdited = false
        ledger.askForBudgetAlerts()
    }
}

private struct GroupRow: View {
    let group: SpendLedger.Group
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text(group.title).lineLimit(1)
                Text([group.subtitle, "\(SpendLedger.tokens(group.input)) in · \(SpendLedger.tokens(group.output)) out"]
                        .compactMap { $0 }.joined(separator: " · "))
                    .font(Theme.Typography.meta).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if group.unpriced > 0 && group.usd == 0 {
                Text("No price").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.fitWarn)
            } else {
                Text(SpendLedger.money(group.usd)).monospacedDigit()
            }
        }
        .contentShape(Rectangle())
    }
}

/// Spend per day; tap or drag to read a day's amount.
private struct DailyChart: View {
    let days: [SpendLedger.DaySpend]
    @Binding var selected: Date?

    var body: some View {
        let pick = selected.flatMap { s in days.first { Calendar.current.isDate($0.day, inSameDayAs: s) } }
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(pick.map { "\($0.day.formatted(.dateTime.month(.abbreviated).day())): \(SpendLedger.money($0.usd))" }
                 ?? "Tap a day to see its cost")
                .font(Theme.Typography.meta).foregroundStyle(.secondary).monospacedDigit()
            Chart(days) { d in
                BarMark(x: .value("Day", d.day, unit: .day), y: .value("Spent", d.usd))
                    .foregroundStyle(Theme.Palette.chart)
                    .cornerRadius(3)
                    .opacity(pick == nil || pick?.day == d.day ? 1 : 0.35)
                    .accessibilityLabel(Text(d.day.formatted(date: .abbreviated, time: .omitted)))
                    .accessibilityValue(Text(SpendLedger.money(d.usd)))
            }
            .chartXSelection(value: $selected)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine().foregroundStyle(Theme.Palette.surface)
                    AxisValueLabel { if let n = v.as(Double.self) { Text(SpendLedger.money(n)) } }
                }
            }
            .frame(height: 150)
        }
        .padding(.vertical, Theme.Space.xs)
    }
}

/// Type in a model's price per million tokens.
private struct PriceEditor: View {
    let group: SpendLedger.Group
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var output = ""
    @State private var ledger = SpendLedger.shared

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Input, $ per 1M tokens") {
                        TextField("0.00", text: $input).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Output, $ per 1M tokens") {
                        TextField("0.00", text: $output).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                } header: { Text(group.title) } footer: {
                    Text("Find these on the provider's pricing page. The model's past replies are repriced too.")
                }
                if let id = group.providerId, let m = group.model, ledger.override(providerId: id, model: m) != nil {
                    Section {
                        Button("Use the OpenRouter price") {
                            ledger.setOverride(nil, providerId: id, model: m)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Price")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let id = group.providerId, let m = group.model, let i = num(input), let o = num(output) {
                            ledger.setOverride(ModelPrice(inputPerMillion: i, outputPerMillion: o), providerId: id, model: m)
                        }
                        dismiss()
                    }
                    .disabled(num(input) == nil || num(output) == nil)
                }
            }
            .onAppear {
                guard let id = group.providerId, let m = group.model else { return }
                let host = ledger.entries.last(where: { $0.providerId == id })?.host
                if let p = ledger.price(providerId: id, model: m, host: host) {
                    input = String(format: "%g", p.inputPerMillion)
                    output = String(format: "%g", p.outputPerMillion)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func num(_ s: String) -> Double? {
        Double(s.replacingOccurrences(of: ",", with: ".")).flatMap { $0 >= 0 ? $0 : nil }
    }
}

extension SpendingView {
    /// An account keeps its colour whatever its rank (ordered by name).
    private func accountShares(_ list: [SpendEntry]) -> [SpendLedger.Group] {
        ledger.byProvider(list).filter { $0.usd > 0 }
    }

    /// Up to four accounts' shares of the month, biggest first, for the rail.
    @ViewBuilder private func shareRings(_ shares: [SpendLedger.Group], total: Double) -> some View {
        ForEach(shares.sorted { $0.usd > $1.usd }.prefix(4)) { g in
            RingGauge(fraction: g.usd / total, color: Self.shareColor(g, in: shares),
                      letters: Self.initials(g.title), label: g.title)
        }
    }

    /// Two letters for a ring: "OpenAI" → OA, "OpenRouter" → OR, "Google Gemini" → GG,
    /// "Groq" → Gr.
    static func initials(_ name: String) -> String {
        var out = ""
        var previous: Character = " "
        for c in name {
            if out.isEmpty ? c.isLetter : (c.isUppercase || (previous == " " && c.isLetter)) { out.append(c) }
            if out.count == 2 { return out }
            previous = c
        }
        return String(name.prefix(2))
    }

    static func shareColor(_ g: SpendLedger.Group, in all: [SpendLedger.Group]) -> Color {
        let palette = [Theme.Glows.loading.a, Theme.Glows.ready.a, Theme.Glows.image.a, Theme.Glows.thinking.a,
                       Theme.Glows.search.b, Theme.Glows.reading.a]
        let i = all.map(\.title).sorted().firstIndex(of: g.title) ?? 0
        return palette[i % palette.count]
    }
}
