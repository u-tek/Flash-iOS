/*
 * Components.swift — small shared pieces of UI, styled from Theme.
 * Screens use these instead of styling things themselves, so a restyle
 * happens here.
 *
 * Effects are kept light because the GPU runs the models: glows are gradients
 * (no blur filters), nothing animates on its own, colour changes cross-fade
 * once (and not at all with Reduce Motion). Liquid Glass is only on floating
 * controls: the ask box, the selected mode, the send button and the bars the
 * system draws.
 */

import SwiftUI
import UIKit
import HubKit

extension View {
    /// A rounded panel behind content (cards, notices, source tiles).
    func card(_ fill: Color = Theme.Palette.surface, radius: CGFloat = Theme.Radius.card,
              padding: CGFloat = Theme.Space.m) -> some View {
        self.padding(padding).background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// A card with a hairline edge (source cards, artifact cards, tiles).
    func outlinedCard(_ fill: Color = Theme.Palette.surfaceSubtle, radius: CGFloat = Theme.Radius.card,
                      padding: CGFloat = Theme.Space.m) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self.padding(padding).background(fill, in: shape).overlay(shape.strokeBorder(Theme.Palette.hairline))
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

    /// Small uppercase mono label: "SOURCES · 6", "SPEED", "ON YOUR PHONE".
    func monoLabel(_ color: Color = Theme.Palette.textSecondary) -> some View {
        self.font(Theme.Typography.label).textCase(.uppercase).tracking(1.1).foregroundStyle(color)
    }

    /// The floating box the question is typed in: Liquid Glass over the page and its glow.
    func askBox(compact: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: compact ? Theme.Radius.askBox + 2 : Theme.Radius.askBox, style: .continuous)
        return self
            .padding(.leading, compact ? Theme.Space.s : Theme.Space.l)
            .padding(.trailing, compact ? Theme.Space.s : Theme.Space.m)
            .padding(.top, compact ? Theme.Space.s : Theme.Space.l)
            .padding(.bottom, compact ? Theme.Space.s : Theme.Space.m)
            .glassEffect(.regular, in: shape)
    }

    /// Behind the ask box: the page fading in (so text scrolling under it doesn't show)
    /// and a soft glow in the colours of what's happening (`Theme.Glows`).
    func askBarBackdrop(_ glow: Theme.Glow? = nil) -> some View {
        self.background {
            ZStack {
                LinearGradient(stops: [.init(color: Theme.Palette.background.opacity(0), location: 0),
                                       .init(color: Theme.Palette.background, location: 0.35)],
                               startPoint: .top, endPoint: .bottom)
                if let glow, Appearance.shared.glows {
                    GlowField(glow: glow)
                    Grain()
                }
            }
            .padding(.top, -Theme.Space.xxl)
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
    func readableWidth(_ width: CGFloat = Theme.Size.readableWidth) -> some View {
        self.frame(maxWidth: width).frame(maxWidth: .infinity)
    }
}

// MARK: - Glow

/// One soft spot of light: an elliptical gradient that fades to nothing at its edge.
/// Looks like a blurred blob but costs no blur.
struct GlowSpot: View {
    let color: Color
    var opacity: Double = 1

    var body: some View {
        Rectangle().fill(EllipticalGradient(stops: [
            .init(color: color.opacity(opacity), location: 0),
            .init(color: color.opacity(opacity * 0.6), location: 0.3),
            .init(color: color.opacity(opacity * 0.22), location: 0.62),
            .init(color: color.opacity(0), location: 1),
        ], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Two spots of light side by side, filling the view (behind the ask box). A new glow
/// cross-fades in.
struct GlowField: View {
    let glow: Theme.Glow
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            let s = Theme.Glows.strength(scheme)
            ZStack {
                GlowSpot(color: glow.a, opacity: s)
                    .frame(width: g.size.width * 0.72, height: g.size.height * 1.05)
                    .position(x: g.size.width * 0.3, y: g.size.height * 0.62)
                GlowSpot(color: glow.b, opacity: s * 0.85)
                    .frame(width: g.size.width * 0.66, height: g.size.height * 0.95)
                    .position(x: g.size.width * 0.74, y: g.size.height * 0.5)
            }
            .id(glow)
            .transition(.opacity)
        }
        .animation(reduceMotion ? nil : Theme.Glows.change, value: glow)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A small dot with a halo, for "this is live" (model chip, answer label, search steps).
struct GlowDot: View {
    let color: Color
    var size: CGFloat = 7
    var body: some View {
        Circle().fill(color).frame(width: size, height: size)
            .background(GlowSpot(color: color, opacity: 0.7).frame(width: size * 3.4, height: size * 3.4))
            .accessibilityHidden(true)
    }
}

/// "Reading · 120/340": a dark capsule lit from its left in the state's colour, a mono
/// label and a dot-matrix number.
struct StatusPill: View {
    let label: String
    var value: String? = nil
    let glow: Theme.Glow
    var height: CGFloat = 36
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Theme.Space.s + 2) {
            GlowDot(color: glow.a, size: 7)
                .id(glow)
                .transition(.opacity)
            Text(label).monoLabel(Theme.Palette.text).lineLimit(1)
            if let value {
                Text(value).font(Theme.Typography.dots(17)).foregroundStyle(Theme.Palette.text)
                    .monospacedDigit().lineLimit(1).contentTransition(.numericText())
            }
        }
        .padding(.horizontal, Theme.Space.l)
        .frame(height: height)
        .background(Capsule().fill(Theme.Palette.card))
        .overlay(Capsule().strokeBorder(Theme.Palette.hairlineStrong))
        .animation(reduceMotion ? nil : Theme.Glows.change, value: glow)
        .accessibilityElement(children: .combine)
    }
}

/// A thin progress line that glows in its colour.
struct GlowBar: View {
    let value: Double
    let color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.Palette.surfaceStrong)
                Capsule().fill(color)
                    .frame(width: max(3, g.size.width * min(1, max(0, value))))
                    .shadow(color: color.opacity(0.7), radius: 4)
            }
        }
        .frame(height: 3)
        .accessibilityElement()
        .accessibilityValue(Text("\(Int(value * 100)) percent"))
    }
}

