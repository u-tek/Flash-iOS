/*
 * ProfileRules.swift — what a profile does by itself: when the app opens, an answer is done, a
 * page opens, or at a time. At a time it's a notification that does it when it's tapped: an app
 * that isn't open can't do things.
 */

import Foundation
import Observation
import UserNotifications
import HubKit

@MainActor
final class ProfileRules {
    static let shared = ProfileRules()
    private static let prefix = "profile-rule:"
    private var last: [String: Date] = [:]

    enum Event { case opens, answer(String, chat: UUID), page(String) }

    func happened(_ e: Event) {
        guard let p = ProfileShelf.shared.current, !p.rules.isEmpty else { return }
        for r in p.rules {
            switch (r.when, e) {
            case (.opens, .opens):
                // back and forth between apps isn't opening it again
                guard Date().timeIntervalSince(last[r.id] ?? .distantPast) > 900 else { continue }
                go(r)
            case (.answer, .answer(let text, let chat)):
                // a question of its own would answer itself for ever
                if case .ask = r.does { continue }
                go(r, answer: text, chat: chat)
            case (.page(let id), .page(let now)) where id == now:
                if case .open(let to) = r.does, to == now { continue }
                guard Date().timeIntervalSince(last[r.id] ?? .distantPast) > 2 else { continue }
                go(r)
            default: continue
            }
        }
    }

    /// `byHand`: its notification was tapped.
    private func go(_ r: AppProfile.Rule, answer: String = "", chat: UUID? = nil, byHand: Bool = false) {
        last[r.id] = Date()
        // a question nobody pressed for can cost money: that's asked once
        if case .ask = r.does, !byHand, let id = ProfileShelf.shared.active, !ProfileShelf.shared.isAllowed("ai", id) {
            Task { if await ProfileShelf.shared.permit("ai", id) { go(r, answer: answer, chat: chat, byHand: true) } }
            return
        }
        ProfileDeeds.run(r.does, title: r.id.replacingOccurrences(of: "-", with: " ").capitalized, answer: answer, chat: chat)
    }

    /// The notifications of the profile that's on, and only those.
    func plan() {
        let center = UNUserNotificationCenter.current(), p = ProfileShelf.shared.current
        Task {
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.prefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            guard let p, !UIDemo.isOn else { return }
            let timed = p.rules.filter { if case .time = $0.when { return true }; return false }
            guard !timed.isEmpty, (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            for r in timed {
                guard case .time(let m, let days) = r.when else { continue }
                for d in days.isEmpty ? [0] : days.sorted() {
                    var at = DateComponents(hour: m / 60, minute: m % 60)
                    if d > 0 { at.weekday = d }
                    let c = UNMutableNotificationContent()
                    c.title = r.id.replacingOccurrences(of: "-", with: " ").capitalized
                    c.body = p.name
                    c.sound = .default
                    c.userInfo = ["profileRule": r.id, "profile": p.id.uuidString]
                    try? await center.add(UNNotificationRequest(identifier: "\(Self.prefix)\(p.id):\(r.id):\(d)", content: c, trigger: UNCalendarNotificationTrigger(dateMatching: at, repeats: true)))
                }
            }
        }
    }

    /// Its notification was tapped.
    func tapped(_ info: [AnyHashable: Any]) -> Bool {
        guard let id = info["profileRule"] as? String, let p = ProfileShelf.shared.profile((info["profile"] as? String).flatMap(UUID.init)) else { return false }
        ProfileShelf.shared.wear(p.id)
        if let r = p.rules.first(where: { $0.id == id }) { go(r, byHand: true) }
        return true
    }
}
