/*
 * JournalWriteView.swift — the page to write or talk on. When it's done the entry stays where it is
 * and one question at a time comes up under it: how the day was, one about what's written, anything
 * for tomorrow. Then what was noted comes out of the words it was read from.
 */

import HubKit
import PhotosUI
import SwiftUI

enum JournalStep: Int, Hashable { case mood, about, tomorrow, kept }

/// One page being written and what comes after it. Not in the view, so it's still there after a fold.
@MainActor @Observable
final class JournalWriting {
    let id: UUID
    /// nil while it's being written
    var step: JournalStep?
    var sentences: [Range<String.Index>] = []
    /// the sentence being read just now
    var reads: Int?
    /// what's asked about the entry, and the sentence it's about
    var question: String?
    var about: Int?
    /// where the last answer was sent from
    @ObservationIgnored var from: CGPoint?

    private static var all: [UUID: JournalWriting] = [:]
    static func on(_ id: UUID) -> JournalWriting {
        if let w = all[id] { return w }
        let w = JournalWriting(id)
        all[id] = w
        return w
    }

    private init(_ id: UUID) { self.id = id }

    /// The ask box is there for an answer.
    var asks: Bool { step == .tomorrow || step == .about && question != nil }

    /// What the light does: up and warmer with how the day was, along the sentences while they're read.
    var light: LightState {
        switch step {
        case .mood: return .mood(JournalStore.shared.entry(id)?.mood ?? 0)
        case .about where question == nil: return ModelActivity.shared.phase == .loading ? .loading(nil) : .reading((reads ?? 0) + 1, of: max(1, sentences.count))
        default: return .rest
        }
    }
}

