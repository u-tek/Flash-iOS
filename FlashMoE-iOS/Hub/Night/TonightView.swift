/*
 * TonightView.swift — the Routines page: what the phone does by itself (a card each, RoutinesView),
 * and what it does tonight: the jobs, how long they take, and Start, which opens the bedside clock
 * (BedsideView). The work itself is Tonight.swift. On the open phone each has its half.
 */

import SwiftUI
import UniformTypeIdentifiers
import HubKit

struct TonightView: View {
    @Environment(AppRouter.self) private var router
    @State private var tonight = Tonight.shared
    @State private var bedside = false
    @State private var asking = false
    @State private var question = ""
    @State private var importing = false
    @State private var unfolded: Set<UUID> = []
    @State private var facts: [UUID: Fact] = [:]
    private let store = RoutineStore.shared
    private let routines = RoutineDesk.shared

    /// What a row says about its job. Reading a long PDF for this takes a moment, so it's
    /// worked out once and off the main thread.
    private struct Fact { var line: String; var seconds: Double? }

    var body: some View {
        ScrollViewReader { page in
            ScrollView {
                TwoSides(AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.xxl)), open: true, at: .top) { _ in mine } second: { _ in night }
                    .padding(.horizontal, Theme.Space.page).padding(.bottom, Theme.Space.xxxl)
            }
            .placeBar(.tonight) {
                Button { routines.write() } label: { Image(systemName: "plus") }.accessibilityLabel("New routine")
            }
            .onChange(of: routines.fresh) { _, id in
                guard let id else { return }
                Task { try? await Task.sleep(for: .milliseconds(120)); withAnimation(Theme.Motion.page) { page.scrollTo(id, anchor: .center) } }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .softTop()
        .roomForAskBox(routines.isWriting)
        .screenBackground()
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
        .onAppear {
            routines.set(up: AskStage.shared.model(for: .tonight))
            unfolded = Set(tonight.jobs.filter { $0.state == .done && $0.seen != true }.map(\.id))
        }
        .onDisappear { routines.stopWriting() }
    }

    private var mine: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            PlaceHead(place: .tonight) {
                Button("New routine", systemImage: "plus") { routines.write() }.buttonStyle(.pillMain)
            }
            ForEach(store.routines) { RoutineCard(routine: $0).id($0.id) }
        }
    }

    // MARK: tonight

    private var night: some View {
        let total = tonight.planned.compactMap { facts[$0.id]?.seconds }.reduce(0, +)
        return VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack(spacing: Theme.Space.m) {
                GroupTitle("Tonight")
                if total > 0 {
                    Text(NightPlan.length(tonight.isRunning ? total * (1 - tonight.progress) : total))
                        .font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary).contentTransition(.numericText())
                }
                Spacer(minLength: 0)
                if tonight.isRunning || total > 0 {
                    Button(tonight.isRunning && tonight.only == nil ? "Bedside clock" : "Start", systemImage: "play.fill") { tonight.start(); bedside = true }
                        .buttonStyle(.pillQuiet)
                }
            }
            .frame(minHeight: Theme.Size.iconButton)
            RowGroup {
                ForEach(tonight.jobs) { job($0) }
                add
            }
        }
    }

    private var add: some View {
        Menu {
            Button("Research a question", systemImage: "magnifyingglass") { asking = true }
            Button("Read a book or PDF", systemImage: "book") { importing = true }
            Button("Test a new model", systemImage: "checklist") { router.push(.exam) }
            if !tonight.jobs.contains(where: { $0.work == .learn && $0.state == .waiting }) {
                Button("Write like me", systemImage: "pencil.line") { tonight.add(.learn) }
            }
        } label: {
            Label("Add", systemImage: "plus").font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                .padding(.horizontal, RowSpace.side)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: RowSpace.height, alignment: .leading)
                .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(RowStyle())
    }

    private func job(_ j: NightJob) -> some View {
        let isOpen = unfolded.contains(j.id), isDone = j.state == .done
        return VStack(alignment: .leading, spacing: 0) {
            SwitchHead(name: Resume.name(j), line: line(j), isOpen: isOpen,
                       isOn: isDone ? nil : Binding(get: { j.isOn }, set: { tonight.set(j.id, on: $0) }), isLocked: tonight.isRunning) {
                withAnimation(Theme.Motion.grow) { if isOpen { unfolded.remove(j.id) } else { unfolded.insert(j.id) } }
            }
            if isOpen { does(j).buttonStyle(.pillQuiet).padding(.horizontal, RowSpace.side).padding(.bottom, Theme.Space.l) }
        }
    }

    private func does(_ j: NightJob) -> some View {
        Wrap(gap: Theme.Space.s) {
            if j.state == .done {
                Button("Open", systemImage: "arrow.up.forward") { open(j) }
            } else if j.id == tonight.current {
                if tonight.only != nil { Button("Stop", systemImage: "stop.fill") { tonight.stop() } }
            } else if !tonight.isRunning, facts[j.id]?.seconds != nil {
                Button("Start only this", systemImage: "play.fill") { tonight.set(j.id, on: true); tonight.start(only: [j.id]) }
            }
            if j.id != tonight.current {
                Button("Remove", systemImage: "trash", role: .destructive) { withAnimation(Theme.Motion.quick) { tonight.remove(j.id) } }
            }
        }
    }

    private func line(_ j: NightJob) -> String {
        if j.id == tonight.current { return tonight.doing ?? "Starting" }
        switch j.state {
        case .done: return "Ready" + (j.finished.map { ", " + $0.formatted(date: .omitted, time: .shortened) } ?? "")
        case .failed(let why): return why
        case .waiting: return facts[j.id]?.line ?? " "
        }
    }

    private func open(_ j: NightJob) {
        guard let page = NightResult.page(j) else { return }
        tonight.seen(j.id)
        router.push(page)
    }

    private static let noModel = "Needs a model on this phone"

    private func work(out jobs: [NightJob]) async {
        for j in jobs where facts[j.id] == nil {
            let kind: String
            switch j.work {
            case .research: kind = "Research"
            case .read(let a):
                let b = await Task.detached { BookShelf.book(a) }.value
                guard let b else { facts[j.id] = Fact(line: "No text to read"); continue }
                kind = b.hasPages ? "Read \(b.pages) page\(b.pages == 1 ? "" : "s")" : "Read"
            case .learn:
                let s = MyStyle.shared.stock()
                facts[j.id] = Fact(line: s.missing ?? s.seconds.map { "\(s.all) messages, \(NightPlan.length($0))" } ?? Self.noModel, seconds: s.seconds)
                continue
            case .exam(let id):
                guard let r = ExamStore.shared.round(id) else { facts[j.id] = Fact(line: "This test was deleted"); continue }
                kind = "\(r.pairs.count * 2 - r.answers) answers"
            }
            if let s = tonight.seconds(j) { facts[j.id] = Fact(line: "\(kind), \(NightPlan.length(s))", seconds: s) }
            else { facts[j.id] = Fact(line: Self.noModel) }
        }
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
        case .read: return "Read"
        case .learn: return "Learned"
        case .exam: return "Ready to judge"
        }
    }
}
