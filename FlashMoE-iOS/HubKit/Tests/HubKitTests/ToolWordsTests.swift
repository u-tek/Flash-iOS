import XCTest
@testable import HubKit

final class ToolWordsTests: XCTestCase {
    private let all = ["build_website", "web_search", "fetch_page", "run_python", "remember", "generate_image", "search_photos", "places_search", "directions", "weather", "browser_open", "calendar_events",
                       "read_file", "alarm_set", "translate_text", "message_draft", "github_clone", "make_song", "run_shortcut", "app_find", "reminders_add", "scan_document", "forget"]
    private func more(_ said: String...) -> Set<String> { ToolWords.fitting(all, said: said).subtracting(["build_website", "web_search", "fetch_page", "run_python", "remember"]) }

    func testPartsOfWordsBringNothing() {
        for t in ["make a diagram of how photosynthesis works", "how coffee cools", "chart how coffee cools over an hour", "give me some information about poetry",
                  "why did it eventually prevent a credit crunch?", "a highlight of the residue", "explain it briefly", "what is a preposition?", "a training plan for a marathon", "since when is there single malt?"] {
            XCTAssertEqual(more(t), [], t)
        }
        XCTAssertEqual(more("make an SVG of a cat in space"), [])
    }

    func testEveryChatHasTheCommonOnes() {
        XCTAssertEqual(ToolWords.fitting(all, said: ["why is the sky blue?"]), ["build_website", "web_search", "fetch_page", "run_python", "remember"])
        XCTAssertEqual(ToolWords.fitting(all, said: []), ["build_website", "web_search", "fetch_page", "run_python", "remember"])
    }

    func testWordsBringTheirTools() {
        XCTAssertEqual(ToolWords.fitting(["find"], said: ["Which chats were about Rome?"]), ["find"])
        XCTAssertEqual(ToolWords.fitting(["find"], said: ["the findings of the study"]), [])
        XCTAssertEqual(more("draw me a fox"), ["generate_image"])
        XCTAssertEqual(more("Two photos of my dog"), ["generate_image", "search_photos"])
        XCTAssertEqual(more("Where can I get a coffee nearby?"), ["places_search", "directions"])
        XCTAssertEqual(more("pharmacies open now"), ["places_search", "directions"])
        XCTAssertEqual(more("Is it raining in Oslo?"), ["weather"])
        XCTAssertEqual(more("what’s mom’s number"), ["message_draft"])
        XCTAssertEqual(more("translation of this line"), ["translate_text"])
        XCTAssertEqual(more("look into notes.md"), ["read_file"])
        XCTAssertEqual(more("add milk to my to-do list"), ["reminders_add"])
        XCTAssertEqual(more("open two pull requests"), ["github_clone"])
        XCTAssertEqual(more("Reminder: call"), ["reminders_add"])
        XCTAssertEqual(more("Fill in the form"), ["browser_open"])
    }

    /// What was brought along stays for the rest of the chat.
    func testMoreIsOnlyAdded() {
        let a = more("draw me a fox"), b = more("draw me a fox", "and is it raining?")
        XCTAssertTrue(a.isSubset(of: b))
        XCTAssertEqual(b, ["generate_image", "weather"])
        // words of two messages don't make one
        XCTAssertEqual(more("it isn't in the web", "page two, please"), [])
    }
}
