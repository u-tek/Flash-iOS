/*
 * TonightView.swift — what the phone will do while you sleep: a list with a switch for each
 * job, how long it all takes, and Start, which opens the bedside clock (BedsideView). The
 * work itself is Tonight.swift. Layout only: the look comes from Theme / Components.
 */

import SwiftUI
import UniformTypeIdentifiers
import HubKit

struct TonightView: View {
    @Environment(AppRouter.self) private var router
    @State private var tonight = Tonight.shared
    @State private var bedside = ["bedside", "morning"].contains(UIDemo.scene)
    @State private var asking = false
    @State private var question = ""
    @State private var importing = false
    private let routines = RoutineDesk.shared
    @State private var facts: [UUID: Fact] = [:]

    /// What a row says about its job. Reading a long PDF for this takes a moment, so it's
    /// worked out once and off the main thread.
    private struct Fact { var line: String; var seconds: Double? }

    var body: some View {
        ScrollViewReader { page in
            list.onChange(of: routines.fresh) { _, id in
                guard let id else { return }
                Task { try? await Task.sleep(for: .milliseconds(120)); withAnimation(Theme.Motion.page) { page.scrollTo(id, anchor: .center) } }
            }
        }
        .onAppear { routines.set(up: AskStage.shared.model(for: .tonight)) }
        .onDisappear { routines.stopWriting() }
    }

    private var list: some View {
        List {
            header.listRowSeparator(.hidden).listRowBackground(Color.clear).listRowInsets(.horizontal, Theme.Space.page)
            ForEach(tonight.jobs) { j in
                row(j).pageRow(margin: Theme.Space.page)
                    .swipeActions {
                        if tonight.current != j.id {
                            Button("Remove", role: .destructive) { withAnimation(Theme.Motion.quick) { tonight.remove(j.id) } }
                        }
                    }
            }
            if tonight.jobs.isEmpty {
                ForEach(adds, id: \.title) { a in
                    Button(action: a.run) { Label(a.title, systemImage: a.symbol).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).frame(minHeight: Theme.Size.iconButton) }
                        .pageRow(margin: Theme.Space.page)
                }
            }
            Heading(title: "Routines").padding(.top, Theme.Space.xl)
                .listRowSeparator(.hidden, edges: .top).pageRow(margin: Theme.Space.page)
            RoutineRows()
        }
        .listStyle(.plain)
        .scrollDisabled(routines.holds)
        .scrollDismissesKeyboard(.interactively)
        .softTop()
        .readableWidth()
        .pageFoot { if routines.isWriting { Color.clear.frame(height: AskStage.shared.height) } else { footer } }
        .screenBackground()
        .navigationTitle(NavItem.tonight.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ForEach(adds, id: \.title) { a in Button(a.title, systemImage: a.symbol, action: a.run) }
                } label: { Image(systemName: "plus") }
                .accessibilityLabel("Add to tonight")
            }
        }
        .alert("What should it look into?", isPresented: $asking) {
            TextField("Your question", text: $question)
            Button("Add") {
                let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
                if !q.isEmpty { tonight.add(.research(q)) }
                question = ""
            }
            Button("Cancel", role: .cancel) { question = "" }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .plainText, .text], allowsMultipleSelection: true) { r in
            guard case .success(let urls) = r else { return }
            for u in urls { if let a = AttachmentStore.importFile(at: u) { tonight.add(.read(a)) } }
        }
        .fullScreenCover(isPresented: $bedside) { BedsideView() }
        .task(id: tonight.jobs.map(\.id)) { await work(out: tonight.jobs) }
    }

    private struct Add { let title: String; let symbol: String; let run: () -> Void }

    private var adds: [Add] {
        var out = [Add(title: "Research a question", symbol: "magnifyingglass", run: { asking = true }),
                   Add(title: "Read a book or PDF", symbol: "book", run: { importing = true })]
        if !tonight.jobs.contains(where: { $0.work == .learn && $0.state == .waiting }) {
            out.append(Add(title: "Learn how I write", symbol: "pencil.line", run: { tonight.add(.learn) }))
        }
        if let m = ExamStore.shared.untried {
            out.append(Add(title: "Examine \(ExamStore.shared.name(m))", symbol: "checklist", run: { ExamStore.shared.examine(m) }))
        }
        return out
    }

    // MARK: how long

    private var total: Double { tonight.planned.compactMap { facts[$0.id]?.seconds }.reduce(0, +) }

    private var header: some View {
        let left = tonight.isRunning ? total * (1 - tonight.progress) : total
        return VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            Text(headline(left)).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                .contentTransition(.numericText())
            LongTime(seconds: left)
        }
        .padding(.top, Theme.Space.s).padding(.bottom, Theme.Space.m)
        .animation(Theme.Motion.quick, value: left)
        .accessibilityElement(children: .combine)
    }

    private func headline(_ left: Double) -> String {
        if tonight.isRunning { return "Working, done by \(clock(Date().addingTimeInterval(left)))" }
        guard total > 0 else { return "Nothing chosen" }
        let start = NightPlan.start(from: Date())
        return "Start \(start.timeIntervalSinceNow < 60 ? "now" : "at \(clock(start))"), done by \(clock(start.addingTimeInterval(left)))"
    }

    // MARK: the jobs

    private func row(_ j: NightJob) -> some View {
        let done = j.state == .done
        return Group {
            if done {
                Button { open(j) } label: {
                    HStack(spacing: Theme.Space.l) {
                        words(j)
                        Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.Palette.good)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
            } else {
                Toggle(isOn: Binding(get: { j.isOn }, set: { tonight.set(j.id, on: $0) })) { words(j).opacity(j.isOn ? 1 : 0.62) }
                    .disabled(tonight.isRunning)
            }
        }
        .padding(.vertical, Theme.Space.s)
    }

    private func words(_ j: NightJob) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs + 1) {
            Text(Resume.name(j)).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(2)
            Text(line(j)).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary).lineLimit(3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ j: NightJob) -> String {
        if j.id == tonight.current { return tonight.doing ?? "Starting" }
        switch j.state {
        case .done: return j.finished.map { "Ready, \(clock($0))" } ?? "Ready"
        case .failed(let why): return why
        case .waiting: return facts[j.id]?.line ?? " "
        }
    }

    private func open(_ j: NightJob) {
        guard let page = NightResult.page(j) else { return }
        tonight.seen(j.id)
        router.push(page)
    }

    private func work(out jobs: [NightJob]) async {
        if UIDemo.isOn {
            let lines = [("Research, 2 h 58 min", 178.0), ("Read 214 pages, 1 h 36 min", 96), ("412 messages, 1 h 14 min", 74)]
            for (j, l) in zip(jobs, lines) { facts[j.id] = Fact(line: l.0, seconds: l.1 * 60) }
            return
        }
        for j in jobs where facts[j.id] == nil {
            var kind: String
            switch j.work {
            case .research: kind = "Research"
            case .read(let a):
                let b = await Task.detached { BookShelf.book(a) }.value
                guard let b else { facts[j.id] = Fact(line: "No text to read"); continue }
                kind = b.hasPages ? "Read \(b.pages) page\(b.pages == 1 ? "" : "s")" : "Read"
            case .learn:
                if let why = MyStyle.shared.cannot { facts[j.id] = Fact(line: why); continue }
                kind = "\(MyStyle.shared.samples().count) messages"
            case .exam(let id):
                guard let r = ExamStore.shared.round(id) else { facts[j.id] = Fact(line: "This exam was deleted"); continue }
                kind = "\(r.pairs.count * 2 - r.answers) answers"
            }
            if let s = tonight.seconds(j) { facts[j.id] = Fact(line: "\(kind), \(NightPlan.length(s))", seconds: s) }
            else { facts[j.id] = Fact(line: "Needs a model on this phone") }
        }
    }

    private func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    // MARK: start

    private var footer: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m + 2) {
            if !PhoneState.now.charging, !UIDemo.isOn {
                Text("Plug in to start").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                    .padding(.horizontal, Theme.Space.m + 2)
            }
            Button { tonight.start(); bedside = true } label: {
                Label(tonight.isRunning && tonight.only == nil ? "Bedside clock" : "Start", systemImage: "moon")
            }
            .buttonStyle(.wideMain)
            .disabled(!tonight.isRunning && total == 0)
        }
        .padding(.horizontal, Theme.Space.askBox).padding(.top, Theme.Space.xxl)
        .readableOffFold(margin: Theme.Space.askBox)
        .background(alignment: .bottom) {
            LinearGradient(colors: [Theme.Palette.background.opacity(0), Theme.Palette.background, Theme.Palette.background], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)
        }
    }
}

