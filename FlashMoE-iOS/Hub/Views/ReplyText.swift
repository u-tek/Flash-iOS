/*
 * ReplyText.swift — a reply as it's read, the same in chats and answers: the short answer
 * first in large type, then the rest. Source numbers and words the model wasn't sure of are
 * links of the app's own (ReplyMarkup): a number opens its source, a doubted word opens a
 * small panel under its paragraph.
 *
 * Folded (or pinched) it shows the short answer and one paragraph, with More for the rest.
 */

import SwiftUI
import HubKit

/// A source number that was tapped.
struct SourceStop: Identifiable, Hashable {
    /// the reply it's in, and which of its numbers it is
    let reply: UUID
    let cite: Int
    let source: AnswerSource
    /// the sentence it stands behind
    let claim: String
    var id: String { "\(reply)-\(cite)" }

    /// The page, opened at the words that back the claim when they're known.
    var link: URL? {
        guard let url = URL(string: source.url) else { return nil }
        guard let quote = source.quote, url.scheme?.hasPrefix("http") == true, url.fragment == nil else { return url }
        // first and last words only: what's between may be split up in the page
        let words = quote.split(whereSeparator: \.isWhitespace).map(String.init)
        var ok = CharacterSet.alphanumerics
        ok.insert(charactersIn: ".'")
        func part(_ w: ArraySlice<String>) -> String { w.joined(separator: " ").addingPercentEncoding(withAllowedCharacters: ok) ?? "" }
        let text = words.count > 9 ? part(words.prefix(4)) + "," + part(words.suffix(4)) : part(words[...])
        return URL(string: source.url + "#:~:text=" + text) ?? url
    }
}

extension EnvironmentValues {
    /// Replies show their short version (the Duo's cover, or pinched together).
    @Entry var briefReplies = false
    /// The Duo's cover: the clock and the buttons are in a column on the right.
    @Entry var isCover = false
    /// There's room for a column of sources beside the page (the Duo unfolded).
    @Entry var roomForSources = false
    /// The number whose source is open beside the reply.
    @Entry var openCite: Int? = nil
}

/// Under the short version of a reply: shows the rest.
struct MoreButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.s) {
                Text("More")
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
            }
            .font(Theme.Typography.body.weight(.medium))
            .foregroundStyle(Theme.Palette.textSecondary)
            .frame(minHeight: Theme.Size.iconButton)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .padding(.top, -Theme.Space.m)
    }
}

struct ReplyText: View {
    let id: UUID
    let text: String
    /// the question, when this is the answer to it (nil: no short answer in large type)
    var asked: String?
    var sources: [AnswerSource] = []
    var doubts: [Doubt] = []
    var streaming = false
    var openStop: SourceStop? = nil
    var onPreview: ((String, String) -> Void)? = nil
    var onCite: (SourceStop) -> Void = { _ in }
    /// a doubt was checked and holds
    var onSettled: (Int) -> Void = { _ in }
    /// which version of a chat's reply it is, when its words can be tapped (WordPanel)
    var version: UUID? = nil

    @Environment(\.briefReplies) private var brief
    @Environment(\.openURL) private var openURL
    @AppStorage(DoubtDesk.key) private var showsDoubt = true
    @State private var desk = DoubtDesk()
    @State private var expanded = false

    var body: some View {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = asked == nil ? (lead: "", rest: words) : AnswerShape.headline(words, asked: asked, writing: streaming)
        let short = brief && !expanded ? AnswerShape.brief(parts.rest, saving: streaming ? 1 : 280, alone: parts.lead.isEmpty) : nil
        let known = Set(sources.map(\.id))
        let marks = ReplyMarkup.share(showsDoubt ? doubts.map { $0.settled == true ? nil : $0 } : [], lead: parts.lead, rest: parts.rest)
        let lead = ReplyMarkup.link(parts.lead, known: known, doubts: marks.lead)
        let rest = ReplyMarkup.link(short ?? parts.rest, known: known, doubts: marks.rest, firstCite: lead.cites.count)
        let doubted = doubts.isEmpty ? nil : desk

        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if !lead.text.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    LeadText(source: lead.text, fading: streaming && parts.rest.isEmpty)
                    DoubtSlot(desk: doubted, text: [lead.text])
                }
            }
            if !rest.text.isEmpty {
                MarkdownView(text: rest.text, streaming: streaming && short == nil, desk: doubted, reply: id, onPreview: onPreview).equatable()
            }
            if short != nil {
                MoreButton { withAnimation(Theme.Motion.page) { expanded = true } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(WordTaps(reply: id, version: version, text: text, lead: lead.text, rest: rest.text, isWriting: streaming))
        .environment(\.openCite, openStop?.reply == id ? openStop?.cite : nil)
        .environment(\.openURL, OpenURLAction { url in
            let number = Int(url.absoluteString.split(separator: ":").last ?? "")
            switch url.scheme {
            case "cite":
                let cites = lead.cites + rest.cites
                if let k = number, cites.indices.contains(k), let s = sources.first(where: { $0.id == cites[k].number }) {
                    onCite(SourceStop(reply: id, cite: k, source: s, claim: cites[k].claim))
                }
            case "doubt":
                withAnimation(Theme.Motion.quick) { desk.open = desk.open == number ? nil : number }
            default: openURL(url)
            }
            return .handled
        })
        .animation(Theme.Motion.page, value: brief)
        .onChange(of: doubts, initial: true) { _, d in desk.doubts = d }
        .onChange(of: brief) { _, on in if !on { expanded = false } }
        .onAppear {
            desk.onSettled = onSettled
            if UIDemo.isOn { desk.open = UIDemo.openDoubt }
        }
    }

    /// Whether the short version leaves something out.
    static func isCut(_ text: String, asked: String?, brief: Bool) -> Bool {
        guard brief else { return false }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = asked == nil ? (lead: "", rest: words) : AnswerShape.headline(words, asked: asked)
        return AnswerShape.brief(parts.rest, alone: parts.lead.isEmpty) != nil
    }
}
