/*
 * PlacesTools.swift — places near the phone or near somewhere named, and how long it takes
 * to get there, from Apple Maps. Each answer has a link that opens the Maps app.
 */

import CoreLocation
import Foundation
import HubKit
import MapKit

struct PlacesSearchTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "places_search",
                 description: "Find places (shops, restaurants, stations, addresses) near the user or near somewhere named. Gives name, address, distance, phone, website and an Apple Maps link, but not opening hours or ratings.",
                 parameters: ["type": "object",
                              "properties": [
                                "query": ["type": "string", "description": "What to look for, like \"ramen\", \"pharmacy\" or a place's name"],
                                "near": ["type": "string", "description": "A town, address or landmark. Leave out for near the user."],
                                "count": ["type": "integer", "description": "How many, up to 15 (default 6)"],
                              ],
                              "required": ["query"]])
    }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let query = (arguments["query"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return .error("Say what to look for.") }
        return try await AppleMaps.places(query, near: arguments["near"]?.stringValue, count: max(1, min(15, arguments["count"]?.intValue ?? 6)))
    }
}

struct DirectionsTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "directions",
                 description: "How long and how far it is to a place now, driving, walking or by public transport, with a link that opens the route in Apple Maps. Give the user the link.",
                 parameters: ["type": "object",
                              "properties": [
                                "to": ["type": "string", "description": "The place or address to go to"],
                                "from": ["type": "string", "description": "Where to start. Leave out for where the user is."],
                                "by": ["type": "string", "enum": ["driving", "walking", "transit"], "description": "Leave out to compare all three."],
                              ],
                              "required": ["to"]])
    }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let to = (arguments["to"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !to.isEmpty else { return .error("Say where to go.") }
        return try await AppleMaps.directions(to: to, from: arguments["from"]?.stringValue, by: GettingAround.Way(asked: arguments["by"]?.stringValue))
    }
}

@MainActor
private enum AppleMaps {
    static func places(_ query: String, near: String?, count: Int) async throws -> ToolOutput {
        let start = try await origin(near)
        let found = try await search(query, around: start.location)
        guard !found.isEmpty else { return ToolOutput("Apple Maps found nothing for “\(query)” near \(start.name).") }
        var lines = ["Near \(start.name), distances in a straight line:"]
        for (i, m) in found.prefix(count).enumerated() {
            let at = m.location.coordinate
            var l = "\(i + 1). \(m.name ?? query)"
            if let a = address(m) { l += ", \(a)" }
            l += "\n   \(GettingAround.distance(m.location.distance(from: start.location), miles: miles)) away"
            if let k = kind(m) { l += "; \(k)" }
            if let p = m.phoneNumber, !p.isEmpty { l += "; \(p)" }
            if let u = m.url { l += "; \(u.absoluteString)" }
            l += "\n   Apple Maps: " + GettingAround.placeLink(m.name ?? query, latitude: at.latitude, longitude: at.longitude)
            lines.append(l)
        }
        if let r = rough(start) { lines.append(r) }
        return ToolOutput(lines.joined(separator: "\n"))
    }

    static func directions(to: String, from: String?, by way: GettingAround.Way?) async throws -> ToolOutput {
        let start = try await origin(from)
        guard let end = try await search(to, around: start.location).first else { return .error("Apple Maps doesn't know “\(to)”.") }
        var lines = ["From \(start.name) to \(title(end, or: to)):"]
        var problem: Error?
        var known = false
        for w in way.map({ [$0] }) ?? GettingAround.Way.allCases {
            var line = "\(w.rawValue.capitalized): "
            do {
                line += try await time(from: start.item, to: end, by: w)
                known = true
            } catch {
                try Task.checkCancellation()
                if (error as? MKError)?.code == .directionsNotFound {
                    line += "no route"
                } else {
                    line += "couldn't be worked out"
                    problem = error
                }
            }
            lines.append(line)
        }
        if !known, let problem { throw ProviderError("Apple Maps couldn't work out the way: \(problem.localizedDescription)") }
        if let r = rough(start) { lines.append(r) }
        let a = start.location.coordinate, b = end.location.coordinate
        lines.append("Apple Maps: " + GettingAround.directionsLink(from: start.isPhone ? nil : (a.latitude, a.longitude), to: (b.latitude, b.longitude), way: way))
        return ToolOutput(lines.joined(separator: "\n"))
    }

