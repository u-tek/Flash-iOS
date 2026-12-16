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
    @State private var selectedDay: Date?
    @State private var editing: SpendLedger.Group?
    @State private var confirmReset = false

    var body: some View {
        let list = ledger.entries(in: SpendLedger.monthInterval(offset: month))
        let total = list.reduce(0) { $0 + ($1.usd ?? 0) }
        let unpriced = list.filter { $0.usd == nil }.count
        let budget = Double(budgetText.replacingOccurrences(of: ",", with: "."))
        Form {
            Section {
                Picker("Month", selection: $month) {
                    Text("This month").tag(0)
                    Text("Last month").tag(-1)
                }
                .pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text(SpendLedger.money(total)).font(Theme.Typography.figure).monospacedDigit()
                    Text("\(list.count) cloud replies · \(SpendLedger.tokens(list.reduce(0) { $0 + $1.input })) tokens in, \(SpendLedger.tokens(list.reduce(0) { $0 + $1.output })) out")
                        .font(Theme.Typography.meta).foregroundStyle(.secondary)
                    if month == 0, let budget, budget > 0 {
                        ProgressView(value: min(total, budget), total: budget)
                            .tint(total >= budget ? Theme.Palette.danger : Theme.Palette.accent)
                        Text("\(SpendLedger.money(total)) of your \(SpendLedger.money(budget)) budget")
                            .font(Theme.Typography.meta).foregroundStyle(.secondary)
                    }
                    if unpriced > 0 {
                        Text("\(unpriced) \(unpriced == 1 ? "reply has" : "replies have") no price yet. Tap the model below to set one.")
                            .font(Theme.Typography.meta).foregroundStyle(Theme.Palette.fitWarn)
                    }
                }
                .padding(.vertical, Theme.Space.xs)
            }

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
                    TextField("No budget", text: $budgetText).keyboardType(.decimalPad)
                }
                .onChange(of: budgetText) { _, v in
                    let n = Double(v.replacingOccurrences(of: ",", with: "."))
                    ledger.monthlyBudget = (n ?? 0) > 0 ? n : nil
                }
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
        .navigationTitle("Spending")
        .onAppear { budgetText = ledger.monthlyBudget.map { String(format: "%g", $0) } ?? "" }
        .task { await ledger.refreshPrices() }
        .sheet(item: $editing) { PriceEditor(group: $0) }
        .confirmationDialog("Clear the spending history?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { ledger.reset() }
        }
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
