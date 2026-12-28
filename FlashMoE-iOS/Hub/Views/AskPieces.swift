/*
 * AskPieces.swift — what the ask box (AskBar.swift) opens into: the modes in a row inside it,
 * the tray of photos and files over the words, and the card that asks before something is done.
 */

import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import HubKit

// MARK: - the modes

/// The modes as symbols, the chosen one open to its word. Slide along them or tap one; tapping
/// Search again picks where it looks.
struct ModeLens: View {
    @Bindable var ask: AskModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(38, 102)
            row(33, 88)
        }
        .slidesItself()
    }

    private func row(_ side: CGFloat, _ open: CGFloat) -> some View {
        let modes = ask.modes, at = modes.firstIndex(of: ask.mode) ?? 0
        let whole = open + side * CGFloat(modes.count - 1)
        return HStack(spacing: 0) {
            ForEach(Array(modes.enumerated()), id: \.element) { i, m in
                ModePart(mode: m, isOn: i == at) { pick(i) }
                    .frame(width: i == at ? open : side, height: 38)
            }
        }
        .background(alignment: .leading) {
            Pill().fill(Theme.Palette.prominent).frame(width: open, height: 38).offset(x: side * CGFloat(at))
        }
        .background(Theme.Palette.surfaceStrong, in: Pill())
        .clipShape(Pill())
        .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { g in
            pick(min(modes.count - 1, max(0, Int(g.location.x / whole * CGFloat(modes.count)))))
        })
        .animation(Theme.Motion.quick, value: ask.mode)
    }

    private func pick(_ i: Int) {
        guard ask.modes.indices.contains(i), ask.modes[i] != ask.mode else { return }
        Feel.tick()
        ask.mode = ask.modes[i]
    }
}

private struct ModePart: View {
    let mode: AskMode
    let isOn: Bool
    let pick: () -> Void
    @State private var stage = AskStage.shared

    var body: some View {
        if isOn, mode == .search {
            @Bindable var look = stage
            Menu {
                Picker("Look in", selection: $look.focus) {
                    ForEach(AnswerFocus.allCases) { f in Label(f.rawValue, systemImage: f.symbol).tag(f) }
                }
            } label: { label }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel("Search, looks in \(stage.focus.rawValue)")
            .accessibilityAddTraits(.isSelected)
        } else {
            Button(action: pick) { label }
                .buttonStyle(.plain)
                .accessibilityLabel(mode.name)
                .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }

    /// Search shows where it looks, once that isn't all of the web.
    private var label: some View {
        let narrowed = mode == .search && isOn && stage.focus != .web
        return HStack(spacing: Theme.Space.s) {
            Image(systemName: narrowed ? stage.focus.symbol : mode.symbol).font(.system(size: 15, weight: .medium))
            if isOn {
                Text(narrowed ? stage.focus.rawValue : mode.name).font(Theme.Typography.line.weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .transition(.opacity)
            }
        }
        .foregroundStyle(isOn ? Theme.Palette.onProminent : Theme.Palette.textSecondary)
        .padding(.horizontal, isOn ? Theme.Space.s : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }
}

// MARK: - the tray

/// The newest photos, the ways to add something, and what the page itself can do.
struct AskTray: View {
    @Bindable var ask: AskModel
    @State private var stage = AskStage.shared
    @State private var photos: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var showCamera = false
    @State private var showRecorder = false
    @Environment(\.hasHinge) private var hasHinge
    /// the newest in the library, when all of it may be read
    @State private var recent: [String]?

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }.scrollBounceBehavior(.basedOnSize)
        }
        .photosPicker(isPresented: $showPhotos, selection: $photos, maxSelectionCount: 6, matching: .images)
        .onChange(of: photos) {
            let items = photos
            guard !items.isEmpty else { return }
            photos = []
            Task {
                for i in items {
                    if let d = try? await i.loadTransferable(type: Data.self) { add(ImageImport.attachment(from: d)) }
                }
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for u in urls {
                guard let a = AttachmentStore.importFile(at: u) else { continue }
                if a.kind == .image, let d = AttachmentStore.data(a), let small = ImageImport.attachment(from: d) { add(small) } else { add(a) }
            }
        }
        .fullScreenCover(isPresented: $showRecorder) {
            RecorderPage { file, _, date in
                defer { try? FileManager.default.removeItem(at: file) }
                guard let d = try? Data(contentsOf: file) else { return }
                add(AttachmentStore.save(d, mimeType: "audio/mp4", displayName: "Recording \(date.formatted(date: .omitted, time: .shortened)).m4a"))
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { img in add(img?.jpegData(compressionQuality: 0.9).flatMap(ImageImport.attachment(from:))) }
                .ignoresSafeArea()
        }
        .task { recent = await Self.newest() }
        .accessibilityElement(children: .contain)
    }

    private func add(_ a: Attachment?) {
        guard let a else { return }
        ask.attachments.append(a)
        stage.menuOpen = false
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            strip
            HStack(spacing: Theme.Space.xxs) {
                tile("photo", "Photos") { showPhotos = true }
                tile("camera", "Camera") { showCamera = true }
                if !ask.photosOnly {
                    tile("folder", "Files") { showFiles = true }
                    tile("doc.viewfinder", "Scan") { scan() }
                    tile("mic", "Audio") { showRecorder = true }
                }
            }
            let back: [ComposerAction] = hasHinge && !ask.photosOnly ? [ComposerAction(title: "Back screen", symbol: "person.wave.2", kind: .button({ stage.back = true }))] : []
            let made: [ComposerAction] = (Skin.shared.profile?.buttons.filter { $0.on == .ask } ?? []).map { b in
                ComposerAction(title: b.title, symbol: b.symbol ?? "sparkle", kind: .button({
                    let text = ask.text
                    if case .ask = b.does { ask.text = "" }
                    ProfileDeeds.run(b.does, title: b.title, text: text, chat: ask.chat)
                }))
            }
            let own = ask.actions() + back + made
            if !own.isEmpty {
                Hairline().padding(.horizontal, Theme.Space.m)
                VStack(spacing: 0) { ForEach(own) { action($0) } }
            }
        }
        .padding(.top, Theme.Space.s + 1).padding(.horizontal, Theme.Space.xs).padding(.bottom, Theme.Space.xs)
    }

    // MARK: the newest photos

    @ViewBuilder private var strip: some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        if let recent {
            if !recent.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: Theme.Space.s + 2) {
                        ForEach(recent, id: \.self) { id in
                            Button { take(id) } label: { RecentPhoto(id: id).frame(width: 70, height: 70).clipShape(shape) }
                                .buttonStyle(.press)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .contentMargins(.horizontal, Theme.Space.s, for: .scrollContent)
            }
        } else if PHPhotoLibrary.authorizationStatus(for: .readWrite) != .authorized {
            // iOS shows them itself, without the app seeing any but the one that's picked
            PhotosPicker(selection: $photos, maxSelectionCount: 6, selectionBehavior: .continuous, matching: .images) { EmptyView() }
                .photosPickerStyle(.compact)
                .photosPickerDisabledCapabilities(.selectionActions)
                .photosPickerAccessoryVisibility(.hidden, edges: .all)
                .frame(height: 76)
                .clipShape(shape)
                .padding(.horizontal, Theme.Space.s)
        } else {
            Color.clear.frame(height: 70)
        }
    }

