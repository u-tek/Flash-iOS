/*
 * PromptBuilderView.swift — "Help me describe it": say what you want in a few words, tap an
 * answer to a few questions, and get a prompt to use, to change by saying how, or to edit.
 * The model that answers chats asks the questions, each made for the idea (PromptBuilder in
 * HubKit); without one, the app has its own.
 */

import SwiftUI
import Observation
import HubKit

@MainActor @Observable
final class PromptTalk: Identifiable {
    enum Step: Equatable { case idea, thinking, asking(Int), writing, done }

    nonisolated let id = UUID()
    let making: PromptBuilder.Making
    /// Only a model on the phone or the PC may read it.
    let isPrivate: Bool
    var idea = ""
    private(set) var step = Step.idea
    private(set) var questions: [PromptBuilder.Question] = []
    private(set) var answers: [PromptBuilder.Answer] = []
    var built = PromptBuilder.Built(prompt: "")
    /// It was put together without a model.
    private(set) var isPlain = false
    @ObservationIgnored private var task: Task<Void, Never>?

    init(_ making: PromptBuilder.Making, idea: String = "", isPrivate: Bool = false) { self.making = making; self.idea = idea; self.isPrivate = isPrivate }

    func begin() {
        guard !idea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        go(.thinking)
        let idea = idea, making = making, isPrivate = isPrivate
        run { [weak self] in
            let said = try? await Self.model(isPrivate: isPrivate).ask("What they want: \(idea)", system: PromptBuilder.asking(making), maxTokens: 420, lively: true)
            guard !Task.isCancelled, let self else { return }
            let q = said.map(PromptBuilder.questions) ?? []
            self.questions = q.count >= 2 ? q : PromptBuilder.usual(making)
            self.answers = []
            Feel.notch()
            self.go(.asking(0))
        }
    }

    /// Nil leaves it to the model.
    func answer(_ said: String?) {
        guard case .asking(let i) = step, questions.indices.contains(i) else { return }
        answers = Array(answers.prefix(i)) + [.init(ask: questions[i].ask, said: said)]
        if i + 1 < questions.count { go(.asking(i + 1)) } else { write() }
    }

    func back() {
        switch step {
        case .asking(let i) where i > 0: go(.asking(i - 1))
        case .done, .writing: stop(); questions.isEmpty ? go(.idea) : go(.asking(questions.count - 1))
        default: stop(); go(.idea)
        }
    }

    /// Enough was said: the rest is up to the model.
    func write(change: String? = nil) {
        let idea = idea, making = making, answers = answers, before = change == nil ? nil : built, isPrivate = isPrivate
        go(.writing)
        run { [weak self] in
            let said = try? await Self.model(isPrivate: isPrivate).ask(PromptBuilder.brief(idea, answers, change: change, before: before), system: PromptBuilder.writing(making), maxTokens: making == .song ? 900 : 420)
            guard !Task.isCancelled, let self else { return }
            if let b = said.flatMap({ PromptBuilder.read($0, for: making) }) { self.built = b; self.isPlain = false }
            else if let before { self.built = before; self.built.prompt += ", " + (change ?? "") }
            else { self.built = PromptBuilder.plain(idea, answers, for: making); self.isPlain = true }
            Feel.done()
            self.go(.done)
        }
    }

    func stop() { task?.cancel(); task = nil }

    private func go(_ s: Step) { withAnimation(Theme.Motion.page) { step = s } }
    private func run(_ work: @escaping @MainActor () async -> Void) { task?.cancel(); task = Task { await work() } }

    /// The one that answers chats; with Auto, one for an everyday question. What's private goes to
    /// one on the phone or the PC.
    static func model(isPrivate: Bool = false) throws -> OneShot {
        let hub = HubServices.shared
        let auto = AutoPick.shared.isOn ? AutoPick.shared.now("Help me describe something I want to have made", [], tools: false)?.ref : nil
        var picked = auto ?? hub.providers.resolvedDefault()
        if isPrivate, !(picked.map { JournalMind.isPrivate($0) } ?? false) { picked = JournalMind.shared.model }
        guard let ref = picked else { throw ProviderError(isPrivate ? "Needs a model on this phone or your PC" : "Pick a model first.") }
        if ref.providerId == ProviderStore.onDeviceId, hub.runner.isRunning { throw ProviderError("The model is busy with a chat.") }
        return OneShot(provider: try ProviderFactory.make(ref, providers: hub.providers, engine: hub.engine).provider, model: ref.model)
    }

    func demo(_ s: Step) {
        idea = "A fox in a library"
        questions = [.init("What is the fox doing?", ["Reading by candlelight", "Asleep on a shelf", "Stealing a book", "Looking straight at you"]),
                     .init("What should it look like?", ["An old photo", "An oil painting", "A paper cut-out"]), .init("When is it?", ["Late at night", "Early morning"])]
        answers = [.init(ask: questions[0].ask, said: "Reading by candlelight")]
        built = .init(prompt: "A red fox sits upright in a worn leather armchair, reading a thick book by the light of a single candle. Around it tall oak shelves disappear into the dark. Oil painting with visible brush strokes, warm amber light on its fur, deep brown shadows, seen from a few steps away at eye level.", shape: .classicTall)
        step = s
    }
}

