/*
 * WordPanel.swift — tapping the words of a reply: which of them can be tapped and where they
 * are in the text, the panel over the ask box with what the model nearly wrote, and the line
 * under a reply that has more than one version.
 *
 * A word is a link of the app's own ("word:12"), like a source number and a doubted word, so
 * links, doubted words and the long press stay what they were. A word that could easily have
 * been another one has a dotted line.
 */

import SwiftUI
import HubKit

extension EnvironmentValues {
    /// The chat whose replies have words to tap (none in a companion's, a widget's or a profile's).
    @Entry var wordsOf: UUID? = nil
    /// The words of the reply around it, for its pieces of text.
    @Entry var tapWords: TapWords? = nil
    /// The page is this much further up as long as something lies over its lower part.
    @Entry var pageLift: CGFloat = 0
}

/// Where a reply's words are in each piece of text it's shown in, by block (-1: the short
/// answer on top) and by what's written there.
final class TapPlaces: Sendable {
    let words: ReplyWords
    let model: ModelRef
    let version: UUID
    private let places: [Int: [String: [ReplyWords.Place]]]

    init(_ text: String, _ scores: WordShelf.Reply, lead: String, rest: String) {
        let words = ReplyWords(text, tokens: scores.tokens)
        var finder = ReplyWords.Finder(words)
        var all: [Int: [String: [ReplyWords.Place]]] = [:]
        func add(_ piece: String, _ block: Int) {
            let found = finder.next(String(InlineMarkdown.attributed(piece).characters))
            // the same text twice in a block: which of the two is tapped can't be told
            all[block, default: [:]][piece] = all[block]?[piece] == nil ? found : []
        }
        if !lead.isEmpty { add(LeadText.words(lead), -1) }
        for (i, block) in Markdown.parse(rest).enumerated() {
            for piece in block.words { add(piece, i) }
        }
        self.words = words
        model = ModelRef(providerId: scores.provider, model: scores.model)
        version = scores.id
        places = all
    }

    func at(_ block: Int, _ piece: String) -> [ReplyWords.Place] { places[block]?[piece] ?? [] }
    func has(_ word: Int, _ block: Int) -> Bool { places[block]?.values.contains { $0.contains { $0.word == word } } ?? false }
}

struct TapWords: Equatable {
    let places: TapPlaces
    /// Only the words with a line: every word a link is too much for VoiceOver.
    var onlyOpen = false
    /// The word whose panel is open, if it's in this block.
    var picked: Int?
    var block = -1
    /// The colour of the text around it.
    var ink = Color.primary

    static func == (a: TapWords, b: TapWords) -> Bool {
        a.places === b.places && a.onlyOpen == b.onlyOpen && a.picked == b.picked && a.block == b.block && a.ink == b.ink
    }

    func at(_ block: Int) -> TapWords {
        var t = self
        t.block = block
        t.ink = block < 0 ? Theme.Palette.text : .primary
        if let p = picked, !places.has(p, block) { t.picked = nil }
        return t
    }

    func here(_ piece: String) -> [ReplyWords.Place] {
        let all = places.at(block, piece)
        return onlyOpen ? all.filter { $0.isOpen || $0.word == picked } : all
    }

    /// About how far down in this piece of text the picked word is, 0 to 1.
    func pickedPlace(_ piece: String) -> Double? {
        guard let picked, let p = places.at(block, piece).first(where: { $0.word == picked }) else { return nil }
        return Double(p.range.upperBound) / Double(max(1, piece.count, p.range.upperBound))
    }

    /// A run of text cut at its words, each a link. `marked`: nil for what's drawn like the rest,
    /// else whether its panel is open. `from`: the letters before this run.
    func bits(_ run: AttributedString, from: Int, _ here: [ReplyWords.Place]) -> [(text: AttributedString, marked: Bool?)] {
        let letters = run.characters, count = letters.count
        var out: [(text: AttributedString, marked: Bool?)] = []
        var at = 0, spot = letters.startIndex
        func cut(_ to: Int) -> AttributedString {
            let end = letters.index(spot, offsetBy: to - at)
            let bit = AttributedString(run[spot..<end])
            spot = end
            at = to
            return bit
        }
        for p in here {
            let a = max(p.range.lowerBound - from, at), b = min(p.range.upperBound - from, count)
            guard a < b else { continue }
            if a > at { out.append((text: cut(a), marked: nil)) }
            var word = cut(b)
            word.link = URL(string: "word:\(p.word)")
            let isPicked = p.word == picked
            word.swiftUI.foregroundColor = isPicked ? Theme.Palette.onProminent : ink
            out.append((text: word, marked: isPicked ? true : p.isOpen ? false : nil))
        }
        if at < count { out.append((text: cut(count), marked: nil)) }
        return out
    }
}

