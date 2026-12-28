/*
 * ImageStudioView.swift — Create: describe a picture in the ask box and the phone makes it
 * with Z-Image, MOSS-Image, FLUX.2 klein or Stable Diffusion, sharpening step by step. The
 * knobs ComfyUI and the WebUIs expose (negative prompt, steps, guidance, sampler, seed, batch)
 * open out of the model's name (PictureMenu); shape, look and LoRAs are over the ask box
 * (PictureChips). Getting models is DiffusionModelsView, LoRAs PictureLoras. Every picture is kept
 * in an "Image Studio" chat, so it also shows under Files → Images, and its settings can be used again.
 *
 * Layout and colours come from Theme / Components like the rest of the app.
 */

import SwiftUI
import HubKit

struct ImageStudioView: View {
    @Environment(ConversationStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var diffusion = LocalDiffusion.shared
    @State private var downloads = DownloadManager.shared
    @State private var stage = AskStage.shared
    @State private var ask = AskStage.shared.model(for: .create)

    @AppStorage("studio.model") private var modelId = ""
    @AppStorage("studio.steps") private var steps = 0
    @AppStorage("studio.guidance") private var guidance = -1.0
    /// The model those two were set for: another one draws with its own.
    @AppStorage("studio.tuned") private var tuned = ""
    @AppStorage("studio.scheduler") private var scheduler = DiffusionRequest.Scheduler.dpm.rawValue
    @AppStorage("studio.count") private var count = 1
    @AppStorage("studio.previews") private var previews = true
    @AppStorage("studio.negative") private var negative = ""
    @AppStorage("studio.side") private var side = 768
    @AppStorage("studio.shape") private var shape = PictureShape.square

    @AppStorage("studio.look") private var look = ""
    @State private var fixedSeed = false
    @State private var seedText = ""
    @State private var strength = 0.6
    /// Another shape than the photo it starts from (nil: the photo's).
    @State private var newShape: PictureShape?
    @State private var startSize: CGSize?
    @State private var installed: [DiffusionModel] = []
    @State private var showModels = UIDemo.scene == "imagemodels"
    @State private var showMenu = UIDemo.scene == "options"
    @State private var showLoras = UIDemo.scene == "loras"
    @State private var loras = PictureLoras.shared
    /// the questions that end in a prompt
    @State private var talk: PromptTalk?
    @Namespace private var space
    @State private var error: String?
    /// the picture on the canvas; nil = the newest
    @State private var shown: UUID?
    @State private var canvasImage: UIImage?
    @State private var show: PictureShow?
    @State private var deleting: Attachment?
    /// the shape of the one being made
    @State private var making: PictureSize?
    @State private var room = CGSize.zero
    /// the Duo partly folded: the canvas has the left side
    @State private var fold = Fold.none
    /// how many of the pictures are across; 0: one, on the canvas
    @State private var across = 0
    @State private var pinched: CGFloat = 1
    @Namespace private var grid
    /// the canvas has the next picture's shape, since that was changed
    @State private var reshaped = false
    @State private var pulling = false

    private var model: DiffusionModel? { (installed.first { $0.id == modelId } ?? installed.first).map { $0.pack?.model ?? $0 } }
    private var isTuned: Bool { model.map { $0.tuning == tuned } ?? false }
    /// 0 and -1: the model's own.
    private var stepsSet: Binding<Int> {
        Binding(get: { isTuned ? steps : 0 }, set: { tune(model, steps: $0, guidance: isTuned ? guidance : -1) })
    }
    private var guidanceSet: Binding<Double> {
        Binding(get: { isTuned ? guidance : -1 }, set: { tune(model, steps: isTuned ? steps : 0, guidance: $0) })
    }
    private func tune(_ m: DiffusionModel?, steps: Int, guidance: Double) {
        self.steps = steps; self.guidance = guidance
        tuned = m?.tuning ?? ""
    }
    private var wide: Bool { sizeClass == .regular }
    private var style: StylePreset? { StylePreset.all.first { $0.name == look } }
    private var startPicture: Attachment? { ask.attachments.first { $0.kind == .image } }

    var body: some View {
        let items = recent()
        let current = items.first { $0.attachment.id == shown } ?? items.first
        let ratio = ratio(current)
        Group {
            if across > 0 {
                PictureGallery(pictures: items.map(\.attachment), across: $across, levels: wide ? [3, 6] : [3, 5], shown: $shown, space: grid) { a in
                    if let i = items.first(where: { $0.attachment.id == a.id }) { menuItems(i) }
                }
                .transition(.opacity)
            } else if wide {
                TwoSides(AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Space.xxl)), at: .top) { _ in
                    canvas(current, ratio)
                } second: { _ in
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        caption(current)
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: Theme.Space.m)], spacing: Theme.Space.m) {
                                ForEach(items, id: \.attachment.id) { thumb($0, chosen: current) }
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
                        canvas(current, ratio).frame(maxWidth: .infinity)
                        caption(current)
                        if items.count > 1 { strip(items, chosen: current) }
                    }
                    .padding(.horizontal, Theme.Space.page)
                    .padding(.top, Theme.Space.s)
                    .padding(.bottom, Theme.Space.l)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDisabled(pulling)
                .softTop()
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
        .seesFold { fold = $0 }
        .safeAreaInset(edge: .bottom, spacing: 0) { if model != nil, !diffusion.isBusy, across == 0 { chips.transition(.opacity.combined(with: .offset(y: 16))) } }
        .animation(Theme.Motion.pop, value: diffusion.isBusy)
        .background { watches }
        .roomForAskBox()
        .screenBackground()
        .navigationTitle(NavItem.create.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                ModelTitle(label: model?.name ?? "Get a model", color: diffusion.isBusy ? Theme.Glows.image.a : Theme.Glows.ready.a) {
                    stage.takeCursorOut()
                    if installed.isEmpty { showModels = true } else { showMenu = true }
                }
                .popover(isPresented: $showMenu) { menu.presentationCompactAdaptation(.popover) }
            }
            .sharedBackgroundVisibility(.hidden)   // the pill has its own glass
            if items.count > 1, !diffusion.isBusy {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { if across == 0 { showAll() } else { withAnimation(Theme.Motion.page) { across = 0 } } } label: {
                        Image(systemName: across == 0 ? "square.grid.3x3" : "photo").contentTransition(.symbolEffect(.replace))
                    }
                    .accessibilityLabel(across == 0 ? "All pictures" : "One picture")
                }
            }
        }
        .sheet(isPresented: $showModels, onDismiss: reload) { DiffusionModelsView() }
        .sheet(isPresented: $showLoras) {
            if let pack = model?.pack {
                NavigationStack {
                    PictureLorasPage(pack: pack)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showLoras = false } } }
                }
            }
        }
        .sheet(item: $talk) { t in PromptBuilderView(talk: t, uses: "Use it", onUse: use) }
        .pictureViewer($show, from: space) { id in withAnimation(Theme.Motion.quick) { shown = id } }   // it goes back to the canvas
        .deletesPicture($deleting, delete: delete)
        .task(id: current?.attachment.id) { await showOnCanvas(current?.attachment) }
        .onChange(of: downloads.activeDownload?.status) { reload() }
        .onAppear {
            reload()
            fillAskBox()
            if UIDemo.scene == "describe" || UIDemo.scene == "described" { let t = PromptTalk(.picture(sentences: true)); t.demo(UIDemo.scene == "describe" ? .asking(0) : .done); talk = t }
            if UIDemo.scene == "viewer", let first = items.dropFirst().first { show = PictureShow(items.map(\.attachment), first: first.attachment.id) }
        }
        .onChange(of: model?.id) {
            if let model, !model.canEdit { ask.attachments = [] }
            fillAskBox()
        }
        .onChange(of: startPicture?.id) {
            newShape = nil
            startSize = startPicture.flatMap { PictureFiles.image($0)?.size }
        }
    }

    /// The shape, look and LoRAs of the next picture; with a photo to start from, the photo's
    /// shape unless one is chosen.
    private var chips: some View {
        PictureChips(shape: Binding(get: { startPicture == nil ? shape : newShape },
                                    set: { v in if startPicture != nil { newShape = v } else if let v { shape = v } }),
                     shaped: model?.sides.isEmpty == false, fromPhoto: startPicture != nil, look: $look,
                     loras: model?.pack.flatMap { p in p.loraBases.isEmpty ? nil : loras.on(for: p.id).map(\.name) },
                     onLoras: { stage.takeCursorOut(); showLoras = true }, onHelp: help)
    }

    private var menu: some View {
        PictureMenu(installed: installed.map { $0.pack?.model ?? $0 }, model: model, took: took,
                    knobs: PictureKnobs(steps: stepsSet, guidance: guidanceSet, count: $count, side: $side, scheduler: $scheduler, negative: $negative,
                                        strength: $strength, fixedSeed: $fixedSeed, seed: $seedText, previews: $previews),
                    fromPhoto: startPicture != nil, onModel: { DiffusionCatalog.choose($0) },
                    onMore: { showModels = true }, onComfy: { router.push(.comfy) })
    }

    /// How long the last picture took with each model.
    private var took: [String: Double] {
        var out: [String: Double] = [:]
        for r in recent() where out[r.model] == nil {
            out[r.model] = r.label.components(separatedBy: " · ").last.flatMap { $0.hasSuffix(" s") ? Double($0.dropLast(2)) : nil }
        }
        return out
    }

    /// What the next picture will measure, or nil when the model has only its own square.
    private func size(_ m: DiffusionModel) -> PictureSize? {
        m.sides.isEmpty ? nil : size(m.sides.contains(side) ? side : m.side)
    }
    private func size(_ px: Int) -> PictureSize {
        guard startPicture != nil, let from = startSize else { return shape.size(px) }
        return newShape?.size(px) ?? PictureSize.fitting(width: from.width, height: from.height, side: px)
    }

    /// The canvas takes the shape of what's on it.
    private func ratio(_ current: Recent?) -> CGFloat {
        if diffusion.isBusy, let p = making?.ratio ?? diffusion.preview.map({ $0.size.width / max(1, $0.size.height) }) { return p }
        if reshaped, let m = model, let s = size(m) { return s.ratio }
        if current != nil, let s = canvasImage?.size, s.height > 0 { return s.width / s.height }
        return 1
    }

    /// What the ask box does on this page.
    private func fillAskBox() {
        ask.configure { a in
            a.modes = [.image]
            a.mode = .image
            a.allowsAttachments = model?.canEdit == true
            a.photosOnly = true
            a.actions = { pictureActions }
            a.light = {
                let art = LocalDiffusion.shared
                if art.isBusy { return art.step > 0 ? .image(Double(art.step) / Double(max(1, art.stepCount))) : .loading(nil) }
                return error != nil ? .error : .rest
            }
            a.isRunning = { LocalDiffusion.shared.isBusy }
            a.canSend = { !LocalDiffusion.shared.isBusy }
            a.onSend = generate
            a.onStop = { LocalDiffusion.shared.cancel() }
        }
    }

    // MARK: - Pieces

    /// What the picture is, or how far it has come.
    @ViewBuilder private func caption(_ current: Recent?) -> some View {
        if let error, !diffusion.isBusy { ErrorNotice(text: error) }
        if diffusion.isBusy {
            StatusLine(text: diffusion.step > 0 ? "Step \(diffusion.step) of \(diffusion.stepCount)" : "Loading \(model?.name ?? "the model")",
                       color: diffusion.step > 0 ? Theme.Glows.image.a : Theme.Glows.loading.a)
                .frame(minHeight: 22)
        } else if let current {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                Text(current.title).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                Spacer(minLength: 0)
                Text(current.model).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                    .layoutPriority(1)
            }
            .lineLimit(1)
            .frame(minHeight: 22)
            .accessibilityElement(children: .combine)
        }
    }

    /// What the canvas and the gallery follow.
    private var watches: some View {
        Color.clear
            .onChange(of: diffusion.isBusy) { _, busy in if busy { withAnimation(Theme.Motion.page) { across = 0 } } }
            .onChange(of: shape) { withAnimation(Theme.Motion.page) { reshaped = true } }
            .onChange(of: newShape) { withAnimation(Theme.Motion.page) { reshaped = newShape != nil } }
            .onChange(of: shown) { reshaped = false }
    }

    /// The shape of the next picture, as far as it's known.
    private var nextShape: PictureShape { startPicture == nil ? shape : newShape ?? shape }

    /// What's on the canvas.
    private func face(_ current: Recent?) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous)
        let k = diffusion.stepCount > 0 ? Double(diffusion.step) / Double(diffusion.stepCount) : 0
        let busy = diffusion.isBusy
        return shape.fill(Theme.Palette.card).overlay {
            if busy {
                FormingPicture(image: diffusion.preview, done: k).transition(.opacity)
            } else if let img = canvasImage, current != nil {
                Image(uiImage: img).resizable().scaledToFill().transition(.opacity)
            } else if installed.isEmpty {
                gettingStarted
            } else {
                Image(systemName: "paintbrush.pointed").font(.system(size: 44, weight: .light)).foregroundStyle(Theme.Palette.textTertiary)
                    .symbolEffect(.wiggle, options: .nonRepeating, value: room)
            }
        }
        .overlay {
            if pulling, let m = model, let px = size(m) {
                Text("\(nextShape.rawValue)  \(px.text)").font(Theme.Typography.line.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(Theme.Palette.text)
                    .padding(.horizontal, Theme.Space.l).frame(height: 38)
                    .glassPane(19)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .clipShape(shape)
        .matchedGeometryEffect(id: current?.attachment.id ?? Self.none, in: grid)
    }

    private func canvas(_ current: Recent?, _ ratio: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous)
        let busy = diffusion.isBusy, size = canvasSize(ratio)
        return face(current)
        .frame(width: size.width, height: size.height)
        .contentShape(shape)
        .overlay(alignment: .bottomTrailing) {
            if !busy, model?.sides.isEmpty == false {
                ShapeCorner(size: size, shape: startPicture == nil ? self.shape : newShape ?? .nearest(width: size.width, height: size.height), pulling: $pulling) { s in
                    if startPicture == nil { self.shape = s } else { newShape = s }
                }
            }
        }
        .scaleEffect(pinched)
        .simultaneousGesture(
            MagnifyGesture(minimumScaleDelta: 0.02)
                .onChanged { g in
                    guard !busy, current != nil, across == 0 else { return }
                    let k = g.magnification
                    pinched = k < 1 ? max(0.6, k) : 1 + (k - 1) * 0.25
                    if k < 0.72 { showAll() }
                }
                .onEnded { g in
                    withAnimation(Theme.Motion.page) { pinched = 1 }
                    if g.magnification > 1.3, !busy, let current { show = PictureShow(recent().map(\.attachment), first: current.attachment.id) }
                }
        )
        .modifier(GrowsFrom(id: current?.attachment.id ?? Self.none, space: space, radius: Theme.Radius.canvas))
        .onTapGesture { if !busy, let current { show = PictureShow(recent().map(\.attachment), first: current.attachment.id) } }
        .contextMenu {
            if !busy, let current { menuItems(current) }
        }
        .animation(Theme.Motion.page, value: ratio)
        .animation(Theme.Motion.quick, value: busy)
        .accessibilityElement(children: installed.isEmpty ? .contain : .ignore)
        .accessibilityLabel(busy ? "Making the picture" : current.map { "Picture: \($0.title)" } ?? "No picture yet")
        .accessibilityAddTraits(.isImage)
    }

    private static let none = UUID()

    /// From the canvas to all of them.
    private func showAll() {
        guard recent().count > 1 else { return }
        stage.takeCursorOut()
        Feel.notch()
        withAnimation(Theme.Motion.page) { across = 3; pinched = 1 }
    }

    /// As big as fits: a tall picture leaves room for the ones under it, a wide one for the ones beside it.
    private func canvasSize(_ ratio: CGFloat) -> CGSize {
        let across = max(1, room.width - 2 * Theme.Space.page)
        let side = fold.way == .book ? fold.sides(of: CGRect(origin: .zero, size: room)).map { $0.first.width - Theme.Space.page } : nil
        let most = wide ? CGSize(width: side ?? (across - Theme.Space.xxl) * 0.62, height: max(1, room.height - Theme.Space.xxl))
                        : CGSize(width: across, height: min(max(across, room.height * 0.62), max(220, room.height - 156)))   // what's under it shows too
        let w = min(most.width, most.height * ratio)
        return CGSize(width: w, height: w / ratio)
    }

    /// No model yet: what it takes, and the button to get one.
    private var gettingStarted: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Spacer(minLength: 0)
            if let d = downloads.activeDownload, d.status != .complete,
               d.catalogId.hasPrefix("sd-") || ComfyPacks.pack(d.catalogId) != nil {
                StatusLine(text: d.status == .failed ? (d.errorMessage ?? "The download failed")
                               : "\(d.status == .paused ? "Paused" : "Downloading"), \(Int(downloads.overallProgress * 100))%",
                           color: d.status == .failed ? Theme.Palette.danger : Theme.Glows.loading.a)
                ProgressLine(value: downloads.overallProgress)
            }
            Button("Choose a model") { showModels = true }.buttonStyle(.wideMain)
        }
        .padding(Theme.Space.xxl)
    }

    private func strip(_ items: [Recent], chosen: Recent?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: Theme.Space.s + 2) {
                ForEach(items, id: \.attachment.id) { thumb($0, chosen: chosen).frame(width: 80, height: 80) }
            }
            .padding(.vertical, 3)
        }
        .contentMargins(.horizontal, Theme.Space.page, for: .scrollContent)
        .frame(height: 86)
        .clipped()   // not under the clock on the Duo's cover
        .padding(.horizontal, -Theme.Space.page)
    }

    private func thumb(_ item: Recent, chosen: Recent?) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        let on = item.attachment.id == chosen?.attachment.id
        return Button { withAnimation(Theme.Motion.quick) { shown = item.attachment.id } } label: {
            AttachmentThumb(attachment: item.attachment, side: 140)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(shape)
                .overlay { if on { shape.inset(by: -2).stroke(Theme.Palette.text, lineWidth: 2).matchedGeometryEffect(id: "ring", in: space) } }
                .contentShape(shape)
        }
        .buttonStyle(.press)
        .contextMenu { menuItems(item) }
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func menuItems(_ item: Recent) -> some View {
        Button("Edit", systemImage: "paintbrush.pointed") { router.edit(item.attachment) }
        Button("Use these settings", systemImage: "arrow.uturn.backward") { reuse(item) }
        if model?.canEdit == true {
            Button("Start from this picture", systemImage: "photo") { startFrom(item) }
        }
        if PCLink.shared.pc != nil { Button("Make a video", systemImage: "film") { router.film(item.attachment) } }
        Button("Save to Photos", systemImage: "square.and.arrow.down") { save(item) }
        ShareLink(item: AttachmentStore.url(item.attachment)) { Label("Share", systemImage: "square.and.arrow.up") }
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = item.attachment }
    }

    /// What can be done with the picture, in the tray.
    private var pictureActions: [ComposerAction] {
        let items = recent()
        guard let item = items.first(where: { $0.attachment.id == shown }) ?? items.first, !diffusion.isBusy else { return [] }
        var out = [ComposerAction(title: "Edit", symbol: "paintbrush.pointed", kind: .button({ router.edit(item.attachment) })),
                   ComposerAction(title: "Save to Photos", symbol: "square.and.arrow.down", kind: .button({ save(item) })),
                   ComposerAction(title: "Use these settings", symbol: "arrow.uturn.backward", kind: .button({ reuse(item) }))]
        if model?.canEdit == true {
            out.append(ComposerAction(title: "Start from this", symbol: "photo", kind: .button({ startFrom(item) })))
        }
        if PCLink.shared.pc != nil { out.append(ComposerAction(title: "Make a video", symbol: "film", kind: .button({ router.film(item.attachment) }))) }
        out.append(ComposerAction(title: "Delete", symbol: "trash", kind: .button({ deleting = item.attachment })))
        return out
    }

    // MARK: - Actions

    private func reload() {
        // modelId can be one that's still downloading: it takes over once it's here
        installed = DiffusionCatalog.onThisPhone()
    }

    private func showOnCanvas(_ a: Attachment?) async {
        guard let a else { canvasImage = nil; return }
        let path = AttachmentStore.url(a).path
        let img = await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: path)?.preparingForDisplay() }.value
        guard !Task.isCancelled else { return }
        withAnimation(Theme.Motion.quick) { canvasImage = img }
    }

    private func save(_ item: Recent) {
        PictureFiles.saveToPhotos(item.attachment)
    }

    private func delete(_ a: Attachment) {
        let items = recent()
        // the one beside it takes its place on the canvas
        if let i = items.firstIndex(where: { $0.attachment.id == a.id }), shown == a.id || (shown == nil && i == 0) {
            shown = items.indices.contains(i + 1) ? items[i + 1].attachment.id : i > 0 ? items[i - 1].attachment.id : nil
        }
        withAnimation(Theme.Motion.quick) { store.deletePicture(a) }
    }

    /// A few questions about what's in the box (or about nothing yet), and a prompt for this model.
    private func help() {
        stage.takeCursorOut()
        talk = PromptTalk(.picture(sentences: model?.pack != nil), idea: ask.text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    private func use(_ b: PromptBuilder.Built) {
        ask.text = b.prompt
        if let s = b.shape { if startPicture == nil { shape = s } else { newShape = s } }
        if !b.leaveOut.isEmpty, model?.takesGuidance == true { negative = b.leaveOut }
        look = ""   // the prompt says how it looks
    }

    private func startFrom(_ item: Recent) { ask.attachments = [item.attachment] }

    private func generate() {
        guard let m = model else { showModels = true; return }
        let text = ask.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let start = startPicture.flatMap(PictureFiles.image), size = size(m)
        ask.text = ""
        ask.attachments = []
        stage.takeCursorOut()
        stage.sent()
        error = nil
        let full = style.map { text + ", " + $0.suffix } ?? text
        let neg = m.takesGuidance ? [negative, style?.negative ?? ""].filter { !$0.isEmpty }.joined(separator: ", ") : ""
        var req = DiffusionRequest(prompt: full, negative: neg,
                                   steps: stepsSet.wrappedValue > 0 ? stepsSet.wrappedValue : m.steps,
                                   guidance: guidanceSet.wrappedValue >= 0 && m.takesGuidance ? Float(guidanceSet.wrappedValue) : m.guidance)
        req.count = count
        req.size = size
        making = size
        req.loras = m.pack.map { PictureLoras.shared.on(for: $0.id) } ?? []
        req.scheduler = DiffusionRequest.Scheduler(rawValue: scheduler) ?? .dpm
        req.previews = previews
        if fixedSeed, let s = UInt32(seedText) { req.seed = s }
        if m.canEdit, let img = start { req.start = img; req.strength = Float(strength) }
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            defer { UIApplication.shared.isIdleTimerDisabled = false }
            do {
                let results = try await diffusion.generate(m, req)
                if fixedSeed == false, let s = results.first?.seed { seedText = String(s) }
                canvasImage = results.first?.image
                keep(results, prompt: text, request: req, model: m)
                shown = nil   // the newest
                reshaped = false
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// The "Image Studio" chat: one message per run, so pictures show in Library too.
    private func keep(_ results: [DiffusionResult], prompt: String, request: DiffusionRequest, model: DiffusionModel) {
        let id = store.conversations.first(where: \.isPictureStudio)?.id
            ?? store.add(Conversation(title: Conversation.pictureStudio, toolsEnabled: false))
        let parts: [ContentPart] = results.compactMap { r in
            r.image.pngData().flatMap { AttachmentStore.save($0, mimeType: "image/png", displayName: "Picture") }.map { .generatedImage($0) }
        }
        let seeds = results.map { String($0.seed) }.joined(separator: ", ")
        let secs = results.map(\.seconds).reduce(0, +) / Double(max(results.count, 1))
        var said = [model.name, "\(request.steps) steps"]
        if model.takesGuidance { said.append("guidance \(String(format: "%.1f", request.guidance))") }
        if model.takesSampler { said.append(request.scheduler.rawValue) }
        if let size = request.size { said.append("\(size.text) px") }
        said += request.loras.map { "LoRA \($0.name) \(Int(($0.strength * 100).rounded()))%" }
        said += ["seed \(seeds)", "\(String(format: "%.0f", secs)) s"]
        let label = said.joined(separator: " · ")
        store.update(id) { c in
            var user = Message.user(prompt)
            if !request.negative.isEmpty { user.parts.append(.text("\nLeave out: " + request.negative)) }
            c.messages.append(user)
            c.messages.append(Message(role: .assistant, parts: parts, modelLabel: label))
        }
        store.flush()
        if case .generatedImage(let a)? = parts.first { RoutineWatch.shared.picture(a, of: prompt) }
    }

    struct Recent {
        var attachment: Attachment
        var prompt: String
        /// "Model · 20 steps · guidance 7.0 · DPM++ 2M · seed 123 · 9 s"
        var label: String
        var title: String { prompt.components(separatedBy: "\n").first ?? prompt }
        var model: String { label.components(separatedBy: " · ").first ?? "" }
    }

    private func recent() -> [Recent] {
        guard let c = store.conversations.first(where: \.isPictureStudio) else { return [] }
        var out: [Recent] = []
        var lastPrompt = ""
        for m in c.messages {
            if m.role == .user { lastPrompt = m.text; continue }
            for p in m.parts { if case .generatedImage(let a) = p { out.append(Recent(attachment: a, prompt: lastPrompt, label: m.modelLabel ?? "")) } }
        }
        return Array(out.reversed().prefix(200))
    }

    private func reuse(_ item: Recent) {
        let lines = item.prompt.components(separatedBy: "\n")
        ask.text = lines.first ?? item.prompt
        // "Model · 20 steps · guidance 7.0 · DPM++ 2M · 1152 × 864 px · LoRA Pixel art 80% · seed 123 · 9 s"
        let pieces = item.label.components(separatedBy: " · ")
        if let pack = installed.first(where: { $0.name == pieces.first })?.pack {
            var used: [String: Double] = [:]
            for p in pieces where p.hasPrefix("LoRA ") && p.hasSuffix("%") {
                let words = p.dropFirst(5).dropLast().split(separator: " ")
                if let k = words.last.flatMap({ Double($0) }) { used[words.dropLast().joined(separator: " ")] = k / 100 }
            }
            PictureLoras.shared.use(used, for: pack.id)
        }
        let used = installed.first { $0.name == pieces.first } ?? model
        if let used { modelId = used.id }
        let g = pieces.first { $0.hasPrefix("guidance ") }.flatMap { Double($0.dropFirst(9)) }
        // the steps belong with the guidance: a model that has learned to do without draws in fewer
        if let used, used.takesGuidance == (g != nil) {
            tune(used, steps: pieces.first { $0.hasSuffix(" steps") }.flatMap { Int($0.dropLast(6)) } ?? 0, guidance: g ?? -1)
        }
        for piece in pieces {
            if piece.hasSuffix(" px") {
                let was = PictureSize(String(piece.dropLast(3))) ?? Int(piece.dropLast(3)).map { PictureSize($0, $0) }
                if let was {
                    shape = .nearest(width: Double(was.width), height: Double(was.height))
                    let px = Double(was.width * was.height).squareRoot()
                    side = [512, 768, 1024].min { abs(Double($0) - px) < abs(Double($1) - px) } ?? 768
                }
            }
            if piece.hasPrefix("seed "), let s = piece.dropFirst(5).components(separatedBy: ", ").first { seedText = s; fixedSeed = true }
            if let s = DiffusionRequest.Scheduler(rawValue: piece) { scheduler = s.rawValue }
        }
    }
}

/// A small copy of a picture.
struct AttachmentThumb: View {
    let attachment: Attachment
    let side: CGFloat

    var body: some View { Theme.Palette.surface.overlay { FilePicture(file: AttachmentStore.url(attachment), side: side) } }
}

/// One-tap looks, added to the prompt (and its negative prompt).
struct StylePreset: Identifiable, Equatable {
    var id: String { name }
    var name: String
    var suffix: String
    var negative: String = ""

    static let all: [StylePreset] = [
        StylePreset(name: "Photo", suffix: "photograph, 35mm, natural light, sharp focus, highly detailed",
                    negative: "painting, drawing, illustration, cartoon"),
        StylePreset(name: "Cinematic", suffix: "cinematic still, dramatic lighting, shallow depth of field, film grain"),
        StylePreset(name: "Anime", suffix: "anime style, clean line art, vibrant colors, studio quality",
                    negative: "photo, realistic"),
        StylePreset(name: "Illustration", suffix: "digital illustration, detailed, artstation"),
        StylePreset(name: "Watercolor", suffix: "watercolor painting, soft washes, paper texture"),
        StylePreset(name: "3D render", suffix: "3d render, octane, soft studio lighting, high detail"),
        StylePreset(name: "Pixel art", suffix: "pixel art, 16-bit, crisp pixels"),
        StylePreset(name: "Line drawing", suffix: "black and white line drawing, ink, minimal", negative: "color"),
    ]
}
