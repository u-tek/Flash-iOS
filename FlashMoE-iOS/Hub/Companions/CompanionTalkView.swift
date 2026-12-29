/*
 * CompanionTalkView.swift — talking with one of them: messages the way people text, their photos
 * and voice notes, and the checklist that opens when you ask for a photo.
 */

import AVFoundation
import SwiftUI
import HubKit

struct CompanionTalkView: View {
    let id: UUID
    @Environment(ConversationStore.self) private var store
    @Environment(ProviderStore.self) private var providers
    @Environment(ChatRunner.self) private var runner
    @Environment(AppRouter.self) private var router
    @Environment(\.isCover) private var cover
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var stage = AskStage.shared
    @State private var pictures = CompanionPictures.shared
    @State private var chat: UUID?
    @State private var picking = false
    @State private var asking: Asking?
    @State private var show: PictureShow?
    @Namespace private var space

    @State private var flight = CompanionFlight.shared
    /// What a photo that's being asked for should be.
    @State private var wish = Wish()
    /// Goes up when their first picture has been laid down: the portrait nods.
    @State private var nods = 0
    /// What was there when the page opened stands still; only what comes after grows in.
    @State private var settled = false

    struct Asking: Identifiable { let id = UUID(); let said: String }

    @MainActor @Observable
    final class Wish {
        /// "Send me a photo" was tapped: what kind comes next.
        var isOpen = false
        var takenAs: String?
        var place: String?
        func clear() { isOpen = false; takenAs = nil; place = nil }
    }

    private var ask: AskModel { stage.model(for: .companion(id)) }
    private var companion: Companion? { CompanionStore.shared.companion(id) }
    private var conversation: Conversation? { store.conversation(chat) }
    private var isActive: Bool { chat != nil && runner.activeConversation == chat }

    private var light: LightState {
        if isActive { return ModelActivity.shared.light ?? .thinking }
        if let p = pictures.progress(pictures.photo(of: id)) { return .image(p) }
        if let last = conversation?.messages.last, last.role == .assistant, last.error != nil { return .error }
        return .rest
    }

