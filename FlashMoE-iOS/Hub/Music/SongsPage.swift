/*
 * SongsPage.swift — Songs, the second side of Create: describe a song in the ask box and the phone
 * makes it. The wave is the player: a tap or a finger on it goes somewhere, and it grows while a
 * song is being made, which can be played as far as it has come. The other songs are under it, or
 * beside it on the unfolded Duo; half open it's a player on two halves (SongStand). Over the ask box: how long, the lyrics, and the questions that
 * fill all of it in (PromptBuilderView). Making and keeping them is SongMaker, playing them
 * SongPlayer.
 */

import SwiftUI
import HubKit

struct SongsPage: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var shelf = SongShelf.shared
    @State private var maker = SongMaker.shared
    @State private var downloads = DownloadManager.shared
    @State private var stage = AskStage.shared
    @State private var ask = AskStage.shared.model(for: .create)
    private let player = SongPlayer.shared

    /// for the next song
    @AppStorage("songs.length") private var length = 120
    @AppStorage("songs.lyrics") private var lyrics = ""
    /// They, or what's in the ask box, come from a song that's private (Song.isPrivate).
    @AppStorage("songs.private") private var isPrivate = false
    static var holdsPrivate: Bool { UserDefaults.standard.bool(forKey: "songs.private") }
    /// what the song that's being made was asked with, until it's there
    @AppStorage("songs.asked") private var asked = ""

    /// the one on the wave; nil: the one that's being made, or the newest
    @State private var picked: UUID?
    @State private var problem: String?
    @State private var showMenu = false
    @State private var writing = false
    @State private var talk: PromptTalk?
    @State private var renaming: Song?
    @State private var name = ""
    @State private var deleting: Song?
    @State private var dropping = false
    @State private var room = CGSize.zero
    @Environment(\.fold) private var fold
    /// standing: back at the page itself, for another song or a new one
    @State private var isBack = false
    @State private var showsLyrics = false

    /// The Duo stands like a laptop with a song on it. One that's being made has the page as it is, where it can be stopped.
    private var standing: SongFace? {
        guard fold.way == .laptop, !isBack, problem == nil, let id = shown, shelf.song(id) != nil else { return nil }
        return SongFace.of(id)
    }
    private func sung(_ face: SongFace) -> SongWords { SongWords(shelf.song(face.id)?.lyrics ?? "") }

    private var wide: Bool { sizeClass == .regular }

    private var shown: UUID? {
        if let picked, picked == maker.id || shelf.song(picked) != nil { return picked }
        return maker.id ?? shelf.songs.first?.id
    }

    var body: some View {
        page
            .sheet(isPresented: $writing) { LyricsSheet(lyrics: $lyrics, style: ask.text, seconds: length, isPrivate: isPrivate) }
            .sheet(item: $talk) { t in PromptBuilderView(talk: t, uses: "Use it", onUse: use) }
            .deletesSongModel($dropping)
            .alert("Rename song", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { s in
                TextField("Title", text: $name)
                Button("Save") { shelf.rename(s.id, name) }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Delete this song?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { s in
                Button("Delete", role: .destructive) { withAnimation(Theme.Motion.quick) { shelf.delete(s.id) } }
                Button("Cancel", role: .cancel) {}
            }
            .onAppear(perform: begin)
            .onChange(of: downloads.activeDownload?.status) { maker.prepare() }
            .onChange(of: maker.problem) { _, p in problem = p }
            .onChange(of: lyrics.isEmpty) { forget() }
            .onChange(of: standing != nil, initial: true) { _, on in
                if on { stage.takeCursorOut() }
                withAnimation(Theme.Motion.page) { ask.isAway = on }
            }
            .onAppear { ask.isAway = standing != nil }   // back from a page over it
            .onChange(of: fold.way) { isBack = false }
            .onDisappear {
                ask.isAway = false
                // Pictures has the same ask box, and a "Help me" that any model may answer
                if isPrivate, !maker.isBusy, !ask.text.isEmpty { asked = ask.text; ask.text = "" }
            }
    }

    private var page: some View {
        ZStack(alignment: .top) {
            if let face = standing { stand(face) } else if wide { columns } else { column }
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if maker.isReady, !maker.isBusy, standing == nil { chips.transition(.opacity.combined(with: .offset(y: 16))) }
        }
        .animation(Theme.Motion.pop, value: maker.isBusy)
        .animation(Theme.Motion.page, value: maker.id)
        .roomForAskBox(standing == nil)
        .screenBackground()
        .modifier(SongLid())
        .toolbar {
            if let face = standing {
                ToolbarItem(placement: .principal) { titled(face) }
                    .sharedBackgroundVisibility(.hidden)
                if let s = shelf.song(face.id) { ToolbarItem(placement: .topBarTrailing) { SongShare(song: s) } }
            } else {
                ToolbarItem(placement: wide ? .topBarLeading : .principal) { modelTitle }
                    .sharedBackgroundVisibility(.hidden)   // the pill has its own glass
            }
        }
    }

    // MARK: standing

    private func stand(_ face: SongFace) -> some View {
        let words = sung(face)
        return TwoSides(AnyLayout(VStackLayout(spacing: Theme.Space.l)), laptop: true, at: .top) { _ in
            SongStandTop(face: face, words: words, showsLyrics: showsLyrics)
        } second: { _ in
            SongStandKeys(face: face, hasWords: !words.lines.isEmpty, showsLyrics: $showsLyrics,
                          again: maker.isReady && !maker.isBusy ? { useAgain(face.id) } : nil) { withAnimation(Theme.Motion.page) { isBack = true } }
        }
    }

    private func useAgain(_ id: UUID) {
        guard let s = shelf.song(id) else { return }
        again(s)
        withAnimation(Theme.Motion.page) { isBack = true }
    }

    private func titled(_ face: SongFace) -> some View {
        VStack(spacing: 1) {
            Text(face.title).font(Theme.Typography.rowTitle.weight(.semibold)).foregroundStyle(Theme.Palette.text)
            let facts = shelf.song(face.id)?.facts ?? []
            if !facts.isEmpty { Text(facts.joined(separator: " · ")).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary) }
        }
        .lineLimit(1)
        .frame(maxWidth: 360)
    }

    private var modelTitle: some View {
        ModelTitle(label: maker.hasModel ? SongModel.name : "Get a model",
                   color: !maker.hasModel ? Theme.Palette.textTertiary : maker.isBusy ? Theme.Glows.image.a : Theme.Glows.ready.a) {
            stage.takeCursorOut()
            showMenu = true
        }
        .popover(isPresented: $showMenu) {
            SongMenu(problem: $problem) { dropping = true }.presentationCompactAdaptation(.popover)
        }
    }

    // MARK: the page

    private var column: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                top
                list
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.bottom, Theme.Space.l)
        }
        .scrollBounceBehavior(.basedOnSize)
        .softTop()
        .scrollDismissesKeyboard(.interactively)
    }

    /// The wave at the left and every song beside it; open like a book, its lines before them.
    private var columns: some View {
        TwoSides(AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Space.xxxl)), open: true, at: .top) { _ in
            ScrollView { VStack(alignment: .leading, spacing: Theme.Space.xl) { top } }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
                .frame(maxWidth: .infinity)
        } second: { way in
            if way == .book, let face = shown.flatMap({ SongFace.of($0) }), case let words = sung(face), !words.lines.isEmpty {
                SongLyrics(face: face, words: words) { list.padding(.top, Theme.Space.xxl) }
            } else if !shelf.songs.isEmpty {
                ScrollView { list }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicators(.hidden)
                    .frame(width: way == .none ? 290 : nil)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .padding(.horizontal, Theme.Space.page)
    }

    @ViewBuilder private var top: some View {
        if let problem, !maker.isBusy { ErrorNotice(text: problem) }
        if !maker.isReady { SongModelCard(problem: $problem) }
        if let id = shown, let face = SongFace.of(id) {
            wave { SongWaveView(face: face, rise: height - 62).padding(.horizontal, wide ? Theme.Space.xxl + Theme.Space.xs : Theme.Space.xl + Theme.Space.xs) }
            controls(face)
        } else if maker.isReady {
            wave { Image(systemName: "music.note").font(.system(size: 44, weight: .light)).foregroundStyle(Theme.Palette.textTertiary).accessibilityHidden(true) }
        }
    }

    /// Lower where there's little room, so what's under it can be seen.
    private var height: CGFloat { wide ? min(330, max(180, room.height - 96)) : 212 }

    private func wave(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(Theme.Palette.card, in: RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous))
    }

    private func controls(_ face: SongFace) -> some View {
        HStack(spacing: Theme.Space.l) {
            SongPlayButton(face: face, side: 56)
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text(face.title).font(Theme.Typography.body.weight(.semibold)).foregroundStyle(Theme.Palette.text)
                SongLine(face: face)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .contextMenu { if let s = shelf.song(face.id) { choices(s) } }
            HStack(spacing: 0) {
                SongLidButton()
                if let s = shelf.song(face.id) {
                    SongShare(song: s)
                    MoreMenu(of: s.title) { choices(s) }
                }
            }
        }
    }

    // MARK: the songs

    /// All of them on the unfolded Duo; elsewhere without the one on the wave.
    private var list: some View {
        let now = shown, making = maker.id
        return LazyVStack(spacing: 0) {
            if let making, wide || making != now { row(making, maker.title, Songs.clock(maker.seconds), isNow: making == now) }
            ForEach(shelf.songs) { s in
                if wide || s.id != now {
                    row(s.id, s.title, Songs.clock(s.seconds), isNow: s.id == now, song: s).contextMenu { choices(s) }
                }
            }
        }
    }

    private func row(_ id: UUID, _ title: String, _ clock: String, isNow: Bool, song: Song? = nil) -> some View {
        VStack(spacing: 0) {
            if !wide { Hairline() }
            HStack(spacing: Theme.Space.xs) {
                Button {
                    withAnimation(Theme.Motion.quick) { picked = id; isBack = false }
                    player.play(id)
                } label: {
                    HStack(spacing: Theme.Space.m) {
                        Text(title).font(Theme.Typography.body.weight(isNow ? .semibold : .regular)).foregroundStyle(Theme.Palette.text)
                        Spacer(minLength: 0)
                        Text(clock).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
                    }
                    .lineLimit(1)
                    .frame(minHeight: 59)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityAddTraits(isNow ? .isSelected : [])
                if let song { MoreMenu(of: title) { choices(song) } }
            }
            if wide { Hairline() }
        }
    }

    /// What can be done with a song.
    @ViewBuilder private func choices(_ s: Song) -> some View {
        if maker.isReady, !maker.isBusy { Button("Use again", systemImage: "arrow.uturn.backward") { again(s) } }
        Button("Rename", systemImage: "pencil") { name = s.title; renaming = s }
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = s }
    }

    // MARK: the next one

    private var chips: some View {
        SongChips(length: $length, hasLyrics: !lyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  onLyrics: { stage.takeCursorOut(); writing = true }, onHelp: help)
    }

    private func help() {
        stage.takeCursorOut()
        talk = PromptTalk(.song, idea: ask.text.trimmingCharacters(in: .whitespacesAndNewlines), isPrivate: isPrivate)
    }

    /// What the questions led to.
    private func use(_ b: PromptBuilder.Built) {
        ask.text = b.prompt
        if let s = b.length { length = Songs.nearest(s) }
        // put together without a model there are no words in it: the ones that are there stay
        if b.lyrics == lyrics || b.lyrics.isEmpty && talk?.isPlain == true { return }
        let had = lyrics
        lyrics = b.lyrics
        if !had.isEmpty { stage.say(b.lyrics.isEmpty ? "Lyrics cleared" : "New lyrics", undo: { lyrics = had }) }
    }

    private func again(_ s: Song) {
        ask.text = s.style
        lyrics = s.lyrics
        length = Songs.nearest(Int(s.seconds))
        isPrivate = s.isPrivate == true || isSealed(s)
    }

    /// Its chat was sealed after it was made.
    private func isSealed(_ s: Song) -> Bool {
        HubServices.shared.store.conversations.contains { c in
            c.sealed && c.messages.contains { m in m.toolResults.contains { SongNote.id(in: $0.content) == s.id } }
        }
    }

    /// Nothing is left of a private song's words.
    private func forget() {
        if isPrivate, ask.text.isEmpty, lyrics.isEmpty, asked.isEmpty { isPrivate = false }
    }

    private func make() {
        let style = ask.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !style.isEmpty, maker.isReady, !PhoneWork.isTaken else { return }
        asked = style
        ask.text = ""
        stage.takeCursorOut()
        stage.sent()
        picked = nil
        isBack = false
        problem = nil
        let words = lyrics, long = length, own = isPrivate
        Task {
            do {
                try await maker.make(style: style, lyrics: words, seconds: long, isPrivate: own)
                asked = ""
                forget()
                Feel.done()
            } catch {
                if !(error is CancellationError) { problem = error.localizedDescription }
                putBack()
            }
        }
    }

    /// Nothing came of the last one, or the app was closed while it was made: it can be asked for
    /// again.
    private func putBack() {
        guard !asked.isEmpty, !maker.isBusy, WidgetShelf.shared.side == .songs else { return }
        if ask.text.isEmpty { ask.text = asked }
        asked = ""
    }

    private func begin() {
        putBack()
        maker.prepare()
        fillAskBox()
        if let id = shelf.opens { picked = id; shelf.opens = nil } else if picked == nil, player.isPlaying { picked = player.current }
        if let p = maker.problem { problem = p }
    }

    /// What the ask box does on this page.
    private func fillAskBox() {
        ask.configure { a in
            a.modes = [.chat]
            a.mode = .chat
            a.placeholder = "Describe a song"
            a.attachments = []
            a.allowsAttachments = false
            a.photosOnly = false
            a.light = { SongMaker.shared.light ?? (problem != nil ? .error : .rest) }
            a.isRunning = { SongMaker.shared.isBusy }
            a.canSend = { !PhoneWork.isTaken }
            a.onSend = make
            a.onStop = { SongMaker.shared.cancel() }
            a.onTyping = { if $0.isEmpty { forget() } }
            a.onVoice = nil
        }
    }
}

