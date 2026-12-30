/*
 * ExamViews.swift — testing a new model. ExamView: which model takes it, next to which one, and
 * the questions, to look through and change. ExamRoundView: two answers side by side without
 * saying whose is whose, one question after another; it can be left and gone on with, and who
 * won is only said at the end. The asking is ExamStore.swift.
 */

import SwiftUI
import HubKit

struct ExamView: View {
    @Environment(AppRouter.self) private var router
    @Environment(ProviderStore.self) private var providers
    @State private var store = ExamStore.shared
    @State private var picking: Slot?
    /// what "Start" is for, while it asks
    @State private var sure: When?
    @State private var asking = false
    @State private var added = ""
    @State private var deleting: UUID?
    @FocusState private var typing: UUID?

    private enum Slot: String, Identifiable { case new, old; var id: String { rawValue } }
    private enum When { case now, tonight }

    var body: some View {
        page
            .sheet(item: $picking) { ModelsSheet(selection: chosen($0)) }
            .alert("Your question", isPresented: $asking) {
                TextField("Question", text: $added)
                Button("Add") { store.add(added); added = "" }
                Button("Cancel", role: .cancel) { added = "" }
            }
            .confirmationDialog(store.plan?.text ?? "", isPresented: isSure, titleVisibility: .visible, presenting: sure) { when in
                Button("Start") { store.begin(now: when == .now) }
            }
            .confirmationDialog("Delete this test?", isPresented: isDeleting, titleVisibility: .visible, presenting: deleting) { id in
                Button("Delete", role: .destructive) { withAnimation(Theme.Motion.pane) { store.delete(id) } }
            }
    }

    private var isSure: Binding<Bool> { Binding(get: { sure != nil }, set: { if !$0 { sure = nil } }) }
    private var isDeleting: Binding<Bool> { Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }) }
    private func chosen(_ slot: Slot) -> Binding<ModelRef?> {
        switch slot {
        case .new: return Binding(get: { store.new }, set: { store.new = $0 })
        case .old: return Binding(get: { store.against }, set: { store.old = $0 })
        }
    }

    private var page: some View {
        SettingsPage(title: AppPlace.exam.name) {
            if !store.book.rounds.isEmpty { rounds }
            models
            questions
        }
        .pageFoot(fades: true) {
            foot.padding(.horizontal, Theme.Space.askBox).padding(.top, Theme.Space.m).readableOffFold(margin: Theme.Space.askBox)
        }
        .task {
            if providers.localModels.isEmpty { await providers.refreshLocalModels() }
            if store.new == nil { store.new = store.untried }
            if store.book.questions.isEmpty { await store.pick() }
        }
    }

    // MARK: the exams

    private var rounds: some View {
        RowGroup(title: "Tests") {
            ForEach(store.book.rounds) { r in
                HStack(spacing: 0) {
                    GoRow(title: r.newName, value: r.line) { router.push(.examRound(r.id)) }
                    MoreMenu(of: r.newName) { drop(r) }.padding(.trailing, Theme.Space.xs)
                }
                .contextMenu { drop(r) }
            }
        }
    }

    private func drop(_ r: ExamRound) -> some View { Button("Delete", systemImage: "trash", role: .destructive) { deleting = r.id } }

    // MARK: a new one

    private var models: some View {
        RowGroup {
            GoRow(title: "Model", value: store.new.map { store.name($0) } ?? "Pick") { picking = .new }
            GoRow(title: "Against", value: store.against.map { store.name($0) } ?? "Pick") { picking = .old }
        }
    }

    private var questions: some View {
        RowGroup(title: "Questions") {
            ForEach(store.book.questions) { q in
                ExamQuestionRow(question: q, typing: $typing, change: { store.change(q.id, to: $0) }, remove: { withAnimation(Theme.Motion.pane) { store.remove(q.id) } })
            }
            if store.isPicking { ProgressRow(text: "Looking through your chats").frame(maxWidth: .infinity, minHeight: RowSpace.height) }
            ActRow(title: "Write one", symbol: "plus") { asking = true }
            if store.book.questions.count < Exam.count, !store.isPicking {
                ActRow(title: "Pick from my chats", symbol: "bubble.left.and.text.bubble.right") {
                    Task {
                        let had = store.book.questions.count
                        await store.pick()
                        if store.book.questions.count == had { AskStage.shared.say("No others found") }
                    }
                }
            }
        }
        .animation(Theme.Motion.pane, value: store.book.questions)
    }

    // MARK: the buttons

    @ViewBuilder private var foot: some View {
        if typing != nil {
            Button("Done") { typing = nil }.buttonStyle(.wideMain)
        } else {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                if let why { Text(why).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).padding(.horizontal, Theme.Space.m) }
                HStack(spacing: Theme.Space.m) {
                    if store.isWork { Button("Start tonight") { start(.tonight) }.buttonStyle(.wideQuiet) }
                    Button(now) { start(.now) }.buttonStyle(.wideMain)
                }
                .disabled(!ready)
            }
        }
    }

    private var ready: Bool { store.new != nil && store.against != nil && store.asks.count >= Exam.least }

    /// Why it can't start.
    private var why: String? {
        guard store.new != nil, store.against != nil, !store.isPicking, store.asks.count < Exam.least else { return nil }
        return store.leaves && store.book.questions.count >= Exam.least ? "Too few questions that may leave your phone" : "At least \(Exam.least) questions"
    }

    /// "Start now, 25 min", "Start now, about 5¢"
    private var now: String {
        guard ready else { return "Start now" }
        if let p = store.plan { return p.cost.map { "Start now, \(SendPlan.money($0))" } ?? "Start now" }
        return store.seconds.map { "Start now, \(NightPlan.length($0))" } ?? "Start now"
    }

    private func start(_ when: When) {
        if store.plan != nil { sure = when } else { store.begin(now: when == .now) }
    }
}

