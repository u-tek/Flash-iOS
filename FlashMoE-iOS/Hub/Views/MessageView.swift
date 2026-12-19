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
    /// Web pages the answer drew on (from the web_search results before it).
    var sources: [AnswerSource] = []
    var isStreaming: Bool = false
    var onPreview: ((String, String) -> Void)? = nil
    var onRegenerate: (() -> Void)? = nil
    /// Ask again with a model picked for this one reply.
    var onRegenerateWith: (() -> Void)? = nil
    var onEdit: (() -> Void)? = nil
    var onBranch: (() -> Void)? = nil
    var onOpenArtifact: ((UUID) -> Void)? = nil
    @State private var openURL: URL?

    var body: some View {
        switch message.role {
        case .user: userBubble
        case .assistant: assistantBody
        case .tool: toolImages
        case .system: EmptyView()
        }
    }

    // MARK: user

    private var isHeading: Bool { Appearance.shared.messageStyle == .heading }

    private var userBubble: some View {
        VStack(alignment: isHeading ? .leading : .trailing, spacing: Theme.Space.s) {
            let atts = message.attachments
            if !atts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(atts) { AttachmentChip(attachment: $0) } }
                }
                .frame(maxWidth: 300, alignment: isHeading ? .leading : .trailing)
            }
            if !message.text.isEmpty {
                Text(message.text)
                    .textSelection(.enabled)
                    .multilineTextAlignment(.leading)
                    .userBubble()
            }
        }
        .frame(maxWidth: .infinity, alignment: isHeading ? .leading : .trailing)
        .padding(.leading, isHeading ? 0 : 40)
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.text }
            if let onEdit { Button("Edit and resend", systemImage: "pencil", action: onEdit) }
        }
    }

    // MARK: assistant

    private var assistantBody: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if !sources.isEmpty {
                SourcesSection(sources: sources) { openURL = $0 }
            }
            if showsAnswerLabel { SectionLabel(title: "Answer", dot: isStreaming ? Theme.Glows.writing.a : Theme.Glows.ready.a) }
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                ForEach(Array(groupedParts.enumerated()), id: \.offset) { _, part in
                    partView(part)
                }
                if isStreaming && message.parts.isEmpty {
                    ProgressView().controlSize(.small)
                }
                if let err = message.error { ErrorNotice(text: err) }
            }
            if !isStreaming { footer }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction { url in
            guard let scheme = url.scheme?.lowercased(), ["http", "https", "zim"].contains(scheme) else { return .systemAction }
            openURL = url
            return .handled
        })
        .linkSheet($openURL)
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.text }
            if let onRegenerate { Button("Regenerate", systemImage: "arrow.clockwise", action: onRegenerate) }
            if let onRegenerateWith { Button("Regenerate with another model…", systemImage: "arrow.up.arrow.down.circle", action: onRegenerateWith) }
            if let onBranch { Button("Branch from here", systemImage: "arrow.triangle.branch", action: onBranch) }
            Button("Read aloud", systemImage: "speaker.wave.2") { Speech.shared.speak(message.text) }
        }
    }

    /// "Answer" over the text once there is text and something above it (sources or steps).
    private var showsAnswerLabel: Bool {
        guard !message.text.isEmpty else { return false }
        return !sources.isEmpty || message.parts.contains { if case .toolCall = $0 { return true }; return false }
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
            MarkdownView(text: ChatSources.linkCitations(t.trimmingCharacters(in: .newlines), sources), onPreview: onPreview)
        case .reasoning(let r):
            ReasoningView(text: r, isStreaming: isStreaming && message.text.isEmpty)
        case .tool(let call):
            ToolCallView(call: call, result: toolResults[call.id])
        case .image(let a):
            GeneratedImageView(attachment: a)
        case .artifact(let id, let title):
            Button { onOpenArtifact?(id) } label: {
                ArtifactRow(title: title)
            }
            .buttonStyle(.plain)
        }
    }

    private var footer: some View {
        HStack(spacing: Theme.Space.xs) {
            if !message.text.isEmpty {
                ShareLink(item: message.text) {
                    Image(systemName: "square.and.arrow.up")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .frame(minWidth: 32, minHeight: 32)
                }
                .accessibilityLabel("Share")
                ActionIcon(symbol: "doc.on.doc", label: "Copy") { UIPasteboard.general.string = message.text }
            }
            if let onRegenerate { ActionIcon(symbol: "arrow.clockwise", label: "Rewrite", action: onRegenerate) }
            if message.error == nil, let label = message.modelLabel, label != "Image" {
                rateButton(up: true)
                rateButton(up: false)
            }
            Spacer(minLength: Theme.Space.s)
            Text(metaLine).lineLimit(1).monoLabel(Theme.Palette.textTertiary)
        }
        .padding(.leading, -Theme.Space.s)
    }

    private var metaLine: String {
        var bits: [String] = []
        if let label = message.modelLabel { bits.append(label) }
        if let tps = message.tokensPerSecond, tps > 0 { bits.append(String(format: "%.1f tok/s", tps)) }
        return bits.joined(separator: " · ")
    }

    /// Thumbs for your leaderboard (Settings → Your model leaderboard).
    private func rateButton(up: Bool) -> some View {
        let chosen = ModelRatings.shared.vote(for: message.id) == up
        let icon = up ? "hand.thumbsup" : "hand.thumbsdown"
        return Button { ModelRatings.shared.setVote(up, message: message) } label: {
            Image(systemName: chosen ? icon + ".fill" : icon)
                .font(Theme.Typography.secondary)
                .foregroundStyle(chosen ? AnyShapeStyle(Theme.Palette.accent) : AnyShapeStyle(Theme.Palette.textSecondary))
                .frame(minWidth: 32, minHeight: 32)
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
                        ArtifactRow(title: a.1)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// The model's thinking, folded into a pill ("Thinking…" while it runs, then "Thought
/// process"); tap to read it.
struct ReasoningView: View {
    let text: String
    let isStreaming: Bool
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Button { withAnimation(.snappy) { expanded.toggle() } } label: {
                HStack(spacing: Theme.Space.s + 2) {
                    ThoughtDot()
                    Text(isStreaming ? "Thinking…" : "Thought process").font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Palette.text)
                    Text(words).monoLabel(Theme.Palette.textTertiary)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .padding(.leading, Theme.Space.s).padding(.trailing, Theme.Space.l)
                .frame(height: 36)
                .background(Theme.Palette.surfaceSubtle, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.Palette.hairline))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? "Hides the thinking" : "Shows the thinking")
            if expanded || isStreaming {
                Text(expanded ? text : String(text.suffix(280)))
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .textSelection(.enabled)
                    .padding(.leading, Theme.Space.m)
                    .overlay(alignment: .leading) { Rectangle().fill(Theme.Palette.hairlineStrong).frame(width: 2) }
            }
        }
    }

    private var words: String {
        let n = text.split(whereSeparator: \.isWhitespace).count
        return n >= 1000 ? String(format: "%.1fk words", Double(n) / 1000) : "\(n) words"
    }
}

