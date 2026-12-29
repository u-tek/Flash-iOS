/*
 * TouchSay.swift — hold two fingers on anything and say something about it: "smaller", "hide
 * this", "why this number?". A ring closes around what was held, and what you say is written
 * down as you talk. A change goes to the profile that's on (its model works while you stay
 * where you are); anything else is asked, in the chat that's open or a new one.
 *
 * What's on a private page (AppPage.staysHere) only goes to a model on the phone or the PC. A
 * cloud model that changes the app hears where the finger was, not what's written there.
 */

import SwiftUI
import UIKit
import Vision
import Observation
import HubKit

@MainActor @Observable
final class TouchSay {
    static let shared = TouchSay()

    struct Thing {
        let at: CGPoint
        let screen: CGSize
        /// what the ring goes around
        var frame: CGRect
        /// the screen as it was
        let picture: UIImage
        /// the words there, the nearest first
        var near: [String] = []
        let page: AppPage?
        /// what's in the picture is only for a model on the phone or the PC
        let stays: Bool
        var inText: Bool { switch page { case .chat, .answer, .file, .recording, .journalEntry, .companion, .compare: true; default: false } }
    }

    private(set) var thing: Thing?
    /// A sheet with something private is over the page (MemoriesUsedSheet).
    @ObservationIgnored var isOverPrivate = false
    /// it's the app that should change; nil: what's said decides
    var changes: Bool?
    let ask = AskModel()
    /// the chat a change is being made in, while you go on
    private(set) var working: UUID?
    @ObservationIgnored private var window: UIWindow?

    static var isOn: Bool { UserDefaults.standard.object(forKey: "hub.app.touch") as? Bool ?? true }

    var isChange: Bool { changes ?? Touched.isChange(ask.text, inText: thing?.inText ?? false) }

    // MARK: held

    func held(_ at: CGPoint, in w: UIWindow) {
        if HubServices.shared.router.path.last?.isOutbox == true { return }   // no model reads that
        guard Self.isOn, thing == nil, FirstLaunch.shared.phase != .showing, !(HubServices.shared.router.path.last?.isJournal ?? false) || !JournalLock.shared.isShut else { return }
        Feel.send()
        let sealed = SealedMark.frames(in: w, of: w)
        let picture = UIGraphicsImageRenderer(bounds: w.bounds).image { c in
            w.drawHierarchy(in: w.bounds, afterScreenUpdates: false)
            UIColor.systemGray.setFill()
            for f in sealed { c.fill(f) }
        }
        let page = HubServices.shared.router.path.last
        thing = Thing(at: at, screen: w.bounds.size, frame: CGRect(x: at.x - 34, y: at.y - 34, width: 68, height: 68), picture: picture, page: page,
                      stays: isOverPrivate || FindDesk.shared.showsPrivate || ProfileShelf.shared.shown?.staysHere == true || page?.staysHere ?? ProfileShelf.shared.isHomePrivate)
        ask.text = ""; changes = nil
        AskStage.shared.takeCursorOut()
        show(over: w)
        Task { await read(picture, at) }
        if !UIDemo.isOn { Dictation.shared.start(ask) }
    }

    /// What's written there: the nearest line is what the ring goes around.
    private func read(_ picture: UIImage, _ at: CGPoint) async {
        guard let image = picture.cgImage else { return }
        let size = picture.size
        let lines: [(text: String, frame: CGRect)] = await Task.detached(priority: .userInitiated) {
            let r = VNRecognizeTextRequest()
            r.recognitionLevel = .fast
            r.usesLanguageCorrection = false
            try? VNImageRequestHandler(cgImage: image).perform([r])
            return (r.results ?? []).compactMap { o in
                guard let t = o.topCandidates(1).first?.string else { return nil }
                let b = o.boundingBox
                return (t, CGRect(x: b.minX * size.width, y: (1 - b.maxY) * size.height, width: b.width * size.width, height: b.height * size.height))
            }
        }.value
        guard var t = thing, t.at == at else { return }
        func far(_ f: CGRect) -> CGFloat { hypot(max(f.minX - at.x, 0, at.x - f.maxX), max(f.minY - at.y, 0, at.y - f.maxY)) }
        let near = lines.map { (line: $0, far: far($0.frame)) }.filter { $0.far < 130 }.sorted { $0.far < $1.far }
        t.near = near.map(\.line.text)
        if let first = near.first, first.far < 26 { t.frame = first.line.frame.insetBy(dx: -14, dy: -11).union(CGRect(x: at.x - 22, y: at.y - 22, width: 44, height: 44)) }
        withAnimation(Theme.Motion.pop) { thing = t }
    }