    /// nil: they can't be read here.
    private nonisolated static func newest() async -> [String]? {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return nil }
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        o.fetchLimit = 12
        var ids: [String] = []
        PHAsset.fetchAssets(with: .image, options: o).enumerateObjects { a, _, _ in ids.append(a.localIdentifier) }
        return ids
    }

    private func take(_ id: String) {
        Task {
            guard let full = await PhotoIndexer.thumbnail(id, side: 2048)?.jpegData(compressionQuality: 0.9) else { return }
            add(ImageImport.attachment(from: full))
        }
    }

    // MARK: the rest

    private func tile(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: Theme.Space.s) {
                Image(systemName: symbol).font(.system(size: 19)).frame(height: 22)
                Text(title).font(Theme.Typography.meta.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Theme.Palette.text)
            .frame(maxWidth: .infinity, minHeight: 58)
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(.press)
    }

    /// Paper through the document camera: the PDF is attached, with its text.
    private func scan() {
        stage.menuOpen = false
        let ask = self.ask, stage = self.stage
        Task {
            do {
                let doc = try await DocumentScan.scan(title: nil) { stage.say($0 == 1 ? "Reading the page" : "Reading \($0) pages") }
                if let doc, let a = Attachment.scan(doc) { ask.attachments.append(a) }
            } catch {
                stage.say(error.localizedDescription)
            }
        }
    }

    @ViewBuilder private func action(_ a: ComposerAction) -> some View {
        switch a.kind {
        case .button(let run):
            PaneRow(title: a.title, symbol: a.symbol) { stage.menuOpen = false; run() }
                .disabled(a.disabled).opacity(a.disabled ? 0.4 : 1)
        case .share(let text):
            ShareLink(item: text) { PaneRow.label(title: a.title, symbol: a.symbol) }
                .buttonStyle(.press)
        case .toggle(let on):
            PaneSwitch(title: a.title, symbol: a.symbol, isOn: on)
        }
    }
}

private struct RecentPhoto: View {
    let id: String
    @State private var image: UIImage?

    var body: some View {
        Theme.Palette.surfaceStrong
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill().transition(.opacity) } }
            .animation(Theme.Motion.plain, value: image == nil)
            .task(id: id) { image = await PhotoIndexer.thumbnail(id, side: 210) }
            .accessibilityLabel("Photo")
    }
}

// MARK: - asking first

/// What a tool is about to do, in plain words, and yes or no. Over the ask box, and in voice mode.
struct ApprovalCard: View {
    let call: ToolCall
    let runner: ChatRunner

    var body: some View {
        let ask = runner.tools.question(for: call)
        // the code says nothing about what's installed
        let what = call.name == "run_python" ? nil : Inbox.details(call.argumentsJSON)
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(ask ?? "Allow this?").font(Theme.Typography.rowTitle.weight(.semibold)).foregroundStyle(Theme.Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            if ask == nil { Text(call.name.replacingOccurrences(of: "_", with: " ")).font(Theme.Typography.line).foregroundStyle(Theme.Palette.text) }
            if let what {
                if what.count < 240, what.filter(\.isNewline).count < 5 { details(what).fixedSize(horizontal: false, vertical: true) }
                else { ScrollView { details(what) }.frame(height: 180) }
            }
            HStack(spacing: Theme.Space.s + 2) {
                Button(ask?.split(separator: " ").first.map(String.init) ?? "Allow") { answer(true) }.buttonStyle(.wideMain)
                Button("Not now") { answer(false) }.buttonStyle(.pillQuiet)
            }
            .padding(.top, Theme.Space.s)
        }
        .padding(Theme.Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPane(Theme.Radius.askBox)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onAppear { Feel.notch() }
    }

    private func details(_ t: String) -> some View {
        Text(t).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }

    private func answer(_ yes: Bool) {
        guard runner.approvalRequest?.id == call.id else { return }
        if yes { Feel.send() }
        runner.answerApproval(yes)
    }
}