    var body: some View {
        let lines = TalkLine.lines(conversation?.messages ?? [])
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(lines) { l in row(l) }
                if flight.greeting == id || isActive && (conversation?.messages.last?.role != .assistant || conversation?.messages.last?.text.isEmpty == true) {
                    TypingDots().padding(.top, Theme.Space.s).transition(.scale(scale: 0.7, anchor: .bottomLeading).combined(with: .opacity))
                }
                if pictures.photo(of: id) != nil || PCLink.shared.awaitsPhoto(of: id) {
                    ComingPhoto(job: pictures.photo(of: id)).modifier(Print(isOn: theirs.isEmpty && Moment.isFirstPicture(of: id, sent: 0))).padding(.top, Theme.Space.s).transition(.scale(scale: 0.8, anchor: .bottomLeading).combined(with: .opacity))
                }
                if let p = pictures.problems[id] { ErrorNotice(text: p).padding(.top, Theme.Space.m) }
            }
            .padding(.horizontal, sizeClass == .regular ? Theme.Space.xxxl : Theme.Space.page)
            .padding(.vertical, Theme.Space.m)
            .readableWidth()
            .animation(settled ? Theme.Motion.pop : nil, value: lines.count)
            .animation(Theme.Motion.pop, value: isActive || flight.greeting == id)
            .animation(Theme.Motion.pop, value: pictures.photo(of: id)?.id)
        }
        .defaultScrollAnchor(.bottom)
        .softTop()
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            if cover || sizeClass == .regular {
                who.padding(.leading, sizeClass == .regular ? Theme.Space.xxxl : Theme.Space.page).padding(.vertical, Theme.Space.s)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background { Backdrop().ignoresSafeArea() }
            }
        }
        .roomForAskBox()
        .screenBackground()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !cover, sizeClass != .regular {
                ToolbarItem(placement: .topBarLeading) { who }.sharedBackgroundVisibility(.hidden)
            }
        }
        .pictureViewer($show, from: space)
        .sheet(isPresented: $picking) {
            ModelsSheet(selection: Binding(get: { conversation?.model ?? providers.resolvedDefault() },
                                               set: { ref in if let chat { store.update(chat, touch: false) { $0.model = ref } } }))
        }
        .sheet(item: $asking) { a in
            if let companion { PhotoAskSheet(id: id, companion: companion, said: a.said, back: { ask.text = $0 }, send: sendAsk) }
        }
        .task { await providers.refreshLocalModels() }
        .task {
            try? await Task.sleep(for: .seconds(0.6))
            settled = true
        }
        .onAppear {
            chat = CompanionStore.shared.chat(with: id)
            if let chat { store.opened(chat) }
            fillAskBox()
            if let companion, companion.textsFirst, companion.writes != .never { BackgroundRun.requestNotifications() }
            if flight.greeting != id {
                // the app was closed before they said hello
                if let companion, companion.owesPhoto, conversation?.messages.isEmpty == true { flight.start(companion) } else { pictures.first(id) }
            }
        }
        .onDisappear { if let chat { store.closed(chat) } }
    }

    private var who: some View {
        Button { stage.takeCursorOut(); router.push(.companionAbout(id)) } label: {
            HStack(spacing: Theme.Space.m) {
                if let companion {
                    CompanionFace(companion: companion, side: 40).frame(width: 40, height: 40).clipShape(Circle())
                        .scaleEffect(flight.going == id ? 1.25 : 1).opacity(flight.going == id ? 0 : 1)
                        .animation(Theme.Motion.pop, value: flight.going)
                        .modifier(Nods(times: nods))
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { flight.to = $0 }
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: Theme.Space.s) {
                            Text(companion.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.Palette.text)
                            if companion.explicit, CompanionStore.shared.isAdult {
                                Text("18+").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.Palette.textSecondary)
                                    .padding(.horizontal, 5).padding(.vertical, 1).overlay { Pill().strokeBorder(Theme.Palette.hairlineStrong) }
                                    .accessibilityLabel("Explicit is on")
                            }
                        }
                        TimelineView(.everyMinute) { t in
                            Text(isActive ? "Typing" : companion.doing(at: t.date)).font(.system(size: 14)).foregroundStyle(Theme.Palette.textSecondary)
                        }
                    }
                    .lineLimit(1).fixedSize()
                }
            }
            .frame(minHeight: Theme.Size.iconButton)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityHint("About them")
    }

    // MARK: the lines

    @ViewBuilder private func row(_ l: TalkLine) -> some View {
        Group {
            switch l.what {
            case .time(let t):
                Text(t).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary).frame(maxWidth: .infinity).padding(.vertical, Theme.Space.s)
            case .text(let t):
                Text(Self.styled(t)).font(Theme.Typography.body)
                    .foregroundStyle(l.mine ? Theme.Palette.onProminent : Theme.Palette.text)
                    .padding(.horizontal, Theme.Space.xl - 1).padding(.vertical, Theme.Space.m)
                    .background(l.mine ? Theme.Palette.prominent : Theme.Palette.surfaceStrong, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .contextMenu { Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = t } }
                    .containerRelativeFrame(.horizontal, alignment: l.mine ? .trailing : .leading) { w, _ in min(w, Theme.Size.readableWidth) * 0.76 }
            case .photo(let a):
                Button { show = PictureShow(photos, first: a.id) } label: {
                    AttachmentThumb(attachment: a, side: 245).frame(width: 196, height: 245).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .modifier(GrowsFrom(id: a.id, space: space, radius: 22))
                }
                .buttonStyle(.press)
                .accessibilityLabel(a.displayName)
                .modifier(Print(isOn: !l.mine && isFirst(a), settles: true) { Moment.showed(id); nods += 1 })
            case .voice(let a): VoiceNote(attachment: a)
            case .file(let a): AttachmentChip(attachment: a)
            case .error(let e):
                if let c = conversation, c.messages.last?.trouble?.kind == .noModel { GetModelCard() }
                else { TroubleLine(text: e, trouble: conversation?.messages.last?.trouble, fix: conversation.flatMap { Fixes.fix(for: $0) }) }
            }
        }
        .frame(maxWidth: .infinity, alignment: l.mine ? .trailing : .leading)
        .padding(.top, l.turns ? Theme.Space.xl : Theme.Space.s)
        .transition(.scale(scale: 0.7, anchor: l.mine ? .bottomTrailing : .bottomLeading).combined(with: .opacity))
    }

    /// The pictures they sent.
    private var theirs: [Attachment] { (conversation?.messages ?? []).filter { $0.role == .assistant }.flatMap(\.attachments).filter { $0.kind == .image } }

    private func isFirst(_ a: Attachment) -> Bool {
        let all = theirs
        return all.first?.id == a.id && Moment.isFirstPicture(of: id, sent: all.count - 1)
    }

    private var photos: [Attachment] { (conversation?.messages ?? []).flatMap(\.attachments).filter { $0.kind == .image } }

    static func styled(_ t: String) -> AttributedString {
        (try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(t)
    }

    // MARK: the ask box

    private func fillAskBox() {
        ask.configure { a in
            a.modes = [.chat]; a.mode = .chat
            a.placeholder = "Message \(companion?.name ?? "")"
            a.photosOnly = true
            a.chat = chat
            a.queues = true
            a.voiceSymbol = "phone.fill"
            a.actions = {
                [ComposerAction(title: "A photo from \(companion?.name ?? "them")", symbol: "person.crop.square", kind: .button({ asking = Asking(said: "") })),
                 ComposerAction(title: ModelTitle.short(providers.label(conversation?.model ?? providers.resolvedDefault())), symbol: "cpu", kind: .button({ picking = true }))]
            }
            a.chips = chips
            a.light = { light }
            a.isRunning = { isActive }
            a.canTalk = { !runner.isRunning }
            a.waiting = { conversation?.waiting ?? [] }
            a.canSendNow = { chat.map(runner.canSendNow(in:)) ?? false }
            a.onSendNow = { m in if let chat { runner.sendNow(m, in: chat) } }
            a.onDrop = { m in if let chat { runner.drop(m, in: chat) } }
            a.onStop = { runner.stop() }
            a.onSend = send
            a.onVoice = { stage.takeCursorOut(); if let chat { VoiceStage.shared.start(chat) } }
        }
    }

    private func send() {
        guard let chat else { return }
        let text = ask.text, files = ask.attachments
        ask.text = ""; ask.attachments = []
        if files.isEmpty, let c = companion, c.skills.contains(.photos), PhotoAsk.wanted(text) {
            stage.takeCursorOut()
            if canSend(c) { sendAsk(wished(c, text), nil, text) } else { asking = Asking(said: text) }
            return
        }
        wish.clear()
        stage.sent()
        router.lastInteraction = Date()
        runner.submit(text, attachments: files, mode: .chat, in: chat)
    }

    // MARK: asking for a photo

    private func canSend(_ c: Companion) -> Bool { c.face != nil && CompanionPictures.canSend(c) }

    /// Over the box, with the cursor in it: "Send me a photo" while it's empty, then what kind. While a photo is being
    /// asked for in words, what kind and where go along with it.
    private func chips(_ typing: Bool) -> [AskChip] {
        guard let c = companion, c.skills.contains(.photos), !isActive, flight.greeting != id, pictures.photo(of: id) == nil, !PCLink.shared.awaitsPhoto(of: id) else { return [] }
        let isEmpty = ask.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if isEmpty, !wish.isOpen {
            guard typing else { return [] }
            return [AskChip(title: "Send me a photo", symbol: "camera") { if canSend(c) { wish.isOpen = true } else { asking = Asking(said: "") } },
                    AskChip(title: "How was your day?") { ask.text = "How was your day?"; send() }]
        }
        guard isEmpty || PhotoAsk.wanted(ask.text) else { return [] }
        let all = AskChip(title: "All", symbol: "slider.horizontal.3") { let t = ask.text; ask.text = ""; wish.clear(); stage.takeCursorOut(); asking = Asking(said: t) }
        let kinds = CompanionChoices.askKinds.map { k in
            AskChip(title: k, isOn: wish.takenAs == k.lowercased()) {
                if isEmpty { wish.takenAs = k.lowercased(); sendAsk(wished(c, ""), nil, "") }
                else { wish.takenAs = wish.takenAs == k.lowercased() ? nil : k.lowercased() }
            }
        }
        guard !isEmpty else { return [AskChip(title: "Close", symbol: "xmark") { wish.clear() }] + kinds + [all] }
        let places = CompanionChoices.askPlaces.prefix(5).enumerated().map { i, p in
            AskChip(title: p, isOn: wish.place == p.lowercased(), starts: i == 0) { wish.place = wish.place == p.lowercased() ? nil : p.lowercased() }
        }
        return Array(kinds.prefix(4)) + places + [all]
    }

    /// What they usually send, with what was said and tapped.
    private func wished(_ c: Companion, _ said: String) -> PhotoAsk {
        var a = PhotoAsk(c.photos, hour: Calendar.current.component(.hour, from: Date()))
        a.fill(from: said)
        if let k = wish.takenAs { a.takenAs = k }
        if let p = wish.place { a.place = p }
        return a
    }

    /// The photo was asked for: that stands in the chat, and it starts to appear under it.
    private func sendAsk(_ p: PhotoAsk, _ own: String?, _ said: String) {
        guard let chat else { return }
        let words = said.isEmpty ? "Send me a photo? \(p.takenAs.prefix(1).uppercased() + p.takenAs.dropFirst()), \(p.place)" : said
        stage.sent()
        store.update(chat) { $0.messages.append(.user(words)) }
        if own == nil { CompanionStore.shared.update(id) { $0.photos.keep(p) } }
        wish.clear()
        pictures.photo(id, p, words: own)
    }
}

