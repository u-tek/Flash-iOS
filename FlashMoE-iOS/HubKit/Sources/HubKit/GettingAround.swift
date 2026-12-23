/*
 * GettingAround.swift — distances, travel times and Apple Maps links in words, for the
 * places and directions tools.
 */

import Foundation

public enum GettingAround {
    public enum Way: String, Sendable, CaseIterable {
        case driving, walking, transit

        /// What a model may call it.
        public init?(asked s: String?) {
            guard let s = s?.lowercased().trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
            switch s {
            case "driving", "drive", "car", "by car", "automobile", "taxi": self = .driving
            case "walking", "walk", "foot", "on foot", "by foot": self = .walking
            case "transit", "public transport", "public transit", "public transportation", "bus", "train", "subway", "metro", "tram": self = .transit
            default: return nil
            }
        }

        var flag: String {
            switch self {
            case .driving: return "d"
            case .walking: return "w"
            case .transit: return "r"
            }
        }
    }

    /// "850 m", "1.2 km", "14 km"; "400 ft", "0.8 mi", "12 mi".
    public static func distance(_ metres: Double, miles: Bool) -> String {
        guard metres.isFinite, metres >= 0 else { return "?" }
        if miles {
            let mi = metres / 1609.344
            if mi < 0.1 { return "\(Int((metres * 3.28084 / 10).rounded()) * 10) ft" }
            return mi < 9.95 ? String(format: "%.1f mi", mi) : "\(Int(mi.rounded())) mi"
        }
        if metres < 995 { return "\(Int((metres / 10).rounded()) * 10) m" }
        let km = metres / 1000
        return km < 9.95 ? String(format: "%.1f km", km) : "\(Int(km.rounded())) km"
    }

    /// "1 min", "35 min", "1 h 20 min", "3 h"
    public static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "?" }
        let m = max(1, Int((seconds / 60).rounded()))
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    /// Opens the place in Apple Maps.
    public static func placeLink(_ name: String, latitude: Double, longitude: Double) -> String {
        link([("q", name), ("ll", point(latitude, longitude))])
    }

    /// Opens the way there in Apple Maps. `from` is left out when it's where the phone is:
    /// Maps starts there by itself, and the position doesn't end up in the chat.
    public static func directionsLink(from: (latitude: Double, longitude: Double)?, to: (latitude: Double, longitude: Double), way: Way?) -> String {
        var q: [(String, String)] = []
        if let from { q.append(("saddr", point(from.latitude, from.longitude))) }
        q.append(("daddr", point(to.latitude, to.longitude)))
        if let way { q.append(("dirflg", way.flag)) }
        return link(q)
    }

    private static func point(_ lat: Double, _ lon: Double) -> String { String(format: "%.5f,%.5f", lat, lon) }

    /// Every character that could end a Markdown link or split the query is written as %XX.
    private static func link(_ query: [(String, String)]) -> String {
        "https://maps.apple.com/?" + query.map { "\($0.0)=\($0.1.queryEncoded(keeping: ","))" }.joined(separator: "&")
    }
}

/// Who a text or an email goes to, as a model or a person writes it.
public enum Recipient: Sendable, Equatable {
    case email(String), phone(String), name(String)

    public init?(_ raw: String) {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // "Sam Lee <sam@example.com>"
        if s.hasSuffix(">"), let open = s.lastIndex(of: "<") { s = String(s[s.index(after: open)...].dropLast()) }
        for scheme in ["mailto:", "tel:", "sms:"] where s.lowercased().hasPrefix(scheme) { s = String(s.dropFirst(scheme.count)) }
        guard !s.isEmpty else { return nil }
        if s.contains("@"), !s.contains(" ") { self = .email(s); return }
        let digits = s.filter(\.isNumber).count
        if digits >= 3, s.allSatisfy({ $0.isNumber || "+-(). \u{00A0}".contains($0) }) { self = .phone(s); return }
        self = .name(s)
    }

    /// A list, or one string with commas or semicolons between them.
    public static func list(_ v: JSONValue?) -> [Recipient] {
        let raw = v?.arrayValue?.compactMap(\.stringValue) ?? v?.stringValue.map { [$0] } ?? []
        return raw.flatMap { $0.split(whereSeparator: { ",;\n".contains($0) }) }.compactMap { Recipient(String($0)) }
    }

    /// The number to text among a contact's: a mobile one when it says which is.
    public static func textNumber(_ numbers: [(label: String, number: String)]) -> String? {
        let mobile = numbers.first { n in ["iphone", "mobile", "cell"].contains { n.label.lowercased().contains($0) } }
        return (mobile ?? numbers.first { !$0.label.lowercased().contains("fax") } ?? numbers.first)?.number
    }
}

/// A draft for whichever mail app the user has.
public enum MailLink {
    public static func url(to: [String], cc: [String] = [], subject: String, body: String) -> URL? {
        var q: [String] = []
        if !cc.isEmpty { q.append("cc=" + cc.map { $0.queryEncoded(keeping: "@") }.joined(separator: ",")) }
        if !subject.isEmpty { q.append("subject=" + subject.queryEncoded()) }
        // line ends are CR LF in mail (RFC 6068)
        let text = body.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
        if !text.isEmpty { q.append("body=" + text.queryEncoded()) }
        return URL(string: "mailto:" + to.map { $0.queryEncoded(keeping: "@") }.joined(separator: ",") + (q.isEmpty ? "" : "?" + q.joined(separator: "&")))
    }
}

private extension String {
    func queryEncoded(keeping extra: String = "") -> String {
        var ok = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        ok.insert(charactersIn: extra)
        return addingPercentEncoding(withAllowedCharacters: ok) ?? ""
    }
}