// MARK: - Mode switch

/// Search · Chat · Research · Image: a row of line icons; the chosen one sits on a pane
/// of glass with its colour glowing underneath. `compact` drops the names (small screens).
struct ModeSwitch: View {
    @Binding var selection: AskMode
    let modes: [AskMode]
    var compact = false
    @Namespace private var ns
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            ForEach(modes) { m in segment(m) }
        }
        .padding(Theme.Space.xs)
        .background(Theme.Palette.surfaceSubtle, in: RoundedRectangle(cornerRadius: Theme.Radius.segment + 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.segment + 4, style: .continuous).strokeBorder(Theme.Palette.hairline))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mode")
    }

    private func segment(_ m: AskMode) -> some View {
        let on = m == selection
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.segment, style: .continuous)
        return Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { selection = m }
        } label: {
            VStack(spacing: Theme.Space.s) {
                Image(systemName: m.symbol).font(.system(size: 17, weight: .regular))
                if !compact { Text(m.name).font(.caption.weight(on ? .medium : .regular)) }
            }
            .foregroundStyle(on ? Theme.Palette.text : Theme.Palette.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: compact ? Theme.Size.segmentCompact : Theme.Size.segment)
            .background {
                if on {
                    ZStack(alignment: .bottom) {
                        GlowSpot(color: m.glow.a, opacity: 0.6).frame(width: 74, height: 34).offset(y: 16)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .clipShape(shape)
                    .glassEffect(.regular, in: shape)
                    .matchedGeometryEffect(id: "selected", in: ns)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(m.name)
        .accessibilityHint(m.detail)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Answers

/// A thin line between sections.
struct Hairline: View {
    var body: some View { Rectangle().fill(Theme.Palette.hairline).frame(height: 1) }
}

/// "SOURCES · 6", "ANSWER", "RELATED": the small mono title over a part of an answer.
/// `dot` lights a small coloured dot in front (the answer while it's live).
struct SectionLabel: View {
    let title: String
    var symbol: String? = nil
    var trailing: String? = nil
    var dot: Color? = nil
    var body: some View {
        HStack(spacing: Theme.Space.s) {
            if let dot { GlowDot(color: dot, size: 6) }
            Text(trailing.map { "\(title) · \($0)" } ?? title).monoLabel()
            Spacer(minLength: 0)
        }
        .accessibilityAddTraits(.isHeader)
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
        .clipShape(RoundedRectangle(cornerRadius: 4))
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
            HStack(spacing: Theme.Space.s) {
                Favicon(domain: source.domain, offline: source.isOffline)
                Text("\(source.domain) · \(source.id)").lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(Theme.Typography.tiny)
            .foregroundStyle(Theme.Palette.textSecondary)
        }
        .frame(width: Theme.Size.sourceCard.width, height: Theme.Size.sourceCard.height, alignment: .topLeading)
        .outlinedCard(radius: Theme.Radius.card, padding: Theme.Space.m + 1)
    }
}

/// The sources of an answer, side by side, with a label.
struct SourcesSection: View {
    let sources: [AnswerSource]
    let onOpen: (URL) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            SectionLabel(title: "Sources", trailing: "\(sources.count)")
            // edge to edge of the page, and no further: cards don't slide under the screen's
            // edges (the Duo's cover keeps its clock and back button there)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Space.s + 2) {
                    ForEach(sources) { s in
                        Button { if let u = URL(string: s.url) { onOpen(u) } } label: { SourceCard(source: s) }
                            .buttonStyle(.plain)
                    }
                }
            }
            .contentMargins(.horizontal, Theme.Space.page, for: .scrollContent)
            .padding(.horizontal, -Theme.Space.page)
            .clipped()   // a scroller at the screen's edge otherwise draws into the safe area
        }
    }
}

