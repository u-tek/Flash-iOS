/*
 * ImageStudioView.swift — the Create tab: make pictures on the phone with Stable
 * Diffusion, with the knobs ComfyUI and the WebUIs expose (negative prompt, steps,
 * guidance, sampler, seed, batch, image to image). Every result is kept in an
 * "Image Studio" chat, so it also shows under Library → Images, and tapping one
 * brings its settings back.
 *
 * Layout and colours come from Theme / Components like the rest of the app.
 */

import SwiftUI
import PhotosUI
import HubKit

struct ImageStudioView: View {
    @Environment(ConversationStore.self) private var store
    @State private var diffusion = LocalDiffusion.shared
    @State private var downloads = DownloadManager.shared
    /// shown on its own (its own stack), or opened over Home
    var standalone = true

    @AppStorage("studio.model") private var modelId = ""
    @AppStorage("studio.steps") private var steps = 0
    @AppStorage("studio.guidance") private var guidance = -1.0
    @AppStorage("studio.scheduler") private var scheduler = DiffusionRequest.Scheduler.dpm.rawValue
    @AppStorage("studio.count") private var count = 1
    @AppStorage("studio.previews") private var previews = true
    @AppStorage("studio.negative") private var negative = ""

    @State private var prompt = ""
    @State private var style: StylePreset?
    @State private var fixedSeed = false
    @State private var seedText = ""
    @State private var startImage: UIImage?
    @State private var photoItem: PhotosPickerItem?
    @State private var strength = 0.6
    @State private var installed: [DiffusionModel] = []
    @State private var showModels = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @State private var last: [DiffusionResult] = []
    @State private var fullImage: IdentifiedImage?
    @FocusState private var promptFocused: Bool

    private var model: DiffusionModel? { installed.first { $0.id == modelId } ?? installed.first }