extension View {
    /// The words in this block of a reply, or in text of another colour.
    func tapWords(block: Int) -> some View {
        transformEnvironment(\.tapWords) { t in if let was = t { t = was.at(block) } }
    }
    func tapWords(ink: Color) -> some View {
        transformEnvironment(\.tapWords) { t in if t != nil { t?.ink = ink } }
    }
}

/// Behind the text with the picked word: says how far down the screen that is.
struct PickedSpot: View {
    let at: Double
    var body: some View {
        Color.clear.onGeometryChange(for: CGFloat.self) { [at] g in
            let f = g.frame(in: .global)
            return f.minY + f.height * at
        } action: { WordDesk.shared.stands(at: $0) }
    }
}

/// In the panel under a doubted word: opens the one with what else was likely there.
struct OtherWordsButton: View {
    let doubt: Doubt
    @Environment(\.tapWords) private var taps
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let word = taps?.places.words.word(of: doubt), let url = URL(string: "word:\(word)") {
            Button { openURL(url) } label: {
                HStack(spacing: Theme.Space.s + 2) {
                    Image(systemName: "arrow.triangle.branch").font(.system(size: 16))
                    Text("Other words").fontWeight(.medium)
                }
                .font(Theme.Typography.aside)
                .foregroundStyle(Theme.Palette.text)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .padding(.bottom, -Theme.Space.s)
        }
    }
}

/// Makes the words of a reply tappable. `lead` and `rest`: the reply as it's shown, in two parts.
struct WordTaps: ViewModifier {
    let reply: UUID
    /// nil: this text has none
    let version: UUID?
    let text: String, lead: String, rest: String
    let isWriting: Bool

    @Environment(\.wordsOf) private var chat
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityVoiceOverEnabled) private var speaks
    @Environment(\.accessibilityShowButtonShapes) private var outlined   // every link gets a line then
    @AppStorage(HubSettings.tapWordsKey) private var isOn = true
    @State private var places: TapPlaces?

    private struct Key: Equatable { var scores: WordShelf.Reply?; var text: String, lead: String, rest: String }

    func body(content: Content) -> some View {
        let scores = isOn && !isWriting ? chat.flatMap { c in version.flatMap { WordBook.shared.reply($0, in: c) } } : nil
        let there = scores == nil ? nil : places.flatMap { $0.version == version ? $0 : nil }
        content
            .environment(\.tapWords, there.map { TapWords(places: $0, onlyOpen: speaks || outlined, picked: WordDesk.shared.word(in: version)).at(-1) })
            .environment(\.openURL, OpenURLAction { url in
                guard url.scheme == "word" else { openURL(url); return .handled }
                if let there, let chat, let n = Int(url.absoluteString.dropFirst(5)) {
                    WordDesk.shared.tap(n, of: there.words, reply: reply, version: there.version, chat: chat, model: there.model)
                }
                return .handled
            })
            .task(id: Key(scores: scores, text: text, lead: lead, rest: rest)) {
                guard let scores else { return }
                let text = text, lead = lead, rest = rest
                let made = await Task.detached(priority: .userInitiated) { TapPlaces(text, scores, lead: lead, rest: rest) }.value
                if !Task.isCancelled { places = made }
            }
    }
}

/// On the page of a chat: whose words they are, and what ends the panel.
struct WordPlace: ViewModifier {
    let chat: UUID
    let isOn: Bool
    private var desk: WordDesk { .shared }

    func body(content: Content) -> some View {
        content
            .environment(\.pageLift, desk.open?.chat == chat ? desk.lift : 0)
            .environment(\.wordsOf, isOn ? chat : nil)
            .onChange(of: HubServices.shared.runner.isRunning) { _, on in if on { desk.close() } }
            .onDisappear { if desk.open?.chat == chat { desk.close() } }
    }
}

// MARK: - the panel

/// What the model nearly wrote in a word's place, and how likely each was.
struct WordPanel: View {
    let open: WordDesk.Open
    private var desk: WordDesk { .shared }
    @ScaledMetric(relativeTo: .body) private var name: CGFloat = 104
    @ScaledMetric(relativeTo: .subheadline) private var share: CGFloat = 42

