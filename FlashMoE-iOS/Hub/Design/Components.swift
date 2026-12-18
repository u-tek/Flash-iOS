/*
 * Components.swift — small shared pieces of UI, styled from Theme.
 * Screens use these instead of styling things themselves, so a restyle
 * happens here.
 */

import SwiftUI
import HubKit

extension View {
    /// A rounded panel behind content (cards, notices, source tiles).
    func card(_ fill: Color = Theme.Palette.surface, radius: CGFloat = Theme.Radius.card,
              padding: CGFloat = Theme.Space.m) -> some View {
        self.padding(padding).background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// The bubble around a message you sent (style from Settings → Appearance).
    func userBubble() -> some View {
        modifier(UserBubbleStyle())
    }

    /// A text field in the composer style.
    func fieldStyle() -> some View {
        self.padding(.horizontal, Theme.Space.l).padding(.vertical, 9)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
    }

    /// The page colour behind a screen (lists and forms drop their own grey).
    func screenBackground() -> some View {
        self.scrollContentBackground(.hidden)
            .background(Theme.Palette.background.ignoresSafeArea())
    }

    /// The raised, rounded box the question is typed in.
    func askBox() -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.askBox, style: .continuous)
        return self.padding(.horizontal, Theme.Space.l).padding(.top, Theme.Space.l).padding(.bottom, Theme.Space.m)
            .background(Theme.Palette.elevated, in: shape)
            .overlay(shape.strokeBorder(Theme.Palette.hairline, lineWidth: 1))
            .shadow(color: Theme.Shadow.askBox, radius: Theme.Shadow.askBoxRadius, y: 2)
    }

    /// The page colour fading in behind the ask box, so text scrolling under it doesn't show.
    func askBarBackdrop() -> some View {
        self.background {
            LinearGradient(stops: [.init(color: Theme.Palette.background.opacity(0), location: 0),
                                   .init(color: Theme.Palette.background, location: 0.3)],
                           startPoint: .top, endPoint: .bottom)
                .padding(.top, -Theme.Space.xl)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
    }

    /// A row of the Library / a list on the page colour.
    func pageRow() -> some View {
        self.listRowBackground(Theme.Palette.background)
            .listRowSeparatorTint(Theme.Palette.hairline)
    }

    /// Keeps text a comfortable width on wide screens (unfolded, iPad).
    func readableWidth() -> some View {
        self.frame(maxWidth: Theme.Size.readableWidth).frame(maxWidth: .infinity)
    }
}

/// A thin line between sections.
struct Hairline: View {
    var body: some View { Rectangle().fill(Theme.Palette.hairline).frame(height: 1) }
}

/// "Sources", "Answer", "Related": the small title over a part of an answer.
struct SectionLabel: View {
    let title: String
    let symbol: String
    var trailing: String? = nil
    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Image(systemName: symbol).foregroundStyle(Theme.Palette.accent)
            Text(title).foregroundStyle(Theme.Palette.text)
            if let trailing { Text(trailing).foregroundStyle(Theme.Palette.textTertiary) }
            Spacer(minLength: 0)
        }
        .font(Theme.Typography.section)
    }
}

/// A site's icon (or a book for the offline library).
struct Favicon: View {
    let domain: String
    var offline = false
    var body: some View {
        Group {
            if offline {
                Image(systemName: "books.vertical").resizable().scaledToFit().foregroundStyle(Theme.Palette.textSecondary)
            } else {
                AsyncImage(url: URL(string: "https://icons.duckduckgo.com/ip3/\(domain).ico")) { img in
                    img.resizable().scaledToFit()
                } placeholder: {
                    Image(systemName: "globe").resizable().scaledToFit().foregroundStyle(Theme.Palette.textTertiary)
                }
            }
        }
        .frame(width: Theme.Size.favicon, height: Theme.Size.favicon)
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }
}

/// One source of an answer: its title, site and number.
struct SourceCard: View {
    let source: AnswerSource
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(source.title).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.text)
                .lineLimit(2).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            HStack(spacing: Theme.Space.xs) {
                Favicon(domain: source.domain, offline: source.isOffline)
                Text(source.domain).lineLimit(1)
                Spacer(minLength: 0)
                Text("\(source.id)").monospacedDigit()
            }
            .font(Theme.Typography.tiny)
            .foregroundStyle(Theme.Palette.textSecondary)
        }
        .frame(width: Theme.Size.sourceCard.width, height: Theme.Size.sourceCard.height, alignment: .topLeading)
        .card(Theme.Palette.surfaceSubtle, radius: Theme.Radius.card)
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.Palette.hairline))
    }
}

/// The sources of an answer, side by side, with a label.
struct SourcesSection: View {
    let sources: [AnswerSource]
    let onOpen: (URL) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            SectionLabel(title: "Sources", symbol: "square.stack.3d.up", trailing: "\(sources.count)")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Space.s) {
                    ForEach(sources) { s in
                        Button { if let u = URL(string: s.url) { onOpen(u) } } label: { SourceCard(source: s) }
                            .buttonStyle(.plain)
                    }
                }
            }
            .scrollClipDisabled()
        }
    }
}

/// Follow-up questions under an answer; tapping one asks it.
struct RelatedSection: View {
    let questions: [String]
    let onAsk: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(title: "Related", symbol: "arrow.turn.down.right").padding(.bottom, Theme.Space.s)
            ForEach(questions, id: \.self) { q in
                Hairline()
                Button { onAsk(q) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                        Text(q).font(Theme.Typography.secondary).foregroundStyle(Theme.Palette.text)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "plus").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.accent)
                    }
                    .padding(.vertical, Theme.Space.m)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// A quiet icon button in the row under an answer (share, copy, rewrite…).
