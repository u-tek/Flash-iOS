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

    /// The bubble around a message you sent (style from Settings → Look).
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

    /// A page's name in its bar. On the open phone it stands at the left: in the middle it would lie
    /// on the fold. `large`: a place of its own, whose name is large on the Duo's cover.
    func pageName(_ name: String, large: Bool = false) -> some View { modifier(NamesPage(name: name, isLarge: large)) }

    /// For a page whose name is in it, not in its bar: that begins where a list's head does, also
    /// when no bar takes room there.
    func beginsBelowTop() -> some View { modifier(BeginsBelowTop()) }
}

private struct NamesPage: ViewModifier {
    let name: String
    let isLarge: Bool
    @Environment(\.roomForSources) private var isOpen
    @Environment(\.isCover) private var isCover

    func body(content: Content) -> some View {
        content
            .navigationTitle(isOpen ? "" : name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isOpen, !name.isEmpty { item(.topBarLeading, Theme.Typography.title) }
                if isCover, isLarge { item(.title, Theme.Typography.pageTitle) }
            }
    }

    private func item(_ place: ToolbarItemPlacement, _ font: Font) -> some ToolbarContent {
        ToolbarItem(placement: place) {
            Text(name).font(font).foregroundStyle(Theme.Palette.text).lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                .frame(maxWidth: 250, alignment: .leading)
        }
        .sharedBackgroundVisibility(.hidden)
    }
}

private struct BeginsBelowTop: ViewModifier {
    @State private var bar = Theme.Space.xl

    func body(content: Content) -> some View {
        content
            .safeAreaPadding(.top, max(0, Theme.Space.xl - bar))
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { bar = $0 }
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
            } else if !reduceMotion {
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
    @State private var look = Appearance.shared
    @State private var width: CGFloat = 1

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
            .frame(width: 34, height: 34)
            .frame(width: 48, height: 48)
            .overlay {
                Circle().inset(by: 1).strokeBorder(Theme.Palette.text, lineWidth: 2)
                    .scaleEffect(on ? 1 : 0.8).opacity(on ? 1 : 0)
            }
            .contentShape(Circle())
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

/// The name over a part of a page.
struct GroupTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
    }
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

/// A site's icon (or a book for the offline ones).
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
        .frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle())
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
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Hairline()
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.l) {
                    Text(text).font(Theme.Typography.body)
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

/// "…": what else can be done with the thing it stands beside.
struct MoreMenu<Items: View>: View {
    enum Ground {
        /// on a row or a card
        case none
        /// on a picture
        case picture
        /// in a top bar, which has its own glass
        case bar
    }
    var of: String? = nil
    var ground = Ground.none
    @ViewBuilder let items: () -> Items

    var body: some View {
        let isBar = ground == .bar, isOnPicture = ground == .picture
        Menu { items() } label: {
            if isBar { Image(systemName: "ellipsis") } else {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isOnPicture ? .white : Theme.Palette.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(.black.opacity(isOnPicture ? 0.55 : 0), in: Circle())
                    .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                    .contentShape(Rectangle())
            }
        }
        .accessibilityLabel(of.map { "More, \($0)" } ?? "More")
    }
}

/// Where a model runs: on this phone, on the PC, or in the cloud.
@MainActor enum ModelPlace {
    case phone, pc, cloud
    var symbol: String {
        switch self {
        case .phone: return "iphone"
        case .pc: return "desktopcomputer"
        case .cloud: return "cloud"
        }
    }
    /// for VoiceOver
    var name: String {
        switch self {
        case .phone: return "On this iPhone"
        case .pc: return "On your PC"
        case .cloud: return "In the cloud"
        }
    }

    init(_ ref: ModelRef, _ providers: ProviderStore) {
        if PCLink.shared.runs(ref) { self = .pc } else { self = providers.provider(ref.providerId)?.isCloud == true ? .cloud : .phone }
    }

    /// The mark before a model's name.
    var mark: some View {
        Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.Palette.textSecondary)
            .frame(width: 20).accessibilityLabel(name)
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

    /// A quiet icon with no fill (mic, +).
    static func plain(_ symbol: String, color: Color = Theme.Palette.textSecondary) -> RoundIcon {
        RoundIcon(symbol: symbol, fill: .clear, foreground: color, bold: false)
    }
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
    var body: some View {
        Text(text).quietLabel()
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

    /// Asks before something goes for good. Nil: nothing is going.
    func asksToDelete<T>(_ thing: Binding<T?>, _ word: String = "Delete", name: (T) -> String, _ delete: @escaping (T) -> Void) -> some View {
        let called = thing.wrappedValue.map(name) ?? ""
        return alert("\(word) “\(called)”?", isPresented: Binding(get: { thing.wrappedValue != nil }, set: { if !$0 { thing.wrappedValue = nil } }), presenting: thing.wrappedValue) { t in
            Button(word, role: .destructive) { delete(t) }
            Button("Cancel", role: .cancel) {}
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

/// Pictures side by side to slide along. A tap opens one.
struct PictureStrip: View {
    let all: [Attachment]
    var size = CGSize(width: 160, height: 160)
    var radius = Theme.Radius.row
    let space: Namespace.ID
    @Binding var show: PictureShow?

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: Theme.Space.m) {
                ForEach(all) { a in
                    Button { show = PictureShow(all, first: a.id) } label: {
                        AttachmentThumb(attachment: a, side: size.height).frame(width: size.width, height: size.height)
                            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                            .modifier(GrowsFrom(id: a.id, space: space, radius: radius))
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel(a.displayName)
                }
            }
        }
        .frame(height: size.height)
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .slidesItself()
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

// MARK: - Grain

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

/// A cross: it shuts what it stands on, or (quiet) takes a row away.
struct CrossButton: View {
    var label = "Close"
    var quiet = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: quiet ? 13 : 16, weight: .semibold)).foregroundStyle(quiet ? Theme.Palette.textTertiary : Theme.Palette.text)
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityLabel(label)
    }
}

/// The top of a small sheet: what it is, and a cross.
struct SheetHead: View {
    let title: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack {
            Text(title).font(Theme.Typography.title).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
            Spacer(minLength: Theme.Space.m)
            CrossButton { dismiss() }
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

/// A settings row's icon and name.
struct SettingsLabel: View {
    let title: String
    let symbol: String

    init(_ title: String, _ symbol: String) { self.title = title; self.symbol = symbol }

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(Theme.Palette.text).frame(width: 26)
                .accessibilityHidden(true)
            Text(title).foregroundStyle(Theme.Palette.text)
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

/// Buttons with a word on them: 44 pt pills, ink for the main one.
struct PillButtonStyle: ButtonStyle {
    var main = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Typography.heading)
            .lineLimit(1).fixedSize()
            .foregroundStyle(configuration.role == .destructive ? Theme.Palette.danger : main ? Theme.Palette.onProminent : Theme.Palette.text)
            .padding(.horizontal, Theme.Space.xl + 1)
            .frame(minHeight: Theme.Size.iconButton)
            .background(main ? Theme.Palette.prominent : Theme.Palette.selected, in: Pill())
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Pill())
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pillMain: PillButtonStyle { .init(main: true) }
    static var pillQuiet: PillButtonStyle { .init() }
}
