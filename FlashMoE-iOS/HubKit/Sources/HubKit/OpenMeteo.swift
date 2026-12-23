/*
 * OpenMeteo.swift — weather from open-meteo.com (free, no key): which addresses to ask,
 * and its answers in words. All it is ever sent is a place name or a position rounded to
 * about a kilometre. The app does the fetching (Hub/Tools/WeatherTool.swift).
 */

import Foundation

public enum OpenMeteo {
    public struct Place: Sendable, Equatable {
        public var name: String
        /// State, prefecture or province.
        public var region: String?
        public var country: String?
        public var countryCode: String?
        public var latitude: Double
        public var longitude: Double

        public init(name: String, region: String? = nil, country: String? = nil, countryCode: String? = nil, latitude: Double, longitude: Double) {
            self.name = name; self.region = region; self.country = country; self.countryCode = countryCode
            self.latitude = latitude; self.longitude = longitude
        }

        /// "Portland, Oregon, United States"
        public var title: String {
            var parts = [name]
            for p in [region, country] { if let p, !p.isEmpty, !parts.contains(p) { parts.append(p) } }
            return parts.joined(separator: ", ")
        }
    }

    public enum Units: Sendable { case metric, us, uk }

    /// Two decimals: about 1.1 km.
    public static func rounded(_ degrees: Double) -> Double { (degrees * 100).rounded() / 100 }

    // MARK: Asking

    /// Looks a place up by name. The service knows names on their own ("Portland"), so what
    /// follows a comma stays behind and picks among the answers (`choose`).
    public static func searchURL(_ place: String) -> URL? {
        guard let name = parts(place).first else { return nil }
        return url("https://geocoding-api.open-meteo.com/v1/search", [("name", name), ("count", "10"), ("language", "en"), ("format", "json")])
    }

    public static func forecastURL(latitude: Double, longitude: Double, days: Int, units: Units) -> URL? {
        var q = [("latitude", number(latitude)), ("longitude", number(longitude)),
                 ("current", "temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m"),
                 ("hourly", "temperature_2m,precipitation_probability,weather_code"),
                 ("daily", "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,precipitation_sum,wind_speed_10m_max,uv_index_max,sunrise,sunset"),
                 ("timezone", "auto"), ("forecast_days", String(max(1, min(16, days))))]
        if units == .us { q += [("temperature_unit", "fahrenheit"), ("precipitation_unit", "inch")] }
        if units != .metric { q.append(("wind_speed_unit", "mph")) }
        return url("https://api.open-meteo.com/v1/forecast", q)
    }

    private static func url(_ base: String, _ query: [(String, String)]) -> URL? {
        var c = URLComponents(string: base)
        c?.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        return c?.url
    }

    private static func number(_ v: Double) -> String { String(format: "%.2f", rounded(v)) }

    /// Between the commas. A street address in front of a town is dropped, not sent.
    private static func parts(_ place: String) -> [String] {
        var p = place.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        while p.count > 1, p[0].contains(where: \.isNumber) { p.removeFirst() }
        return p
    }

    /// "Portland Maine" → "Portland, Maine", to try when nothing is called the first.
    public static func respelled(_ place: String) -> String? {
        let w = place.split(separator: " ")
        guard !place.contains(","), w.count > 1, let last = w.last else { return nil }
        return w.dropLast().joined(separator: " ") + ", " + last
    }

    // MARK: Places

    public static func places(_ json: JSONValue) -> [Place] {
        (json["results"]?.arrayValue ?? []).compactMap { r in
            guard let name = r["name"]?.stringValue, let lat = r["latitude"]?.doubleValue, let lon = r["longitude"]?.doubleValue else { return nil }
            return Place(name: name, region: r["admin1"]?.stringValue, country: r["country"]?.stringValue,
                         countryCode: r["country_code"]?.stringValue, latitude: lat, longitude: lon)
        }
    }

    /// The one that was meant: "Portland, ME" is the one in Maine. The service puts the
    /// best known first, which is what a name on its own gets. Nil when what follows the
    /// comma fits none of them.
    public static func choose(_ places: [Place], for asked: String) -> Place? {
        let hints = parts(asked).dropFirst().map(fold)
        guard !hints.isEmpty else { return places.first }
        func score(_ p: Place) -> Int {
            let names = [p.region, p.country].compactMap { $0.map(fold) }
            return hints.filter { h in
                if names.contains(where: { $0 == h || (h.count > 3 && ($0.contains(h) || h.contains($0))) }) { return true }
                if h == p.countryCode?.lowercased() { return true }
                if ["usa", "us", "america"].contains(h) { return p.countryCode == "US" }
                if ["uk", "england", "britain", "great britain"].contains(h) { return p.countryCode == "GB" }
                return p.countryCode == "US" && states[h] != nil && states[h] == p.region.map(fold)
            }.count
        }
        let best = places.enumerated().max { a, b in
            let x = score(a.element), y = score(b.element)
            return x == y ? a.offset > b.offset : x < y
        }?.element
        return best.flatMap { score($0) > 0 ? $0 : nil }
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
    }

