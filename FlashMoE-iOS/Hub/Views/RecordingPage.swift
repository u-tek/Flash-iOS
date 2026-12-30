/*
 * RecordingPage.swift — one recording: its line to slide along, three buttons, and its
 * chapters with the words inside. The sentence that's being said is bright; tap one to go
 * there. With more than one voice, a name stands where someone else starts; tap it to give
 * them another. The ask box asks this recording, and the answer's times become marks on the
 * line. A talk by two voices (TalkMaker) has the same page, and can be heard while it's made.
 */

import SwiftUI
import HubKit

struct RecordingPage: View {
    let id: UUID
    @Environment(AppRouter.self) private var router
    @State private var store = RecordingStore.shared
    @State private var deleting = false

    var body: some View {
        RecordingBody(id: id, page: .recording(id))
            .screenBackground()
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let r = store.recording(id) {
                    ToolbarItem(placement: .topBarTrailing) { ShareRecording(recording: r) { deleting = true } }
                }
            }
            .confirmationDialog("Delete “\(store.recording(id)?.title ?? "")”?", isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if router.path.last == .recording(id) { router.path.removeLast() }
                    store.delete(id)
                }
            }
    }
}

/// The "…" of a recording that's open.
struct ShareRecording: View {
    let recording: Recording
    var delete: (() -> Void)? = nil

    var body: some View {
        MoreMenu(of: recording.title, ground: .bar) { RecordingActions(recording: recording, delete: delete) }
    }
}

/// What can be done with a recording: on its page, and on its tile.
struct RecordingActions: View {
    let recording: Recording
    var delete: (() -> Void)? = nil
    @Environment(\.roomForSources) private var room
    @State private var store = RecordingStore.shared

    var body: some View {
        let isMade = TalkMaker.shared.making != recording.id, hasWords = !recording.lines.isEmpty, isTalk = recording.talk != nil
        let isHeard = store.transcribing[recording.id] == nil
        if isMade { ShareLink(item: store.url(recording)) { Label("Share", systemImage: "square.and.arrow.up") } }
        if hasWords, isMade {
            Button("Quiz me on this", systemImage: "questionmark.square") { HubServices.shared.router.push(.quiz(QuizStore.shared.about(recording))) }
        }
        if hasWords, !isTalk {
            Button("Make a podcast", systemImage: "person.2.wave.2") { TalkMaker.shared.start(recording: recording, room: room) }
            if (recording.speakers?.count ?? 0) < 2 {
                Button("Tell speakers apart", systemImage: "person.wave.2") { store.findSpeakers(recording.id, asked: true) }
                    .disabled(store.finding.contains(recording.id) || !isHeard)
            }
        }
        if hasWords { ShareLink(item: recording.shared) { Label("Share as text", systemImage: "text.alignleft") } }
        if !isTalk { Button("Write it down again", systemImage: "arrow.clockwise") { store.transcribe(recording.id) }.disabled(!isHeard) }
        if let delete {
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
        }
    }
}

/// `page`: whose ask box is about it (nil: the chat's own box beside it).
struct RecordingBody: View {
    let id: UUID
    let page: AppPage?
    @Environment(AppRouter.self) private var router
    @State private var store = RecordingStore.shared
    @State private var desk: RecordingDesk
    @State private var stage = AskStage.shared
    @State private var title = ""
    @State private var talks = TalkMaker.shared
    /// the line whose speaker is getting a name, and the name so far
    @State private var renaming: Int?
    @State private var called = ""
    @FocusState private var naming: Bool

    init(id: UUID, page: AppPage?) {
        self.id = id; self.page = page
        _desk = State(initialValue: RecordingDesk.on(id))
    }

    var body: some View {
        if let r = store.recording(id) { content(r) } else { NothingYet("This recording was deleted") }
    }

