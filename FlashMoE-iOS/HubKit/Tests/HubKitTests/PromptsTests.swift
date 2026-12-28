import XCTest
@testable import HubKit

final class PromptsTests: XCTestCase {
    func testOnlyWhatIsThereIsSpokenOf() {
        XCTAssertNil(Prompts.tools([String]()))
        let all = ["build_website", "web_search", "fetch_page", "offline_lookup", "run_python", "generate_image", "list_files", "read_file", "write_file", "edit_file", "find", "alarm_set", "timer_start",
                   "calendar_add", "calendar_events", "reminders_add", "message_draft", "email_draft", "weather", "places_search", "directions", "browser_open", "browser_click", "github_clone",
                   "github_status", "github_push", "github_api", "ssh_run", "pc_agent_start", "remember", "skill_save", "widget_edit"]
        let names = try! NSRegularExpression(pattern: #"\b[a-z]+(_[a-z]+)+\b"#)
        func told(_ s: String) -> Set<String> { Set(names.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { String(s[Range($0.range, in: s)!]) }) }
        for short in [true, false] {
            // every tool it names is one the app has
            let extra: Set<String> = ["edit_recent_image"]
            let s = Prompts.tools(all, short: short)!
            XCTAssertEqual(told(s).subtracting(all).subtracting(extra), [])
            for k in all.indices {   // and none that's switched off, for the ones that stand alone
                guard ["build_website", "offline_lookup", "run_python", "generate_image", "github_clone", "ssh_run", "pc_agent_start", "remember", "skill_save"].contains(all[k]) else { continue }
                let less = Prompts.tools(all.filter { $0 != all[k] }, short: short)!
                XCTAssertFalse(less.contains(all[k] + ":") || less.contains(": " + all[k]), "\(all[k]) \(short)")
            }
        }
        XCTAssertLessThan(TokenCount.estimate(Prompts.tools(["web_search", "fetch_page", "run_python", "remember", "build_website"], short: true)!), 220)
        XCTAssertLessThan(TokenCount.estimate(Prompts.tools(all)!), 1300)
        XCTAssertFalse(Prompts.tools(all)!.contains("```"), "what goes into a reply is told apart, so a spoken chat never hears of it")
        for short in [true, false] { XCTAssertTrue(Prompts.tools(["web_search"], short: short)!.contains("are all there are")) }
        XCTAssertTrue(Prompts.chat(day: "Wednesday 23 December 2026").contains("12 words at most"))
        XCTAssertTrue(Prompts.chat(day: "Wednesday 23 December 2026 at 23:20", spoken: true).contains("read out loud"))
        XCTAssertFalse(Prompts.chat(day: "Wednesday 23 December 2026 at 23:20", spoken: true).contains("stage directions"))
        XCTAssertTrue(Prompts.chat(day: "Wednesday 23 December 2026 at 23:20", spoken: true, lively: true).contains("stage directions"))
        XCTAssertFalse(Prompts.chat(day: "Wednesday 23 December 2026", lively: true).contains("stage directions"), "typed answers stay as they were")
    }

    func testKindsOfPages() {
        for (t, k) in [("make a website for my bakery", Building.Kind.website), ("build me a snake game", .game), ("make an app that tracks my water", .app), ("a dashboard with my sales", .dashboard),
                       ("make a quiz about space", .game), ("can you code a calculator", .app), ("a landing page for my app", .website), ("something nice", .website)] {
            XCTAssertEqual(Building.kind(t), k, t)
        }
        for k in Building.Kind.allCases {
            let long = Building.toolGuidance(nil, folder: "Sites/x", kind: k), short = Building.replyGuidance(changing: false, kind: k)
            XCTAssertFalse(long.contains("\\(") || short.contains("\\("))
            XCTAssertLessThan(TokenCount.estimate(short), 620, "\(k)")
            XCTAssertLessThan(TokenCount.estimate(long), 1900, "\(k)")
        }
        XCTAssertFalse(Building.replyGuidance(changing: false).contains("hub.storage"))   // each kind has its own part
        XCTAssertTrue(Building.replyGuidance(changing: false, kind: .app).contains("hub.storage"))
    }
}
