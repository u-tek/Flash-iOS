/*
 * ImageStudioView.swift — Create: describe a picture in the ask box and the phone makes it
 * with Stable Diffusion, sharpening out of a blur. The knobs ComfyUI and the WebUIs expose
 * (negative prompt, steps, guidance, sampler, seed, batch, image to image) are behind one
 * button (StudioOptions). Every picture is kept in an "Image Studio" chat, so it also shows
 * under Files → Images, and its settings can be used again.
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
    @AppStorage("studio.scheduler") private var scheduler = DiffusionRequest.Scheduler.dpm.rawValue
    @AppStorage("studio.count") private var count = 1
    @AppStorage("studio.previews") private var previews = true
    @AppStorage("studio.negative") private var negative = ""

    @State private var style: StylePreset?
    @State private var fixedSeed = false
    @State private var seedText = ""
    @State private var strength = 0.6
    @State private var installed: [DiffusionModel] = []
    @State private var showModels = false
    @State private var showOptions = UIDemo.scene == "options"
    @State private var error: String?
    /// the picture on the canvas; nil = the newest
    @State private var shown: UUID?
    @State private var canvasImage: UIImage?
    @State private var fullImage: IdentifiedImage?

    private var model: DiffusionModel? { installed.first { $0.id == modelId } ?? installed.first }
    private var wide: Bool { sizeClass == .regular }
    private var startPicture: Attachment? { ask.attachments.first { $0.kind == .image } }

    var body: some View {
        let items = recent()
        let current = items.first { $0.attachment.id == shown } ?? items.first
        Group {
            if wide {
                HStack(alignment: .top, spacing: Theme.Space.xxl) {
                    canvas(current)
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
                        canvas(current)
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
        .roomForAskBox()
        .screenBackground()
        .navigationTitle("Create")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { stage.takeCursorOut(); showOptions = true } label: { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("Model and options")
            }
        }
        .sheet(isPresented: $showOptions) { options }
        .sheet(isPresented: $showModels, onDismiss: reload) { DiffusionModelsView() }
        .fullScreenCover(item: $fullImage) { PictureViewer(image: $0.image) }
        .task(id: current?.attachment.id) { await showOnCanvas(current?.attachment) }
        .onChange(of: downloads.activeDownload?.status) { reload() }
        .onAppear {
            reload()
            fillAskBox()
        }
        .onChange(of: model?.id) { fillAskBox() }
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

    private func canvas(_ current: Recent?) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous)
        let k = diffusion.stepCount > 0 ? Double(diffusion.step) / Double(diffusion.stepCount) : 0
        let busy = diffusion.isBusy
        return ZStack {
            shape.fill(Theme.Palette.card)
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
        .aspectRatio(1, contentMode: .fit)
        .clipShape(shape)
        .contentShape(shape)
        .onTapGesture { if !busy, let img = canvasImage { fullImage = IdentifiedImage(image: img) } }
        .contextMenu {
            if !busy, let current { menuItems(current) }
        }
        .animation(Theme.Motion.quick, value: busy)
        .accessibilityElement(children: installed.isEmpty ? .contain : .ignore)
        .accessibilityLabel(busy ? "Making the picture" : current.map { "Picture: \($0.title)" } ?? "No picture yet")
        .accessibilityAddTraits(.isImage)
    }

    /// No model yet: what it takes, and the button to get one.
    private var gettingStarted: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Spacer(minLength: 0)
            Text("Pictures are made on your phone, offline. First pick a model to download, about 1 to 3 GB.")
                .font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let d = downloads.activeDownload, d.catalogId.hasPrefix("sd-") {
                StatusLine(text: d.status == .failed ? (d.errorMessage ?? "The download failed") : "Downloading, \(Int(downloads.overallProgress * 100))%",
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
        Button("Use these settings", systemImage: "arrow.uturn.backward") { reuse(item) }
        if model?.canEdit == true {
            Button("Start from this picture", systemImage: "photo") { startFrom(item) }
        }
        Button("Save to Photos", systemImage: "square.and.arrow.down") { save(item) }
        ShareLink(item: AttachmentStore.url(item.attachment)) { Label("Share", systemImage: "square.and.arrow.up") }
    }

    /// "This picture" in the + menu.
    private var pictureActions: [ComposerAction] {
        let items = recent()
        guard let item = items.first(where: { $0.attachment.id == shown }) ?? items.first, !diffusion.isBusy else { return [] }
        var out = [ComposerAction(title: "Save to Photos", symbol: "square.and.arrow.down", kind: .button({ save(item) })),
                   ComposerAction(title: "Use these settings", symbol: "arrow.uturn.backward", kind: .button({ reuse(item) }))]
        if model?.canEdit == true {
            out.append(ComposerAction(title: "Start from this", symbol: "photo", kind: .button({ startFrom(item) })))
        }
        return out
    }

    private var options: some View {
        StudioOptions(installed: installed, model: model, onModel: select,
                      onMoreModels: { showOptions = false; Task { try? await Task.sleep(for: .milliseconds(450)); showModels = true } },
                      onComfy: { showOptions = false; router.push(.comfy) },
                      style: $style, steps: $steps, guidance: $guidance, count: $count, scheduler: $scheduler,
                      fixedSeed: $fixedSeed, seedText: $seedText, previews: $previews, negative: $negative,
                      strength: $strength, startPicture: startPicture,
                      onStartPicture: { a in ask.attachments = a.map { [$0] } ?? [] })
    }

    // MARK: - Actions

    private func reload() {
        installed = DiffusionCatalog.installed()
        if UIDemo.isOn { installed = [UIDemo.imageModel] }
        if !installed.contains(where: { $0.id == modelId }), let first = installed.first { modelId = first.id }
    }

    private func showOnCanvas(_ a: Attachment?) async {
        guard let a else { canvasImage = nil; return }
        let path = AttachmentStore.url(a).path
        let img = await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: path)?.preparingForDisplay() }.value
        guard !Task.isCancelled else { return }
        withAnimation(Theme.Motion.quick) { canvasImage = img }
    }

    private func save(_ item: Recent) {
        if let img = UIImage(contentsOfFile: AttachmentStore.url(item.attachment).path) { UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil) }
    }

    private func startFrom(_ item: Recent) { ask.attachments = [item.attachment] }

    private func select(_ m: DiffusionModel) {
        modelId = m.id
        steps = 0; guidance = -1   // the new model's own defaults
        if !m.canEdit { ask.attachments = [] }
    }

    private func generate() {
        guard let m = model else { showModels = true; return }
        let text = ask.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let start = startPicture.flatMap { UIImage(contentsOfFile: AttachmentStore.url($0).path) }
        ask.text = ""
        ask.attachments = []
        stage.takeCursorOut()
        stage.sent()
        error = nil
        let full = style.map { text + ", " + $0.suffix } ?? text
        let neg = [negative, style?.negative ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        var req = DiffusionRequest(prompt: full, negative: neg,
                                   steps: steps > 0 ? steps : m.steps,
                                   guidance: guidance >= 0 ? Float(guidance) : m.guidance)
        req.count = count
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
        let title = "Image Studio"
        let id = store.conversations.first { $0.title == title && $0.toolsEnabled == false }?.id
            ?? store.add(Conversation(title: title, toolsEnabled: false))
        let parts: [ContentPart] = results.compactMap { r in
            r.image.pngData().flatMap { AttachmentStore.save($0, mimeType: "image/png", displayName: "Picture") }.map { .generatedImage($0) }
        }
        let seeds = results.map { String($0.seed) }.joined(separator: ", ")
        let secs = results.map(\.seconds).reduce(0, +) / Double(max(results.count, 1))
        let label = "\(model.name) · \(request.steps) steps · guidance \(String(format: "%.1f", request.guidance)) · \(request.scheduler.rawValue) · seed \(seeds) · \(String(format: "%.0f", secs)) s"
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
        guard let c = store.conversations.first(where: { $0.title == "Image Studio" && $0.toolsEnabled == false }) else { return [] }
        var out: [Recent] = []
        var lastPrompt = ""
        for m in c.messages {
            if m.role == .user { lastPrompt = m.text; continue }
            for p in m.parts { if case .generatedImage(let a) = p { out.append(Recent(attachment: a, prompt: lastPrompt, label: m.modelLabel ?? "")) } }
        }
        return Array(out.reversed().prefix(30))
    }

    private func reuse(_ item: Recent) {
        let lines = item.prompt.components(separatedBy: "\n")
        ask.text = lines.first ?? item.prompt
        // "Model · 20 steps · guidance 7.0 · DPM++ 2M · seed 123 · 9 s"
        for piece in item.label.components(separatedBy: " · ") {
            if piece.hasSuffix(" steps"), let n = Int(piece.dropLast(6)) { steps = n }
            if piece.hasPrefix("guidance "), let g = Double(piece.dropFirst(9)) { guidance = g }
            if piece.hasPrefix("seed "), let s = piece.dropFirst(5).components(separatedBy: ", ").first { seedText = s; fixedSeed = true }
            if let s = DiffusionRequest.Scheduler(rawValue: piece) { scheduler = s.rawValue }
            if let m = installed.first(where: { $0.name == piece }) { modelId = m.id }
        }
    }
}

private struct IdentifiedImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// A picture on its own, with Share and Save.
struct PictureViewer: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss
    @State private var saved = false

    var body: some View {
        NavigationStack {
            Image(uiImage: image).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.ignoresSafeArea())
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                            saved = true
                        } label: { Image(systemName: saved ? "checkmark" : "square.and.arrow.down") }
                            .accessibilityLabel(saved ? "Saved" : "Save to Photos")
                        ShareLink(item: Image(uiImage: image), preview: SharePreview("Picture", image: Image(uiImage: image)))
                    }
                }
        }
        .preferredColorScheme(.dark)
    }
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
    let startPicture: Attachment?
    let onStartPicture: (Attachment?) -> Void
    @State private var photo: PhotosPickerItem?
    @Environment(\.dismiss) private var dismiss

    private var stepCount: Int { steps > 0 ? steps : (model?.steps ?? 20) }
    private var guidanceNow: Double { guidance >= 0 ? guidance : Double(model?.guidance ?? 7) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if !installed.isEmpty {
                        Picker("Model", selection: Binding(get: { model?.id ?? "" }, set: { id in installed.first { $0.id == id }.map(onModel) })) {
                            ForEach(installed) { Text($0.name).tag($0.id) }
                        }
                        if let m = model { LabeledContent("Size", value: "\(m.side) × \(m.side)") }
                    }
                    Button("Get more models", action: onMoreModels)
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
                            slider("How much to change", value: "\(Int(strength * 100))%", $strength, 0.1...1, 0.05)
                            Button("Remove the photo", role: .destructive) { onStartPicture(nil) }
                        }
                    }
                }
                Section {
                    DisclosureGroup("More") {
                        slider("Guidance", value: String(format: "%.1f", guidanceNow),
                               Binding(get: { guidanceNow }, set: { guidance = $0 }), 0...15, 0.5)
                        Picker("Sampler", selection: $scheduler) {
                            ForEach(DiffusionRequest.Scheduler.allCases) { Text($0.rawValue).tag($0.rawValue) }
                        }
                        TextField("Leave out (blurry, text, watermark)", text: $negative, axis: .vertical).lineLimit(1...4)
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
                            Text("Nodes, Z-Image, FLUX").foregroundStyle(Theme.Palette.textSecondary)
                            Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Palette.textTertiary)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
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

// MARK: - Getting models

struct DiffusionModelsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var downloads = DownloadManager.shared
    @State private var installed: [DiffusionModel] = []
    @State private var query = ""
    @State private var results: [HuggingFace.ModelInfo] = []
    @State private var searching = false
    @State private var picked: HuggingFace.ModelInfo?
    @State private var error: String?

    private let ramGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824

    var body: some View {
        NavigationStack {
            List {
                if let d = downloads.activeDownload, d.status != .complete {
                    Section("Downloading") {
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text(installedName(d.catalogId)).font(Theme.Typography.body.weight(.medium))
                            ProgressView(value: downloads.overallProgress)
                            HStack {
                                Text(d.status == .failed ? (d.errorMessage ?? "Failed") : "\(Int(downloads.overallProgress * 100))%")
                                Spacer()
                                if d.status == .downloading { Button("Pause") { downloads.pauseDownload() } }
                                else if d.status == .paused || d.status == .failed { Button("Resume") { downloads.resumeDownload() } }
                                Button("Cancel", role: .destructive) { downloads.cancelDownload() }
                            }
                            .font(Theme.Typography.meta).buttonStyle(.borderless)
                        }
                    }
                }
                if !installed.isEmpty {
                    Section("On this phone") {
                        ForEach(installed) { m in
                            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                                Text(m.name).font(Theme.Typography.body.weight(.medium))
                                Text("\(m.sizeText) · \(m.side)×\(m.side)\(m.canEdit ? " · can edit photos" : "")")
                                    .font(Theme.Typography.meta).foregroundStyle(.secondary)
                            }
                        }
                        .onDelete { idx in
                            for i in idx {
                                if LocalDiffusion.shared.loadedId == installed[i].id { LocalDiffusion.shared.unload() }
                                DiffusionCatalog.delete(installed[i].id)
                            }
                            reload()
                        }
                    }
                }
                Section {
                    ForEach(DiffusionCatalog.featured.filter { f in !installed.contains { $0.id == f.id } }) { m in
                        modelRow(m)
                    }
                } header: { Text("Recommended") } footer: {
                    Text("These are Core ML conversions made for iPhone. Pictures are made on the phone and never leave it. Check each model's licence before using pictures commercially.")
                }
                Section {
                    HStack {
                        TextField("Search Hugging Face (e.g. dreamshaper)", text: $query)
                            .submitLabel(.search).onSubmit(search)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                        if searching { ProgressView() }
                    }
                    ForEach(results) { r in
                        Button { picked = r } label: {
                            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                                Text(r.name).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                                Text("\(r.owner) · \(r.downloads) downloads").font(Theme.Typography.meta).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let error { ErrorNotice(text: error) }
                } header: { Text("More on Hugging Face") } footer: {
                    Text("Only Core ML conversions for Apple's Stable Diffusion pipeline work here (repos with .mlmodelc folders, a zip of them, or .mlpackage files).")
                }
            }
            .navigationTitle("Image models")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $picked) { RepoDiffusionOptions(info: $0) { picked = nil; reload() } }
            .onAppear { reload(); if results.isEmpty { search() } }
            .onChange(of: downloads.activeDownload?.status) { reload() }
        }
    }

    private func modelRow(_ m: DiffusionModel) -> some View {
        let tooBig = ramGB + 0.5 < m.minRAMGB
        let downloading = downloads.activeDownload?.catalogId == m.id
        return VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack {
                Text(m.name).font(Theme.Typography.body.weight(.medium))
                Spacer()
                Text(m.sizeText).font(Theme.Typography.meta).foregroundStyle(.secondary)
            }
            Text(m.note).font(Theme.Typography.secondary).foregroundStyle(.secondary)
            if let l = m.license { Text(l).font(Theme.Typography.tiny).foregroundStyle(.secondary) }
            if tooBig {
                Label("Needs about \(Int(m.minRAMGB)) GB of RAM; this phone has \(Int(ramGB.rounded())) GB.", systemImage: "exclamationmark.triangle")
                    .font(Theme.Typography.meta).foregroundStyle(Theme.Palette.fitWarn)
            }
            Button(downloading ? "Downloading…" : "Download") { start(m) }
                .buttonStyle(.bordered).disabled(downloading)
        }
        .padding(.vertical, Theme.Space.xs)
    }

    private func start(_ m: DiffusionModel) {
        error = nil
        Task {
            do { try await DiffusionCatalog.download(m) } catch { self.error = error.localizedDescription }
        }
    }

    private func installedName(_ id: String) -> String {
        DiffusionCatalog.info(id)?.name ?? DiffusionCatalog.featured.first { $0.id == id }?.name ?? id
    }

    private func reload() { installed = DiffusionCatalog.installed() }

    private func search() {
        searching = true; error = nil
        Task {
            do { results = try await DiffusionCatalog.search(query) } catch { self.error = error.localizedDescription }
            searching = false
        }
    }
}

/// What one Hugging Face repo offers: its compiled folders, zips or packages.
private struct RepoDiffusionOptions: View {
    let info: HuggingFace.ModelInfo
    var onStart: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var options: [DiffusionModel]?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let options {
                    if options.isEmpty {
                        Text("No Core ML Stable Diffusion files in this repo that Apple's pipeline can read.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(options) { m in
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text(m.name).font(Theme.Typography.body.weight(.medium))
                            Text("\(m.sizeText) · \(m.xl ? "SDXL" : "SD") · \(m.path.isEmpty ? "repo root" : m.path)")
                                .font(Theme.Typography.meta).foregroundStyle(.secondary)
                            if m.layout != .compiled {
                                Text(m.layout == .zip ? "Unpacked on the phone after the download." : "Compiled on the phone after the download (a few minutes).")
                                    .font(Theme.Typography.meta).foregroundStyle(.secondary)
                            }
                            Button("Download") {
                                Task {
                                    do { try await DiffusionCatalog.download(m); onStart(); dismiss() }
                                    catch { self.error = error.localizedDescription }
                                }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                } else if error == nil {
                    ProgressView()
                }
                if let error { ErrorNotice(text: error) }
            }
            .navigationTitle(info.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .task {
                do { options = try await DiffusionCatalog.detect(repo: info.id) } catch { self.error = error.localizedDescription }
            }
        }
    }
}