struct PromptBuilderView: View {
    @State var talk: PromptTalk
    /// what the button that takes the prompt says
    var uses = "Use it"
    let onUse: (PromptBuilder.Built) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var own = ""
    @State private var change = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            head
            ScrollView {
                Group {
                    switch talk.step {
                    case .idea: idea
                    case .thinking: wait("Thinking of questions")
                    case .asking(let i): question(i).id(i)
                    case .writing: wait("Writing it")
                    case .done: done
                    }
                }
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.xl)
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 40)), removal: .opacity.combined(with: .offset(x: -40))))
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Theme.Palette.background)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            if talk.step == .idea { if talk.idea.isEmpty { typing = true } else { talk.begin() } }
        }
        .onDisappear { talk.stop() }
    }

    private var head: some View {
        HStack(spacing: Theme.Space.m) {
            if talk.step != .idea {
                Button { own = ""; talk.back() } label: { icon("chevron.backward") }.buttonStyle(.press).accessibilityLabel("Back")
            }
            if case .asking(let i) = talk.step {
                HStack(spacing: Theme.Space.xs + 2) {
                    ForEach(talk.questions.indices, id: \.self) { k in
                        Capsule().fill(k <= i ? Theme.Palette.text : Theme.Palette.surfaceStrong).frame(width: k == i ? 22 : 8, height: 8)
                    }
                }
                .animation(Theme.Motion.quick, value: i)
                .accessibilityElement(children: .ignore).accessibilityLabel("Question \(i + 1) of \(talk.questions.count)")
            }
            Spacer(minLength: 0)
            Button { dismiss() } label: { icon("xmark") }.buttonStyle(.press).accessibilityLabel("Close")
        }
        .padding(.horizontal, Theme.Space.l).padding(.top, Theme.Space.l)
        .frame(minHeight: Theme.Size.iconButton + Theme.Space.l)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 17)).foregroundStyle(Theme.Palette.text)
            .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Circle())
    }

    private func title(_ t: String) -> some View {
        Text(t).font(Theme.Typography.answerTitle).foregroundStyle(Theme.Palette.text).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }

    private func wait(_ t: String) -> some View {
        StatusLine(text: t, color: Theme.Glows.thinking.a).padding(.top, Theme.Space.l).frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: the steps

    private var idea: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            title("What do you want?")
            TextField(talk.making == .song ? "A song about the last train home" : "A fox in a library", text: $talk.idea, axis: .vertical)
                .lineLimit(2...6).fieldStyle().focused($typing)
            Button("Ask me about it") { typing = false; talk.begin() }.buttonStyle(.wideMain)
                .disabled(talk.idea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func question(_ i: Int) -> some View {
        let q = talk.questions[i], said = talk.answers.indices.contains(i) ? talk.answers[i].said : nil
        return VStack(alignment: .leading, spacing: Theme.Space.l) {
            title(q.ask).padding(.bottom, Theme.Space.s)
            ForEach(q.options, id: \.self) { o in
                Button { Feel.tick(); own = ""; talk.answer(o) } label: {
                    HStack {
                        Text(o).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).multilineTextAlignment(.leading)
                        Spacer(minLength: Theme.Space.m)
                        if o == said { Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.Palette.text) }
                    }
                    .padding(.horizontal, Theme.Space.xl).padding(.vertical, Theme.Space.m).frame(minHeight: 52)
                    .background(o == said ? Theme.Palette.selected : Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityAddTraits(o == said ? .isSelected : [])
            }
            HStack(spacing: Theme.Space.s) {
                TextField("Something else", text: $own).font(Theme.Typography.body).focused($typing).submitLabel(.next)
                    .onSubmit(sayOwn).padding(.horizontal, Theme.Space.xl).frame(minHeight: 52)
                    .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                if !own.isEmpty { Button("Next", action: sayOwn).buttonStyle(.pillMain).transition(.opacity) }
            }
            HStack(spacing: Theme.Space.m) {
                Button("You choose") { own = ""; talk.answer(nil) }.buttonStyle(.pillQuiet)
                if i > 0 { Button("That’s enough") { own = ""; talk.write() }.buttonStyle(.pillQuiet) }
            }
        }
        .animation(Theme.Motion.quick, value: own.isEmpty)
    }

    private func sayOwn() {
        let t = own.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        own = ""; typing = false
        talk.answer(t)
    }

    private var done: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            TextField("Prompt", text: $talk.built.prompt, axis: .vertical).lineLimit(3...14)
                .font(Theme.Typography.title).foregroundStyle(Theme.Palette.text).focused($typing)
            if !talk.built.lyrics.isEmpty {
                TextField("Words", text: $talk.built.lyrics, axis: .vertical).lineLimit(4...30).fieldStyle()
            }
            let facts = [talk.built.shape.map { "Shape \($0.rawValue)" }, talk.built.length.map { "\($0 / 60):\(String(format: "%02d", $0 % 60))" },
                         talk.built.leaveOut.isEmpty ? nil : "Without \(talk.built.leaveOut)"].compactMap { $0 }
            if !facts.isEmpty { Text(facts.joined(separator: "   ")).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
            if talk.isPlain { Text("Put together without a model").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
            HStack(spacing: Theme.Space.s) {
                TextField("Change something", text: $change).font(Theme.Typography.body).submitLabel(.go).onSubmit(changeIt)
                    .padding(.horizontal, Theme.Space.xl).frame(minHeight: 52)
                    .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                if !change.isEmpty { Button("Change", action: changeIt).buttonStyle(.pillMain).transition(.opacity) }
            }
            VStack(spacing: Theme.Space.m) {
                Button(uses) { Feel.tick(); onUse(talk.built); dismiss() }.buttonStyle(.wideMain)
                Button("Copy") { UIPasteboard.general.string = [talk.built.prompt, talk.built.lyrics].filter { !$0.isEmpty }.joined(separator: "\n\n"); Feel.tick() }.buttonStyle(.wideQuiet)
            }
        }
        .animation(Theme.Motion.quick, value: change.isEmpty)
    }

    private func changeIt() {
        let t = change.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        change = ""
        talk.write(change: t)
    }
}
