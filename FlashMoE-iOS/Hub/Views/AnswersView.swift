/*
 * AnswersView.swift — the Answers tab: ask, see the sources, read a cited answer.
 *
 * Sources appear first (as they are found), then the answer streams in with each
 * [n] linking to its page; related questions continue the thread. Any model the
 * app has can answer (picked at the top). Styling comes from Theme / Components.
 */

import SwiftUI
import SafariServices
import HubKit

struct AnswersView: View {
    @Environment(ProviderStore.self) private var providers
    @Environment(FlashMoEEngine.self) private var engine
    @Environment(ConversationStore.self) private var store
    var onOpenChat: (UUID) -> Void = { _ in }

    @State private var session = AnswerSession()
    @State private var input = ""
    @State private var focus: AnswerFocus = .web
    @State private var model: ModelRef?
    @State private var picking = false
    @State private var opened: URL?
    @FocusState private var typing: Bool

    private let examples = ["What changed in the latest iOS update?", "Best budget noise-cancelling headphones right now",
                            "How does mixture-of-experts make big models fast?", "Explain the news about interest rates this week"]

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.xl) {
                        if session.turns.isEmpty { intro }
                        ForEach(session.turns) { t in
                            TurnView(turn: t, onOpen: { opened = $0 }, onAsk: { ask($0) })
                                .id(t.id)
                        }
                    }
                    .padding(Theme.Space.xl)
                }
                .onChange(of: session.turns.count) { _, _ in
                    if let last = session.turns.last { withAnimation { proxy.scrollTo(last.id, anchor: .top) } }
                }
            }
            .safeAreaInset(edge: .bottom) { askBar }
            .navigationTitle("Answers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { picking = true } label: {
                        Label(model?.model ?? "Pick a model", systemImage: "cpu").labelStyle(.titleAndIcon).lineLimit(1)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if let last = session.turns.last, !last.answer.isEmpty {
                            Button("Continue in a chat", systemImage: "bubble.left.and.bubble.right") { continueInChat() }
                        }
                        Button("New search", systemImage: "square.and.pencil") { session.clear() }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .sheet(isPresented: $picking) { ModelPickerView(selection: $model) }
            .sheet(item: Binding(get: { opened.map(IdentifiedURL.init) }, set: { opened = $0?.url })) { u in
                if u.url.scheme == "zim" { ZimReaderView(start: u.url) } else { SafariSheet(url: u.url) }
            }
            .onAppear {
                if model == nil { model = providers.resolvedDefault() }
                if UIDemo.scene == "answer", session.turns.isEmpty { session.turns = [UIDemo.answerTurn()]; model = UIDemo.model }
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Text("Ask anything").font(Theme.Typography.answerTitle)
            Text("Searches the web, reads the top pages and answers with numbered sources.")
                .font(Theme.Typography.secondary).foregroundStyle(.secondary)
            ForEach(examples, id: \.self) { e in
                Button { ask(e) } label: {
                    Label(e, systemImage: "arrow.up.right").font(Theme.Typography.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card(Theme.Palette.surfaceSubtle)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var askBar: some View {
        VStack(spacing: Theme.Space.s) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Space.s) {
                    ForEach(AnswerFocus.allCases) { f in
                        Button { focus = f } label: { Chip(text: f.rawValue, symbol: f.symbol, selected: focus == f) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Theme.Space.xl)
            }
            HStack(spacing: Theme.Space.s) {
                TextField(session.turns.isEmpty ? "Ask anything" : "Ask a follow-up", text: $input, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($typing)
                    .submitLabel(.search)
                    .onSubmit { ask(input) }
                    .fieldStyle()
                if session.isRunning {
                    Button { session.stop() } label: { RoundIcon.prominent("stop.fill") }
                } else {
                    Button { ask(input) } label: { RoundIcon.prominent("arrow.up") }
                        .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(.horizontal, Theme.Space.xl)
        }
        .padding(.vertical, Theme.Space.s)
        .background(.bar)
    }

    private func ask(_ q: String) {
        guard let model = model ?? providers.resolvedDefault() else { picking = true; return }
        session.ask(q, focus: focus, model: model, providers: providers, engine: engine)
        input = ""
        typing = false
    }

    /// The thread so far as a normal chat, sources included as links.
    private func continueInChat() {
        guard let model = model ?? providers.resolvedDefault(), let first = session.turns.first else { return }
        var c = Conversation(title: TitleMaker.plainTitle(first.question), model: model, toolsEnabled: true, projectId: nil)
        for t in session.turns where !t.answer.isEmpty {
            let links = t.sources.map { "[\($0.id)] [\($0.title)](\($0.url))" }.joined(separator: "\n")
            c.messages.append(.user(t.question))
            c.messages.append(Message(role: .assistant, parts: [.text(t.answer + "\n\nSources:\n" + links)]))
        }
        onOpenChat(store.add(c))
    }
}

private struct IdentifiedURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct TurnView: View {
    let turn: AnswerSession.Turn
    let onOpen: (URL) -> Void
    let onAsk: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Text(turn.question).font(Theme.Typography.answerTitle)
            if !turn.sources.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Space.s) {
                        ForEach(turn.sources) { s in
                            Button { if let u = URL(string: s.url) { onOpen(u) } } label: { SourceCard(source: s) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            if turn.phase != .done {
                HStack(spacing: Theme.Space.s) {
                    ProgressView()
                    Text(status).font(Theme.Typography.meta).foregroundStyle(.secondary)
                }
            }
            if !turn.answer.isEmpty {
                MarkdownView(text: Self.linkCitations(turn.answer, turn.sources))
                    .environment(\.openURL, OpenURLAction { url in onOpen(url); return .handled })
                if turn.phase == .done, !turn.model.isEmpty {
                    Text("Answered by \(turn.model) from \(turn.sources.filter(\.read).count) \(turn.focus == .offline ? "offline articles" : "pages")")
                        .font(Theme.Typography.tiny).foregroundStyle(.secondary)
                }
            }
            if let e = turn.error { ErrorNotice(text: e) }
            if !turn.related.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text("Related").font(Theme.Typography.meta.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(turn.related, id: \.self) { r in
                        Button { onAsk(r) } label: {
                            Label(r, systemImage: "plus").font(Theme.Typography.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
            }
        }
    }

    private var status: String {
        switch turn.phase {
        case .searching:
            if turn.focus == .offline { return "Looking in your offline library…" }
            return "Searching \(turn.focus == .web ? "the web" : turn.focus.rawValue)…"
        case .reading: return "Reading \(min(turn.sources.count, 5)) \(turn.focus == .offline ? "articles" : "pages")…"
        case .writing: return "Writing the answer…"
        case .done: return ""
        }
    }

    /// "[3]" → a link to source 3 (kept as "[3]" on screen).
    static func linkCitations(_ text: String, _ sources: [AnswerSource]) -> String {
        var out = text
        for s in sources.reversed() {
            guard let url = URL(string: s.url)?.absoluteString else { continue }
            out = out.replacingOccurrences(of: "[\(s.id)]", with: "[[\(s.id)]](\(url))")
        }
        return out
    }
}

private struct SourceCard: View {
    let source: AnswerSource
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(spacing: Theme.Space.xs) {
                Group {
                    if source.isOffline {
                        Image(systemName: "books.vertical").resizable().scaledToFit().foregroundStyle(.secondary)
                    } else {
                        AsyncImage(url: URL(string: "https://icons.duckduckgo.com/ip3/\(source.domain).ico")) { img in
                            img.resizable()
                        } placeholder: { Image(systemName: "globe").foregroundStyle(.secondary) }
                    }
                }
                .frame(width: Theme.Size.favicon, height: Theme.Size.favicon)
                Text("\(source.id) · \(source.domain)").font(Theme.Typography.tiny).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(source.title).font(Theme.Typography.meta).lineLimit(2).multilineTextAlignment(.leading)
        }
        .frame(width: 160, height: 64, alignment: .topLeading)
        .card(Theme.Palette.surfaceSubtle)
    }
}

/// A page opened from an answer, in Safari's in-app view.
struct SafariSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}
