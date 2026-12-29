/*
 * MarkdownView.swift — renders a chat reply: headings, lists, code blocks with copy
 * and live preview, tables, quotes. Inline markup goes through AttributedString.
 */

import SwiftUI
import HubKit

struct MarkdownView: View, Equatable {
    let text: String
    /// words are still arriving: the newest ones fade in
    var streaming = false
    /// what's known about the words the model wasn't sure of (links to "doubt:0" in the text)
    var desk: DoubtDesk? = nil
    /// the reply it is, when its place is kept while it's read
    var reply: UUID? = nil
    var onPreview: ((String, String) -> Void)? = nil   // (language, code)

    @State private var reader = Markdown.Reader()

    /// Finished replies aren't parsed again while another one streams (use `.equatable()`).
    nonisolated static func == (a: MarkdownView, b: MarkdownView) -> Bool { a.text == b.text && a.streaming == b.streaming && a.desk === b.desk }

    var body: some View {
        let blocks = reader.parse(text)
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { i, block in
                let fading = streaming && i == blocks.count - 1
                Settled(key: Row(block: block, fading: fading, desk: desk.map { ObjectIdentifier($0) })) {
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        BlockView(block: block, fading: fading, onPreview: onPreview)
                        DoubtSlot(desk: desk, text: block.words)
                        QuoteSlot(text: block.words)
                    }
                }
                .equatable()
                .tapWords(block: i)
                .modifier(NotesPlace(reply: reply, block: i))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private struct Row: Equatable, Sendable { var block: MarkdownBlock; var fading: Bool; var desk: ObjectIdentifier? }
}

/// Draws what's in it again only when `key` changes, whatever happens around it (use
/// `.equatable()`). What it reads from the environment or a shared object still counts.
struct Settled<Key: Equatable & Sendable, Content: View>: View, Equatable {
    let key: Key
    @ViewBuilder let content: () -> Content

    var body: some View { content() }

    nonisolated static func == (a: Settled, b: Settled) -> Bool { a.key == b.key }
}

/// A run of text with its links, citations as small number chips, and (while it streams)
/// its last few letters rising in, at the pace the model writes.
struct InlineText: View, Equatable {
    let source: String
    var fading = false
    /// 0...1: how much of it has come, when it comes in letter by letter
    var part: Double?
    @Environment(\.openCite) private var openCite
    @Environment(\.tapWords) private var taps
    /// it was written while you looked: its last letters still come in after its last word
    @State private var flows = false

    nonisolated static func == (a: InlineText, b: InlineText) -> Bool { a.source == b.source && a.fading == b.fading && a.part == b.part }

    var body: some View {
        let (text, marked) = InlineMarkdown.text(source, open: openCite, taps: fading ? nil : taps)
        Group {
            if fading || flows {
                FlowingText(text: text, letters: source.count, isWritten: !fading).onAppear { flows = true }
            } else if marked || part != nil {
                text.textRenderer(InlineRenderer(part: part ?? 1))
            } else {
                text
            }
        }
        .background { if let at = taps?.pickedPlace(source) { PickedSpot(at: at) } }
    }
}

/// Text that's being written: its last letters rise in, at the pace the model writes. Drawn
/// thirty times a second and not at the screen's full rate, since the model needs the
/// graphics chip too, and not at all when nothing is on its way.
struct FlowingText: View {
    let text: Text
    /// how many there are by now (`text` may be only the end of it)
    let letters: Int
    var isWritten = false
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var pace = LetterPace()
    @State private var now = 0.0

    private struct Step: Equatable { var letters: Int; var isWritten: Bool }

    private static var clock: Double { ProcessInfo.processInfo.systemUptime }

