// WidgetCanvas — draws a widget: on the Home Screen, on the Lock Screen and in the app's
// previews. Which items fit is decided in HubKit (WidgetFit); colours, type and spacing are
// in WidgetLook, because the extension doesn't have the app's Theme.

import AppIntents
import HubKit
import SwiftUI
import UIKit
import WidgetKit

// MARK: - the look

struct WidgetLook {
    var card: Color
    var glow: (Color, Color)?
    var text: Color
    var secondary: Color
    var hairline: Color
    var track: Color
    /// a ticked circle and what's on it, the round voice button
    var solid: Color
    var onSolid: Color
    var good: Color

    static let radius: CGFloat = 28
    static let side: CGFloat = 20

    init(_ background: String?, dark scheme: Bool) {
        var dark = scheme
        var flat: Color?
        let pair = WidgetColour.pair(background)
        if background == "dark" { dark = true }
        if background == "light" { dark = false }
        if let background, background.hasPrefix("#"), let pair {
            dark = !WidgetColour.isPale(pair.0)
            flat = Color(widget: pair.0)
        } else if let pair {
            glow = (Color(widget: pair.0), Color(widget: pair.1))
        }
        card = flat ?? (dark ? Color(widget: 0x111112) : .white)
        text = Color(widget: dark ? 0xF5F5F5 : 0x10121A)
        let quiet = flat == nil
        secondary = quiet ? Color(widget: dark ? 0xB3B3B6 : 0x4A5163) : Color(widget: dark ? 0xF5F5F5 : 0x10121A).opacity(0.72)
        hairline = dark ? .white.opacity(0.11) : .black.opacity(0.1)
        track = dark ? .white.opacity(0.17) : .black.opacity(0.12)
        solid = Color(widget: dark ? 0xF5F5F5 : 0x10121A)
        onSolid = Color(widget: dark ? 0x0B0B0C : 0xFFFFFF)
        good = Color(widget: dark ? 0x5BE38A : 0x1C8F4C)
    }

    /// A named colour for a line, a bar or a dot.
    func colour(_ name: String?, or other: Color) -> Color {
        WidgetColour.pair(name).map { Color(widget: $0.0) } ?? other
    }

    static func number(_ size: CGFloat) -> Font { .system(size: size, weight: .thin) }
    static let title = Font.system(size: 17, weight: .semibold)
    static let body = Font.system(size: 17)
    static let detail = Font.system(size: 15)
    static let statTitle = Font.system(size: 15, weight: .semibold)
    static let statDetail = Font.system(size: 14)
    static let headline = Font.system(size: 22, weight: .semibold)
}

extension Color {
    init(widget rgb: UInt32) {
        self.init(.sRGB, red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255, opacity: 1)
    }
}

private struct LookKey: EnvironmentKey { static let defaultValue = WidgetLook(nil, dark: true) }
extension EnvironmentValues {
    var widgetLook: WidgetLook {
        get { self[LookKey.self] }
        set { self[LookKey.self] = newValue }
    }
}

/// The card's colour, with the ask box's light along the bottom when there's one.
struct WidgetBackdrop: View {
    let doc: WidgetDoc
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let look = WidgetLook(doc.background, dark: scheme == .dark)
        let asks = doc.allItems.contains { $0.kind == .ask }
        let own: (Color, Color)? = asks ? (Color(widget: 0x2ED3C6), Color(widget: 0x2E6BFF)) : nil
        let glow: (Color, Color)? = look.glow ?? own
        ZStack {
            look.card
            if let glow {
                GeometryReader { g in
                    let w = g.size.width, h = g.size.height
                    ZStack {
                        light(glow.0, at: UnitPoint(x: 0.18, y: 1.12), radius: max(w * 0.5, h * 0.7))
                        light(glow.1, at: UnitPoint(x: 0.86, y: 1.12), radius: max(w * 0.5, h * 0.7))
                    }
                }
            }
        }
    }

    private func light(_ c: Color, at p: UnitPoint, radius: CGFloat) -> some View {
        RadialGradient(colors: [c.opacity(scheme == .dark ? 0.72 : 0.42), c.opacity(0)], center: p, startRadius: 0, endRadius: radius)
    }
}

