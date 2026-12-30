/*
 * SideSheet.swift — a question beside the chat. The reply stands here as text that can be
 * marked; what's asked about the marked words is answered under it and the chat hears nothing
 * of it. The answers stay with the reply, and one tap makes a chat of its own out of them.
 */

import SwiftUI
import UIKit
import Observation
import HubKit

/// What was asked on the side, by the reply it's about.
@MainActor @Observable
final class SideNotes {
    static let shared = SideNotes()
    private let kept = KeptFile(HubPaths.root.appendingPathComponent("side.json"), "side", [UUID: [SideNote]]())
    private(set) var all: [UUID: [SideNote]] {
        get { kept.value }
        set { kept.value = newValue }
    }

    private init() {}

    func notes(_ reply: UUID) -> [SideNote] { all[reply] ?? [] }
    func add(_ n: SideNote, to reply: UUID) { all[reply, default: []].append(n); save() }
    func remove(_ id: UUID, from reply: UUID) {
        all[reply]?.removeAll { $0.id == id }
        if all[reply]?.isEmpty == true { all[reply] = nil }
        save()
    }
    private func save() {
        // the oldest go when there are very many
        if all.count > 400 { for k in all.sorted(by: { ($0.value.last?.at ?? .distantPast) < ($1.value.last?.at ?? .distantPast) }).prefix(all.count - 350).map(\.key) { all[k] = nil } }
        kept.save()
    }
}

/// The reply a side question is about.
struct SideSpot: Identifiable, Equatable {
    let chat: UUID
    let message: UUID
    var id: UUID { message }
}

struct SideSheet: View {
    let spot: SideSpot
    var body: some View {
        SideTalkView(spot: spot)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
    }
}