/// One thing in the chat: a bubble, a photo, a time.
struct TalkLine: Identifiable {
    enum What { case time(String), text(String), photo(Attachment), voice(Attachment), file(Attachment), error(String) }
    let id: String
    let mine: Bool
    let what: What
    /// The other one speaks from here on.
    var turns = false

    static func lines(_ messages: [Message]) -> [TalkLine] {
        var out: [TalkLine] = [], last: Date?, side: Bool?
        for m in messages where m.role == .user || m.role == .assistant {
            var new: [What] = []
            for a in m.attachments { new.append(a.kind == .image ? .photo(a) : a.mimeType.hasPrefix("audio/") ? .voice(a) : .file(a)) }
            let mine = m.role == .user
            if mine { if !m.text.isEmpty { new.append(.text(m.text)) } }
            else { new += CompanionVoice.shown(m.text).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { What.text($0) } }
            if let e = m.problem, m.id == messages.last?.id { new.append(.error(e)) }
            guard !new.isEmpty else { continue }
            if last.map({ m.createdAt.timeIntervalSince($0) > 45 * 60 }) ?? true {
                out.append(TalkLine(id: "\(m.id)-t", mine: false, what: .time(stamp(m.createdAt))))
                side = nil
            }
            last = m.createdAt
            for (i, w) in new.enumerated() {
                out.append(TalkLine(id: "\(m.id)-\(i)", mine: mine, what: w, turns: side != nil && side != mine))
                side = mine
            }
        }
        return out
    }

