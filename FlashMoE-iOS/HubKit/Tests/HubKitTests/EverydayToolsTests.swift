import XCTest
@testable import HubKit

final class EverydayToolsTests: XCTestCase {
    // MARK: Weather

    private let found: JSONValue = ["results": [
        ["name": "Portland", "latitude": 45.52345, "longitude": -122.67621, "country": "United States", "country_code": "US", "admin1": "Oregon"],
        ["name": "Portland", "latitude": 43.65737, "longitude": -70.2589, "country": "United States", "country_code": "US", "admin1": "Maine"],
        ["name": "Portland", "latitude": -38.34, "longitude": 141.6, "country": "Australia", "country_code": "AU", "admin1": "Victoria"],
        ["name": "Broken", "country": "Nowhere"],
    ]]

    func testChoosesThePlaceThatWasMeant() {
        let all = OpenMeteo.places(found)
        XCTAssertEqual(all.count, 3)
        XCTAssertEqual(OpenMeteo.choose(all, for: "Portland")?.region, "Oregon")
        XCTAssertEqual(OpenMeteo.choose(all, for: "Portland, ME")?.region, "Maine")
        XCTAssertEqual(OpenMeteo.choose(all, for: "Portland, Maine, USA")?.region, "Maine")
        XCTAssertEqual(OpenMeteo.choose(all, for: "portland, australia")?.countryCode, "AU")
        XCTAssertEqual(OpenMeteo.choose(all, for: "Portland, USA")?.region, "Oregon")
        XCTAssertNil(OpenMeteo.choose(all, for: "Portland, Japan"))
        XCTAssertNil(OpenMeteo.choose([], for: "Portland"))
        XCTAssertEqual(all[1].title, "Portland, Maine, United States")
        XCTAssertEqual(OpenMeteo.Place(name: "Singapore", region: nil, country: "Singapore", latitude: 1, longitude: 103).title, "Singapore")
    }

    func testOnlyARoughPositionIsSent() throws {
        let u = try XCTUnwrap(OpenMeteo.forecastURL(latitude: 45.523456, longitude: -122.676211, days: 3, units: .us)).absoluteString
        XCTAssertTrue(u.contains("latitude=45.52&"), u)
        XCTAssertTrue(u.contains("longitude=-122.68&"), u)
        XCTAssertFalse(u.contains("45.523"))
        XCTAssertTrue(u.contains("temperature_unit=fahrenheit"))
        XCTAssertTrue(u.contains("wind_speed_unit=mph"))
        let m = try XCTUnwrap(OpenMeteo.forecastURL(latitude: 1, longitude: 2, days: 99, units: .metric)).absoluteString
        XCTAssertTrue(m.contains("forecast_days=16"))
        XCTAssertFalse(m.contains("fahrenheit"))
        let s = try XCTUnwrap(OpenMeteo.searchURL("São Paulo, Brazil")).absoluteString
        XCTAssertTrue(s.contains("name=S%C3%A3o%20Paulo&"), s)
        XCTAssertNil(OpenMeteo.searchURL(" , "))
        let street = try XCTUnwrap(OpenMeteo.searchURL("12 Elm Street, Springfield, IL")).absoluteString
        XCTAssertTrue(street.contains("name=Springfield&"), street)
        XCTAssertEqual(OpenMeteo.respelled("Portland Maine"), "Portland, Maine")
        XCTAssertNil(OpenMeteo.respelled("Portland, Maine"))
        XCTAssertNil(OpenMeteo.respelled("Kyoto"))
    }

    func testForecastInWords() throws {
        let j: JSONValue = [
            "current": ["time": "2026-12-23T14:15", "temperature_2m": 7.6, "apparent_temperature": 4.4, "relative_humidity_2m": 71,
                        "weather_code": 61, "wind_speed_10m": 11.6],
            "hourly": ["time": ["2026-12-23T14:00", "2026-12-23T15:00", "2026-12-23T16:00"], "temperature_2m": [7.7, 7.2, -0.3],
                       "precipitation_probability": [80, 65, 0], "weather_code": [61, 63, 3]],
            "daily": ["time": ["2026-12-23"], "weather_code": [63], "temperature_2m_max": [9.4], "temperature_2m_min": [2.5],
                      "precipitation_probability_max": [85], "precipitation_sum": [4.2], "wind_speed_10m_max": [20.1], "uv_index_max": [1.6],
                      "sunrise": ["2026-12-23T07:02"], "sunset": ["2026-12-23T16:48"]],
        ]
        let t = try XCTUnwrap(OpenMeteo.report(j, place: "Kyoto, Japan", units: .metric))
        XCTAssertEqual(t, """
        Kyoto, Japan, now (14:15 there): 8°C, light rain, feels like 4°C, humidity 71%, wind 12 km/h
        Next hours (% is the chance of rain or snow): 15:00 7° rain 65%; 16:00 0° overcast
        Wed 23 Dec: 3 to 9°C, rain, 85% chance of rain or snow (4.2 mm), wind up to 20 km/h, UV 2, sun 07:02 to 16:48
        Source: Open-Meteo.com
        """)
        XCTAssertNil(OpenMeteo.report(["error": true, "reason": "bad"], place: "x", units: .metric))
        XCTAssertEqual(OpenMeteo.problem(["error": true, "reason": "bad"]), "bad")
        XCTAssertNil(OpenMeteo.problem(j))
    }

