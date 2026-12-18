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

    var body: some View {
        VStack(spacing: 0) {
            messagesList
            if isActive {
                // what the model is doing: loading, reading (with progress), thinking, writing
                ModelActivityBar(activity: activity, fallback: activity.phase == nil ? runner.status : nil)
                    .animation(.snappy, value: activity.phase)
            }
            Composer(text: $input, attachments: $pending, mode: $mode,
                     placeholder: (conversation?.messages.isEmpty ?? true) || mode != .chat ? nil : "Ask a follow-up…",
                     modelLabel: modelLabel, onModel: { showModelPicker = true },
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
            Text(conversation?.title ?? "Chat").font(Theme.Typography.meta.weight(.semibold))
                .foregroundStyle(Theme.Palette.text).lineLimit(1)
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
    private let suggestions = [
        "Explain how mixture-of-experts models work, simply",
        "Write a single-file HTML game I can play with taps",
        "Plan a 3-day trip with a budget table",
        "Draw an SVG of a cat in a spaceship",
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            Wordmark().frame(maxWidth: .infinity).padding(.top, 70)
            Button(action: onPick) {
                HStack(spacing: Theme.Space.xs) {
                    Text(modelLabel)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                }
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Palette.textSecondary)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(suggestions, id: \.self) { s in
                    Button { onSuggestion(s) } label: {
                        HStack(spacing: Theme.Space.m) {
                            Image(systemName: "arrow.up.right").font(Theme.Typography.meta)
                                .foregroundStyle(Theme.Palette.textTertiary)
                            Text(s).font(Theme.Typography.secondary).foregroundStyle(Theme.Palette.text)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, Theme.Space.m)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Hairline()
                }
            }
            .padding(.top, Theme.Space.xxl)
        }
        .frame(maxWidth: .infinity)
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
        case .search, .chat: return Theme.Palette.accent
        case .research: return Theme.Palette.researchMode
        case .image: return Theme.Palette.imageMode
        }
    }
}

/// The ask box: the question on top, a row of choices under it (mode, attachments,
/// model) and the send / voice button. Its look is `askBox()` in Components.
struct Composer: View {
    @Binding var text: String
    @Binding var attachments: [Attachment]
    @Binding var mode: AskMode
    var modes: [AskMode] = [.chat, .research, .image]
    var placeholder: String? = nil
    /// the model's name on its chip; tapping it calls onModel
    var modelLabel: String? = nil
    var onModel: (() -> Void)? = nil
    var allowsAttachments = true
    /// where Search looks (web, news, offline library…); shown in the mode menu when given
    var focus: Binding<AnswerFocus>? = nil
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

    private var prompt: String {
        if dictation.isRecording { return "Listening…" }
        if let placeholder { return placeholder }
        switch mode {
        case .search: return "Ask anything…"
        case .chat: return "Ask anything…"
        case .research: return "What should I research?"
        case .image: return "Describe a picture"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if !attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(attachments) { a in
                            AttachmentChip(attachment: a)
                                .overlay(alignment: .topTrailing) {
                                    Button { attachments.removeAll { $0.id == a.id } } label: {
                                        Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                            .foregroundStyle(.white, .black.opacity(0.6))
                                    }
                                    .offset(x: 4, y: -4)
                                }
                        }
                    }
                    .padding(.top, Theme.Space.xs)
                }
            }
            TextField(prompt, text: $text, axis: .vertical)
                .lineLimit(1...8)
                .font(Theme.Typography.body)
                .foregroundStyle(Theme.Palette.text)
                .focused(focused)
                .padding(.horizontal, Theme.Space.xs)
            HStack(spacing: Theme.Space.s) {
                if modes.count > 1 || focus != nil { modeMenu }
                if allowsAttachments { attachMenu }
                if let modelLabel, let onModel {
                    Button(action: onModel) {
                        HStack(spacing: Theme.Space.xxs) {
                            Text(modelLabel).lineLimit(1)
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                        }
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .padding(.horizontal, Theme.Space.s).frame(height: Theme.Size.iconButton)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Model: \(modelLabel)")
                }
                Spacer(minLength: 0)
                trailingButtons
            }
        }
        .askBox()
        .padding(.horizontal, Theme.Space.m)
        .padding(.bottom, Theme.Space.s)
        .askBarBackdrop()
        .onAppear { if !modes.contains(mode) { mode = modes.first ?? .chat } }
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

    /// Search / Chat / Research / Image, plus the privacy shield.
    private var modeMenu: some View {
        Menu {
            if modes.count > 1 {
                Picker("Mode", selection: $mode) {
                    ForEach(modes) { m in
                        Label { Text(m.name); Text(m.detail) } icon: { Image(systemName: m.symbol) }.tag(m)
                    }
                }
            }
            if let focus, mode == .search {
                Divider()
                Picker("Look in", selection: focus) {
                    ForEach(AnswerFocus.allCases) { f in Label(f.rawValue, systemImage: f.symbol).tag(f) }
                }
            }
            Divider()
            Toggle(isOn: $shieldOn) { Label("Privacy shield (cloud models)", systemImage: "checkmark.shield") }
        } label: {
            HStack(spacing: Theme.Space.xs) {
                if let f = focus?.wrappedValue, mode == .search, f != .web {
                    Image(systemName: f.symbol)
                    Text(f.rawValue)
                } else {
                    Image(systemName: mode.symbol)
                    Text(mode.name)
                }
            }
            .font(Theme.Typography.meta.weight(.medium))
            .foregroundStyle(mode.color)
            .padding(.horizontal, Theme.Space.m).frame(height: Theme.Size.iconButton)
            .background(mode.color.opacity(0.12), in: Capsule())
        }
        .accessibilityLabel("Mode: \(mode.name)")
    }

    private var attachMenu: some View {
        Menu {
            Button("Photos", systemImage: "photo.on.rectangle") { showPhotos = true }
            Button("Camera", systemImage: "camera") { showCamera = true }
            Button("Files", systemImage: "folder") { showFiles = true }
            Button("Record audio", systemImage: "waveform.badge.mic") { showRecorder = true }
        } label: {
            Image(systemName: "paperclip")
                .font(Theme.Typography.secondary.weight(.medium))
                .foregroundStyle(Theme.Palette.textSecondary)
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Attach")
    }

    @ViewBuilder
    private var trailingButtons: some View {
        if isRunning {
            Button(action: onStop) { RoundIcon(symbol: "stop.fill", fill: Theme.Palette.text, foreground: Theme.Palette.background) }
                .accessibilityLabel("Stop")
        } else if isEmpty {
            Button {
                dictation.toggle { text = $0 }
            } label: {
                Image(systemName: dictation.isRecording ? "waveform" : "mic")
                    .font(Theme.Typography.secondary.weight(.medium))
                    .foregroundStyle(dictation.isRecording ? Theme.Palette.danger : Theme.Palette.textSecondary)
                    .symbolEffect(.variableColor, isActive: dictation.isRecording)
                    .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Dictate")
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