/// Where in the song it is, or how far it has come.
private struct SongLine: View {
    let face: SongFace
    private let player = SongPlayer.shared
    private let maker = SongMaker.shared

    var body: some View {
        Text(face.isMaking ? maker.status : SongShelf.shared.song(face.id)?.line(at: player.time(face.id)) ?? "")
            .font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
    }
}

/// Shares the sound, under the song's title.
private struct SongShare: View {
    let song: Song
    @State private var file: URL?

    var body: some View {
        ShareLink(item: file ?? SongShelf.shared.url(song)) { ActionIcon.icon("square.and.arrow.up") }
            .buttonStyle(.press)
            .accessibilityLabel("Share")
            .task(id: song.id.uuidString + song.title) { file = SongShelf.shared.named(song) }
    }
}

// MARK: - over the ask box

/// How long the next song is (a tap opens the choices out in its place), its lyrics, and help.
private struct SongChips: View {
    @Binding var length: Int
    let hasLyrics: Bool
    let onLyrics: () -> Void
    /// asks what it should be, and writes all of it
    let onHelp: () -> Void
    @State private var unfolded = false
    private static let height: CGFloat = 38

    var body: some View {
        HStack(spacing: 0) {
            if unfolded {
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(Songs.lengths, id: \.self) { s in
                            chip(Songs.name(length: s), on: s == Songs.nearest(length)) { length = s; unfold(false) }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .slidesItself()
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .leading)))
            } else {
                chip(Songs.name(length: Songs.nearest(length))) { unfold(true) }.accessibilityLabel("Length, \(Songs.name(length: Songs.nearest(length)))")
                chip("Lyrics", on: hasLyrics, action: onLyrics)
                chip("Help me", action: onHelp).accessibilityHint("Asks a few questions and writes the song down")
            }
        }
        .padding(3)
        .fixedSize(horizontal: !unfolded, vertical: true)
        .clipShape(Pill())
        .glassPane((Self.height + 6) / 2)
        .frame(maxWidth: 680, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Theme.Space.askBox)
        .padding(.bottom, Theme.Space.s)
        .sensoryFeedback(.selection, trigger: length)
    }

    private func unfold(_ on: Bool) { withAnimation(Theme.Motion.pop) { unfolded = on } }

    private func chip(_ title: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Theme.Typography.line.weight(on ? .semibold : .medium)).monospacedDigit().lineLimit(1)
                .foregroundStyle(Theme.Palette.text)
                .padding(.horizontal, Theme.Space.l)
                .frame(height: Self.height)
                .background(on ? Theme.Palette.selected : .clear, in: Pill())
                .contentShape(Pill())
        }
        .buttonStyle(.press)
        .fixedSize()
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Opens out of the model's name: how big it is and whose, its download or what deletes it.
private struct SongMenu: View {
    @Binding var problem: String?
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    private let maker = SongMaker.shared

