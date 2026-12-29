/*
 * LiveWindow.swift — a window on what the model is writing: its thinking, a site's code, a
 * file. The newest line stays in sight until you scroll up.
 */

import SwiftUI
import HubKit

/// The window on what's being written now.
struct LiveWindow: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.15)) { _ in
            let now = LiveWork.now.shown
            LiveLines(text: now.text, isCode: now.isCode)
        }
    }
}

struct LiveLines: View {
    let text: String
    let isCode: Bool
    /// off once you scroll up, on again at the end
    @State private var follows = true

    var body: some View {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(lines.indices, id: \.self) { i in
                    line(lines[i], isLast: i == lines.count - 1)
                        .font(isCode ? Theme.Typography.code : Theme.Typography.line)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(Theme.Space.m)
        }
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(follows ? .bottom : .top, for: .sizeChanges)
        .onScrollPhaseChange { _, phase, context in
            if phase == .idle {
                let g = context.geometry
                follows = g.contentOffset.y + g.containerSize.height > g.contentSize.height - 40
            } else if phase == .interacting { follows = false }
        }
        .frame(height: 240)
        .background(Theme.Palette.surfaceSubtle)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isCode ? "What it's writing" : "What it's thinking")
        .accessibilityValue(String(text.suffix(300)))
    }
}

extension LiveLines {
    @ViewBuilder
    fileprivate func line(_ s: Substring, isLast: Bool) -> some View {
        let t = Text(s.isEmpty ? " " : String(s))
        if isLast { FlowingText(text: t, letters: text.count) } else { t }
    }
}

/// The arrow beside words that open something under them.
struct OpensMark: View {
    let isOpen: Bool
    var body: some View {
        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
            .rotationEffect(.degrees(isOpen ? 180 : 0))
            .foregroundStyle(Theme.Palette.textSecondary)
    }
}

/// A file (or another long call) the model is writing, at the end of its reply: tap to read along.
struct LiveCallRow: View {
    @State private var work = LiveWork.shared

    var body: some View {
        if case .call(let file)? = work.doing {
            VStack(alignment: .leading, spacing: 6) {
                Button { work.toggle() } label: {
                    HStack(spacing: Theme.Space.s) {
                        ProgressView().controlSize(.mini).frame(width: 18)
                        Text(file.map { "Writing " + ($0.split(separator: "/").last.map(String.init) ?? $0) } ?? "Writing").lineLimit(1)
                        OpensMark(isOpen: work.isOpen)
                        Spacer(minLength: 0)
                    }
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .frame(minHeight: Theme.Size.iconButton)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityHint(work.isOpen ? "Hides what it's writing" : "Shows what it's writing")
                if work.isOpen { LiveWindow().transition(.opacity) }
            }
            .transition(.opacity)
        }
    }
}