    var body: some View {
        PageStack(own: standalone) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    canvas
                    if installed.isEmpty { emptyState } else {
                        modelRow
                        promptBox
                        styleChips
                        settings
                        if model?.canEdit == true { startPicture }
                        if let error { ErrorNotice(text: error) }
                        generateButton
                        history
                    }
                }
                .padding(Theme.Space.xl)
            }
            .scrollDismissesKeyboard(.interactively)
            .screenBackground()
            .navigationTitle("Create")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    NavigationLink { ComfyUIScreen() } label: { Label("ComfyUI", systemImage: "point.3.connected.trianglepath.dotted") }
                    Button { showModels = true } label: { Label("Models", systemImage: "square.stack.3d.down.right") }
                }
            }
            .sheet(isPresented: $showModels, onDismiss: reload) { DiffusionModelsView() }
            .fullScreenCover(item: $fullImage) { item in
                ZStack(alignment: .topTrailing) {
                    Color.black.ignoresSafeArea()
                    Image(uiImage: item.image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                    Button { fullImage = nil } label: {
                        Image(systemName: "xmark.circle.fill").font(.title).foregroundStyle(.white.opacity(0.8)).padding()
                    }
                }
            }
            .onAppear(perform: reload)
            .onChange(of: downloads.activeDownload?.status) { reload() }
            .onChange(of: photoItem) {
                Task {
                    if let d = try? await photoItem?.loadTransferable(type: Data.self), let img = UIImage(data: d) { startImage = img }
                }
            }
        }
    }

    // MARK: - Pieces

    private var canvas: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Theme.Palette.surface)
            if let img = diffusion.preview ?? last.first?.image {
                Image(uiImage: img).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
                    .onTapGesture { if !diffusion.isBusy { fullImage = IdentifiedImage(image: img) } }
            } else {
                VStack(spacing: Theme.Space.s) {
                    Image(systemName: "paintbrush.pointed").font(.largeTitle).foregroundStyle(.secondary)
                    Text("Your picture appears here").font(Theme.Typography.secondary).foregroundStyle(.secondary)
                }
            }
            if diffusion.isBusy {
                VStack(spacing: Theme.Space.s) {
                    Spacer()
                    if diffusion.stepCount > 0, diffusion.step > 0 {
                        ProgressView(value: Double(diffusion.step), total: Double(max(diffusion.stepCount, 1)))
                    } else {
                        ProgressView()
                    }
                    Text(diffusion.status ?? (diffusion.step > 0 ? "Step \(diffusion.step) of \(diffusion.stepCount)" : "Starting…"))
                        .font(Theme.Typography.meta).multilineTextAlignment(.center)
                }
                .padding(Theme.Space.m)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                .padding(Theme.Space.m)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(1, contentMode: .fit)
        .overlay(alignment: .topTrailing) {
            if !diffusion.isBusy, let img = last.first?.image {
                HStack(spacing: Theme.Space.s) {
                    ShareLink(item: Image(uiImage: img), preview: SharePreview("Picture", image: Image(uiImage: img))) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    Button { UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil) } label: { Image(systemName: "square.and.arrow.down") }
                }
                .font(Theme.Typography.secondary)
                .padding(Theme.Space.s)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(Theme.Space.s)
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text("Make pictures on your phone").font(Theme.Typography.title)
            Text("Download an image model once (about 1–3 GB). After that, pictures are made right here, without the internet and without sending your prompts anywhere.")
                .font(Theme.Typography.secondary).foregroundStyle(.secondary)
            if let d = downloads.activeDownload, DiffusionCatalog.featured.contains(where: { $0.id == d.catalogId }) || d.catalogId.hasPrefix("sd-") {
                downloadProgress(d)
            }
            Button { showModels = true } label: { Label("Choose a model", systemImage: "arrow.down.circle") }
                .buttonStyle(.prominent)
        }
    }

    private func downloadProgress(_ d: DownloadState) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            ProgressView(value: downloads.overallProgress)
            Text(d.status == .failed ? (d.errorMessage ?? "Download failed") : "Downloading… \(Int(downloads.overallProgress * 100))%")
                .font(Theme.Typography.meta).foregroundStyle(.secondary)
        }
    }

    private var modelRow: some View {
        Menu {
            ForEach(installed) { m in
                Button { select(m) } label: {
                    if m.id == model?.id { Label(m.name, systemImage: "checkmark") } else { Text(m.name) }
                }
            }
            Divider()
            Button("Get more models…", systemImage: "arrow.down.circle") { showModels = true }
        } label: {
            HStack {
                Image(systemName: "cpu")
                VStack(alignment: .leading, spacing: 0) {
                    Text(model?.name ?? "Model").font(Theme.Typography.body.weight(.medium))
                    if let m = model {
                        Text("\(m.side)×\(m.side) · \(m.neuralEngine ? "Neural Engine" : "GPU")\(diffusion.loadedId == m.id ? " · loaded" : "")")
                            .font(Theme.Typography.meta).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(Theme.Typography.meta).foregroundStyle(.secondary)
            }
            .foregroundStyle(Theme.Palette.text)
            .card(radius: Theme.Radius.control)
        }
    }

    private var promptBox: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            TextField("Describe the picture…", text: $prompt, axis: .vertical)
                .lineLimit(2...6)
                .focused($promptFocused)
                .fieldStyle()
            DisclosureGroup("Leave out (negative prompt)") {
                TextField("blurry, extra fingers, text, watermark", text: $negative, axis: .vertical)
                    .lineLimit(1...4)
                    .fieldStyle()
            }
            .font(Theme.Typography.secondary)
        }
    }

    private var styleChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.s) {
                ForEach(StylePreset.all) { s in
                    Button { style = style == s ? nil : s } label: {
                        Text(s.name).font(Theme.Typography.chip)
                            .padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.s)
                            .background(style == s ? Theme.Palette.selected : Theme.Palette.surface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var settings: some View {
        let m = model
        let stepsValue = Binding(get: { steps > 0 ? steps : (m?.steps ?? 20) }, set: { steps = $0 })
        let guidanceValue = Binding(get: { guidance >= 0 ? guidance : Double(m?.guidance ?? 7) }, set: { guidance = $0 })
        return VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack {
                Text("Steps").frame(width: 80, alignment: .leading)
                Slider(value: Binding(get: { Double(stepsValue.wrappedValue) }, set: { stepsValue.wrappedValue = Int($0.rounded()) }),
                       in: 1...50, step: 1)
                Text("\(stepsValue.wrappedValue)").monospacedDigit().frame(width: 32, alignment: .trailing)
            }
            HStack {
                Text("Guidance").frame(width: 80, alignment: .leading)
                Slider(value: guidanceValue, in: 0...15, step: 0.5)
                Text(String(format: "%.1f", guidanceValue.wrappedValue)).monospacedDigit().frame(width: 32, alignment: .trailing)
            }
            HStack {
                Text("Pictures").frame(width: 80, alignment: .leading)
                Stepper("\(count)", value: $count, in: 1...4)
            }
            Picker("Sampler", selection: $scheduler) {
                ForEach(DiffusionRequest.Scheduler.allCases) { Text($0.rawValue).tag($0.rawValue) }
            }
            HStack {
                Toggle("Fixed seed", isOn: $fixedSeed)
                if fixedSeed {
                    TextField("Seed", text: $seedText).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        .frame(width: 120)
                }
            }
            Toggle("Show the picture forming", isOn: $previews)
            if steps > 0 || guidance >= 0 {
                Button("Use the model's defaults") { steps = 0; guidance = -1 }.font(Theme.Typography.secondary)
            }
        }
        .font(Theme.Typography.secondary)
        .card(Theme.Palette.surfaceSubtle)
    }

    private var startPicture: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack {
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label(startImage == nil ? "Start from a photo" : "Change photo", systemImage: "photo")
                }
                Spacer()
                if startImage != nil { Button("Remove", role: .destructive) { startImage = nil; photoItem = nil } }
            }
            if let img = startImage {
                HStack(alignment: .top, spacing: Theme.Space.m) {
                    Image(uiImage: img).resizable().scaledToFill().frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small))
                    VStack(alignment: .leading) {
                        Text("How much to change it: \(Int(strength * 100))%")
                        Slider(value: $strength, in: 0.1...1)
                    }
                }
            }
        }
        .font(Theme.Typography.secondary)
        .card(Theme.Palette.surfaceSubtle)
    }

    private var generateButton: some View {
        Group {
            if diffusion.isBusy {
                Button(role: .destructive) { diffusion.cancel() } label: {
                    Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            } else {
                Button { generate() } label: {
                    Label(count > 1 ? "Make \(count) pictures" : "Make picture", systemImage: "sparkles").frame(maxWidth: .infinity)
                }
                .buttonStyle(.prominent)
                .disabled(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model == nil)
            }
        }
        .controlSize(.large)
    }

    private var history: some View {
        let items = recent()
        return Group {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Text("Recent").font(Theme.Typography.title)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: Theme.Space.s)], spacing: Theme.Space.s) {
                        ForEach(items, id: \.attachment.id) { item in
                            if let img = UIImage(contentsOfFile: AttachmentStore.url(item.attachment).path) {
                                Color.clear.aspectRatio(1, contentMode: .fit)
                                    .overlay { Image(uiImage: img).resizable().scaledToFill() }
                                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small))
                                    .contentShape(Rectangle())
                                    .onTapGesture { fullImage = IdentifiedImage(image: img) }
                                    .contextMenu {
                                        Button("Use these settings", systemImage: "arrow.uturn.backward") { reuse(item) }
                                        Button("Start from this picture", systemImage: "photo") { startImage = img }
                                        ShareLink(item: Image(uiImage: img), preview: SharePreview("Picture", image: Image(uiImage: img)))
                                        Button("Save to Photos", systemImage: "square.and.arrow.down") { UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil) }
                                    }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Actions

    private func reload() {
        installed = DiffusionCatalog.installed()
        if !installed.contains(where: { $0.id == modelId }), let first = installed.first { modelId = first.id }
    }

    private func select(_ m: DiffusionModel) {
        modelId = m.id
        steps = 0; guidance = -1   // the new model's own defaults
        if !m.canEdit { startImage = nil }
    }

    private func generate() {
        guard let m = model else { return }
        promptFocused = false
        error = nil
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = style.map { text + ", " + $0.suffix } ?? text
        let neg = [negative, style?.negative ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        var req = DiffusionRequest(prompt: full, negative: neg,
                                   steps: steps > 0 ? steps : m.steps,
                                   guidance: guidance >= 0 ? Float(guidance) : m.guidance)
        req.count = count
        req.scheduler = DiffusionRequest.Scheduler(rawValue: scheduler) ?? .dpm
        req.previews = previews
        if fixedSeed, let s = UInt32(seedText) { req.seed = s }
        if m.canEdit, let img = startImage { req.start = img; req.strength = Float(strength) }
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task {
            defer { UIApplication.shared.isIdleTimerDisabled = false }
            do {
                let results = try await diffusion.generate(m, req)
                last = results
                if fixedSeed == false, let s = results.first?.seed { seedText = String(s) }
                keep(results, prompt: text, request: req, model: m)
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

    struct Recent { var attachment: Attachment; var prompt: String; var label: String }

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
        prompt = lines.first ?? item.prompt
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
