/*
 * JournalWriteView.swift — the page to write or talk on, and what comes after it: how the day was,
 * a question about what's written, anything for tomorrow, and what it wants to remember.
 */

import HubKit
import PhotosUI
import SwiftUI

enum JournalStep: Int, Hashable {
    case mood, about, tomorrow
    /// what was noted and what to remember
    case kept
    /// someone to talk to, when an entry sounds like that's needed
    case care

    var asks: Bool { self == .about || self == .tomorrow }
}

struct JournalWriteView: View {
    let id: UUID
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var phase
    @State private var store = JournalStore.shared
    @State private var dictation = Dictation.shared
    @State private var stage = AskStage.shared
    /// Holds the words, so dictation can write into them.
    @State private var box = AskModel()
    @State private var question = ""
    @State private var isNew: Bool?
    @State private var photos: [PhotosPickerItem] = []
    @FocusState private var typing: Bool

    private var listening: Bool { dictation.isOn(box) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if listening { JournalDictated() } else { editor }
            if let e = store.entry(id), !e.photos.isEmpty { strip(e.photos) }
        }
        .font(.system(size: 20))
        .lineSpacing(5)
        .padding(.horizontal, (sizeClass == .regular ? Theme.Space.xxxl : Theme.Space.page) - 5)
        .readableWidth()
        .frame(maxHeight: .infinity, alignment: .top)
        .screenBackground()
        .navigationTitle((store.entry(id)?.at ?? Date()).journalDay)
        .navigationBarTitleDisplayMode(.inline)
        .pageFoot {
            VStack(spacing: Theme.Space.m) {
                // what dictation has to say; the ask box, which shows it elsewhere, isn't on this page
                if let t = stage.toast {
                    Text(t).font(Theme.Typography.line.weight(.semibold)).foregroundStyle(Theme.Palette.onProminent)
                        .padding(.horizontal, Theme.Space.xl).frame(minHeight: 40).background(Theme.Palette.prominent, in: Capsule())
                }
                foot
            }
        }
        .onAppear(perform: begin)
        .onChange(of: box.text) { _, t in store.type(t, in: id) }
        .onChange(of: photos) { _, new in add(new) }
        .onChange(of: phase) { _, p in if p == .background { Task { await dictation.finish(); store.type(box.text, in: id) } } }
        .onDisappear { if listening { Task { await dictation.finish(); store.type(box.text, in: id) } } }
    }

    private var editor: some View {
        TextEditor(text: Bindable(box).text)
            .scrollContentBackground(.hidden)
            .focused($typing)
            .foregroundStyle(Theme.Palette.text)
            .overlay(alignment: .topLeading) {
                if box.text.isEmpty {
                    Text(question).foregroundStyle(Theme.Palette.placeholder).padding(.leading, 5).padding(.top, 8).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .accessibilityLabel(question)
    }

    private var foot: some View {
        HStack(spacing: Theme.Space.m) {
            Button(action: talk) {
                round(listening ? "stop.fill" : "mic", strong: listening)
                    .scaleEffect(listening ? 1 + 0.12 * dictation.level : 1).animation(Theme.Motion.quick, value: dictation.level)
            }
            .buttonStyle(.press)
            .accessibilityLabel(listening ? "Stop listening" : "Talk")
            PhotosPicker(selection: $photos, maxSelectionCount: 6, matching: .images) { round("photo", strong: false) }
                .buttonStyle(.press)
                .accessibilityLabel("Add photos")
            let n = (listening ? dictation.before + " " + dictation.words + " " + dictation.after : box.text).split { $0.isWhitespace }.count
            Text(n == 1 ? "1 word" : "\(n) words").font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
                .lineLimit(1).frame(maxWidth: .infinity)
            Button("Done", action: done).buttonStyle(.pillMain)
                .disabled(n == 0 && store.entry(id)?.photos.isEmpty != false)
        }
        .padding(.horizontal, sizeClass == .regular ? Theme.Space.xxxl : Theme.Space.page)
        .readableWidth()
    }

    private func round(_ symbol: String, strong: Bool) -> some View {
        Image(systemName: symbol).font(.system(size: 19)).foregroundStyle(strong ? Theme.Palette.onProminent : Theme.Palette.text)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 50, height: 50).background(strong ? Theme.Palette.prominent : Theme.Palette.surface, in: Circle()).contentShape(Circle())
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

    private func begin() {
        guard isNew == nil else { return }
        isNew = store.draft?.id == id
        question = store.question
        box.text = store.entry(id)?.text ?? ""
        box.context = { store.known.map(\.text).joined(separator: ". ") }
        if store.talks { store.talks = false; dictation.start(box) } else if !UIDemo.isOn { typing = true }
    }

    private func talk() {
        if listening { Task { await dictation.finish() } } else {
            let at = Cursor.range(in: box.text)
            typing = false
            dictation.start(box, at: at)
        }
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

    private func done() {
        Task {
            if listening { await dictation.finish() }
            typing = false
            store.type(box.text, in: id)
            guard store.finish(id) else { return }
            Feel.done()
            let mind = JournalMind.shared
            mind.read(id)
            if mind.worries.contains(id) { router.push(.journalBrief(id, .care)) }
            else if isNew == false { if !router.path.isEmpty { router.path.removeLast() } }   // an old entry, changed
            else { router.push(.journalBrief(id, .mood)) }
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

// MARK: - After writing

struct JournalBriefView: View {
    let id: UUID
    let step: JournalStep
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var store = JournalStore.shared
    @State private var mind = JournalMind.shared
    /// What this step asks. It stays the same once it's there.
    @State private var question: String?
    @State private var calls = JournalReading.line(region: Locale.current.region?.identifier)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl + 4) {
                switch step {
                case .mood: bars; mood
                case .about, .tomorrow: bars; asks
                case .kept: kept
                case .care: care
                }
            }
            .padding(.horizontal, sizeClass == .regular ? Theme.Space.xxxl : Theme.Space.page).padding(.vertical, Theme.Space.m)
            .readableWidth()
        }
        .softTop()
        .scrollDismissesKeyboard(.interactively)
        .modifier(BriefFoot(step: step, call: calls.call, done: { router.open(.journal) }))
        .screenBackground()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(step == .kept || step == .care)
        .onAppear { if step.asks { fillAskBox() } }
        .task(id: step) { await findQuestion() }
        .onChange(of: mind.worries.contains(id)) { _, worry in
            // the model saw something the words alone didn't show
            if worry, step != .care, router.path.last == .journalBrief(id, step) { router.path = [.journal, .journalBrief(id, .care)] }
        }
    }

    private var bars: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { n in
                Capsule().fill(n <= step.rawValue ? Theme.Palette.text : Theme.Palette.surfaceStrong).frame(height: 3)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(step.rawValue + 1) of 3")
    }

    private func title(_ t: String) -> some View {
        Text(t).font(.system(size: 28, weight: .semibold)).foregroundStyle(Theme.Palette.text)
            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }

    private var skip: some View {
        Button { next() } label: {
            Text("Skip").font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary).frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle())
        }
        .buttonStyle(.press)
    }

    private func next() {
        guard let s = JournalStep(rawValue: step.rawValue + 1) else { return }
        router.push(.journalBrief(id, s))
    }

    // MARK: how it was

    @ViewBuilder private var mood: some View {
        title("How was today?")
        VStack(spacing: Theme.Space.s + 2) {
            ForEach((1...5).reversed(), id: \.self) { n in
                Button {
                    store.update(id) { $0.mood = n }
                    Feel.send()
                    next()
                } label: {
                    HStack {
                        Text(JournalEntry.moods[n - 1]).font(Theme.Typography.body.weight(.medium)).foregroundStyle(Theme.Palette.text)
                        Spacer(minLength: Theme.Space.m)
                        MoodDots(mood: n)
                    }
                    .padding(.horizontal, Theme.Space.xl + 4)
                    .frame(minHeight: 54)
                    .background(Theme.Palette.surface, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.press)
            }
        }
        skip
    }

    // MARK: a question about it, and tomorrow

    @ViewBuilder private var asks: some View {
        if let q = question {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                if step == .about, let line = store.entry(id)?.line(for: q) {
                    Text("“\(line)”").font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
                }
                title(q)
            }
            if let a = store.entry(id)?.debrief.first(where: { $0.question == q }) {
                Text(a.answer).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).fixedSize(horizontal: false, vertical: true)
            }
        } else { StatusLine(text: ModelActivity.shared.phase == .loading ? "Loading the model" : "Reading your entry", color: ModelActivity.shared.color) }
        skip
    }

    private func findQuestion() async {
        if step == .tomorrow { question = JournalQuestions.close(hour: Calendar.current.component(.hour, from: Date())) }
        guard step == .about, question == nil else { return }
        let start = Date()
        // a while for the model, then a plain one does
        while mind.questions[id] == nil, mind.reading[id] == .waiting, Date().timeIntervalSince(start) < 20 {
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { return }
        }
        question = mind.questions[id] ?? JournalMind.plain(mood: store.entry(id)?.mood)
    }

    private func fillAskBox() {
        let page = AppPage.journalBrief(id, step), ask = AskStage.shared.model(for: page)
        ask.configure { a in
            a.modes = [.chat]; a.mode = .chat
            a.placeholder = "Answer"
            a.allowsAttachments = false
            a.onVoice = nil
            a.context = { store.entry(id)?.text ?? "" }
            a.canSend = { question != nil }
            a.onSend = {
                let said = ask.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let q = question, !said.isEmpty else { return }
                ask.text = ""
                AskStage.shared.sent()
                AskStage.shared.takeCursorOut()
                store.update(id) { e in
                    e.debrief.removeAll { $0.question == q }
                    e.debrief.append(.init(question: q, answer: said))
                }
                if JournalReading.isWorrying(said) { router.path = [.journal, .journalBrief(id, .care)]; return }
                if step == .tomorrow { remember(said) }
                next()
            }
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

    @ViewBuilder private var kept: some View {
        WhenSeen(value: store.counts.entries, from: max(0, store.counts.entries - 1)) { n in title("Entry \(n)").contentTransition(.numericText(value: Double(n))) }
        if let e = store.entry(id), !e.noted.isEmpty {
            Wrap(gap: Theme.Space.xxl) {
                ForEach(e.noted) { n in JournalFigure(value: n.value, name: n.name) }
            }
        }
        JournalCalendar(fills: true)
        if mind.reading[id] == .waiting {
            StatusLine(text: ModelActivity.shared.phase == .loading ? "Loading the model" : "Reading your entry", color: ModelActivity.shared.color)
        }
        if let k = mind.kept[id], !k.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Remember").font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader).padding(.bottom, Theme.Space.s)
                ForEach(k) { m in
                    let on = store.known.contains { $0.text == m.text }
                    Button { withAnimation(Theme.Motion.quick) { if on { store.forget(m.text) } else { store.remember([m]) } } } label: {
                        HStack(spacing: Theme.Space.m + 2) {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 23, weight: on ? .semibold : .light))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(on ? Theme.Palette.onProminent : Theme.Palette.textTertiary, on ? Theme.Palette.prominent : Theme.Palette.textTertiary)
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
                    if m.id != k.last?.id { Hairline() }
                }
            }
        }
    }

    // MARK: someone to talk to

    @ViewBuilder private var care: some View {
        title("You can talk to someone right now")
        Text(calls.call == nil ? "What you wrote sounds serious. \(calls.name) lists free lines in your country, open day and night. If you’re in danger, call your emergency number."
             : "What you wrote sounds serious. \(calls.name) is free, day and night. If you’re in danger, call your emergency number.")
            .font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).fixedSize(horizontal: false, vertical: true)
    }
}