    private static func stamp(_ d: Date) -> String {
        let c = Calendar.current, time = d.formatted(date: .omitted, time: .shortened)
        if c.isDateInToday(d) { return time }
        if c.isDateInYesterday(d) { return "Yesterday \(time)" }
        return "\(d.formatted(.dateTime.weekday(.wide).day().month())) \(time)"
    }
}

/// Three dots while they write.
private struct TypingDots: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(Theme.Palette.textSecondary).frame(width: 7, height: 7)
                    .phaseAnimator(still ? [1.0] : [0.35, 1.0]) { v, p in v.opacity(p) } animation: { _ in .easeInOut(duration: 0.5).delay(Double(i) * 0.15) }
            }
        }
        .padding(.horizontal, Theme.Space.xl).frame(height: 42)
        .background(Theme.Palette.surfaceStrong, in: Pill())
        .accessibilityLabel("Typing")
    }
}

/// The portrait at the top, when their first picture has come.
private struct Nods: ViewModifier {
    let times: Int
    private struct Look { var scale: CGFloat = 1 }

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: Look(), trigger: times) { v, l in v.scaleEffect(l.scale) } keyframes: { _ in
            KeyframeTrack(\.scale) {
                CubicKeyframe(1.3, duration: 0.2)
                SpringKeyframe(1, duration: 0.36, spring: Spring(response: 0.36, dampingRatio: 0.6))
            }
        }
    }
}

