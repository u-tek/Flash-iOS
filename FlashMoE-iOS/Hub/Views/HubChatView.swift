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
    @State private var imageMode = false
    @State private var researchMode = false
    @State private var showCompare = false
    @State private var voiceMode = false
    @FocusState private var focused: Bool
    @State private var activity = ModelActivity.shared

    private var conversation: Conversation? { store.conversation(conversationId) }
    private var isActive: Bool { runner.activeConversation == conversationId }

    var body: some View {
        VStack(spacing: 0) {
            messagesList
            if isActive {
                // what the model is doing: loading, reading (with progress), thinking, writing
                ModelActivityBar(activity: activity, fallback: activity.phase == nil ? runner.status : nil)
                    .animation(.snappy, value: activity.phase)
            }
            Composer(text: $input, attachments: $pending, imageMode: $imageMode, researchMode: $researchMode, isRunning: isActive, focused: $focused,
                     canSend: !runner.isRunning || isActive,
                     onSend: send, onStop: { runner.stop() },
                     onVoice: runner.isRunning ? nil : { focused = false; voiceMode = true })
        }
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
                        MessageView(message: m,
                                    toolResults: results(after: i, in: msgs),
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
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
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
        if imageMode {
            runner.createImage(text, attachments: atts, in: conversationId)
        } else {
            runner.send(text, attachments: atts, in: conversationId, research: researchMode)
            researchMode = false
        }
    }

    // MARK: toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Button { showModelPicker = true } label: {
                VStack(spacing: 0) {
                    Text(conversation?.title ?? "Chat").font(.subheadline.bold()).lineLimit(1)
                    HStack(spacing: 3) {
                        Text(providers.label(conversation?.model ?? providers.resolvedDefault())).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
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
        VStack(spacing: 16) {
            Image(systemName: "sparkles").font(.system(size: 40)).foregroundStyle(.tint).padding(.top, 60)
            Button(action: onPick) {
                HStack(spacing: 4) { Text(modelLabel); Image(systemName: "chevron.down").font(.caption) }
                    .font(.headline)
            }
            VStack(spacing: 8) {
                ForEach(suggestions, id: \.self) { s in
                    Button { onSuggestion(s) } label: {
                        Text(s).font(.callout).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 12)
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

struct Composer: View {
    @Binding var text: String
    @Binding var attachments: [Attachment]
    @Binding var imageMode: Bool
    @Binding var researchMode: Bool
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

    var body: some View {
        VStack(spacing: 6) {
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
                    .padding(.horizontal, 16).padding(.top, 6)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    Button("Photos", systemImage: "photo.on.rectangle") { showPhotos = true }
                    Button("Camera", systemImage: "camera") { showCamera = true }
                    Button("Files", systemImage: "folder") { showFiles = true }
                    Button("Record audio", systemImage: "waveform.badge.mic") { showRecorder = true }
                    Divider()
                    Toggle(isOn: $imageMode) { Label("Create an image", systemImage: "paintbrush") }
                    Toggle(isOn: $researchMode) { Label("Deep research", systemImage: "doc.text.magnifyingglass") }
                    Divider()
                    Toggle(isOn: $shieldOn) { Label("Privacy shield (cloud models)", systemImage: "checkmark.shield") }
                } label: {
                    Image(systemName: imageMode ? "paintbrush.fill" : researchMode ? "doc.text.magnifyingglass" : "plus")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(imageMode || researchMode ? .white : .primary)
                        .frame(width: 36, height: 36)
                        .background(imageMode ? Color.purple : researchMode ? Color.blue : Color.secondary.opacity(0.12), in: Circle())
                }
                .onChange(of: imageMode) { if imageMode { researchMode = false } }
                .onChange(of: researchMode) { if researchMode { imageMode = false } }
                TextField(dictation.isRecording ? "Listening…" : (imageMode ? "Describe an image" : researchMode ? "What should I research?" : "Message"),
                          text: $text, axis: .vertical)
                    .lineLimit(1...8)
                    .focused(focused)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 20))
                if isRunning {
                    Button(action: onStop) {
                        Image(systemName: "stop.fill").font(.body.bold()).foregroundStyle(.white)
                            .frame(width: 36, height: 36).background(Color.primary, in: Circle())
                    }
                } else if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty {
                    Button {
                        dictation.toggle { text = $0 }
                    } label: {
                        Image(systemName: dictation.isRecording ? "waveform" : "mic.fill").font(.body.bold())
                            .foregroundStyle(dictation.isRecording ? .white : .primary)
                            .symbolEffect(.variableColor, isActive: dictation.isRecording)
                            .frame(width: 36, height: 36)
                            .background(dictation.isRecording ? Color.red : Color.secondary.opacity(0.12), in: Circle())
                    }
                    .accessibilityLabel("Dictate")
                    if let onVoice, !dictation.isRecording, !imageMode, !researchMode {
                        Button(action: onVoice) {
                            Image(systemName: "waveform").font(.body.bold()).foregroundStyle(.white)
                                .frame(width: 36, height: 36).background(Color.primary, in: Circle())
                        }
                        .accessibilityLabel("Voice mode")
                    }
                } else {
                    Button {
                        dictation.stop()
                        onSend()
                    } label: {
                        Image(systemName: "arrow.up").font(.body.bold()).foregroundStyle(.white)
                            .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).background(Theme.Palette.accent, in: Circle())
                    }
                    .disabled(!canSend)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .background(.bar)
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
