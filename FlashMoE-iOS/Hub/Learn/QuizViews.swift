/*
 * QuizViews.swift — a quiz, one question at a time: pick or write the answer, see whether it's
 * right with the sentence it stands in, and at the end the ones that come back. The same page
 * goes over everything that's back, from all quizzes (no id).
 */

import SwiftUI
import Observation
import HubKit

/// Once through some questions.
@MainActor @Observable
final class QuizRun {
    enum Step { case asking, checking, right, wrong
        /// no model could say: its owner does
        case yours
    }

    private(set) var spots: [QuizSpot]
    private(set) var at = 0
    private(set) var step = Step.asking
    /// The answers to pick from, in the order they're shown.
    private(set) var choices: [String] = []
    /// What was picked; nil: written, or not known.
    private(set) var picked: String?
    /// It was answered in words, which can be judged wrongly.
    private(set) var isWritten = false
    private(set) var results: [QuizSpot: Bool] = [:]
    /// What was known of the question before this answer: a changed verdict starts from there.
    @ObservationIgnored private var before = Recall()
    @ObservationIgnored private var marking: Task<Void, Never>?

    private var store: QuizStore { .shared }

    init(_ spots: [QuizSpot]) {
        self.spots = spots
        load()
    }

    var spot: QuizSpot? { spots.indices.contains(at) ? spots[at] : nil }
    var question: QuizQuestion? { spot.flatMap { s in store.question(s) } }
    var isOver: Bool { at >= spots.count }
    var isAnswered: Bool { step == .right || step == .wrong }
    var rights: Int { results.values.filter { $0 }.count }
    var missed: [QuizSpot] { spots.filter { results[$0] == false } }

    private func load() {
        // a quiz that was deleted meanwhile takes its questions with it
        while let s = spot, store.question(s) == nil { spots.remove(at: at) }
        step = .asking; picked = nil; isWritten = false
        guard let q = question else { choices = []; return }
        before = q.recall
        var r = SystemRandomNumberGenerator()
        choices = q.choices(using: &r)
    }

    func pick(_ choice: String) {
        guard step == .asking, let q = question else { return }
        picked = choice
        finish(choice == q.answer)
    }

    func write(_ said: String) {
        guard step == .asking, let q = question, let s = spot else { return }
        isWritten = true
        step = .checking
        marking = Task {
            let right = await store.mark(said, q, in: s.quiz)
            guard !Task.isCancelled, step == .checking else { return }
            withAnimation(Theme.Motion.pane) { if let right { finish(right) } else { step = .yours } }
        }
    }

    func giveUp() { if step == .asking { finish(false) } }

    /// The answer is shown instead of waiting for the model.
    func reveal() {
        guard step == .checking else { return }
        marking?.cancel()
        step = .yours
    }

    /// The first verdict, or another one.
    func finish(_ right: Bool) {
        guard let s = spot else { return }
        step = right ? .right : .wrong
        results[s] = right
        store.set(before.answered(right), at: s)
        if right { Feel.done() } else { Feel.stop() }
    }

    func next() {
        guard isAnswered else { return }
        at += 1
        load()
    }

    /// The missed ones once more, or all of them when none was.
    func again() {
        spots = missed.isEmpty ? spots : missed
        results = [:]
        at = 0
        load()
    }

    func leave() { marking?.cancel() }
}

struct QuizPage: View {
    /// nil: everything that's back
    let id: UUID?
    @Environment(AppRouter.self) private var router
    @State private var store = QuizStore.shared
    @State private var run: QuizRun?
    @State private var typed = ""
    @State private var deleting = false
    @State private var withFriend = false
    @Environment(\.hasHinge) private var hasHinge
    @AppStorage("quiz.words") private var inWords = false
    @FocusState private var writing: Bool

