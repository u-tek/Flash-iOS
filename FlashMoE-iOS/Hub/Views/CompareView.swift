/*
 * CompareView.swift — the last question, answered by two or three models at once. It opens
 * from the model's name in a chat and starts by itself; each answer is a card with its time
 * and cost, "Keep" puts one into the chat, and the ask box asks all of them the next question.
 *
 * Each model sees the chat so far and what the chat's own tools found, without tools of its
 * own. Two models on one device answer one after the other. What's in a chat with a model on
 * the phone goes to a cloud model only when that one is picked by hand. A sealed chat's goes to none.
 */

import SwiftUI
import HubKit

@MainActor
@Observable
final class CompareSession {
    struct Column: Identifiable {
        enum State { case waiting, running, done }
        let id = UUID()
        var ref: ModelRef
        var label: String
        var state = State.waiting
        var reply: Message?
        var error: String?
        var began: Date?
        var seconds: Double?
        /// US dollars, when it's known
        var cost: Double?
    }

    let chat: UUID
    private(set) var question: Comparing.Question?
    private(set) var columns: [Column] = []
    static let most = 3
    /// What comes of reading the answers side by side.
    enum Judging: Equatable { case off, reading, failed(String), done(Verdict) }
    private(set) var judging = Judging.off
    @ObservationIgnored private var judge: Task<Void, Never>?
    var isRunning: Bool { columns.contains { $0.state != .done } }

    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var line: Task<Void, Never>?
    private var hub: HubServices { .shared }

    init(chat: UUID) { self.chat = chat }

    // one per chat, for as long as its page is open
    private static var all: [UUID: CompareSession] = [:]
    static func on(_ chat: UUID) -> CompareSession {
        if let s = all[chat] { return s }
        let s = CompareSession(chat: chat)
        all[chat] = s
        return s
    }
    static func close(_ chat: UUID) { all.removeValue(forKey: chat)?.stop() }

    /// Screenshot mode.
    func fill(_ q: Comparing.Question, _ all: [Column], _ v: Verdict) { question = q; columns = all; judging = .done(v) }

    // MARK: who answers

    private var current: ModelRef? { Seal.model(of: hub.store.conversation(chat)) }
    private func mayAsk(_ ref: ModelRef) -> Bool { Seal.may(hub.store.conversation(chat), ref) }
    private func place(_ ref: ModelRef) -> SendPlan.Place { WhereItGoes.place(of: ref, hub.providers) }

    /// Models that could answer too: the ones in use.
    var others: [ModelRef] {
        var all = WhereItGoes.models(current, hub.providers)
        let pc = PCLink.shared
        if pc.use, let r = pc.ref, !all.contains(where: pc.runs) { all.append(r) }
        return all.filter { r in !columns.contains { $0.ref == r } && mayAsk(r) }
    }

    /// Starts with the chat's last question, or with one that was typed but not sent.
    func begin(_ typed: String = "", _ files: [Attachment] = []) {
        guard columns.isEmpty, let conv = hub.store.conversation(chat), let first = current else { return }
        let isNew = !typed.isEmpty || !files.isEmpty
        question = isNew ? Comparing.Question(before: conv.messages, asked: .user(typed, attachments: files)) : Comparing.last(in: conv.messages)
        guard let q = question else { return }
        var own = Column(ref: first, label: hub.providers.label(first))
        if let r = q.reply, ModelTitle.short(r.modelLabel ?? "") == ModelTitle.short(own.label) {
            own.reply = r; own.state = .done
            own.cost = cost(r, first)
            if let t = r.tokensPerSecond, t > 0, let n = r.usage?.outputTokens, n > 0 { own.seconds = Double(n) / t }
        }
        columns = [own]
        let from = place(first)
        if let next = others.first(where: { Comparing.mayGo(from: from, to: place($0)) }) { add(next) }
        go()
    }

    func add(_ ref: ModelRef) {
        guard columns.count < Self.most, mayAsk(ref), !columns.contains(where: { $0.ref == ref }) else { return }
        columns.append(Column(ref: ref, label: hub.providers.label(ref)))
        unjudge()
        go()
    }

    // MARK: the verdict

    private func unjudge() { judge?.cancel(); judge = nil; judging = .off }