/// "4 h 34 min" with large thin figures and small units.
struct LongTime: View {
    let seconds: Double
    var body: some View {
        let m = Int((seconds.isFinite ? seconds : 0) / 60 + 0.5)
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if m >= 60 { part("\(m / 60)", "h").padding(.trailing, Theme.Space.l) }
            part(m >= 60 ? String(format: "%02d", m % 60) : "\(m)", "min")
        }
        .lineLimit(1).minimumScaleFactor(0.6)
    }

    private func part(_ n: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            Text(n).font(Theme.Typography.nightTotal).tracking(-2).rolling(n)
            Text(unit).font(Theme.Typography.nightUnit)
        }
        .foregroundStyle(Theme.Palette.text)
    }
}

/// Where a finished job's result is.
@MainActor
enum NightResult {
    static func page(_ j: NightJob) -> AppPage? {
        switch j.work {
        case .research: return j.chat.flatMap { HubServices.shared.store.conversation($0) == nil ? nil : .chat($0) }
        case .learn: return .style
        case .exam(let id): return ExamStore.shared.round(id) == nil ? nil : .examRound(id)
        case .read(let a):
            // a new chat with the book in its box, ready for a question
            let s = HubServices.shared
            let id = s.store.create(model: s.providers.resolvedDefault(), toolsEnabled: false)
            s.router.attachmentsForChat[id] = [a]
            return .chat(id)
        }
    }

    /// "Report ready, 14 quotes checked"
    static func line(_ j: NightJob) -> String {
        switch j.work {
        case .research:
            let id = j.chat.flatMap { HubServices.shared.store.conversation($0)?.messages.last { $0.research != nil }?.research }
            guard let r = id.flatMap({ ResearchFiles.report($0) }) else { return "Report ready" }
            let n = Report(r.job).checked
            return "Report ready, \(n) quote\(n == 1 ? "" : "s") checked"
        case .read: return "Read, ask it anything"
        case .learn: return "Learned, try it"
        case .exam: return "Ready to judge"
        }
    }
}