/// "3 searches — 6 pages — 6.2 s": how an answer was found, as lit steps on a line.
struct StepsLine: View {
    let steps: [String]
    var color: Color = Theme.Glows.ready.a
    var body: some View {
        HStack(spacing: Theme.Space.s + 2) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                if i > 0 { Rectangle().fill(Theme.Palette.hairlineStrong).frame(height: 1) }
                GlowDot(color: color, size: 5)
                Text(s).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, Theme.Space.m + 2).padding(.vertical, Theme.Space.m - 1)
        .background(Theme.Palette.surfaceSubtle, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).strokeBorder(Theme.Palette.hairline))
        .accessibilityElement(children: .combine)
    }
}

/// Follow-up questions under an answer; tapping one asks it.
struct RelatedSection: View {
    let questions: [String]
    let onAsk: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(title: "Related").padding(.bottom, Theme.Space.s)
            ForEach(questions, id: \.self) { q in
                Hairline()
                Button { onAsk(q) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                        Text(q).font(Theme.Typography.secondary).foregroundStyle(Theme.Palette.text)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textTertiary)
                    }
                    .padding(.vertical, Theme.Space.m + 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// A suggestion on an empty screen: a mono tag, the question and an arrow.
struct SuggestionRow: View {
    let tag: String
    let text: String
    let action: () -> Void
    /// the tag column grows with the text size (bigger on the Duo unfolded)
    @ScaledMetric(relativeTo: .caption2) private var tagWidth: CGFloat = 62
    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.m) {
                Text(tag).monoLabel(Theme.Palette.textTertiary)
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .frame(width: tagWidth, alignment: .leading)
                Text(text).font(Theme.Typography.secondary).foregroundStyle(Theme.Palette.text)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(Theme.Typography.tiny.weight(.semibold))
                    .foregroundStyle(Theme.Palette.textTertiary)
            }
            .padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.m + 3)
            .background(Theme.Palette.surfaceSubtle, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.Palette.hairline))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
                .frame(minWidth: 34, minHeight: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// The app's name, light and small.
struct Wordmark: View {
    static var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Ask"
    }
    var body: some View {
        Text(Self.appName.lowercased()).font(Theme.Typography.wordmark).foregroundStyle(Theme.Palette.text)
            .tracking(-0.6)
            .accessibilityAddTraits(.isHeader)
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
            .font(bold ? .body.weight(.semibold) : .body.weight(.regular))
            .foregroundStyle(foreground)
            .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
            .background(fill, in: Circle())
    }

    /// Filled with the prominent colour (send, stop, voice mode).
    static func prominent(_ symbol: String) -> RoundIcon {
        RoundIcon(symbol: symbol, fill: Theme.Palette.prominent, foreground: Theme.Palette.onProminent)
    }

    /// A quiet icon with no fill (mic, the + menu).
    static func plain(_ symbol: String, color: Color = Theme.Palette.textSecondary) -> RoundIcon {
        RoundIcon(symbol: symbol, fill: .clear, foreground: color, bold: false)
    }
}

/// A capsule label (model tabs, focus modes, follow-up suggestions).
struct Chip: View {
    let text: String
    var symbol: String? = nil
    var selected = false
    var tint: Color? = nil

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(text).lineLimit(1)
        }
        .font(Theme.Typography.chip)
        .foregroundStyle(tint ?? (selected ? Theme.Palette.text : Theme.Palette.textSecondary))
        .padding(.horizontal, Theme.Space.m + 1).frame(height: 32)
        .background(fill, in: Capsule())
        .overlay(Capsule().strokeBorder(border))
    }

    private var fill: Color {
        if let tint { return tint.opacity(0.14) }
        return selected ? Theme.Palette.selected : Theme.Palette.surface
    }
    private var border: Color {
        if let tint { return tint.opacity(0.35) }
        return selected ? Theme.Palette.selectedBorder : Theme.Palette.hairline
    }
}