    /// Reads the answers side by side once they're all there. The chat's own model does it, or
    /// the next one that may see them: answers from the phone don't go to a cloud for this.
    func compareAnswers() {
        unjudge()
        let good = columns.filter { $0.reply?.saysNothing == false && $0.error == nil }
        guard let q = question?.asked.text, !isRunning, good.count == columns.count, good.count > 1 else { return }
        let places = good.map { place($0.ref) }
        guard let by = good.indices.first(where: { i in places.allSatisfy { Comparing.mayGo(from: $0, to: places[i]) } }) else { return }
        let answers = good.map { $0.reply?.text ?? "" }, ref = good[by].ref
        judging = .reading
        judge = Seal.work(chat) { [weak self] in
            do {
                guard let hub = self?.hub else { return }
                while hub.runner.isRunning, places[by] == .phone { try await Task.sleep(for: .seconds(1)) }
                let r = try ProviderFactory.make(ref, providers: hub.providers, engine: hub.engine)
                let said = try await OneShot(provider: r.provider, model: ref.model)
                    .ask(Verdict.prompt(question: q, answers: answers, limit: places[by] == .phone ? 7_000 : 24_000), system: Verdict.system, maxTokens: 420)
                guard !Task.isCancelled else { return }
                withAnimation(Theme.Motion.page) { self?.judging = Verdict(reading: said, count: answers.count).map { .done($0) } ?? .failed("Couldn’t tell the answers apart.") }
            } catch {
                if !Task.isCancelled { self?.judging = .failed(error.localizedDescription) }
            }
        }
    }

    /// Another model in a card's place.
    func change(_ id: UUID, to ref: ModelRef) {
        guard let i = columns.firstIndex(where: { $0.id == id }), mayAsk(ref), !columns.contains(where: { $0.ref == ref }) else { return }
        tasks.removeValue(forKey: id)?.cancel()
        columns[i] = Column(ref: ref, label: hub.providers.label(ref))
        unjudge()
        go()
    }

    /// The same question once more, for all of them.
    func againAll() {
        guard !isRunning else { return }
        columns.map(\.id).forEach(again)
    }

    func again(_ id: UUID) {
        unjudge()
        update(id) { $0.reply = nil; $0.error = nil; $0.seconds = nil; $0.cost = nil; $0.state = .waiting }
        go()
    }

    /// The next question, for all of them. It isn't in the chat until an answer is kept.
    func ask(_ text: String, _ files: [Attachment]) {
        guard let conv = hub.store.conversation(chat) else { return }
        stop()
        question = Comparing.Question(before: conv.messages, asked: .user(text, attachments: files))
        columns = columns.map { Column(ref: $0.ref, label: $0.label) }
        go()
    }

    func stop() {
        unjudge()
        line?.cancel(); line = nil
        tasks.values.forEach { $0.cancel() }
        tasks = [:]
        for i in columns.indices where columns[i].state != .done { columns[i].state = .done }
    }

    // MARK: answering

