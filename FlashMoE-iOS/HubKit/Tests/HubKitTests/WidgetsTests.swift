import XCTest
@testable import HubKit

final class WidgetsTests: XCTestCase {
    private var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    private let now = ISO8601DateFormatter().date(from: "2026-12-23T09:41:00Z")!
    private let empty = WidgetDoc(name: "New widget")

    private func edit(_ json: String, _ doc: WidgetDoc? = nil) -> WidgetEditor.Outcome {
        WidgetEditor.apply(JSONValue.parse(json)!, to: doc ?? empty, now: now)
    }

    // MARK: writing one

    func testNewWidget() {
        let o = edit(#"{"action":"new","name":"My day","items":[{"type":"event"},{"type":"countdown","date":"2027-01-04","label":"Kyoto"}]}"#)
        XCTAssertTrue(o.changed); XCTAssertEqual(o.problems, [])
        XCTAssertEqual(o.doc.name, "My day")
        XCTAssertEqual(o.doc.items.map(\.kind), [.event, .countdown])
        XCTAssertEqual(o.doc.shownSize, .small)
        XCTAssertEqual(WidgetEditor.describe(o.doc), "“My day”, small: event; countdown “Kyoto” 2027-01-04")
    }

    func testOtherWordsForTheSameThing() {
        let o = edit(#"{"action":"create","items":["next event",{"kind":"to-do list","list":"Trip"},{"type":"Forecast","city":"Kyoto"},{"type":"spacer"},{"type":"sparkline","data":[1,2,"3"]},{"checklist":{"items":["[x] Pack","Tickets"]}},"Remember the adaptor"]}"#)
        XCTAssertEqual(o.problems, [])
        XCTAssertEqual(o.doc.items.map(\.kind), [.event, .reminders, .weather, .space, .chart, .list, .text])
        XCTAssertEqual(o.doc.items[1].name, "Trip")
        XCTAssertEqual(o.doc.items[2].place, "Kyoto")
        XCTAssertEqual(o.doc.items[4].values, [1, 2, 3])
        XCTAssertEqual(o.doc.items[5].rows?.map(\.text), ["Pack", "Tickets"])
        XCTAssertEqual(o.doc.items[5].rows?.map(\.done), [true, false])
    }

    func testItemsAsAStringAndForgottenTypes() {
        let o = edit(#"{"action":"new","items":"[{\"text\":\"Hello\"},{\"date\":\"14 March\",\"label\":\"Mum’s birthday\"},{\"value\":14,\"total\":16}]"}"#)
        XCTAssertEqual(o.problems, [])
        XCTAssertEqual(o.doc.items.map(\.kind), [.text, .countdown, .progress])
        XCTAssertEqual(o.doc.items[2].fraction!, 0.875, accuracy: 0.001)
    }

    func testFieldsStraightInTheCall() {
        var o = edit(#"{"action":"add","type":"weather","place":"Sydney"}"#)
        XCTAssertEqual(o.doc.items.first?.place, "Sydney")
        XCTAssertEqual(o.doc.name, "New widget")
        o = edit(#"{"action":"add","type":"countdown","date":"2027-01-04","size":"big"}"#, o.doc)
        XCTAssertEqual(o.doc.items.last?.big, true)
        XCTAssertNil(o.doc.size)
        o = edit(#"{"action":"add","type":"reminders","name":"Shopping"}"#, o.doc)
        XCTAssertEqual(o.doc.items.last?.name, "Shopping"); XCTAssertEqual(o.doc.name, "New widget")
    }

    func testProblemsSayWhatToWrite() {
        let o = edit(#"{"action":"new","items":[{"type":"countdown","label":"Kyoto"},{"type":"web","url":"the flights page"},{"type":"hologram"},{"type":"countdown","date":"soonish"}]}"#)
        XCTAssertFalse(o.changed)
        XCTAssertEqual(o.problems, ["countdown needs a date like 2027-03-14.", "web needs a url that starts with https://.",
                                    "There’s no item called “hologram”.", "“soonish” isn’t a date. Write it like 2027-03-14."])
        XCTAssertEqual(edit(#"{"action":"new"}"#).problems, ["Give the widget items."])
    }

    // MARK: changing it

    private var day: WidgetDoc {
        edit(#"{"action":"new","name":"Day","items":[{"type":"event"},{"type":"countdown","date":"2027-01-04","label":"Kyoto"},{"type":"list","items":["Renew passport","Book the train","[x] Call Mum"]}]}"#).doc
    }

    func testChangeMergesAndAddsWhatIsMissing() {
        var o = edit(#"{"action":"change","items":[{"type":"countdown","size":"big"}]}"#, day)
        XCTAssertEqual(o.doc.items[1].big, true); XCTAssertEqual(o.doc.items[1].label, "Kyoto"); XCTAssertNotNil(o.doc.items[1].date)
        XCTAssertEqual(o.problems, [])
        o = edit(#"{"action":"change","items":[{"type":"weather","place":"Kyoto"}]}"#, o.doc)
        XCTAssertEqual(o.doc.items.count, 4); XCTAssertEqual(o.doc.items[3].kind, .weather)
        o = edit(#"{"action":"change","size":"large","background":"Orange","name":"Trip"}"#, o.doc)
        XCTAssertEqual(o.doc.size, .large); XCTAssertEqual(o.doc.background, "gold"); XCTAssertEqual(o.doc.name, "Trip")
        XCTAssertFalse(edit(#"{"action":"change","size":"large"}"#, o.doc).changed)
    }

    func testChangedListKeepsItsTicks() {
        let was = day
        let o = edit(#"{"action":"change","items":[{"type":"list","items":["Call mum","Renew passport","Buy a rail pass"]}]}"#, was)
        XCTAssertEqual(o.doc.items[2].rows?[1].id, was.items[2].rows?[0].id)
        XCTAssertEqual(o.doc.items[2].rows?.map(\.done), [true, false, false])
    }

    func testChangeFindsTheRightOneOfTwo() {
        var d = day
        d.items.append(WidgetItem(.countdown, label: "Christmas", date: now))
        let o = edit(#"{"action":"change","items":[{"type":"countdown","label":"christmas","size":"big"}]}"#, d)
        XCTAssertNil(o.doc.items[1].big); XCTAssertEqual(o.doc.items[3].big, true)
    }

    func testRemove() {
        var o = edit(#"{"action":"remove","type":"countdown"}"#, day)
        XCTAssertEqual(o.doc.items.map(\.kind), [.event, .list])
        o = edit(#"{"action":"remove","items":["Book the train"]}"#, o.doc)
        XCTAssertEqual(o.doc.items[1].rows?.map(\.text), ["Renew passport", "Call Mum"])
        o = edit(#"{"action":"remove","type":"weather"}"#, o.doc)
        XCTAssertFalse(o.changed)
        XCTAssertEqual(o.problems, ["There’s no weather in it. It has: event; list (Renew passport, [x] Call Mum)."])
    }

    func testOnlyOneAskBox() {
        let o = edit(#"{"action":"add","items":[{"type":"ask"},{"type":"chat"}]}"#)
        XCTAssertEqual(o.doc.items.map(\.kind), [.ask])
        XCTAssertEqual(edit(#"{"action":"add","position":"top","type":"resume"}"#, o.doc).doc.items.map(\.kind), [.resume, .ask])
    }

    func testActionGuesses() {
        XCTAssertEqual(WidgetEditor.action(["size": "large"]), .change)
        XCTAssertEqual(WidgetEditor.action([:]), .read)
        XCTAssertEqual(WidgetEditor.action(["action": "delete"]), .remove)
        XCTAssertEqual(WidgetEditor.action(["action": "revert"]), .undo)
    }

    func testAChangeWrittenInAReply() {
        let r = "Sure {smile}! ```json\n{\"action\":\"add\",\"items\":[{\"type\":\"text\",\"text\":\"a } b \\\" {\"}]}\n``` Done."
        XCTAssertEqual(WidgetEditor.call(in: r)?["items"]?[0]?["text"]?.stringValue, "a } b \" {")
        XCTAssertEqual(WidgetEditor.call(in: #"{"name":"widget_edit","arguments":{"action":"undo"}}"#)?["action"], "undo")
        XCTAssertNil(WidgetEditor.call(in: "No change needed {")); XCTAssertNil(WidgetEditor.call(in: "")); XCTAssertNil(WidgetEditor.call(in: "{}"))
    }

    func testWeatherGoesBesideTheFirstThing() {
        let d = WidgetDoc(name: "x", items: [WidgetItem(.event), WidgetItem(.countdown, label: "Kyoto", date: Date())])
        let o = WidgetEditor.apply(["action": "add", "items": [["type": "weather", "place": "Sydney"]]], to: d)
        XCTAssertEqual(o.doc.items.map(\.kind), [.event, .weather, .countdown])
        let list = WidgetDoc(name: "x", items: [WidgetItem(.list, rows: [WidgetRow(text: "a")]), WidgetItem(.ask)])
        XCTAssertEqual(WidgetEditor.apply(["action": "add", "type": "weather"], to: list).doc.items.last?.kind, .weather)
    }

    func testNameWhenNobodySaid() {
        XCTAssertEqual(day.plainName, "Today")
        XCTAssertEqual(WidgetDoc(name: "", items: [WidgetItem(.countdown, label: "Kyoto")]).plainName, "Kyoto")
        XCTAssertEqual(WidgetDoc(name: "", items: [WidgetItem(.weather)]).plainName, "Weather")
    }

    // MARK: saving

    func testSavedWidgetFromANewerVersionStillOpens() throws {
        let json = #"{"id":"57A27E25-0000-4000-8000-000000000001","name":"A","items":[{"kind":"hologram"},{"kind":"text","text":"Hi"}],"size":"gigantic"}"#
        let d = try JSONDecoder().decode(WidgetDoc.self, from: Data(json.utf8))
        XCTAssertEqual(d.items.map(\.kind), [.text]); XCTAssertNil(d.size)
        let back = try JSONDecoder().decode(WidgetDoc.self, from: JSONEncoder().encode(day))
        XCTAssertEqual(back, day.with(id: back.id, rows: back))
    }

    // MARK: size

    func testSizes() {
        XCTAssertEqual(WidgetFit.natural([WidgetItem(.spending)]), .small)
        XCTAssertEqual(WidgetFit.natural([WidgetItem(.ask), WidgetItem(.resume)]), .medium)
        XCTAssertEqual(WidgetFit.natural([WidgetItem(.event), WidgetItem(.weather), WidgetItem(.countdown)]), .medium)
        XCTAssertEqual(WidgetFit.natural([WidgetItem(.event), WidgetItem(.weather), WidgetItem(.countdown, big: true), WidgetItem(.reminders)]), .large)
        for d in WidgetStarters.all { XCTAssertEqual(WidgetFit.fitted(d.items, d.shownSize), d.items, d.name) }
        XCTAssertEqual(Set(WidgetStarters.all.map(\.id)).count, WidgetStarters.all.count)
    }

    func testStartersThatCameLaterAreAddedOnce() {
        let old = WidgetStarters.all.filter { ["Ask", "Today"].contains($0.name) }
        let now = WidgetStarters.adding(to: old, savedWith: nil)
        XCTAssertEqual(now.map(\.name), ["Ask", "Today", "Next", "Journal", "Companion"])
        XCTAssertEqual(WidgetStarters.adding(to: now, savedWith: nil), now)
        XCTAssertEqual(WidgetStarters.adding(to: old, savedWith: WidgetStarters.version), old)   // deleted since
    }

    func testTheAppsOwnParts() throws {
        XCTAssertEqual(WidgetFit.natural([WidgetItem(.next)]), .medium)
        XCTAssertEqual(WidgetFit.natural([WidgetItem(.journal)]), .small)
        XCTAssertEqual(WidgetFit.natural([WidgetItem(.companion)]), .small)
        XCTAssertEqual(WidgetFit.fitted([WidgetItem(.next), WidgetItem(.event)], .medium)[0].count, 1)
        XCTAssertEqual(WidgetItem(.companion, name: "Mara").source, "companion:mara")
        XCTAssertEqual(WidgetParse.kind("whats_next"), .next); XCTAssertEqual(WidgetParse.kind("diary"), .journal)
        // a line saved by an older version has none of the new fields
        let r = try JSONDecoder().decode(WidgetRow.self, from: Data(#"{"id":"a","text":"Milk","done":false}"#.utf8))
        XCTAssertNil(r.button); XCTAssertEqual(r.text, "Milk")
    }

    func testLinksIntoTheApp() {
        XCTAssertEqual(WidgetLink(URL(string: "flashmoe://open/journal/write")!), .page("journalwrite"))
        XCTAssertEqual(WidgetLink(WidgetLink.page("journalwrite").url), .page("journalwrite"))
        XCTAssertEqual(WidgetLink.of(WidgetItem(.journal), nil), .page("journalwrite"))
        XCTAssertEqual(WidgetLink(words: "camera"), .page("camera"))
        let id = UUID()
        XCTAssertEqual(WidgetLink.of(WidgetItem(.companion), WidgetValue(open: WidgetLink.chat(id).url.absoluteString)), .chat(id))
    }

    func testTooMuchForASmallOneIsCutFromTheEnd() {
        let items = [WidgetItem(.event), WidgetItem(.countdown, big: true), WidgetItem(.list, rows: (0..<5).map { WidgetRow(text: "\($0)") })]
        let cut = WidgetFit.fitted(items, .medium)
        XCTAssertEqual(cut.map(\.kind), [.event, .countdown]); XCTAssertNil(cut[1].big)
        let large = WidgetFit.fitted(items, .large)
        XCTAssertEqual(large.map(\.kind), [.event, .countdown, .list]); XCTAssertEqual(large[2].count, 3)
        let list = [WidgetItem(.list, rows: (0..<3).map { WidgetRow(text: "\($0)") })]
        XCTAssertEqual(WidgetFit.natural(list), .medium); XCTAssertEqual(WidgetFit.fitted(list, .medium), list)
    }

    // MARK: dates

    func testDates() {
        func d(_ s: String) -> String? { WidgetDates.parse(s, now: now, calendar: cal).map { WidgetDates.write($0, calendar: cal) } }
        XCTAssertEqual(d("2027-03-14"), "2027-03-14")
        XCTAssertEqual(d("2027-03-14 18:30"), "2027-03-14 18:30")
        XCTAssertEqual(d("March 14th, 2027"), "2027-03-14")
        XCTAssertEqual(d("14 Mar"), "2027-03-14")
        XCTAssertEqual(d("December 25"), "2026-12-25")
        XCTAssertEqual(d("12-23"), "2026-12-23")
        XCTAssertEqual(d("12-22"), "2027-12-22")
        XCTAssertEqual(d("tomorrow"), "2026-12-24")
        XCTAssertEqual(d("Friday"), "2026-12-25")
        XCTAssertEqual(d("Christmas"), "2026-12-25")
        XCTAssertEqual(d("18:30"), "2026-12-23 18:30")
        XCTAssertNil(d("soon")); XCTAssertNil(d("2027-13-40"))
    }

    func testCountdownWords() {
        func c(_ label: String?, _ day: String) -> String {
            let r = WidgetDates.countdown(WidgetItem(.countdown, label: label, date: WidgetDates.parse(day, now: now, calendar: cal)), now: now, calendar: cal)
            return r.number + "|" + r.words
        }
        XCTAssertEqual(c("Kyoto", "2027-01-04"), "12|days to Kyoto")
        XCTAssertEqual(c("days to Kyoto", "2027-01-04"), "12|days to Kyoto")
        XCTAssertEqual(c("days to Kyoto", "tomorrow"), "1|day to Kyoto")
        XCTAssertEqual(c("until launch", "2027-01-04"), "12|days until launch")
        XCTAssertEqual(c(nil, "tomorrow"), "1|day")
        XCTAssertEqual(c("we met", "2026-12-13"), "10|days since we met")
        XCTAssertEqual(c("sleeps till Christmas", "Christmas"), "2|sleeps till Christmas")
    }

    // MARK: numbers on pages

    func testNumberOnAPage() {
        let page = "<html><head><title>30 deals</title></head><body><script>var a=99</script><p>4 stops</p><b>Osaka</b> from <span>$612</span> &nbsp; Tokyo &pound;1,204.50</body></html>"
        XCTAssertEqual(WidgetNumber.pick(page, find: nil), "$612")
        XCTAssertEqual(WidgetNumber.pick(page, find: "tokyo"), "£1,204.50")
        XCTAssertNil(WidgetNumber.pick(page, find: "Kyoto"))
        XCTAssertEqual(WidgetNumber.pick("Open issues: 1,204 today", find: "open issues"), "1,204")
        XCTAssertEqual(WidgetNumber.pick("Battery 62% left", find: "battery"), "62%")
    }

    func testNumberInJSON() {
        let j = #"{"data":[{"price":612.5,"name":"Osaka"}],"stars":48211}"#
        XCTAssertEqual(WidgetNumber.pick(j, find: "data.0.price"), "612.5")
        XCTAssertEqual(WidgetNumber.pick(j, find: "$.data[0].price"), "612.5")
        XCTAssertEqual(WidgetNumber.pick(j, find: "stars"), "48,211")
        XCTAssertEqual(WidgetNumber.pick(j, find: "price"), "612.5")
        XCTAssertNil(WidgetNumber.pick(j, find: "nope"))
    }

    func testPastNumbers() {
        var v = WidgetNumber.remember("$740", label: "Flights to Osaka", after: nil, now: now)
        XCTAssertNil(v.detail)
        v = WidgetNumber.remember("$612", label: "Flights to Osaka", after: v, now: now)
        XCTAssertEqual(v.detail, "was $740"); XCTAssertEqual(v.values, [740, 612])
        v = WidgetNumber.remember("$612", label: "Flights to Osaka", after: v, now: now)
        XCTAssertEqual(v.detail, "was $740"); XCTAssertEqual(v.values, [740, 612])
    }

    // MARK: weather, colours, links

    func testWeather() {
        let p = WidgetWeather.place(JSONValue.parse(#"{"results":[{"name":"Kyoto","latitude":35.02107,"longitude":135.75385}]}"#)!)!
        XCTAssertEqual(p.lat, 35.02); XCTAssertEqual(p.lon, 135.75)
        XCTAssertTrue(WidgetWeather.url(lat: p.lat, lon: p.lon, fahrenheit: false)!.absoluteString.contains("latitude=35.02&longitude=135.75"))
        let v = WidgetWeather.value(JSONValue.parse(#"{"current":{"temperature_2m":13.6,"weather_code":3,"is_day":1},"daily":{"temperature_2m_max":[16.2],"temperature_2m_min":[7.8]}}"#)!, place: p.name)!
        XCTAssertEqual(v.text, "14°"); XCTAssertEqual(v.symbol, "cloud"); XCTAssertEqual(v.detail, "Cloudy, 8° to 16°")
        XCTAssertNil(WidgetWeather.value(JSONValue.parse(#"{"error":true}"#)!, place: ""))
    }

    func testColours() {
        XCTAssertEqual(WidgetColour.named("Black"), "dark"); XCTAssertEqual(WidgetColour.named("#FfF"), "#ffffff"); XCTAssertNil(WidgetColour.named("plaid"))
        XCTAssertTrue(WidgetColour.isPale(0xFFFFFF)); XCTAssertFalse(WidgetColour.isPale(0x101017))
        XCTAssertFalse(WidgetColour.names.contains("purple"))
    }

    func testLinks() {
        let id = UUID()
        for l in [WidgetLink.widget(id), .chat(id), .page("ask"), .allow("calendar"), .web(URL(string: "https://example.com/a?b=c&d=e#f")!)] {
            XCTAssertEqual(WidgetLink(l.url), l)
        }
        XCTAssertNil(WidgetLink(URL(string: "flashmoe://shortcut/success/1")!))
        XCTAssertNil(WidgetLink(URL(string: "flashmoe://web?u=javascript:alert(1)")!))
        XCTAssertEqual(WidgetLink(words: "new chat"), .page("ask"))
        XCTAssertNil(WidgetLink(words: "nowhere"))
        XCTAssertEqual(WidgetLink.of(WidgetItem(.event), WidgetValue(needs: "ask")), .allow("calendar"))
    }
}

private extension WidgetDoc {
    /// the same but for what's made new each time (ids and the time)
    func with(id: UUID, rows from: WidgetDoc) -> WidgetDoc {
        var d = self
        d.id = id; d.changed = from.changed
        for k in d.items.indices where d.items[k].rows != nil { d.items[k].rows = from.items[k].rows }
        return d
    }
}
