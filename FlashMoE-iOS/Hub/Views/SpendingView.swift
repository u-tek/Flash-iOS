/*
 * SpendingView.swift — what the cloud API keys cost: this month or last, all accounts or
 * one (tap its ring), day by day, with a monthly budget. Prices and the budget are further
 * down. Styling comes from Theme / Components.
 */

import SwiftUI
import Charts
import HubKit

struct SpendingView: View {
    @State private var ledger = SpendLedger.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.roomForSources) private var beside
    @State private var month = 0
    /// one account only (a tap on its ring); nil = all
    @State private var account: UUID?
    @State private var budgetText = ""
    @State private var budgetEdited = false
    @FocusState private var typingBudget: Bool
    @State private var day: Date?
    @State private var editing: SpendLedger.Group?
    @State private var confirmReset = false
    @State private var railSlot = BezelRailSlot()

    private var wide: Bool { sizeClass == .regular }

    var body: some View {
        let all = ledger.entries(in: SpendLedger.monthInterval(offset: month))
        let list = account == nil ? all : all.filter { $0.providerId == account }
        let accounts = ledger.byProvider(all)
        let paid = accounts.filter { $0.usd > 0 }
        let total = SpendLedger.totals(all).usd
        ScrollView {
            PageColumns {
                HStack(alignment: .top, spacing: Theme.Space.m) {
                    VStack(alignment: .leading, spacing: Theme.Space.xl) {
                        Picker("Month", selection: $month) {
                            Text("This month").tag(0)
                            Text("Last month").tag(-1)
                        }
                        .pickerStyle(.segmented)
                        amount(list, title: accounts.first { $0.providerId == account }?.title ?? "All accounts")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !wide, total > 0 { BezelRailSpace(slot: railSlot) { rings(paid, total: total) } }
                }
                .bezelRailRow(railSlot)
                if wide, total > 0 {
                    HStack(alignment: .top, spacing: Theme.Space.xxxl) { rings(paid, total: total) }
                }
            } second: {
                if !ledger.entries.isEmpty { days }
                if !accounts.isEmpty { accountRows(accounts) }
                more(list)
            }
            .environment(\.horizontalSizeClass, beside ? UserInterfaceSizeClass.compact : sizeClass)   // half the phone: one column
            .padding(.horizontal, Theme.Space.page)
            .padding(.top, Theme.Space.m)
            .padding(.bottom, Theme.Space.xxxl)
            .readableWidth(wide ? 1000 : Theme.Size.readableWidth)
        }
        .softTop()
        .modifier(LeadsToSetting())
        .scrollDismissesKeyboard(.interactively)
        .modifier(RailWhenNarrow(slot: railSlot, wide: wide) { if total > 0 { rings(paid, total: total) } })
        .screenBackground()
        .navigationTitle(SettingEntry.Page.spending.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { budgetText = ledger.monthlyBudget.map { String(format: "%g", $0) } ?? "" }
        .onChange(of: month) { day = nil; if account != nil, !ledger.entries(in: SpendLedger.monthInterval(offset: month)).contains(where: { $0.providerId == account }) { account = nil } }
        .onDisappear { budgetDone() }
        .task { await ledger.refreshPrices() }
        .sheet(item: $editing) { PriceEditor(group: $0) }
        .confirmationDialog("Clear the spending history?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { ledger.reset() }
        }
    }

    // MARK: pieces

    /// The month's total, and how far it is into the budget.
    private func amount(_ list: [SpendEntry], title: String) -> some View {
        let usd = SpendLedger.totals(list).usd
        let budget = month == 0 ? ledger.monthlyBudget : nil
        let replies = "\(list.count) \(list.count == 1 ? "reply" : "replies")"
        return VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(title).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
            Text(SpendLedger.money(usd)).font(Theme.Typography.hero).tracking(-2)
                .foregroundStyle(Theme.Palette.text)
                .lineLimit(1).minimumScaleFactor(0.5)
                .rolling(usd)
            if let budget, budget > 0 {
                ProgressLine(value: min(1, usd / budget), color: usd >= budget ? Theme.Palette.danger : Theme.Palette.text)
                    .padding(.vertical, Theme.Space.s)
                Text("of \(Self.short(budget)), \(replies)")
                    .font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
            } else {
                Text(replies).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Up to four accounts' shares of the month, biggest first. Tap one to see only it.
    @ViewBuilder private func rings(_ shares: [SpendLedger.Group], total: Double) -> some View {
        ForEach(shares.sorted { $0.usd > $1.usd }.prefix(4)) { g in
            RingGauge(fraction: g.usd / total, color: Self.shareColor(g, in: shares),
                      letters: Self.initials(g.title), label: g.title,
                      dimmed: account != nil && account != g.providerId, onPage: wide) {
                withAnimation(Theme.Motion.roll) { account = account == g.providerId ? nil : g.providerId }
            }
        }
    }

    private var days: some View {
        // the last two weeks of the month that's shown
        let end = month == 0 ? Date() : SpendLedger.monthInterval(offset: month).end.addingTimeInterval(-3600)
        return DayBars(days: ledger.daily(days: 14, until: end, account: account), selected: $day)
    }

    private func accountRows(_ accounts: [SpendLedger.Group]) -> some View {
        VStack(spacing: 0) {
            ForEach(accounts) { g in
                Button { withAnimation(Theme.Motion.roll) { account = account == g.providerId ? nil : g.providerId } } label: {
                    PageRow(title: g.title, detail: "\(g.replies) \(g.replies == 1 ? "reply" : "replies")",
                            value: g.unpriced > 0 && g.usd == 0 ? "No price" : SpendLedger.money(g.usd))
                }
                .buttonStyle(.press)
                .opacity(account == nil || account == g.providerId ? 1 : 0.45)
            }
        }
    }

    /// The models behind the total, the budget and where the prices come from.
    private func more(_ list: [SpendEntry]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxl) {
            let models = ledger.byModel(list)
            if !models.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    Heading(title: "Models")
                    VStack(spacing: 0) {
                        ForEach(models) { g in
                            Button { editing = g } label: {
                                PageRow(title: g.title,
                                        detail: "\(SpendLedger.tokens(g.input)) tokens in, \(g.reused > 0 ? SpendLedger.tokens(g.reused) + " reused, " : "")\(SpendLedger.tokens(g.output)) out",
                                        value: g.unpriced > 0 && g.usd == 0 ? "No price" : SpendLedger.money(g.usd))
                            }
                            .buttonStyle(.press)
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                Heading(title: "Monthly budget")
                HStack(spacing: Theme.Space.s) {
                    Text("$").foregroundStyle(Theme.Palette.textSecondary)
                    TextField("No budget", text: $budgetText).keyboardType(.decimalPad).focused($typingBudget)
                }
                .font(Theme.Typography.body)
                .fieldStyle()
                .onChange(of: budgetText) { _, v in
                    guard typingBudget else { return }   // filled in when the page opens: not an edit
                    let n = Double(v.replacingOccurrences(of: ",", with: "."))
                    ledger.monthlyBudget = (n ?? 0) > 0 ? n : nil
                    budgetEdited = true
                }
                .onChange(of: typingBudget) { _, typing in if !typing { budgetDone() } }
            }
            .setting("spend.budget")
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                HStack {
                    Text(ledger.book.fetched.map { "Estimate, prices from \($0.formatted(.relative(presentation: .named)))" } ?? "Prices not loaded yet")
                        .font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                    Spacer()
                    Button(ledger.refreshing ? "Updating" : "Update") { Task { await ledger.refreshPrices(force: true) } }
                        .disabled(ledger.refreshing)
                }
                .setting("spend.prices")
                if let e = ledger.refreshError { ErrorNotice(text: e) }
                if !ledger.entries.isEmpty {
                    Button("Clear spending history", role: .destructive) { confirmReset = true }
                        .padding(.top, Theme.Space.s)
                        .setting("spend.clear")
                }
            }
        }
    }

    /// The keyboard went away (or the page did) after a new budget was typed.
    private func budgetDone() {
        guard budgetEdited else { return }
        budgetEdited = false
        ledger.askForBudgetAlerts()
    }

    /// "$10" rather than "$10.00".
    private static func short(_ v: Double) -> String {
        v == v.rounded() ? "$\(Int(v))" : SpendLedger.money(v)
    }
}

/// The rail at the screen edge on a phone; on the unfolded Duo that edge has the app's own
/// rail, so the page lays its rings out itself.
private struct RailWhenNarrow<R: View>: ViewModifier {
    let slot: BezelRailSlot
    let wide: Bool
    @ViewBuilder let rings: () -> R
    func body(content: Content) -> some View {
        if wide { content } else { content.bezelRail(slot, rail: rings) }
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
                SettingsGroup(title: group.title) {
                    LabeledContent("Input, $ per 1M tokens") {
                        TextField("0.00", text: $input).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Output, $ per 1M tokens") {
                        TextField("0.00", text: $output).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                }
                if let id = group.providerId, let m = group.model, ledger.override(providerId: id, model: m) != nil {
                    SettingsGroup {
                        Button("Use the OpenRouter price") {
                            ledger.setOverride(nil, providerId: id, model: m)
                            dismiss()
                        }
                    }
                }
            }
            .settingsPage()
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

    /// An account keeps its colour whatever its rank (ordered by name).
    static func shareColor(_ g: SpendLedger.Group, in all: [SpendLedger.Group]) -> Color {
        let palette = [Theme.Glows.ice.a, Theme.Glows.image.a, Theme.Glows.teal.a, Theme.Glows.reading.a,
                       Theme.Glows.ready.a, Theme.Glows.loading.a]
        let i = all.map(\.title).sorted().firstIndex(of: g.title) ?? 0
        return palette[i % palette.count]
    }
}