    var body: some View {
        let step = Step(letters: letters, isWritten: isWritten)
        text.textRenderer(InlineRenderer(waiting: still ? 0 : pace.waiting(letters, at: now), tail: still ? 0 : pace.tail(at: now)))
            .onChange(of: step, initial: true) { _, s in
                let t = Self.clock
                if s.isWritten { pace.ended(s.letters, at: t) } else { pace.arrived(s.letters, at: t) }
                now = t
            }
            .task(id: step) {
                while !still, !Task.isCancelled, now < pace.ends {
                    try? await Task.sleep(for: .milliseconds(33))
                    if !Task.isCancelled { now = Self.clock }
                }
            }
    }
}

/// Marks a citation's number, so the renderer can put a chip behind it.
private struct CiteAttribute: TextAttribute { var isOpen = false }
/// Words the model wasn't sure of: a dotted line goes under them.
private struct DoubtAttribute: TextAttribute {}
/// A word that could easily have been another one, and the one whose panel is open.
private struct WordAttribute: TextAttribute { var isPicked = false }

private struct InlineRenderer: TextRenderer {
    /// how many of the last letters haven't come in yet, and how many before them are still faint
    var waiting = 0.0
    var tail = 0.0
    var part = 1.0
    var animatableData: Double { get { part } set { part = newValue } }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        var left = 0
        let soft = max(tail, 0.01)
        let comes = waiting > 0 || tail > 0
        if comes || part < 1 { for line in layout { for run in line { left += run.count } } }
        if part < 1 { return come(layout, left, &ctx) }
        for line in layout {
            for run in line {
                if let cite = run[CiteAttribute.self] {
                    let r = run.typographicBounds.rect
                    let w = max(17, r.width - 2)
                    let chip = CGRect(x: r.midX - w / 2, y: r.midY - 9, width: w, height: 18)
                    ctx.fill(Path(roundedRect: chip, cornerRadius: 9), with: .color(cite.isOpen ? Theme.Palette.prominent : Theme.Palette.surfaceStrong))
                }
                if run[DoubtAttribute.self] != nil { dots(run.typographicBounds.rect, run.typographicBounds.origin.y, Theme.Palette.doubt, ctx) }
                if let word = run[WordAttribute.self] {
                    let b = run.typographicBounds
                    if word.isPicked {
                        ctx.fill(Path(roundedRect: b.rect.insetBy(dx: -3, dy: -1), cornerRadius: 6), with: .color(Theme.Palette.prominent))
                    } else { dots(b.rect, b.origin.y, Theme.Palette.text.opacity(0.6), ctx) }
                }
                if comes, Double(left - run.count) < waiting + tail {
                    for glyph in run {
                        var c = ctx
                        let there = min(1, max(0, (Double(left) - waiting) / soft))
                        c.opacity = there
                        c.translateBy(x: 0, y: (1 - there) * (1 - there) * 7)
                        c.draw(glyph)
                        left -= 1
                    }
                } else {
                    ctx.draw(run)
                    left -= run.count
                }
            }
        }
    }

    /// `base`: what the letters stand on.
    private func dots(_ word: CGRect, _ base: CGFloat, _ color: Color, _ ctx: GraphicsContext) {
        var line = Path()
        line.move(to: CGPoint(x: word.minX + 1, y: base + 5))
        line.addLine(to: CGPoint(x: word.maxX - 1, y: base + 5))
        ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.01, 4.5]))
    }

    /// One letter after the other. The chips behind numbers come with the end.
    private func come(_ layout: Text.Layout, _ all: Int, _ ctx: inout GraphicsContext) {
        var i = 0
        for line in layout {
            for run in line {
                for glyph in run {
                    let there = Moments.letter(i, of: all, part: part)
                    i += 1
                    guard there > 0 else { continue }
                    var c = ctx
                    c.opacity = there
                    c.translateBy(x: 0, y: (1 - there) * (1 - there) * 7)
                    c.draw(glyph)
                }
            }
        }
    }
}

enum InlineMarkdown {
    static func attributed(_ s: String) -> AttributedString {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                           failurePolicy: .returnPartiallyParsedIfPossible)
        // \( … \) and $…$ math has no renderer here; show it as code.
        return (try? AttributedString(markdown: s, options: opts)) ?? AttributedString(s)
    }

    /// The text, and whether something in it is marked for the renderer: "[1]" linked to its
    /// source becomes a small "1", and words linked to "doubt:0" get their dotted line
    /// (ReplyMarkup.link makes both).
    /// `open`: the number whose source is shown beside the text.
    /// `taps`: the words of it that can be tapped are links too ("word:12").
    static func text(_ s: String, open: Int? = nil, taps: TapWords? = nil) -> (Text, Bool) {
        let whole = attributed(s), places = taps?.here(s) ?? []
        guard s.contains("[[") || s.contains("](doubt:") || !places.isEmpty else { return (Text(whole), false) }
        var parts: [Text] = []
        var plain = AttributedString()
        var found = false, afterCite = false
        var passed = 0   // letters before this run
        for run in whole.runs {
            let piece = AttributedString(whole[run.range])
            let words = String(piece.characters)
            let from = passed
            passed += words.count
            if let link = run.link, words.hasPrefix("["), words.hasSuffix("]"), let n = Int(words.dropFirst().dropLast()) {
                // a line can end between two chips, but not inside one
                if plain.characters.isEmpty, afterCite { parts.append(Text("\u{200B}")) }
                if !plain.characters.isEmpty { parts.append(Text(plain)); plain = AttributedString() }
                afterCite = true
                // no-break spaces: room for the chip, never split from its number
                var cite = AttributedString("\u{A0}\u{A0}\(n)\u{A0}\u{A0}")
                cite.link = link
                cite.swiftUI.font = Font.caption.weight(.semibold)
                let isOpen = open != nil && link.absoluteString == "cite:\(open ?? 0)"
                cite.swiftUI.foregroundColor = isOpen ? Theme.Palette.onProminent : Theme.Palette.text
                cite.swiftUI.baselineOffset = 1.5
                parts.append(Text(cite).customAttribute(CiteAttribute(isOpen: isOpen)))
                found = true
            } else if run.link?.scheme == "doubt" {
                if !plain.characters.isEmpty { parts.append(Text(plain)); plain = AttributedString() }
                var word = piece
                let isPicked = places.contains { $0.word == taps?.picked && $0.range.overlaps(from..<passed) }
                word.swiftUI.foregroundColor = isPicked ? Theme.Palette.onProminent : Theme.Palette.text
                if isPicked { parts.append(Text(word).customAttribute(WordAttribute(isPicked: true))) }
                else { parts.append(Text(word).customAttribute(DoubtAttribute())) }
                found = true; afterCite = false
            } else if let taps, run.link == nil, !places.isEmpty {
                for bit in taps.bits(piece, from: from, places) {
                    guard let isPicked = bit.marked else { plain += bit.text; continue }
                    if !plain.characters.isEmpty { parts.append(Text(plain)); plain = AttributedString() }
                    parts.append(Text(bit.text).customAttribute(WordAttribute(isPicked: isPicked)))
                    found = true; afterCite = false
                }
            } else {
                plain += piece
            }
        }
        if !plain.characters.isEmpty { parts.append(Text(plain)) }
        guard var out = parts.first else { return (Text(whole), false) }
        for t in parts.dropFirst() { out = Text("\(out)\(t)") }
        return (out, found)
    }
}

