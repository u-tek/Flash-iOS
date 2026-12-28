/*
 * VideosPage.swift — Videos, a side of Create: describe one in the ask box, or attach the picture
 * it starts from, and ComfyUI on the PC makes it. The newest plays on the canvas; the others are
 * under it, or beside it on the unfolded Duo. Making and keeping them is VideoMaker (PCVideos).
 */

import AVFoundation
import HubKit
import SwiftUI

struct VideosPage: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var phase
    @State private var maker = VideoMaker.shared
    @State private var link = PCLink.shared
    @State private var stage = AskStage.shared
    @State private var ask = AskStage.shared.model(for: .create)

    @AppStorage("videos.shape") private var shape = PCVideo.Shape.tall
    @AppStorage("videos.seconds") private var seconds = 3
    @AppStorage("videos.large") private var large = true
    @AppStorage("videos.fine") private var fine = false

    /// the one on the canvas; nil: the newest
    @State private var shown: UUID?
    @State private var showMenu = false
    @State private var talk: PromptTalk?
    @State private var full: KeptVideo?
    @State private var deleting: KeptVideo?
    @State private var asking = false
    @State private var room = CGSize.zero
    /// the Duo partly folded: the canvas has the left side
    @State private var fold = Fold.none
    @Namespace private var space

    private var wide: Bool { sizeClass == .regular }
    private var current: KeptVideo? { maker.videos.first { $0.id == shown } ?? maker.videos.first }
    private var startPicture: Attachment? { ask.attachments.first { $0.kind == .image } }

    var body: some View {
        let now = current
        Group {
            if wide {
                TwoSides(AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Space.xxl)), at: .top) { _ in
                    canvas(now)
                } second: { _ in
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        under(now)
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: Theme.Space.m)], spacing: Theme.Space.m) {
                                ForEach(maker.videos) { thumb($0, on: now) }
                            }
                            .padding(3)   // the ring around the chosen one
                        }
                        .scrollIndicators(.hidden)
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, Theme.Space.page)
                .padding(.top, Theme.Space.m)
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.l) {
                        canvas(now).frame(maxWidth: .infinity)
                        under(now)
                        if maker.videos.count > 1 { strip(now) }
                    }
                    .padding(.horizontal, Theme.Space.page)
                    .padding(.top, Theme.Space.s)
                    .padding(.bottom, Theme.Space.l)
                }
                .scrollBounceBehavior(.basedOnSize)
                .softTop()
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
        .seesFold { fold = $0 }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if maker.isReady, !maker.isBusy {
                VideoChips(shape: $shape, seconds: $seconds, onHelp: help).transition(.opacity.combined(with: .offset(y: 16)))
            }
        }
        .animation(Theme.Motion.pop, value: maker.isBusy)
        .animation(Theme.Motion.page, value: maker.videos.map(\.id))
        .roomForAskBox()
        .screenBackground()
        .navigationTitle(NavItem.create.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                ModelTitle(label: PCVideo.model, color: maker.isBusy ? Theme.Glows.image.a : maker.isReady ? Theme.Glows.ready.a : Theme.Palette.textTertiary) {
                    stage.takeCursorOut()
                    showMenu = true
                }
                .popover(isPresented: $showMenu) {
                    VideoMenu(large: $large, fine: $fine).presentationCompactAdaptation(.popover)
                }
            }
            .sharedBackgroundVisibility(.hidden)   // the pill has its own glass
        }
        .sheet(item: $talk) { t in PromptBuilderView(talk: t, uses: "Use it", onUse: use) }
        .fullScreenCover(item: $full) { v in VideoViewer(video: v, space: space) }
        .deletesVideo($deleting) { v in withAnimation(Theme.Motion.quick) { maker.delete(v) } }
        .alert("Download \(PCVideo.model)?", isPresented: $asking) {
            Button("Download") { Task { await maker.download() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("\(PCVideo.size(missing ?? 0)) to \(link.pc?.name ?? "your PC")") }
        .onAppear { fillAskBox(); maker.follow() }
        .onChange(of: startPicture?.id, initial: true) {
            if let s = startPicture.flatMap({ PictureFiles.size(AttachmentStore.url($0)) }) { shape = .nearest(width: s.width, height: s.height) }
        }
        .onChange(of: maker.videos.first?.id) { shown = nil }
        .task(id: "\(phase == .active)\(link.use)\(link.pc?.provider.uuidString ?? "")") {
            guard phase == .active else { return }
            while !Task.isCancelled {
                if !maker.isBusy { await maker.look() }
                let isComing = if case .coming? = maker.films?.standing { true } else { false }
                try? await Task.sleep(for: .seconds(isComing ? 3 : maker.isReady ? 60 : 8))
            }
        }
    }

    /// In GB, when the model isn't on the computer.
    private var missing: Double? { if case .missing(let gb)? = maker.films?.standing { gb } else { nil } }

    // MARK: the canvas

    private func ratio(_ v: KeptVideo?) -> CGFloat {
        if maker.isBusy { return (maker.making ?? shape).ratio }
        return CGFloat(v?.ratio ?? 1)
    }

    /// As big as fits, like Create's pictures.
    private func size(_ ratio: CGFloat) -> CGSize {
        let across = max(1, room.width - 2 * Theme.Space.page)
        let side = fold.way == .book ? fold.sides(of: CGRect(origin: .zero, size: room)).map { $0.first.width - Theme.Space.page } : nil
        let most = wide ? CGSize(width: side ?? (across - Theme.Space.xxl) * 0.62, height: max(1, room.height - Theme.Space.xxl))
                        : CGSize(width: across, height: min(max(across, room.height * 0.62), max(220, room.height - 156)))
        let w = min(most.width, most.height * ratio)
        return CGSize(width: w, height: w / ratio)
    }

    private func canvas(_ v: KeptVideo?) -> some View {
        let form = RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous), size = size(ratio(v)), busy = maker.isBusy
        return form.fill(Theme.Palette.card)
            .overlay {
                if busy {
                    VStack(spacing: Theme.Space.xl) {
                        Image(systemName: "film").font(.system(size: 44, weight: .light)).foregroundStyle(Theme.Palette.textTertiary)
                        ProgressLine(value: maker.share ?? 0, color: Theme.Glows.image.a).frame(width: min(180, size.width * 0.6))
                    }
                    .transition(.opacity)
                } else if let v {
                    MovingPicture(file: VideoMaker.url(v), still: VideoMaker.still(v), plays: full == nil && phase == .active).id(v.id).transition(.opacity)
                } else {
                    Image(systemName: "film").font(.system(size: 44, weight: .light)).foregroundStyle(Theme.Palette.textTertiary)
                }
            }
            .clipShape(form)
            .frame(width: size.width, height: size.height)
            .contentShape(form)
            .background { if let v, maker.isSealed(v) { SealedMark() } }
            .modifier(GrowsFrom(id: v?.id ?? Self.none, space: space, radius: Theme.Radius.canvas))
            .onTapGesture { if !busy, let v { full = v } }
            .contextMenu { if !busy, let v { choices(v) } }
            .animation(Theme.Motion.page, value: ratio(v))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(busy ? "Making the video" : v.map { "Video: \($0.title)" } ?? "No video yet")
            .accessibilityAddTraits(.isImage)
    }

    private static let none = UUID()

    /// What it is, how far it has come, or what's in the way.
    @ViewBuilder private func under(_ v: KeptVideo?) -> some View {
        if let p = maker.problem, !maker.isBusy { ErrorNotice(text: p) }
        if maker.isBusy {
            StatusLine(text: maker.line, color: maker.share == nil ? Theme.Glows.loading.a : Theme.Glows.image.a).frame(minHeight: 22)
        } else {
            if let v {
                Text(v.title).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(1).frame(minHeight: 22)
            }
            if !maker.isReady { way }
        }
    }

    /// What it still takes, and the button for it.
    @ViewBuilder private var way: some View {
        if link.pc == nil {
            Button("Pair with your PC") { setting("model.pc.pair") }.buttonStyle(.wideMain)
        } else if !link.use {
            Button("Use \(link.pc?.name ?? "your PC")") { link.use = true }.buttonStyle(.wideMain)
        } else if let t = maker.trouble {
            ErrorNotice(text: t)
        } else {
            switch maker.films?.standing {
            case nil: StatusLine(text: "Asking your PC", color: Theme.Glows.loading.a).frame(minHeight: 22)
            case .ready: EmptyView()
            case .notRunning: ErrorNotice(text: "ComfyUI isn't running on your PC.")
            case .old: ErrorNotice(text: "ComfyUI on your PC needs an update.")
            case .missing(let gb):
                if maker.problem == nil, let p = maker.films?.problem { ErrorNotice(text: p) }
                Button("Download \(PCVideo.model), \(PCVideo.size(gb))") { asking = true }.buttonStyle(.wideMain)
            case .coming(let share):
                StatusLine(text: "Downloading, \(Int(share * 100))%", color: Theme.Glows.loading.a).frame(minHeight: 22)
                ProgressLine(value: share)
            }
        }
    }

    private func setting(_ id: String) {
        guard let e = SettingsDesk.shared.entries.first(where: { $0.id == id }) else { return }
        SettingsDesk.shared.show(e)
    }

    // MARK: the others

    private func strip(_ now: KeptVideo?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: Theme.Space.s + 2) {
                ForEach(maker.videos) { thumb($0, on: now).frame(width: 80, height: 80) }
            }
            .padding(.vertical, 3)
        }
        .contentMargins(.horizontal, Theme.Space.page, for: .scrollContent)
        .frame(height: 86)
        .clipped()   // not under the clock on the Duo's cover
        .slidesItself()
        .padding(.horizontal, -Theme.Space.page)
    }

    private func thumb(_ v: KeptVideo, on now: KeptVideo?) -> some View {
        let form = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous), on = v.id == now?.id
        return Button { withAnimation(Theme.Motion.quick) { shown = v.id } } label: {
            Theme.Palette.surface.overlay { FilePicture(file: VideoMaker.still(v), side: 140) }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(form)
                .overlay { if on { form.inset(by: -2).stroke(Theme.Palette.text, lineWidth: 2).matchedGeometryEffect(id: "ring", in: space) } }
                .contentShape(form)
        }
        .buttonStyle(.press)
        .background { if maker.isSealed(v) { SealedMark() } }
        .contextMenu { choices(v) }
        .accessibilityLabel(v.title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func choices(_ v: KeptVideo) -> some View {
        Button("Use again", systemImage: "arrow.uturn.backward") { again(v) }
        VideoChoices(video: v) { deleting = v }
    }

    // MARK: the next one

    private func help() {
        stage.takeCursorOut()
        talk = PromptTalk(.video, idea: ask.text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func use(_ b: PromptBuilder.Built) {
        ask.text = b.prompt
        if let s = b.shape, startPicture == nil { shape = .nearest(s) }
        if let s = b.length { seconds = s > 4 ? 5 : 3 }
    }

    private func again(_ v: KeptVideo) {
        ask.text = v.words
        shape = v.shape; seconds = v.seconds
        if let l = v.large { large = l }
        if let f = v.fine { fine = f }
    }

    private func make() {
        let words = ask.text.trimmingCharacters(in: .whitespacesAndNewlines), picture = startPicture
        guard maker.isReady, !words.isEmpty || picture != nil else { return }
        // a picture on its own just comes to life
        guard maker.make(words.isEmpty ? "Gentle, natural movement" : words, shape: shape, seconds: seconds, large: large, fine: fine, from: picture) else { return }
        ask.text = ""
        ask.attachments = []
        stage.takeCursorOut()
        stage.sent()
    }

    /// What the ask box does on this page.
    private func fillAskBox() {
        ask.configure { a in
            a.modes = [.chat]
            a.mode = .chat
            a.placeholder = "Describe a video"
            a.allowsAttachments = true
            a.photosOnly = true
            a.actions = {
                guard let v = current, !maker.isBusy else { return [] }
                return [ComposerAction(title: "Save to Photos", symbol: "square.and.arrow.down", kind: .button({ VideoMaker.saveToPhotos(v) })),
                        ComposerAction(title: "Use again", symbol: "arrow.uturn.backward", kind: .button({ again(v) })),
                        ComposerAction(title: "Delete", symbol: "trash", kind: .button({ deleting = v }))]
            }
            a.light = {
                let m = VideoMaker.shared
                if m.isBusy { return m.share.map { LightState.image($0) } ?? .loading(nil) }
                return m.problem != nil ? .error : .rest
            }
            a.isRunning = { VideoMaker.shared.isBusy }
            a.canSend = { VideoMaker.shared.isReady && !VideoMaker.shared.isBusy }
            a.onSend = make
            a.onStop = { VideoMaker.shared.stop() }
            a.onVoice = nil
        }
    }
}

// MARK: - over the ask box

/// The next one's shape (a tap opens the choices out in its place), how long it is, and help.
private struct VideoChips: View {
    @Binding var shape: PCVideo.Shape
    @Binding var seconds: Int
    let onHelp: () -> Void
    @State private var unfolded = false
    private static let height: CGFloat = 38

    var body: some View {
        HStack(spacing: 0) {
            if unfolded {
                ForEach(PCVideo.Shape.allCases) { s in
                    chip(s.name, mark: s, on: s == shape) { shape = s; unfold(false) }
                }
            } else {
                chip(shape.name, mark: shape) { unfold(true) }.accessibilityLabel("Shape, \(shape.name)")
                ForEach(PCVideo.lengths, id: \.self) { s in
                    chip("\(s) s", on: s == seconds) { seconds = s }.accessibilityLabel("\(s) seconds")
                }
                chip("Help me", action: onHelp).accessibilityHint("Asks a few questions and writes the prompt")
            }
        }
        .padding(3)
        .fixedSize()
        .clipShape(Pill())
        .glassPane((Self.height + 6) / 2)
        .frame(maxWidth: 680, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Theme.Space.askBox)
        .padding(.bottom, Theme.Space.s)
        .sensoryFeedback(.selection, trigger: "\(shape.rawValue)\(seconds)")
    }

    private func unfold(_ on: Bool) { withAnimation(Theme.Motion.pop) { unfolded = on } }

    private func chip(_ title: String, mark: PCVideo.Shape? = nil, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.s) {
                if let mark { ShapeMark(ratio: mark.ratio) }
                Text(title).font(Theme.Typography.line.weight(on ? .semibold : .medium)).monospacedDigit().lineLimit(1)
            }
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

/// Opens out of the model's name: where it runs, how large the next one is and how well it's drawn.
private struct VideoMenu: View {
    @Binding var large: Bool
    @Binding var fine: Bool
    @Environment(\.dismiss) private var dismiss
    private let link = PCLink.shared

    var body: some View {
        VStack(spacing: 0) {
            if let pc = link.pc { PaneRow(title: PCVideo.model, dot: Theme.Palette.phoneDot, value: pc.name, selected: true) { dismiss() } }
            VStack(spacing: 0) {
                choice("Size", [(value: false, name: "Small"), (value: true, name: "Large")], large) { large = $0 }
                choice("Quality", [(value: false, name: "Quick"), (value: true, name: "Fine")], fine) { fine = $0 }
            }
            .padding(.horizontal, Theme.Space.m + 2)
        }
        .padding(Theme.Space.s + 2)
        .frame(width: 330)
    }

    private func choice(_ title: String, _ all: [(value: Bool, name: String)], _ picked: Bool, pick: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: Theme.Space.m) {
            Text(title).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).frame(width: 64, alignment: .leading)
            Seg(all: all, picked: picked, pick: pick)
        }
        .frame(minHeight: Theme.Size.choiceRow)
    }
}

// MARK: - a video

/// What can be done with one, wherever it's shown.
struct VideoChoices: View {
    let video: KeptVideo
    let delete: () -> Void

    var body: some View {
        Button("Save to Photos", systemImage: "square.and.arrow.down") { VideoMaker.saveToPhotos(video) }
        ShareLink(item: VideoMaker.named(video)) { Label("Share", systemImage: "square.and.arrow.up") }
        Button("Delete", systemImage: "trash", role: .destructive, action: delete)
    }
}

/// One full screen: a tap hides the bar.
struct VideoViewer: View {
    let video: KeptVideo
    /// where the small one is
    var space: Namespace.ID?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var bare = false
    @State private var saved = false
    @State private var deleting: KeptVideo?

    var body: some View {
        NavigationStack {
            MovingPicture(file: VideoMaker.url(video), still: nil, fills: false, plays: phase == .active)
                .ignoresSafeArea()
                .background(Color.black.ignoresSafeArea())
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(Theme.Motion.quick) { bare.toggle() } }
                .accessibilityLabel(video.title)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        ShareLink(item: VideoMaker.named(video))
                        Button { VideoMaker.saveToPhotos(video); saved = true } label: { Image(systemName: saved ? "checkmark" : "square.and.arrow.down") }
                            .accessibilityLabel(saved ? "Saved" : "Save to Photos")
                        Button { deleting = video } label: { Image(systemName: "trash") }.accessibilityLabel("Delete")
                    }
                }
                .toolbar(bare ? .hidden : .visible, for: .navigationBar)
                .deletesVideo($deleting) { v in dismiss(); VideoMaker.shared.delete(v) }
        }
        .statusBarHidden(bare)
        .preferredColorScheme(.dark)
        .modifier(GrownFrom(id: video.id, space: space))
        .background { if VideoMaker.shared.isSealed(video) { SealedMark().ignoresSafeArea() } }
    }
}