/// Whether a model runs on this phone, and about how fast (ModelFit): "● RUNS WELL ~24 tok/s".
struct FitBadge: View {
    let fit: FitEstimate

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.xs + 1) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(fit.title).monoLabel(color).lineLimit(1)
            }
            .padding(.horizontal, Theme.Space.s + 2).frame(height: 22)
            .background(color.opacity(0.13), in: Capsule())
            if fit.runs, let t = fit.tokensPerSecond {
                Text("\(fit.measured ? "" : "≈ ")\(t >= 10 ? String(format: "%.0f", t) : String(format: "%.1f", t)) tok/s")
                    .font(Theme.Typography.tiny).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(fit.label)
    }

    private var color: Color {
        switch fit.verdict {
        case .great, .good: return Theme.Palette.fitGood
        case .slow, .tight: return Theme.Palette.fitWarn
        case .tooBig, .noDisk: return Theme.Palette.fitBad
        case .unknown: return Theme.Palette.textTertiary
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
        .monoLabel(Theme.Palette.textSecondary)
        .padding(.horizontal, Theme.Space.s + 1).frame(height: 20)
        .overlay(Capsule().strokeBorder(Theme.Palette.hairlineStrong))
    }
}

/// An error under a message.
struct ErrorNotice: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle")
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

/// A readout tile (Diagnostics): mono label, a big dot-matrix value and its unit, lit
/// from a corner in its colour.
struct ReadoutTile: View {
    let label: String
    let value: String
    var unit: String? = nil
    var glow: Color? = nil
    var big = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(label).monoLabel()
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.xs) {
                Text(value).font(Theme.Typography.dots(big ? 54 : 32, relativeTo: big ? .largeTitle : .title))
                    .foregroundStyle(Theme.Palette.text).lineLimit(1).minimumScaleFactor(0.5)
                if let unit { Text(unit).monoLabel() }
            }
        }
        .padding(Theme.Space.l + 2)
        .frame(maxWidth: .infinity, minHeight: big ? 150 : 104, alignment: .topLeading)
        .background {
            ZStack(alignment: .bottomLeading) {
                Theme.Palette.card
                if let glow { GlowSpot(color: glow, opacity: 0.55).frame(width: 190, height: 130).offset(x: -50, y: 56) }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        }
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.Palette.hairline))
        .accessibilityElement(children: .combine)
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

// MARK: - Gauges and grain

/// A fine film grain over glows: drawn once, tiled, still. Lifts flat gradients the way
/// printed light looks, at no running cost.
struct Grain: View {
    var opacity: Double = 0.07

    private static let tile: UIImage = {
        let w = 96
        var seed: UInt32 = 0x9E3779B9
        var bytes = [UInt8](repeating: 0, count: w * w)
        for i in bytes.indices {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            bytes[i] = UInt8(truncatingIfNeeded: seed >> 24)
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let cg = CGImage(width: w, height: w, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                               space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                               provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return UIImage() }
        return UIImage(cgImage: cg, scale: 2, orientation: .up)
    }()

    var body: some View {
        Image(uiImage: Self.tile).resizable(resizingMode: .tile)
            .opacity(opacity)
            .blendMode(.overlay)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A dark disc with a thin label and a big thin number, ringed by a soft halo of colour
/// and one fine tick at `fraction` around the dial (Diagnostics speed and memory).
struct HaloGauge: View {
    let label: String
    let value: String
    var unit: String? = nil
    /// 0...1 around the dial, for the tick; nil for none
    var fraction: Double? = nil
    var colors: [Color] = [Color(hex: 0x2E6BFF), Color(hex: 0x8B6CFF), Color(hex: 0xFF4FA3), Color(hex: 0xFF8A3D)]

    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height)
            ZStack {
                // the halo: a colour wheel faded in and out into a soft band
                Circle()
                    .fill(AngularGradient(colors: colors + [colors[0]], center: .center, angle: .degrees(-90)))
                    .mask(Circle().fill(EllipticalGradient(stops: [
                        .init(color: .clear, location: 0.0), .init(color: .clear, location: 0.5),
                        .init(color: .black, location: 0.68), .init(color: .black.opacity(0.6), location: 0.82),
                        .init(color: .clear, location: 1.0)], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)))
                    .opacity(0.85)
                Circle().strokeBorder(.white.opacity(0.22), lineWidth: 0.75).padding(d * 0.09)
                if let f = fraction {
                    Rectangle().fill(.white.opacity(0.9))
                        .frame(width: 1, height: d * 0.2)
                        .offset(y: -d * 0.36)
                        .rotationEffect(.degrees(min(1, max(0, f)) * 360))
                    Circle().fill(.white).frame(width: 4, height: 4)
                        .offset(y: -d * 0.41)
                        .rotationEffect(.degrees(min(1, max(0, f)) * 360))
                }
                Circle().fill(Color(hex: 0x0B0B10)).frame(width: d * 0.56, height: d * 0.56)
                VStack(spacing: 2) {
                    Text(label).font(.system(size: d * 0.065, weight: .regular)).foregroundStyle(.white.opacity(0.6))
                    Text(value).font(.system(size: d * 0.17, weight: .thin)).foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.5).monospacedDigit()
                    if let unit { Text(unit).font(.system(size: d * 0.055)).foregroundStyle(.white.opacity(0.55)) }
                }
                .frame(width: d * 0.48)
            }
            .frame(width: d, height: d)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value)\(unit.map { " \($0)" } ?? "")")
    }
}

