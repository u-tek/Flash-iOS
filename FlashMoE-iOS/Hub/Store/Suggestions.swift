/*
 * Suggestions.swift — the few questions under "What's on your mind?", fresh each time.
 *
 * Shown at once from a pool picked by the time of day and the day (so they change through
 * the day and differ from yesterday's). Then, where Apple Intelligence is on, its small
 * on-device model writes four for right now, from the time and the titles of your recent
 * chats; nothing leaves the phone. They're kept for the rest of that part of the day.
 */

import Foundation
import Observation
#if canImport(FoundationModels)
import FoundationModels
#endif

@MainActor
@Observable
final class HomeSuggestions {
    static let shared = HomeSuggestions()

    struct Item: Codable, Hashable {
        let tag: String
        let text: String
    }

    private(set) var items: [Item] = []
    private var working = false

    private static let cacheKey = "hub.home.suggestions"
    private struct Cache: Codable { let slot: String; let items: [Item] }

    private init() {
        items = Self.cached(for: Self.slot()) ?? Self.fromPool(Self.slot())
    }

    /// Fill in for now: the saved ones for this part of the day, else the pool, then (once
    /// per part of the day) the on-device model's.
    func refresh(recent: [String]) async {
        let slot = Self.slot()
        if UIDemo.isOn { items = Self.fromPool("demo"); return }
        if let c = Self.cached(for: slot) { items = c; return }
        items = Self.fromPool(slot)
        guard !working else { return }
        working = true
        defer { working = false }
        if let made = await Self.generate(recent: recent), made.count >= 3 {
            items = made
            if let d = try? JSONEncoder().encode(Cache(slot: slot, items: made)) {
                UserDefaults.standard.set(d, forKey: Self.cacheKey)
            }
        }
    }

    // MARK: time

    enum DayPart: String { case morning, afternoon, evening, night }

    static func dayPart(_ date: Date = .now) -> DayPart {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: return .morning
        case 12..<17: return .afternoon
        case 17..<22: return .evening
        default: return .night
        }
    }

    /// "2026-353-evening": one set per part of each day.
    static func slot(_ date: Date = .now) -> String {
        let cal = Calendar.current
        let day = cal.ordinality(of: .day, in: .year, for: date) ?? 0
        return "\(cal.component(.year, from: date))-\(day)-\(dayPart(date).rawValue)"
    }

    private static func cached(for slot: String) -> [Item]? {
        guard let d = UserDefaults.standard.data(forKey: cacheKey),
              let c = try? JSONDecoder().decode(Cache.self, from: d), c.slot == slot, !c.items.isEmpty else { return nil }
        return c.items
    }

    // MARK: the on-device model

    private static func generate(recent: [String]) async -> [Item]? {
#if canImport(FoundationModels)
        guard AppleIntelligence.unavailableReason == nil else { return nil }
        let now = Date.now
        let when = "\(now.formatted(.dateTime.weekday(.wide))) \(dayPart(now).rawValue), \(now.formatted(.dateTime.month(.wide)))"
        var prompt = "It is \(when).\n"
        let titles = recent.filter { !$0.isEmpty }.prefix(6)
        if !titles.isEmpty { prompt += "Recent chats: " + titles.joined(separator: "; ") + "\n" }
        prompt += """
        Suggest 4 things this person might ask an AI assistant right now. Make them specific and varied: \
        one practical for this time of day, one to learn something, one creative, and one that follows up a recent chat \
        if there is one. Each question at most 9 words. One per line, as: Tag | question. The tag is one word.
        """
        let session = LanguageModelSession(instructions: "You write short, useful prompt suggestions. Reply with the lines only.")
        guard let r = try? await session.respond(to: prompt) else { return nil }
        let out: [Item] = r.content.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { return nil }
            let tag = parts[0].trimmingCharacters(in: CharacterSet(charactersIn: "-*0123456789. "))
            let text = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"“”*"))
            guard !tag.isEmpty, tag.count <= 12, text.count >= 8, text.count <= 90 else { return nil }
            return Item(tag: tag.prefix(1).uppercased() + tag.dropFirst().lowercased(), text: text)
        }
        return out.isEmpty ? nil : Array(out.prefix(4))
