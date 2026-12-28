/*
 * PictureEditor.swift — the page a picture is changed on: say what to change in the ask box,
 * paint over a part, drag the frame in or out, slide through styles, cut out what's in front, or
 * sharpen it. The picture stays where it is; the tools change in their bar under it. Every change
 * is a version to go back to, with the one before under its left edge. On the Duo standing like a
 * laptop the picture has the upper half and is there to be painted on. Open like a book the
 * versions are a list, and closing it further goes through them (HingeVersions): that only looks,
 * until "Use this one". The work itself is in
 * PictureSession (PictureEditing.swift); getting FLUX.2 klein is one button when it isn't here.
 */

import HubKit
import SwiftUI
import UIKit

struct PictureEditorView: View {
    let session: PictureSession
    @Environment(ConversationStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.fold) private var fold
    @Environment(\.dismiss) private var dismiss
    @State private var stage = AskStage.shared
    @State private var ask: AskModel
    @State private var downloads = DownloadManager.shared
    @State private var tool: Tool?
    @State private var image: UIImage?
    /// the version `image` is of
    @State private var imageOf: UUID?
    @State private var before: UIImage?
    /// the version that was just made, and how it comes in
    @State private var fresh: UUID?
    @State private var formed = false
    /// how far it had come, shown until its file is read
    @State private var last: PictureSession.Work?
    @State private var sizing = false
    @State private var style = 1
    @State private var strength = 1.0
    @State private var gettingStyles = false
    @State private var strokes: [BrushStroke] = []
    @State private var brush: CGFloat = 0.1
    /// the brush takes strokes away again
    @State private var rubs = false
    @State private var frame = Self.whole
    @State private var shape: FrameShape?
    @State private var deleting: PictureVersion?
    @State private var downloadProblem: String?
    /// The earlier version the hinge stands at, seen but not chosen.
    @State private var peek: Int?
    @State private var hinge = HingeHold()
    @State private var isHere = false

    private static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
    private static let barHeight: CGFloat = 64
    private static let barRoom: CGFloat = 136

    enum Tool { case paint, frame, style }

    init(session: PictureSession) {
        self.session = session
        _ask = State(initialValue: AskStage.shared.model(for: .edit(session.id)))
    }

    private var wide: Bool { sizeClass == .regular }
    private var standing: Bool { fold.way == .laptop }
    /// a finger paints: always when standing, unless another tool is open
    private var paints: Bool { tool == .paint || standing && tool == nil && hasKlein && !session.isBusy }
    private var current: PictureVersion { session.current }
    /// What's on screen: the chosen version, or the one the hinge stands at.
    private var seen: PictureVersion { peek.flatMap { session.versions.indices.contains($0) ? session.versions[$0] : nil } ?? current }
    private var canPeek: Bool { isHere && wide && fold.way == .book && session.versions.count > 1 && tool == nil && !session.isBusy }
    private var klein: ComfyPack? { ComfyPacks.klein }
    private var hasKlein: Bool { klein.map(ComfyPacks.isInstalled) ?? false || UIDemo.isOn }

    var body: some View {
        hinged
        .padding(.horizontal, Theme.Space.page)
        .roomForAskBox()
        .ignoresSafeArea(standing ? SafeAreaRegions.keyboard : [])   // it comes over the tools, the picture stays
        .screenBackground()
        .navigationTitle(standing ? "" : "Edit")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            buttons
        }
        .alert("Delete this version?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { v in
            Button("Delete", role: .destructive) {
                hinge.touched()   // the others have moved up: it doesn't stand at any of them
                withAnimation(Theme.Motion.quick) { peek = nil; PictureSessions.shared.delete(v, of: session, in: store) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .task(id: current.id) { await load() }
        .onChange(of: current.id) { close() }
        .onChange(of: session.work) { _, now in if let now { last = now; formed = now.preview != nil } }
        .onChange(of: session.versions.count) { was, now in if now > was { fresh = session.current.id } }
        .sheet(isPresented: $gettingStyles) {
            if let klein {
                NavigationStack {
                    PictureLorasPage(pack: klein)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { gettingStyles = false } } }
                }
            }
        }
        .onChange(of: tool) { fillAskBox() }
        .onChange(of: strokes.isEmpty) { fillAskBox() }
        .onChange(of: standing) { _, on in   // what was painted stays
            if on, tool == .paint { tool = nil } else if !on, tool == nil, !strokes.isEmpty { tool = .paint }
            rubs = false
            fillAskBox()
        }
        .onChange(of: current.cutOut) { fillAskBox() }
        .onChange(of: downloads.activeDownload?.status) { fillAskBox() }
        .onAppear {
            isHere = true
            session.whenDone = nil
            fillAskBox()
            demo()
        }
        .onDisappear {   // what it ended up as goes to Create
            isHere = false
            let session = session, store = store
            if session.isBusy { session.whenDone = { PictureSessions.shared.keep(session, in: store) } }
            else { PictureSessions.shared.keep(session, in: store) }
        }
    }

    private var hinged: some View {
        ZStack { room }
            .onHinge(canPeek) { folds($0) }
            .task(id: canPeek) { if canPeek { await getReady() } }
    }

