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
    /// The question this answers: its reply then starts with the short answer in large type.
    var asked: String? = nil
    var isStreaming: Bool = false
    var isLatest = false
    /// its buttons are out: the row under a reply, the pencil beside your newest message
    var hasButtons = false
    /// the button by what went wrong with it
    var fix: Fix? = nil
    var onPreview: ((String, String) -> Void)? = nil
    var onRegenerate: (() -> Void)? = nil
    /// Ask again with a model picked for this one reply.
    var onRegenerateWith: (() -> Void)? = nil
    var onEdit: (() -> Void)? = nil
    var onBranch: (() -> Void)? = nil
    /// asks something beside the chat
    var onSide: (() -> Void)? = nil
    var onQuiz: (() -> Void)? = nil
    /// what made it say that, and what the books on the phone say
    var checks = ReplyChecks()
    var onOpenArtifact: ((UUID) -> Void)? = nil
    /// a file in the chat, at a place in it
    var onOpenFile: ((FileRef, FileReading.Place?) -> Void)? = nil
    /// its site's card shows the page (the ones in messages before it don't)
    var hasNewestSite = true
    /// its profile card shows what it became
    var hasNewestProfile = true
    /// the source that's open beside the chat
    var openStop: SourceStop? = nil
    var onCite: ((SourceStop) -> Void)? = nil
    /// a doubted word was checked online and holds
    var onSettled: (Int) -> Void = { _ in }
    @State private var openURL: URL?
    @State private var likeMe = false
    @State private var showsMemories = false
    @Namespace private var space
    @Environment(\.briefReplies) private var brief
    @Environment(\.roomForSources) private var room
    @Environment(\.isWidgetChat) private var widgetChat
    @Environment(\.isSealed) private var isSealed
    @Environment(\.isAfterDark) private var isAfterDark
    @Environment(\.isProfileChat) private var profileChat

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
                    HStack {
                        ForEach(atts) { a in
                            if let onOpenFile, FileRef.reads(a) {
                                Button { onOpenFile(FileRef(a), nil) } label: { AttachmentChip(attachment: a) }.buttonStyle(.press)
                            } else { AttachmentChip(attachment: a) }
                        }
                    }
                }
                .frame(maxWidth: 300, alignment: isHeading ? .leading : .trailing)
            }
            if !message.text.isEmpty {
                HStack(spacing: 0) {
                    if !isHeading { pencil }
                    Text(Touched.shown(message.text))
                        .textSelection(.enabled)
                        .multilineTextAlignment(.leading)
                        .userBubble()
                    if isHeading { pencil }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: isHeading ? .leading : .trailing)
        .padding(.leading, isHeading || canEdit ? 0 : 40)
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.text }
            if let onEdit { Button("Edit", systemImage: "pencil", action: onEdit) }
            if let onBranch { Button("New chat from here", systemImage: "arrow.triangle.branch", action: onBranch) }
        }
    }

    private var canEdit: Bool { hasButtons && onEdit != nil }

    /// Puts the message back into the ask box.
    @ViewBuilder private var pencil: some View {
        if canEdit, let onEdit { ActionIcon(symbol: "pencil", label: "Edit", action: onEdit) }
    }

    // MARK: assistant

    private var assistantBody: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                if let report {
                    ReportText(id: message.id, run: report, onCite: { s in if let onCite { onCite(s) } else { openURL = s.link } })
                } else {
                    let parts = groupedParts
                    ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                        partView(part, isLast: i == parts.count - 1)
                    }
                }
                if message.trouble?.kind == .noModel, isLatest {
                    GetModelCard().transition(TroubleLine.comes)
                } else if let what = message.problem {
                    TroubleLine(text: what, trouble: message.trouble, fix: fix).padding(.vertical, Theme.Space.s).transition(TroubleLine.comes)
                }
            }
            if message.ways != nil, !isStreaming { WaysLine(message: message) }
            if !isStreaming, report != nil || !ReplyText.isCut(message.text, asked: lead, brief: brief) {
                if !sources.isEmpty, !room, report == nil { SourcesSection(sources: sources, of: message.id, space: space) { openURL = $0 } }
                if isLatest, !widgetChat, !isSealed {
                    ProfileButtons(spot: .answer, answer: message.text, chat: AskStage.shared.model(for: HubServices.shared.router.path.last).chat)
                }
                if hasButtons, !widgetChat, !message.text.isEmpty || onRegenerate != nil {
                    ReplyRow(words: words, shares: !isAfterDark, again: onRegenerate) { menu }
                }
            }
        }
        .animation(Theme.Motion.quick, value: message.problem)
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction { url in
            guard let scheme = url.scheme?.lowercased(), ["http", "https", "zim"].contains(scheme),
                  url.host() != "maps.apple.com"   // opens the Maps app
            else { return .systemAction }
            openURL = url
            return .handled
        })
        .linkSheet($openURL, from: space)
        .sheet(isPresented: $likeMe) { LikeMeSheet(text: words) }
        .sheet(isPresented: $showsMemories) { MemoriesUsedSheet(ids: message.memories ?? []) }
        .contextMenu {
            WhenOpened {
                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = words }
                if let onRegenerate { Button("Rewrite", systemImage: "arrow.clockwise", action: onRegenerate) }
                if !message.text.isEmpty, !isAfterDark { ShareLink(item: words) { Label("Share", systemImage: "square.and.arrow.up") } }
                menu
            }
        }
    }

    /// The rest of what can be done with a reply: behind its "…", and when it's held. After dark nothing goes on from it.
    @ViewBuilder private var menu: some View {
        let wrote = [message.modelLabel, message.why].compactMap { $0 }.joined(separator: ", ")
        let likesMe = MyStyle.shared.trained != nil && !isAfterDark && (1...1500).contains(message.text.count)
        let rewrites = onRegenerateWith != nil || likesMe
        if rewrites {
            Section(wrote) {
                if let onRegenerateWith { Button("Rewrite with another model", systemImage: "arrow.up.arrow.down", action: onRegenerateWith) }
                if likesMe { Button("Rewrite like me", systemImage: "pencil.line") { likeMe = true } }
            }
        }
        Section(rewrites ? "" : wrote) {
            if let onSide, !isAfterDark { Button("Ask on the side", systemImage: "text.bubble", action: onSide) }
            if let onBranch { Button("New chat from here", systemImage: "arrow.triangle.branch", action: onBranch) }
            if let onQuiz, !isAfterDark { Button("Quiz me on this", systemImage: "questionmark.square", action: onQuiz) }
        }
        Section {
            if !isAfterDark { checks.buttons }
            if !message.text.isEmpty { Button("Read aloud", systemImage: "speaker.wave.2") { Speech.shared.speak(message.text, sealed: isSealed) } }
        }
        Section {
            if usesMemories { Button("Memories used", systemImage: "brain.head.profile") { showsMemories = true } }
            if let report { Button("Make a podcast", systemImage: "person.2.wave.2") { TalkMaker.shared.start(report: report, room: room) } }
        }
    }

    /// It leans on something the app still remembers.
    private var usesMemories: Bool {
        guard let ids = message.memories else { return false }
        return MemoryStore.shared.memories.all.contains { ids.contains($0.id) }
    }

    /// The research this is the report of, with every quote behind it.
    private var report: ResearchRun? { message.research.flatMap { ResearchFiles.report($0) } }

    /// The reply where only words fit: what it shows is called by its name.
    private var words: String { isStreaming ? message.text : InReply.plain(message.text, asked: asked) }

    /// Only the reply itself has a short answer, not what's said on the way to a tool.
    private var lead: String? { message.toolCalls.isEmpty ? asked : nil }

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
                if case .reasoning(let prev)? = out.last { out[out.count - 1] = .reasoning(prev + "\n\n" + r) } else { out.append(.reasoning(r)) }
            case .toolCall(let c):
                if Site.isWork(c) { continue }   // its card says what's being done to it
                out.append(.tool(c))
            case .generatedImage(let a), .attachment(let a): out.append(.image(a))
            case .artifact(let id, let title): out.append(.artifact(id, title))
            case .toolResult: break
            }
        }
        return out
    }

    @ViewBuilder
    private func partView(_ piece: Piece, isLast: Bool) -> some View {
        switch piece {
        case .text(let t) where message.modelLabel == WidgetChat.label:
            StatusLine(text: t, color: Theme.Palette.good)
        case .text(let t) where isStreaming && profileChat:
            // a model without tools writes the change itself: only what it says is shown
            let now = ProfileChat.soFar(t)
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                if !now.words.isEmpty { Text(now.words).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text) }
                if let d = now.doing { StatusLine(text: d, color: Theme.Glows.writing.a) }
            }
        case .text(let t):
            ReplyText(id: message.id, text: t, asked: lead, sources: sources,
                      doubts: t == message.text ? message.doubts ?? [] : [],   // they're counted over the whole text
                      streaming: isStreaming && isLast, openStop: openStop, onPreview: onPreview,
                      onCite: { s in if let onCite { onCite(s) } else { openURL = s.link } }, onSettled: onSettled,
                      version: t == message.text && message.toolCalls.isEmpty ? message.version : nil)
                .environment(\.askedFor, asked)
        case .reasoning(let r):
            ReasoningView(id: message.id, text: r, isStreaming: isStreaming && isLast)
        case .tool(let call):
            if call.name == ProfileEditTool.name, let r = toolResults[call.id], r.content.hasPrefix(ProfileEditTool.changed) {
                ProfileEditView(result: r, isLatest: hasNewestProfile)
            } else if call.name == WidgetEditTool.name, let r = toolResults[call.id], r.content.hasPrefix(WidgetEditTool.changed) {
                WidgetEditView(result: r)
            } else if call.name == MakeSongTool.name, let song = MakeSongTool.song(call, toolResults[call.id]) {
                SongCard(id: song)
            } else {
                ToolCallView(call: call, result: toolResults[call.id])
            }
        case .image(let a):
            GeneratedImageView(attachment: a)
        case .artifact(let id, let title):
            SiteCard(id: id, title: title, isBig: hasNewestSite) { onOpenArtifact?(id) }
        }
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
                    SiteCard(id: a.0, title: a.1, isBig: hasNewestSite) { onOpenArtifact?(a.0) }
                }
            }
        }
    }
}