// MARK: - the widget

struct WidgetCanvas: View {
    let doc: WidgetDoc
    let values: [String: WidgetValue]
    let size: WidgetSize
    var now = Date()
    /// taps on parts of it work (not in the app's grid of previews, where the whole card opens)
    var live = true
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let look = WidgetLook(doc.background, dark: scheme == .dark)
        Group {
            if doc.items.count == 1, let i = doc.items.first, i.kind == .companion {
                CompanionBlock(value: value(i), name: i.name)
            } else if doc.items.count == 1, let i = doc.items.first, i.kind == .journal {
                JournalBlock(value: value(i), now: now)
                    .padding(16)
            } else if WidgetFit.isStat(doc.items), let i = doc.items.first {
                StatBlock(item: i, value: value(i), now: now, wide: size != .small)
                    .padding(18)
            } else if !doc.items.isEmpty {
                flow
                    .padding(.horizontal, onlyAsks ? 12 : WidgetLook.side)
                    .padding(.top, startsWithRows ? 6 : 18)
                    .padding(.bottom, endsWithRows ? 6 : endsWithAsk ? 12 : 16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(look.text)
        .environment(\.widgetLook, look)
    }

    private func value(_ i: WidgetItem) -> WidgetValue? { i.source.flatMap { values[$0] } }

    private var items: [WidgetItem] { WidgetFit.fitted(doc.items, size) }
    private var startsWithRows: Bool { items.first.map(isRows) ?? false }
    private var endsWithRows: Bool { items.last.map(isRows) ?? false }
    private var endsWithAsk: Bool { items.last?.kind == .ask }
    private var onlyAsks: Bool { items.count == 1 && endsWithAsk }
    private func isRows(_ i: WidgetItem) -> Bool { i.kind == .list || i.kind == .reminders || i.kind == .next }

    private var flow: some View {
        let items = items
        let beside = WidgetFit.sitsBeside(items)
        let rest = Array(items.enumerated().dropFirst(beside ? 2 : 1))
        return VStack(alignment: .leading, spacing: 0) {
            if let first = items.first {
                HStack(alignment: .top, spacing: 12) {
                    block(first, isFirst: true).frame(maxWidth: .infinity, alignment: .leading)
                    if beside { block(items[1], isFirst: true).fixedSize() }
                }
            }
            // the first thing at the top, the last at the bottom; a tall one fills from the top
            if size != .large { Spacer(minLength: 0) }
            ForEach(rest, id: \.offset) { k, i in
                if size == .large, i.kind == .ask { Spacer(minLength: 0) }
                block(i, isFirst: false)
                    .padding(.top, isRows(i) && k == rest.first?.offset ? 8 : 10)
                    .padding(.horizontal, i.kind == .ask ? 12 - WidgetLook.side : 0)
            }
            if size == .large, !endsWithAsk { Spacer(minLength: 0) }
        }
    }

    private func block(_ i: WidgetItem, isFirst: Bool) -> some View {
        ItemBlock(item: i, value: value(i), values: values, widget: doc.id, now: now, live: live && size != .small, isFirst: isFirst,
                  rowHeight: size == .large ? 50 : WidgetFit.row)
    }
}

/// A part that opens something when tapped.
private struct Taps: ViewModifier {
    let link: WidgetLink?
    let on: Bool
    func body(content: Content) -> some View {
        if on, let link { Link(destination: link.url) { content.contentShape(Rectangle()) } } else { content }
    }
}

// MARK: - one thing, filling a widget

private struct StatBlock: View {
    let item: WidgetItem
    let value: WidgetValue?
    let now: Date
    let wide: Bool
    @Environment(\.widgetLook) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                big
                if let s = value?.suffix { Text(s).font(WidgetLook.number(26)).foregroundStyle(look.secondary) }
                Spacer(minLength: 0)
                if let s = value?.symbol { Image(systemName: s).font(.system(size: 22)).foregroundStyle(look.secondary) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(height: 50, alignment: .leading)
            Spacer(minLength: 4)
            middle
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                if let d = value?.dot { Circle().fill(look.colour(d, or: look.good)).frame(width: 7, height: 7) }
                if let title { Text(title).font(WidgetLook.statTitle).lineLimit(detail == nil ? 2 : 1).minimumScaleFactor(0.85) }
            }
            if let detail { Text(detail).font(WidgetLook.statDetail).foregroundStyle(look.secondary).lineLimit(1).minimumScaleFactor(0.8).padding(.top, 2) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var big: some View {
        if item.kind == .timer, let end = item.date {
            TimerText(end: end, now: now).font(WidgetLook.number(46)).tracking(-1.5)
        } else {
            Text(number).font(WidgetLook.number(52)).tracking(-2.2).monospacedDigit().widgetAccentable()
        }
    }

    private var number: String {
        switch item.kind {
        case .countdown: return WidgetDates.countdown(item, now: now).number
        case .number, .progress, .ring: return WidgetWords.number(item)
        default: return value?.text ?? "–"
        }
    }
    private var title: String? {
        switch item.kind {
        case .countdown: return WidgetDates.countdown(item, now: now).words
        case .web: return item.label ?? item.url.flatMap { URL(string: $0)?.host() }
        case .weather: return value?.title ?? item.place
        default: return item.label ?? value?.title ?? item.name
        }
    }
    private var detail: String? { value?.detail }

    @ViewBuilder private var middle: some View {
        if let v = value?.values, v.count > 1 {
            Sparkline(values: v).stroke(look.colour(item.color, or: look.good), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .frame(height: 24)
        } else if let f = item.fraction ?? value?.fraction, item.kind != .number {
            Bar(fraction: f, color: look.colour(item.color, or: Color(widget: 0xFFC24D)))
        }
    }
}

// MARK: - one item among others

private struct ItemBlock: View {
    let item: WidgetItem
    let value: WidgetValue?
    let values: [String: WidgetValue]
    let widget: UUID
    let now: Date
    let live: Bool
    let isFirst: Bool
    var rowHeight = WidgetFit.row
    @Environment(\.widgetLook) private var look

    var body: some View {
        switch item.kind {
        case .list, .reminders, .ask, .row, .column, .button, .next:   // these have taps of their own
            content
        default:
            content.modifier(Taps(link: WidgetLink.of(item, value), on: live))
        }
    }

    @ViewBuilder private var content: some View {
        switch item.kind {
        case .text:
            lines(item.text ?? "", item.label, font: item.big == true ? WidgetLook.headline : isFirst ? WidgetLook.title : WidgetLook.body, limit: item.big == true ? 2 : 3)
        case .event: event
        case .weather: weather
        case .countdown:
            let c = WidgetDates.countdown(item, now: now)
            figure(c.number, c.words)
        case .number: figure(WidgetWords.number(item), item.label)
        case .web: figure(value?.text ?? "–", item.label ?? value?.detail)
        case .timer:
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                if let end = item.date { TimerText(end: end, now: now).font(WidgetLook.number(item.big == true ? 72 : 46)).tracking(-1.5) }
                if let l = item.label { Text(l).font(WidgetLook.detail).lineLimit(1) }
            }
        case .progress:
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(item.label ?? "").lineLimit(1)
                    Spacer(minLength: 8)
                    Text(WidgetWords.number(item)).foregroundStyle(look.secondary).monospacedDigit()
                }
                .font(WidgetLook.detail)
                Bar(fraction: item.fraction ?? 0, color: look.colour(item.color, or: Color(widget: 0xFFC24D)))
            }
        case .ring:
            HStack(spacing: 14) {
                RingShape(fraction: item.fraction ?? WidgetWords.near(item.date, now), color: look.colour(item.color, or: look.good), track: look.track, width: 6)
                    .frame(width: 64, height: 64)
                    .overlay { Text(WidgetWords.number(item)).font(.system(size: 17, weight: .medium)).monospacedDigit().minimumScaleFactor(0.6).padding(9) }
                if let l = item.label { Text(l).font(WidgetLook.body).lineLimit(2) }
            }
        case .chart:
            VStack(alignment: .leading, spacing: 6) {
                if let l = item.label { Text(l).font(WidgetLook.detail).foregroundStyle(look.secondary).lineLimit(1) }
                Sparkline(values: item.values ?? []).stroke(look.colour(item.color, or: look.good), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .frame(height: item.label == nil ? 48 : 30)
            }
        case .list: rows((item.rows ?? []).prefix(item.count ?? 6))
        case .reminders:
            if value?.needs != nil { allow("Allow Reminders") }
            else if value?.rows?.isEmpty ?? true { lines("No reminders", item.name, font: WidgetLook.title, limit: 1).padding(.vertical, 12) }
            else { rows((value?.rows ?? []).prefix(item.count ?? 3)) }
        case .button:
            Text(item.text ?? "").font(WidgetLook.detail.weight(.medium)).lineLimit(1)
                .frame(maxWidth: .infinity).frame(height: 44)
                .background(look.track, in: Capsule())
                .modifier(Taps(link: WidgetLink(words: item.open) ?? .widget(widget), on: live))
        case .space: Color.clear.frame(height: 6)
        case .line: look.hairline.frame(height: 1)
        case .date:
            HStack(spacing: 6) {
                Text(now, format: .dateTime.weekday(.wide)).fontWeight(.semibold)
                Text(now, format: .dateTime.day().month(.wide)).foregroundStyle(look.secondary)
            }
            .font(WidgetLook.body).lineLimit(1)
        case .symbol:
            if let n = item.name, n.unicodeScalars.first?.isASCII == false { Text(n).font(.system(size: 24)) }
            else { Image(systemName: item.name ?? "star").font(.system(size: 22)).foregroundStyle(look.colour(item.color, or: look.text)) }
        case .image:
            if let d = value?.image, let img = UIImage(data: d) {
                Image(uiImage: img).resizable().scaledToFill()
                    .frame(maxWidth: .infinity).frame(height: 104).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(look.track).frame(height: 104) }
        case .row:
            HStack(alignment: .top, spacing: 14) {
                ForEach(Array((item.items ?? []).enumerated()), id: \.offset) { _, i in inner(i).frame(maxWidth: .infinity, alignment: .leading) }
            }
        case .column:
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array((item.items ?? []).enumerated()), id: \.offset) { _, i in inner(i) }
            }
        case .ask: AskBlock(live: live)
        case .resume:
            if let t = value?.title { Text(t).font(WidgetLook.title).lineLimit(1) }
        case .spending, .download, .pc, .routine:
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(value?.text ?? "–").font(WidgetLook.number(40)).tracking(-1.5).lineLimit(1)
                lines(value?.title ?? item.name ?? "", value?.detail, font: WidgetLook.statTitle, limit: 1)
            }
        case .report: report
        case .next: chats((value?.rows ?? []).prefix(item.count ?? 2))
        case .journal:
            HStack(spacing: 14) {
                DayGrid(levels: value?.values ?? []).frame(width: 96, height: 74)
                lines(value?.text ?? "Journal", value?.title, font: WidgetLook.title, limit: 1)
            }
        case .companion:
            CompanionBlock(value: value, name: item.name)
                .frame(height: 104).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    /// A view of its own kind inside a row: erased, because it's this one again.
    private func inner(_ i: WidgetItem) -> AnyView {
        AnyView(ItemBlock(item: i, value: i.source.flatMap { values[$0] }, values: values, widget: widget, now: now, live: live, isFirst: isFirst, rowHeight: rowHeight))
    }

    private func lines(_ a: String, _ b: String?, font: Font, limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(a).font(font).lineLimit(limit)
            if let b { Text(b).font(WidgetLook.detail).foregroundStyle(look.secondary).lineLimit(1) }
        }
    }