    private static let states: [String: String] = [
        "al": "alabama", "ak": "alaska", "az": "arizona", "ar": "arkansas", "ca": "california", "co": "colorado", "ct": "connecticut",
        "de": "delaware", "dc": "district of columbia", "fl": "florida", "ga": "georgia", "hi": "hawaii", "id": "idaho", "il": "illinois",
        "in": "indiana", "ia": "iowa", "ks": "kansas", "ky": "kentucky", "la": "louisiana", "me": "maine", "md": "maryland",
        "ma": "massachusetts", "mi": "michigan", "mn": "minnesota", "ms": "mississippi", "mo": "missouri", "mt": "montana",
        "ne": "nebraska", "nv": "nevada", "nh": "new hampshire", "nj": "new jersey", "nm": "new mexico", "ny": "new york",
        "nc": "north carolina", "nd": "north dakota", "oh": "ohio", "ok": "oklahoma", "or": "oregon", "pa": "pennsylvania",
        "ri": "rhode island", "sc": "south carolina", "sd": "south dakota", "tn": "tennessee", "tx": "texas", "ut": "utah",
        "vt": "vermont", "va": "virginia", "wa": "washington", "wv": "west virginia", "wi": "wisconsin", "wy": "wyoming",
    ]

    // MARK: The forecast in words

    /// Now, the next hours and each day, a line each; nil when `json` isn't a forecast.
    public static func report(_ json: JSONValue, place: String, units: Units, hours: Int = 12) -> String? {
        guard let now = json["current"], let t = now["temperature_2m"]?.doubleValue else { return nil }
        let degrees = units == .us ? "°F" : "°C", speed = units == .metric ? "km/h" : "mph"
        var lines: [String] = []

        var s = "\(place), now"
        let clock = now["time"]?.stringValue
        if let c = time(clock) { s += " (\(c) there)" }
        s += ": \(whole(t))\(degrees), \(words(now["weather_code"]?.intValue))"
        if let f = now["apparent_temperature"]?.doubleValue { s += ", feels like \(whole(f))\(degrees)" }
        if let h = now["relative_humidity_2m"]?.doubleValue { s += ", humidity \(whole(h))%" }
        if let w = now["wind_speed_10m"]?.doubleValue { s += ", wind \(whole(w)) \(speed)" }
        lines.append(s)

        if let hourly = json["hourly"], let times = hourly["time"]?.arrayValue?.compactMap(\.stringValue), let clock {
            // times are "2026-12-23T14:00", so they compare as text
            let ahead = times.indices.filter { times[$0] > clock }.prefix(hours)
            let cells = ahead.compactMap { i -> String? in
                guard let at = time(times[i]), let t = hourly["temperature_2m"]?[i]?.doubleValue else { return nil }
                var c = "\(at) \(whole(t))° \(words(hourly["weather_code"]?[i]?.intValue))"
                if let p = hourly["precipitation_probability"]?[i]?.doubleValue, p >= 5 { c += " \(whole(p))%" }
                return c
            }
            if !cells.isEmpty { lines.append("Next hours (% is the chance of rain or snow): " + cells.joined(separator: "; ")) }
        }

        if let daily = json["daily"], let days = daily["time"]?.arrayValue?.compactMap(\.stringValue) {
            func value(_ k: String, _ i: Int) -> Double? { daily[k]?[i]?.doubleValue }
            for (i, d) in days.enumerated() {
                guard let low = value("temperature_2m_min", i), let high = value("temperature_2m_max", i) else { continue }
                var l = "\(day(d)): \(whole(low)) to \(whole(high))\(degrees), \(words(daily["weather_code"]?[i]?.intValue))"
                if let p = value("precipitation_probability_max", i) {
                    l += ", \(whole(p))% chance of rain or snow"
                    if let mm = value("precipitation_sum", i), mm > 0 { l += " (\(units == .us ? String(format: "%.2f in", mm) : String(format: "%.1f mm", mm)))" }
                }
                if let w = value("wind_speed_10m_max", i) { l += ", wind up to \(whole(w)) \(speed)" }
                if let u = value("uv_index_max", i) { l += ", UV \(whole(u))" }
                if let up = time(daily["sunrise"]?[i]?.stringValue), let down = time(daily["sunset"]?[i]?.stringValue) { l += ", sun \(up) to \(down)" }
                lines.append(l)
            }
        }
        lines.append("Source: Open-Meteo.com")
        return lines.joined(separator: "\n")
    }

    /// Why the service refused, in its own words.
    public static func problem(_ json: JSONValue?) -> String? {
        json?["error"]?.boolValue == true ? json?["reason"]?.stringValue : nil
    }

    /// WMO weather codes.
    public static func words(_ code: Int?) -> String {
        switch code {
        case 0: return "clear"
        case 1: return "mostly clear"
        case 2: return "partly cloudy"
        case 3: return "overcast"
        case 45, 48: return "fog"
        case 51, 53, 55: return "drizzle"
        case 56, 57: return "freezing drizzle"
        case 61: return "light rain"
        case 63: return "rain"
        case 65: return "heavy rain"
        case 66, 67: return "freezing rain"
        case 71: return "light snow"
        case 73, 77: return "snow"
        case 75: return "heavy snow"
        case 80: return "light showers"
        case 81: return "showers"
        case 82: return "heavy showers"
        case 85, 86: return "snow showers"
        case 95: return "thunderstorms"
        case 96, 99: return "thunderstorms with hail"
        default: return "conditions unknown"
        }
    }

    /// Whole degrees, never "-0".
    private static func whole(_ v: Double) -> String { v.isFinite ? String(Int(v.rounded())) : "?" }

    /// "2026-12-23T14:15" → "14:15"
    private static func time(_ s: String?) -> String? {
        guard let s, let t = s.split(separator: "T").last, t.count >= 5, s.contains("T") else { return nil }
        return String(t.prefix(5))
    }

    /// "2026-12-23" → "Wed 23 Dec"
    private static func day(_ s: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: s) else { return s }
        f.dateFormat = "EEE d MMM"
        return f.string(from: d)
    }
}