/// Under a reply that's done: what's done with it most, and "…" for the rest.
struct ReplyRow<Rest: View>: View {
    /// what's copied; empty: nothing was said
    let words: String
    /// what's shared, when that's more
    var shared: String?
    var shares = true
    var againName = "Rewrite"
    let again: (() -> Void)?
    @ViewBuilder let rest: () -> Rest
    @State private var isCopied = false

    var body: some View {
        HStack(spacing: Theme.Space.l) {
            if !words.isEmpty {
                button("Copy", isCopied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = words
                    isCopied = true
                    Task { try? await Task.sleep(for: .seconds(1.5)); isCopied = false }
                }
                .contentTransition(.symbolEffect(.replace))
                .accessibilityLabel(isCopied ? "Copied" : "Copy")
            }
            if let again { button(againName, "arrow.clockwise", again) }
            if !words.isEmpty, shares { ShareLink(item: shared ?? words) { face("Share", "square.and.arrow.up") }.buttonStyle(.press) }
            MoreMenu { WhenOpened(content: rest) }
        }
        .padding(.bottom, -Theme.Space.l)   // its tap areas are taller than its words
    }

    private func button(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { face(title, symbol) }.buttonStyle(.press)
    }

    private func face(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: Theme.Space.s) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium))
            Text(title).lineLimit(1).minimumScaleFactor(0.7)
        }
        .font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.textSecondary)
        .frame(minHeight: Theme.Size.iconButton)
        .contentShape(Rectangle())
    }
}

