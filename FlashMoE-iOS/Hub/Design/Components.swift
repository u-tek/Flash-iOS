/*
 * Components.swift — small shared pieces of UI, styled from Theme.
 * Screens use these instead of styling things themselves, so a restyle
 * happens here.
 *
 * Effects are kept light because the GPU runs the models: nothing here animates
 * on its own. The light behind the ask box is in AskLight.swift. Liquid Glass is
 * only on floating controls: the ask box and its menu, the Home menu, the model
 * pill and the bars the system draws.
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
            .background { Backdrop().ignoresSafeArea() }
    }

    /// A small quiet label (badges, a row's note).
    func quietLabel(_ color: Color = Theme.Palette.textSecondary) -> some View {
        self.font(Theme.Typography.label).foregroundStyle(color)
    }

    /// A pane of Liquid Glass (menus that open over a page). `tint` keeps text readable
    /// over whatever is behind.
    func glassPane(_ radius: CGFloat = Theme.Radius.pane) -> some View {
        modifier(GlassOf(tint: Theme.Palette.paneTint, radius: radius))
    }

    /// The ask box's glass, dark (or pale) enough to read the words over the light.
    func askGlass() -> some View {
        modifier(GlassOf(tint: Theme.Palette.askTint, radius: Theme.Radius.askBox))
    }

    /// Text scrolling under the top bar fades out instead of meeting a hard line.
    func softTop() -> some View { scrollEdgeEffectStyle(.soft, for: .top) }

    /// For a page of text under a model's name: it's gone before it gets to the name, so
    /// nothing shows through the glass. It needs no blur, which leaves the graphics chip to the model.
    func clearTop() -> some View {
        self.scrollEdgeEffectHidden(true, for: .top)
            .overlay(alignment: .top) {
                GeometryReader { g in
                    let bar = g.safeAreaInsets.top, whole = bar + Theme.Space.s
                    LinearGradient(stops: [.init(color: Theme.Palette.background, location: 0),
                                           .init(color: Theme.Palette.background, location: max(0, bar - Theme.Space.l) / whole),
                                           .init(color: Theme.Palette.background.opacity(0), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: whole)
                        .offset(y: -bar)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }

    /// A number that rolls to its new value.
    func rolling<V: Equatable>(_ value: V) -> some View {
        self.monospacedDigit().contentTransition(.numericText()).animation(Theme.Motion.roll, value: value)
    }

    /// A row of the Library / a list on the page colour.
    func pageRow(margin: CGFloat = Theme.Space.xl) -> some View {
        self.listRowBackground(Theme.Palette.background)
            .listRowSeparatorTint(Theme.Palette.hairline)
            .listRowInsets(.horizontal, margin)
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }   // the line ends where the text does
    }

    /// The main button of a page at its foot, as far from the edge as the ask box is.
    func pageFoot<Foot: View>(fades: Bool = false, @ViewBuilder _ foot: () -> Foot) -> some View { modifier(PageFoot(foot: foot(), fades: fades)) }

    /// Keeps text a comfortable width on wide screens (unfolded, iPad).
    func readableWidth(_ width: CGFloat = Theme.Size.readableWidth) -> some View {
        self.frame(maxWidth: width).frame(maxWidth: .infinity)
    }
}

/// Glass, clearer or not see-through at all when the profile that's on has it so.
private struct GlassOf: ViewModifier {
    let tint: Color, radius: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        switch Skin.shared.glass {
        case .normal: content.glassEffect(.regular.tint(tint), in: shape)
        case .clear: content.glassEffect(.clear.tint(tint.opacity(0.5)), in: shape)
        case .solid: content.background(Theme.Palette.elevated, in: shape).overlay { shape.strokeBorder(Theme.Palette.hairlineStrong) }
        }
    }
}

private struct PageFoot<Foot: View>: ViewModifier {
    let foot: Foot
    /// The page goes out under it, for pages whose own buttons would show around it.
    let fades: Bool
    @State private var edge: CGFloat = 34
    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom) {
                foot.padding(.top, fades ? Theme.Space.xl : 0).padding(.bottom, AskBar.gap(under: edge))
                    .background {
                        if fades {
                            LinearGradient(stops: [.init(color: Theme.Palette.background.opacity(0), location: 0), .init(color: Theme.Palette.background, location: 0.3)], startPoint: .top, endPoint: .bottom)
                                .ignoresSafeArea(edges: .bottom).allowsHitTesting(false)
                        }
                    }
            }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { edge = $0 }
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

/// The square before a chat, a model or a project: what it's about, in one symbol.
struct ListTile: View, Equatable {
    let symbol: String
    var strong = false
    /// a chat's, as round as the pictures beside it
    var round = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: strong ? .medium : .regular))
            .foregroundStyle(strong ? Theme.Palette.text : Theme.Palette.textSecondary)
            .frame(width: Theme.Size.tile, height: Theme.Size.tile)
            .background(Theme.Palette.surfaceStrong, in: RoundedRectangle(cornerRadius: round ? Theme.Size.tile / 2 : Theme.Radius.tileSmall, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension GeometryProxy {
    /// The Duo's cover: taller than wide, keyboard or not, with the clock and the page's buttons
    /// in a column down the right.
    var isDuoCover: Bool {
        let i = safeAreaInsets
        return i.trailing > 40 && size.height + i.top + i.bottom > size.width + i.leading + i.trailing
    }
}

/// Round a tile while something's at work in it: as far as it is, or going round when that
/// isn't known.
struct StateRing: View {
    var progress: Double?
    var color = Theme.Palette.working
    var round = false
    @Environment(\.listMoves) private var moves
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let side = Theme.Size.tile + 8
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: round ? Self.side / 2 : Theme.Radius.tileSmall + 3, style: .continuous) }

    var body: some View {
        ZStack {
            shape.stroke(color.opacity(0.22), lineWidth: 2.4)
            if let progress {
                shape.trim(from: 0, to: max(0.02, min(1, progress)))
                    .stroke(color, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                    .animation(.smooth(duration: 0.5), value: progress)
            } else if moves, !reduceMotion {
                Turning(color: color).mask { shape.stroke(lineWidth: 2.4) }
            } else {
                shape.stroke(color.opacity(0.7), lineWidth: 2.4)
            }
        }
        .frame(width: Self.side, height: Self.side)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct Turning: View {
        let color: Color
        @State private var on = false
        var body: some View {
            AngularGradient(colors: [color.opacity(0), color.opacity(0), color], center: .center)
                .frame(width: StateRing.side * 1.5, height: StateRing.side * 1.5)
                .rotationEffect(.degrees(on ? 360 : 0))
                .animation(.linear(duration: 1.5).repeatForever(autoreverses: false), value: on)
                .onAppear { on = true }
                // the ring is cut out of this: as big as the ring, whatever turns behind it
                .frame(width: StateRing.side, height: StateRing.side)
        }
    }
}

/// The field at the top of a list you can search.
struct SearchField: View {
    @Binding var text: String
    var prompt = "Search"
    let focus: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.Palette.textSecondary)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(Theme.Palette.textSecondary))
                .focused(focus)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .foregroundStyle(Theme.Palette.text)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.Palette.textSecondary)
                        .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Circle())
                }
                .buttonStyle(.press)
                .padding(.trailing, -Theme.Space.l)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .accessibilityLabel("Clear")
            }
            if focus.wrappedValue {
                Button("Cancel") { text = ""; focus.wrappedValue = false }
                    .font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.text)
                    .frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle())
                    .buttonStyle(.press)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .font(Theme.Typography.body)
        .padding(.horizontal, Theme.Space.l + 1)
        .frame(height: Theme.Size.searchField)
        .background(Theme.Palette.surface, in: Pill())
        .contentShape(Pill())
        .onTapGesture { focus.wrappedValue = true }
        .animation(Theme.Motion.quick, value: text.isEmpty)
        .animation(Theme.Motion.quick, value: focus.wrappedValue)
    }
}

/// A line that folds more rows open under it.
struct FoldRow: View {
    let title: String
    let symbol: String
    var count = 0
    let isOpen: Bool
    let action: () -> Void

    var body: some View {
        Button { withAnimation(Theme.Motion.pane) { action() } } label: {
            HStack(spacing: Theme.Space.m + 3) {
                ListTile(symbol: symbol)
                Text(title).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(1)
                Spacer(minLength: 0)
                if count > 0 { Text("\(count)").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textTertiary).rolling(count) }
                Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Palette.textTertiary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .padding(.vertical, Theme.Space.m)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityValue(isOpen ? "Open" : "Closed")
    }
}

/// The colours the light and the app's icon come in: tap one, or slide across them.
struct GlowSwatches: View {
    var big = false
    @State private var look = Appearance.shared
    @State private var width: CGFloat = 1

    private var side: CGFloat { big ? 56 : 48 }
    private var dot: CGFloat { big ? 40 : 34 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Appearance.GlowColour.allCases) { c in
                if c != Appearance.GlowColour.allCases.first { Spacer(minLength: 0) }
                Button { look.glowColour = c } label: { swatch(c) }
                    .buttonStyle(.press)
                    .accessibilityLabel(c.name)
                    .accessibilityAddTraits(look.glowColour == c ? .isSelected : [])
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(1, $0) }
        .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { g in
            let all = Appearance.GlowColour.allCases
            let c = all[min(all.count - 1, max(0, Int(g.location.x / width * CGFloat(all.count))))]
            if c != look.glowColour { look.glowColour = c }
        })
        .slidesItself()
        .animation(Theme.Motion.quick, value: look.glowColour)
        .sensoryFeedback(.selection, trigger: look.glowColour)
    }

    private func swatch(_ c: Appearance.GlowColour) -> some View {
        let on = look.glowColour == c
        return Circle()
            .fill(LinearGradient(colors: [c.glow.a, c.glow.b], startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: dot, height: dot)
            .frame(width: side, height: side)
            .overlay {
                Circle().inset(by: 1).strokeBorder(Theme.Palette.text, lineWidth: 2)
                    .scaleEffect(on ? 1 : 0.8).opacity(on ? 1 : 0)
            }
            .contentShape(Circle())
    }
}

/// The app's icon, drawn live so its colour can change (tools/icons/make_icons.py draws the
/// same thing for the Home Screen).
struct AppIconArt: View {
    let glow: Theme.Glow
    let side: CGFloat

    var body: some View {
        ZStack {
            Color(hex: 0x0B0B0C)
            spot(glow.b, x: 0.5, y: 1.02, w: 1.9, h: 1.2).opacity(0.8)
            spot(glow.a, x: 0.125, y: 0.925, w: 1.25, h: 1.15)
            spot(glow.b, x: 0.875, y: 0.945, w: 1.25, h: 1.15)
            Pill().fill(.white).frame(width: side * 0.54, height: side * 0.13)
                .position(x: side * 0.5, y: side * 0.695)
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.white.opacity(0.16), lineWidth: 1) }
        .animation(Theme.Glows.change, value: glow)
        .accessibilityHidden(true)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: side * 0.23, style: .continuous) }

    private func spot(_ color: Color, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) -> some View {
        ZStack { LightSpot(color: color).id(color).transition(.opacity) }
            .frame(width: side * w, height: side * h)
            .position(x: side * x, y: side * y)
    }
}

/// A thin progress line.
struct ProgressLine: View {
    let value: Double
    var color: Color = Theme.Palette.text
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Pill().fill(Theme.Palette.surfaceStrong)
                Pill().fill(color)
                    .frame(width: max(4, g.size.width * min(1, max(0, value))))
                    .animation(Theme.Motion.roll, value: value)
            }
        }
        .frame(height: 4)
        .accessibilityElement()
        .accessibilityValue(Text("\(Int(value * 100)) percent"))
    }
}

// MARK: - Answers

/// A thin line between sections.
struct Hairline: View {
    var body: some View { Rectangle().fill(Theme.Palette.hairline).frame(height: 1) }
}

/// The name over a group of rows or a chart: plain and semibold, with an optional note on
/// the right ("Last 14 days" … "12 Dec, $0.41").
struct Heading: View {
    let title: String
    var note: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(Theme.Typography.heading).foregroundStyle(Theme.Palette.text)
            Spacer(minLength: Theme.Space.m)
            if let note {
                Text(note).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(1).contentTransition(.numericText())
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// "● Thinking": a dot in the state's colour and a line of words.
struct StatusLine: View {
    let text: String
    let color: Color
    var body: some View {
        HStack(spacing: Theme.Space.s + 2) {
            GlowDot(color: color, size: 7)
            Text(text).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
                .lineLimit(1).contentTransition(.numericText())
        }
        .accessibilityElement(children: .combine)
    }
}

/// A site's icon (or a book for the offline library).
struct Favicon: View {
    let domain: String
    var offline = false
    @Environment(\.isSealed) private var isSealed
    var body: some View {
        Group {
            if offline {
                Image(systemName: "books.vertical").resizable().scaledToFit().foregroundStyle(Theme.Palette.textSecondary)
            } else if isSealed {   // asking for it would tell which sites the chat is about
                Image(systemName: "globe").resizable().scaledToFit().foregroundStyle(Theme.Palette.textTertiary)
            } else {
                AsyncImage(url: URL(string: "https://icons.duckduckgo.com/ip3/\(domain).ico")) { img in
                    img.resizable().scaledToFit()
                } placeholder: {
                    Image(systemName: "globe").resizable().scaledToFit().foregroundStyle(Theme.Palette.textTertiary)
                }
            }
        }
        .padding(offline ? 3 : 0)
        .frame(width: Theme.Size.favicon, height: Theme.Size.favicon)
        .clipShape(Circle())
    }
}

/// One source of an answer: the site's icon and name. Tap to open the page.
struct SourceChip: View {
    let source: AnswerSource
    var body: some View {
        HStack(spacing: Theme.Space.s + 2) {
            Favicon(domain: source.domain, offline: source.isOffline)
            Text(source.isOffline ? source.title : Self.name(source.domain)).lineLimit(1)
        }
        .font(Theme.Typography.line.weight(.medium))
        .foregroundStyle(Theme.Palette.text)
        .padding(.leading, Theme.Space.s + 2).padding(.trailing, Theme.Space.l - 1)
        .frame(minHeight: 36)
        .background(Theme.Palette.surface, in: Pill())
        .contentShape(Pill())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Source \(source.id): \(source.title), \(source.domain)")
        .accessibilityAddTraits(.isLink)
    }

    /// "en.wikipedia.org" → "Wikipedia", "spaceplace.nasa.gov" → "NASA", "bbc.co.uk" → "BBC".
    static func name(_ domain: String) -> String {
        var parts = domain.lowercased().split(separator: ".").map(String.init)
        guard parts.count > 1 else { return domain }
        parts.removeLast()
        if parts.count > 1, ["co", "com", "org", "gov", "ac", "net", "edu"].contains(parts[parts.count - 1]) { parts.removeLast() }
        guard let site = parts.last, !site.isEmpty else { return domain }
        if site.count <= 4 { return site.uppercased() }
        return site.prefix(1).uppercased() + site.dropFirst()
    }
}

/// Comes into place when it's first shown, a beat after the one before it.
struct Arrives: ViewModifier {
    var after = 0
    /// where it comes from, beside where it ends up
    var from = CGSize(width: 0, height: 14)
    var scale: CGFloat = 1
    /// things that come back on the screen (scrolled away and back) stay put
    var once: String?
    var isOn = true
    @State private var isThere = false
    @Environment(\.accessibilityReduceMotion) private var still
    private static var been: Set<String> = []

    func body(content: Content) -> some View {
        let there = isThere || !isOn || once.map(Self.been.contains) == true
        content
            .opacity(there ? 1 : 0)
            .offset(there || still ? .zero : from)
            .scaleEffect(there || still ? 1 : scale)
            .onAppear {
                withAnimation(Theme.Motion.page.delay(Double(min(after, 9)) * 0.045)) { isThere = true }
                if let once { DispatchQueue.main.async { Self.been.insert(once) } }
            }
    }
}

/// The sources of an answer in one row, scrolling sideways when they don't fit.
struct SourcesSection: View {
    let sources: [AnswerSource]
    /// the reply they belong to: they come in one by one, once
    var of: UUID?
    /// where their page grows from
    var space: Namespace.ID?
    let onOpen: (URL) -> Void
    var body: some View {
        // edge to edge of the page, and no further: chips don't slide under the screen's
        // edges (the Duo's cover keeps its clock and back button there)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.s + 2) {
                ForEach(Array(sources.enumerated()), id: \.element.id) { i, s in
                    Button { if let u = URL(string: s.url) { onOpen(u) } } label: { SourceChip(source: s) }
                        .buttonStyle(.press)
                        .modifier(GrowsFrom(id: s.url, space: space, radius: Theme.Radius.row))
                        .modifier(Arrives(after: i, from: CGSize(width: 22, height: 0), scale: 0.92,
                                          once: "\(of?.uuidString ?? "")\(s.url)", isOn: of != nil))
                }
            }
        }
        .contentMargins(.horizontal, Theme.Space.page, for: .scrollContent)
        .clipped()   // a scroller at the screen's edge otherwise draws into the safe area
        .padding(.horizontal, -Theme.Space.page)
    }
}

/// A question you can tap: one line on a hairline (Home's suggestions, related questions).
struct SuggestionRow: View {
    let text: String
    /// a few quiet words on the right ("Ready", "6:12")
    var note: String? = nil
    var strong = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Hairline()
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.l) {
                    Text(text).font(strong ? Theme.Typography.body.weight(.semibold) : Theme.Typography.body)
                        .foregroundStyle(Theme.Palette.text)
                        .lineLimit(2).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let note {
                        Text(note).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                            .lineLimit(1).fixedSize()
                            .transition(.opacity)
                    }
                }
                .padding(.vertical, Theme.Space.l + 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
    }
}

/// Follow-up questions under an answer; tapping one asks it.
struct RelatedSection: View {
    let questions: [String]
    /// answered already (WorkAhead)
    var isReady: (String) -> Bool = { _ in false }
    let onAsk: (String) -> Void
    var body: some View {
        VStack(spacing: 0) {
            ForEach(questions, id: \.self) { q in SuggestionRow(text: q, note: isReady(q) ? "Ready" : nil) { onAsk(q) } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Related questions")
    }
}

/// A quiet icon button in the row under an answer (share, copy, rewrite…).
struct ActionIcon: View {
    let symbol: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { Self.icon(symbol) }
            .buttonStyle(.press)
            .accessibilityLabel(label)
    }

    /// the icon on its own, for a ShareLink's label
    static func icon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .regular))
            .foregroundStyle(Theme.Palette.textSecondary)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

/// Copy, with a tick for a moment after.
struct CopyIcon: View {
    let text: () -> String
    @State private var copied = false
    var body: some View {
        ActionIcon(symbol: copied ? "checkmark" : "doc.on.doc", label: copied ? "Copied" : "Copy") {
            UIPasteboard.general.string = text()
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
        }
        .contentTransition(.symbolEffect(.replace))
    }
}

/// A round icon button (send, stop, mic, voice, +).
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

    /// A quiet icon with no fill (mic, +).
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
        .background(fill, in: Pill())
        .overlay(Pill().strokeBorder(border))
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

/// Whether a model runs on this phone, and about how fast (ModelFit): "● Runs well ≈ 24 tok/s".
struct FitBadge: View {
    let fit: FitEstimate

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.xs + 1) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(fit.title).quietLabel(color).lineLimit(1)
            }
            .padding(.horizontal, Theme.Space.s + 2).frame(height: 22)
            .background(color.opacity(0.13), in: Pill())
            if fit.runs, let t = fit.tokensPerSecond {
                Text("\(fit.measured ? "" : "≈ ")\(t >= 10 ? String(format: "%.0f", t) : String(format: "%.1f", t)) tok/s")
                    .font(Theme.Typography.tiny).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(fit.label)
    }

    private var color: Color { fit.color }
}

extension FitEstimate {
    var color: Color {
        switch verdict {
        case .great, .good: Theme.Palette.fitGood
        case .slow, .tight: Theme.Palette.fitWarn
        case .tooBig, .noDisk: Theme.Palette.fitBad
        case .unknown: Theme.Palette.textTertiary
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
        .quietLabel(Theme.Palette.textSecondary)
        .padding(.horizontal, Theme.Space.s + 1).frame(height: 20)
        .overlay(Pill().strokeBorder(Theme.Palette.hairlineStrong))
    }
}

/// On a model that takes images.
struct ImagesMark: View {
    var body: some View {
        Image(systemName: "photo").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.Palette.textSecondary)
            .accessibilityLabel("Takes images")
    }
}

/// An error on a page or in a sheet: a red dot and what it is.
struct ErrorNotice: View {
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            GlowDot(color: Theme.Palette.danger).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
            Text(text).font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.vertical, Theme.Space.xs)
        .accessibilityElement(children: .combine)
    }
}

/// Where a reply went wrong: what it is, and the one button that puts it right.
struct TroubleLine: View {
    let text: String
    var trouble: Trouble?
    var fix: Fix?
    @State private var done: Trouble?

    static let comes = AnyTransition.opacity.combined(with: .offset(y: 16))

    private var color: Color {
        if done != nil { return Theme.Palette.good }
        switch trouble?.kind {
        case .limit, .circles, .pcOff, .noInternet, .lost, .noModel, .full: return Theme.Palette.doubt
        case .memory, .other, nil: return Theme.Palette.danger
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Space.m + 2) { words.lineLimit(1); Spacer(minLength: 0); button }
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    words.fixedSize(horizontal: false, vertical: true)
                    if fix != nil { HStack { Spacer(minLength: 0); button } }
                }
            }
            if let t = done ?? trouble, let needs = t.needs, let free = t.free { MemoryLine(needs: needs, free: free, color: color).padding(.trailing, Theme.Space.s) }
        }
        .padding(.leading, Theme.Space.xl).padding([.vertical, .trailing], Theme.Space.m)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        .animation(Theme.Motion.quick, value: done)
    }

    private var words: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m + 2) {
            GlowDot(color: color, size: 9).alignmentGuide(.firstTextBaseline) { $0[.bottom] }
            Text(done?.line ?? text).font(Theme.Typography.line.weight(.medium)).monospacedDigit().foregroundStyle(Theme.Palette.text)
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var button: some View {
        if let fix, done == nil {
            Button(fix.word) {
                Feel.send()
                guard let after = fix.after else { fix.run(); return }
                done = after
                Task { try? await Task.sleep(for: .milliseconds(700)); fix.run(); done = nil }
            }
            .buttonStyle(.pillMain)
        }
    }
}

/// What a model needs against what's free: the mark is where the phone ends.
private struct MemoryLine: View {
    let needs: Double, free: Double
    let color: Color

    var body: some View {
        GeometryReader { g in
            let most = max(needs, free) * 1.04, w = g.size.width
            ZStack(alignment: .leading) {
                Pill().fill(Theme.Palette.surfaceStrong).frame(height: 6)
                Pill().fill(color).frame(width: w * CGFloat(needs / most), height: 6)
                Pill().fill(Theme.Palette.text).frame(width: 2, height: 14).offset(x: w * CGFloat(free / most) - 1)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

/// A spinner with a line of text, for "getting ready…" states.
struct ProgressRow: View {
    let text: String
    var body: some View {
        HStack(spacing: Theme.Space.s) {
            ProgressView()
            Text(text).font(Theme.Typography.secondary).foregroundStyle(Theme.Palette.textSecondary)
        }
    }
}

private struct UserBubbleStyle: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous)
        switch Appearance.shared.messageStyle {
        case .heading:
            content.font(Theme.Typography.question).foregroundStyle(Theme.Palette.textSecondary)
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
    /// It grows out of the source that was tapped, when that's in `space`.
    func linkSheet(_ url: Binding<URL?>, from space: Namespace.ID? = nil) -> some View {
        sheet(item: Binding(get: { url.wrappedValue.map(IdentifiedURL.init) }, set: { url.wrappedValue = $0?.url })) { u in
            Group {
                if u.url.scheme == "zim" { ZimReaderView(start: u.url) } else { SafariSheet(url: u.url).ignoresSafeArea() }
            }
            .modifier(GrownFrom(id: u.url.absoluteString, space: space))
        }
    }
}

/// What a page grows out of, and the page.
struct GrowsFrom: ViewModifier {
    let id: AnyHashable
    let space: Namespace.ID?
    /// its corners, so the page starts with the same ones
    var radius: CGFloat = 0
    func body(content: Content) -> some View {
        if let space {
            content.matchedTransitionSource(id: id, in: space) { $0.clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous)) }
        } else { content }
    }
}

struct GrownFrom: ViewModifier {
    let id: AnyHashable
    let space: Namespace.ID?
    func body(content: Content) -> some View {
        if let space { content.navigationTransition(.zoom(sourceID: id, in: space)) } else { content }
    }
}

extension EnvironmentValues {
    /// Where the cards are that a page can grow out of (`AppRouter.grow`).
    @Entry var pageSpace: Namespace.ID? = nil
}

/// A page that was opened with `AppRouter.grow` comes out of its card, and goes back into it.
struct GrownPage: ViewModifier {
    let page: AppPage
    /// decided once: how it came is how it leaves
    @State private var grew: Bool
    @Environment(\.pageSpace) private var space

    init(page: AppPage, grew: Bool) { self.page = page; _grew = State(initialValue: grew) }

    func body(content: Content) -> some View { content.modifier(GrownFrom(id: page.card, space: grew ? space : nil)) }
}

extension AppPage {
    /// The card it grows out of.
    var card: AnyHashable {
        if case .journalWrite = self { return "today" }   // whichever page that turns out to be
        return self
    }
}

/// A value that changes once it can be seen: what changed while another page was on top
/// changes when this one is back.
struct WhenSeen<Value: Equatable, Content: View>: View {
    let value: Value
    @ViewBuilder let content: (Value) -> Content
    @State private var shown: Value?
    @State private var isSeen = false

    /// `from`: what it starts at the first time, to be seen changing then too.
    init(value: Value, from: Value? = nil, @ViewBuilder content: @escaping (Value) -> Content) {
        self.value = value
        self.content = content
        _shown = State(initialValue: from)
    }

    var body: some View {
        content(shown ?? value)
            .onAppear {
                isSeen = true
                if shown == nil { shown = value } else if shown != value { withAnimation(Theme.Motion.page.delay(0.35)) { shown = value } }
            }
            .onDisappear { isSeen = false }
            .onChange(of: value) { _, v in if isSeen { withAnimation(Theme.Motion.page) { shown = v } } }
    }
}

// MARK: - Gauges and grain

/// A fine film grain over glows: drawn once, tiled, still. Lifts flat gradients the way
/// printed light looks, at no running cost.
struct Grain: View {
    var opacity: Double = 0.07
    var blend: BlendMode = .overlay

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
            .blendMode(blend)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A big number inside a soft ring of blue and teal, with one needle at `fraction` around
/// it (Diagnostics' speed).
struct HaloGauge: View {
    let value: String
    var unit: String? = nil
    let label: String
    /// 0...1 around the dial, for the needle; nil for none
    var fraction: Double? = nil
    /// bright while it's measuring
    var active = false
    @Environment(\.colorScheme) private var scheme

    private static let colors = [Color(hex: 0x2E6BFF), Color(hex: 0x2ED3C6), Color(hex: 0x8FE9FF), Color(hex: 0x2E6BFF)]
    private static let stops: [CGFloat] = [0, 0.45, 0.72, 1]

    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height)
            ZStack {
                Circle()
                    .fill(AngularGradient(stops: zip(Self.colors, Self.stops).map { .init(color: $0, location: $1) },
                                          center: .center, angle: .degrees(125)))
                    // only a band shows: clear inside, soft on both edges
                    .mask(Circle().fill(EllipticalGradient(stops: [
                        .init(color: .clear, location: 0), .init(color: .clear, location: 0.56),
                        .init(color: .black.opacity(0.9), location: 0.76), .init(color: .black, location: 0.88),
                        .init(color: .black.opacity(0.75), location: 0.95), .init(color: .clear, location: 1)],
                        center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)))
                    .opacity(active ? 1 : 0.88)
                if let f = fraction {
                    Pill().fill(Theme.Palette.text)
                        .frame(width: 2.5, height: d * 0.17)
                        .offset(y: -d * 0.415)
                        .rotationEffect(.degrees(min(1, max(0, f)) * 360))
                        .animation(.smooth(duration: 0.8), value: f)
                }
                VStack(spacing: 0) {
                    Text(value).font(.system(size: d * 0.25, weight: .light)).foregroundStyle(Theme.Palette.text)
                        .tracking(-1).lineLimit(1).minimumScaleFactor(0.5).rolling(value)
                    if let unit { Text(unit).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary) }
                }
                .frame(width: d * 0.6)
            }
            .frame(width: d, height: d)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value)\(unit.map { " \($0)" } ?? "")")
    }
}

/// Two halves of a page: side by side when there's room (the unfolded Duo), one under the
/// other on a phone.
struct PageColumns<A: View, B: View>: View {
    @ViewBuilder var first: A
    @ViewBuilder var second: B
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        // the same views either way: what's open or half typed in them stays when the Duo folds
        let layout = sizeClass == .regular ? AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Space.xxxl + Theme.Space.m))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.xxl))
        TwoSides(layout, at: .top) { _ in
            VStack(alignment: .leading, spacing: Theme.Space.xxl) { first }.frame(maxWidth: .infinity, alignment: .topLeading)
        } second: { _ in
            VStack(alignment: .leading, spacing: Theme.Space.xxl) { second }.frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

/// A group of settings: its name in plain semibold, its rows on one card.
struct SettingsGroup<Content: View>: View {
    var title: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        Section {
            content.groupRows()
        } header: {
            if let title {
                Text(title).font(Theme.Typography.heading).foregroundStyle(Theme.Palette.text).textCase(nil)
            }
        }.groupRows()
    }
}

/// A settings row's icon, name and (on the right) what it's set to.
struct SettingsLabel: View {
    let title: String
    let symbol: String
    var value: String? = nil

    init(_ title: String, _ symbol: String, value: String? = nil) {
        self.title = title; self.symbol = symbol; self.value = value
    }

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(Theme.Palette.text).frame(width: 26)
                .accessibilityHidden(true)
            Text(title).foregroundStyle(Theme.Palette.text)
            if let value {
                Spacer(minLength: Theme.Space.s)
                Text(value).foregroundStyle(Theme.Palette.textSecondary).monospacedDigit().lineLimit(1)
            }
        }
    }
}

extension View {
    /// A page of SettingsGroups: taller rows, one gap between groups, the app's own switches.
    func settingsPage() -> some View {
        self.environment(\.defaultMinListRowHeight, RowSpace.height)
            .listSectionSpacing(Theme.Space.xl)
            .toggleStyle(InkSwitch())
            .font(Theme.Typography.body)
            .scrollDismissesKeyboard(.interactively)
            .softTop()
            .screenBackground()
    }

    /// The card colour and thin lines of a group, for a Section with a header or footer of its own.
    func groupRows() -> some View {
        self.listRowBackground(Theme.Palette.card).listRowSeparatorTint(Theme.Palette.hairline)
    }
}

/// A row on the page: a name, a value on the right, a chevron when it leads somewhere, and
/// a hairline above it.
struct PageRow: View {
    let title: String
    var detail: String? = nil
    var value: String? = nil
    var more = false
    var body: some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(spacing: Theme.Space.m) {
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text(title).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                    if let detail { Text(detail).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
                }
                Spacer(minLength: Theme.Space.m)
                if let value { Text(value).font(Theme.Typography.body).monospacedDigit().foregroundStyle(detail == nil ? Theme.Palette.textSecondary : Theme.Palette.text) }
                if more {
                    Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Palette.textTertiary)
                }
            }
            .lineLimit(1)
            .padding(.vertical, Theme.Space.l)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A small labelled number beside a gauge ("First word", 480 ms).
struct Figure: View {
    let label: String
    let value: String
    var unit: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.xs) {
                Text(value).font(Theme.Typography.numeral).foregroundStyle(Theme.Palette.text).rolling(value)
                if let unit { Text(unit).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A small ring that fills to `fraction`, with a symbol (or letters) in the middle and a
/// caption under it. Several sit on a `BezelRail`, or in a row on the page (`onPage`).
struct RingGauge: View {
    let fraction: Double
    let color: Color
    var symbol: String? = nil
    var letters: String? = nil
    var caption: String? = nil
    let label: String
    /// dimmed when another ring is picked
    var dimmed = false
    var onPage = false
    /// picks this ring; nil for a ring that only shows something
    var action: (() -> Void)? = nil

    private var ink: Color { onPage ? Theme.Palette.text : .white }
    private var text: String { caption ?? "\(Int((fraction * 100).rounded()))%" }

    var body: some View {
        if let action {
            Button(action: action) { ring }.buttonStyle(.press)
        } else {
            ring.allowsHitTesting(false)   // a scroll that starts on it still scrolls the page
        }
    }

    private var ring: some View {
        VStack(spacing: Theme.Space.xs) {
            ZStack {
                Circle().stroke(ink.opacity(0.14), lineWidth: 3)
                Circle().trim(from: 0, to: min(1, max(0.001, fraction)))
                    .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(Theme.Motion.roll, value: fraction)
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 15, weight: .regular)).foregroundStyle(ink)
                } else if let letters {
                    Text(letters).font(.system(size: 13, weight: .medium)).foregroundStyle(ink)
                }
            }
            .frame(width: 44, height: 44)
            Text(text)
                .font(.system(size: 14, weight: .regular)).foregroundStyle(ink.opacity(0.85))
                .lineLimit(1).minimumScaleFactor(0.7).rolling(text)
        }
        .frame(minWidth: 56)
        .opacity(dimmed ? 0.45 : 1)
        .contentShape(Rectangle())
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
    var spacing: CGFloat = 14
    var width = Self.width
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: spacing) { content }
            .padding(.top, 16).padding(.bottom, 16)
            .frame(width: width)
            .background {
                Group {
                    if attached {
                        BezelTab(fillet: Self.fillet).fill(.black)
                            .padding(.vertical, -Self.fillet)
                            .flipsForRightToLeftLayoutDirection(true)
                    } else {
                        Pill().fill(.black).overlay(Pill().strokeBorder(.white.opacity(0.08)))
                    }
                }
                .allowsHitTesting(false)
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
    /// The Duo's cover keeps a column on the right for its clock and the back button: the
    /// rail goes there, under them, and doesn't scroll. Global y of its top; nil elsewhere.
    var columnTop: CGFloat?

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
        Group {
            if slot.columnTop != nil {
                Color.clear.frame(width: 0, height: 0)   // the rail is outside the page's content
            } else {
                BezelRail { rail }.hidden().frame(width: slot.keptWidth, alignment: .leading)
            }
        }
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

    private func top(_ hostTop: CGFloat) -> CGFloat {
        if let y = slot.columnTop { return y - hostTop }
        return slot.frame.isNull ? 0 : slot.frame.minY - hostTop
    }

    func body(content: Content) -> some View {
        content
        .onGeometryChange(for: Bool.self) { $0.isDuoCover } action: { cover in
            slot.columnTop = cover ? 292 : nil
        }
        .onChange(of: slot.columnTop != nil && slot.onScreen, initial: true) { _, taken in HeatWatch.shared.columnTaken = taken }
        .onDisappear { HeatWatch.shared.columnTaken = false }
        .overlay {
            // below the top bar (it slides under it like the rows do), to the display edge
            // at the sides and bottom
            GeometryReader { g in
                let host = g.frame(in: .global)
                let cover = slot.columnTop != nil   // always at the edge there, as wide as the clock's column
                BezelRail(attached: cover || slot.attached, width: cover ? 82 : BezelRail<EmptyView>.width) { rail() }
                    .fixedSize()
                    .padding(.trailing, cover || slot.attached ? 0 : BezelRail<EmptyView>.insetMargin)
                    .offset(y: top(host.minY))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .opacity(slot.onScreen && (slot.columnTop != nil || !slot.frame.isNull) ? 1 : 0)
            }
            .clipped()
            .ignoresSafeArea(edges: [.horizontal, .bottom])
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

/// Every tappable thing presses in a little.
struct PressStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressStyle {
    static var press: PressStyle { .init() }
}

/// The two buttons at the foot of a page, side by side: 50 pt tall, ink for the main one.
struct WideButtonStyle: ButtonStyle {
    var main = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(main ? Theme.Palette.onProminent : Theme.Palette.text)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(main ? AnyShapeStyle(Theme.Palette.prominent) : AnyShapeStyle(Theme.Palette.surfaceStrong), in: Pill())
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
            .contentShape(Pill())
    }
}

extension ButtonStyle where Self == WideButtonStyle {
    static var wideMain: WideButtonStyle { .init(main: true) }
    static var wideQuiet: WideButtonStyle { .init() }
}

/// The buttons behind a swiped row: 44 pt pills, ink for the main one.
struct PillButtonStyle: ButtonStyle {
    var main = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Typography.heading)
            .lineLimit(1).fixedSize()
            .foregroundStyle(configuration.role == .destructive ? Theme.Palette.danger : main ? Theme.Palette.onProminent : Theme.Palette.text)
            .padding(.horizontal, Theme.Space.xl + 1)
            .frame(height: Theme.Size.iconButton)
            .background(main ? Theme.Palette.prominent : Theme.Palette.selected, in: Pill())
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Pill())
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pillMain: PillButtonStyle { .init(main: true) }
    static var pillQuiet: PillButtonStyle { .init() }
}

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
            .background(Theme.Palette.prominent, in: Pill())
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.35)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Pill())
    }
}

extension ButtonStyle where Self == ProminentButtonStyle {
    static var prominent: ProminentButtonStyle { .init() }
}