    private func content(_ r: Recording) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        TextField("Name", text: $title, axis: .vertical)
                            .font(Theme.Typography.pageTitle).foregroundStyle(Theme.Palette.text)
                            .focused($naming).submitLabel(.done)
                            .onChange(of: title) { _, t in if t.contains("\n") { title = t.replacingOccurrences(of: "\n", with: ""); naming = false } }
                        Text(Self.when(r))
                            .font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                    }
                    VStack(alignment: .leading, spacing: Theme.Space.xl) {
                        RecordingLine(desk: desk, length: r.duration)
                        RecordingButtons(player: desk.player)
                    }
                    .readableOffFold(.infinity)
                    if let e = r.error { TroubleLine(text: e, trouble: nil, fix: fix(r)) }
                    words(r)
                }
                .padding(.horizontal, Theme.Space.page).padding(.top, Theme.Space.s).padding(.bottom, Theme.Space.xxl)
                .readableWidth()
            }
            .scrollDismissesKeyboard(.immediately)
            .roomForAskBox()
            .softTop()
            .onChange(of: desk.asked) { _, line in
                guard let line else { return }
                withAnimation(Theme.Motion.page) { reader.scrollTo(line, anchor: UnitPoint(x: 0.5, y: 0.3)) }
            }
        }
        .background { FollowsPlayer(desk: desk, lines: r.lines) }
        .onAppear { title = r.title; fillAskBox(); store.readChapters(id) }
        .onChange(of: r.title) { _, t in if !naming { withAnimation(Theme.Motion.quick) { title = t } } }
        .onChange(of: naming) { _, on in if !on { rename(r) } }
        .onDisappear {
            rename(r)
            if !router.path.contains(.recording(id)), stage.model(for: router.path.last).beside != .recording(id) { RecordingDesk.close(id) }
        }
    }

    /// When it was, and how much of a very long text two voices talked through.
    private static func when(_ r: Recording) -> String {
        let day = r.date.formatted(date: .abbreviated, time: .shortened)
        guard let part = r.talk?.covers else { return day }
        return day + ", the first \(part.formatted(.percent.precision(.fractionLength(0))))"
    }

    private func fix(_ r: Recording) -> Fix? {
        if r.talk == nil { return Fix(word: "Try again") { store.transcribe(id) } }
        return talks.canGoOn(id) ? Fix(word: "Go on") { talks.goOn(id) } : nil
    }

    private func rename(_ r: Recording) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { title = r.title } else if t != r.title { store.update(id) { $0.title = t } }
    }

    // MARK: chapters and words

    @ViewBuilder private func words(_ r: Recording) -> some View {
        let lines = r.lines
        if let soFar = store.transcribing[id] {
            ProgressRow(text: "Listening")
            if !soFar.isEmpty { Text(soFar).font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary) }
        } else if lines.isEmpty {
            if talks.making == id { beingMade } else if r.error == nil, r.talk == nil { Button("Write it down") { store.transcribe(id) }.buttonStyle(.pillQuiet) }
        } else {
            let chapters = r.chapters ?? [], ranges = RecordingReading.lines(lines, in: chapters)
            if store.naming.contains(id) { ProgressRow(text: "Finding chapters") }
            if store.finding.contains(id) { ProgressRow(text: "Telling speakers apart") }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(ranges.indices, id: \.self) { k in
                    let isOpen = chapters.isEmpty || desk.open.contains(k)
                    if !chapters.isEmpty {
                        ChapterRow(chapter: chapters[k], isOpen: isOpen, desk: desk, range: ranges[k]) {
                            withAnimation(Theme.Motion.pane) { desk.turn(k) }
                        }
                    }
                    if isOpen {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(ranges[k], id: \.self) { i in said(r, lines[i], i, isFirst: i == ranges[k].lowerBound).id(i) }
                        }
                        .padding(.bottom, Theme.Space.l)
                        .transition(.opacity)
                    }
                    if !chapters.isEmpty { Hairline() }
                }
            }
            if talks.making == id { beingMade } else if r.talk == nil { notes(r) }
        }
    }

    /// A line, with who says it over it when that's someone else than before, or a chapter starts.
    private func said(_ r: Recording, _ line: RecordingReading.Line, _ i: Int, isFirst: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let s = r.speakers, let who = isFirst ? s.who(i) : s.turn(at: i) {
                SpeakerName(name: s.name(who), text: $called, isTyping: renaming == i,
                            offers: { s.offers(store.knownNames(besides: id), typed: called == s.names[who] ? "" : called) },
                            onTap: {
                                callThem(called)   // the one that was being typed
                                called = s.names[who] ?? ""
                                withAnimation(Theme.Motion.quick) { renaming = i }
                            },
                            onName: { name in if renaming == i { callThem(name) } })
            }
            SaidLine(line: line, number: i, desk: desk)
        }
    }

    /// The speaker who's getting a name has one now.
    private func callThem(_ name: String) {
        guard let i = renaming else { return }
        withAnimation(Theme.Motion.quick) {
            renaming = nil
            if let who = store.recording(id)?.speakers?.who(i) { store.rename(id, speaker: who, to: name) }
        }
    }

    /// Two voices are still at it.
    private var beingMade: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            ProgressRow(text: talks.doing)
            Button("Stop") { talks.stop() }.buttonStyle(.pillQuiet)
        }
    }

    @ViewBuilder private func notes(_ r: Recording) -> some View {
        let isOpen = desk.open.contains(-1)
        if let soFar = store.writing[id] {
            ProgressRow(text: "Writing notes")
            if !soFar.isEmpty { MarkdownView(text: RecordingStore.body(soFar)) }
        } else if let n = r.notes {
            VStack(alignment: .leading, spacing: 0) {
                FoldRow(title: "Notes", symbol: "text.alignleft", isOpen: isOpen) { desk.turn(-1) }
                if isOpen { MarkdownView(text: n).transition(.opacity) }
            }
        } else {
            Button("Write notes") {
                guard let m = HubServices.shared.providers.resolvedDefault() else { stage.say("Pick a model first"); return }
                store.writeNotes(id, model: m)
                desk.open.formUnion([-1])
            }
            .buttonStyle(.pillQuiet)
        }
    }

    private func fillAskBox() {
        guard let page else { return }
        let desk = desk, router = router, id = id
        stage.model(for: page).asks("Ask this recording", questions: RecordingDesk.questions, asked: { desk.question }, run: desk.ask) { a in
            PageAnswer(asked: a, places: a.times.map { t in PageAnswer.Place(name: RecordingReading.clock(t)) { desk.go(to: t, in: RecordingStore.shared.recording(id)) } },
                       onChat: { desk.toChat(router) }, onClose: desk.forget)
        }
    }
}

