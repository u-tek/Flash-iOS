/*
 * WeatherTool.swift — the weather from open-meteo.com, no key. What it's sent: a town's
 * name, or the phone's position rounded to about a kilometre, and nothing that says who
 * or which app is asking.
 */

import CoreLocation
import Foundation
import HubKit

struct WeatherTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "weather",
                 description: "Current weather, the next hours and the daily forecast, for a town or for where the user is.",
                 parameters: ["type": "object",
                              "properties": [
                                "place": ["type": "string", "description": "A town or city, like \"Kyoto\" or \"Portland, Maine\"; never a street address. Leave out for where the user is."],
                                "days": ["type": "integer", "description": "How many days ahead, today included: 1 to 16 (default 3)"],
                              ]])
    }

    static func status(_ arguments: JSONValue) -> String {
        guard let p = arguments["place"]?.stringValue, !p.isEmpty, !PhonePlace.isHere(p) else { return "Checking the weather…" }
        return "Checking the weather in \(p)…"
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let system = Locale.current.measurementSystem
        let units: OpenMeteo.Units = system == .us ? .us : system == .uk ? .uk : .metric
        let asked = (arguments["place"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let place: OpenMeteo.Place
        if asked.isEmpty || PhonePlace.isHere(asked) {
            let l = try await PhoneLocation.here(within: 3000)
            place = OpenMeteo.Place(name: "Where the user is", latitude: l.coordinate.latitude, longitude: l.coordinate.longitude)
        } else {
            place = try await Self.find(asked)
        }
        guard let url = OpenMeteo.forecastURL(latitude: place.latitude, longitude: place.longitude, days: arguments["days"]?.intValue ?? 3, units: units),
              let report = OpenMeteo.report(try await Self.get(url), place: place.title, units: units)
        else { return .error("The weather service sent something that isn't a forecast.") }
        return ToolOutput(report)
    }

    private static func find(_ asked: String) async throws -> OpenMeteo.Place {
        var others: [OpenMeteo.Place] = []
        for name in [asked, OpenMeteo.respelled(asked)].compactMap({ $0 }) {
            guard let url = OpenMeteo.searchURL(name) else { continue }
            let found = OpenMeteo.places(try await get(url))
            if let p = OpenMeteo.choose(found, for: name) { return p }
            others += found
        }
        if others.isEmpty { throw ProviderError("No town called “\(asked)” was found.") }
        throw ProviderError("No “\(asked)” was found. There is: " + others.prefix(5).map(\.title).joined(separator: "; "))
    }

    private static let session = URLSession(configuration: .ephemeral)

    private static func get(_ url: URL) async throws -> JSONValue {
        var r = URLRequest(url: url, timeoutInterval: 20)
        // iOS would put the app's name and version and the phone's languages here
        r.setValue("weather-client/1.0", forHTTPHeaderField: "User-Agent")
        r.setValue("en", forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await session.data(for: r.leaving(.weather))
        let json = JSONValue.parse(data)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status), let json else {
            throw ProviderError("The weather service answered with an error (\(status))" + (OpenMeteo.problem(json).map { ": \($0)" } ?? "."))
        }
        return json
    }
}

enum PhonePlace {
    /// The words a model uses for the phone's own position.
    static func isHere(_ s: String) -> Bool {
        ["here", "me", "near me", "nearby", "my location", "current location", "my current location", "where i am"].contains(s.lowercased())
    }
}