private struct BlockView: View {
    let block: MarkdownBlock
    var fading = false
    let onPreview: ((String, String) -> Void)?
    @Environment(\.isAfterDark) private var isAfterDark   // words only: what draws stays code

    var body: some View {
        switch block {
        case .heading(let level, let text):
            InlineText(source: text)
                .font(level <= 2 ? Theme.Typography.title : .headline)
                .padding(.top, level <= 2 ? Theme.Space.s : Theme.Space.xxs)
        case .paragraph(let text):
            InlineText(source: text, fading: fading)
                .lineSpacing(Theme.Space.line)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .code(let lang, let code, let closed) where !isAfterDark && InReply.form(lang, code) != nil:
            DrawnBlock(language: lang, code: code, closed: closed, onPreview: onPreview)
        case .code(let lang, let code, let closed) where !isAfterDark && TouchCard.isCard(lang) && (!closed || TouchCard(code) != nil):
            if closed, let card = TouchCard(code) { TouchCardView(card: card, code: code).transition(.opacity) }
            else { StatusLine(text: "Drawing", color: Theme.Glows.writing.a) }
        case .code(let lang, let code, let closed):
            CodeBlockView(language: lang, code: code, closed: closed, onPreview: isAfterDark ? nil : onPreview)
        case .list(let items):
            VStack(alignment: .leading, spacing: Theme.Space.s + 2) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                        Group {
                            if let checked = item.checked {
                                Image(systemName: checked ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(checked ? Theme.Palette.accent : .secondary)
                            } else if let n = item.number {
                                Text("\(n).").monospacedDigit()
                            } else {
                                Text(item.depth == 0 ? "•" : "◦")
                            }
                        }
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 12, alignment: .leading)
                        InlineText(source: item.text, fading: fading && i == items.count - 1).equatable()
                            .lineSpacing(Theme.Space.line)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(item.depth) * 18)
                }
            }
        case .quote(let inner):
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.secondary.opacity(0.4)).frame(width: 3)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(inner.enumerated()), id: \.offset) { _, b in BlockView(block: b, onPreview: onPreview) }
                }
                .foregroundStyle(.secondary)
                .tapWords(ink: .secondary)
            }
        case .table(let header, let aligns, let rows):
            if !fading, let bars = BarFigure(header: header, rows: rows) { BarChart(figure: bars) }
            else { FactTable(header: header, alignments: aligns, rows: rows) }
        case .math(let tex):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(tex).font(.system(.body, design: .serif)).italic().padding(8)
            }
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        case .rule:
            Divider().padding(.vertical, 4)
        }
    }
}

struct CodeBlockView: View {
    let language: String
    let code: String
    let closed: Bool
    let onPreview: ((String, String) -> Void)?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(language.isEmpty ? "code" : language).font(.caption.monospaced()).foregroundStyle(.secondary)
                Spacer()
                if Markdown.isPreviewable(language: language), closed, let onPreview {
                    Button { onPreview(language, code) } label: { Label("Preview", systemImage: "play.rectangle").frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle()) }
                        .font(.caption.bold())
                }
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle())
                }
                .font(.caption)
            }
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, Theme.Space.l).padding(.bottom, -Theme.Space.m)
            .foregroundStyle(Theme.Palette.textSecondary)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code.isEmpty ? " " : code)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(Theme.Space.l)
            }
        }
        .background(Theme.Palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
}