// MARK: - its parts

/// How loud it was, as bars. Slide along to go anywhere; what an answer named stands under it.
private struct RecordingLine: View {
    let desk: RecordingDesk
    let length: Double
    @State private var held: Double?

    var body: some View {
        let long = max(1, desk.player.duration > 0 ? desk.player.duration : length)
        let part = held ?? min(1, desk.player.time / long)
        VStack(spacing: Theme.Space.s) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    bars.foregroundStyle(Theme.Palette.text.opacity(0.22))
                    bars.foregroundStyle(Theme.Palette.text)
                        .mask(alignment: .leading) { Rectangle().frame(width: g.size.width * part) }
                    ForEach(desk.question?.times ?? [], id: \.self) { t in
                        Circle().fill(Theme.Palette.text).frame(width: 7, height: 7)
                            .position(x: g.size.width * min(1, t / long), y: g.size.height + 2)
                            .transition(.scale)
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { d in
                            if held == nil { Feel.tick() }
                            held = min(1, max(0, d.location.x / max(1, g.size.width)))
                        }
                        .onEnded { _ in
                            if let h = held { desk.player.seek(h * long) }
                            held = nil
                        }
                )
            }
            .frame(height: 72)
            HStack {
                Text(RecordingReading.clock(part * long)).foregroundStyle(held == nil ? Theme.Palette.textSecondary : Theme.Palette.text)
                Spacer()
                Text(RecordingReading.clock(long)).foregroundStyle(Theme.Palette.textSecondary)
            }
            .font(Theme.Typography.meta).monospacedDigit()
        }
        .slidesItself()
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue(RecordingReading.clock(part * long))
        .accessibilityAdjustableAction { d in desk.player.seek(min(long, max(0, desk.player.time + (d == .increment ? 15 : -15)))) }
    }

    private var bars: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<RecordingDesk.bars, id: \.self) { i in
                let loud = i < desk.levels.count ? CGFloat(desk.levels[i]) : 0
                Pill().frame(maxWidth: .infinity).frame(height: 4 + 64 * loud)
            }
        }
        .frame(maxHeight: .infinity)
    }
}

private struct RecordingButtons: View {
    let player: RecordingPlayer