    /// Over everything, sheets too.
    private func show(over w: UIWindow) {
        guard let scene = w.windowScene else { return }
        let top = UIWindow(windowScene: scene)
        top.windowLevel = .normal + 1
        top.backgroundColor = .clear
        let host = UIHostingController(rootView: Themed { TouchSayView() })
        host.view.backgroundColor = .clear
        top.rootViewController = host
        top.makeKeyAndVisible()
        window = top
    }

    func close() {
        if Dictation.shared.isOn(ask) { Dictation.shared.cancel() }
        withAnimation(Theme.Motion.pane) { thing = nil }
        let w = window
        window = nil
        Task { try? await Task.sleep(for: .seconds(0.3)); w?.isHidden = true }
    }

    // MARK: said

    func send() {
        Task {
            if Dictation.shared.isOn(ask) { await Dictation.shared.finish() }
            guard let t = thing, !ask.isEmpty else { return }
            let said = ask.text, change = isChange, hub = HubServices.shared
            // the picture shows what's open beside the page too
            let beside = AskStage.shared.model(for: t.page).beside, stays = t.stays || beside?.staysHere ?? false
            // a profile's chat isn't sealed: what's said in one that's After dark doesn't go into it, whatever model it has
            let isDark = [t.page?.chatOn, beside?.chatOn].contains { hub.store.conversation($0)?.isDark == true }
            @MainActor func words(_ model: ModelRef?) -> (String, [Attachment]) {
                let isKept = stays && !(model.map { JournalMind.isPrivate($0) } ?? false) || change && isDark
                let shown = isKept || !hub.providers.takesImages(model) ? nil
                    : ringed(t).jpegData(compressionQuality: 0.8).flatMap { AttachmentStore.save($0, mimeType: "image/jpeg", displayName: "Screen.jpg") }
                return (Touched.say(said, near: t.near, page: Self.name(t.page), side: Touched.side(x: t.at.x / t.screen.width, y: t.at.y / t.screen.height), hasPicture: shown != nil, isKept: isKept),
                        [shown].compactMap { $0 })
            }
            close()
            Feel.send()
            if change {
                let shelf = ProfileShelf.shared, id = shelf.active ?? shelf.create()
                shelf.wear(id)
                let chat = ProfileChat.chat(id), (text, pictures) = words(hub.store.conversation(chat)?.model ?? hub.providers.resolvedDefault())
                working = chat
                hub.runner.submit(text, attachments: pictures, mode: .chat, in: chat)
            } else if case .chat(let open)? = t.page {
                let (text, pictures) = words(hub.store.conversation(open)?.model ?? hub.providers.resolvedDefault())
                hub.runner.submit(text, attachments: pictures, mode: .chat, in: open)
            } else {
                if stays, hub.providers.localModels.isEmpty { await hub.providers.refreshLocalModels() }
                let model = stays ? JournalMind.shared.model : hub.providers.resolvedDefault()
                // a chat without a model would go to the default one, which can be in the cloud
                if stays, model == nil { AskStage.shared.say("That needs a model on this phone"); return }
                let (text, pictures) = words(model)
                let chat = hub.store.create(model: model, toolsEnabled: !stays)
                let from = [t.page?.chatOn, beside?.chatOn].compactMap { hub.store.conversation($0) }.filter(\.sealed)
                if let one = from.first(where: \.isDark) ?? from.first { Seal.close(chat, like: one) }
                hub.router.push(.chat(chat))
                hub.runner.submit(text, attachments: pictures, mode: .chat, in: chat)
            }
        }
    }

    /// The reply that made the change is over.
    func done() {
        guard let chat = working, !HubServices.shared.runner.isRunning else { return }
        working = nil
        let conv = HubServices.shared.store.conversation(chat), last = conv?.messages.last
        if let e = last?.problem { AskStage.shared.say(String(e.prefix(120))); return }
        let words = last?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        Feel.done()
        AskStage.shared.say(words.isEmpty ? "Changed" : String(words.prefix(140)), undo: { _ = AppDesk.shared.undo() })
    }