/// A question: tap to change it, the cross to take it out.
private struct ExamQuestionRow: View {
    let question: ExamQuestion
    let typing: FocusState<UUID?>.Binding
    let change: (String) -> Void
    let remove: () -> Void
    @State private var text: String

    init(question: ExamQuestion, typing: FocusState<UUID?>.Binding, change: @escaping (String) -> Void, remove: @escaping () -> Void) {
        self.question = question
        self.typing = typing
        self.change = change
        self.remove = remove
        _text = State(initialValue: question.text)
    }

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            TextField("Question", text: $text, axis: .vertical)
                .lineLimit(1...8)
                .foregroundStyle(Theme.Palette.text)
                .focused(typing, equals: question.id)
            if question.stays {
                Image(systemName: "iphone").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.Palette.textSecondary)
                    .accessibilityLabel("Stays on your phone")
            }
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.Palette.textSecondary)
                    .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("Take out")
        }
        .font(Theme.Typography.body)
        .padding(.leading, RowSpace.side).padding(.trailing, Theme.Space.xs).padding(.vertical, Theme.Space.s)
        .frame(minHeight: RowSpace.height)
        .onChange(of: typing.wrappedValue == question.id) { _, on in if !on { keep() } }
        .onDisappear(perform: keep)   // the page was left while it was being changed
    }

    private func keep() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { text = question.text } else if t != question.text { change(t) }
    }
}

// MARK: - one exam