/// What's in a menu, worked out when it's looked at and not with every reply that's drawn.
struct WhenOpened<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

/// How long each reply thought for, while the app is open.
@MainActor
private enum ThinkingTimes {
    static var began: [UUID: Date] = [:]
    static var seconds: [UUID: Int] = [:]
}

/// The model's thinking: its last lines while it runs, or all of it in a window; then folded
/// away behind "Thought for 12 s". A tap opens either.
struct ReasoningView: View {
    let id: UUID
    let text: String
    let isStreaming: Bool
    @State private var expanded = false
    @State private var work = LiveWork.shared

    private var title: String {
        guard let s = ThinkingTimes.seconds[id], s > 0 else { return "Thoughts" }
        return s < 60 ? "Thought for \(s) s" : "Thought for \(s / 60) min \(s % 60) s"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            if !isStreaming {
                Button { withAnimation(Theme.Motion.quick) { expanded.toggle() } } label: {
                    HStack(spacing: Theme.Space.s) {
                        Text(title)
                        OpensMark(isOpen: expanded)
                    }
                    .font(Theme.Typography.line)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .frame(minHeight: Theme.Size.iconButton)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityHint(expanded ? "Hides the thinking" : "Shows the thinking")
            }
            if isStreaming, work.isOpen {
                LiveLines(text: text.trimmingCharacters(in: .whitespacesAndNewlines), isCode: false)
                    .overlay(alignment: .topTrailing) {
                        Button { work.toggle() } label: { OpensMark(isOpen: true).frame(width: 44, height: 44).contentShape(Rectangle()) }
                            .buttonStyle(.press).accessibilityLabel("Hide the thinking")
                    }
                    .transition(.opacity)
            } else if isStreaming {
                Button { work.toggle() } label: {
                    FlowingText(text: Text(ThinkingEnd.of(text)), letters: text.count)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, maxHeight: 84, alignment: .bottomLeading)
                        .clipped()
                        .mask { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .center) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .font(Theme.Typography.line)
                .foregroundStyle(Theme.Palette.textSecondary)
                .accessibilityHint("Shows the thinking")
                .transition(.opacity)
            } else if expanded {
                Text(text)
                    .font(Theme.Typography.line)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
        }
        .animation(Theme.Motion.quick, value: isStreaming)
        .onAppear { if isStreaming, ThinkingTimes.began[id] == nil { ThinkingTimes.began[id] = .now } }
        .onChange(of: isStreaming) { was, now in
            if was, !now, let t = ThinkingTimes.began[id] { ThinkingTimes.seconds[id] = max(1, Int(Date().timeIntervalSince(t))) }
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
                .frame(minHeight: Theme.Size.iconButton)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? "Closes" : "Opens")
            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    if let t = LiveDraft.call(call.argumentsJSON).text {
                        Text(t.count > 12_000 ? String(t.prefix(12_000)) + "…" : t).font(Theme.Typography.code)
                            .foregroundStyle(Theme.Palette.textSecondary).textSelection(.enabled)
                    }
                    if let r = result {
                        Text(r.content.count > 4000 ? String(r.content.prefix(4000)) + "…" : r.content)
                            .font(Theme.Typography.code)
                            .textSelection(.enabled)
                    }
                }
                .padding(Theme.Space.m)
                .card(Theme.Palette.surfaceSubtle, radius: Theme.Radius.control)
            }
        }
    }

    private var summary: String {
        if result != nil { return tools.doneText(for: call) }
        let s = tools.statusText(for: call)
        return s.hasSuffix("…") ? String(s.dropLast()) : s
    }
}