struct SideTalkView: View {
    let spot: SideSpot
    /// It stands beside the chat, which has the reply: only what was asked, about any of its replies.
    var isBeside = false
    @Environment(ConversationStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var notes = SideNotes.shared
    @State private var asked: PageAsk?
    @State private var words = ""
    @State private var text = ""
    @State private var preview: ArtifactContent?
    @State private var deleting: (note: SideNote, of: UUID)?
    @FocusState private var typing: Bool

    private var chat: Conversation? { store.conversation(spot.chat) }
    /// The replies something was asked about.
    private var spots: [UUID] { isBeside ? (chat?.messages.map(\.id) ?? []).filter { !notes.notes($0).isEmpty } : [spot.message] }
    private var reply: Message? { chat?.messages.first { $0.id == spot.message } }
    /// What the reply answers.
    private var answered: String? {
        guard let all = chat?.messages, let i = all.firstIndex(where: { $0.id == spot.message }) else { return nil }
        return all[..<i].last { $0.role == .user }?.text
    }
    /// The reply without its marks, as it can be marked: code and tables stay as they are.
    private func plain(_ reply: String) -> String {
        var fenced = false, hidden = false, out: [String] = []
        for raw in reply.components(separatedBy: "\n") {
            let t = raw.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") {
                fenced.toggle()
                hidden = fenced && TouchCard.isCard(String(t.dropFirst(3)))
                continue
            }
            if hidden, fenced { continue }
            if fenced { out.append(raw); continue }
            let line = t.replacingOccurrences(of: #"^(#{1,6}|>)\s+"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"^[-*+]\s+"#, with: "• ", options: .regularExpression)
            out.append(line.isEmpty ? "" : String(InlineMarkdown.attributed(line).characters))
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        let said = InReply.apart(reply?.text ?? "")
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    if !isBeside {
                        MarkableText(text: plain(said.words), marked: $words)
                        ForEach(said.shown, id: \.self) { drawn($0).environment(\.askedFor, answered) }
                    }
                    ForEach(spots, id: \.self) { m in ForEach(notes.notes(m)) { n in note(n, m) } }
                    if let asked, !asked.isDone || asked.error != nil { running(asked) }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.l)
                .frame(maxWidth: 680, alignment: .leading).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: asked?.text) { withAnimation(Theme.Motion.quick) { reader.scrollTo("end", anchor: .bottom) } }
            .onAppear { if !spots.isEmpty, isBeside || !notes.notes(spot.message).isEmpty { reader.scrollTo("end", anchor: .bottom) } }
        }
        // what was asked before the chat went After dark can still be read
        .safeAreaInset(edge: .bottom) { if chat?.isDark != true { box } }
        .environment(\.isAfterDark, chat?.isDark == true)
        .background { if !isBeside { Theme.Palette.background.ignoresSafeArea() } }
        .onAppear {
            if isBeside { text = AskStage.shared.model(for: .chat(spot.chat)).asideText }
        }
        .onChange(of: text) { _, t in if isBeside { AskStage.shared.model(for: .chat(spot.chat)).asideText = t } }
        .onDisappear { if !isBeside { asked?.stop() } }   // beside the chat it's kept when it's done
        .sheet(item: $preview) { ArtifactPreviewView(artifact: $0, chat: spot.chat) }
        .asksToDelete($deleting, name: { $0.note.question }) { d in withAnimation(Theme.Motion.quick) { notes.remove(d.note.id, from: d.of) } }
    }

    // MARK: what was asked

    private func drawn(_ s: InReply.Shown) -> some View {
        DrawnBlock(language: s.language, code: s.code, closed: true) { l, c in preview = ArtifactContent(title: InReply.name(l, c) ?? "", language: l, code: c) }
    }

    private func note(_ n: SideNote, _ message: UUID) -> some View {
        VStack(alignment: .leading, spacing: isBeside ? Theme.Space.l : Theme.Space.s) {
            line
            head(n.question, n.words)
            let said = InReply.apart(n.answer)
            Text(InlineMarkdown.attributed(said.words)).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            ForEach(said.shown, id: \.self) { drawn($0).environment(\.askedFor, n.question) }
            MoreMenu(of: n.question) { menu(n, message) }.padding(.leading, -Theme.Space.l).padding(.vertical, -Theme.Space.s)
        }
        .contentShape(Rectangle())
        .contextMenu { menu(n, message) }
    }

    @ViewBuilder private func menu(_ n: SideNote, _ message: UUID) -> some View {
        Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = InReply.plain(n.answer) }
        Button("Make it a chat", systemImage: "bubble.left.and.text.bubble.right") { makeChat(from: n, message) }
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = (note: n, of: message) }
    }

    private func running(_ a: PageAsk) -> some View {
        VStack(alignment: .leading, spacing: isBeside ? Theme.Space.l : Theme.Space.s) {
            line
            head(a.question, "")
            if let e = a.error { TroubleLine(text: e, trouble: nil, fix: nil) }
            else if a.text.isEmpty { ProgressRow(text: "Thinking") }
            else { Text(InReply.plain(a.text)).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).fixedSize(horizontal: false, vertical: true) }
        }
    }

    @ViewBuilder private var line: some View { if !isBeside { Hairline().padding(.bottom, Theme.Space.s) } }

    private func head(_ q: String, _ words: String) -> some View {
        VStack(alignment: isBeside ? .trailing : .leading, spacing: Theme.Space.xxs) {
            if !words.isEmpty { Text("“\(words)”").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(2) }
            if isBeside { Text(q).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).userBubble().padding(.leading, 40) }
            else { Text(q).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text) }
        }
        .frame(maxWidth: isBeside ? .infinity : nil, alignment: isBeside ? .trailing : .leading)
    }

    // MARK: asking

    private var box: some View {
        let busy = asked.map { !$0.isDone } ?? false
        return VStack(alignment: .leading, spacing: Theme.Space.m) {
            if !words.isEmpty {
                Text("“\(words)”").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
                    .padding(.horizontal, Theme.Space.l).transition(.opacity)
            }
            if text.isEmpty, !busy, !isBeside {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Space.s) {
                        ForEach(SideTalk.questions(marked: !words.isEmpty), id: \.self) { q in Button(q) { ask(q) }.buttonStyle(PillButtonStyle()) }
                    }
                }
            }
            HStack(spacing: Theme.Space.s) {
                TextField(words.isEmpty ? "Ask on the side" : "Ask about these words", text: $text, axis: .vertical)
                    .lineLimit(1...4).font(Theme.Typography.body).focused($typing).submitLabel(.send)
                    .onSubmit { ask(text) }
                Button { if busy { asked?.stop() } else { ask(text) } } label: {
                    Image(systemName: busy ? "stop.fill" : "arrow.up").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.Palette.onProminent)
                        .frame(width: 36, height: 36).background(Theme.Palette.prominent, in: Circle())
                        .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
                }
                .buttonStyle(.press).disabled(!busy && text.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel(busy ? "Stop" : "Ask")
            }
            .padding(.leading, Theme.Space.xl).padding(.trailing, Theme.Space.xs).padding(.vertical, Theme.Space.xs)
            .glassPane(Theme.Radius.askBox)
        }
        .padding(.horizontal, Theme.Space.l).padding(.bottom, Theme.Space.s)
        .animation(Theme.Motion.quick, value: words.isEmpty)
    }

    private func ask(_ said: String) {
        let q = said.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let chat, let reply, let at = chat.messages.firstIndex(where: { $0.id == reply.id }) else { return }
        text = ""; typing = false
        asked?.stop()
        let a = PageAsk(q), mark = words, before = Array(chat.messages[..<at]), had = notes.notes(spot.message), words = reply.text
        withAnimation(Theme.Motion.pop) { asked = a }
        Feel.send()
        a.run(with: chat.model, for: chat.id, system: SideTalk.system, prompt: { limit in SideTalk.prompt(q, words: mark, reply: words, before: before, notes: had, limit: limit) },
              visible: { $0 }, done: { said in
            let t = said.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { notes.add(SideNote(words: mark, question: q, answer: t, model: a.model), to: spot.message) }
            return (t, nil, [])
        })
    }

    /// The chat up to the reply, with this question and its answer after it.
    private func makeChat(from n: SideNote, _ message: UUID) {
        guard let chat, let at = chat.messages.firstIndex(where: { $0.id == message }), let id = store.branch(chat.id, at: at) else { return }
        store.update(id) { c in
            if !c.isDark { c.title = TitleMaker.plainTitle(n.question) }
            c.messages += [.user(n.words.isEmpty ? n.question : "“\(n.words)”\n\n\(n.question)"), Message(role: .assistant, parts: [.text(n.answer)], modelLabel: n.model)]
        }
        if !isBeside { dismiss() }
        router.pending = .chat(id)
    }
}