extension View {
    /// Asks before a video is deleted.
    func deletesVideo(_ asked: Binding<KeptVideo?>, delete: @escaping (KeptVideo) -> Void) -> some View {
        alert("Delete this video?", isPresented: Binding(get: { asked.wrappedValue != nil }, set: { if !$0 { asked.wrappedValue = nil } }),
              presenting: asked.wrappedValue) { v in
            Button("Delete", role: .destructive) { delete(v) }
            Button("Cancel", role: .cancel) {}
        }
    }
}

/// Plays a file over and over, without sound: these have none.
struct MovingPicture: UIViewRepresentable {
    let file: URL
    /// what's there until it plays
    let still: URL?
    var fills = true
    var plays = true

    func makeUIView(context: Context) -> LoopView { LoopView(file, still: still, fills: fills) }
    func updateUIView(_ v: LoopView, context: Context) { v.play(plays) }
    static func dismantleUIView(_ v: LoopView, coordinator: ()) { v.stop() }
}

final class LoopView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private let player = AVQueuePlayer()
    private var loop: AVPlayerLooper?

    init(_ file: URL, still: URL?, fills: Bool) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        if let still, let image = UIImage(contentsOfFile: still.path) {
            layer.contents = image.cgImage
            layer.contentsGravity = fills ? .resizeAspectFill : .resizeAspect
        }
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        loop = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: file))
        guard let l = layer as? AVPlayerLayer else { return }
        l.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        l.player = player
    }

    required init?(coder: NSCoder) { fatalError("not in a storyboard") }

    func play(_ on: Bool) { on ? player.play() : player.pause() }
    func stop() { player.pause(); loop?.disableLooping(); loop = nil }
}
