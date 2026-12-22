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
    var onPreview: ((String, String) -> Void)? = nil   // (language, code)

    /// Finished replies aren't parsed again while another one streams (use `.equatable()`).
    nonisolated static func == (a: MarkdownView, b: MarkdownView) -> Bool { a.text == b.text && a.streaming == b.streaming }

    var body: some View {
        let blocks = Markdown.parse(text)
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { i, block in
                BlockView(block: block, fading: streaming && i == blocks.count - 1, onPreview: onPreview)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A run of text with its links, citations as small number chips, and (while it streams)
/// its last few letters fading in.
private struct InlineText: View {
    let source: String
    var fading = false

    var body: some View {
        let (text, cites) = InlineMarkdown.text(source)
        if cites || fading {
            text.textRenderer(InlineRenderer(tail: fading ? 16 : 0))
        } else {
            text
        }
    }
}

/// Marks a citation's number, so the renderer can put a chip behind it.
private struct CiteAttribute: TextAttribute {}

private struct InlineRenderer: TextRenderer {
    /// how many of the last letters are still fading in
    var tail: Int

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        var left = 0
        if tail > 0 { for line in layout { for run in line { left += run.count } } }
        for line in layout {
            for run in line {
                if run[CiteAttribute.self] != nil {
                    let r = run.typographicBounds.rect
                    let w = max(17, r.width - 2)
                    let chip = CGRect(x: r.midX - w / 2, y: r.midY - 9, width: w, height: 18)
                    ctx.fill(Path(roundedRect: chip, cornerRadius: 9), with: .color(Theme.Palette.surfaceStrong))
                }
                if tail > 0, left <= tail + run.count {
                    for glyph in run {
                        var c = ctx
                        c.opacity = min(1, Double(left) / Double(tail))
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
}

enum InlineMarkdown {
    static func attributed(_ s: String) -> AttributedString {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                           failurePolicy: .returnPartiallyParsedIfPossible)
        // \( … \) and $…$ math has no renderer here; show it as code.
        return (try? AttributedString(markdown: s, options: opts)) ?? AttributedString(s)
    }

    /// The text, and whether it has citations: "[1]" linked to its source
    /// (ChatSources.linkCitations) becomes a small "1" marked for the renderer.
    static func text(_ s: String) -> (Text, Bool) {
        let whole = attributed(s)
        guard s.contains("[[") else { return (Text(whole), false) }
        var parts: [Text] = []
        var plain = AttributedString()
        var found = false
        for run in whole.runs {
            let piece = AttributedString(whole[run.range])
            let words = String(piece.characters)
            if let link = run.link, words.hasPrefix("["), words.hasSuffix("]"), let n = Int(words.dropFirst().dropLast()) {
                if !plain.characters.isEmpty { parts.append(Text(plain)); plain = AttributedString() }
                // no-break spaces: room for the chip, never split from its number
                var cite = AttributedString("\u{A0}\u{A0}\(n)\u{A0}\u{A0}")
                cite.link = link
                cite.swiftUI.font = Font.caption.weight(.semibold)
                cite.swiftUI.foregroundColor = Theme.Palette.text
                cite.swiftUI.baselineOffset = 1.5
                parts.append(Text(cite).customAttribute(CiteAttribute()))
                found = true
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

    var body: some View {
        switch block {
        case .heading(let level, let text):
            Text(InlineMarkdown.attributed(text))
                .font(level <= 2 ? Theme.Typography.title : .headline)
                .padding(.top, level <= 2 ? Theme.Space.s : Theme.Space.xxs)
        case .paragraph(let text):
            InlineText(source: text, fading: fading)
                .lineSpacing(Theme.Space.line)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .code(let lang, let code, let closed):
            CodeBlockView(language: lang, code: code, closed: closed, onPreview: onPreview)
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
                        InlineText(source: item.text, fading: fading && i == items.count - 1)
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
            }
        case .table(let header, let aligns, let rows):
            TableBlockView(header: header, alignments: aligns, rows: rows)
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
                    Button { onPreview(language, code) } label: { Label("Preview", systemImage: "play.rectangle") }
                        .font(.caption.bold())
                }
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .font(.caption)
            }
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, Theme.Space.l).padding(.top, Theme.Space.m)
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

private struct TableBlockView: View {
    let header: [String]
    let alignments: [TableAlignment]
    let rows: [[String]]

    func align(_ i: Int) -> Alignment {
        switch alignments.indices.contains(i) ? alignments[i] : .leading {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    ForEach(Array(header.enumerated()), id: \.offset) { i, h in
                        Text(InlineMarkdown.attributed(h)).bold().gridColumnAlignment(HorizontalAlignment(align(i)))
                    }
                }
                Divider()
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(InlineMarkdown.attributed(cell)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(Theme.Space.l)
        }
        .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
}

private extension HorizontalAlignment {
    init(_ a: Alignment) {
        switch a {
        case .center: self = .center
        case .trailing: self = .trailing
        default: self = .leading
        }
    }
}