/// A photo on its way: its bubble is there at once, and it gets sharper where it stands.
private struct ComingPhoto: View {
    /// Nil: the user's computer makes it.
    let job: CompanionPictures.Job?

    var body: some View {
        let value = CompanionPictures.shared.progress(job)
        Theme.Palette.surfaceStrong
            .overlay { Image(systemName: "photo").font(.system(size: 26, weight: .light)).foregroundStyle(Theme.Palette.textTertiary) }
            .overlay { if let value, let p = LocalDiffusion.shared.preview { FormingPicture(image: p, done: value).transition(.opacity) } }
            .overlay(alignment: .bottom) { if let value { ProgressLine(value: value).padding(Theme.Space.xl) } }
            .frame(width: 196, height: 245)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .accessibilityElement()
            .accessibilityLabel("A photo is coming")
    }
}

private struct VoiceNote: View {
    let attachment: Attachment
    @State private var player: AVAudioPlayer?
    @State private var at = 0.0
    @State private var playing = false

    var body: some View {
        HStack(spacing: Theme.Space.m + 2) {
            Button(action: toggle) {
                Image(systemName: playing ? "stop.fill" : "play.fill").font(.system(size: 15)).foregroundStyle(Theme.Palette.onProminent)
                    .frame(width: 36, height: 36).background(Theme.Palette.prominent, in: Circle())
            }
            .buttonStyle(.press)
            .accessibilityLabel(playing ? "Stop" : "Play voice note")
            HStack(spacing: 3) {
                ForEach(0..<26, id: \.self) { i in
                    let h = 5 + 15 * abs(sin(Double(i) * 1.7 + Double(attachment.byteCount % 97)) * cos(Double(i) * 0.6))
                    Pill().fill(Theme.Palette.text.opacity(Double(i) / 26 < at ? 1 : 0.4)).frame(width: 3, height: h)
                }
            }
            .accessibilityHidden(true)
            Text(Duration.seconds(player?.duration ?? 0).formatted(.time(pattern: .minuteSecond))).font(Theme.Typography.line).monospacedDigit()
                .foregroundStyle(Theme.Palette.textSecondary)
        }
        .padding(.leading, Theme.Space.s).padding(.trailing, Theme.Space.xl)
        .frame(height: 48)
        .background(Theme.Palette.surfaceStrong, in: Pill())
        .contextMenu {
            if let t = try? String(contentsOf: HubPaths.attachments.appendingPathComponent(attachment.fileName + ".txt"), encoding: .utf8) { Text(t) }
        }
        .task(id: attachment.id) { player = try? AVAudioPlayer(contentsOf: AttachmentStore.url(attachment)) }
        .task(id: playing) {
            while playing, let p = player {
                at = p.currentTime / max(0.1, p.duration)
                if !p.isPlaying { playing = false; at = 0 }
                try? await Task.sleep(for: .milliseconds(80))
                if Task.isCancelled { return }
            }
        }
        .onDisappear { player?.stop(); playing = false }
    }

    private func toggle() {
        guard let player else { return }
        if playing { player.stop(); player.currentTime = 0; playing = false; at = 0; return }
        Speech.shared.stop()
        SongPlayer.makeWay()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        playing = player.play()
    }
}

// MARK: - A photo

