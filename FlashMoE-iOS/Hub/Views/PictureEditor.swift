/*
 * PictureEditor.swift — the page a picture is changed on: say what to change in the ask box,
 * paint over a part, drag the frame in or out, cut out what's in front, or sharpen it. Every
 * change is a version you can go back to and hold against the one before. The work itself is in
 * PictureSession (PictureEditing.swift); getting FLUX.2 klein is one button when it isn't here.
 */

import HubKit
import SwiftUI
import UIKit

struct PictureEditorView: View {
    let session: PictureSession
    @Environment(ConversationStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var stage = AskStage.shared
    @State private var ask: AskModel
    @State private var downloads = DownloadManager.shared
    @State private var tool: Tool?
    @State private var image: UIImage?
    /// the version `image` is of
    @State private var imageOf: UUID?
    @State private var before: UIImage?
    @State private var comparing = false
    @State private var strokes: [BrushStroke] = []
    @State private var brush: CGFloat = 0.1
    @State private var frame = Self.whole
    @State private var shape: FrameShape?
    @State private var deleting: PictureVersion?
    @State private var downloadProblem: String?

    private static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)

    enum Tool { case paint, frame }

    init(session: PictureSession) {
        self.session = session
        _ask = State(initialValue: AskStage.shared.model(for: .edit(session.id)))
    }

    private var wide: Bool { sizeClass == .regular }
    private var current: PictureVersion { session.current }
    private var klein: ComfyPack? { ComfyPacks.klein }
    private var hasKlein: Bool { klein.map(ComfyPacks.isInstalled) ?? false || UIDemo.isOn }