    /// A thin number with its words beside its baseline.
    private func figure(_ number: String, _ words: String?) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: item.big == true ? 18 : 12) {
            Text(number).font(WidgetLook.number(item.big == true ? 92 : 46)).tracking(item.big == true ? -4.5 : -2)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).widgetAccentable().layoutPriority(1)
            if let words, !words.isEmpty { Text(words).font(WidgetLook.detail).lineLimit(2).minimumScaleFactor(0.8) }
        }
        .frame(height: item.big == true ? 76 : 40, alignment: .bottomLeading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var event: some View {
        if value?.needs != nil { allow("Allow Calendar") }
        else if let e = WidgetWords.next(value, now) { lines(e.text, WidgetWords.when(e, now), font: WidgetLook.title, limit: 1) }
        else { lines("No events", nil, font: WidgetLook.title, limit: 1) }
    }

    @ViewBuilder private var weather: some View {
        let t = HStack(spacing: 6) {
            Image(systemName: value?.symbol ?? "cloud").font(.system(size: 17))
            Text(value?.text ?? "–").font(WidgetLook.body).monospacedDigit()
        }
        if item.big == true {
            HStack(alignment: .center) {
                lines(value?.title ?? item.place ?? "", value?.detail, font: WidgetLook.title, limit: 1)
                Spacer(minLength: 8)
                t.font(WidgetLook.title)
            }
        } else if isFirst { t } else {
            HStack { Text(value?.title ?? item.place ?? "").font(WidgetLook.body).lineLimit(1); Spacer(minLength: 8); t }
        }
    }

    @ViewBuilder private var report: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let d = value?.text {
                HStack(spacing: 8) {
                    Circle().fill(look.colour(value?.dot, or: look.good)).frame(width: 7, height: 7)
                    Text(d).font(WidgetLook.detail)
                }
                Spacer(minLength: 6)
            }
            Text(value?.title ?? "No report yet").font(value?.title == nil ? WidgetLook.title : WidgetLook.headline).lineLimit(2).minimumScaleFactor(0.85)
            if let d = value?.detail { Spacer(minLength: 6); Text(d).font(WidgetLook.detail).foregroundStyle(look.secondary).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Chats that want something, each with its line, and a button when a yes is all it takes.
    private func chats(_ list: ArraySlice<WidgetRow>) -> some View {
        VStack(spacing: 0) {
            if list.isEmpty {
                Text("Nothing waiting").font(WidgetLook.title).frame(maxWidth: .infinity, minHeight: WidgetFit.chat, alignment: .leading)
            }
            ForEach(list) { r in
                HStack(spacing: 10) {
                    HStack(spacing: 12) {
                        Image(systemName: r.symbol ?? "bubble.left").font(.system(size: 17, weight: .medium))
                            .frame(width: 40, height: 40)
                            .background(look.track, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.text).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                            if let d = r.detail { Text(d).font(WidgetLook.detail).foregroundStyle(look.secondary).lineLimit(r.button == nil ? 1 : 2) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(Taps(link: WidgetLink(words: r.open), on: live))
                    if let b = r.button {
                        let word = Text(b).font(.system(size: 15, weight: .semibold)).foregroundStyle(look.onSolid).lineLimit(1)
                            .padding(.horizontal, 16).frame(height: 36).background(look.solid, in: Capsule())
                        if live { Button(intent: ApproveIntent(r.id)) { word }.buttonStyle(.plain) } else { word }
                    }
                }
                .frame(height: WidgetFit.chat)
            }
        }
    }

    private func allow(_ words: String) -> some View {
        Text(words).font(WidgetLook.title).lineLimit(1)
            .modifier(Taps(link: WidgetLink.of(item, value), on: live))
    }

    private func rows(_ list: ArraySlice<WidgetRow>) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(list.enumerated()), id: \.element.id) { k, r in
                if k > 0 || !isFirst { look.hairline.frame(height: 1) }
                HStack(spacing: 13) {
                    if live {
                        Button(intent: TickIntent(widget: widget, row: r.id, reminder: item.kind == .reminders)) { TickCircle(done: r.done) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(r.done ? "Untick \(r.text)" : "Tick \(r.text)")
                    } else { TickCircle(done: r.done) }
                    Text(r.text).font(WidgetLook.body).lineLimit(1)
                        .strikethrough(r.done).foregroundStyle(r.done ? look.secondary : look.text)
                    Spacer(minLength: 0)
                    if let d = r.detail { Text(d).font(WidgetLook.detail).foregroundStyle(look.secondary).lineLimit(1) }
                }
                .frame(height: rowHeight - 1)
            }
        }
    }
}

private struct TickCircle: View {
    let done: Bool
    @Environment(\.widgetLook) private var look
    var body: some View {
        ZStack {
            if done {
                Circle().fill(look.solid)
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(look.onSolid)
            } else { Circle().strokeBorder(look.text.opacity(0.45), lineWidth: 1.5) }
        }
        .frame(width: 24, height: 24)
        .contentShape(Circle().inset(by: -8))
    }
}

/// The last weeks of writing: a square a day, a column a week.
private struct DayGrid: View {
    let levels: [Double]
    @Environment(\.widgetLook) private var look

    var body: some View {
        let all: [Double] = levels.isEmpty ? [Double](repeating: 0, count: 63) : levels
        HStack(spacing: 3) {
            ForEach(0..<(all.count + 6) / 7, id: \.self) { week in
                VStack(spacing: 3) {
                    ForEach(0..<7, id: \.self) { d in
                        let i = week * 7 + d
                        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(look.text.opacity(i < all.count ? 0.1 + 0.9 * all[i] : 0))
                    }
                }
            }
        }
        .widgetAccentable()
        .accessibilityHidden(true)
    }
}

private struct JournalBlock: View {
    let value: WidgetValue?
    let now: Date

    var body: some View {
        // drawn again at midnight, when the app may not have been opened since
        let late = value?.fetched.map { min(63, max(0, WidgetDates.days(to: now, from: $0))) } ?? 0
        let old = value?.values ?? []
        let levels: [Double] = Array(old.dropFirst(late)) + [Double](repeating: 0, count: min(late, old.count))
        VStack(alignment: .leading, spacing: 0) {
            DayGrid(levels: levels)
                .frame(height: 74)
            Spacer(minLength: 0)
            if let n = value?.text {
                Text(n).font(.system(size: 26, weight: .semibold)).tracking(-0.8).monospacedDigit().widgetAccentable()
            }
            Text(late > 0 ? "Write today" : value?.title ?? "Write today").font(WidgetLook.detail).lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Someone's last picture, edge to edge, with their name.
private struct CompanionBlock: View {
    let value: WidgetValue?
    let name: String?
    @Environment(\.widgetLook) private var look

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let d = value?.image, let img = UIImage(data: d) {
                Color.clear.overlay(alignment: .top) {
                    Image(uiImage: img).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFill()
                }
                .clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .center, endPoint: .bottom)
            } else {
                Image(systemName: "person").font(.system(size: 30, weight: .light)).foregroundStyle(look.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(value?.title ?? name ?? "Companions").font(.system(size: 17, weight: .semibold)).lineLimit(1)
                if let d = value?.detail { Text(d).font(WidgetLook.detail).lineLimit(1) }
            }
            .foregroundStyle(value?.image == nil ? look.text : .white)
            .padding(.horizontal, 16).padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

private struct AskBlock: View {
    let live: Bool
    @Environment(\.widgetLook) private var look
    var body: some View {
        HStack(spacing: 0) {
            Text("Ask anything").font(WidgetLook.body).padding(.leading, 18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .modifier(Taps(link: .page("ask"), on: live))
            Image(systemName: "camera").font(.system(size: 18, weight: .medium))
                .frame(width: 44, height: 54)
                .modifier(Taps(link: .page("camera"), on: live))
                .accessibilityLabel("Camera")
            Image(systemName: "waveform").font(.system(size: 18, weight: .semibold)).foregroundStyle(look.onSolid)
                .frame(width: 42, height: 42)
                .background(look.solid, in: Circle())
                .padding(6)
                .modifier(Taps(link: .page("voice"), on: live))
                .accessibilityLabel("Voice")
        }
        .frame(height: 54)
        .background(look.text.opacity(0.08), in: Capsule())
        .overlay(Capsule().strokeBorder(look.text.opacity(0.2), lineWidth: 1))
    }
}

// MARK: - pieces

/// Counts down by itself; 0:00 once it's over.
private struct TimerText: View {
    let end: Date
    let now: Date
    var body: some View {
        if end > now { Text(timerInterval: now...end, countsDown: true).monospacedDigit() } else { Text("0:00").monospacedDigit() }
    }
}

struct Sparkline: Shape {
    let values: [Double]
    func path(in r: CGRect) -> Path {
        guard values.count > 1, let lo = values.min(), let hi = values.max() else { return Path() }
        return Path { p in
            for (k, v) in values.enumerated() {
                let x = r.minX + r.width * CGFloat(k) / CGFloat(values.count - 1)
                let y = hi > lo ? r.maxY - r.height * CGFloat((v - lo) / (hi - lo)) : r.midY
                if k == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
            }
        }
    }
}

private struct Bar: View {
    let fraction: Double
    let color: Color
    @Environment(\.widgetLook) private var look
    var body: some View {
        GeometryReader { g in
            Capsule().fill(look.track)
                .overlay(alignment: .leading) { Capsule().fill(color).frame(width: max(4, g.size.width * fraction)) }
        }
        .frame(height: 4)
        .widgetAccentable()
    }
}

struct RingShape: View {
    let fraction: Double
    let color: Color
    let track: Color
    let width: CGFloat
    var body: some View {
        ZStack {
            Circle().stroke(track, lineWidth: width)
            Circle().trim(from: 0, to: max(0.01, min(1, fraction)))
                .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(width / 2)
    }
}

/// What items say in words, shared by the Home and Lock Screens.
enum WidgetWords {
    static func number(_ i: WidgetItem) -> String {
        guard let v = i.value else { return i.date.map { "\(WidgetDates.days(to: $0))" } ?? "–" }
        if let t = i.total { return "\(v) / \(WidgetNumber.short(t))" }
        guard let u = i.unit, !v.contains(u) else { return v }
        return ["$", "£", "€", "¥"].contains(u) ? u + v : u == "%" || u == "°" ? v + u : "\(v) \(u)"
    }

    static func next(_ v: WidgetValue?, _ now: Date) -> WidgetRow? { v?.rows?.first { ($0.end ?? .distantFuture) > now } }

    /// "2:30 pm", "Tomorrow, 9:00", "Friday, all day"
    static func when(_ e: WidgetRow, _ now: Date) -> String {
        guard let d = e.date else { return e.detail ?? "" }
        let cal = Calendar.current, allDay = e.detail == "all-day"
        let time = allDay ? "all day" : d.formatted(date: .omitted, time: .shortened)
        let days = WidgetDates.days(to: max(d, now), from: now)
        switch days {
        case 0: return allDay ? "Today" : d <= now ? "Now" : time
        case 1: return "Tomorrow, \(time)"
        case 2...6: return "\(d.formatted(.dateTime.weekday(.wide))), \(time)"
        default: return "\(cal.component(.day, from: d)) \(d.formatted(.dateTime.month(.wide))), \(time)"
        }
    }

    /// How close a day is, as part of a ring (a month away is empty).
    static func near(_ d: Date?, _ now: Date) -> Double {
        guard let d else { return 0 }
        return max(0.03, 1 - min(1, Double(max(0, WidgetDates.days(to: d, from: now))) / 30))
    }

    /// The Lock Screen's few lines.
    static func lines(_ doc: WidgetDoc, _ values: [String: WidgetValue], _ now: Date) -> [String] {
        var out: [String] = []
        for i in doc.allItems {
            let v = i.source.flatMap { values[$0] }
            switch i.kind {
            case .event: if let e = next(v, now) { out += [e.text, when(e, now)] }
            case .weather: if let t = v?.text { out.append([t, v?.detail?.components(separatedBy: ",").first].compactMap { $0 }.joined(separator: ", ")) }
            case .countdown: let c = WidgetDates.countdown(i, now: now); out.append("\(c.number) \(c.words)")
            case .number, .progress, .ring: out.append([number(i), i.label].compactMap { $0 }.joined(separator: " "))
            case .web, .spending, .download, .pc, .routine: if let t = v?.text { out.append([t, i.label ?? v?.title].compactMap { $0 }.joined(separator: " ")) }
            case .report, .resume: if let t = v?.title { out.append(t) }
            case .reminders: out += (v?.rows ?? []).filter { !$0.done }.prefix(2).map(\.text)
            case .list: out += (i.rows ?? []).filter { !$0.done }.prefix(2).map(\.text)
            case .text: if let t = i.text { out.append(t) }
            case .next: out += (v?.rows ?? []).prefix(3).map(\.text)
            case .journal: out += [v?.text.map { "\($0) entries" }, v?.title ?? "Write today"].compactMap { $0 }
            case .companion: if let t = v?.title { out.append(t) }
            default: break
            }
        }
        return out
    }

    /// A number for a round widget, a word under it, and how full its ring is.
    static func gauge(_ doc: WidgetDoc, _ values: [String: WidgetValue], _ now: Date) -> (number: String, word: String, fraction: Double?)? {
        for i in doc.allItems {
            let v = i.source.flatMap { values[$0] }
            switch i.kind {
            case .countdown: return (WidgetDates.countdown(i, now: now).number, "days", near(i.date, now))
            case .progress, .ring, .number: return (i.value ?? number(i), i.label ?? "", i.fraction.flatMap { i.kind == .number ? nil : $0 })
            case .journal: if let t = v?.text { return (t, "entries", nil) }
            case .download, .pc, .spending, .web, .weather, .routine:
                if let t = v?.text { return (t, i.kind == .weather ? "" : (i.label ?? v?.title ?? ""), v?.fraction) }
            default: break
            }
        }
        return nil
    }
}

// MARK: - the Lock Screen

struct WidgetLockView: View {
    let doc: WidgetDoc
    let values: [String: WidgetValue]
    let family: WidgetFamily
    var now = Date()

    var body: some View {
        switch family {
        case .accessoryCircular:
            if let g = WidgetWords.gauge(doc, values, now) {
                ZStack {
                    if let f = g.fraction { RingShape(fraction: f, color: .white, track: .white.opacity(0.25), width: 5).widgetAccentable() }
                    else { AccessoryWidgetBackground() }
                    VStack(spacing: -2) {
                        Text(g.number).font(.system(size: 22, weight: .medium)).monospacedDigit()
                        if !g.word.isEmpty { Text(g.word.split(separator: " ").first.map(String.init) ?? "").font(.system(size: 11)) }
                    }
                    .lineLimit(1).minimumScaleFactor(0.5).padding(9)
                }
            } else {
                ZStack { AccessoryWidgetBackground(); Image(systemName: "waveform").font(.system(size: 22, weight: .medium)) }
            }
        case .accessoryInline:
            Text(WidgetWords.lines(doc, values, now).first ?? doc.name)
        default:
            let lines = WidgetWords.lines(doc, values, now)
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array((lines.isEmpty ? [doc.name] : lines).prefix(3).enumerated()), id: \.offset) { k, t in
                    Text(t).font(k == 0 ? .headline : .subheadline).lineLimit(1).widgetAccentable(k == 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
