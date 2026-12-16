/*
 * MarkdownView.swift — renders a chat reply: headings, lists, code blocks with copy
 * and live preview, tables, quotes. Inline markup goes through AttributedString.
 */

import SwiftUI
import HubKit

struct MarkdownView: View {
    let text: String
    var onPreview: ((String, String) -> Void)? = nil   // (language, code)

    var body: some View {
        let blocks = Markdown.parse(text)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                BlockView(block: block, onPreview: onPreview)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum InlineMarkdown {
    static func attributed(_ s: String) -> AttributedString {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                           failurePolicy: .returnPartiallyParsedIfPossible)
        // \( … \) and $…$ math has no renderer here; show it as code.
        return (try? AttributedString(markdown: s, options: opts)) ?? AttributedString(s)
    }
}

private struct BlockView: View {
    let block: MarkdownBlock
    let onPreview: ((String, String) -> Void)?

    var body: some View {
        switch block {
        case .heading(let level, let text):
            Text(InlineMarkdown.attributed(text))
                .font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .padding(.top, level <= 2 ? 4 : 2)
        case .paragraph(let text):
            Text(InlineMarkdown.attributed(text))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .code(let lang, let code, let closed):
            CodeBlockView(language: lang, code: code, closed: closed, onPreview: onPreview)
        case .list(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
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
                        .frame(minWidth: 14, alignment: .trailing)
                        Text(InlineMarkdown.attributed(item.text))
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
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.secondary.opacity(0.12))
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code.isEmpty ? " " : code)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(10)
            }
        }
        .background(Color.secondary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.15)))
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
            .padding(10)
        }
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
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