struct ExamRoundView: View {
    let id: UUID
    @Environment(AppRouter.self) private var router
    @Environment(ProviderStore.self) private var providers
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.fold) private var fold
    @Environment(\.foldStage) private var pages
    @State private var store = ExamStore.shared
    @State private var tonight = Tonight.shared
    /// the last one that was judged, to take back
    @State private var last: UUID?
    @State private var deleting = false
    /// going on costs something: asked first
    @State private var sure = false

    private var wide: Bool { width == .regular }
    private var round: ExamRound? { store.round(id) }
    private var job: NightJob? { tonight.job(exam: id) }
    private var isAnswering: Bool { job != nil && job?.id == tonight.current }

    var body: some View {
        page
            .softTop()
            .screenBackground()
            .navigationTitle(AppPlace.exam.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { if round != nil { ToolbarItem(placement: .topBarTrailing) { menu } } }
            .confirmationDialog("Delete this test?", isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete", role: .destructive, action: delete)
            }
            .confirmationDialog(round.flatMap { store.plan($0) }?.text ?? "", isPresented: $sure, titleVisibility: .visible) {
                Button("Go on") { tonight.examine(id, now: true) }
            }
            .onChange(of: job?.state, initial: true) { if let j = job, j.state == .done, j.seen != true { tonight.seen(j.id) } }
    }

    @ViewBuilder private var page: some View {
        if let r = round {
            if r.isDone { over(r) } else if let i = r.next { judging(r, r.pairs[i]) } else { waiting(r) }
        } else {
            NothingYet("This test was deleted")
        }
    }

    private func delete() {
        if router.path.last == .examRound(id) { router.path.removeLast() }
        store.delete(id)
    }

    private var menu: some View {
        MoreMenu(ground: .bar) {
            if let last, round?.isDone == false { Button("Take back", systemImage: "arrow.uturn.backward") { back(last) } }
            if let r = round, !r.isAnswered, !isAnswering, r.judged > 0 {
                Button("Leave out the rest", systemImage: "forward.end") { withAnimation(Theme.Motion.page) { store.leaveOut(id) } }
            }
            if let r = round, r.isDone, let ref = ExamStore.ref(r.new) { Button("Again", systemImage: "arrow.clockwise") { store.examine(ref) } }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = true }
        }
    }

    // MARK: being answered

    private func waiting(_ r: ExamRound) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            Text(r.newName).font(Theme.Typography.answerTitle).foregroundStyle(Theme.Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                ProgressLine(value: Double(r.answers) / Double(max(1, r.pairs.count * 2)))
                Text(status(r)).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
            }
            if let j = job, !isAnswering, case .failed(let why) = j.state { TroubleLine(text: why, trouble: nil, fix: nil) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.m)
        .readableWidth()
        .pageFoot { answering(r).padding(.horizontal, Theme.Space.askBox).padding(.top, Theme.Space.m).readableOffFold(margin: Theme.Space.askBox) }
    }

    private func status(_ r: ExamRound) -> String {
        if isAnswering { return tonight.waiting.map { BedsideView.words($0) } ?? tonight.doing ?? "Starting" }
        if let j = job, j.state == .waiting { return tonight.isRunning ? "Next" : "Tonight" }
        return r.line
    }

    /// Now, tonight, or stop.
    @ViewBuilder private func answering(_ r: ExamRound) -> some View {
        if isAnswering {
            if tonight.only != nil { Button("Stop") { tonight.stop() }.buttonStyle(.wideQuiet) }
        } else {
            HStack(spacing: Theme.Space.m) {
                // what costs something was agreed to once: later, each time again
                if job == nil, store.isWork(r), store.plan(r) == nil { Button("Start tonight") { tonight.examine(id, now: false) }.buttonStyle(.wideQuiet) }
                Button(r.answers == 0 ? "Start now" : "Go on") { if store.plan(r) == nil { tonight.examine(id, now: true) } else { sure = true } }.buttonStyle(.wideMain)
            }
        }
    }

    // MARK: judging

    private func judging(_ r: ExamRound, _ p: ExamRound.Pair) -> some View {
        GeometryReader { g in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        ProgressLine(value: Double(r.judged) / Double(max(1, r.pairs.count)))
                        Text("\(r.judged + 1) of \(r.pairs.count)").rolling(r.judged)
                            .font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                    }
                    .padding(.horizontal, Theme.Space.page)
                    VStack(alignment: .leading, spacing: Theme.Space.xl) {
                        Text(p.question.text).font(Theme.Typography.answerTitle).foregroundStyle(Theme.Palette.text)
                            .lineLimit(8).padding(.horizontal, Theme.Space.page)
                            .accessibilityAddTraits(.isHeader)
                        cards(p, g.size.width, g.sees(fold, on: pages))
                    }
                    .id(p.id)
                    .transition(.opacity.combined(with: .offset(x: Theme.Space.turn)))
                }
                .padding(.top, Theme.Space.s).padding(.bottom, Theme.Space.xxl)
            }
        }
        .pageFoot(fades: true) {
            HStack(spacing: Theme.Space.m) {
                Button("A") { judge(p, .left) }.accessibilityLabel("A is better")
                Button("Same") { judge(p, .same) }
                Button("B") { judge(p, .right) }.accessibilityLabel("B is better")
            }
            .buttonStyle(.wideQuiet)
            .padding(.horizontal, Theme.Space.askBox).padding(.top, Theme.Space.m).readableOffFold(margin: Theme.Space.askBox)
        }
    }

    private func cards(_ p: ExamRound.Pair, _ page: CGFloat, _ fold: Fold) -> some View {
        let gap = Theme.Space.m, edge = wide ? Theme.Space.page : Theme.Space.xl
        let each = wide ? (page - edge * 2 - gap) / 2 : min(312, (page * 0.86).rounded())
        // the Duo partly folded: one on each side, as in Compare
        let halves = fold.way == .book ? fold.sides(of: CGRect(x: edge, y: 0, width: page - edge * 2, height: 1)) : nil
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: halves == nil ? gap : fold.frame.width) {
                ExamCard(name: "A", text: p.left?.text ?? "").frame(width: halves?.first.width ?? max(200, each))
                ExamCard(name: "B", text: p.right?.text ?? "").frame(width: halves?.second.width ?? max(200, each))
            }
            .fixedSize(horizontal: false, vertical: true)
            .scrollTargetLayout()
            .padding(.horizontal, edge)
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollDisabled(wide)
        .scrollClipDisabled()
        .slidesItself()
        .movesWithFold(halves)
    }

    private func judge(_ p: ExamRound.Pair, _ side: ExamRound.Side) {
        Feel.tick()
        last = p.id
        withAnimation(Theme.Motion.page) { store.judge(id, p.id, side) }
        if store.round(id)?.isDone == true { Feel.done() }
    }

    private func back(_ question: UUID) {
        last = nil
        withAnimation(Theme.Motion.page) { store.reopen(id, question) }
    }

    // MARK: who won

    private func over(_ r: ExamRound) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text(r.result ?? "").font(Theme.Typography.heroSmall).monospacedDigit().foregroundStyle(Theme.Palette.text)
                    Text(r.newName).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.textSecondary)
                }
                .padding(.leading, Theme.Space.s)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(r.newName) won \(r.result ?? "")")
                RowGroup {
                    RowLine(title: r.newName, value: "\(r.count(.new))")
                    RowLine(title: r.oldName, value: "\(r.count(.old))")
                    if r.count(.same) > 0 { RowLine(title: "Same", value: "\(r.count(.same))") }
                    if let s = r.speed { RowLine(title: "Speed", value: "\(ModelFit.formatSpeed(s)) tok/s") }
                }
                RowGroup(title: "Questions") {
                    ForEach(r.pairs) { p in ExamAnswersRow(round: r, pair: p) }
                }
            }
            .padding(.horizontal, Theme.Space.xl).padding(.vertical, Theme.Space.m)
            .readableWidth()
        }
        .pageFoot(fades: true) {
            HStack(spacing: Theme.Space.m) {
                if let ref = ExamStore.ref(r.new), ref != providers.defaultModel, store.isThere(ref) {
                    Button("Use for new chats") {
                        providers.defaultModel = ref
                        AskStage.shared.say("\(r.newName) is for new chats now")
                    }
                    .buttonStyle(.wideQuiet)
                }
                Button("Done") { if router.path.last == .examRound(id) { router.path.removeLast() } }.buttonStyle(.wideMain)
            }
            .padding(.horizontal, Theme.Space.askBox).padding(.top, Theme.Space.m).readableOffFold(margin: Theme.Space.askBox)
        }
    }
}