    /// For the ask box of a chat.
    @MainActor static func over(_ chat: UUID) -> AnyView? {
        WordDesk.shared.open.flatMap { $0.chat == chat ? AnyView(WordPanel(open: $0)) : nil }
    }

    var body: some View {
        let o = open.other, shares = o.options.map { Self.whole($0.share) }, rest = max(0, 100 - shares.reduce(0, +))
        VStack(spacing: 0) {
            HStack(spacing: Theme.Space.s) {
                Text(Self.title(o)).font(Theme.Typography.body.weight(.semibold)).foregroundStyle(Theme.Palette.text)
                    .lineLimit(1).truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                Button { desk.close() } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.Palette.text)
                        .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityLabel("Close")
            }
            .padding(.leading, Theme.Space.askBox)
            ForEach(Array(zip(o.options, shares)), id: \.0.id) { option, much in row(option, much) }
            if rest > 0 {
                HStack {
                    Text("Anything else")
                    Spacer(minLength: Theme.Space.m)
                    Text("\(rest)%").monospacedDigit()
                }
                .font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                .padding(.horizontal, Theme.Space.askBox)
                .frame(minHeight: 40)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, Theme.Space.s + 2).padding(.top, Theme.Space.s + 2).padding(.bottom, Theme.Space.askBox)
        .glassPane(Theme.Radius.askBox)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { desk.close() }
    }

    /// About its height.
    static func height(_ o: OtherWords) -> CGFloat {
        CGFloat(o.options.count) * Theme.Size.paneRow + Theme.Size.iconButton + 40 + Theme.Space.xxl
    }

    private static func title(_ o: OtherWords) -> String {
        if o.lead.isEmpty { return o.isFirst ? "First word" : "…" }
        return o.lead + (o.head.isEmpty ? " …" : "…")
    }

    private static func whole(_ share: Double) -> Int { Int((share * 100).rounded()) }

    private func row(_ o: OtherWords.Option, _ much: Int) -> some View {
        Button { desk.pick(o) } label: {
            HStack(spacing: Theme.Space.askBox) {
                Text(o.name).font(Theme.Typography.body.weight(o.isCurrent ? .semibold : .regular)).foregroundStyle(Theme.Palette.text)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .contentTransition(.opacity)
                    .frame(width: name, alignment: .leading)
                Pill().fill(Theme.Palette.surfaceStrong)
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Pill().fill(o.isCurrent ? Theme.Palette.text : Theme.Palette.textTertiary).frame(width: g.size.width * min(1, o.share))
                        }
                    }
                    .clipShape(Pill())
                    .frame(height: 6)
                Text(much > 0 ? "\(much)%" : "<1%").font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: share, alignment: .trailing)
            }
            .padding(.horizontal, Theme.Space.askBox)
            .frame(minHeight: Theme.Size.paneRow)
            .background { if o.isCurrent { RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.Palette.selected) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .disabled(!o.isCurrent && !desk.canGo)
        .accessibilityLabel(o.name)
        .accessibilityValue("\(much)%")
        .accessibilityAddTraits(o.isCurrent ? .isSelected : [])
    }
}

// MARK: - the versions of a reply

/// "‹ 2 / 2 ›" under a reply that went another way.
struct WaysLine: View {
    let message: Message
    @Environment(\.wordsOf) private var chat

    var body: some View {
        if let w = message.ways, w.count > 1, let chat {
            HStack(spacing: 0) {
                step("chevron.left", "Earlier reply", chat, back: true, isThere: w.place > 1)
                Text("\(w.place) / \(w.count)").font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
                    .contentTransition(.numericText())
                    .accessibilityLabel("Reply \(w.place) of \(w.count)")
                step("chevron.right", "Later reply", chat, back: false, isThere: w.place < w.count)
            }
            .padding(.leading, -13).padding(.top, -Theme.Space.m)   // the icon lines up with the text, like the ones under it
        }
    }

    private func step(_ symbol: String, _ label: String, _ chat: UUID, back: Bool, isThere: Bool) -> some View {
        Button { WordDesk.shared.turn(message.id, in: chat, back: back) } label: {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.Palette.text)
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .disabled(!isThere || HubServices.shared.runner.isRunning)
        .accessibilityLabel(label)
    }
}