    var body: some View {
        HStack(spacing: Theme.Space.xxl) {
            Button { player.seek(max(0, player.time - 15)); Feel.tick() } label: {
                Image(systemName: "gobackward.15").font(.system(size: 22)).frame(width: 56, height: 56).contentShape(Circle())
            }
            .accessibilityLabel("Back 15 seconds")
            Button { player.toggle(); Feel.tick() } label: {
                Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 26))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(Theme.Palette.onProminent)
                    .frame(width: 68, height: 68).background(Theme.Palette.prominent, in: Circle())
            }
            .accessibilityLabel(player.playing ? "Pause" : "Play")
            Button { player.nextSpeed(); Feel.tick() } label: {
                Text(player.speed == 1 ? "1×" : player.speed == 1.5 ? "1.5×" : "2×").font(Theme.Typography.rowTitle).rolling(player.speed)
                    .frame(width: 56, height: 56).contentShape(Circle())
            }
            .accessibilityLabel("Speed")
        }
        .foregroundStyle(Theme.Palette.text)
        .buttonStyle(.press)
        .frame(maxWidth: .infinity)
    }
}

private struct ChapterRow: View {
    let chapter: RecordingReading.Chapter
    let isOpen: Bool
    let desk: RecordingDesk
    let range: Range<Int>
    let action: () -> Void

    var body: some View {
        let isOn = desk.now.map(range.contains) ?? false
        Button(action: action) {
            HStack(spacing: Theme.Space.m) {
                Text(chapter.title).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                    .multilineTextAlignment(.leading)
                if isOn, desk.player.playing { GlowDot(color: Theme.Glows.reading.a, size: 8).transition(.scale) }
                Spacer(minLength: Theme.Space.s)
                Text(RecordingReading.clock(chapter.start)).font(Theme.Typography.meta).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
                Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Palette.textTertiary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .animation(Theme.Motion.quick, value: isOn)
        .accessibilityValue(isOpen ? "Open" : "Closed")
    }
}

/// Who's talking. A tap gives them another name, or one from another recording.
private struct SpeakerName: View {
    let name: String
    @Binding var text: String
    let isTyping: Bool
    let offers: () -> [String]
    let onTap: () -> Void
    let onName: (String) -> Void
    @FocusState private var isOn: Bool

    var body: some View {
        if isTyping {
            VStack(alignment: .leading, spacing: 0) {
                TextField(name, text: $text)
                    .font(Theme.Typography.heading).foregroundStyle(Theme.Palette.text)
                    .textInputAutocapitalization(.words).autocorrectionDisabled()
                    .focused($isOn).submitLabel(.done)
                    .frame(minHeight: 44)
                    .onSubmit { onName(text) }
                Wrap(gap: Theme.Space.s) {
                    ForEach(offers(), id: \.self) { n in chip(n) }
                }
            }
            .padding(.top, Theme.Space.s)
            .onAppear { Task { isOn = true } }
            .onChange(of: isOn) { was, on in if was, !on { onName(text) } }
        } else {
            Button { Feel.tick(); onTap() } label: {
                Text(name).font(Theme.Typography.heading).foregroundStyle(Theme.Palette.textSecondary)
                    .frame(minHeight: 44, alignment: .bottomLeading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityHint("Gives them a name")
        }
    }

    private func chip(_ n: String) -> some View {
        Button { Feel.tick(); onName(n) } label: {
            Text(n).font(Theme.Typography.label).foregroundStyle(Theme.Palette.text)
                .padding(.horizontal, Theme.Space.l).frame(height: 34)
                .background(Theme.Palette.surfaceStrong, in: Pill())
                .frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle())
        }
        .buttonStyle(.press)
    }
}

/// One sentence. Bright while it's said.
private struct SaidLine: View {
    let line: RecordingReading.Line
    let number: Int
    let desk: RecordingDesk

    var body: some View {
        let isOn = desk.now == number, still = desk.now == nil
        Button { desk.player.play(from: line.start); Feel.tick() } label: {
            Text(line.text.trimmingCharacters(in: .whitespaces))
                .font(Theme.Typography.body).foregroundStyle(isOn || still ? Theme.Palette.text : Theme.Palette.textSecondary)
                .multilineTextAlignment(.leading)
                .padding(.vertical, Theme.Space.s)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .animation(Theme.Motion.quick, value: isOn)
        .accessibilityHint("Plays from here")
    }
}

/// Keeps track of the sentence that's being said, apart from the page: the time changes four times a second.
private struct FollowsPlayer: View {
    let desk: RecordingDesk
    let lines: [RecordingReading.Line]
    var body: some View {
        Color.clear.onChange(of: desk.player.time) { _, t in desk.follow(t, lines) }
    }
}