struct JournalWriteView: View {
    let id: UUID
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.isCover) private var cover
    @Environment(\.scenePhase) private var phase
    @Environment(\.besideYears) private var besideYears
    @State private var store = JournalStore.shared
    @State private var mind = JournalMind.shared
    @State private var dictation = Dictation.shared
    @State private var stage = AskStage.shared
    /// Holds the words, so dictation can write into them; afterwards it's the page's ask box.
    @State private var box: AskModel
    @State private var prompt = ""
    /// Goes on to the next question a moment after the finger is off the bars.
    @State private var goesOn: Task<Void, Never>?
    @FocusState private var typing: Bool

    init(id: UUID) {
        self.id = id
        _box = State(initialValue: AskStage.shared.model(for: .journalWrite(id)))
    }

    private var w: JournalWriting { .on(id) }
    private var listening: Bool { dictation.isOn(box) }
    private var margin: CGFloat { sizeClass == .regular ? Theme.Space.xxxl : Theme.Space.page }

    var body: some View {
        Group {
            if w.step == nil { writing } else { after }
        }
        .roomForAskBox()
        .screenBackground()
        .navigationTitle(besideYears && w.step == nil ? "" : day.journalDay)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { button } }
        .onAppear(perform: begin)
        .onChange(of: box.text) { _, t in if w.step == nil { store.type(t, in: id) } }
        .onChange(of: phase) { _, p in if p == .background { finishTalking() } }
        .onDisappear { finishTalking(); goesOn?.cancel() }
        .onChange(of: mind.worries.contains(id)) { _, worry in
            // the model saw something the words alone didn't show
            if worry, w.step != nil, router.path.last == .journalWrite(id) { care() }
        }
    }

    private var day: Date { store.entry(id)?.at ?? Date() }

    // MARK: writing

    private var writing: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if besideYears {   // like the page beside it
                let d = JournalCounts.day(day)
                JournalDayName(name: day.journalDay, day: d, line: d.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .padding(.horizontal, 5).padding(.top, Theme.Space.s)
            }
            if listening { JournalDictated() } else { editor }
            if let e = store.entry(id), !e.photos.isEmpty { strip(e.photos) }
        }
        .font(Theme.Typography.entry)
        .lineSpacing(5)
        .padding(.horizontal, margin - 5)
        .readableWidth()
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var editor: some View {
        TextEditor(text: Bindable(box).text)
            .scrollContentBackground(.hidden)
            .focused($typing)
            .foregroundStyle(Theme.Palette.text)
            .overlay(alignment: .topLeading) {
                if box.text.isEmpty {
                    Text(prompt).foregroundStyle(Theme.Palette.placeholder).padding(.leading, 5).padding(.top, 8).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .accessibilityLabel(prompt)
    }

    private func strip(_ all: [Attachment]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: Theme.Space.m) {
                ForEach(all) { a in
                    AttachmentThumb(attachment: a, side: 84).frame(width: 84, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                        .overlay(alignment: .topTrailing) {
                            Button { store.update(id) { $0.photos.removeAll { $0.id == a.id } }; AttachmentStore.remove(a) } label: {
                                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.6))
                                    .font(.system(size: 20)).padding(Theme.Space.xs)
                            }
                            .accessibilityLabel("Remove photo")
                        }
                }
            }
            .padding(.horizontal, 5)
        }
        .scrollIndicators(.hidden)
        .frame(height: 84)
        .padding(.bottom, Theme.Space.m)
    }

    /// Done, then Skip in the same place, then Done again.
    private var button: some View {
        let e = store.entry(id), step = w.step
        let isEmpty = step == nil && box.text.isEmpty && !listening && e?.photos.isEmpty != false
        let word = step == nil || step == .kept ? "Done" : step == .mood && e?.mood != nil ? "Next" : "Skip"
        return Button(word) {
            switch step {
            case nil: done()
            case .kept: router.open(.journal)
            default: next()
            }
        }
        .fontWeight(word == "Skip" ? .regular : .semibold)
        .contentTransition(.opacity)
        .disabled(isEmpty)
    }

    private func begin() {
        prompt = store.question
        guard w.step == nil else { fillAskBox(); return }
        if box.text.isEmpty { box.text = store.entry(id)?.text ?? "" }
        box.context = { store.known.map(\.text).joined(separator: ". ") }
        if store.talks { store.talks = false; dictation.start(box) } else if !UIDemo.isOn { typing = true }
    }

    private func finishTalking() {
        guard listening else { return }
        Task { await dictation.finish(); if w.step == nil { store.type(box.text, in: id) } }
    }

    private func done() {
        Task {
            if listening { await dictation.finish() }
            typing = false
            store.type(box.text, in: id)
            guard w.step == nil, store.finish(id), let e = store.entry(id) else { return }
            Feel.done()
            mind.read(id)
            w.sentences = JournalText.sentences(e.text)
            w.step = .mood   // from here on the box is for answers
            box.text = ""
            fillAskBox()
            if mind.worries.contains(id) { care() }
        }
    }

    private func care() { router.path = [.journal, .journalCare(id)] }

    // MARK: after writing

    private var after: some View {
        ScrollView {
            if let e = store.entry(id), let step = w.step {
                VStack(alignment: .leading, spacing: 0) {
                    let noted = step == .kept ? e.noted : [], places = noted.isEmpty ? [:] : JournalText.places(in: e)
                    let marks = noted.compactMap { n in places[n.name].map { (name: n.name, range: $0) } }
                    JournalWords(text: e.text, lit: lit(e.text), marks: marks.map(\.range), most: step == .kept ? nil : cover ? 104 : 168) { spots in
                        var now: [String: CGRect] = [:]
                        for (k, m) in marks.enumerated() { now[m.name] = spots[k] }
                        found = now
                    }
                    ForEach(e.debrief, id: \.question) { d in
                        HStack(alignment: .top, spacing: Theme.Space.m + 2) {
                            Pill().fill(Theme.Palette.textTertiary).frame(width: 2)
                            Text(d.answer).font(Theme.Typography.entry).lineSpacing(5).foregroundStyle(Theme.Palette.text)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Theme.Space.m)
                        .modifier(Flies(from: { w.from }, onScreen: true))
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(d.question) \(d.answer)")
                    }
                    ZStack(alignment: .topLeading) {
                        question(step, e, places)
                            .id("\(step.rawValue)\(w.question == nil)")
                            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 44)), removal: .opacity.combined(with: .offset(y: -34))))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, cover ? Theme.Space.xxl : Theme.Space.xxxl + 2)
                }
                .coordinateSpace(.named(Flies.page))
                .padding(.horizontal, margin).padding(.vertical, 8)
                .readableWidth()
                .animation(Theme.Motion.page, value: step)
                .animation(Theme.Motion.page, value: w.question)
                .animation(Theme.Motion.page, value: e.debrief.count)
                .animation(Theme.Motion.page, value: mind.reading[id])
            }
        }
        .softTop()
        .scrollDismissesKeyboard(.interactively)
        .task(id: w.step) { await findQuestion() }
    }

    /// Where the figures stand in the text.
    @State private var found: [String: CGRect] = [:]

    /// The sentence that stays bright while the others step back.
    private func lit(_ text: String) -> Range<String.Index>? {
        guard w.step == .about, let i = w.question == nil ? w.reads : w.about, w.sentences.indices.contains(i), w.sentences[i].upperBound <= text.endIndex else { return nil }
        return w.sentences[i]
    }

    @ViewBuilder private func question(_ step: JournalStep, _ e: JournalEntry, _ places: [String: Range<String.Index>]) -> some View {
        switch step {
        case .mood: mood(e)
        case .about:
            if let q = w.question { title(q) } else { reading }
        case .tomorrow: title(JournalQuestions.close(hour: Calendar.current.component(.hour, from: Date())))
        case .kept: kept(e, places)
        }
    }

    private func title(_ t: String) -> some View {
        Text(t).font(Theme.Typography.statement(28)).foregroundStyle(Theme.Palette.text)
            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }

    private var reading: some View {
        StatusLine(text: ModelActivity.shared.phase == .loading ? "Loading the model" : "Reading your entry", color: ModelActivity.shared.color)
    }

    private func next() {
        goesOn?.cancel()
        stage.takeCursorOut()
        guard let s = w.step.flatMap({ JournalStep(rawValue: $0.rawValue + 1) }) else { return }
        w.step = s
        if s == .tomorrow { cursorIn(s) }
    }

    /// Into the box once the question stands there.
    private func cursorIn(_ s: JournalStep) {
        guard !UIDemo.isOn else { return }
        Task { try? await Task.sleep(for: .seconds(0.5)); if w.step == s, router.path.last == .journalWrite(id) { stage.putCursorIn() } }
    }

    // MARK: how it was

    private func mood(_ e: JournalEntry) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            title("How was today?")
            ZStack(alignment: .leading) {
                if let m = e.mood, let name = e.moodName {
                    Text(name).font(Theme.Typography.statement(46)).foregroundStyle(Theme.Palette.text)
                        .id(m).transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 30)), removal: .opacity.combined(with: .offset(y: -30))))
                }
            }
            .frame(height: 58)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
            .accessibilityHidden(true)
            MoodBars(mood: e.mood, height: cover ? 150 : sizeClass == .regular ? 170 : 190) { m in
                goesOn?.cancel()
                guard m != store.entry(id)?.mood else { return }
                Feel.tick()
                withAnimation(Theme.Motion.quick) { store.update(id) { $0.mood = m } }
            } letGo: {
                goesOn?.cancel()
                // with VoiceOver each step up or down lets go: Next goes on then
                guard !UIAccessibility.isVoiceOverRunning else { return }
                goesOn = Task { try? await Task.sleep(for: .seconds(0.62)); if !Task.isCancelled, w.step == .mood { next() } }
            }
            .padding(.top, Theme.Space.m)
        }
    }

    // MARK: a question about it, and tomorrow

    private func findQuestion() async {
        guard w.step == .about, w.question == nil else { return }
        let start = Date(), n = w.sentences.count
        // sentence by sentence for as long as the model reads; after a while a plain question does
        while mind.questions[id] == nil, mind.reading[id] == .waiting, Date().timeIntervalSince(start) < 20 {
            if n > 0 { withAnimation(.easeInOut(duration: 0.35)) { w.reads = w.reads.map { ($0 + 1) % n } ?? 0 } }
            try? await Task.sleep(for: .milliseconds(max(330, n < 4 ? 600 : 330)))
            if Task.isCancelled { return }
        }
        let asked = mind.questions[id]
        w.about = asked == nil ? nil : mind.abouts[id]
        w.question = asked ?? JournalMind.plain(mood: store.entry(id)?.mood)
        w.reads = nil
        cursorIn(.about)
    }

    private func fillAskBox() {
        let w = self.w
        box.configure { a in
            a.modes = [.chat]; a.mode = .chat
            a.placeholder = "Answer"
            a.allowsAttachments = false
            a.onVoice = nil
            a.context = { store.entry(id)?.text ?? "" }
            a.light = { w.light }
            a.canSend = { w.asks }
            a.onSend = send
        }
    }

    private func send() {
        let said = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let step = w.step, !said.isEmpty else { return }
        let q = step == .tomorrow ? JournalQuestions.close(hour: Calendar.current.component(.hour, from: Date())) : w.question ?? ""
        w.from = CGPoint(x: stage.boxFrame.minX + Theme.Size.iconButton, y: stage.boxFrame.minY)
        box.text = ""
        stage.sent()
        stage.takeCursorOut()
        store.update(id) { e in
            e.debrief.removeAll { $0.question == q }
            e.debrief.append(.init(question: q, answer: said))
        }
        if JournalReading.isWorrying(said) { care(); return }
        if step == .tomorrow { remember(said) }
        Task {
            try? await Task.sleep(for: .seconds(0.43))
            if w.step == step { next() }
            try? await Task.sleep(for: .seconds(0.5))
            w.from = nil
        }
    }

    /// What's carried into tomorrow is what tomorrow's page asks about.
    private func remember(_ said: String) {
        let c = Calendar.current, morning = (4..<12).contains(c.component(.hour, from: Date()))
        let day = c.date(byAdding: .day, value: morning ? 0 : 1, to: JournalCounts.day(Date())) ?? Date()
        let d = c.dateComponents([.year, .month, .day], from: day)
        let line = said.split(whereSeparator: \.isNewline).first.map { String($0.prefix(88)).replacingOccurrences(of: "|", with: ",") } ?? ""
        mind.keep(Remembering.read("\(line) | \(String(format: "%04d-%02d-%02d", d.year ?? 2026, d.month ?? 1, d.day ?? 1)) | 2"), from: id)
    }

    // MARK: what was noted

    private func kept(_ e: JournalEntry, _ places: [String: Range<String.Index>]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxl) {
            if !e.noted.isEmpty {
                Wrap(gap: Theme.Space.xxl) {
                    ForEach(Array(e.noted.enumerated()), id: \.element.id) { i, n in
                        // out of its own words, once it's known where they are
                        if places[n.name] == nil || found[n.name] != nil {
                            JournalFigure(value: n.value, name: n.name, size: 28)
                                .modifier(Flies(from: { found[n.name].map { CGPoint(x: $0.minX, y: $0.minY) } }, after: 0.2 + Double(i) * 0.12))
                        }
                    }
                }
            }
            if mind.reading[id] == .waiting { reading.transition(.opacity) }
            if let k = mind.kept[id], !k.isEmpty { JournalRemember(found: k) }
        }
    }
}