/// A small ring that fills to `fraction`, with a symbol (or letters) in the middle and the
/// percent under it. Several sit on a `BezelRail`.
struct RingGauge: View {
    let fraction: Double
    let color: Color
    var symbol: String? = nil
    var letters: String? = nil
    var caption: String? = nil
    let label: String

    var body: some View {
        VStack(spacing: Theme.Space.s) {
            ZStack {
                Circle().stroke(.white.opacity(0.14), lineWidth: 3)
                Circle().trim(from: 0, to: min(1, max(0.001, fraction)))
                    .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 15, weight: .regular)).foregroundStyle(.white)
                } else if let letters {
                    Text(letters).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                }
            }
            .frame(width: 44, height: 44)
            Text(caption ?? "\(Int((fraction * 100).rounded()))%")
                .font(.system(size: 13, weight: .regular)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(minWidth: 56)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(caption ?? "\(Int((fraction * 100).rounded())) percent")
    }
}

// MARK: - Bezel rail

/// The outline of a bezel rail: a tab growing out of the screen's trailing edge, round on
/// the inside, curving into the edge above and below. The rect includes those curves, so
/// it is `fillet` taller than the rail at each end.
struct BezelTab: Shape {
    var fillet: CGFloat = BezelRail<EmptyView>.fillet

    func path(in r: CGRect) -> Path {
        let f = min(fillet, r.height / 4)
        let top = r.minY + f, bottom = r.maxY - f
        let round = min(r.width / 2, (bottom - top) / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.maxX, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: top), tangent2End: CGPoint(x: r.minX, y: top), radius: f)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: top), tangent2End: CGPoint(x: r.minX, y: bottom), radius: round)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: bottom), tangent2End: CGPoint(x: r.maxX, y: bottom), radius: round)
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: bottom), tangent2End: CGPoint(x: r.maxX, y: r.maxY), radius: f)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Ring gauges stacked on a pure black rail that meets the screen's trailing edge, so on
/// the phone it reads as part of the frame (black in light mode too). Where the screen
/// doesn't reach the display edge (a sheet in the middle of the Duo's inner screen) it
/// stands free as a black capsule instead. Place it with `bezelRail(_:rail:)` and `BezelRailSpace`.
struct BezelRail<Content: View>: View {
    static var width: CGFloat { 72 }
    static var fillet: CGFloat { 18 }
    /// gap from the screen edge when the rail can't touch the display edge
    static var insetMargin: CGFloat { 12 }

    var attached = true
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 18) { content }
            .padding(.top, 14).padding(.bottom, 18)
            .frame(width: Self.width)
            .background {
                if attached {
                    BezelTab(fillet: Self.fillet).fill(.black)
                        .padding(.vertical, -Self.fillet)
                        .flipsForRightToLeftLayoutDirection(true)
                } else {
                    Capsule().fill(.black).overlay(Capsule().strokeBorder(.white.opacity(0.08)))
                }
            }
            .environment(\.colorScheme, .dark)
    }
}

