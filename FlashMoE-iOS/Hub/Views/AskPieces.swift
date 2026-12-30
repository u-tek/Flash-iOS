/*
 * AskPieces.swift — what's round the ask box (AskBar.swift): the row of modes over it on the first
 * page, the menu of its +, and the card that asks before something is done.
 */

import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import HubKit

// MARK: - the modes

/// What to do with the question. A second tap on Search picks where it looks.
struct ModeRow: View {
    let ask: AskModel

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ask.modes) { m in
                let isOn = ask.mode == m
                Group {
                    if isOn, m == .search {
                        Menu { LookIn() } label: { word(m) }.menuStyle(.button).menuOrder(.fixed)
                    } else {
                        Button { Feel.tick(); ask.mode = m } label: { word(m) }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.Palette.surfaceStrong, in: Pill())
        .animation(Theme.Motion.quick, value: ask.mode)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What to do")
    }

    private func word(_ m: AskMode) -> some View {
        let isOn = ask.mode == m
        return HStack(spacing: Theme.Space.xs) {
            Text(m.name).lineLimit(1).minimumScaleFactor(0.75)
            if isOn, m == .search { Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).accessibilityHidden(true) }
        }
        .font(Theme.Typography.line.weight(isOn ? .semibold : .medium))
        .foregroundStyle(isOn ? Theme.Palette.onProminent : Theme.Palette.text)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: Theme.Size.iconButton)
        .background { if isOn { Pill().fill(Theme.Palette.prominent) } }
        .contentShape(Pill())
    }
}

/// Where Search looks, in a menu.
private struct LookIn: View {
    @State private var stage = AskStage.shared

    var body: some View {
        Picker("Look in", selection: $stage.focus) {
            ForEach(AnswerFocus.allCases) { f in Label(f == .offline ? "Offline books" : f.rawValue, systemImage: f.symbol).tag(f) }
        }
    }
}

// MARK: - what can be added

/// The + in the box: photos and files, what the page itself can do, and, where the modes don't
/// stand in a row over the box, the other things to do with the question.
struct AskPlus: View {
    let ask: AskModel
    @State private var stage = AskStage.shared
    @State private var photos: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var showRecorder = false
    @Environment(\.hasHinge) private var hasHinge

    private var modes: [AskMode] { ask.first == nil ? ask.modes.filter { $0 != ask.baseMode } : [] }
    private var made: [AppProfile.Button] { Skin.shared.profile?.buttons.filter { $0.on == .ask } ?? [] }

    var body: some View {
        let _ = ask.version   // redraw when a page fills in its actions
        if ask.allowsAttachments || !ask.actions().isEmpty || !made.isEmpty || !modes.isEmpty { menu }
        else { Color.clear.frame(width: Theme.Space.m, height: Theme.Size.iconButton) }
    }

    private var menu: some View {
        Menu {
            if ask.allowsAttachments { Section { ways } }
            Section { own }
            Section { others }
        } label: {
            Image(systemName: "plus").font(.system(size: 20)).foregroundStyle(Theme.Palette.text)
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                .contentShape(Circle())
        }
        .menuStyle(.button).menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("Add")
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
    }

    private func add(_ a: Attachment?) { if let a { ask.attachments.append(a) } }

    @ViewBuilder private var ways: some View {
        Button("Photos", systemImage: "photo") { showPhotos = true }
        Button("Camera", systemImage: "camera") { stage.camera = true }
        if !ask.photosOnly {
            Button("Files", systemImage: "folder") { showFiles = true }
            Button("Scan a page", systemImage: "doc.viewfinder") { scan() }
            Button("Record audio", systemImage: "mic") { showRecorder = true }
        }
    }

    @ViewBuilder private var own: some View {
        ForEach(ask.actions()) { a in
            switch a.kind {
            case .button(let run): Button(a.title, systemImage: a.symbol) { run() }.disabled(a.disabled)
            case .share(let text): ShareLink(item: text) { Label(a.title, systemImage: a.symbol) }
            case .toggle(let on): Toggle(isOn: on) { Label(a.title, systemImage: a.symbol) }
            }
        }
        if hasHinge, ask.allowsAttachments, !ask.photosOnly { Button("Show on the back", systemImage: "person.wave.2") { stage.back = true } }
        ForEach(made) { b in
            Button(b.title, systemImage: b.symbol ?? "sparkle") {
                let text = ask.text
                if case .ask = b.does { ask.text = "" }
                ProfileDeeds.run(b.does, title: b.title, text: text, chat: ask.chat)
            }
        }
    }

    @ViewBuilder private var others: some View {
        ForEach(modes) { m in
            Toggle(isOn: Binding(get: { ask.mode == m }, set: { ask.mode = $0 ? m : ask.baseMode })) { Label(m.action, systemImage: m.symbol) }
        }
        if !modes.isEmpty, ask.baseMode == .search { LookIn().pickerStyle(.menu) }
    }

    /// Paper through the document camera: the PDF is attached, with its text.
    private func scan() {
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