struct AttachmentChip: View {
    let attachment: Attachment
    var body: some View {
        if attachment.kind == .image, PictureFiles.size(AttachmentStore.url(attachment)) != nil {
            FilePicture(file: AttachmentStore.url(attachment), side: 72)
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        } else {
            Label(attachment.displayName, systemImage: AttachmentText.isMedia(attachment) ? "waveform" : attachment.kind == .pdf ? "doc.richtext" : "doc.text")
                .font(Theme.Typography.meta).lineLimit(1)
                .padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.s)
                .card(Theme.Palette.surface, radius: Theme.Radius.control)
        }
    }
}

struct GeneratedImageView: View {
    let attachment: Attachment
    @Environment(ConversationStore.self) private var store
    @State private var show: PictureShow?
    @State private var deleting: Attachment?
    @Namespace private var space

    var body: some View {
        let file = AttachmentStore.url(attachment)
        if let size = PictureFiles.size(file) {
            FilePicture(file: file, side: Theme.Size.chatPicture)
                .aspectRatio(size, contentMode: .fit)
                .frame(maxWidth: Theme.Size.chatPicture, maxHeight: Theme.Size.chatPicture, alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                .modifier(GrowsFrom(id: attachment.id, space: space, radius: Theme.Radius.tile))
                .onTapGesture { show = PictureShow(attachment) }
                .contextMenu { menu(file) }
                .overlay(alignment: .topTrailing) { MoreMenu(of: "picture", ground: .picture) { menu(file) } }
                .deletesPicture($deleting) { store.deletePicture($0) }
                .pictureViewer($show, from: space)
        } else {
            AttachmentChip(attachment: attachment)
        }
    }

    @ViewBuilder private func menu(_ file: URL) -> some View {
        ShareLink(item: file)
        Button("Save to Photos", systemImage: "square.and.arrow.down") { PictureFiles.saveToPhotos(attachment) }
        Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.image = PictureFiles.image(attachment) }
        if PCLink.shared.pc != nil { Button("Make a video", systemImage: "film") { HubServices.shared.router.film(attachment) } }
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = attachment }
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
                    for s in pages(r.content) where !out.contains(where: { $0.url == s.url }) {
                        out.append(AnswerSource(id: out.count + 1, title: s.title, url: s.url, snippet: s.snippet, read: true))
                    }
                default: break
                }
            }
        }
        return out
    }

    private final class Pages { let list: [(title: String, url: String, snippet: String)]; init(_ l: [(title: String, url: String, snippet: String)]) { list = l } }
    nonisolated(unsafe) private static let parsed: NSCache<NSString, Pages> = { let c = NSCache<NSString, Pages>(); c.countLimit = 60; return c }()

    /// `parse`, done once for each result: a chat asks for its sources with every word that comes in.
    private static func pages(_ text: String) -> [(title: String, url: String, snippet: String)] {
        let key = text as NSString
        if let p = parsed.object(forKey: key) { return p.list }
        let p = Pages(parse(text))
        parsed.setObject(p, forKey: key)
        return p.list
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
}
