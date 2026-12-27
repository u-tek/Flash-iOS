import Foundation

/*
 * Notices.swift — the words of what shows outside the app: a question that waits for a yes in
 * a notification, and how many pages of a research have been read on the Lock Screen.
 */

/// What the AI wants to do, as a notification with a button that lets it.
public struct ApprovalNotice: Equatable, Sendable {
    /// The chat it's in.
    public var title: String
    /// "Send an email?"
    public var question: String
    /// What it would do it with: "dana@example.com · Friday · See you at eight".
    public var body: String
    /// The word on the button. nil when there's more to read than a notification shows: then only
    /// the chat has a button.
    public var verb: String?

    /// `status`: what the tool says while it runs ("Sending an email…"). `arguments`: its JSON.
    public init(chat: String, status: String, arguments: String, room: Int = 600) {
        title = chat
        let asked = Inbox.question(status), all = Inbox.details(arguments) ?? ""
        question = asked ?? "Allow this action?"
        let fits = all.count <= room
        body = fits ? all : all.prefix(room).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        verb = fits ? asked?.split(separator: " ").first.map(String.init) ?? "Allow" : nil
    }

    /// iOS wants the buttons a notification can have named before it's shown.
    public var category: String { Self.category(verb) }
    public static func category(_ verb: String?) -> String { verb.map { "approve.\($0)" } ?? "approve" }
    /// Every word a button can have.
    public static let verbs: [String] = Set(Inbox.asks.values).union(["Allow"]).sorted()
}

/// The pages of a research: one mark each, until there are too many to tell apart.
public struct PageMarks: Codable, Hashable, Sendable {
    public var done: Int
    public var of: Int
    /// More than this is one bar.
    public static let most = 30

    public init(done: Int, of: Int) { self.of = max(1, of); self.done = min(max(0, done), max(1, of)) }

    /// nil while there's nothing to read yet, or only one thing.
    public init?(_ job: ResearchJob) {
        guard job.kind != .document, job.pages.count > 1 else { return nil }
        self.init(done: job.pages.filter { $0.opened && $0.parts.isEmpty }.count, of: job.pages.count)
    }

    public var isBar: Bool { of > Self.most }
    public var share: Double { Double(done) / Double(of) }
}

/// How much was written on each of the last days, as a grid of squares: a column is a week.
public enum DaySquares {
    /// 0...1 for each day, oldest first and today last.
    public static func levels(_ days: [Date: Int], today: Date = Date(), count: Int = 63, calendar: Calendar = .current) -> [Double] {
        let last = calendar.startOfDay(for: today)
        let words = (0..<count).reversed().map { n in calendar.date(byAdding: .day, value: -n, to: last).flatMap { days[calendar.startOfDay(for: $0)] } ?? 0 }
        guard let most = words.max(), most > 0 else { return words.map { _ in 0 } }
        // four steps, so a short entry next to a very long one is still seen
        return words.map { $0 == 0 ? 0 : max(0.4, (Double($0) / Double(most) * 5).rounded(.up) / 5) }
    }
}