    var body: some View {
        page
            .softTop()
            .screenBackground()
            .navigationTitle(run?.isOver == true || id == nil ? "Quiz" : store.quiz(id)?.title ?? "Quiz")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { menu } }
            .confirmationDialog("Delete this quiz?", isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete", role: .destructive, action: delete)
            }
            .fullScreenCover(isPresented: $withFriend) { BackQuizPage(store.quiz(id)?.questions ?? []) }
            .onChange(of: store.quiz(id)?.questions.count, initial: true) { begin() }   // its questions may only now be there
            .onDisappear { run?.leave() }
    }

    @ViewBuilder private var page: some View {
        if let id, let m = store.making[id] {
            making(id, m)
        } else if let run, run.isOver, !run.results.isEmpty {
            over(run)
        } else if let run, let q = run.question {
            asking(run, q)
        } else if run == nil, let z = store.quiz(id), !z.questions.isEmpty {
            Color.clear   // it's about to begin
        } else {
            NothingYet(id == nil ? "Nothing to go over" : "This quiz was deleted")
        }
    }

    private func begin() {
        guard run == nil else { return }
        var spots: [QuizSpot] = []
        if let z = store.quiz(id) { spots = z.next().map { q in QuizSpot(quiz: z.id, question: q.id) } } else if id == nil { spots = Quizzes.due(store.quizzes) }
        guard !spots.isEmpty else { return }
        withAnimation(Theme.Motion.page) { run = QuizRun(spots) }
    }

    private func delete() {
        guard let id else { return }
        if router.path.last == .quiz(id) { router.path.removeLast() }
        store.delete(id)
    }

    private var menu: some View {
        Menu {
            if hasHinge, id != nil, run != nil { Button("Quiz a friend", systemImage: "person.wave.2") { withFriend = true } }
            Toggle("Answer in words", isOn: $inWords)
            Toggle(SettingsDesk.name(QuizStore.remindKey), isOn: Binding(get: { store.reminds }, set: { store.reminds = $0 }))
            if id != nil { Button("Delete", systemImage: "trash", role: .destructive) { deleting = true } }
        } label: { Image(systemName: "ellipsis") }
        .accessibilityLabel("More")
    }

    // MARK: being written

    private func making(_ id: UUID, _ m: QuizStore.Making) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            Text(m.title).font(Theme.Typography.answerTitle).foregroundStyle(Theme.Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            if let p = m.problem {
                TroubleLine(text: p, trouble: nil, fix: Fix(word: "Try again") { store.again(id) })
            } else {
                ProgressRow(text: "Writing the questions")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.m)
        .readableWidth()
    }

    // MARK: a question

    private func asking(_ run: QuizRun, _ q: QuizQuestion) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                place(run)
                VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                    Text(q.ask).font(Theme.Typography.answerTitle).foregroundStyle(Theme.Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if writes(run) { field } else { picks(run, q) }
                    if run.step == .checking { ProgressRow(text: "Checking") }
                    if run.isAnswered || run.step == .yours { verdict(run, q).transition(.opacity.combined(with: .offset(y: Theme.Space.l))) }
                }
                .id(q.id)
                .transition(.opacity.combined(with: .offset(x: Theme.Space.turn)))
            }
            .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.m)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .pageFoot {
            foot(run).padding(.horizontal, Theme.Space.askBox).padding(.top, Theme.Space.m).readableOffFold(margin: Theme.Space.askBox)
        }
    }

    /// Whether this one is answered in words: some have nothing to pick from.
    private func writes(_ run: QuizRun) -> Bool {
        if run.choices.isEmpty { return true }
        return run.step == .asking ? inWords : run.isWritten || run.picked == nil && inWords
    }

    private func place(_ run: QuizRun) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            ProgressLine(value: Double(run.at + (run.isAnswered ? 1 : 0)) / Double(max(1, run.spots.count)))
            HStack(spacing: Theme.Space.m) {
                Text("\(run.at + 1) of \(run.spots.count)").rolling(run.at)
                Spacer(minLength: 0)
                if id == nil, let title = run.spot.flatMap({ s in store.quiz(s.quiz)?.title }) { Text(title).lineLimit(1) }
            }
            .font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
        }
    }

    private var field: some View {
        TextField("Your answer", text: $typed)
            .font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
            .frame(minHeight: 30)
            .fieldStyle()
            .focused($writing)
            .submitLabel(.done)
            .onSubmit { if let run { check(run) } }
            .disabled(run?.step != .asking)
    }

    private func picks(_ run: QuizRun, _ q: QuizQuestion) -> some View {
        VStack(spacing: Theme.Space.m) {
            ForEach(run.choices, id: \.self) { c in
                Button { withAnimation(Theme.Motion.pane) { run.pick(c) } } label: { choice(run, q, c) }
                    .buttonStyle(.press)
                    .allowsHitTesting(run.step == .asking)
            }
        }
    }

    private func choice(_ run: QuizRun, _ q: QuizQuestion, _ c: String) -> some View {
        let isRight = run.isAnswered && c == q.answer, isWrong = run.isAnswered && c == run.picked && c != q.answer
        return HStack(spacing: Theme.Space.m) {
            Text(c).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.Space.m)
            if isRight || isWrong {
                Image(systemName: isRight ? "checkmark" : "xmark").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isRight ? Theme.Palette.good : Theme.Palette.danger)
                    .accessibilityLabel(isRight ? "Right" : "Wrong")
            }
        }
        .padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.m)
        .frame(maxWidth: .infinity, minHeight: Theme.Size.choiceRow, alignment: .leading)
        .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
        .opacity(run.isAnswered && !isRight && !isWrong ? 0.5 : 1)
        .contentShape(Rectangle())
    }

    private func verdict(_ run: QuizRun, _ q: QuizQuestion) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            switch run.step {
            case .right: StatusLine(text: "Right", color: Theme.Palette.good)
            case .wrong: StatusLine(text: "Wrong", color: Theme.Palette.danger)
            default: EmptyView()
            }
            if writes(run) {
                Text(q.answer).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).fixedSize(horizontal: false, vertical: true)
            }
            Text("“\(q.source)”").font(Theme.Typography.body).lineSpacing(Theme.Space.xxs)
                .foregroundStyle(Theme.Palette.text).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(Theme.Space.l)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
        }
    }

    // MARK: the buttons

    @ViewBuilder private func foot(_ run: QuizRun) -> some View {
        HStack(spacing: Theme.Space.m) {
            switch run.step {
            case .asking:
                Button("Don’t know") { writing = false; withAnimation(Theme.Motion.pane) { run.giveUp() } }.buttonStyle(.wideQuiet)
                if writes(run) {
                    Button("Check") { check(run) }.buttonStyle(.wideMain).disabled(answer.isEmpty)
                }
            case .checking:
                Button("Show the answer") { withAnimation(Theme.Motion.pane) { run.reveal() } }.buttonStyle(.wideQuiet)
            case .yours:
                Button("Wrong") { withAnimation(Theme.Motion.pane) { run.finish(false) } }.buttonStyle(.wideQuiet)
                Button("Right") { withAnimation(Theme.Motion.pane) { run.finish(true) } }.buttonStyle(.wideMain)
            case .right, .wrong:
                if run.isWritten {
                    Button(run.step == .right ? "I was wrong" : "I was right") { withAnimation(Theme.Motion.pane) { run.finish(run.step == .wrong) } }
                        .buttonStyle(.wideQuiet)
                }
                Button("Next") { next(run) }.buttonStyle(.wideMain)
            }
        }
    }

    private var answer: String { typed.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func check(_ run: QuizRun) {
        guard !answer.isEmpty else { return }
        writing = false
        withAnimation(Theme.Motion.pane) { run.write(answer) }
    }

    private func next(_ run: QuizRun) {
        typed = ""
        withAnimation(Theme.Motion.page) { run.next() }
    }

    // MARK: the end

    private func over(_ run: QuizRun) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                Text("\(run.rights) of \(run.spots.count)").font(Theme.Typography.heroSmall).monospacedDigit().foregroundStyle(Theme.Palette.text)
                    .accessibilityLabel("\(run.rights) of \(run.spots.count) right")
                if !run.missed.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        Heading(title: "Coming back")
                        ForEach(run.missed, id: \.self) { s in
                            if let q = store.question(s) { missed(q) }
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.m)
            .readableWidth()
        }
        .pageFoot {
            HStack(spacing: Theme.Space.m) {
                Button(run.missed.isEmpty ? "Again" : "Missed ones again") { typed = ""; withAnimation(Theme.Motion.page) { run.again() } }.buttonStyle(.wideQuiet)
                Button("Done") { if router.path.last == .quiz(id) { router.path.removeLast() } }.buttonStyle(.wideMain)
            }
            .padding(.horizontal, Theme.Space.askBox).padding(.top, Theme.Space.m).readableOffFold(margin: Theme.Space.askBox)
        }
    }

    private func missed(_ q: QuizQuestion) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Hairline().padding(.bottom, Theme.Space.s)
            Text(q.ask).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
            Text(q.answer).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}