struct PhotoAskSheet: View {
    let id: UUID
    let companion: Companion
    let said: String
    /// Puts what was typed back in the box.
    let back: (String) -> Void
    let send: (PhotoAsk, String?, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var ask: PhotoAsk
    @State private var showsPrompt = false
    /// The prompt, once it's been changed. The picks don't count then.
    @State private var own: String?
    @State private var sent = false

    init(id: UUID, companion: Companion, said: String, back: @escaping (String) -> Void, send: @escaping (PhotoAsk, String?, String) -> Void) {
        self.id = id; self.companion = companion; self.said = said; self.back = back; self.send = send
        var a = PhotoAsk(companion.photos, hour: Calendar.current.component(.hour, from: Date()))
        a.fill(from: said)
        _ask = State(initialValue: a)
    }

    private var prompt: String? { own.map { CompanionPhoto.own(companion, $0) } ?? CompanionPhoto.prompt(companion, scene: ask.scene(for: companion)) }
    /// Without the line that's always added.
    private var usual: String { CompanionPhoto.shown(CompanionPhoto.prompt(companion, scene: ask.scene(for: companion)) ?? "", age: companion.age) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                    PainterPick(id: id, photos: true)
                    if showsPrompt { promptEditor }
                    Group {
                    PhotoPicks(id: id, title: "Taken as", group: .takenAs, all: CompanionChoices.askKinds, picks: $ask.takenAs.alone, ticks: true)
                    PhotoPicks(id: id, title: "Wearing", group: .wearing, all: CompanionChoices.askClothes.filter { $0 != "Same as last time" || companion.photos.last != nil }, picks: $ask.wearing.alone, ticks: true)
                    PhotoPicks(id: id, title: "Where", group: .place, all: CompanionChoices.askPlaces, picks: $ask.place.alone, ticks: true)
                    PhotoPicks(id: id, title: "Mood", group: .mood, all: CompanionChoices.askMoods, picks: $ask.mood, many: true, ticks: true)
                    PhotoPicks(id: id, title: "Light", group: .light, all: CompanionChoices.lights, picks: $ask.light.alone, ticks: true)
                    Pills("Extras", CompanionChoices.askExtras, many: $ask.extras.small, ticks: true)
                    TextField("Anything else", text: $ask.note, axis: .vertical).lineLimit(1...4).fieldStyle()
                    }
                    .disabled(own != nil).opacity(own == nil ? 1 : 0.4)
                    if prompt == nil { ErrorNotice(text: CompanionPhoto.refusal) }
                }
                .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.m)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                Group {
                    if companion.face == nil {
                        Button("Make a portrait") {
                            dismiss()
                            HubServices.shared.router.push(.companionAbout(id))
                            if CompanionPictures.painter != nil { CompanionPictures.shared.portrait(id, newFace: true) }
                        }
                        .buttonStyle(.wideMain)
                    }
                    else if !CompanionPictures.canSend(CompanionStore.shared.companion(id) ?? companion) { GetPainter() }
                    else {
                        HStack(spacing: Theme.Space.m) {
                            Button(showsPrompt ? "Hide prompt" : "Prompt") { withAnimation(Theme.Motion.quick) { showsPrompt.toggle() } }.buttonStyle(.wideQuiet).frame(width: 136)
                            Button("Send me one") { sent = true; send(ask, own, said); dismiss() }.buttonStyle(.wideMain).disabled(prompt == nil)
                        }
                    }
                }
                .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.m)
                .background { Theme.Palette.elevated.ignoresSafeArea() }
            }
            .background(Theme.Palette.elevated.ignoresSafeArea())
            .navigationTitle("A photo from \(companion.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Random") { withAnimation(Theme.Motion.quick) { own = nil; ask.shuffle(CompanionStore.shared.companion(id)?.photos ?? companion.photos) } }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onDisappear { if !sent, !said.isEmpty { back(said) } }
    }

    private var promptEditor: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.l) {
                Text("Prompt").font(Theme.Typography.heading).foregroundStyle(Theme.Palette.textSecondary).accessibilityAddTraits(.isHeader)
                Spacer()
                if own != nil { Button("Reset") { own = nil }.font(Theme.Typography.line).foregroundStyle(Theme.Palette.text).buttonStyle(.press) }
            }
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                TextField("Prompt", text: Binding(get: { own ?? usual }, set: { own = $0 == usual ? nil : $0 }), axis: .vertical)
                    .lineLimit(4...24).font(Theme.Typography.line).foregroundStyle(Theme.Palette.text)
                Text(CompanionPhoto.always(age: companion.age)).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
            }
            .padding(Theme.Space.l).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
    }
}
