/*
 * UIDemoInbox.swift — screenshot mode's chats for the list: one that asks, two at work, two
 * with a new reply, quiet ones, snoozed and done ones. Only in memory: other scenes keep
 * their own chats.
 */

import Foundation
import HubKit

extension UIDemo {
    /// The list's scenes: as it is, a row swiped open, the snooze choices, the title's menu,
    /// the two other lists, and what can be undone.
    static let inboxScenes: Set<String> = ["inbox", "swipe", "snooze", "boxes", "snoozed", "done", "undone"]

    enum InboxChat: String, CaseIterable {
        case mail, heat, login, kyoto, bread, tides, moe, transformers, jumps, passport, gift, lock, wifi, pasta
        var id: UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-0000000d8e%02x", Self.allCases.firstIndex(of: self) ?? 0))! }
    }

    /// What a row says that only a running model could.
    struct InboxRow {
        let standing: ChatStanding
        let line: String
        let note: String?
    }
    static let rows: [UUID: InboxRow] = scene.map(inboxScenes.contains) != true ? [:] : [
        InboxChat.mail.id: InboxRow(standing: .asking, line: "Send it?", note: nil),
        InboxChat.heat.id: InboxRow(standing: .working, line: "Reading 5 of 12 pages", note: "2 waiting"),
        InboxChat.login.id: InboxRow(standing: .working, line: "Running tests on your PC, 14 of 16", note: "6 min"),
    ]

    /// The chat open beside the list on the unfolded Duo.
    static var besideList: UUID? { scene.map(inboxScenes.contains) == true ? InboxChat.kyoto.id : nil }

    static func inboxChats(now: Date = Date()) -> [Conversation] {
        let cal = Calendar.current, morning = cal.startOfDay(for: now)
        /// today, whatever the time is where the pictures are taken
        func ago(_ minutes: Double) -> Date { max(now.addingTimeInterval(-minutes * 60), morning.addingTimeInterval(600 - minutes)) }
        func days(_ n: Double) -> Date { now.addingTimeInterval(-n * 86_400) }
        func chat(_ which: InboxChat, _ title: String, _ question: String, _ answer: String, _ updated: Date) -> Conversation {
            var c = Conversation(id: which.id, title: title, model: model)
            c.messages = [Message(role: .user, parts: [.text(question)], createdAt: updated),
                          Message(role: .assistant, parts: [.text(answer)], createdAt: updated, modelLabel: "Qwen4 35B A3B")]
            c.updatedAt = updated
            return c
        }
        func with(_ c: Conversation, _ change: (inout Conversation) -> Void) -> Conversation { var c = c; change(&c); return c }
        let back = Inbox.snoozeChoices(now: now)
        return [
            chat(.mail, "Email the landlord", "Email the landlord about the leaking tap", "Here’s the email.", ago(2)),
            chat(.heat, "Heat pump for a 1930s house", "Which heat pump suits a 1930s house?", "", ago(4)),
            chat(.login, "Fix the login test", "The login test fails on my PC, fix it", "", ago(6)),
            with(chat(.kyoto, "Three days in Kyoto", "Plan three days in Kyoto, not too expensive", """
            Day 1: Fushimi Inari at sunrise, then Nishiki Market for lunch. Walk Gion in the evening.

            Day 2: Arashiyama early, the bamboo path before nine, then the river.

            Day 3: Kiyomizu-dera, Sannenzaka, and the train home.
            """, ago(29))) { $0.isNew = true },
            with(chat(.bread, "Sourdough starter", "When do I feed my starter?", "Feed it at noon and check again tonight.", ago(101))) { $0.isNew = true },
            chat(.tides, "Why tides come twice a day", "Why are there two high tides a day?", "The Moon pulls on the near side of the Earth more than on its centre.", ago(105)),
            chat(.moe, "How do MoE models run on a phone?", "What limits the speed most?", "Mostly **storage reads**. Each token needs a fresh set of experts.", ago(115)),
            chat(.transformers, "Explain transformers like I’m 12", "Explain transformers like I’m 12", "Imagine reading a sentence and, for every word, asking who it’s about.", days(2)),
            chat(.jumps, "Fix a SwiftUI list that jumps", "My SwiftUI List jumps when rows update", "Give each row a stable id.", days(3)),
            with(chat(.passport, "Renew passport", "How do I renew my passport?", "Photos first, then the online form.", days(1))) { $0.snoozedUntil = back.first { $0.kind == .tomorrow }?.date },
            with(chat(.gift, "Birthday ideas for Sam", "Birthday ideas for Sam", "A pottery class for two.", days(4))) { $0.snoozedUntil = back.last?.date.addingTimeInterval(60) },
            with(chat(.lock, "Which bike lock", "Which bike lock should I get?", "A folding one is easier to carry.", days(9))) { $0.doneAt = days(9) },
            with(chat(.wifi, "Wi-Fi drops in the kitchen", "The Wi-Fi drops in the kitchen", "Move it to channel 11.", days(12))) { $0.doneAt = days(12) },
            with(chat(.pasta, "Pasta for eight", "Pasta for eight people", "Two trays, 35 minutes at 190.", days(14))) { $0.doneAt = days(14) },
        ]
    }
}