/// A small iridescent dot: the mark for the model's thinking. Still, no animation.
struct ThoughtDot: View {
    var size: CGFloat = 22
    var body: some View {
        Circle()
            .fill(AngularGradient(colors: [Color(hex: 0x8B6CFF), Color(hex: 0x2ED3C6), Color(hex: 0xFF4FA3),
                                           Color(hex: 0xFFD27A), Color(hex: 0x8B6CFF)], center: .center))
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
            .accessibilityHidden(true)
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
                HStack(spacing: Theme.Space.s) {
                    Group {
                        if result == nil { ProgressView().controlSize(.mini) }
                        else if result?.isError == true { Image(systemName: "exclamationmark.circle").foregroundStyle(Theme.Palette.danger) }
                        else { Image(systemName: tools.entry(call.name)?.symbol ?? "checkmark.circle") }
                    }
                    .frame(width: 18)
                    Text(summary).lineLimit(1)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2)
                        .foregroundStyle(Theme.Palette.textTertiary)
                    Spacer(minLength: 0)
                }
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Palette.textSecondary)
                .contentShape(Rectangle())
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
                .padding(Theme.Space.m)
                .card(Theme.Palette.surfaceSubtle, radius: Theme.Radius.control)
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
                .padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.s)
                .card(Theme.Palette.surface, radius: Theme.Radius.control)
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