    /// Gaps in the data (null) are left out, not shown as zero.
    func testForecastWithGaps() throws {
        let j: JSONValue = ["current": ["time": "2026-12-23T14:15", "temperature_2m": 80],
                            "daily": ["time": ["2026-12-23", "2026-12-24"], "temperature_2m_max": [90, .null], "temperature_2m_min": [70, .null]]]
        XCTAssertEqual(OpenMeteo.report(j, place: "Here", units: .us), """
        Here, now (14:15 there): 80°F, conditions unknown
        Wed 23 Dec: 70 to 90°F, conditions unknown
        Source: Open-Meteo.com
        """)
    }

    // MARK: Getting around

    func testDistancesAndTimes() {
        XCTAssertEqual(GettingAround.distance(847, miles: false), "850 m")
        XCTAssertEqual(GettingAround.distance(996, miles: false), "1.0 km")
        XCTAssertEqual(GettingAround.distance(12_400, miles: false), "12 km")
        XCTAssertEqual(GettingAround.distance(120, miles: true), "390 ft")
        XCTAssertEqual(GettingAround.distance(1609, miles: true), "1.0 mi")
        XCTAssertEqual(GettingAround.distance(40_000, miles: true), "25 mi")
        XCTAssertEqual(GettingAround.duration(20), "1 min")
        XCTAssertEqual(GettingAround.duration(3570), "1 h")
        XCTAssertEqual(GettingAround.duration(4800), "1 h 20 min")
    }

    func testWays() {
        XCTAssertEqual(GettingAround.Way(asked: "Train"), .transit)
        XCTAssertEqual(GettingAround.Way(asked: "on foot"), .walking)
        XCTAssertNil(GettingAround.Way(asked: "teleport"))
        XCTAssertNil(GettingAround.Way(asked: nil))
    }

    func testMapsLinks() {
        XCTAssertEqual(GettingAround.placeLink("Joe's (Bar) & Grill", latitude: 1.5, longitude: -2),
                       "https://maps.apple.com/?q=Joe%27s%20%28Bar%29%20%26%20Grill&ll=1.50000,-2.00000")
        XCTAssertEqual(GettingAround.directionsLink(from: nil, to: (1, 2), way: .walking), "https://maps.apple.com/?daddr=1.00000,2.00000&dirflg=w")
        XCTAssertEqual(GettingAround.directionsLink(from: (3, 4), to: (1, 2), way: nil),
                       "https://maps.apple.com/?saddr=3.00000,4.00000&daddr=1.00000,2.00000")
    }

    // MARK: Writing to people

    func testRecipients() {
        XCTAssertEqual(Recipient("+44 20 7946 0958"), .phone("+44 20 7946 0958"))
        XCTAssertEqual(Recipient(" sam@example.com "), .email("sam@example.com"))
        XCTAssertEqual(Recipient("Sam Lee <sam@example.com>"), .email("sam@example.com"))
        XCTAssertEqual(Recipient("mum"), .name("mum"))
        XCTAssertEqual(Recipient("R2 D2 99"), .name("R2 D2 99"))
        XCTAssertNil(Recipient("  "))
        XCTAssertEqual(Recipient.list(["Sam", "ana@example.com"]), [.name("Sam"), .email("ana@example.com")])
        XCTAssertEqual(Recipient.list("Sam; 555 0100"), [.name("Sam"), .phone("555 0100")])
        XCTAssertEqual(Recipient.list(nil), [])
    }

    func testPrefersAMobileNumber() {
        XCTAssertEqual(Recipient.textNumber([("_$!<Home>!$_", "1"), ("_$!<Mobile>!$_", "2")]), "2")
        XCTAssertEqual(Recipient.textNumber([("_$!<HomeFAX>!$_", "1"), ("_$!<Work>!$_", "2")]), "2")
        XCTAssertNil(Recipient.textNumber([]))
    }

    func testMailLink() {
        XCTAssertEqual(MailLink.url(to: ["a@example.com", "b+c@example.com"], cc: ["d@example.com"], subject: "Q&A?", body: "Hi\nyou")?.absoluteString,
                       "mailto:a@example.com,b%2Bc@example.com?cc=d@example.com&subject=Q%26A%3F&body=Hi%0D%0Ayou")
        XCTAssertEqual(MailLink.url(to: [], subject: "", body: "")?.absoluteString, "mailto:")
    }
}