    var body: some View {
        Group {
            if wide {
                HStack(alignment: .top, spacing: Theme.Space.xxl) {
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        canvas
                        caption
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    VStack(alignment: .leading, spacing: Theme.Space.l) {
                        if tool == nil { toolList } else { controls }
                        ScrollView { versionGrid }.scrollIndicators(.hidden)
                    }
                    .frame(width: 280)
                }
                .padding(.top, Theme.Space.m)
            } else {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    canvas
                    caption
                    if session.versions.count > 1, tool == nil { versionStrip }
                    if !canvasFills { Spacer(minLength: 0).layoutPriority(-2) }
                    if tool == nil { toolRow } else { controls }
                }
                .padding(.bottom, Theme.Space.s)
            }
        }
        .padding(.horizontal, Theme.Space.page)
        .roomForAskBox()
        .screenBackground()
        .navigationTitle("Edit")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { withAnimation(Theme.Motion.quick) { comparing.toggle() } } label: {
                    Image(systemName: comparing ? "square.split.2x1.fill" : "square.split.2x1")
                }
                .disabled(session.before == nil || session.isBusy || tool != nil)
                .accessibilityLabel("Before and after")
                .accessibilityAddTraits(comparing ? .isSelected : [])
            }
        }
        .alert("Delete this version?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { v in
            Button("Delete", role: .destructive) { withAnimation(Theme.Motion.quick) { PictureSessions.shared.delete(v, of: session, in: store) } }
            Button("Cancel", role: .cancel) {}
        }
        .task(id: current.id) { await load() }
        .onChange(of: current.id) { close(); comparing = false }
        .onChange(of: tool) { fillAskBox() }
        .onChange(of: current.cutOut) { fillAskBox() }
        .onChange(of: downloads.activeDownload?.status) { fillAskBox() }
        .onAppear {
            session.whenDone = nil
            fillAskBox()
            #if DEBUG || targetEnvironment(simulator)
            demo()
            #endif
        }
        .onDisappear {   // what it ended up as goes to Create
            let session = session, store = store
            if session.isBusy { session.whenDone = { PictureSessions.shared.keep(session, in: store) } }
            else { PictureSessions.shared.keep(session, in: store) }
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
        withAnimation(Theme.Motion.page) { image = i; imageOf = v.id }
        before = j
    }

    // MARK: The ask box

    private func fillAskBox() {
        ask.configure { a in
            a.modes = [.image]
            a.mode = .image
            a.allowsAttachments = false
            a.actionsTitle = "This version"
            a.placeholder = tool == .paint ? "What goes here?" : tool == nil && current.cutOut ? "What’s behind it?" : "Change anything"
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
        comparing = false
        if tool == .paint {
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
        let v = current
        guard !session.isBusy else { return [] }
        var out = [ComposerAction(title: "Save to Photos", symbol: "square.and.arrow.down", kind: .button({ PictureFiles.saveToPhotos(v.picture) }))]
        if session.versions.count > 1 { out.append(ComposerAction(title: "Delete", symbol: "trash", kind: .button({ deleting = v }))) }
        return out
    }

    // MARK: The picture

    /// A tool that needs all the room there is, whatever the picture's shape.
    private var canvasFills: Bool { tool == .frame }

    private var canvas: some View {
        let ratio = tool == nil ? session.work?.ratio ?? current.ratio : current.ratio
        return Group {
            if tool == .frame, let image {
                FrameCanvas(image: image, ratio: current.ratio, frame: $frame, shape: shape, canGrow: hasKlein)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Theme.Palette.card
                    .overlay { if let image { picture(image) } }
                    .aspectRatio(ratio, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous))
            }
        }
        .layoutPriority(-1)   // gives way to what's under it
        .accessibilityElement(children: tool == nil ? .ignore : .contain)
        .accessibilityLabel("Picture: \(current.said)")
        .accessibilityAddTraits(.isImage)
    }

    @ViewBuilder private func picture(_ image: UIImage) -> some View {
        if tool == .paint {
            PaintCanvas(image: image, strokes: $strokes, brush: brush)
        } else if comparing, let before {
            CompareCanvas(before: before, after: image)
        } else {
            Image(uiImage: image).resizable().scaledToFill()
                .overlay { if let w = session.work { coming(w) } }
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
                Image(uiImage: p).resizable()
                    .blur(radius: 22 * (1 - k) * (1 - k))
                    .opacity(min(1, k * 1.6))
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
            line(tool == nil ? current.said : "", PictureSize(current.width, current.height).text)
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

    // MARK: Tools

    private struct ToolItem: Identifiable { var title: String, symbol: String, run: () -> Void; var needsKlein = false; var id: String { title } }

    private var tools: [ToolItem] {
        [ToolItem(title: "Paint", symbol: "paintbrush.pointed", run: { open(.paint) }, needsKlein: true),
         ToolItem(title: "Frame", symbol: "crop", run: { open(.frame) }),
         ToolItem(title: "Cut out", symbol: "person.and.background.dotted", run: { comparing = false; session.cutOut() }),
         ToolItem(title: "Sharpen", symbol: "sparkle", run: { comparing = false; session.sharpen() })]
    }

    private func off(_ t: ToolItem) -> Bool { session.isBusy || (t.needsKlein && !hasKlein) || (t.title == "Cut out" && current.cutOut) }

    private var toolRow: some View {
        HStack(spacing: Theme.Space.m) {
            ForEach(tools) { t in
                Button(action: t.run) {
                    VStack(spacing: Theme.Space.s) {
                        Image(systemName: t.symbol).font(.system(size: 18)).frame(height: 20)
                        Text(t.title).font(Theme.Typography.label).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(Theme.Palette.text)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                }
                .buttonStyle(.press)
                .disabled(off(t))
            }
        }
    }

    private var toolList: some View {
        VStack(spacing: 0) {
            ForEach(tools) { t in
                Button(action: t.run) {
                    HStack(spacing: Theme.Space.l) {
                        Image(systemName: t.symbol).font(.system(size: 18)).frame(width: 26)
                        Text(t.title).font(Theme.Typography.rowTitle)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Theme.Palette.text)
                    .frame(minHeight: 54)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .disabled(off(t))
                if t.id != tools.last?.id { Hairline() }
            }
        }
    }

    private func open(_ t: Tool) {
        stage.takeCursorOut()
        withAnimation(Theme.Motion.pane) {
            comparing = false
            strokes = []; frame = Self.whole; shape = nil
            tool = t
        }
    }

    private func close() {
        guard tool != nil else { return }
        withAnimation(Theme.Motion.pane) { tool = nil }
        strokes = []; frame = Self.whole; shape = nil
    }

    @ViewBuilder private var controls: some View {
        let row = HStack(spacing: Theme.Space.m) {
            Button { close() } label: { RoundIcon(symbol: "xmark") }.buttonStyle(.press).accessibilityLabel("Close")
            if tool == .paint {
                Slider(value: $brush, in: 0.03...0.3).tint(Theme.Palette.text).accessibilityLabel("Brush size")
                Button { strokes.removeLast() } label: { RoundIcon(symbol: "arrow.uturn.backward") }
                    .buttonStyle(.press).disabled(strokes.isEmpty).accessibilityLabel("Undo")
                action("Remove", off: strokes.isEmpty) { let s = strokes; close(); session.redraw(s, as: nil) }
            } else {
                if wide { Spacer(minLength: 0) } else { shapes }
                action(grows ? "Extend" : "Crop", off: frame == Self.whole) { let f = frame; close(); session.reframe(f) }
            }
        }
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            row
            if wide, tool == .frame { shapes }
        }
        .frame(minHeight: 60)
    }

    private func action(_ title: String, off: Bool, _ run: @escaping () -> Void) -> some View {
        Button(title, action: run).buttonStyle(.pillMain).disabled(off).opacity(off ? 0.4 : 1)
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
        .frame(maxWidth: wide ? 220 : .infinity)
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
        return Button { withAnimation(Theme.Motion.quick) { session.shown = v.id } } label: {
            AttachmentThumb(attachment: v.picture, side: 80)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(shape)
                .overlay { if on { shape.inset(by: -2).stroke(Theme.Palette.text, lineWidth: 2) } }
                .contentShape(shape)
        }
        .buttonStyle(.press)
        .disabled(session.isBusy)
        .contextMenu {
            Button("Save to Photos", systemImage: "square.and.arrow.down") { PictureFiles.saveToPhotos(v.picture) }
            ShareLink(item: AttachmentStore.url(v.picture)) { Label("Share", systemImage: "square.and.arrow.up") }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = v }
        }
        .accessibilityLabel(v.said)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    #if DEBUG || targetEnvironment(simulator)
    private func demo() {
        switch UIDemo.scene {
        case "edit-paint":
            open(.paint)
            strokes = [BrushStroke(points: stride(from: 0, through: 6.4, by: 0.3).map { CGPoint(x: 0.52 + 0.13 * cos($0), y: 0.4 + 0.12 * sin($0)) } + [CGPoint(x: 0.52, y: 0.4)], width: 0.14)]
        case "edit-frame": open(.frame); choose(.screen)
        case "edit-compare": Task { try? await Task.sleep(for: .seconds(1)); comparing = true }
        default: break
        }
    }
    #endif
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

private struct CompareCanvas: View {
    let before: UIImage, after: UIImage
    @State private var at: CGFloat = 0.5

    var body: some View {
        GeometryReader { g in
            let x = at * g.size.width
            ZStack(alignment: .topLeading) {
                Image(uiImage: after).resizable().scaledToFill().frame(width: g.size.width, height: g.size.height).clipped()
                Image(uiImage: before).resizable().scaledToFill().frame(width: g.size.width, height: g.size.height)
                    .mask(alignment: .leading) { Color.black.frame(width: x) }
                Rectangle().fill(.white).frame(width: 2).offset(x: x - 1)
                Circle().fill(.white).frame(width: 28, height: 28).shadow(color: .black.opacity(0.3), radius: 6, y: 2)
                    .position(x: x, y: g.size.height / 2)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { at = min(1, max(0, $0.location.x / max(1, g.size.width))) })
        }
        .accessibilityElement()
        .accessibilityLabel("Before and after")
        .accessibilityValue("\(Int(at * 100))%")
        .accessibilityAdjustableAction { d in at = min(1, max(0, at + (d == .increment ? 0.1 : -0.1))) }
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

    private struct Grip { var left = false, right = false, top = false, bottom = false; var start: CGRect
        var moves: Bool { !(left || right || top || bottom) } }
    private static let knob: CGFloat = 20
    /// how far past the picture's edges a frame can go, in parts of it
    private static let most: CGFloat = 1

    var body: some View {
        GeometryReader { g in
            let view = held ?? CGRect(x: 0, y: 0, width: 1, height: 1).union(frame)
            let k = scale(view, g.size)
            let at = { (r: CGRect) -> CGRect in place(r, view, k, g.size) }
            let p = at(CGRect(x: 0, y: 0, width: 1, height: 1)), f = at(frame)
            ZStack(alignment: .topLeading) {
                Hatch().fill(Theme.Palette.surfaceStrong).frame(width: f.width, height: f.height).clipped().offset(x: f.minX, y: f.minY)
                Image(uiImage: image).resizable().frame(width: p.width, height: p.height).offset(x: p.minX, y: p.minY)
                // what's left out
                Path { q in q.addRect(CGRect(origin: .zero, size: g.size).insetBy(dx: -200, dy: -200)); q.addRect(f) }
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

    func makeUIView(context: Context) -> PaintView { PaintView() }

    func updateUIView(_ v: PaintView, context: Context) {
        v.picture.image = image
        v.brush = brush
        v.onStroke = { strokes.append($0) }
        if v.shade.strokes != strokes { v.shade.strokes = strokes }
    }
}

final class PaintView: UIScrollView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    let picture = UIImageView()
    let shade = ShadeView()
    var brush: CGFloat = 0.1
    var onStroke: (BrushStroke) -> Void = { _ in }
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

    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        let w = bounds.width, h = bounds.height
        c.setFillColor(UIColor.black.withAlphaComponent(0.58).cgColor)
        c.fill(bounds)
        c.setBlendMode(.clear)
        c.setLineCap(.round); c.setLineJoin(.round)
        for s in strokes + (current.map { [$0] } ?? []) {
            guard let first = s.points.first else { continue }
            c.setLineWidth(s.width * w)
            c.move(to: CGPoint(x: first.x * w, y: first.y * h))
            if s.points.count == 1 { c.addLine(to: CGPoint(x: first.x * w + 0.1, y: first.y * h)) }
            for p in s.points.dropFirst() { c.addLine(to: CGPoint(x: p.x * w, y: p.y * h)) }
            c.strokePath()
        }
    }
}