/// A made page (artifact) in a message: tap to open. A card lit from its left.
struct ArtifactRow: View {
    let title: String
    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: "macwindow").font(.body.weight(.regular)).foregroundStyle(Theme.Palette.text)
                .frame(width: 34, height: 34)
                .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.small + 2, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(1)
                Text("Page · tap to open").monoLabel(Theme.Palette.textTertiary)
            }
            Spacer(minLength: 0)
            Image(systemName: "arrow.up.right").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textTertiary)
        }
        .padding(Theme.Space.m + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack(alignment: .leading) {
                Theme.Palette.card
                GlowSpot(color: Theme.Glows.chat.a, opacity: 0.4).frame(width: 160, height: 120).offset(x: -60)
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.Palette.hairline))
    }
}

/// Sources for a chat answer: the web_search results the model read before it.
enum ChatSources {
    /// Results of web_search calls between the user's message and the answer at `index`.
    static func sources(before index: Int, in messages: [Message]) -> [AnswerSource] {
        guard index < messages.count else { return [] }
        var start = index
        while start > 0, messages[start - 1].role != .user { start -= 1 }
        var searchIDs = Set<String>()
        var out: [AnswerSource] = []
        for m in messages[start...index] {
            for p in m.parts {
                switch p {
                case .toolCall(let c) where c.name == "web_search": searchIDs.insert(c.id)
                case .toolResult(let r) where searchIDs.contains(r.callId) && !r.isError:
                    for s in parse(r.content) where !out.contains(where: { $0.url == s.url }) {
                        out.append(AnswerSource(id: out.count + 1, title: s.title, url: s.url, snippet: s.snippet, read: true))
                    }
                default: break
                }
            }
        }
        return out
    }

    /// "1. Title\n   https://…\n   snippet" blocks, as web_search writes them.
    static func parse(_ text: String) -> [(title: String, url: String, snippet: String)] {
        var out: [(title: String, url: String, snippet: String)] = []
        let lines = text.components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            if let dot = line.firstIndex(of: "."), let _ = Int(line[..<dot]), i + 1 < lines.count {
                let url = lines[i + 1].trimmingCharacters(in: .whitespaces)
                if url.hasPrefix("http") || url.hasPrefix("zim://") {
                    let title = line[line.index(after: dot)...].trimmingCharacters(in: .whitespaces)
                    var snippet = ""
                    if i + 2 < lines.count {
                        let next = lines[i + 2].trimmingCharacters(in: .whitespaces)
                        if !(next.first?.isNumber ?? false) || !next.contains(".") { snippet = next }
                    }
                    out.append((title: title, url: url, snippet: snippet))
                    i += 2
                    continue
                }
            }
            i += 1
        }
        return out
    }

    /// Turn [n] into a link to source n.
    static func linkCitations(_ text: String, _ sources: [AnswerSource]) -> String {
        guard !sources.isEmpty else { return text }
        var out = text
        for s in sources.reversed() {
            guard let url = URL(string: s.url)?.absoluteString else { continue }
            out = out.replacingOccurrences(of: "[\(s.id)]", with: "[[\(s.id)]](\(url))")
        }
        return out
    }
}
