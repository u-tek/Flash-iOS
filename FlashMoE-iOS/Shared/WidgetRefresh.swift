// WidgetRefresh — gets what the widgets show from the phone and the web: the next events,
// reminders, the weather, a number on a page, a picture. Used by the widget extension on
// its own schedule and by the app's previews. The app's own numbers come from its feed.

import EventKit
import Foundation
import HubKit
import ImageIO
import UniformTypeIdentifiers

enum WidgetRefresh {
    typealias Values = [String: WidgetValue]

    /// What's saved already, without fetching anything.
    static func saved() -> Values {
        (WidgetStorage.load(Values.self, .live) ?? [:]).merging(WidgetStorage.load(Values.self, .feed) ?? [:]) { _, app in app }
    }

    /// Everything these widgets show. Pages, pictures and the weather are fetched again when
    /// older than `maxAge`; what can't be fetched keeps its last value.
    static func values(for docs: [WidgetDoc], maxAge: TimeInterval = 20 * 60) async -> Values {
        let old = saved()
        var wanted: [String: WidgetItem] = [:]
        for i in docs.flatMap(\.allItems) where i.isLive { if let s = i.source, wanted[s] == nil { wanted[s] = i } }
        guard !wanted.isEmpty else { return old }

        var fresh: Values = [:]
        await withTaskGroup(of: (String, WidgetValue?).self) { group in
            for (key, item) in wanted {
                let was = old[key]
                let local = item.kind == .event || item.kind == .reminders
                if !local, let at = was?.fetched, Date().timeIntervalSince(at) < maxAge { continue }
                group.addTask { (key, await fetch(item, was)) }
            }
            for await (key, v) in group { if let v { fresh[key] = v } }
        }
        guard !fresh.isEmpty else { return old }
        // the other side may have saved meanwhile
        var live = WidgetStorage.load(Values.self, .live) ?? [:]
        live.merge(fresh) { _, new in new }
        if live.count > 80 {   // widgets that are long gone
            let keep = live.sorted { ($0.value.fetched ?? .distantPast) > ($1.value.fetched ?? .distantPast) }.prefix(60)
            live = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        WidgetStorage.save(live, .live)
        return old.merging(fresh) { _, new in new }
    }

    private static func fetch(_ i: WidgetItem, _ was: WidgetValue?) async -> WidgetValue? {
        switch i.kind {
        case .event: return events()
        case .reminders: return await reminders(i.name, was)
        case .weather: return await weather(i.place)
        case .web: return await number(i, was)
        case .image: return await picture(i.url)
        default: return nil
        }
    }

    // MARK: calendar and reminders

    private static func events() -> WidgetValue {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return WidgetValue(needs: "ask", fetched: Date()) }
        let s = EKEventStore(), now = Date(), cal = Calendar.current
        guard let end = cal.date(byAdding: .day, value: 14, to: now) else { return WidgetValue(fetched: now) }
        // an all-day event doesn't hide the day's next meeting
        func when(_ e: EKEvent) -> Date { e.isAllDay ? cal.startOfDay(for: max(e.startDate, now)).addingTimeInterval(86_399) : e.startDate }
        let list = s.events(matching: s.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { $0.endDate > now }.sorted { when($0) < when($1) }.prefix(12)
        return WidgetValue(rows: list.map { e in
            WidgetRow(id: e.eventIdentifier ?? UUID().uuidString, text: e.title ?? "", detail: e.isAllDay ? "all-day" : e.location.flatMap { $0.isEmpty ? nil : $0 },
                      date: e.startDate, end: e.endDate)
        }, fetched: now)
    }

    private static func reminders(_ list: String?, _ was: WidgetValue?) async -> WidgetValue {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return WidgetValue(needs: "ask", fetched: Date()) }
        let s = EKEventStore()
        var lists: [EKCalendar]?
        if let list, !list.isEmpty {
            let named = s.calendars(for: .reminder).filter { $0.title.localizedCaseInsensitiveCompare(list) == .orderedSame }
            if !named.isEmpty { lists = named }
        }
        let predicate = s.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: lists)
        var rows: [WidgetRow] = await withCheckedContinuation { cont in
            _ = s.fetchReminders(matching: predicate) { found in
                cont.resume(returning: (found ?? []).map { r in
                    WidgetRow(id: r.calendarItemIdentifier, text: r.title ?? "", date: r.dueDateComponents.flatMap { Calendar.current.date(from: $0) })
                })
            }
        }
        withExtendedLifetime(s) {}   // it has to outlive the fetch
        rows.sort { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
        rows = Array(rows.prefix(20))
        // the ones just ticked stay a while, crossed out
        for (k, r) in (was?.rows ?? []).enumerated() where r.done && (r.end ?? .distantPast).timeIntervalSinceNow > -600 && !rows.contains(where: { $0.id == r.id }) {
            rows.insert(r, at: min(k, rows.count))
        }
        return WidgetValue(rows: rows, fetched: Date())
    }

    /// Ticks a reminder off (or back on).
    static func tickReminder(_ id: String) {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return }
        let s = EKEventStore()
        guard let r = s.calendarItem(withIdentifier: id) as? EKReminder else { return }
        r.isCompleted.toggle()
        guard (try? s.save(r, commit: true)) != nil else { return }
        var live = WidgetStorage.load(Values.self, .live) ?? [:]
        for (key, v) in live where key.hasPrefix("reminders:") {
            guard let k = v.rows?.firstIndex(where: { $0.id == id }) else { continue }
            live[key]?.rows?[k].done = r.isCompleted
            live[key]?.rows?[k].end = r.isCompleted ? Date() : nil
        }
        WidgetStorage.save(live, .live)
    }

    // MARK: the web

    private static func get(_ url: URL?, limit: Int = 4_000_000) async -> Data? {
        guard let url else { return nil }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        r.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
                   forHTTPHeaderField: "User-Agent")
        guard let (d, res) = try? await URLSession.shared.data(for: r), (res as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false,
              d.count <= limit else { return nil }
        return d
    }

    /// The city the phone's clock is set to, when no place was named.
    static var homeCity: String {
        (TimeZone.current.identifier.split(separator: "/").last.map(String.init) ?? "London").replacingOccurrences(of: "_", with: " ")
    }

    private static func weather(_ place: String?) async -> WidgetValue? {
        let name = place.flatMap { $0.isEmpty ? nil : $0 } ?? homeCity
        guard let d = await get(WidgetWeather.placeURL(name)), let j = JSONValue.parse(d), let p = WidgetWeather.place(j),
              let w = await get(WidgetWeather.url(lat: p.lat, lon: p.lon, fahrenheit: Locale.current.measurementSystem == .us)),
              let now = JSONValue.parse(w) else { return nil }
        return WidgetWeather.value(now, place: p.name.isEmpty ? name : p.name)
    }

    private static func number(_ i: WidgetItem, _ was: WidgetValue?) async -> WidgetValue? {
        guard let d = await get(i.url.flatMap(URL.init(string:))),
              let n = WidgetNumber.pick(String(decoding: d, as: UTF8.self), find: i.find) else { return nil }
        return WidgetNumber.remember(n, label: nil, after: was)
    }

    /// A picture, made small enough for a widget's memory.
    private static func picture(_ url: String?) async -> WidgetValue? {
        guard let d = await get(url.flatMap(URL.init(string:)), limit: 20_000_000), let src = CGImageSourceCreateWithData(d as CFData, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                       kCGImageSourceCreateThumbnailWithTransform: true,
                                                                       kCGImageSourceThumbnailMaxPixelSize: 800] as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, small, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? WidgetValue(image: out as Data, fetched: Date()) : nil
    }
}
