/*
 * Visits.swift — the pages you opened in the browser, kept on this phone only: the places
 * on its start page come from them. What a model opens isn't counted.
 */

import Foundation
import Observation
import UIKit
import HubKit

@MainActor
@Observable
final class Visits {
    static let shared = Visits()

    struct Visit: Codable, Identifiable, Equatable {
        var id = UUID()
        var url: URL
        var title: String
        var at: Date
        /// The colour the site gives itself, 0xRRGGBB.
        var ink: Int?

        var host: String { Visits.host(url) }
    }

    /// A site on the start page.
    struct Place: Identifiable, Equatable {
        let host: String
        let url: URL
        var ink: Int?
        var id: String { host }
    }

    private(set) var all: [Visit] = []   // newest first
    private let file = HubPaths.dir("browser").appendingPathComponent("visits.json")

    private init() {
        if let d = try? Data(contentsOf: file), let v = try? JSONDecoder().decode([Visit].self, from: d) { all = v }
    }

    func add(_ url: URL, title: String, ink: UIColor?) {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host() != nil else { return }
        // the same page again the same day is one visit
        all.removeAll { $0.url == url && Calendar.current.isDateInToday($0.at) }
        all.insert(Visit(url: url, title: title.isEmpty ? Self.host(url) : title, at: Date(), ink: ink.flatMap(Self.number)), at: 0)
        if all.count > 400 { all.removeLast(all.count - 400) }
        save()
    }

    func forget(_ v: Visit) { all.removeAll { $0.id == v.id }; save() }
    func clear() { all = []; save() }

    private func save() {
        let now = all, file = self.file
        Task.detached(priority: .utility) {
            if let d = try? JSONEncoder().encode(now) { try? d.write(to: file, options: .atomic) }
        }
    }

    /// The sites opened most in the last month, then a few to start with.
    var places: [Place] {
        let since = Date().addingTimeInterval(-30 * 86400)
        var count: [String: Int] = [:], newest: [String: Visit] = [:], order: [String] = []
        for v in all where v.at > since {
            if newest[v.host] == nil { newest[v.host] = v; order.append(v.host) }
            count[v.host, default: 0] += 1
        }
        let mine = order.enumerated().sorted { (count[$0.element]!, -$0.offset) > (count[$1.element]!, -$1.offset) }.compactMap { o -> Place? in
            guard let v = newest[o.element], var c = URLComponents(url: v.url, resolvingAgainstBaseURL: false) else { return nil }
            c.path = "/"; c.query = nil; c.fragment = nil
            return c.url.map { Place(host: o.element, url: $0, ink: v.ink) }
        }
        let start = ["en.wikipedia.org", "youtube.com", "reddit.com", "github.com", "maps.apple.com", "huggingface.co", "bbc.com", "archive.org"]
            .filter { count[$0] == nil }.map { Place(host: $0, url: URL(string: "https://\($0)/")!) }
        return Array((mine + start).prefix(8))
    }

    /// Pages whose name or address has these words in it.
    func find(_ words: String) -> [Visit] {
        var seen = Set<URL>()
        return Array(all.lazy.filter { ($0.title.localizedStandardContains(words) || $0.url.absoluteString.localizedCaseInsensitiveContains(words)) && seen.insert($0.url).inserted }.prefix(8))
    }

    nonisolated static func host(_ url: URL) -> String {
        let h = url.host()?.lowercased() ?? ""
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    private static func number(_ c: UIColor) -> Int? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard c.getRed(&r, green: &g, blue: &b, alpha: &a), a > 0.5 else { return nil }
        func part(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return part(r) << 16 | part(g) << 8 | part(b)
    }
}