    /// Starts everyone whose device is free.
    private func go() {
        let lines = columns.map { Comparing.line(place($0.ref)) }
        let of = { (s: Column.State) in Set(self.columns.indices.filter { self.columns[$0].state == s }) }
        let phoneIsBusy = hub.runner.isRunning || PhoneWork.isTaken
        for i in Comparing.starting(lines, waiting: of(.waiting), running: of(.running)) where !(phoneIsBusy && lines[i] == "phone") { start(i) }
        guard phoneIsBusy, columns.contains(where: { $0.state == .waiting }), line == nil else { return }
        line = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.line = nil
            self?.go()
        }
    }

    private func start(_ i: Int) {
        guard let q = question, var plain = hub.store.conversation(chat) else { return }
        plain.toolsEnabled = false
        plain.messages = q.messages   // what's remembered and taught is picked by what's asked
        let id = columns[i].id, ref = columns[i].ref
        let resolved: ProviderFactory.Resolved
        do {
            guard mayAsk(ref), !plain.isDark else { throw ProviderError(Sealing.word) }
            resolved = try ProviderFactory.make(ref, providers: hub.providers, engine: hub.engine)
        } catch {
            columns[i].error = error.localizedDescription
            columns[i].state = .done
            Task { [weak self] in self?.go() }   // the next one on that device
            return
        }
        columns[i].label = resolved.label
        columns[i].state = .running
        columns[i].began = Date()
        let request = ChatRequest(model: ref.model, system: ChatRunner.systemPrompt(plain, for: ref), messages: q.messages, tools: [],
                                  maxTokens: UserDefaults.standard.object(forKey: HubSettings.maxTokensKey) as? Int,
                                  reasoning: HubSettings.reasoning)
        tasks[id] = Seal.work(chat) { [weak self] in
            let stream = Agent.run(provider: resolved.provider, request: request, tools: [], modelLabel: resolved.label,
                                   context: ToolContext(conversationId: UUID()), maxSteps: 1,
                                   saveImage: { data, mime in AttachmentStore.save(data, mimeType: mime, displayName: "Generated image") },
                                   approve: { _ in false })
            do {
                for try await ev in stream {
                    if case .messages(let produced) = ev, let last = produced.last { self?.update(id) { $0.reply = last } }
                }
            } catch is CancellationError {
                return
            } catch {
                self?.update(id) { $0.error = error.localizedDescription }
            }
            guard !Task.isCancelled, let self else { return }
            self.update(id) { c in
                c.state = .done
                c.seconds = c.began.map { Date().timeIntervalSince($0) }
                c.cost = c.reply.flatMap { self.cost($0, ref) }
            }
            self.tasks[id] = nil
            Feel.done()
            self.go()
            self.compareAnswers()
            guard let r = self.columns.first(where: { $0.id == id })?.reply else { return }
            let leans = await MemoryStore.shared.leans(q.messages + [r], on: request)
            self.update(id) { $0.reply?.memories = leans }
        }
    }

    private func cost(_ m: Message, _ ref: ModelRef) -> Double? {
        guard case .cloud = place(ref), let u = m.usage else { return nil }
        return SpendLedger.shared.price(providerId: ref.providerId, model: ref.model,
                                        host: URL(string: hub.providers.provider(ref.providerId)?.baseURL ?? "")?.host)?.cost(u)
    }

    private func update(_ id: UUID, _ change: (inout Column) -> Void) {
        guard let i = columns.firstIndex(where: { $0.id == id }) else { return }
        change(&columns[i])
    }

    /// Puts an answer into the chat, which goes on with its model. Returns how to take that back.
    func keep(_ c: Column) -> (() -> Void)? {
        guard let q = question, var reply = c.reply, let was = hub.store.conversation(chat) else { return nil }
        reply.modelLabel = c.label
        let msgs = Comparing.keeping(reply, to: q.asked, in: was.messages), store = hub.store, chat = chat
        store.update(chat) { conv in
            if conv.messages.isEmpty { conv.title = TitleMaker.plainTitle(q.asked.text) }
            conv.messages = msgs
        }
        return {
            guard store.conversation(chat)?.messages.map(\.id) == msgs.map(\.id) else { return }   // it went on since
            store.update(chat) { $0.messages = was.messages; $0.model = was.model }
        }
    }
}