/// An answer, under its letter or its model's name.
private struct ExamCard: View {
    let name: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text(name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                .accessibilityAddTraits(.isHeader)
            MarkdownView(text: text).equatable()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Space.xl + 2).padding(.vertical, Theme.Space.l)
        .frame(maxWidth: .infinity, minHeight: 240, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.group + 2, style: .continuous))
    }
}

/// A question that was judged, with who won; it unfolds to both answers.
private struct ExamAnswersRow: View {
    let round: ExamRound
    let pair: ExamRound.Pair
    @State private var isOpen = false

    private var won: String {
        switch pair.won {
        case .new?: return round.newName
        case .old?: return round.oldName
        case .same?, nil: return "Same"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Button { withAnimation(Theme.Motion.grow) { isOpen.toggle() } } label: {
                HStack(spacing: Theme.Space.m) {
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        Text(pair.question.text).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).lineLimit(isOpen ? nil : 2)
                        Text(won).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: Theme.Space.m)
                    RowArrow(down: isOpen)
                }
                .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.m)
                .frame(minHeight: RowSpace.height)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowStyle())
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    answer(round.newName, pair.new)
                    answer(round.oldName, pair.old)
                }
                .padding(.horizontal, RowSpace.side).padding(.bottom, Theme.Space.l)
                .transition(.opacity.combined(with: .offset(y: -Theme.Space.m)))
            }
        }
        .clipped()
    }

    private func answer(_ name: String, _ a: ExamAnswer?) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text(name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
            if let a, !a.isNothing { MarkdownView(text: a.text).equatable() } else { Text("No answer").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