#else
        return nil
#endif
    }

    // MARK: the pool

    /// Four from the pool: two for this part of the day and two from anywhere, chosen by
    /// the slot so they change through the day.
    static func fromPool(_ slot: String) -> [Item] {
        var rng = SeededRandom(seed: UInt64(truncatingIfNeeded: slot.hashValueStable))
        let part = slot == "demo" ? DayPart.evening : dayPart()
        let timed = (byPart[part] ?? []).shuffled(using: &rng)
        let general = anytime.shuffled(using: &rng)
        var out = Array(timed.prefix(2))
        for g in general where out.count < 4 && !out.contains(where: { $0.tag == g.tag }) { out.append(g) }
        return out.shuffled(using: &rng)
    }

    private static func item(_ tag: String, _ text: String) -> Item { Item(tag: tag, text: text) }

    private static let byPart: [DayPart: [Item]] = [
        .morning: [
            item("News", "What's the biggest news this morning?"),
            item("Plan", "Help me plan a focused day in three blocks"),
            item("Cook", "A high-protein breakfast in ten minutes"),
            item("Move", "A 15-minute workout with no equipment"),
            item("Work", "Turn my to-do list into priorities"),
            item("Weather", "Do I need a jacket today?"),
        ],
        .afternoon: [
            item("Focus", "Beat the 3pm slump without coffee"),
            item("Work", "Write a polite follow-up email"),
            item("News", "What's happening in tech today?"),
            item("Cook", "What can I make with rice, eggs and spinach?"),
            item("Learn", "Explain inflation like I'm busy"),
            item("Money", "Is a high-yield savings account worth it?"),
        ],
        .evening: [
            item("Cook", "A quick dinner with chicken and whatever's left"),
            item("Watch", "A movie for tonight, not too long"),
            item("Plan", "Plan a weekend trip within three hours' drive"),
            item("Unwind", "A ten-minute wind-down routine"),
            item("Learn", "What happened in history on this day?"),
            item("Games", "A two-player game we can play with paper"),
        ],
        .night: [
            item("Sleep", "Why can't I fall asleep, and what helps?"),
            item("Think", "A good question to journal about tonight"),
            item("Space", "What's visible in the night sky this week?"),
            item("Story", "Tell me a short story with a twist"),
            item("Learn", "How do dreams work?"),
            item("Plan", "Tomorrow's three most important things"),
        ],
    ]

    private static let anytime: [Item] = [
        item("Learn", "How do mixture-of-experts models run on a phone?"),
        item("Build", "A single-file HTML game I can play with taps"),
        item("Draw", "An SVG of a fox reading under a lamp"),
        item("Travel", "Three days in Kyoto on a budget"),
        item("Explain", "How do noise-cancelling headphones work?"),
        item("Write", "A birthday message that isn't cheesy"),
        item("Fix", "Why does my phone battery drain overnight?"),
        item("Science", "What would happen if the Moon disappeared?"),
        item("Money", "A simple budget for a $4,000 month"),
        item("Code", "A Python script that renames photos by date"),
        item("Learn", "Teach me one useful Spanish phrase a day"),
        item("Health", "How much water do I actually need?"),
        item("Think", "Steelman both sides of remote work"),
        item("Create", "Name ideas for a small coffee cart"),
        item("History", "Why did the Bronze Age collapse?"),
        item("Garden", "Herbs that grow well on a windowsill"),
        item("Explain", "What is a black hole made of?"),
        item("Research", "Compare e-bikes under $1,500"),
    ]
}

/// A small fixed-seed generator so the pool's pick is the same for the same slot.
private struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return state
    }
}

private extension String {
    /// A hash that's the same on every launch (Swift's hashValue isn't).
    var hashValueStable: Int {
        var h: UInt64 = 1469598103934665603
        for b in utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return Int(truncatingIfNeeded: h)
    }
}