/// Where a bezel rail sits on a scrolling screen. The row beside it keeps a space and
/// reports where it is; the screen draws the rail on its own trailing edge, level with
/// that space. That way the rail meets the display edge even inside an inset List, whose
/// rows stop short of the edge and clip what they draw.
@MainActor @Observable final class BezelRailSlot {
    /// the kept space, in global coordinates
    var frame: CGRect = .null
    /// trailing edge of the row the space sits in, and of the screen, in global coordinates
    var rowMaxX: CGFloat = .nan
    var hostMaxX: CGFloat = .nan
    var attached = true
    var onScreen = false

    /// how much of the rail's width the row has to keep, given how far it stops short of
    /// the screen edge
    var keptWidth: CGFloat {
        let reach = attached ? 0 : BezelRail<EmptyView>.insetMargin
        guard !rowMaxX.isNaN, !hostMaxX.isNaN else { return BezelRail<EmptyView>.width + reach }
        return max(0, BezelRail<EmptyView>.width + reach - max(0, hostMaxX - rowMaxX))
    }
}

/// The space a row keeps for its bezel rail: put it last in an HStack whose row is marked
/// with `bezelRailRow`, with the same rings the screen draws.
struct BezelRailSpace<R: View>: View {
    let slot: BezelRailSlot
    @ViewBuilder var rail: R

    var body: some View {
        BezelRail { rail }
            .hidden()
            .frame(width: slot.keptWidth, alignment: .leading)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { slot.frame = $0 }
            .onAppear { slot.onScreen = true }
            .onDisappear { slot.onScreen = false }
    }
}

extension View {
    /// Mark the row that keeps the rail's space, so the space can allow for the gap between
    /// the row and the screen edge.
    func bezelRailRow(_ slot: BezelRailSlot) -> some View {
        onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxX } action: { slot.rowMaxX = $0 }
    }

    /// Draw a bezel rail on this screen's trailing edge, level with the space its row keeps.
    func bezelRail<R: View>(_ slot: BezelRailSlot, @ViewBuilder rail: @escaping () -> R) -> some View {
        modifier(BezelRailHost(slot: slot, rail: rail))
    }
}

private struct BezelRailHost<R: View>: ViewModifier {
    let slot: BezelRailSlot
    let rail: () -> R

    func body(content: Content) -> some View {
        content.overlay {
            // below the top bar (it slides under it like the rows do), to the display edge
            // at the sides and bottom
            GeometryReader { g in
                let host = g.frame(in: .global)
                BezelRail(attached: slot.attached) { rail() }
                    .fixedSize()
                    .padding(.trailing, slot.attached ? 0 : BezelRail<EmptyView>.insetMargin)
                    .offset(y: slot.frame.isNull ? 0 : slot.frame.minY - host.minY)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .opacity(slot.onScreen && !slot.frame.isNull ? 1 : 0)
            }
            .clipped()
            .ignoresSafeArea(edges: [.horizontal, .bottom])
            .allowsHitTesting(false)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxX } action: { maxX in
                slot.hostMaxX = maxX
                slot.attached = Self.reachesDisplayEdge(maxX)
            }
        }
    }

    /// whether the screen's trailing edge is the window's (not a sheet floating mid-screen)
    @MainActor private static func reachesDisplayEdge(_ maxX: CGFloat) -> Bool {
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard let w = window?.bounds.width else { return true }
        return abs(w - maxX) < 1
    }
}

// MARK: - Button styles

/// The one main action on a screen: a white pill with dark text in dark mode, an ink pill
/// with white text in light mode. (The orchid accent is too light to carry a white label.)
struct ProminentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size

    func makeBody(configuration: Configuration) -> some View {
        let small = size == .small || size == .mini
        configuration.label
            .font(small ? Theme.Typography.secondary.weight(.semibold) : .body.weight(.semibold))
            .foregroundStyle(Theme.Palette.onProminent)
            .padding(.horizontal, small ? 12 : 18)
            .padding(.vertical, small ? 6 : 11)
            .background(Theme.Palette.prominent, in: Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.35)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

/// A Liquid Glass pill tinted with the accent, text in the main ink (Copy report).
struct AccentGlassButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Theme.Palette.text)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .glassEffect(.regular.tint(Theme.Palette.accent.opacity(0.35)).interactive(), in: Capsule())
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Capsule())
    }
}

extension ButtonStyle where Self == ProminentButtonStyle {
    static var prominent: ProminentButtonStyle { .init() }
}

extension ButtonStyle where Self == AccentGlassButtonStyle {
    static var accentGlass: AccentGlassButtonStyle { .init() }
}
