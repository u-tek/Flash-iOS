import XCTest
@testable import HubKit

final class NightTests: XCTestCase {
    func testWaitsForHeatAndDoesntFlutter() {
        XCTAssertNil(NightRules.wait(PhoneState(heat: .warm), overnight: true))
        XCTAssertEqual(NightRules.wait(PhoneState(heat: .hot), overnight: true), .tooHot)
        XCTAssertEqual(NightRules.wait(PhoneState(heat: .warm), overnight: true, waiting: .tooHot), .tooHot)
        XCTAssertNil(NightRules.wait(PhoneState(heat: .warm), overnight: true, waiting: .tooHot, waited: 200))
        XCTAssertNil(NightRules.wait(PhoneState(heat: .cool), overnight: true, waiting: .tooHot))
    }

    func testPower() {
        let off = PhoneState(charging: false, battery: 0.45)
        XCTAssertEqual(NightRules.wait(off, overnight: true), .unplugged)
        XCTAssertNil(NightRules.wait(off, overnight: false))
        XCTAssertNil(NightRules.wait(PhoneState(charging: true, battery: 0.05), overnight: true))
        XCTAssertEqual(NightRules.wait(PhoneState(charging: false, battery: 0.08), overnight: false), .lowBattery)
        XCTAssertEqual(NightRules.wait(PhoneState(charging: false, battery: 0.12), overnight: false, waiting: .lowBattery), .lowBattery)
        XCTAssertTrue(NightRules.canWorkAhead(PhoneState(charging: false, battery: 0.8)))
        XCTAssertFalse(NightRules.canWorkAhead(PhoneState(charging: false, battery: 0.3)))
        XCTAssertFalse(NightRules.canWorkAhead(PhoneState(charging: true, lowPower: true)))
        XCTAssertFalse(NightRules.canWorkAhead(PhoneState(heat: .warm)))
    }

    func testOffline() {
        XCTAssertTrue(NightRules.isOffline(NSError(domain: NSURLErrorDomain, code: -1009)))
        XCTAssertFalse(NightRules.isOffline(NSError(domain: NSURLErrorDomain, code: -1001)), "one slow site isn't offline")
        XCTAssertFalse(NightRules.isOffline(NSError(domain: "x", code: -1009)))
    }

    func testPicksTheBestModelThatFinishes() {
        let slow = NightPlan.Candidate(name: "Qwen4 35B", pace: ModelPace(writes: 1.3, streamed: true), size: 35)
        let mid = NightPlan.Candidate(name: "4B", pace: ModelPace(writes: 25, streamed: false), size: 4)
        let small = NightPlan.Candidate(name: "1B", pace: ModelPace(writes: 60, streamed: false), size: 1)
        let c = NightPlan.pick([small, slow, mid], hours: 6)
        XCTAssertEqual(c?.name, "4B")
        XCTAssertEqual(c?.budget, .night)
        // alone, the big one gets the small run, and is honest about the time
        let only = NightPlan.pick([slow], hours: 6)
        XCTAssertEqual(only?.budget, .slowNight)
        XCTAssertNil(NightPlan.pick([], hours: 6))
        XCTAssertNil(NightPlan.pick([NightPlan.Candidate(name: "x", pace: ModelPace(writes: 9, streamed: false), size: 70, fits: false)], hours: 6))
    }

    func testTimes() {
        XCTAssertEqual(NightPlan.about(3 * 3600), "about 3 hours")
        XCTAssertEqual(NightPlan.about(2.4 * 3600), "about 2.5 hours")
        XCTAssertEqual(NightPlan.about(3600), "about an hour")
        XCTAssertEqual(NightPlan.about(41 * 60), "about 40 minutes")
        XCTAssertEqual(NightPlan.about(30), "about a minute")
        XCTAssertNil(NightPlan.remaining(progress: 0.01, seconds: 100))
        XCTAssertEqual(NightPlan.remaining(progress: 0.25, seconds: 100)!, 300, accuracy: 0.1)
        print("night 25 tok/s:", NightPlan.about(ResearchBudget.night.seconds(at: ModelPace(writes: 25, streamed: false))),
              "| slow 1.3 tok/s:", NightPlan.about(ResearchBudget.slowNight.seconds(at: ModelPace(writes: 1.3, streamed: true))))
    }
}