/// Text whose words can be marked: what's marked comes back at once.
private struct MarkableText: UIViewRepresentable {
    let text: String
    @Binding var marked: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.isEditable = false; v.isScrollEnabled = false; v.backgroundColor = .clear
        v.textContainerInset = .zero; v.textContainer.lineFragmentPadding = 0
        v.adjustsFontForContentSizeCategory = true
        v.delegate = context.coordinator
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {
        context.coordinator.owner = self
        guard v.text != text else { return }
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 4
        v.attributedText = NSAttributedString(string: text, attributes: [.font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor(Theme.Palette.text), .paragraphStyle: p])
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let w = proposal.width, w > 0, w.isFinite else { return nil }
        return CGSize(width: w, height: uiView.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude)).height)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var owner: MarkableText
        init(_ o: MarkableText) { owner = o }

        func textViewDidChangeSelection(_ v: UITextView) {
            let t = (v.text as NSString).substring(with: v.selectedRange).trimmingCharacters(in: .whitespacesAndNewlines)
            guard t != owner.marked else { return }
            Task { @MainActor in self.owner.marked = t }
        }
    }
}

// MARK: - under a reply

/// Where a chat was split, and what was asked beside it: quiet lines under the reply.
struct SideLines: View {
    let spot: SideSpot
    let splits: [Conversation]
    /// the chat this one came from, when it was split off after this message
    let from: Conversation?
    let onSide: () -> Void
    let open: (UUID) -> Void
    @State private var notes = SideNotes.shared

    var body: some View {
        let n = notes.notes(spot.message).count
        if n > 0 || !splits.isEmpty || from != nil {
            VStack(alignment: .leading, spacing: 0) {
                if n > 0 { UnderLine(symbol: "text.bubble", text: n == 1 ? "1 question on the side" : "\(n) questions on the side", open: onSide) }
                ForEach(splits.prefix(4)) { c in UnderLine(symbol: "arrow.triangle.branch", text: next(c)) { open(c.id) } }
                if let from {
                    HStack(spacing: Theme.Space.m) {
                        Hairline()
                        Button { open(from.id) } label: {
                            Text("From “\(from.title)”").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1).layoutPriority(1)
                                .frame(minHeight: Theme.Size.iconButton)
                        }
                        .buttonStyle(.press)
                        Hairline()
                    }
                }
            }
        }
    }

    /// What the other way began with.
    private func next(_ c: Conversation) -> String {
        guard let at = c.messages.firstIndex(where: { $0.id == spot.message }), let q = c.messages[(at + 1)...].first(where: { $0.role == .user }) else { return "Another way" }
        return TitleMaker.plainTitle(q.text)
    }
}

/// A line under a reply that opens what belongs to it.
struct UnderLine: View {
    let symbol: String
    let text: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: Theme.Space.s) {
                Image(systemName: symbol).font(.system(size: 13)).frame(width: 18)
                Text(text).monospacedDigit().lineLimit(1)
                Image(systemName: "chevron.forward").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.Palette.textTertiary)
            }
            .font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
            .frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle())
        }
        .buttonStyle(.press)
    }
}
