import XCTest
@testable import HubKit

final class AppSpeechTests: XCTestCase {
    private let app = AppSpeech(
        settings: SettingsIndex.all + [
            SettingEntry(id: "tool.web_search", name: "Web search", page: .tools, control: .looked, words: "tool"),
            SettingEntry(id: "tool.timer_start", name: "Timers, start", page: .tools, control: .looked, words: "tool"),
        ],
        choices: ["look.scheme": [.init("system", ["Automatic", "auto"]), .init("light", ["Light"]), .init("dark", ["Dark"])],
                  "look.colour": ["teal", "ice", "green", "gold", "coral", "silver"].map { .init($0, [$0]) },
                  "look.font": ["standard", "rounded", "mono"].map { .init($0, [$0]) },
                  "look.size": ["small", "large", "larger", "largest"].map { .init($0, [$0]) },
                  "model.thinking": [.init("off", ["Off"]), .init("low", ["Low"]), .init("medium", ["Med", "medium"]), .init("high", ["High"])]],
        models: [.init("a", ["Claude Sonnet 5.6"]), .init("b", ["Qwen4 35B A3B"]), .init("c", ["Qwen3.5 4B"]), .init("d", ["GPT-6 mini"])],
        own: [.init("x", ["bedtime"])])

    private func one(_ s: String) -> AppStep? { app.read(s).flatMap { $0.steps.count == 1 ? $0.steps[0] : nil } }

    func testPlaces() {
        XCTAssertEqual(one("Open my journal"), .open(.journal))
        XCTAssertEqual(one("open my loose ends"), .open(.loose))
        XCTAssertEqual(one("Hey, can you take me to the settings please"), .open(.settings))
        XCTAssertEqual(one("go to tonight"), .open(.tonight))
        XCTAssertEqual(one("show me my files."), .open(.files))
        XCTAssertEqual(one("open the chat pictures"), .open(.chatPictures))
        XCTAssertEqual(one("Show me the picture of this chat"), .open(.chatPictures))
        XCTAssertEqual(one("open pictures"), .open(.create))
        XCTAssertEqual(one("Go back"), .back)
        XCTAssertEqual(one("start a new chat"), .newChat)
        XCTAssertEqual(one("Open my quizzes"), .open(.quizzes))
        XCTAssertEqual(one("open my exam"), .open(.exam))
    }

    func testQuiz() {
        XCTAssertEqual(one("Quiz me on this, please"), .quiz)
        XCTAssertEqual(one("can you quiz me"), .quiz)
        XCTAssertNil(one("quiz me on the French Revolution"), "a model has to know about that")
        XCTAssertFalse(AppStep.quiz.repeats)
    }

    func testLook() {
        XCTAssertEqual(one("Turn on dark mode"), .pick("look.scheme", "dark"))
        XCTAssertEqual(one("switch to light mode"), .pick("look.scheme", "light"))
        XCTAssertEqual(one("turn dark mode off"), .pick("look.scheme", "light"))
        XCTAssertEqual(one("make the text bigger"), .nudge("look.size", 1))
        XCTAssertEqual(one("Make the letters a bit smaller"), .nudge("look.size", -1))
        XCTAssertEqual(one("make the colour gold"), .pick("look.colour", "gold"))
        XCTAssertEqual(one("change the font to rounded"), .pick("look.font", "rounded"))
        XCTAssertEqual(one("set light or dark to automatic"), .pick("look.scheme", "system"))
    }

    func testSwitches() {
        XCTAssertEqual(one("turn off the glow"), .flip("look.glow", false))
        XCTAssertEqual(one("turn memory off"), .flip("memory", false))
        XCTAssertEqual(one("enable work ahead"), .flip("answers.ahead", true))
        XCTAssertEqual(one("lock the journal"), .flip("journal.lock", true))
        XCTAssertEqual(one("Use my PC"), .flip("model.pc", true))
        XCTAssertEqual(one("turn off thinking"), .pick("model.thinking", "off"))
        XCTAssertEqual(one("set thinking to high"), .pick("model.thinking", "high"))
        XCTAssertEqual(one("turn off the web search tool"), .flip("tool.web_search", false))
    }

    func testModels() {
        XCTAssertEqual(one("switch to Claude"), .model("a"))
        XCTAssertEqual(one("use Qwen4 for this chat"), .model("b"))
        XCTAssertNil(one("use Qwen"), "two of them")
        XCTAssertNil(one("use a hammer"))
    }

    func testMoreThanOne() {
        XCTAssertEqual(app.read("Turn on dark mode and make the text bigger")?.steps, [.pick("look.scheme", "dark"), .nudge("look.size", 1)])
        XCTAssertEqual(app.read("turn off the glow and compact spacing")?.steps, [.flip("look.glow", false), .flip("look.compact", false)])
        XCTAssertEqual(app.read("open my journal, then turn on dark mode")?.steps, [.open(.journal), .pick("look.scheme", "dark")])
        XCTAssertNil(app.read("turn on dark mode and order a pizza"), "all or nothing")
    }

