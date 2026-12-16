/*
 * MessageView.swift — one message in a chat: user bubble, or an assistant reply
 * with its reasoning, tool steps, images and errors.
 */

import SwiftUI
import HubKit

struct MessageView: View {
    let message: Message
    /// Tool results for this message's tool calls (from the following tool message).
    var toolResults: [String: ToolResult] = [:]
    var isStreaming: Bool = false
    var onPreview: ((String, String) -> Void)? = nil
    var onRegenerate: (() -> Void)? = nil
    /// Ask again with a model picked for this one reply.
    var onRegenerateWith: (() -> Void)? = nil
    var onEdit: (() -> Void)? = nil
    var onBranch: (() -> Void)? = nil
    var onOpenArtifact: ((UUID) -> Void)? = nil

    var body: some View {
        switch message.role {
        case .user: userBubble
        case .assistant: assistantBody
        case .tool: toolImages
        case .system: EmptyView()
        }
    }

    // MARK: user

    private var userBubble: some View {
        VStack(alignment: .trailing, spacing: 6) {
            let atts = message.attachments
            if !atts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(atts) { AttachmentChip(attachment: $0) } }
                }
                .frame(maxWidth: 300, alignment: .trailing)
            }
            if !message.text.isEmpty {
                Text(message.text)
                    .textSelection(.enabled)
                    .userBubble()
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 40)
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.text }
            if let onEdit { Button("Edit and resend", systemImage: "pencil", action: onEdit) }
        }
    }

    // MARK: assistant

    private var assistantBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(groupedParts.enumerated()), id: \.offset) { _, part in
                partView(part)
            }
            if isStreaming && message.parts.isEmpty {
                ProgressView().controlSize(.small)
            }
            if let err = message.error {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .padding(10)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            if !isStreaming { footer }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.text }
            if let onRegenerate { Button("Regenerate", systemImage: "arrow.clockwise", action: onRegenerate) }
            if let onRegenerateWith { Button("Regenerate with another model…", systemImage: "arrow.up.arrow.down.circle", action: onRegenerateWith) }
            if let onBranch { Button("Branch from here", systemImage: "arrow.triangle.branch", action: onBranch) }
            Button("Read aloud", systemImage: "speaker.wave.2") { Speech.shared.speak(message.text) }
        }
    }

    private enum Piece {
        case text(String)
        case reasoning(String)
        case tool(ToolCall)
        case image(Attachment)
        case artifact(UUID, String)
    }

    /// Merge neighbouring text parts so markdown parses across them.
    private var groupedParts: [Piece] {
        var out: [Piece] = []
        for p in message.parts {
            switch p {
            case .text(let t):
                if case .text(let prev)? = out.last { out[out.count - 1] = .text(prev + t) } else { out.append(.text(t)) }
            case .reasoning(let r, _):
                if r.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
                if case .reasoning(let prev)? = out.last { out[out.count - 1] = .reasoning(prev + r) } else { out.append(.reasoning(r)) }
            case .toolCall(let c): out.append(.tool(c))
            case .generatedImage(let a), .attachment(let a): out.append(.image(a))
            case .artifact(let id, let title): out.append(.artifact(id, title))
            case .toolResult: break
            }
        }
        return out
    }

    @ViewBuilder
    private func partView(_ piece: Piece) -> some View {
        switch piece {
        case .text(let t):
            MarkdownView(text: t.trimmingCharacters(in: .newlines), onPreview: onPreview)
        case .reasoning(let r):
            ReasoningView(text: r, isStreaming: isStreaming && message.text.isEmpty)
        case .tool(let call):
            ToolCallView(call: call, result: toolResults[call.id])
        case .image(let a):
            GeneratedImageView(attachment: a)
        case .artifact(let id, let title):
            Button { onOpenArtifact?(id) } label: {
                Label(title, systemImage: "macwindow").font(.callout.bold())
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.Palette.accentSurface, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
            }
            .buttonStyle(.plain)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let label = message.modelLabel { Text(label) }
            if let tps = message.tokensPerSecond, tps > 0 { Text(String(format: "%.1f tok/s", tps)) }
            if let u = message.usage, u.outputTokens > 0 { Text("\(u.outputTokens) tokens") }
            if message.role == .assistant, message.error == nil, let label = message.modelLabel, label != "Image" {
                Spacer(minLength: 0)
                rateButton(up: true)
                rateButton(up: false)
            }
        }
        .font(.caption2)
        .foregroundStyle(.tertiary)
    }

    /// Thumbs for your leaderboard (Settings → Your model leaderboard).
    private func rateButton(up: Bool) -> some View {
        let chosen = ModelRatings.shared.vote(for: message.id) == up
        let icon = up ? "hand.thumbsup" : "hand.thumbsdown"
        return Button { ModelRatings.shared.setVote(up, message: message) } label: {
            Image(systemName: chosen ? icon + ".fill" : icon)
                .foregroundStyle(chosen ? AnyShapeStyle(Theme.Palette.accent) : AnyShapeStyle(.tertiary))
                .frame(minWidth: 28, minHeight: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(up ? "Good answer" : "Bad answer")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    // MARK: tool message (only images are shown; text results show under the call)

    @ViewBuilder
    private var toolImages: some View {
        let images = message.parts.compactMap { p -> Attachment? in if case .generatedImage(let a) = p { return a }; return nil }
        let artifacts = message.parts.compactMap { p -> (UUID, String)? in if case .artifact(let id, let t) = p { return (id, t) }; return nil }
        if !images.isEmpty || !artifacts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(images) { GeneratedImageView(attachment: $0) }
                ForEach(artifacts, id: \.0) { a in
                    Button { onOpenArtifact?(a.0) } label: {
                        Label(a.1, systemImage: "macwindow").font(.callout.bold())
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.Palette.accentSurface, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct ReasoningView: View {
    let text: String
    let isStreaming: Bool
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(.snappy) { expanded.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "brain")
                    Text(isStreaming ? "Thinking…" : "Thought process")
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2)
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            if expanded || isStreaming {
                Text(expanded ? text : String(text.suffix(280)))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) { Rectangle().fill(Color.secondary.opacity(0.3)).frame(width: 2) }
            }
        }
    }
}

struct ToolCallView: View {
    let call: ToolCall
    let result: ToolResult?
    @Environment(ToolRegistry.self) private var tools
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(.snappy) { expanded.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: tools.entry(call.name)?.symbol ?? "wrench.and.screwdriver")
                    Text(summary).lineLimit(1)
                    Spacer(minLength: 4)
                    if result == nil { ProgressView().controlSize(.mini) }
                    else if result?.isError == true { Image(systemName: "exclamationmark.circle").foregroundStyle(.orange) }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2)
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.secondary.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    Text(call.argumentsJSON).font(.caption.monospaced()).foregroundStyle(.secondary)
                    if let r = result {
                        Text(r.content.count > 4000 ? String(r.content.prefix(4000)) + "…" : r.content)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                }
                .padding(10)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var summary: String {
        let s = tools.statusText(for: call)
        return s.hasSuffix("…") ? String(s.dropLast()) : s
    }
}

struct AttachmentChip: View {
    let attachment: Attachment
    var body: some View {
        if attachment.kind == .image, let img = UIImage(contentsOfFile: AttachmentStore.url(attachment).path) {
            Image(uiImage: img).resizable().scaledToFill()
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        } else {
            Label(attachment.displayName, systemImage: AttachmentText.isMedia(attachment) ? "waveform" : attachment.kind == .pdf ? "doc.richtext" : "doc.text")
                .font(.caption).lineLimit(1)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

struct GeneratedImageView: View {
    let attachment: Attachment
    @State private var showFull = false

    var body: some View {
        if let img = UIImage(contentsOfFile: AttachmentStore.url(attachment).path) {
            Image(uiImage: img).resizable().scaledToFit()
                .frame(maxWidth: 320, maxHeight: 320)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .onTapGesture { showFull = true }
                .contextMenu {
                    ShareLink(item: Image(uiImage: img), preview: SharePreview("Image", image: Image(uiImage: img)))
                    Button("Save to Photos", systemImage: "square.and.arrow.down") {
                        UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
                    }
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.image = img }
                }
                .fullScreenCover(isPresented: $showFull) {
                    ZStack(alignment: .topTrailing) {
                        Color.black.ignoresSafeArea()
                        Image(uiImage: img).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                        Button { showFull = false } label: {
                            Image(systemName: "xmark.circle.fill").font(.title).foregroundStyle(.white.opacity(0.8)).padding()
                        }
                    }
                }
        } else {
            AttachmentChip(attachment: attachment)
        }
    }
}