    private func ringed(_ t: Thing) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = min(2, 1600 / max(t.screen.height, 1))
        return UIGraphicsImageRenderer(size: t.screen, format: f).image { c in
            t.picture.draw(in: CGRect(origin: .zero, size: t.screen))
            c.cgContext.setStrokeColor(UIColor.systemRed.cgColor)
            c.cgContext.setLineWidth(4)
            c.cgContext.addPath(UIBezierPath(roundedRect: t.frame, cornerRadius: min(24, t.frame.height / 2)).cgPath)
            c.cgContext.strokePath()
        }
    }

    static func name(_ p: AppPage?) -> String {
        switch p {
        case nil: return "Home"
        case .chat: return "a chat"
        case .answer: return "an answer with sources"
        case .chatPicture: return "a chat’s picture"
        case .made(let id): return "the profile’s own page “\(id)”"
        case .setting(let s): return "Settings, \(s.name)"
        case .file, .folder: return "a file"
        case .recording: return "a recording"
        case .quiz: return "a quiz"
        case .examRound: return "the exam"
        case .companion: return "a companion’s chat"
        case .journalEntry, .journalWrite, .journalAsk, .journalMonth, .journalEarlier: return "the journal"
        case .profile, .profiles: return "Profiles"
        case .change: return "a change to the app"
        case .edit: return "the picture editor"
        case .site: return "a site"
        case .pcScreen: return "the PC’s screen"
        default: return p?.place?.name ?? "a page"
        }
    }

    func demo(_ at: CGPoint, _ said: String, in w: UIWindow) {
        held(at, in: w)
        ask.text = said
    }
}

extension AppPage {
    /// What's on it is only for a model on the phone or the PC: the journal, companions, whatever a
    /// model there answered, two voices talking such a thing through, a sealed chat, and a page of a
    /// profile that may see something private.
    @MainActor var staysHere: Bool {
        if isJournal || isOutbox || companion != nil || isSealed { return true }
        let hub = HubServices.shared
        switch self {
        case .companions, .pcScreen, .looseEnds, .exam, .examRound, .chatPicture, .learn, .learnAbout: return true
        case .quiz(let id): return QuizStore.shared.stays(id)
        case .create: return WidgetShelf.shared.side == .songs && SongsPage.holdsPrivate
        case .setting(.you): return true   // what's remembered, and the chats it's from
        case .chat, .compare, .answer: break
        case .recording(let id): return RecordingStore.shared.recording(id)?.talk?.isPrivate ?? false
        case .made(let id): return ProfileShelf.shared.isPrivate(id)
        default: return false
        }
        guard let c = hub.store.conversation(chatOn) else { return false }
        return c.companionId != nil || (c.model ?? hub.providers.resolvedDefault()).map { JournalMind.isPrivate($0) } ?? false
    }

    /// The chat that's on it, or that what's on it was opened from or made in.
    @MainActor var chatOn: UUID? {
        switch self {
        case .chat(let id), .compare(let id): return id
        case .answer(let id): return HubServices.shared.router.answers[id]?.chat
        case .file(let f): return FileDesk.on(f).chat
        case .site(let id): return SiteShelf.shared.site(id)?.chat
        case .edit(let id): return PictureSessions.shared.session(id).flatMap { Seal.chat(with: $0.versions.map(\.id)) }
        case .quiz(let id): return QuizStore.shared.chat(of: id)
        default: return nil
        }
    }
    @MainActor var isSealed: Bool { HubServices.shared.store.conversation(chatOn)?.sealed == true }
}

/// Behind a row that shows a sealed chat's words, on a page with other things: what two fingers
/// hold on to is seen without it.
struct SealedMark: UIViewRepresentable {
    final class Mark: UIView {}
    func makeUIView(context: Context) -> Mark { Mark() }
    func updateUIView(_ v: Mark, context: Context) { v.isUserInteractionEnabled = false }

    @MainActor static func frames(in v: UIView, of w: UIWindow) -> [CGRect] {
        if v.isHidden { return [] }
        if v is Mark { return [v.convert(v.bounds, to: w)] }
        return v.subviews.flatMap { frames(in: $0, of: w) }
    }
}

/// Two fingers held anywhere in the window it's in.
struct TouchSayCatcher: UIViewRepresentable {
    func makeUIView(context: Context) -> Catcher { Catcher() }
    func updateUIView(_ v: Catcher, context: Context) {}