    func testForAWhile() {
        XCTAssertEqual(app.read("turn off the glow just for today"), AppOrder([.flip("look.glow", false)], until: .today))
        XCTAssertEqual(app.read("set thinking to low for 20 minutes"), AppOrder([.pick("model.thinking", "low")], until: .minutes(20)))
        XCTAssertEqual(app.read("dark mode on")?.steps ?? [], [])
        XCTAssertEqual(app.read("turn on dark mode until tomorrow morning"), AppOrder([.pick("look.scheme", "dark")], until: .morning))
        XCTAssertNil(app.read("open the journal for an hour"))
        XCTAssertEqual(Lasting(asked: "for 2 hours"), .minutes(120))
        XCTAssertEqual(Lasting(asked: "today"), .today)
        XCTAssertNil(Lasting(asked: "forever"))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let noon = Date(timeIntervalSince1970: 1_798_459_200)   // 28 December 2026, 12:00
        XCTAssertEqual(Lasting.morning.end(from: noon, calendar: cal).timeIntervalSince(noon), 19 * 3600)
        XCTAssertEqual(Lasting.today.end(from: noon, calendar: cal).timeIntervalSince(noon), 12 * 3600)
    }

    func testChats() {
        XCTAssertEqual(one("rename this chat to Bread and butter"), .chat(.rename("Bread and butter")))
        XCTAssertEqual(one("Archive this chat"), .chat(.archive))
        XCTAssertEqual(one("find the chat about the Kyoto trip"), .find("the Kyoto trip"))
        XCTAssertEqual(one("undo that"), .undo)
    }

    func testThePCsScreen() {
        for said in ["open my PC's screen", "show me the PC screen", "open the screen of my PC", "open remote desktop"] { XCTAssertEqual(one(said), .open(.screen), said) }
        XCTAssertNil(app.read("clean the screen"))
        XCTAssertNotEqual(one("open computers"), .open(.screen))   // that's a page of Settings
        XCTAssertEqual(AppPlace.screen.name, "PC screen")
    }

    func testOwn() {
        XCTAssertEqual(one("Bedtime"), .own("x"))
        XCTAssertEqual(one("watch this"), .watch(true))
        XCTAssertEqual(OwnCommand.tidy([.open(.settings), .show("look.scheme"), .pick("look.scheme", "light"), .pick("look.scheme", "dark"), .open(.home), .open(.tonight), .undo]),
                       [.pick("look.scheme", "dark"), .open(.tonight)])
    }

    /// What isn't for the app, or could be about something else, goes to the model.
    func testNotForTheApp() {
        for s in ["Turn off the lights", "turn on the lamp in the kitchen", "turn off my alarm", "turn off the timer", "What is dark mode?", "dark mode", "Is my journal private?",
                  "make a website with a dark mode", "make the logo bigger", "open the door", "show me how to bake bread", "write about my journal", "use Python", "switch to the train at six",
                  "set an alarm for seven", "make it dark", "go to the shop", "find a hotel in Rome", "open a restaurant", "turn up the heat", "memory", "change the oil", "delete everything",
                  "open the window and turn on the fan", "compare the two", "set the table for four", "make the text more formal", "turn this into a poem", "show me a picture of the moon"] {
            XCTAssertNil(app.read(s), s)
        }
    }

    func testGuarded() {
        XCTAssertTrue(AppGuard.needsTap(.flip("privacy", false)))
        XCTAssertTrue(AppGuard.needsTap(.flip("journal.lock", false)))
        XCTAssertFalse(AppGuard.needsTap(.flip("journal.lock", true)))
        XCTAssertTrue(AppGuard.needsTap(.flip("journal.health", true)))
        XCTAssertFalse(AppGuard.needsTap(.flip("journal.health", false)))
        XCTAssertTrue(AppGuard.needsTap(.flip("tools.shortcuts.any", true)))
        XCTAssertTrue(AppGuard.needsTap(.flip("model.autoCloud", true)))
        XCTAssertFalse(AppGuard.needsTap(.flip("model.autoCloud", false)))
        XCTAssertFalse(AppGuard.needsTap(.flip("look.glow", false)))
    }

    /// Anyone may close a chat; only a finger on its switch opens it again.
    func testSealing() {
        XCTAssertEqual(one("Seal this chat"), .chat(.seal)); XCTAssertEqual(one("unseal the chat"), .chat(.unseal))
        XCTAssertFalse(AppGuard.needsTap(.chat(.seal))); XCTAssertTrue(AppGuard.needsTap(.chat(.unseal)))
        XCTAssertNil(one("seal the envelope"))
    }
}