struct CompareView: View {
    let chat: UUID
    @Environment(AppRouter.self) private var router
    @Environment(ConversationStore.self) private var store
    @Environment(ProviderStore.self) private var providers
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.fold) private var fold
    @Environment(\.foldStage) private var pages
    @State private var session: CompareSession
    @State private var stage = AskStage.shared
    /// the answer that's being kept: the others leave
    @State private var kept: UUID?
    /// open like a book: the better one of the two, kept when the page is left
    @State private var better: UUID?
    @State private var changing: UUID?
    @State private var picking = false
    @State private var picked: ModelRef?
    @State private var preview: ArtifactContent?

    init(chat: UUID) { self.chat = chat; _session = State(initialValue: CompareSession.on(chat)) }

    private var ask: AskModel { stage.model(for: .compare(chat)) }
    private var wide: Bool { width == .regular }
    /// Two answers on two pages.
    private var isBook: Bool { fold.way == .book && kept == nil && session.columns.count == 2 }

    var body: some View {
        ZStack { if isBook { book } else { flat } }
        .softTop()
        .screenBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isBook {
                if let q = session.question?.asked.text {
                    ToolbarItem(placement: .topBarLeading) {
                        Text(q).font(Theme.Typography.rowTitle.weight(.semibold)).foregroundStyle(Theme.Palette.text)
                            .lineLimit(1).frame(maxWidth: 320, alignment: .leading)
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Ask both again", systemImage: "arrow.clockwise") { better = nil; Feel.send(); session.againAll() }
                        .disabled(session.isRunning)
                }
            }
            if session.columns.count < CompareSession.most, kept == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu { choices { session.add($0) } } label: { Image(systemName: "plus") }.accessibilityLabel("One more model")
                }
            }
        }
        .sheet(isPresented: $picking) { ModelsSheet(selection: $picked).environment(\.isSealed, store.conversation(chat)?.sealed == true) }
        .sheet(item: $preview) { ArtifactPreviewView(artifact: $0, chat: chat) }
        .onChange(of: picked) { _, ref in
            guard let ref else { return }
            withAnimation(Theme.Motion.page) { if let id = changing { session.change(id, to: ref) } else { session.add(ref) } }
            changing = nil; picked = nil
        }
        .onChange(of: session.columns.count) { fillAskBox() }
        .onAppear(perform: begin)
        .onDisappear(perform: leave)
    }

    private var flat: some View {
        GeometryReader { g in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    if let q = session.question?.asked {
                        Text(q.text).font(Theme.Typography.answerTitle).foregroundStyle(Theme.Palette.text)
                            .lineLimit(6)
                            .frame(maxWidth: 640, alignment: .leading)
                            .padding(.horizontal, Theme.Space.page)
                            .id(q.id)
                            .transition(.opacity.combined(with: .offset(y: Theme.Space.turn)))
                    }
                    cards(g.size.width, g.sees(fold, on: pages))
                    if kept == nil, session.judging != .off {
                        VerdictCard(state: session.judging, columns: session.columns) { session.compareAnswers() }
                            .padding(.horizontal, Theme.Space.page).padding(.top, Theme.Space.l)
                            .transition(.opacity.combined(with: .offset(y: Theme.Space.turn)))
                    }
                }
                .padding(.top, Theme.Space.s)
                .padding(.bottom, Theme.Space.xxl)
                .animation(Theme.Motion.page, value: session.question?.asked.id)
            }
            .roomForAskBox()
        }
    }

    /// An answer on each page, under what was asked.
    private var book: some View {
        TwoSides(AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Space.xxl)), at: .top) { _ in
            if let c = session.columns.first { card(c, isPage: true) }
        } second: { _ in
            if let c = session.columns.last { card(c, isPage: true) }
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.top, Theme.Space.s)
        .roomForAskBox()
    }

    private func card(_ c: CompareSession.Column, isPage: Bool = false) -> some View {
        CompareCard(column: c, asked: session.question?.asked.text, isKept: kept == c.id,
                    isBetter: isPage ? better == c.id : nil,
                    choices: { choices { session.change(c.id, to: $0) } onAll: { changing = c.id } },
                    onAgain: { session.again(c.id) },
                    onPreview: { lang, code in preview = ArtifactContent(title: InReply.name(lang, code) ?? "Page", language: lang, code: code) },
                    onKeep: {
                        guard isPage else { return keep(c) }
                        Feel.tick()
                        withAnimation(Theme.Motion.quick) { better = better == c.id ? nil : c.id }
                    }) {
            if isPage, c.id == session.columns.last?.id, session.judging != .off {
                VerdictCard(state: session.judging, columns: session.columns) { session.compareAnswers() }.padding(.top, Theme.Space.l)
            }
        }
    }

    /// Going back with a better one marked: that's the one the chat goes on with.
    private func leave() {
        guard !router.path.contains(.compare(chat)) else { return }
        if kept == nil, let c = session.columns.first(where: { $0.id == better && $0.state == .done }), let back = session.keep(c) {
            store.update(chat, touch: false) { $0.model = c.ref }
            stage.say("Kept", undo: back)
        }
        CompareSession.close(chat)
    }

    private func begin() {
        fillAskBox()
        guard session.columns.isEmpty else { return }
        let from = stage.model(for: .chat(chat))
        session.begin(from.text.trimmingCharacters(in: .whitespacesAndNewlines), from.attachments)
        from.text = ""; from.attachments = []
    }

    private func fillAskBox() {
        ask.configure { a in
            a.mode = .chat
            a.modes = [.chat]
            a.placeholder = session.columns.count > 2 ? "Ask all three" : session.columns.count == 2 ? "Ask both" : "Ask"
            a.isRunning = { session.isRunning }
            a.canSend = { !session.isRunning && kept == nil }
            a.light = { light }
            a.onStop = { session.stop() }
            a.onSend = {
                let text = a.text.trimmingCharacters(in: .whitespacesAndNewlines), files = a.attachments
                a.text = ""; a.attachments = []
                better = nil
                stage.takeCursorOut(); stage.sent()
                withAnimation(Theme.Motion.page) { session.ask(text, files) }
            }
        }
    }

    private var light: LightState {
        guard session.isRunning else { return session.columns.contains { $0.error != nil } ? .error : .rest }
        return session.columns.contains { $0.state == .running && $0.reply?.text.isEmpty == false } ? .writing(0.6) : .thinking
    }

    // MARK: the answers

    private func cards(_ page: CGFloat, _ fold: Fold) -> some View {
        let n = max(1, session.columns.count + (needsOne ? 1 : 0)), gap = Theme.Space.m
        let edge = wide ? Theme.Space.page : Theme.Space.xl
        // the Duo partly folded: two cards, one on each side
        let halves = n == 2 && kept == nil && fold.way == .book ? fold.sides(of: CGRect(x: edge, y: 0, width: page - edge * 2, height: 1)) : nil
        let each = kept != nil ? page - edge * 2 : wide ? (page - edge * 2 - gap * CGFloat(n - 1)) / CGFloat(n) : min(312, (page * 0.86).rounded())
        let first = halves?.first.width ?? max(200, each), other = halves?.second.width ?? max(200, each)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: halves == nil ? gap : fold.frame.width) {
                ForEach(Array(session.columns.enumerated()), id: \.element.id) { i, c in
                    if kept == nil || kept == c.id {
                        card(c)
                            .frame(width: i == 0 ? first : other)
                            .modifier(Arrives(after: i, from: CGSize(width: 60, height: 0)))
                            .transition(.opacity.combined(with: .scale(scale: 0.94)).combined(with: .offset(x: 80)))
                    }
                }
                if needsOne, kept == nil {
                    VStack(alignment: .leading, spacing: 0) { list }
                        .padding(Theme.Space.s)
                        .frame(width: other, alignment: .topLeading)
                        .card(Theme.Palette.surface, radius: Theme.Radius.group)
                        .transition(.opacity)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .scrollTargetLayout()
            .padding(.horizontal, edge)
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollDisabled(wide || kept != nil)
        .scrollClipDisabled()
        .slidesItself()
        .animation(Theme.Motion.page, value: session.columns.map(\.id))
        .movesWithFold(halves)
    }

    /// Nobody to compare with was picked by itself: the ones to pick from stand in the second card's place.
    private var needsOne: Bool { session.columns.count == 1 }

    @ViewBuilder private var list: some View {
        ForEach(session.others, id: \.self) { ref in
            let goes = WhereItGoes.answer(ref, mode: .chat, focus: .web, tools: false, providers)
            PaneRow(title: goes.name, symbol: goes.leaves ? "cloud" : "iphone", value: goes.leaves ? goes.price : nil) {
                withAnimation(Theme.Motion.page) { session.add(ref) }
            }
        }
        PaneRow(title: "All models", symbol: "square.grid.2x2", more: true) { changing = nil; picking = true }
    }

    @ViewBuilder private func choices(_ pick: @escaping (ModelRef) -> Void, onAll: @escaping () -> Void = {}) -> some View {
        ForEach(session.others, id: \.self) { ref in
            let goes = WhereItGoes.answer(ref, mode: .chat, focus: .web, tools: false, providers)
            Button { withAnimation(Theme.Motion.page) { pick(ref) } } label: {
                Label(goes.name, systemImage: goes.leaves ? "cloud" : "iphone")
                if goes.leaves, let p = goes.price { Text(p) }
            }
        }
        Button("All models", systemImage: "square.grid.2x2") { changing = nil; onAll(); picking = true }
    }

    /// The others leave, this one takes the page, and the chat goes on with it.
    private func keep(_ c: CompareSession.Column) {
        guard kept == nil, let back = session.keep(c) else { return }
        session.stop()
        Feel.done()
        withAnimation(Theme.Motion.page) { kept = c.id }
        Task {
            try? await Task.sleep(for: .milliseconds(360))
            if router.path.last == .compare(chat) { router.path.removeLast() }
            stage.say("Kept", undo: back)
            // the name at the top of the chat rolls to the new one once it's there to be seen
            try? await Task.sleep(for: .milliseconds(420))
            store.update(chat, touch: false) { $0.model = c.ref }
        }
    }
}