    final class Catcher: UIView, UIGestureRecognizerDelegate {
        private var hold: UILongPressGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            isUserInteractionEnabled = false
            if let hold { hold.view?.removeGestureRecognizer(hold) }
            guard let window else { return }
            let h = UILongPressGestureRecognizer(target: self, action: #selector(held))
            h.numberOfTouchesRequired = 2
            h.minimumPressDuration = 0.35
            h.allowableMovement = 14
            h.delegate = self
            window.addGestureRecognizer(h)
            hold = h
            if UIDemo.scene == "touch" {
                Task { try? await Task.sleep(for: .seconds(2.5)); TouchSay.shared.demo(CGPoint(x: window.bounds.width * 0.3, y: window.bounds.height * 0.72), "Make these smaller, and only show two", in: window) }
            }
        }

        @objc private func held(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let window else { return }
            TouchSay.shared.held(g.location(in: window), in: window)
        }

        // scrolling and the like go on until it's a hold
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
        override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { TouchSay.isOn }
    }
}

// MARK: - what's shown

private struct TouchSayView: View {
    @State private var it = TouchSay.shared
    @State private var ear = Dictation.shared
    @State private var isUp = false
    @FocusState private var typing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: (it.thing?.at.y ?? 0) > g.size.height * 0.5 ? .top : .bottom) {
                Color.black.opacity(isUp ? 0.34 : 0)
                    .overlay { if let t = it.thing { hole(t) } }
                    .compositingGroup()
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { it.close() }
                    .accessibilityHidden(true)
                if let t = it.thing {
                    ring(t)
                    if isUp { pane(t).transition(.move(edge: t.at.y > g.size.height * 0.5 ? .top : .bottom).combined(with: .opacity)) }
                }
            }
        }
        .coordinateSpace(.named("touch"))
        .onAppear { withAnimation(Theme.Motion.pane) { isUp = true } }
        .onChange(of: it.thing == nil) { _, gone in if gone { withAnimation(Theme.Motion.quick) { isUp = false } } }
    }

    /// the dimming leaves out what was held
    private func hole(_ t: TouchSay.Thing) -> some View {
        RoundedRectangle(cornerRadius: min(24, t.frame.height / 2), style: .continuous)
            .frame(width: t.frame.width, height: t.frame.height)
            .position(x: t.frame.midX, y: t.frame.midY)
            .ignoresSafeArea()
            .blendMode(.destinationOut)
    }

    private func ring(_ t: TouchSay.Thing) -> some View {
        let glow = Theme.Glows.voice
        return RoundedRectangle(cornerRadius: min(24, t.frame.height / 2), style: .continuous)
            .strokeBorder(LinearGradient(colors: [glow.a, glow.b], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 3)
            .shadow(color: glow.a.opacity(0.7), radius: 10 + ear.level * 14)
            .frame(width: t.frame.width, height: t.frame.height)
            .scaleEffect(isUp ? 1 : reduceMotion ? 1 : 1.5)
            .position(x: t.frame.midX, y: t.frame.midY)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func pane(_ t: TouchSay.Thing) -> some View {
        @Bindable var ask = it.ask
        let listening = ear.isOn(it.ask)
        return VStack(alignment: .leading, spacing: Theme.Space.l) {
            if let first = t.near.first {
                Text(first).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
            }
            TextField(listening ? "Say what about it" : "What about it?", text: $ask.text, axis: .vertical)
                .font(Theme.Typography.title).foregroundStyle(Theme.Palette.text).lineLimit(1...5)
                .focused($typing)
                .onChange(of: typing) { _, on in if on, listening { Task { await ear.finish() } } }
            HStack(spacing: Theme.Space.m) {
                Seg(all: [(true, "Change"), (false, "Ask")], picked: it.isChange) { it.changes = $0 }.frame(maxWidth: 190)
                Spacer(minLength: 0)
                Button { listening ? Task { await ear.finish() } : Task { ear.start(it.ask) } } label: {
                    Image(systemName: listening ? "waveform" : "mic").symbolEffect(.variableColor, isActive: listening)
                        .foregroundStyle(Theme.Palette.text).frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Circle())
                }
                .buttonStyle(.press).accessibilityLabel(listening ? "Stop listening" : "Talk")
                Button { it.send() } label: {
                    Image(systemName: "arrow.up").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.Palette.onProminent)
                        .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).background(Theme.Palette.prominent, in: Circle())
                }
                .buttonStyle(.press).disabled(it.ask.isEmpty && !listening).opacity(it.ask.isEmpty && !listening ? 0.4 : 1).accessibilityLabel("Send")
            }
        }
        .padding(Theme.Space.xl)
        .glassPane()
        .padding(Theme.Space.askBox)
        .readableOffFold(560, margin: Theme.Space.askBox, near: t.at)
    }
}