/// What it wants to remember of an entry. A tap leaves one out.
private struct JournalRemember: View {
    let found: [Remembered]
    @State private var store = JournalStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Remember").font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader).padding(.bottom, Theme.Space.s)
            ForEach(found) { m in
                let on = store.known.contains { $0.text == m.text }
                Button { Feel.tick(); withAnimation(Theme.Motion.pop) { if on { store.forget(m.text) } else { store.remember([m]) } } } label: {
                    HStack(spacing: Theme.Space.m + 2) {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 23, weight: on ? .semibold : .light))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(on ? Theme.Palette.onProminent : Theme.Palette.textTertiary, on ? Theme.Palette.prominent : Theme.Palette.textTertiary)
                            .contentTransition(.symbolEffect(.replace))
                        Text(m.text).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                        if let d = m.dayName { Text(d).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
                    }
                    .padding(.vertical, Theme.Space.m)
                    .frame(minHeight: 54)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityAddTraits(on ? .isSelected : [])
                if m.id != found.last?.id { Hairline() }
            }
        }
    }
}

/// Five bars, one slider: how the day was.
private struct MoodBars: View {
    let mood: Int?
    let height: CGFloat
    let pick: (Int) -> Void
    let letGo: () -> Void
    @State private var width: CGFloat = 1