/// One model's answer.
private struct CompareCard<Choices: View, More: View>: View {
    let column: CompareSession.Column
    let asked: String?
    let isKept: Bool
    /// it's a page of the open book and marked or not; nil for a card
    let isBetter: Bool?
    @ViewBuilder let choices: () -> Choices
    let onAgain: () -> Void
    let onPreview: (String, String) -> Void
    let onKeep: () -> Void
    /// under the answer
    @ViewBuilder let more: () -> More
    @Environment(ProviderStore.self) private var providers

    var body: some View {
        let isCard = isBetter == nil
        let side: CGFloat = isCard ? Theme.Space.xl + 2 : 0, top: CGFloat = isCard ? Theme.Space.m : 0, foot: CGFloat = isCard ? Theme.Space.l : Theme.Space.s
        let least: CGFloat? = isCard ? 340 : nil
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack(spacing: Theme.Space.s) {
                Menu { choices() } label: {
                    HStack(spacing: Theme.Space.s) {
                        Circle().fill(isCloud ? Theme.Palette.cloudDot : Theme.Palette.phoneDot).frame(width: 7, height: 7)
                        Text(ModelTitle.short(column.label)).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(1)
                    }
                    .frame(minHeight: Theme.Size.iconButton)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Picks another model")
                Spacer(minLength: Theme.Space.s)
                time
            }
            if isCard {
                answer
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.m) { answer }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.hidden)
            }
            if column.state == .done, column.reply?.saysNothing == false, column.error == nil, !isKept {
                if let isBetter {
                    Button(isBetter ? "Better" : "This one", action: onKeep)
                        .buttonStyle(WideButtonStyle(main: isBetter))
                        .accessibilityAddTraits(isBetter ? .isSelected : [])
                } else {
                    HStack(spacing: Theme.Space.m) {
                        Button("Keep", action: onKeep).buttonStyle(.pillMain)
                        if let c = column.cost {
                            Text(SendPlan.money(c)).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
                        }
                    }
                    .transition(.opacity.combined(with: .offset(y: Theme.Space.m)))
                }
            }
        }
        .padding(.horizontal, side).padding(.top, top).padding(.bottom, foot)
        .frame(minHeight: least, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.Palette.surface.opacity(isKept || !isCard ? 0 : 1), in: RoundedRectangle(cornerRadius: Theme.Radius.group + 2, style: .continuous))
        .animation(Theme.Motion.quick, value: column.state)
    }

    @ViewBuilder private var answer: some View {
        if let m = column.reply {
            MessageView(message: m, asked: asked, isStreaming: column.state == .running, onPreview: onPreview)
        }
        if let e = column.error {
            TroubleLine(text: e, trouble: nil, fix: nil)
            Button("Again", action: onAgain).buttonStyle(.pillQuiet)
        }
        more()
    }

    private var isCloud: Bool {
        if case .cloud = WhereItGoes.place(of: column.ref, providers) { return true }
        return false
    }

    @ViewBuilder private var time: some View {
        Group {
            switch column.state {
            case .waiting: Text("Next")
            case .running:
                TimelineView(.periodic(from: .now, by: 0.1)) { t in Text(Comparing.time(t.date.timeIntervalSince(column.began ?? t.date))) }
            case .done:
                if let s = column.seconds { Text(Comparing.time(s)) }
            }
        }
        .font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary).fixedSize()
    }
}
