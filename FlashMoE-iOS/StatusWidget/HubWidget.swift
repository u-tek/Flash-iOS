// The widgets the user makes by asking (HubKit's WidgetDoc), on the Home and Lock Screens,
// and the voice button. Shared/WidgetCanvas draws them; this gets them on iOS's schedule.

import AppIntents
import HubKit
import SwiftUI
import WidgetKit

struct HubWidget: Widget {
    static let kind = "hub.widget"   // the app reloads it by this name (WidgetShelf)

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: PickWidgetIntent.self, provider: HubWidgetProvider()) { entry in
            HubWidgetView(entry: entry)
        }
        .configurationDisplayName("Flash-MoE")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

struct HubWidgetEntry: TimelineEntry {
    let date: Date
    let doc: WidgetDoc
    let values: [String: WidgetValue]
}

struct HubWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> HubWidgetEntry {
        HubWidgetEntry(date: Date(), doc: WidgetStarters.all[0], values: [:])
    }

    func snapshot(for configuration: PickWidgetIntent, in context: Context) async -> HubWidgetEntry {
        let doc = Self.doc(configuration)
        if context.isPreview { return HubWidgetEntry(date: Date(), doc: doc, values: WidgetRefresh.saved()) }   // the gallery wants it at once
        let values = await WidgetRefresh.values(for: [doc])
        return HubWidgetEntry(date: Date(), doc: doc, values: values)
    }

    func timeline(for configuration: PickWidgetIntent, in context: Context) async -> Timeline<HubWidgetEntry> {
        let doc = Self.doc(configuration)
        let values = await WidgetRefresh.values(for: [doc])
        let now = Date(), cal = Calendar.current
        noteSeen(context.family)

        // drawn again when the day changes, and when an event ends
        let next = now.addingTimeInterval(doc.allItems.contains { $0.isLive } ? 30 * 60 : 4 * 3600)
        var times = [now]
        if let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) { times.append(midnight) }
        for row in values["event"]?.rows ?? [] where doc.allItems.contains(where: { $0.kind == .event }) {
            times += [row.date, row.end].compactMap { $0 }.filter { $0 > now && $0 < now.addingTimeInterval(86_400) }
        }
        let entries = Set(times).sorted().prefix(12).map { HubWidgetEntry(date: $0, doc: doc, values: values) }
        return Timeline(entries: entries, policy: .after(next))
    }

    private static func doc(_ c: PickWidgetIntent) -> WidgetDoc {
        let all = WidgetStorage.docs()
        return all.first { $0.id.uuidString == c.widget?.id } ?? all.first ?? WidgetStarters.all[0]
    }

    /// Told to the app, for its report: that iOS runs this, and whether it can see the widgets.
    private func noteSeen(_ family: WidgetFamily) {
        let old = WidgetStorage.load(WidgetSeen.self, .seen)
        let found = WidgetStorage.load(WidgetFile.self, .widgets) != nil
        let families = Set((old?.families ?? []) + ["\(family)"])
        WidgetStorage.save(WidgetSeen(via: WidgetStorage.route + (found ? "" : ", no widgets there"), families: families.sorted()), .seen)
    }
}

struct HubWidgetView: View {
    let entry: HubWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .systemSmall, .systemMedium, .systemLarge:
                WidgetCanvas(doc: entry.doc, values: entry.values, size: size, now: entry.date)
                    .containerBackground(for: .widget) { WidgetBackdrop(doc: entry.doc) }
            default:
                WidgetLockView(doc: entry.doc, values: entry.values, family: family, now: entry.date)
                    .containerBackground(for: .widget) { Color.clear }
            }
        }
        .widgetURL(url)
    }

    private var size: WidgetSize { family == .systemSmall ? .small : family == .systemLarge ? .large : .medium }

    /// Where a tap that isn't on a part of it goes: the thing it's about, or its chat.
    private var url: URL {
        if let l = WidgetLink(words: entry.doc.open) { return l.url }
        let alone = family != .systemMedium && family != .systemLarge || entry.doc.items.count == 1
        if alone, let i = entry.doc.items.first, let l = WidgetLink.of(i, i.source.flatMap { entry.values[$0] }) { return l.url }
        return WidgetLink.widget(entry.doc.id).url
    }
}

/// Speak, from the Lock Screen's corner, Control Center or the Action button.
struct VoiceControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "hub.voice") {
            ControlWidgetButton(action: TalkIntent()) { Label("Speak", systemImage: "waveform") }
        }
        .displayName("Speak")
    }
}