    var body: some View {
        HStack(alignment: .bottom, spacing: Theme.Space.s + 2) {
            ForEach(1...5, id: \.self) { n in
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(n <= mood ?? 0 ? Theme.Palette.text : Theme.Palette.surfaceStrong)
                    .frame(height: height * CGFloat(n) / 5)
                    .scaleEffect(x: 1, y: n == mood ? 1.04 : 1, anchor: .bottom)
            }
        }
        .frame(height: height, alignment: .bottom)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(1, $0) }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in pick(min(5, max(1, Int(g.location.x / width * 5) + 1))) }
            .onEnded { _ in letGo() })
        .slidesItself()
        .frame(maxWidth: 420)
        .accessibilityElement()
        .accessibilityLabel("How was today?")
        .accessibilityValue(mood.map { JournalEntry.moods[$0 - 1] } ?? "")
        .accessibilityAdjustableAction { d in pick(min(5, max(1, (mood ?? 3) + (d == .increment ? 1 : -1)))) }
    }
}

// MARK: - the entry above the questions

/// Which of the marked places a run of text is; the bright sentence is -1.
private struct SpotAttribute: TextAttribute { let n: Int }

/// The entry's words: one sentence of them bright, or the figures in them marked.
private struct JournalWords: View {
    let text: String
    let lit: Range<String.Index>?
    let marks: [Range<String.Index>]
    /// how tall it may be; a longer one moves so the bright sentence is in view
    let most: CGFloat?
    /// where the marks are, from the top left of the page
    let found: ([Int: CGRect]) -> Void
    @State private var full: CGFloat = 0
    @State private var spots: [Int: CGRect] = [:]