struct ActionIcon: View {
    let symbol: String
    let label: String
    var active = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(Theme.Typography.secondary)
                .foregroundStyle(active ? AnyShapeStyle(Theme.Palette.accent) : AnyShapeStyle(Theme.Palette.textSecondary))
                .frame(minWidth: 32, minHeight: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// The app's name, large, on Home.
struct Wordmark: View {
    static var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Ask"
    }
    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: "sparkle").font(.system(size: 30, weight: .regular)).foregroundStyle(Theme.Palette.accent)
            Text(Self.appName.lowercased()).font(Theme.Typography.wordmark).foregroundStyle(Theme.Palette.text)
                .tracking(-0.5)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A round icon button (send, stop, mic, voice, the + menu label).
struct RoundIcon: View {
    let symbol: String
    var fill: Color = Theme.Palette.surface
    var foreground: Color = Theme.Palette.text
    var bold = true

    var body: some View {
        Image(systemName: symbol)
            .font(bold ? .body.bold() : .title3.weight(.medium))
            .foregroundStyle(foreground)
            .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
            .background(fill, in: Circle())
    }

    /// Filled with the prominent colour (send, stop, voice mode).
    static func prominent(_ symbol: String) -> RoundIcon {
        RoundIcon(symbol: symbol, fill: Theme.Palette.prominent, foreground: Theme.Palette.onProminent)
    }
}

/// A capsule label (model tabs, focus modes, follow-up suggestions).
struct Chip: View {
    let text: String
    var symbol: String? = nil
    var selected = false

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            if let symbol { Image(systemName: symbol) }
            Text(text).lineLimit(1)
        }
        .font(Theme.Typography.chip)
        .foregroundStyle(selected ? Theme.Palette.accent : Theme.Palette.text)
        .padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.s)
        .background(selected ? Theme.Palette.selected : Theme.Palette.surfaceSubtle, in: Capsule())
        .overlay(Capsule().strokeBorder(selected ? Theme.Palette.accent.opacity(0.35) : Theme.Palette.hairline))
    }
}

/// Whether a model runs on this phone, and about how fast (ModelFit).
struct FitBadge: View {
    let fit: FitEstimate

    var body: some View {
        Label(fit.label, systemImage: symbol)
            .font(Theme.Typography.tiny.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, Theme.Space.s).padding(.vertical, Theme.Space.xxs)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }

    private var color: Color {
        switch fit.verdict {
        case .great, .good: return Theme.Palette.fitGood
        case .slow, .tight: return Theme.Palette.fitWarn
        case .tooBig, .noDisk: return Theme.Palette.fitBad
        case .unknown: return .secondary
        }
    }

    private var symbol: String {
        switch fit.verdict {
        case .great: return "bolt.fill"
        case .good: return "checkmark.circle.fill"
        case .slow: return "tortoise.fill"
        case .tight: return "exclamationmark.circle.fill"
        case .tooBig: return "xmark.circle.fill"
        case .noDisk: return "externaldrive.badge.xmark"
        case .unknown: return "questionmark.circle"
        }
    }
}

/// A small label such as "GGUF" or "Vision".
struct TagPill: View {
    let text: String
    var symbol: String? = nil
    var body: some View {
        HStack(spacing: Theme.Space.xxs) {
            if let symbol { Image(systemName: symbol) }
            Text(text)
        }
        .font(Theme.Typography.tiny)
        .padding(.horizontal, Theme.Space.s).padding(.vertical, Theme.Space.xxs)
        .background(Theme.Palette.surface, in: Capsule())
        .foregroundStyle(.secondary)
    }
}

/// An error under a message.
struct ErrorNotice: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(Theme.Typography.secondary)
            .foregroundStyle(Theme.Palette.danger)
            .textSelection(.enabled)
            .card(Theme.Palette.dangerSurface, radius: Theme.Radius.control)
    }
}

/// A spinner with a line of text, for "getting ready…" states.
struct ProgressRow: View {
    let text: String
    var body: some View {
        HStack(spacing: Theme.Space.s) {
            ProgressView()
            Text(text).font(Theme.Typography.secondary).foregroundStyle(.secondary)
        }
    }
}

private struct UserBubbleStyle: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous)
        switch Appearance.shared.messageStyle {
        case .heading:
            content.font(Theme.Typography.question).foregroundStyle(Theme.Palette.text)
        case .bubble:
            content.padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.m)
                .background(Theme.Palette.userBubble, in: shape)
        case .outline:
            content.padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.m)
                .overlay(shape.strokeBorder(Theme.Palette.accent.opacity(0.5), lineWidth: 1))
        case .plain:
            content.fontWeight(.semibold).padding(.vertical, Theme.Space.xs)
        }
    }
}

struct IdentifiedURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

extension View {
    /// Opens a tapped link in a sheet: web pages in Safari, offline-library (zim://) pages in the reader.
    func linkSheet(_ url: Binding<URL?>) -> some View {
        sheet(item: Binding(get: { url.wrappedValue.map(IdentifiedURL.init) }, set: { url.wrappedValue = $0?.url })) { u in
            if u.url.scheme == "zim" { ZimReaderView(start: u.url) } else { SafariSheet(url: u.url).ignoresSafeArea() }
        }
    }
}
