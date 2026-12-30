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

    /// The names were made plainer: the new ones work, and the ones from before still do.
    func testNewNamesAndOldOnes() {
        for (p, said) in [(AppPlace.tonight, ["routines", "my routines", "tonight"]), (.offline, ["offline books", "the offline library"]), (.loose, ["to do", "my to-do list", "my to dos", "my loose ends"]), (.exam, ["test a new model", "my exam"])] {
            for s in said { XCTAssertEqual(one("open \(s)"), .open(p), s) }
        }
        XCTAssertEqual(one("Offline books"), .open(.offline)); XCTAssertEqual(one("Test a new model"), .open(.exam))
        XCTAssertEqual([AppPlace.tonight, .offline, .loose, .exam].map(\.name), ["Routines", "Offline books", "To do", "Test a new model"])
        XCTAssertEqual(one("What was sent"), .show("privacy.outbox"))
        var talk = app
        talk.inTalk = true
        for s in ["What was sent", "Offline books", "Test a new model"] { XCTAssertNil(talk.read(s), s); XCTAssertNotNil(talk.read("open \(s)"), s) }
        // whichever name the list of settings has
        let new = ["privacy": "Hide personal details", "privacy.outbox": "What was sent", "answers.ahead": "Start while I type", "answers.touch": "Interactive answers", "app.itself": "Control the app by asking", "loose": "To do"]
        var renamed = app
        renamed.settings = app.settings.map { e in var e = e; e.name = new[e.id] ?? e.name; return e }
        for a in [app, renamed] {
            XCTAssertEqual(a.read("enable work ahead")?.steps, [.flip("answers.ahead", true)]); XCTAssertEqual(a.read("work ahead")?.steps, [.flip("answers.ahead", true)])
            XCTAssertEqual(a.read("turn off answers you can touch")?.steps, [.flip("answers.touch", false)])
            XCTAssertEqual(a.read("turn on the privacy shield")?.steps, [.flip("privacy", true)])
            XCTAssertEqual(a.read("open the outbox")?.steps, [.show("privacy.outbox")])
        }
        XCTAssertEqual(renamed.read("turn on start while I type")?.steps, [.flip("answers.ahead", true)])
        XCTAssertEqual(renamed.read("turn off interactive answers")?.steps, [.flip("answers.touch", false)])
        XCTAssertEqual(renamed.read("Hide personal details")?.steps, [.flip("privacy", true)])
        XCTAssertEqual(renamed.read("turn off control the app by asking")?.steps, [.flip("app.itself", false)])
        XCTAssertEqual(renamed.read("show me what was sent")?.steps, [.show("privacy.outbox")])
    }

    func testTheTone() throws {
        guard case .chat(.tone(let one))? = one("Set the tone to playful"), case .chat(.tone(let two))? = self.one("make the mood of this chat kind and calm") else { return XCTFail("not understood") }
        XCTAssertEqual(one.name, "Playful"); XCTAssertEqual(two.name, "Kind, Calm")
        XCTAssertEqual(self.one("set the tone back to normal"), .chat(.tone(MoodLevels())))
        XCTAssertFalse(AppGuard.needsTap(.chat(.tone(one)))); XCTAssertFalse(AppStep.chat(.tone(one)).repeats)
        for s in ["set the tone to purple", "set my mood to calm", "set the tone", "set the tone to playful and loud", "make the tone more serious"] { XCTAssertNil(self.one(s), s) }
        XCTAssertEqual(try JSONDecoder().decode(AppStep.self, from: JSONEncoder().encode(AppStep.chat(.tone(two)))), .chat(.tone(two)))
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
        XCTAssertEqual(one("enable start while I type"), .flip("answers.ahead", true))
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
        let cal = Calendar.gregorian()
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
        for s in ["Turn on private", "make this chat private", "turn private on"] { XCTAssertEqual(one(s), .chat(.seal), s) }
        XCTAssertEqual(one("turn off private"), .chat(.unseal)); XCTAssertNil(one("make the photo private")); XCTAssertNil(one("make this private"))
    }
}