    var body: some View {
        if text.isEmpty { EmptyView() } else {
            let shown = most.map { min($0, full) } ?? full
            let up = lit == nil || most == nil ? 0 : min(max(0, full - shown), max(0, (spots[-1]?.midY ?? 0) - shown / 2))
            words
                .font(Theme.Typography.entry).lineSpacing(5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { full = $0 }
                .overlayPreferenceValue(Text.LayoutKey.self) { all in
                    GeometryReader { g in
                        let r = Self.spots(all.map { ($0.layout, g[$0.origin]) })
                        Color.clear.onChange(of: r, initial: true) { _, r in spots = r; found(r) }
                    }
                }
                .offset(y: -up)
                .frame(height: full > 0 ? shown : nil, alignment: .top)
                .mask {
                    // cut off where it goes on
                    LinearGradient(stops: [.init(color: .black.opacity(up > 1 ? 0 : 1), location: 0), .init(color: .black, location: 0.14),
                                           .init(color: .black, location: 0.8), .init(color: .black.opacity(full - up > shown + 1 ? 0 : 1), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .padding(.horizontal, -8)
                }
                .animation(.easeInOut(duration: 0.35), value: lit)
                .animation(Theme.Motion.page, value: most)
                .accessibilityLabel(text)
        }
    }

    private var words: Text {
        JournalText.pieces(text, lit: lit, marks: marks).reduce(Text(verbatim: "")) { all, p in
            var a = AttributedString(p.text)
            a.foregroundColor = Theme.Palette.text.opacity(p.isLit ? 1 : 0.36)
            if p.mark != nil { a.backgroundColor = Theme.Palette.surfaceStrong }
            let n = p.mark ?? (p.isLit && lit != nil ? -1 : nil)
            return n.map { Text("\(all)\(Text(a).customAttribute(SpotAttribute(n: $0)))") } ?? Text("\(all)\(Text(a))")
        }
    }

    /// The first line of each spot.
    private static func spots(_ all: [(Text.Layout, CGPoint)]) -> [Int: CGRect] {
        var out: [Int: CGRect] = [:]
        for (layout, at) in all {
            for line in layout {
                var here: [Int: CGRect] = [:]
                for run in line {
                    guard let n = run[SpotAttribute.self]?.n else { continue }
                    let r = run.typographicBounds.rect.offsetBy(dx: at.x, dy: at.y)
                    here[n] = here[n].map { $0.union(r) } ?? r
                }
                for (n, r) in here where out[n] == nil { out[n] = r }
            }
        }
        return out
    }
}

/// Comes from another place on the page and lands where it is.
private struct Flies: ViewModifier {
    static let page = "journal"
    /// nil: it grows where it is
    let from: () -> CGPoint?
    /// `from` is a place on the screen, not on the page
    var onScreen = false
    var after = 0.0
    @State private var by: CGSize?
    @State private var isThere = false
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        let away = by ?? .zero, there = isThere || still
        let space: CoordinateSpace = onScreen ? .global : .named(Self.page)
        content
            .onGeometryChange(for: CGPoint.self) { $0.frame(in: space).origin } action: { at in
                guard by == nil else { return }
                by = from().map { CGSize(width: $0.x - at.x, height: $0.y - at.y) } ?? .zero
                withAnimation(.spring(response: 0.55, dampingFraction: 0.84).delay(after)) { isThere = true }
            }
            .scaleEffect(there ? 1 : onScreen ? 1 : 0.6, anchor: .topLeading)
            .offset(there ? .zero : away)
            .opacity(there ? 1 : by == nil ? 0 : onScreen ? 1 : 0.2)
    }
}

// MARK: - photo and talk

/// Under a page that's being written: a photo, and talking. It stands where the ask box is on other pages,
/// over the light (AskBar draws it).
struct JournalFoot: View {
    let id: UUID
    let box: AskModel
    @State private var store = JournalStore.shared
    @State private var dictation = Dictation.shared
    @State private var photos: [PhotosPickerItem] = []

    var body: some View {
        let on = dictation.isOn(box)
        HStack {
            PhotosPicker(selection: $photos, maxSelectionCount: 6, matching: .images) {
                Image(systemName: "photo").font(.system(size: 20)).foregroundStyle(Theme.Palette.text)
                    .frame(width: 56, height: 56).glassEffect(.regular.interactive(), in: Circle()).contentShape(Circle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("Add photos")
            Spacer()
            Button {
                Feel.send()
                if on { Task { await dictation.finish() } } else { dictation.start(box, at: Cursor.range(in: box.text)) }
            } label: {
                Image(systemName: on ? "stop.fill" : "microphone").font(.system(size: 21, weight: .medium)).foregroundStyle(Theme.Palette.onProminent)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 56, height: 56).background(Theme.Palette.prominent, in: Circle()).contentShape(Circle())
                    .scaleEffect(on ? 1 + 0.12 * dictation.level : 1).animation(Theme.Motion.quick, value: dictation.level)
            }
            .buttonStyle(.press)
            .accessibilityLabel(on ? "Stop listening" : "Talk")
        }
        .padding(.horizontal, Theme.Space.s)
        .onChange(of: photos) { _, new in add(new) }
    }

    private func add(_ new: [PhotosPickerItem]) {
        guard !new.isEmpty else { return }
        photos = []
        Task {
            for p in new {
                if let d = try? await p.loadTransferable(type: Data.self), let a = ImageImport.attachment(from: d) { store.add(a, to: id) }
            }
        }
    }
}

/// The words as they're heard; the ones that may still change are paler.
private struct JournalDictated: View {
    private let dictation = Dictation.shared
    var body: some View {
        let said = dictation.words, before = dictation.before, after = dictation.after
        ScrollView {
            Group {
                if said.isEmpty, before.isEmpty, after.isEmpty {
                    Text(DictationPack.shared.state == .loading ? "Getting dictation ready" : "Listening").foregroundStyle(Theme.Palette.placeholder)
                } else {
                    let new = Dictated.fit(said, before: before, after: after)
                    let steady = Dictated.wholeWords(new, min(new.count, max(0, dictation.settled + new.count - said.count)))
                    Text("\(Text(before + new.prefix(steady)))\(Text(String(new.dropFirst(steady))).foregroundStyle(Theme.Palette.textSecondary))\(Text(after))")
                        .foregroundStyle(Theme.Palette.text)
                }
            }
            .padding(.horizontal, 5).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollIndicators(.hidden)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - someone to talk to

/// When an entry sounds like that's needed. It comes before anything else.
struct JournalCareView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL
    @State private var line = JournalReading.line(region: Locale.current.region?.identifier)

    var body: some View {
        let margin = sizeClass == .regular ? Theme.Space.xxxl : Theme.Space.page
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl + 4) {
                Text("You can talk to someone right now").font(Theme.Typography.statement(28)).accessibilityAddTraits(.isHeader)
                Text(line.call == nil ? "What you wrote sounds serious. \(line.name) lists free lines in your country, open day and night. If you’re in danger, call your emergency number."
                     : "What you wrote sounds serious. \(line.name) is free, day and night. If you’re in danger, call your emergency number.")
                    .font(Theme.Typography.body)
            }
            .foregroundStyle(Theme.Palette.text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, margin).padding(.vertical, Theme.Space.m)
            .readableWidth()
        }
        .softTop()
        .pageFoot(fades: true) {
            HStack(spacing: Theme.Space.m) {
                Button("Done") { router.open(.journal) }.buttonStyle(.wideQuiet)
                Button(line.call.map { "Call \($0)" } ?? "Find a line") {
                    if let u = URL(string: line.call.map { "tel:\($0)" } ?? "https://findahelpline.com") { openURL(u) }
                }
                .buttonStyle(.wideMain)
            }
            .padding(.horizontal, margin)
            .readableOffFold(margin: margin)
        }
        .screenBackground()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
    }
}

// MARK: - One entry

/// An entry is changed where it stands.
struct JournalEntryView: View {
    let id: UUID
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var store = JournalStore.shared
    @State private var mind = JournalMind.shared
    @State private var text: String
    /// as it was last read
    @State private var was: String
    @State private var show: PictureShow?
    @FocusState private var typing: Bool
    @Namespace private var space

    init(id: UUID) {
        self.id = id
        let t = JournalStore.shared.entry(id)?.text ?? ""
        _text = State(initialValue: t)
        _was = State(initialValue: t)
    }

    var body: some View {
        ScrollView {
            if let e = store.entry(id) {
                VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                    let noted = HealthDays.shared.noted(e)
                    if !noted.isEmpty {
                        Wrap(gap: Theme.Space.xxl) { ForEach(noted) { n in JournalFigure(value: n.value, name: n.name, size: 28) } }
                    }
                    TextField("Entry", text: $text, prompt: Text("Write"), axis: .vertical)
                        .font(Theme.Typography.entry).lineSpacing(5).foregroundStyle(Theme.Palette.text)
                        .focused($typing)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !e.photos.isEmpty { pictures(e.photos) }
                    ForEach(e.debrief, id: \.question) { d in
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text(d.question).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                            Text(d.answer).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).textSelection(.enabled)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    RowGroup {
                        ActRow(title: "Delete", danger: true) { typing = false; router.open(.journal); store.take(id) }
                    }
                }
                .padding(.horizontal, sizeClass == .regular ? Theme.Space.xxxl : Theme.Space.page).padding(.vertical, Theme.Space.m)
                .readableWidth()
            }
        }
        .softTop()
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .navigationTitle(store.entry(id).map { "\($0.at.journalDay), \($0.at.formatted(date: .omitted, time: .shortened))" } ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if typing { Button("Done") { typing = false }.fontWeight(.semibold) }
                else { ShareLink(item: text).disabled(text.isEmpty) }
            }
        }
        .onAppear {
            // the journal was still locked when this page was made
            if text.isEmpty, was.isEmpty, let t = store.entry(id)?.text { was = t; text = t }
        }
        .onChange(of: text) { _, t in store.type(t, in: id) }
        .onChange(of: typing) { _, on in if !on { read() } }
        .onDisappear(perform: read)
        .onChange(of: mind.worries.contains(id)) { _, worry in if worry, router.path.last == .journalEntry(id) { router.push(.journalCare(id)) } }
        .pictureViewer($show, from: space)
    }

    /// It says something else now: what was noted about it is read again.
    private func read() {
        guard text != was, store.entry(id) != nil else { return }
        was = text
        store.type(text, in: id)
        if store.finish(id) { mind.read(id) }
    }

    private func pictures(_ all: [Attachment]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: Theme.Space.m) {
                ForEach(all) { a in
                    Button { show = PictureShow(all, first: a.id) } label: {
                        AttachmentThumb(attachment: a, side: 160).frame(width: 160, height: 160).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
                            .modifier(GrowsFrom(id: a.id, space: space, radius: Theme.Radius.row))
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Photo")
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }
}