private struct BriefFoot: ViewModifier {
    let step: JournalStep
    let call: String?
    let done: () -> Void
    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        if step == .kept || step == .care {
            content.pageFoot(fades: true) {
                HStack(spacing: Theme.Space.m) {
                    if step == .care {
                        Button("Done", action: done).buttonStyle(.wideQuiet)
                        Button(call.map { "Call \($0)" } ?? "Find a line") {
                            if let u = URL(string: call.map { "tel:\($0)" } ?? "https://findahelpline.com") { openURL(u) }
                        }
                        .buttonStyle(.wideMain)
                    } else { Button("Done", action: done).buttonStyle(.wideMain) }
                }
                .padding(.horizontal, sizeClass == .regular ? Theme.Space.xxxl : Theme.Space.page)
                .readableWidth()
            }
        } else { content.roomForAskBox() }
    }
}

// MARK: - One entry

struct JournalEntryView: View {
    let id: UUID
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var store = JournalStore.shared
    @State private var deleting = false
    @State private var show: PictureShow?
    @Namespace private var space

    var body: some View {
        ScrollView {
            if let e = store.entry(id) {
                VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                    if !e.noted.isEmpty {
                        Wrap(gap: Theme.Space.xxl) { ForEach(e.noted) { n in JournalFigure(value: n.value, name: n.name) } }
                    }
                    if !e.text.isEmpty {
                        Text(e.text).font(.system(size: 20)).lineSpacing(5).foregroundStyle(Theme.Palette.text).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    }
                    if !e.photos.isEmpty { pictures(e.photos) }
                    ForEach(e.debrief, id: \.question) { d in
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text(d.question).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                            Text(d.answer).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).textSelection(.enabled)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    if !e.topics.isEmpty {
                        PageRow(title: "About", value: e.topics.joined(separator: ", "))
                    }
                }
                .padding(.horizontal, sizeClass == .regular ? Theme.Space.xxxl : Theme.Space.page).padding(.vertical, Theme.Space.m)
                .readableWidth()
            }
        }
        .softTop()
        .screenBackground()
        .navigationTitle(store.entry(id).map { "\($0.at.journalDay), \($0.at.formatted(date: .omitted, time: .shortened))" } ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Edit", systemImage: "pencil") { router.push(.journalWrite(id)) }
                    if let e = store.entry(id) { ShareLink(item: e.text) }
                    Button("Delete", systemImage: "trash", role: .destructive) { deleting = true }
                } label: { Image(systemName: "ellipsis") }
                .accessibilityLabel("More")
            }
        }
        .confirmationDialog("Delete this entry?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { router.open(.journal); store.remove(id) }
        }
        .pictureViewer($show, from: space)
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