    /// The picture and its tools, as the phone's held.
    @ViewBuilder private var room: some View {
        if standing {
            TwoSides(AnyLayout(VStackLayout(spacing: Theme.Space.l)), laptop: true) { _ in
                canvas.frame(maxWidth: .infinity, maxHeight: .infinity)
            } second: { _ in desk }
        } else if wide {
            TwoSides(AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Space.xxl)), at: .top) { _ in
                canvas.frame(maxWidth: .infinity, maxHeight: .infinity)
            } second: { way in
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    caption
                    ScrollView { if way == .book { versionList } else { versionGrid } }.scrollIndicators(.hidden)
                    bar
                }
                .frame(width: way == .none ? 320 : nil)
                .frame(maxWidth: way == .none ? nil : .infinity, alignment: .leading)
            }
            .padding(.vertical, Theme.Space.m)
        } else {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                canvas.frame(maxWidth: .infinity, maxHeight: .infinity)
                caption
                // always as tall, so that the picture stays put
                VStack(spacing: Theme.Space.m) {
                    if session.versions.count > 1, tool == nil { versionStrip.transition(.opacity) }
                    bar
                }
                .frame(height: Self.barRoom, alignment: .bottom)
            }
            .padding(.bottom, Theme.Space.s)
        }
    }

    @ToolbarContentBuilder private var buttons: some ToolbarContent {
        if standing {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Undo", systemImage: "arrow.uturn.backward", action: undo)
                    .disabled(session.isBusy || strokes.isEmpty && earlier == nil)
            }
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        } else {
            ToolbarItem(placement: .topBarTrailing) { ShareLink(item: AttachmentStore.url(seen.picture)) }
        }
    }

    private func load() async {
        let v = current, b = session.before
        func read(_ v: PictureVersion?) async -> UIImage? {
            guard let path = v.map({ AttachmentStore.url($0.picture).path }) else { return nil }
            return await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: path)?.preparingForDisplay() }.value
        }
        async let now = read(v)
        async let then = read(b)
        let (i, j) = await (now, then)
        guard !Task.isCancelled else { return }
        before = j
        withAnimation(Theme.Motion.page) { image = i; imageOf = v.id }
        last = nil
    }

    // MARK: The ask box

    private func fillAskBox() {
        ask.configure { a in
            a.modes = [.image]
            a.mode = .image
            a.allowsAttachments = false
            a.placeholder = !strokes.isEmpty && standing ? "What should be there instead?" : tool == .paint ? "What goes here?" : tool == nil && current.cutOut ? "What’s behind it?" : "Change this picture"
            a.actions = { versionActions }
            a.light = {
                guard let w = session.work else { return session.problem == nil ? .rest : .error }
                return w.step > 0 ? .image(Double(w.step) / Double(max(1, w.steps))) : .loading(nil)
            }
            a.isRunning = { session.isBusy }
            a.canSend = { !session.isBusy && hasKlein && (tool != .paint || !strokes.isEmpty) }
            a.onSend = send
            a.onStop = { session.stop() }
        }
    }

    private func send() {
        let words = ask.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        ask.text = ""
        stage.takeCursorOut()
        stage.sent()
        if peek != nil { use(seen) }   // it's about the one that's seen
        if tool == .paint || !strokes.isEmpty {
            let s = strokes
            close()
            session.redraw(s, as: words)
        } else if current.cutOut {
            session.putBehind(words)
        } else {
            close()
            session.change(words)
        }
    }

    private var versionActions: [ComposerAction] {
        let v = seen
        guard !session.isBusy else { return [] }
        var out = [ComposerAction(title: "Save to Photos", symbol: "square.and.arrow.down", kind: .button({ PictureFiles.saveToPhotos(v.picture) }))]
        if session.versions.count > 1 { out.append(ComposerAction(title: "Delete", symbol: "trash", kind: .button({ deleting = v }))) }
        return out
    }

    // MARK: The picture

    private var canvas: some View {
        let ratio = tool == nil ? session.work?.ratio ?? seen.ratio : current.ratio
        return Group {
            if tool == .frame, let image {
                FrameCanvas(image: image, ratio: current.ratio, frame: $frame, shape: shape, canGrow: hasKlein)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .slidesItself()
                    .transition(.opacity)
            } else {
                Theme.Palette.card
                    .overlay { if let image { picture(image) } }
                    .aspectRatio(ratio, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous))
                    .transition(.opacity)
            }
        }
        .layoutPriority(-1)   // gives way to what's under it
        .accessibilityElement(children: tool == nil ? .ignore : .contain)
        .accessibilityLabel("Picture: \(seen.said)")
        .accessibilityAddTraits(.isImage)
    }

    @ViewBuilder private func picture(_ image: UIImage) -> some View {
        // it's made, and on its way from the file
        let arriving = session.work == nil && fresh == current.id && imageOf != current.id
        if paints, !arriving {
            PaintCanvas(image: image, strokes: $strokes, brush: brush, rubs: rubs, isBright: standing)
                .overlay {
                    GeometryReader { g in   // how thick, while that's being set
                        Circle().stroke(.white, lineWidth: 2).background(Circle().fill(.white.opacity(0.25)))
                            .frame(width: brush * g.size.width, height: brush * g.size.width)
                            .position(x: g.size.width / 2, y: g.size.height / 2)
                            .opacity(sizing ? 1 : 0)
                    }
                    .allowsHitTesting(false)
                    .animation(Theme.Motion.quick, value: sizing)
                }
                .slidesItself()
        } else if peek != nil {
            FilePicture(file: AttachmentStore.url(seen.picture), side: Self.peekSide).id(seen.id).transition(.opacity)
        } else if let before, session.work == nil, !arriving, let id = imageOf {
            CompareCanvas(before: before, after: image, comes: fresh != id ? .there : formed ? .formed : .new) { fresh = nil }
                .id(id)
                .slidesItself()
                .transition(fresh == id && !formed ? .identity : .opacity)
        } else {
            Image(uiImage: image).resizable().scaledToFill()
                .overlay { if let w = session.work ?? (arriving ? last : nil) { coming(w) } }
                .id(imageOf)
                .transition(.opacity)
        }
    }

    /// The new version coming in out of a blur, where it goes.
    private func coming(_ w: PictureSession.Work) -> some View {
        GeometryReader { g in
            let k = w.steps > 0 ? min(1, Double(w.step) / Double(w.steps)) : 0
            let a = w.area ?? Self.whole
            if let p = w.preview {
                FormingPicture(image: p, done: k)
                    .mask { if let e = w.edge { Image(uiImage: e).resizable() } else { Color.black } }
                    .frame(width: a.width * g.size.width, height: a.height * g.size.height)
                    .offset(x: a.minX * g.size.width, y: a.minY * g.size.height)
                    .animation(.smooth(duration: 0.6), value: w.step)
            }
        }
    }

    // MARK: Around it

    @ViewBuilder private var caption: some View {
        if let problem = session.problem ?? downloadProblem, !session.isBusy { ErrorNotice(text: problem) }
        if let w = session.work {
            line(w.said, w.steps > 0 && w.step > 0 ? "\(w.step) of \(w.steps)" : nil)
        } else if tool == .frame {
            let h = Double(current.height) * frame.height, wd = Double(current.width) * frame.width
            line("", PictureSize(Int(wd.rounded()), Int(h.rounded())).text)
        } else {
            line(tool == nil ? seen.said : "", PictureSize(seen.width, seen.height).text)
        }
        if !hasKlein, let klein { getKlein(klein) }
    }

    private func line(_ left: String, _ right: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            Text(left).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
            Spacer(minLength: 0)
            if let right {
                Text(right).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
                    .contentTransition(.numericText()).layoutPriority(1)
            }
        }
        .lineLimit(1)
        .frame(minHeight: 22)
        .accessibilityElement(children: .combine)
    }

    private func getKlein(_ p: ComfyPack) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.m) {
                Text(p.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                Spacer(minLength: 0)
                Text(ByteCountFormatter.string(fromByteCount: Int64(p.approxBytes), countStyle: .file))
                    .font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                DownloadBadge(id: p.id, name: p.name, isHere: false, problem: $downloadProblem) { try await DiffusionCatalog.download(p.model) }
            }
            DownloadLine(id: p.id, problem: $downloadProblem)
        }
        .padding(.leading, Theme.Space.l).padding(.trailing, Theme.Space.s)
        .padding(.vertical, Theme.Space.xs)
        .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    // MARK: standing

    /// The lower half: the brush, and what can be done with what's painted or the whole picture.
    private var desk: some View {
        ScrollView {
            VStack(spacing: Theme.Space.l) {
                if session.isBusy || session.problem != nil || downloadProblem != nil || !hasKlein || tool == .frame { VStack(spacing: Theme.Space.m) { caption } }
                switch tool {
                case .frame: frameBar
                case .style: styleBar
                default: if hasKlein { brushes }
                }
                HStack(spacing: Theme.Space.m) {
                    tile("Take out", "eraser", off: strokes.isEmpty) { let s = strokes; close(); session.redraw(s, as: nil) }
                    tile("Fill in", "paintbrush.pointed", off: strokes.isEmpty) { stage.putCursorIn() }
                    Menu {
                        ForEach(PictureLight.allCases) { l in Button(l.rawValue) { close(); session.change(l.words, name: l.rawValue) } }
                    } label: { tileFace("Light", "sun.max", off: session.isBusy || !hasKlein) }
                        .buttonStyle(.press)
                        .disabled(session.isBusy || !hasKlein)
                    tile("Crop", "crop", off: false, needsKlein: false) { open(.frame) }
                }
                HStack(spacing: Theme.Space.m) {
                    ForEach(tools.filter { !["Paint", "Frame"].contains($0.title) }) { t in
                        Button(t.title) { Feel.tick(); t.run() }.disabled(off(t))
                    }
                }
                .buttonStyle(.wideQuiet)
                if session.versions.count > 1 { versionStrip }
            }
            .padding(.vertical, Theme.Space.s)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .animation(Theme.Motion.pane, value: tool)
    }

    private var brushes: some View {
        HStack(spacing: Theme.Space.xl) {
            Seg(all: [(value: false, name: "Brush"), (value: true, name: "Rub out")], picked: rubs) { rubs = $0 }
                .frame(width: 300)
            HStack(spacing: Theme.Space.m) {
                let dot = 8 + (brush - 0.03) / 0.27 * 36
                Circle().fill(Theme.Palette.text).frame(width: dot, height: dot).frame(width: 46, height: 46).accessibilityHidden(true)
                Slider(value: $brush, in: 0.03...0.3) { sizing = $0 }
                    .tint(Theme.Palette.text).accessibilityLabel("Brush size")
                    .slidesItself()
            }
        }
        .frame(minHeight: 46)
        .disabled(session.isBusy)
    }

    private func tile(_ title: String, _ symbol: String, off: Bool, needsKlein: Bool = true, _ run: @escaping () -> Void) -> some View {
        let no = off || session.isBusy || needsKlein && !hasKlein
        return Button { Feel.tick(); run() } label: { tileFace(title, symbol, off: no) }.buttonStyle(.press).disabled(no)
    }

    private func tileFace(_ title: String, _ symbol: String, off: Bool) -> some View {
        VStack(spacing: Theme.Space.s) {
            Image(systemName: symbol).font(.system(size: 24)).frame(height: 30)
            Text(title).font(Theme.Typography.rowDetail.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(Theme.Palette.text)
        .frame(maxWidth: .infinity).frame(height: 104)
        .background(Theme.Palette.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .contentShape(Rectangle())
        .opacity(off ? 0.35 : 1)
    }

    /// The version this one was made from.
    private var earlier: PictureVersion? { session.versions.first { $0.id == current.from } }

    /// The last stroke, or else the last change.
    private func undo() {
        Feel.tick()
        if !strokes.isEmpty { strokes.removeLast() } else if let earlier { withAnimation(Theme.Motion.quick) { session.shown = earlier.id } }
    }

    // MARK: Tools

    private struct ToolItem: Identifiable { var title: String, symbol: String, run: () -> Void; var needsKlein = false; var id: String { title } }

    private var tools: [ToolItem] {
        [ToolItem(title: "Paint", symbol: "paintbrush.pointed", run: { open(.paint) }, needsKlein: true),
         ToolItem(title: "Frame", symbol: "crop", run: { open(.frame) }),
         ToolItem(title: "Style", symbol: "paintpalette", run: { open(.style) }, needsKlein: true),
         ToolItem(title: "Cut out", symbol: "person.and.background.dotted", run: { session.cutOut() }),
         ToolItem(title: "Sharpen", symbol: "sparkle", run: { session.sharpen() })]
    }

    private func off(_ t: ToolItem) -> Bool { session.isBusy || (t.needsKlein && !hasKlein) || (t.title == "Cut out" && current.cutOut) }

    /// The tools, or what the one that's open needs, in the same place.
    private var bar: some View {
        ZStack(alignment: .bottom) {
            switch tool {
            case nil:
                if peek != nil {
                    Button("Use this one") { Feel.send(); use(seen) }.buttonStyle(.wideMain).transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else {
                    toolRow.transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            case .paint: paintBar.transition(.opacity.combined(with: .scale(scale: 0.96)))
            case .frame: frameBar.transition(.opacity.combined(with: .scale(scale: 0.96)))
            case .style: styleBar.transition(.opacity.combined(with: .offset(y: Theme.Space.xl)))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var toolRow: some View {
        HStack(spacing: 0) {
            ForEach(tools) { t in
                Button { Feel.tick(); t.run() } label: {
                    VStack(spacing: Theme.Space.xs + 2) {
                        Image(systemName: t.symbol).font(.system(size: 19)).frame(height: 22)
                        Text(t.title).font(Theme.Typography.label).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(Theme.Palette.text)
                    .frame(maxWidth: .infinity)
                    .frame(height: Self.barHeight)
                    .contentShape(Rectangle())
                    .opacity(off(t) ? 0.35 : 1)
                }
                .buttonStyle(.press)
                .disabled(off(t))
            }
        }
        .padding(.horizontal, Theme.Space.xs)
        .glassPane(Theme.Radius.tile)
    }

    private func open(_ t: Tool) {
        stage.takeCursorOut()
        if t == .style { PictureLoras.shared.refresh(); style = 1; strength = styles.dropFirst().first?.lora?.strength ?? 1 }
        withAnimation(Theme.Motion.pane) {
            strokes = []; frame = Self.whole; shape = nil
            tool = t
        }
    }

    private func close() {
        guard tool != nil || !strokes.isEmpty else { return }
        withAnimation(Theme.Motion.pane) { tool = nil }
        strokes = []; frame = Self.whole; shape = nil; sizing = false
    }

    private var paintBar: some View {
        HStack(spacing: Theme.Space.s) {
            GlassButton(symbol: "xmark", label: "Close") { close() }
            Slider(value: $brush, in: 0.03...0.3) { sizing = $0 }
                .tint(Theme.Palette.text).accessibilityLabel("Brush size")
                .padding(.horizontal, Theme.Space.l).frame(height: Theme.Size.iconButton)
                .glassPane(Theme.Size.iconButton / 2)
            GlassButton(symbol: "arrow.uturn.backward", label: "Undo", isOff: strokes.isEmpty) { strokes.removeLast() }
            action("Remove", off: strokes.isEmpty) { let s = strokes; close(); session.redraw(s, as: nil) }
        }
        .frame(height: Self.barHeight)
    }

    private var frameBar: some View {
        HStack(spacing: Theme.Space.s) {
            GlassButton(symbol: "xmark", label: "Close") { close() }
            shapes.glassPane(Theme.Size.iconButton / 2)
            action(grows ? "Extend" : "Crop", off: frame == Self.whole) { let f = frame; close(); session.reframe(f) }
                .contentTransition(.opacity).animation(Theme.Motion.quick, value: grows)
        }
        .frame(height: Self.barHeight)
    }

    private var styles: [PictureStyle] { klein.map { PictureStyle.all(for: $0.id) } ?? [] }

    private var styleBar: some View {
        let all = styles, s = all.indices.contains(style) ? all[style] : nil
        return VStack(spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.s) {
                GlassButton(symbol: "xmark", label: "Close") { close() }
                HStack(spacing: Theme.Space.s) {
                    Text(s?.name ?? "").font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(1)
                        .id(s?.id).transition(.opacity.combined(with: .offset(y: Theme.Space.s)))
                    if s?.lora != nil {
                        Text("\(Int((strength * 100).rounded()))%").font(Theme.Typography.line).monospacedDigit()
                            .foregroundStyle(Theme.Palette.textSecondary).contentTransition(.numericText())
                    }
                }
                .frame(maxWidth: .infinity)
                .animation(Theme.Motion.quick, value: s?.id)
                action("Draw", off: s?.draws != true) {
                    guard let s else { return }
                    let k = strength
                    close()
                    session.restyle(s, strength: k)
                }
            }
            PictureStyleSlider(styles: all, file: AttachmentStore.url(current.picture), chosen: $style, strength: $strength) { gettingStyles = true }
                .id(all.count)   // one was added
        }
    }

    private func action(_ title: String, off: Bool, _ run: @escaping () -> Void) -> some View {
        Button(title) { Feel.send(); run() }.buttonStyle(.pillMain).disabled(off).opacity(off ? 0.4 : 1).fixedSize()
    }

    private var grows: Bool { frame.minX < -0.002 || frame.minY < -0.002 || frame.maxX > 1.002 || frame.maxY > 1.002 }

    private var shapes: some View {
        HStack(spacing: 0) {
            ForEach(FrameShape.allCases) { s in
                Button { choose(s) } label: {
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous).stroke(Theme.Palette.text, lineWidth: 1.4)
                        .frame(width: s.icon.width, height: s.icon.height)
                        .frame(maxWidth: .infinity, minHeight: Theme.Size.iconButton)
                        .background(shape == s ? Theme.Palette.selected : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityLabel(s.rawValue)
                .accessibilityAddTraits(shape == s ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// The first tap puts the frame around the picture, the next inside it.
    private func choose(_ s: FrameShape) {
        let around = s.frame(on: current.ratio, inside: false), inside = s.frame(on: current.ratio, inside: true)
        withAnimation(Theme.Motion.pane) {
            frame = !hasKlein || (shape == s && frame == around) ? inside : around
            shape = s
        }
    }

    // MARK: Versions

    private var versionStrip: some View {
        ScrollViewReader { r in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Space.s + 2) { ForEach(session.versions) { thumb($0).frame(width: 52, height: 52).id($0.id) } }.padding(.vertical, 3)
            }
            .contentMargins(.horizontal, Theme.Space.page, for: .scrollContent)
            .frame(height: 58)
            .padding(.horizontal, -Theme.Space.page)
            .onChange(of: session.shown, initial: true) { _, id in withAnimation(Theme.Motion.quick) { r.scrollTo(id) } }
        }
    }

    private var versionGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: Theme.Space.m)], spacing: Theme.Space.m) {
            if session.versions.count > 1 { ForEach(session.versions) { thumb($0) } }
        }
        .padding(3)   // the ring around the chosen one
    }

    private func thumb(_ v: PictureVersion) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous), on = v.id == current.id
        return Button { use(v) } label: {
            AttachmentThumb(attachment: v.picture, side: 80)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(shape)
                .overlay { if on { shape.inset(by: -2).stroke(Theme.Palette.text, lineWidth: 2) } }
                .contentShape(shape)
        }
        .buttonStyle(.press)
        .disabled(session.isBusy)
        .contextMenu { choices(v) }
        .accessibilityLabel(v.said)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func choices(_ v: PictureVersion) -> some View {
        Button("Save to Photos", systemImage: "square.and.arrow.down") { PictureFiles.saveToPhotos(v.picture) }
        ShareLink(item: AttachmentStore.url(v.picture)) { Label("Share", systemImage: "square.and.arrow.up") }
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = v }
    }

    /// On its own side of the fold, by name: the one that's seen stands out.
    private var versionList: some View {
        VStack(spacing: 0) {
            if session.versions.count > 1 { ForEach(session.versions) { named($0) } }
        }
    }

    private func named(_ v: PictureVersion) -> some View {
        let on = v.id == seen.id
        return Button { use(v) } label: {
            VStack(spacing: 0) {
                HStack(spacing: Theme.Space.m) {
                    Text(v.said).font(Theme.Typography.body.weight(on ? .semibold : .regular))
                        .foregroundStyle(on ? Theme.Palette.text : Theme.Palette.textSecondary)
                    Spacer(minLength: 0)
                    if let made = v.made {
                        Text(made.formatted(date: Calendar.current.isDateInToday(made) ? .omitted : .abbreviated, time: .shortened))
                            .font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary).layoutPriority(1)
                    }
                }
                .lineLimit(1)
                .frame(minHeight: 59)
                Hairline()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .disabled(session.isBusy)
        .contextMenu { choices(v) }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: The hinge

    private static let peekSide: CGFloat = 400
    private func peekKey(_ v: PictureVersion) -> String { PictureFiles.key(AttachmentStore.url(v.picture), Self.peekSide, "") }

    /// The phone is closed a little, or opened: it stands at another version.
    private func folds(_ h: Hinge) {
        hinge.moves(h)
        var new: Int?
        if hinge.leads, let start = hinge.start, let last = session.versions.firstIndex(where: { $0.id == session.shown }) {
            let i = HingeVersions.at(h.degrees, from: start, last: last, now: peek ?? last)
            new = i == last ? nil : i
        }
        guard new != peek else { return }
        if h.isPartly { Feel.tick() }
        withAnimation(Theme.Motion.quick) { peek = new }
    }

    /// The earlier ones are read before they're needed.
    private func getReady() async {
        for v in session.versions where v.id != session.shown && PictureFiles.kept(peekKey(v)) == nil {
            guard !Task.isCancelled else { return }
            _ = await PictureFiles.small(AttachmentStore.url(v.picture), side: Self.peekSide, key: peekKey(v))
        }
    }

    /// This one it is, and the hinge has no say until it's moved again.
    private func use(_ v: PictureVersion) {
        hinge.touched()
        if peek != nil, v.id != current.id, let i = PictureFiles.kept(peekKey(v)) { image = i; imageOf = v.id; before = nil }   // until its file is read
        withAnimation(Theme.Motion.quick) { peek = nil; session.shown = v.id }
    }

    /// For screenshots.
    private func demo() {
        switch UIDemo.scene {
        case "edit-paint":
            open(.paint)
            strokes = [BrushStroke(points: stride(from: 0, through: 6.4, by: 0.3).map { CGPoint(x: 0.52 + 0.13 * cos($0), y: 0.4 + 0.12 * sin($0)) } + [CGPoint(x: 0.52, y: 0.4)], width: 0.14)]
        case "edit-frame": open(.frame); choose(.screen)
        case "edit-style": open(.style)
        default: break
        }
    }
}

/// Another light on the whole picture.
enum PictureLight: String, CaseIterable, Identifiable {
    case day = "Daylight", evening = "Evening", studio = "Studio", night = "Night"
    var id: String { rawValue }
    /// what the picture model is told
    var words: String {
        let light = switch self {
        case .day: "bright natural daylight"
        case .evening: "warm low evening sunlight"
        case .studio: "soft even studio light"
        case .night: "dark blue night light"
        }
        return "Change the lighting to \(light). Keep everything else exactly the same."
    }
}

/// The shapes a frame snaps to.
enum FrameShape: String, CaseIterable, Identifiable {
    case square = "1:1", post = "4:5", phone = "9:16", screen = "16:9"
    var id: String { rawValue }
    var ratio: CGFloat {
        switch self { case .square: return 1; case .post: return 0.8; case .phone: return 9.0 / 16; case .screen: return 16.0 / 9 }
    }
    var icon: CGSize {
        switch self {
        case .square: return CGSize(width: 17, height: 17)
        case .post: return CGSize(width: 15, height: 18.5)
        case .phone: return CGSize(width: 12, height: 21)
        case .screen: return CGSize(width: 23, height: 13.5)
        }
    }

    /// In parts of a picture of this shape, in its middle: the largest inside it, or the smallest around it.
    func frame(on picture: CGFloat, inside: Bool) -> CGRect {
        let k = ratio / picture   // how much wider than the picture
        let w = inside ? min(1, k) : max(1, k), h = w / k
        return CGRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
    }
}

// MARK: - Before and after

/// A version with the one it was made from under its left edge: drag to pull that one over it.
private struct CompareCanvas: View {
    let before: UIImage, after: UIImage
    /// it was there already, it formed in front of you, or it's new
    enum Comes { case there, formed, new }
    let comes: Comes
    let onThere: () -> Void
    /// how much of the one before shows
    @State private var at: CGFloat
    @State private var from: CGFloat?

    init(before: UIImage, after: UIImage, comes: Comes, onThere: @escaping () -> Void) {
        self.before = before; self.after = after; self.comes = comes; self.onThere = onThere
        _at = State(initialValue: comes == .new ? 1 : 0)
    }

    var body: some View {
        GeometryReader { g in
            let x = at * g.size.width, knob: CGFloat = 30
            ZStack(alignment: .topLeading) {
                Image(uiImage: after).resizable().scaledToFill().frame(width: g.size.width, height: g.size.height).clipped()
                Image(uiImage: before).resizable().scaledToFill().frame(width: g.size.width, height: g.size.height)
                    .mask(alignment: .leading) { Color.black.frame(width: x) }
                Rectangle().fill(.white).frame(width: 2).offset(x: x - 1).opacity(at < 0.005 ? 0 : 1)
                Image(systemName: "chevron.left.chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                    .frame(width: knob, height: knob).background(.white, in: Circle())
                    .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
                    .position(x: min(g.size.width - knob * 0.7, max(knob * 0.7, x)), y: g.size.height / 2)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { d in
                        if from == nil { from = at; Feel.ready() }
                        at = min(1, max(0, (from ?? 0) + d.translation.width / max(1, g.size.width)))
                    }
                    .onEnded { d in
                        from = nil
                        let end = at + d.predictedEndTranslation.width / max(1, g.size.width) - d.translation.width / max(1, g.size.width)
                        withAnimation(Theme.Motion.page) { at = at < 0.1 || end < -0.1 ? 0 : at > 0.94 ? 1 : at }
                    }
            )
        }
        .task {
            switch comes {
            case .there: return
            case .new:
                try? await Task.sleep(for: .milliseconds(180))
                withAnimation(.smooth(duration: 1)) { at = 0 }
            case .formed:   // it's been seen: only a little of the one before, so the handle is found
                try? await Task.sleep(for: .milliseconds(500))
                withAnimation(Theme.Motion.pop) { at = 0.16 }
                try? await Task.sleep(for: .milliseconds(480))
                if from == nil { withAnimation(Theme.Motion.page) { at = 0 } }
            }
            onThere()
        }
        .accessibilityElement()
        .accessibilityLabel("Before and after")
        .accessibilityValue("\(Int(at * 100))%")
        .accessibilityAdjustableAction { d in at = min(1, max(0, at + (d == .increment ? 0.1 : -0.1))) }
    }
}

/// A round button of glass.
struct GlassButton: View {
    let symbol: String, label: String
    var isOff = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.Palette.text)
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                .glassEffect(.regular.interactive(), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.press)
        .disabled(isOff).opacity(isOff ? 0.4 : 1)
        .accessibilityLabel(label)
    }
}

// MARK: - The frame

/// The picture with a frame over it that can go past its edges.
private struct FrameCanvas: View {
    let image: UIImage
    let ratio: CGFloat
    @Binding var frame: CGRect
    /// the frame keeps this shape
    let shape: FrameShape?
    /// what's outside the picture can be drawn
    let canGrow: Bool
    /// what's in view while a finger is down, so that the picture stays under it
    @State private var held: CGRect?
    @State private var grip: Grip?
    /// room around the picture to pull the frame into
    @State private var air: CGFloat = 0

    private struct Grip { var left = false, right = false, top = false, bottom = false; var start: CGRect
        var moves: Bool { !(left || right || top || bottom) } }
    private static let knob: CGFloat = 20
    /// how far past the picture's edges a frame can go, in parts of it
    private static let most: CGFloat = 1

    var body: some View {
        GeometryReader { g in
            let view = held ?? CGRect(x: -air, y: -air, width: 1 + 2 * air, height: 1 + 2 * air).union(frame)
            let k = scale(view, g.size)
            let at = { (r: CGRect) -> CGRect in place(r, view, k, g.size) }
            let p = at(CGRect(x: 0, y: 0, width: 1, height: 1)), f = at(frame)
            ZStack(alignment: .topLeading) {
                Hatch().fill(Theme.Palette.surfaceStrong).frame(width: f.width, height: f.height).clipped().offset(x: f.minX, y: f.minY)
                Image(uiImage: image).resizable().frame(width: p.width, height: p.height).offset(x: p.minX, y: p.minY)
                // what's left out
                Outside(frame: f)
                    .fill(Theme.Palette.background.opacity(0.72), style: FillStyle(eoFill: true))
                Rectangle().strokeBorder(.white, lineWidth: 2).frame(width: f.width, height: f.height).offset(x: f.minX, y: f.minY)
                ForEach(0..<4, id: \.self) { i in
                    Circle().fill(.white).frame(width: Self.knob, height: Self.knob).shadow(color: .black.opacity(0.3), radius: 4, y: 1)
                        .position(x: i % 2 == 0 ? f.minX : f.maxX, y: i < 2 ? f.minY : f.maxY)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    if grip == nil { held = view; grip = Self.grip(d.startLocation, f, frame) }
                    guard let grip else { return }
                    let moved = CGSize(width: d.translation.width / (k * ratio), height: d.translation.height / k)
                    frame = dragged(grip, moved)
                }
                .onEnded { _ in grip = nil; withAnimation(Theme.Motion.pane) { held = nil } })
        }
        .onAppear { if canGrow { withAnimation(Theme.Motion.page) { air = 0.28 } } }
        .accessibilityElement()
        .accessibilityLabel("Frame")
        .accessibilityValue("\(Int((frame.width * 100).rounded()))% wide, \(Int((frame.height * 100).rounded()))% tall")
    }

    /// Points for the picture's height.
    private func scale(_ view: CGRect, _ room: CGSize) -> CGFloat {
        max(1, min((room.width - Self.knob) / (view.width * ratio), (room.height - Self.knob) / view.height))
    }

    private func place(_ r: CGRect, _ view: CGRect, _ k: CGFloat, _ room: CGSize) -> CGRect {
        let w = view.width * ratio * k, h = view.height * k
        return CGRect(x: (room.width - w) / 2 + (r.minX - view.minX) * ratio * k, y: (room.height - h) / 2 + (r.minY - view.minY) * k,
                      width: r.width * ratio * k, height: r.height * k)
    }

    private static func grip(_ p: CGPoint, _ f: CGRect, _ frame: CGRect) -> Grip {
        let near: CGFloat = 30
        guard f.insetBy(dx: -near, dy: -near).contains(p) else { return Grip(start: frame) }
        let l = abs(p.x - f.minX), r = abs(p.x - f.maxX), t = abs(p.y - f.minY), b = abs(p.y - f.maxY)
        return Grip(left: l < near && l <= r, right: r < near && r < l, top: t < near && t <= b, bottom: b < near && b < t, start: frame)
    }

    private func dragged(_ g: Grip, _ by: CGSize) -> CGRect {
        let low = canGrow ? -Self.most : 0, high = canGrow ? 1 + Self.most : 1, least: CGFloat = 0.1
        var x0 = g.start.minX, x1 = g.start.maxX, y0 = g.start.minY, y1 = g.start.maxY
        if g.moves {
            let dx = min(high - x1, max(low - x0, by.width)), dy = min(high - y1, max(low - y0, by.height))
            return g.start.offsetBy(dx: dx, dy: dy)
        }
        if g.left { x0 = min(x1 - least, max(low, x0 + by.width)) }
        if g.right { x1 = max(x0 + least, min(high, x1 + by.width)) }
        if g.top { y0 = min(y1 - least, max(low, y0 + by.height)) }
        if g.bottom { y1 = max(y0 + least, min(high, y1 + by.height)) }
        if let s = shape {
            // the other side follows, away from the corner that stays
            let kr = s.ratio / ratio
            var w = x1 - x0, h = y1 - y0
            if g.left || g.right, !(g.top || g.bottom) || abs(w / g.start.width - 1) >= abs(h / g.start.height - 1) { h = w / kr } else { w = h * kr }
            // no further than there's room for
            let roomW = g.left ? x1 - low : g.right ? high - x0 : 2 * min((x0 + x1) / 2 - low, high - (x0 + x1) / 2)
            let roomH = g.top ? y1 - low : g.bottom ? high - y0 : 2 * min((y0 + y1) / 2 - low, high - (y0 + y1) / 2)
            let fit = min(1, roomW / w, roomH / h)
            w *= fit; h *= fit
            if g.left { x0 = x1 - w } else if g.right { x1 = x0 + w } else { x0 = (x0 + x1 - w) / 2; x1 = x0 + w }
            if g.top { y0 = y1 - h } else if g.bottom { y1 = y0 + h } else { y0 = (y0 + y1 - h) / 2; y1 = y0 + h }
        }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

/// Everything around the frame.
private struct Outside: Shape {
    var frame: CGRect
    var animatableData: CGRect.AnimatableData { get { frame.animatableData } set { frame.animatableData = newValue } }
    func path(in r: CGRect) -> Path { Path { p in p.addRect(r.insetBy(dx: -200, dy: -200)); p.addRect(frame) } }
}

/// Thin slanted lines, where there's no picture yet.
private struct Hatch: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            var x = r.minX - r.height
            while x < r.maxX {
                p.move(to: CGPoint(x: x, y: r.maxY))
                p.addLine(to: CGPoint(x: x + r.height, y: r.minY))
                x += 9
            }
        }
        .strokedPath(StrokeStyle(lineWidth: 1))
    }
}

// MARK: - Painting

/// The picture to paint on: one finger paints, two zoom and move.
private struct PaintCanvas: UIViewRepresentable {
    let image: UIImage
    @Binding var strokes: [BrushStroke]
    /// how thick on screen, in parts of the picture's width
    let brush: CGFloat
    /// takes away the strokes it touches
    let rubs: Bool
    /// not dimmed before anything's painted
    let isBright: Bool

    func makeUIView(context: Context) -> PaintView { PaintView() }

    func updateUIView(_ v: PaintView, context: Context) {
        v.picture.image = image
        v.brush = brush
        v.rubs = rubs
        v.shade.isBright = isBright
        v.onStroke = { strokes.append($0) }
        v.onRub = { strokes = $0 }
        if v.shade.strokes != strokes { v.shade.strokes = strokes }
    }
}

final class PaintView: UIScrollView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    let picture = UIImageView()
    let shade = ShadeView()
    var brush: CGFloat = 0.1
    var onStroke: (BrushStroke) -> Void = { _ in }
    var rubs = false
    /// what's left of the strokes
    var onRub: ([BrushStroke]) -> Void = { _ in }
    private let holder = UIView()
    private var laidOut = CGSize.zero

    init() {
        super.init(frame: .zero)
        delegate = self
        maximumZoomScale = 6
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        panGestureRecognizer.minimumNumberOfTouches = 2
        delaysContentTouches = false
        picture.contentMode = .scaleToFill
        shade.isOpaque = false
        shade.contentMode = .redraw
        holder.addSubview(picture)
        holder.addSubview(shade)
        addSubview(holder)
        let paint = UILongPressGestureRecognizer(target: self, action: #selector(painted))
        paint.minimumPressDuration = 0
        paint.allowableMovement = .greatestFiniteMagnitude
        paint.delegate = self
        addGestureRecognizer(paint)
        isAccessibilityElement = true
        accessibilityLabel = "Paint over what to change"
        accessibilityTraits = .allowsDirectInteraction
    }

    required init?(coder: NSCoder) { fatalError("not in a storyboard") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard laidOut != bounds.size, bounds.width > 0 else { return }
        laidOut = bounds.size
        zoomScale = 1
        holder.frame = CGRect(origin: .zero, size: bounds.size)
        picture.frame = holder.bounds
        shade.frame = holder.bounds
        contentSize = bounds.size
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { holder }

    func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool { true }

    @objc private func painted(_ g: UILongPressGestureRecognizer) {
        let at = g.location(in: holder), size = holder.bounds.size
        let p = CGPoint(x: at.x / max(1, size.width), y: at.y / max(1, size.height))
        if rubs {
            guard g.state == .began || g.state == .changed, g.numberOfTouches == 1 else { return }
            let left = shade.strokes.filter { !$0.isTouched(at: p, wide: brush / zoomScale * size.width, on: size) }
            if left.count < shade.strokes.count { shade.strokes = left; onRub(left) }
            return
        }
        switch g.state {
        case .began:
            shade.current = BrushStroke(points: [p], width: brush / zoomScale)
        case .changed:
            if g.numberOfTouches > 1 { shade.current = nil; return }   // it's a pinch
            shade.current?.points.append(p)
        case .ended:
            if let s = shade.current { shade.strokes.append(s); onStroke(s) }
            shade.current = nil
        default: shade.current = nil
        }
    }
}

/// Dims everything but what's painted.
final class ShadeView: UIView {
    var strokes: [BrushStroke] = [] { didSet { setNeedsDisplay() } }
    var current: BrushStroke? { didSet { setNeedsDisplay() } }
    var isBright = false { didSet { if isBright != oldValue { setNeedsDisplay() } } }

    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext(), !isBright || current != nil || !strokes.isEmpty else { return }
        let w = bounds.width, h = bounds.height
        c.setFillColor(UIColor.black.withAlphaComponent(0.58).cgColor)
        c.fill(bounds)
        c.setBlendMode(.clear)
        c.setLineCap(.round); c.setLineJoin(.round)
        for s in strokes + (current.map { [$0] } ?? []) {
            c.setLineWidth(s.width * w)
            c.addPath(s.path(w, h))
            c.strokePath()
        }
    }
}
