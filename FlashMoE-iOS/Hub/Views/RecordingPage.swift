/*
 * RecordingPage.swift — one recording: its line to slide along, three buttons, and its
 * chapters with the words inside. The sentence that's being said is bright; tap one to go
 * there. The ask box asks this recording, and the answer's times become marks on the line.
 */

import SwiftUI
import HubKit

struct RecordingPage: View {
    let id: UUID
    @State private var store = RecordingStore.shared

    var body: some View {
        RecordingBody(id: id, page: .recording(id))
            .screenBackground()
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let r = store.recording(id) {
                    ToolbarItem(placement: .topBarTrailing) { ShareRecording(recording: r) }
                }
            }
    }
}

struct ShareRecording: View {
    let recording: Recording
    @Environment(AppRouter.self) private var router

    var body: some View {
        Menu {
            ShareLink(item: RecordingStore.shared.url(recording)) { Label("Sound", systemImage: "waveform") }
            if !recording.lines.isEmpty {
                ShareLink(item: recording.shared) { Label("Words", systemImage: "text.alignleft") }
                Button("Quiz me on this", systemImage: "questionmark.square") { router.push(.quiz(QuizStore.shared.about(recording))) }
            }
        } label: { Image(systemName: "square.and.arrow.up") }
        .accessibilityLabel("Share")
    }
}

/// `page`: whose ask box is about it.
struct RecordingBody: View {
    let id: UUID
    let page: AppPage
    @Environment(AppRouter.self) private var router
    @State private var store = RecordingStore.shared
    @State private var desk: RecordingDesk
    @State private var stage = AskStage.shared
    @State private var title = ""
    @FocusState private var naming: Bool

    init(id: UUID, page: AppPage) {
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
                        Text(r.date.formatted(date: .abbreviated, time: .shortened))
                            .font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                    }
                    RecordingLine(desk: desk, length: r.duration)
                    RecordingButtons(player: desk.player)
                    if let e = r.error { TroubleLine(text: e, trouble: nil, fix: Fix(word: "Try again") { store.transcribe(id) }) }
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
            if r.error == nil { Button("Write it down") { store.transcribe(id) }.buttonStyle(.pillQuiet) }
        } else {
            let chapters = r.chapters ?? [], ranges = RecordingReading.lines(lines, in: chapters)
            if store.naming.contains(id) { ProgressRow(text: "Finding chapters") }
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
                            ForEach(ranges[k], id: \.self) { i in SaidLine(line: lines[i], number: i, desk: desk).id(i) }
                        }
                        .padding(.bottom, Theme.Space.l)
                        .transition(.opacity)
                    }
                    if !chapters.isEmpty { Hairline() }
                }
            }
            notes(r)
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
