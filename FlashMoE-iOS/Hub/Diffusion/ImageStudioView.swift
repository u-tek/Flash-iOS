/*
 * ImageStudioView.swift — Create: describe a picture in the ask box and the phone makes it
 * with Z-Image, MOSS-Image, FLUX.2 klein or Stable Diffusion, sharpening out of a blur. The
 * knobs ComfyUI and the WebUIs expose (negative prompt, steps, guidance, sampler, seed, batch,
 * image to image, LoRAs) are behind one button (StudioOptions); only the ones the model uses are
 * shown. Getting models is DiffusionModelsView, LoRAs PictureLoras. Every picture is kept in an
 * "Image Studio" chat, so it also shows under Files → Images, and its settings can be used again.
 *
 * Layout and colours come from Theme / Components like the rest of the app.
 */

import SwiftUI
import PhotosUI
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

    @State private var style: StylePreset?
    @State private var fixedSeed = false
    @State private var seedText = ""
    @State private var strength = 0.6
    /// Another shape than the photo it starts from (nil: the photo's).
    @State private var newShape: PictureShape?
    @State private var startSize: CGSize?
    @State private var installed: [DiffusionModel] = []
    @State private var showModels = UIDemo.scene == "imagemodels"
    @State private var showOptions = UIDemo.scene == "options" || UIDemo.scene == "loras"
    @State private var error: String?
    /// the picture on the canvas; nil = the newest
    @State private var shown: UUID?
    @State private var canvasImage: UIImage?
    @State private var show: PictureShow?
    @State private var deleting: Attachment?
    /// the shape of the one being made
    @State private var making: PictureSize?
    @State private var room = CGSize.zero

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
    private var startPicture: Attachment? { ask.attachments.first { $0.kind == .image } }

    var body: some View {
        let items = recent()
        let current = items.first { $0.attachment.id == shown } ?? items.first
        let ratio = ratio(current)
        Group {
            if wide {
                HStack(alignment: .top, spacing: Theme.Space.xxl) {
                    canvas(current, ratio)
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
                .softTop()
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
        .roomForAskBox()
        .screenBackground()
        .navigationTitle("Create")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if model?.sides.isEmpty == false {
                    Menu { shapePicker.pickerStyle(.inline) } label: { Image(systemName: "aspectratio") }
                        .accessibilityLabel("Shape")
                }
                Button { stage.takeCursorOut(); showOptions = true } label: { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("Model and options")
            }
        }
        .sheet(isPresented: $showOptions) { options }
        .sheet(isPresented: $showModels, onDismiss: reload) { DiffusionModelsView() }
        .fullScreenCover(item: $show) { PictureViewer($0) }
        .deletesPicture($deleting, delete: delete)
        .task(id: current?.attachment.id) { await showOnCanvas(current?.attachment) }
        .onChange(of: downloads.activeDownload?.status) { reload() }
        .onAppear {
            reload()
            fillAskBox()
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

    /// The shape of the next picture; with a photo to start from, the photo's unless one is chosen.
    private var shapePicker: some View {
        Picker("Shape", selection: Binding(get: { startPicture == nil ? shape : newShape },
                                           set: { v in if startPicture != nil { newShape = v } else if let v { shape = v } })) {
            if startPicture != nil { Label("Same as the photo", systemImage: "photo").tag(PictureShape?.none) }
            ForEach(PictureShape.allCases) { Label($0.rawValue, systemImage: $0.symbol).tag(PictureShape?.some($0)) }
        }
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
            a.actionsTitle = "This picture"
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

    private func canvas(_ current: Recent?, _ ratio: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous)
        let k = diffusion.stepCount > 0 ? Double(diffusion.step) / Double(diffusion.stepCount) : 0
        let busy = diffusion.isBusy, size = canvasSize(ratio)
        return shape.fill(Theme.Palette.card).overlay {
            if busy {
                // comes in out of a blur, one step at a time
                if let img = diffusion.preview {
                    Image(uiImage: img).resizable().scaledToFill()
                        .blur(radius: 26 * (1 - k) * (1 - k))
                        .scaleEffect(1 + 0.14 * (1 - k))
                        .opacity(min(1, k * 2.2))
                        .animation(.smooth(duration: 0.6), value: diffusion.step)
                }
            } else if let img = canvasImage, current != nil {
                Image(uiImage: img).resizable().scaledToFill().transition(.opacity)
            } else if installed.isEmpty {
                gettingStarted
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .contentShape(shape)
        .onTapGesture { if !busy, let current { show = PictureShow(recent().map(\.attachment), first: current.attachment.id) } }
        .contextMenu {
            if !busy, let current { menuItems(current) }
        }
        .animation(Theme.Motion.quick, value: busy)
        .accessibilityElement(children: installed.isEmpty ? .contain : .ignore)
        .accessibilityLabel(busy ? "Making the picture" : current.map { "Picture: \($0.title)" } ?? "No picture yet")
        .accessibilityAddTraits(.isImage)
    }

    /// As big as fits: a tall picture leaves room for the ones under it, a wide one for the ones beside it.
    private func canvasSize(_ ratio: CGFloat) -> CGSize {
        let across = max(1, room.width - 2 * Theme.Space.page)
        let most = wide ? CGSize(width: (across - Theme.Space.xxl) * 0.62, height: max(1, room.height - Theme.Space.xxl))
                        : CGSize(width: across, height: max(across, room.height * 0.62))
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
                .overlay { if on { shape.inset(by: -2).stroke(Theme.Palette.text, lineWidth: 2) } }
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
        Button("Save to Photos", systemImage: "square.and.arrow.down") { save(item) }
        ShareLink(item: AttachmentStore.url(item.attachment)) { Label("Share", systemImage: "square.and.arrow.up") }
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = item.attachment }
    }

    /// "This picture" in the + menu.
    private var pictureActions: [ComposerAction] {
        let items = recent()
        guard let item = items.first(where: { $0.attachment.id == shown }) ?? items.first, !diffusion.isBusy else { return [] }
        var out = [ComposerAction(title: "Edit", symbol: "paintbrush.pointed", kind: .button({ router.edit(item.attachment) })),
                   ComposerAction(title: "Save to Photos", symbol: "square.and.arrow.down", kind: .button({ save(item) })),
                   ComposerAction(title: "Use these settings", symbol: "arrow.uturn.backward", kind: .button({ reuse(item) }))]
        if model?.canEdit == true {
            out.append(ComposerAction(title: "Start from this", symbol: "photo", kind: .button({ startFrom(item) })))
        }
        out.append(ComposerAction(title: "Delete", symbol: "trash", kind: .button({ deleting = item.attachment })))
        return out
    }

    private var options: some View {
        StudioOptions(installed: installed, model: model, onModel: { DiffusionCatalog.choose($0) },
                      onMoreModels: { showOptions = false; Task { try? await Task.sleep(for: .milliseconds(450)); showModels = true } },
                      onComfy: { showOptions = false; router.push(.comfy) },
                      style: $style, steps: stepsSet, guidance: guidanceSet, count: $count, scheduler: $scheduler,
                      fixedSeed: $fixedSeed, seedText: $seedText, previews: $previews, negative: $negative,
                      strength: $strength, side: $side, shapePicker: AnyView(shapePicker),
                      size: { size($0) }, startPicture: startPicture,
                      onStartPicture: { a in ask.attachments = a.map { [$0] } ?? [] })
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

extension PictureShape {
    var symbol: String { ratio == 1 ? "square" : ratio < 1 ? "rectangle.portrait" : "rectangle" }
}

/// A small copy of a picture, read and shrunk off the main thread.
struct AttachmentThumb: View {
    let attachment: Attachment
    let side: CGFloat
    @State private var image: UIImage?

    var body: some View {
        Theme.Palette.surface
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .task(id: attachment.id) {
                let path = AttachmentStore.url(attachment).path, px = side * 3
                image = await Task.detached(priority: .utility) {
                    guard let full = UIImage(contentsOfFile: path) else { return nil as UIImage? }
                    let k = px / max(1, min(full.size.width, full.size.height))
                    return k >= 1 ? full : full.preparingThumbnail(of: CGSize(width: full.size.width * k, height: full.size.height * k))
                }.value
            }
    }
}

/// The model and every knob, behind one button.
private struct StudioOptions: View {
    let installed: [DiffusionModel]
    let model: DiffusionModel?
    let onModel: (DiffusionModel) -> Void
    let onMoreModels: () -> Void
    let onComfy: () -> Void
    @Binding var style: StylePreset?
    @Binding var steps: Int
    @Binding var guidance: Double
    @Binding var count: Int
    @Binding var scheduler: String
    @Binding var fixedSeed: Bool
    @Binding var seedText: String
    @Binding var previews: Bool
    @Binding var negative: String
    @Binding var strength: Double
    @Binding var side: Int
    let shapePicker: AnyView
    let size: (Int) -> PictureSize
    let startPicture: Attachment?
    let onStartPicture: (Attachment?) -> Void
    @State private var photo: PhotosPickerItem?
    @State private var loras = PictureLoras.shared
    @Environment(\.dismiss) private var dismiss

    @State private var path: [String] = UIDemo.scene == "loras" ? ["loras"] : []

    private var stepCount: Int { steps > 0 ? steps : (model?.steps ?? 20) }
    private var guidanceNow: Double { guidance >= 0 ? guidance : Double(model?.guidance ?? 7) }

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                Section {
                    if !installed.isEmpty {
                        Picker("Model", selection: Binding(get: { model?.id ?? "" }, set: { id in installed.first { $0.id == id }.map(onModel) })) {
                            ForEach(installed) { Text($0.name).tag($0.id) }
                        }
                        if let m = model {
                            if m.sides.isEmpty {
                                LabeledContent("Size", value: "\(m.side) × \(m.side)")
                            } else {
                                shapePicker
                                Picker("Size", selection: Binding(get: { m.sides.contains(side) ? side : m.side }, set: { side = $0 })) {
                                    ForEach(m.sides, id: \.self) { Text(verbatim: size($0).text).tag($0) }
                                }
                            }
                        }
                    }
                    Button("Get more models", action: onMoreModels)
                }
                if let pack = model?.pack, !pack.loraBases.isEmpty {
                    Section {
                        NavigationLink(value: "loras") {
                            LabeledContent("LoRAs", value: loras.on(for: pack.id).map(\.name).formatted(.list(type: .and)))
                                .lineLimit(1)
                        }
                    }
                }
                Section {
                    Picker("Style", selection: Binding(get: { style?.name ?? "" }, set: { n in style = StylePreset.all.first { $0.name == n } })) {
                        Text("None").tag("")
                        ForEach(StylePreset.all) { Text($0.name).tag($0.name) }
                    }
                    Stepper("Pictures: \(count)", value: $count, in: 1...4)
                    slider("Steps", value: "\(stepCount)",
                           Binding(get: { Double(stepCount) }, set: { steps = Int($0.rounded()) }), 1...50, 1)
                }
                if model?.canEdit == true {
                    Section {
                        PhotosPicker(selection: $photo, matching: .images) {
                            HStack {
                                Text(startPicture == nil ? "Start from a photo" : "Change the photo")
                                Spacer()
                                if let a = startPicture {
                                    AttachmentThumb(attachment: a, side: 40).frame(width: 40, height: 40)
                                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                                }
                            }
                        }
                        if startPicture != nil {
                            if model?.takesStrength == true {
                                slider("How much to change", value: "\(Int(strength * 100))%", $strength, 0.1...1, 0.05)
                            }
                            Button("Remove the photo", role: .destructive) { onStartPicture(nil) }
                        }
                    }
                }
                Section {
                    DisclosureGroup("More") {
                        if model?.takesGuidance != false {
                            slider("Guidance", value: String(format: "%.1f", guidanceNow),
                                   Binding(get: { guidanceNow }, set: { guidance = $0 }), 0...15, 0.5)
                        }
                        if model?.takesSampler != false {
                            Picker("Sampler", selection: $scheduler) {
                                ForEach(DiffusionRequest.Scheduler.allCases) { Text($0.rawValue).tag($0.rawValue) }
                            }
                        }
                        if model?.takesGuidance != false {
                            TextField("Leave out (blurry, text, watermark)", text: $negative, axis: .vertical).lineLimit(1...4)
                        }
                        Toggle("Fixed seed", isOn: $fixedSeed)
                        if fixedSeed { TextField("Seed", text: $seedText).keyboardType(.numberPad) }
                        Toggle("Show the picture forming", isOn: $previews)
                        if steps > 0 || guidance >= 0 {
                            Button("Use the model's defaults") { steps = 0; guidance = -1 }
                        }
                    }
                }
                Section {
                    Button(action: onComfy) {
                        HStack {
                            Text("ComfyUI").foregroundStyle(Theme.Palette.text)
                            Spacer()
                            Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Palette.textTertiary)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .navigationDestination(for: String.self) { _ in if let pack = model?.pack { PictureLorasPage(pack: pack) } }
            .navigationTitle("Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents(UIDemo.scene == "loras" ? [.large] : [.medium, .large])
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self) { onStartPicture(ImageImport.attachment(from: d)) }
                photo = nil
            }
        }
    }

    private func slider(_ title: String, value: String, _ v: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            LabeledContent(title) { Text(value).monospacedDigit() }
            Slider(value: v, in: range, step: step).accessibilityLabel(title).accessibilityValue(value)
        }
    }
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