    private static func time(from: MKMapItem, to: MKMapItem, by way: GettingAround.Way) async throws -> String {
        try left("\(way.rawValue): \(point(from.location)) to \(point(to.location))")
        let r = MKDirections.Request()
        r.source = from
        r.destination = to
        switch way {
        case .transit:   // Apple gives apps the time for this one, not the route
            r.transportType = .transit
            let eta = try await MKDirections(request: r).calculateETA()
            let leave = eta.expectedDepartureDate.formatted(date: .omitted, time: .shortened)
            let arrive = eta.expectedArrivalDate.formatted(date: .omitted, time: .shortened)
            return "\(GettingAround.duration(eta.expectedTravelTime)), leaving \(leave), arriving \(arrive)"
        case .driving, .walking:
            r.transportType = way == .driving ? .automobile : .walking
            guard let route = try await MKDirections(request: r).calculate().routes.first else { throw MKError(.directionsNotFound) }
            var s = "\(GettingAround.duration(route.expectedTravelTime)), \(GettingAround.distance(route.distance, miles: miles))"
            if way == .driving {
                if !route.name.isEmpty { s += " via \(route.name)" }
                if route.hasTolls { s += ", with tolls" }
            }
            for n in route.advisoryNotices.prefix(2) { s += ". \(n)" }
            return s
        }
    }

    // MARK: Finding

    private struct Start {
        var name: String
        var item: MKMapItem
        var isPhone: Bool
        var location: CLLocation { item.location }
    }

    /// The place named, or the phone's position.
    private static func origin(_ named: String?) async throws -> Start {
        let named = (named ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if named.isEmpty || PhonePlace.isHere(named) {
            let here = try await PhoneLocation.here(within: 100)
            return Start(name: "where the user is", item: MKMapItem(location: here, address: nil), isPhone: true)
        }
        guard let m = try await search(named, around: nil).first else { throw ProviderError("Apple Maps doesn't know “\(named)”.") }
        return Start(name: title(m, or: named), item: m, isPhone: false)
    }

    private static func search(_ query: String, around center: CLLocation?) async throws -> [MKMapItem] {
        try left(query + (center.map { ", near \(point($0))" } ?? ""))
        let r = MKLocalSearch.Request()
        r.naturalLanguageQuery = query
        if let center { r.region = MKCoordinateRegion(center: center.coordinate, latitudinalMeters: 8000, longitudinalMeters: 8000) }
        do {
            return try await MKLocalSearch(request: r).start().mapItems
        } catch let e as MKError where e.code == .placemarkNotFound {
            return []
        }
    }

    /// What Apple Maps is asked, for the outbox.
    private static func left(_ words: String) throws { try SentLog.shared.leaves(.map, to: "maps.apple.com", name: "Apple Maps") { [SentPart(.you, words)] } }
    private static func point(_ l: CLLocation) -> String { String(format: "%.5f, %.5f", l.coordinate.latitude, l.coordinate.longitude) }

    // MARK: Words

    private static var miles: Bool { Locale.current.measurementSystem != .metric }

    /// "Kyoto Station (Higashishiokoji, Kyoto)", or the address alone when that's its name.
    private static func title(_ m: MKMapItem, or asked: String) -> String {
        let name = m.name ?? asked
        guard let a = address(m) else { return name }
        return a.hasPrefix(name) ? a : "\(name) (\(a))"
    }

    private static func address(_ m: MKMapItem) -> String? {
        let a = (m.address?.fullAddress ?? "").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ", ")
        return a.isEmpty ? nil : a
    }

    /// "MKPOICategoryGasStation" → "gas station"
    private static func kind(_ m: MKMapItem) -> String? {
        guard let raw = m.pointOfInterestCategory?.rawValue, raw.hasPrefix("MKPOICategory") else { return nil }
        let words = raw.dropFirst("MKPOICategory".count)
            .replacingOccurrences(of: "(?<=[a-z])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])", with: " ", options: .regularExpression).lowercased()
        return words.isEmpty ? nil : words
    }

    private static func rough(_ s: Start) -> String? {
        guard s.isPhone, s.location.horizontalAccuracy > 500 else { return nil }
        return "The phone only gave a rough position, within \(GettingAround.distance(s.location.horizontalAccuracy, miles: miles))."
    }
}
