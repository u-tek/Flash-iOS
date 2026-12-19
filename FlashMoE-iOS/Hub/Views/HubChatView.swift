/*
 * HubChatView.swift — a conversation: messages, composer, model picker.
 */

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import HubKit

struct HubChatView: View {
    let conversationId: UUID
    @Environment(ConversationStore.self) private var store
    @Environment(ProviderStore.self) private var providers
    @Environment(ChatRunner.self) private var runner
    @Environment(FlashMoEEngine.self) private var engine
    @Environment(AppRouter.self) private var router

    @State private var input = ""
    @State private var pending: [Attachment] = []
    @State private var showModelPicker = false
    @State private var showRegenPicker = false
    @State private var regenModel: ModelRef?
    @State private var preview: ArtifactContent?
    @State private var showSystemPrompt = false
    @State private var editing: Message?
    @State private var mode: AskMode = .chat
    @State private var showCompare = false
    @State private var voiceMode = false
    @FocusState private var focused: Bool
    @State private var activity = ModelActivity.shared

    private var conversation: Conversation? { store.conversation(conversationId) }
    private var isActive: Bool { runner.activeConversation == conversationId }

    private var modelLabel: String { providers.label(conversation?.model ?? providers.resolvedDefault()) }

    /// The ask box's glow: what the model is doing while it works, red after an error,
    /// otherwise the mode's colour.
    private var composerGlow: Theme.Glow {
        if isActive {
            switch activity.phase {
            case .loading: return Theme.Glows.loading
            case .reading: return Theme.Glows.reading
            case .thinking: return Theme.Glows.thinking
            case .writing: return Theme.Glows.writing
            case nil:
                // cloud models report no phase: thinking until words arrive
                let last = conversation?.messages.last
                return last?.role == .assistant && !(last?.text.isEmpty ?? true) ? Theme.Glows.writing : Theme.Glows.thinking
            }
        }
        if let last = conversation?.messages.last, last.role == .assistant, last.error != nil { return Theme.Glows.error }
        return mode.glow
    }

    /// The dot on the model chip: the state while it works, green when ready.
    private var stateColor: Color {
        if isActive { return composerGlow.a }
        if let last = conversation?.messages.last, last.role == .assistant, last.error != nil { return Theme.Glows.error.a }
        return Theme.Glows.ready.a
    }

    var body: some View {
        VStack(spacing: 0) {
            messagesList
            if isActive {
                // what the model is doing: loading, reading (with progress), thinking, writing
                ModelActivityBar(activity: activity, fallback: activity.phase == nil ? runner.status : nil,
                                 glow: composerGlow)
                    .readableWidth()
                    .animation(.snappy, value: activity.phase)
            }
            Composer(text: $input, attachments: $pending, mode: $mode, layout: .chat,
                     placeholder: (conversation?.messages.isEmpty ?? true) || mode != .chat ? nil : "Ask a follow-up…",
                     glow: composerGlow,
                     isRunning: isActive, focused: $focused,
                     canSend: !runner.isRunning || isActive,
                     onSend: send, onStop: { runner.stop() },
                     onVoice: runner.isRunning ? nil : { focused = false; voiceMode = true })
                .readableWidth()
        }
        .screenBackground()
        .navigationTitle(conversation?.title ?? "Chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .sheet(isPresented: $showModelPicker) {
            ModelPickerView(selection: Binding(
                get: { conversation?.model ?? providers.resolvedDefault() },
                set: { ref in store.update(conversationId, touch: false) { $0.model = ref } }))
        }
        .sheet(isPresented: $showRegenPicker) { ModelPickerView(selection: $regenModel) }
        .onChange(of: regenModel) { _, ref in
            guard let ref else { return }
            regenModel = nil
            runner.regenerate(conversationId, with: ref)
        }
        .sheet(item: $preview) { ArtifactPreviewView(artifact: $0) }
        .sheet(isPresented: $showCompare) { CompareView(conversationId: conversationId, initialPrompt: input) }
        .sheet(isPresented: $showSystemPrompt) { SystemPromptSheet(conversationId: conversationId) }
        .fullScreenCover(isPresented: $voiceMode) { VoiceModeView(conversationId: conversationId) }
        .alert("Allow this action?", isPresented: Binding(get: { runner.approvalRequest != nil && isActive },
                                                          set: { if !$0 { runner.answerApproval(false) } })) {
            Button("Allow") { runner.answerApproval(true) }
            Button("Deny", role: .cancel) { runner.answerApproval(false) }
        } message: {
            if let c = runner.approvalRequest { Text("\(c.name)\n\(c.argumentsJSON)") }
        }
        .task { await providers.refreshLocalModels() }
        .task(id: conversationId) { pending += router.takeAttachments(for: conversationId) }
        .onChange(of: input) { router.lastInteraction = Date() }
    }