    var body: some View {
        VStack(spacing: 0) {
            if maker.hasModel {
                PaneRow(title: SongModel.name, symbol: ModelPlace.phone.symbol, value: Bytes.text(SongModel.kept), selected: true) { dismiss() }
            } else if Coming.of(SongModel.id) == nil {
                PaneRow(title: "Download", symbol: "arrow.down.circle", value: Bytes.text(SongModel.download)) { dismiss(); get() }
            }
            PaneRow(title: "acemusic.ai", symbol: "arrow.up.right") { dismiss(); openURL(SongModel.site) }
            if maker.hasModel {
                PaneRow(title: "Delete", symbol: "trash") {
                    dismiss()
                    // closed first: it asks in an alert of its own
                    Task { try? await Task.sleep(for: .milliseconds(420)); onDelete() }
                }
            }
        }
        .padding(Theme.Space.s + 2)
        .frame(width: 300)
    }

    private func get() {
        problem = nil
        Task { do { try await SongModel.startDownload() } catch { problem = error.localizedDescription } }
    }
}

// MARK: - the lyrics

struct LyricsSheet: View {
    @Binding var lyrics: String
    /// what the song is like, as far as it's been said
    let style: String
    let seconds: Int
    /// only a model on the phone or the PC may read them
    let isPrivate: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var writing: Task<Void, Never>?
    @State private var problem: String?
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                TextEditor(text: $lyrics)
                    .scrollContentBackground(.hidden)
                    .focused($typing)
                    .font(Theme.Typography.body).lineSpacing(5)
                    .foregroundStyle(Theme.Palette.text)
                    .padding(.horizontal, -5)   // its own inset
                    .opacity(writing == nil ? 1 : 0.4)
                    .disabled(writing != nil)
                    .accessibilityLabel("Lyrics")
                if let problem { ErrorNotice(text: problem) }
                HStack(spacing: Theme.Space.s + 2) {
                    part("Verse")
                    part("Chorus")
                    part("Bridge")
                }
                .disabled(writing != nil)
                if writing == nil {
                    Button("Write them for me", action: write).buttonStyle(.wideMain).disabled(PhoneWork.isTaken)
                } else {
                    Button("Stop", action: stop).buttonStyle(.wideQuiet)
                }
            }
            .padding(.horizontal, Theme.Space.xl + Theme.Space.xs)
            .padding(.bottom, Theme.Space.l)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .background(Theme.Palette.background)
            .navigationTitle("Lyrics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Clear") { lyrics = "" }.disabled(lyrics.isEmpty || writing != nil) }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.large])
        .onDisappear(perform: stop)
    }

    private func part(_ name: String) -> some View {
        Button(name) {
            Feel.tick()
            lyrics = Songs.adding(name.lowercased(), to: lyrics)
            typing = true
        }
        .buttonStyle(.pillQuiet)
    }

    /// The model that answers chats writes them, around what's there.
    private func write() {
        typing = false
        problem = nil
        let had = lyrics, about = style, long = seconds, own = isPrivate
        writing = Task {
            do {
                let said = try await PromptTalk.model(isPrivate: own).ask(PromptBuilder.wordsAsked(style: about, have: had), system: PromptBuilder.wording(seconds: long), maxTokens: 900, lively: true)
                guard !Task.isCancelled else { return }
                if let words = PromptBuilder.words(in: said) { lyrics = words; Feel.done() } else { problem = "No words came back. Try again." }
            } catch {
                if Task.isCancelled { return }
                if !(error is CancellationError) { problem = error.localizedDescription }
            }
            writing = nil
        }
    }

    private func stop() { writing?.cancel(); writing = nil }
}