    // MARK: messages

    private var messagesList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Space.message) {
                    if let conv = conversation, conv.messages.isEmpty {
                        EmptyChatView(modelLabel: providers.label(conv.model ?? providers.resolvedDefault()),
                                      onPick: { showModelPicker = true },
                                      onSuggestion: { input = $0; focused = true })
                    }
                    let msgs = conversation?.messages ?? []
                    ForEach(Array(msgs.enumerated()), id: \.element.id) { i, m in
                        if m.role == .user, msgs[..<i].contains(where: { $0.role == .user }) {
                            Hairline().padding(.vertical, Theme.Space.s)   // a new question starts a new section
                        }
                        MessageView(message: m,
                                    toolResults: results(after: i, in: msgs),
                                    sources: m.role == .assistant && !m.text.isEmpty ? ChatSources.sources(before: i, in: msgs) : [],
                                    isStreaming: isActive && i == msgs.count - 1,
                                    onPreview: { lang, code in
                                        preview = ArtifactContent(title: title(for: lang, code: code), language: lang, code: code)
                                    },
                                    onRegenerate: (i == msgs.count - 1 && !runner.isRunning) ? { runner.regenerate(conversationId) } : nil,
                                    onRegenerateWith: (i == msgs.count - 1 && !runner.isRunning && m.role == .assistant) ? { showRegenPicker = true } : nil,
                                    onEdit: runner.isRunning ? nil : { editing = m; input = m.text; focused = true },
                                    onBranch: (runner.isRunning || m.role != .assistant) ? nil : { branch(at: i) })
                        .id(m.id)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, Theme.Space.page)
                .padding(.vertical, Theme.Space.l)
                .readableWidth()
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: conversation?.messages.last?.text.count) {
                if isActive { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: conversation?.messages.count) {
                withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    private func branch(at i: Int) {
        if let id = store.branch(conversationId, at: i) { router.pending = .chat(id) }
    }

    private func results(after i: Int, in msgs: [Message]) -> [String: ToolResult] {
        guard msgs[i].role == .assistant, i + 1 < msgs.count, msgs[i + 1].role == .tool else { return [:] }
        return Dictionary(msgs[i + 1].toolResults.map { ($0.callId, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func title(for lang: String, code: String) -> String {
        if let r = code.range(of: "<title>(.*?)</title>", options: [.regularExpression, .caseInsensitive]) {
            return String(code[r]).replacingOccurrences(of: "</?title>", with: "", options: [.regularExpression, .caseInsensitive])
        }
        switch lang.lowercased() {
        case "svg", "xml-svg": return "Drawing"
        case "mermaid": return "Diagram"
        default: return "Page"
        }
    }

    private func send() {
        let text = input
        let atts = pending
        if let e = editing {
            editing = nil
            input = ""; pending = []
            runner.edit(e.id, newText: text, in: conversationId)
            return
        }
        input = ""
        pending = []
        switch mode {
        case .image:
            runner.createImage(text, attachments: atts, in: conversationId)
        case .research:
            runner.send(text, attachments: atts, in: conversationId, research: true)
            mode = .chat
        case .chat, .search:
            runner.send(text, attachments: atts, in: conversationId)
        }
    }

    // MARK: toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            // the model, with a dot in the colour of what it's doing; tap to change it
            Button { showModelPicker = true } label: {
                HStack(spacing: Theme.Space.s) {
                    GlowDot(color: stateColor, size: 7)
                    Text(modelLabel).font(Theme.Typography.meta.weight(.medium)).foregroundStyle(Theme.Palette.text)
                        .lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Theme.Palette.textSecondary)
                }
                .padding(.horizontal, Theme.Space.xs)
            }
            .accessibilityLabel("Model: \(modelLabel)")
            .accessibilityHint("Changes the model for this chat")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Toggle(isOn: Binding(get: { conversation?.toolsEnabled ?? true },
                                     set: { v in store.update(conversationId, touch: false) { $0.toolsEnabled = v } })) {
                    Label("Tools (web, code, images…)", systemImage: "wrench.and.screwdriver")
                }
                Button("Instructions for this chat", systemImage: "text.quote") { showSystemPrompt = true }
                Button("Change model", systemImage: "cpu") { showModelPicker = true }
                Button("Compare models", systemImage: "rectangle.split.2x1") { showCompare = true }
                    .disabled(runner.isRunning)
                if let conv = conversation, !conv.messages.isEmpty {
                    ShareLink(item: ChatExport.markdown(conv)) { Label("Share chat", systemImage: "square.and.arrow.up") }
                    Button("Copy chat", systemImage: "doc.on.doc") { UIPasteboard.general.string = ChatExport.markdown(conv) }
                }
            } label: { Image(systemName: "ellipsis.circle") }
        }
    }
}

enum ChatExport {
    static func markdown(_ c: Conversation) -> String {
        var out = "# \(c.title)\n\n"
        for m in c.messages {
            switch m.role {
            case .user: out += "**You:** \(m.text)\n\n"
            case .assistant:
                if !m.text.isEmpty { out += "**\(m.modelLabel ?? "Assistant"):** \(m.text)\n\n" }
                for call in m.toolCalls { out += "> used \(call.name) \(call.argumentsJSON)\n\n" }
                if let e = m.error { out += "> error: \(e)\n\n" }
            default: break
            }
        }
        return out
    }
}

private struct EmptyChatView: View {
    let modelLabel: String
    let onPick: () -> Void
    let onSuggestion: (String) -> Void
    private let suggestions: [(String, String)] = [
        ("Learn", "Explain how mixture-of-experts models work, simply"),
        ("Build", "Write a single-file HTML game I can play with taps"),
        ("Plan", "Plan a 3-day trip with a budget table"),
        ("Draw", "Draw an SVG of a cat in a spaceship"),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxl) {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                Button(action: onPick) {
                    HStack(spacing: Theme.Space.xs) {
                        Text("New chat · \(modelLabel)").monoLabel()
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Theme.Palette.textSecondary)
                    }
                }
                .buttonStyle(.plain)
                Text("What’s on your mind?").font(Theme.Typography.display).tracking(-1)
                    .foregroundStyle(Theme.Palette.text)
            }
            .padding(.top, 56)
            VStack(spacing: Theme.Space.s) {
                ForEach(suggestions, id: \.1) { item in
                    SuggestionRow(tag: item.0, text: item.1) { onSuggestion(item.1) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SystemPromptSheet: View {
    let conversationId: UUID
    @Environment(ConversationStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("e.g. Answer like a patient tutor.", text: $text, axis: .vertical).lineLimit(4...12)
                } footer: {
                    Text("Used instead of the default instructions from Settings for this chat only.")
                }
            }
            .navigationTitle("Instructions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.update(conversationId, touch: false) { $0.systemPrompt = text.isEmpty ? nil : text }
                        dismiss()
                    }
                }
            }
            .onAppear { text = store.conversation(conversationId)?.systemPrompt ?? "" }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Composer

/// What the ask box does with the question.
enum AskMode: String, CaseIterable, Identifiable {
    /// a cited answer from the web (Home, Answers)
    case search
    /// a normal chat with the model (and its tools)
    case chat
    /// a long, many-source report
    case research
    /// a picture
    case image

    var id: String { rawValue }
    var name: String {
        switch self {
        case .search: return "Search"
        case .chat: return "Chat"
        case .research: return "Research"
        case .image: return "Image"
        }
    }
    /// its name in the composer's + menu
    var menuName: String {
        switch self {
        case .search: return "Search the web"
        case .chat: return "Chat"
        case .research: return "Deep research"
        case .image: return "Create image"
        }
    }
    var symbol: String {
        switch self {
        case .search: return "magnifyingglass"
        case .chat: return "bubble.left"
        case .research: return "doc.text.magnifyingglass"
        case .image: return "paintbrush"
        }
    }
    var detail: String {
        switch self {
        case .search: return "Answers with sources from the web"
        case .chat: return "Talk with the model and its tools"
        case .research: return "A longer report from many sources"
        case .image: return "Make a picture"
        }
    }
    var color: Color {
        switch self {
        case .search: return Theme.Palette.searchMode
        case .chat: return Theme.Palette.accent
        case .research: return Theme.Palette.researchMode
        case .image: return Theme.Palette.imageMode
        }
    }
    /// the ask box's glow while nothing is running
    var glow: Theme.Glow {
        switch self {
        case .search: return Theme.Glows.search
        case .chat: return Theme.Glows.chat
        case .research: return Theme.Glows.research
        case .image: return Theme.Glows.image
        }
    }
}

/// The ask box. Two layouts:
/// - `.home`: the question on top and a row under it (+ menu, where Search looks, the
///   model, voice and send). The mode is picked with the `ModeSwitch` above it.
/// - `.chat`: one line (+ menu, the question, mic / send); the model is in the bar.
///   Deep research and Create image are in the + menu and show as a chip while on.
/// The glow behind it is `glow` (what's happening), or the mode's colour at rest.
/// Its look is `askBox()` and `askBarBackdrop()` in Components.
struct Composer: View {
    enum Layout { case home, chat }

    @Binding var text: String
    @Binding var attachments: [Attachment]
    @Binding var mode: AskMode
    var modes: [AskMode] = [.chat, .research, .image]
    var layout: Layout = .chat
    var placeholder: String? = nil
    /// the model's name on its chip (home layout); tapping it calls onModel
    var modelLabel: String? = nil
    var onModel: (() -> Void)? = nil
    var allowsAttachments = true
    /// where Search looks (web, news, offline library…); a chip while Search is on
    var focus: Binding<AnswerFocus>? = nil
    /// what's happening (Theme.Glows); nil = the mode's colour
    var glow: Theme.Glow? = nil
    @AppStorage(PrivacyShieldSettings.enabledKey) private var shieldOn = false
    let isRunning: Bool
    var focused: FocusState<Bool>.Binding
    let canSend: Bool
    let onSend: () -> Void
    let onStop: () -> Void
    var onVoice: (() -> Void)?
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var showCamera = false
    @State private var showRecorder = false
    @State private var dictation = Dictation()

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty }
    private var baseMode: AskMode { modes.first ?? .chat }
    /// a mode picked from the + menu (chat layout) shows as a chip in the box
    private var modeChip: AskMode? { layout == .chat && mode != baseMode ? mode : nil }

    private var prompt: String {
        if dictation.isRecording { return "Listening…" }
        switch mode {
        case .research: return "What should I research?"
        case .image: return "Describe a picture"
        default: return placeholder ?? (layout == .chat ? "Message…" : "Ask anything…")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if modeChip != nil || !attachments.isEmpty { chipsRow }
            switch layout {
            case .home:
                field.padding(.horizontal, Theme.Space.xs)
                HStack(spacing: Theme.Space.s) {
                    plusMenu
                    if let focus, mode == .search { focusChip(focus) }
                    if let modelLabel, let onModel { modelChip(modelLabel, onModel) }
                    Spacer(minLength: 0)
                    trailingButtons
                }
            case .chat:
                HStack(alignment: .bottom, spacing: Theme.Space.xs) {
                    plusMenu
                    field.padding(.vertical, 8).padding(.leading, Theme.Space.xxs)
                    trailingButtons
                }
            }
        }
        .askBox(compact: layout == .chat)
        .padding(.horizontal, Theme.Space.m)
        .padding(.bottom, Theme.Space.s)
        .askBarBackdrop(glow ?? mode.glow)
        .onAppear { if !modes.contains(mode) { mode = baseMode } }
        .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 6, matching: .images)
        .onChange(of: photoItems) {
            let items = photoItems
            photoItems = []
            Task {
                for item in items {
                    if let d = try? await item.loadTransferable(type: Data.self), let a = ImageImport.attachment(from: d) {
                        attachments.append(a)
                    }
                }
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                for u in urls {
                    if let a = AttachmentStore.importFile(at: u) {
                        if a.kind == .image, let d = AttachmentStore.data(a), let small = ImageImport.attachment(from: d) {
                            attachments.append(small)
                        } else {
                            attachments.append(a)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showRecorder) {
            RecorderSheet { a in
                if let a { attachments.append(a) }
                showRecorder = false
            }
            .presentationDetents([.medium])
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { img in
                if let img, let d = img.jpegData(compressionQuality: 0.9), let a = ImageImport.attachment(from: d) { attachments.append(a) }
            }
            .ignoresSafeArea()
        }
    }

    private var field: some View {
        TextField(prompt, text: $text, axis: .vertical)
            .lineLimit(1...8)
            .font(Theme.Typography.body)
            .foregroundStyle(Theme.Palette.text)
            .focused(focused)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The mode picked from the menu (tap to turn it off) and the attachments.
    private var chipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.s) {
                if let m = modeChip {
                    Button { withAnimation(.snappy) { mode = baseMode } } label: {
                        HStack(spacing: Theme.Space.xs) {
                            Image(systemName: m.symbol).imageScale(.small)
                            Text(m.menuName)
                            Image(systemName: "xmark").font(.caption2.weight(.semibold))
                        }
                        .font(Theme.Typography.chip.weight(.medium))
                        .foregroundStyle(m.color)
                        .padding(.horizontal, Theme.Space.m).frame(height: 30)
                        .background(m.color.opacity(0.14), in: Capsule())
                        .overlay(Capsule().strokeBorder(m.color.opacity(0.35)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(m.menuName) is on")
                    .accessibilityHint("Turns it off")
                }
                ForEach(attachments) { a in
                    AttachmentChip(attachment: a)
                        .overlay(alignment: .topTrailing) {
                            Button { attachments.removeAll { $0.id == a.id } } label: {
                                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.6))
                            }
                            .offset(x: 4, y: -4)
                            .accessibilityLabel("Remove \(a.displayName)")
                        }
                }
            }
            .padding(.top, Theme.Space.xs)
            .padding(.horizontal, layout == .chat ? Theme.Space.s : 0)
        }
    }

    /// + : Deep research, Create image (chat), photos, camera, files, audio, privacy.
    private var plusMenu: some View {
        Menu {
            if layout == .chat {
                let extra = modes.filter { $0 != baseMode }
                if !extra.isEmpty {
                    Section {
                        ForEach(extra) { m in
                            Toggle(isOn: Binding(get: { mode == m }, set: { mode = $0 ? m : baseMode })) {
                                Label { Text(m.menuName); Text(m.detail) } icon: { Image(systemName: m.symbol) }
                            }
                        }
                    }
                }
            }
            if allowsAttachments {
                Section {
                    Button("Photos", systemImage: "photo.on.rectangle") { showPhotos = true }
                    Button("Camera", systemImage: "camera") { showCamera = true }
                    Button("Files", systemImage: "folder") { showFiles = true }
                    Button("Record audio", systemImage: "waveform.badge.mic") { showRecorder = true }
                }
            }
            Section {
                Toggle(isOn: $shieldOn) { Label("Privacy shield (cloud models)", systemImage: "checkmark.shield") }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(Theme.Palette.text)
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                .background(Theme.Palette.surface, in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel(layout == .chat ? "More: research, images, attachments" : "Attach")
    }

    /// Where Search looks: Web, News, Academic, Offline…
    private func focusChip(_ focus: Binding<AnswerFocus>) -> some View {
        Menu {
            Picker("Look in", selection: focus) {
                ForEach(AnswerFocus.allCases) { f in Label(f.rawValue, systemImage: f.symbol).tag(f) }
            }
        } label: {
            Chip(text: focus.wrappedValue.rawValue, symbol: focus.wrappedValue.symbol)
        }
        .accessibilityLabel("Look in: \(focus.wrappedValue.rawValue)")
    }

    private func modelChip(_ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.xs) {
                Text(label).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .font(Theme.Typography.chip)
            .foregroundStyle(Theme.Palette.textSecondary)
            .padding(.horizontal, Theme.Space.m + 1).frame(height: 32)
            .background(Theme.Palette.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.Palette.hairline))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Model: \(label)")
    }

    @ViewBuilder
    private var trailingButtons: some View {
        if isRunning {
            Button(action: onStop) { RoundIcon.prominent("stop.fill") }
                .accessibilityLabel("Stop")
        } else if isEmpty {
            Button {
                dictation.toggle { text = $0 }
            } label: {
                RoundIcon.plain(dictation.isRecording ? "waveform" : "mic",
                                color: dictation.isRecording ? Theme.Palette.danger : Theme.Palette.textSecondary)
                    .symbolEffect(.variableColor, isActive: dictation.isRecording)
                    .contentShape(Circle())
            }
            .accessibilityLabel(dictation.isRecording ? "Stop dictating" : "Dictate")
            if let onVoice, !dictation.isRecording, mode == .chat || mode == .search {
                Button(action: onVoice) { RoundIcon.prominent("waveform") }
                    .accessibilityLabel("Voice mode")
            }
        } else {
            Button {
                dictation.stop()
                onSend()
            } label: { RoundIcon.prominent("arrow.up") }
            .disabled(!canSend)
            .opacity(canSend ? 1 : 0.4)
            .accessibilityLabel("Send")
        }
    }
}

enum ImageImport {
    /// Downscale to at most 2048 px and save as JPEG (vision APIs don't need more).
    static func attachment(from data: Data) -> Attachment? {
        guard let img = UIImage(data: data) else { return nil }
        let maxSide: CGFloat = 2048
        let scale = min(1, maxSide / max(img.size.width, img.size.height))
        let size = CGSize(width: floor(img.size.width * scale), height: floor(img.size.height * scale))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        let out = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        guard let jpeg = out.jpegData(compressionQuality: 0.85) else { return nil }
        return AttachmentStore.save(jpeg, mimeType: "image/jpeg", displayName: "Photo.jpg")
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    let onDone: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onDone: (UIImage?) -> Void
        init(onDone: @escaping (UIImage?) -> Void) { self.onDone = onDone }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onDone(info[.originalImage] as? UIImage)
            picker.dismiss(animated: true)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onDone(nil)
            picker.dismiss(animated: true)
        }
    }
}
