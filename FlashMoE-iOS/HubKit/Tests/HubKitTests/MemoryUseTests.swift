import XCTest
@testable import HubKit

final class MemoryUseTests: XCTestCase {
    private let ida = Remembered(text: "Sister Ida is a nurse"), walnuts = Remembered(text: "Can't eat walnuts"), leeds = Remembered(text: "Lives in Leeds"),
                bo = Remembered(text: "Has a dog called Bo"), python = Remembered(text: "Learning Python"), short = Remembered(text: "Likes answers in short sentences"),
                veg = Remembered(text: "Vegetarian"), marathon = Remembered(text: "Runs the Bristol marathon", day: "2027-05-09")
    private var all: [Remembered] { [ida, walnuts, leeds, bo, python, short, veg, marathon] }
    private func say(_ t: String) -> Message { Message(role: .assistant, parts: [.text(t)]) }
    private func texts(_ m: [Message], prompt: String = "", also: [String] = []) -> [String] {
        let ids = Memories.used(all, in: m, prompt: prompt, also: also)
        return all.filter { ids.contains($0.id) }.map(\.text)
    }
    private func one(_ asked: String, _ reply: String) -> [String] { texts([.user(asked), say(reply)]) }

    func testWhatTheReplyLeansOn() {
        XCTAssertEqual(one("What could I give my sister for her birthday?", "Since Ida is a nurse, something for tired feet: a massager."), [ida.text])
        XCTAssertEqual(one("A quick salad?", "Rocket and pear. I left the nuts out, as you can’t eat walnuts."), [walnuts.text])
        XCTAssertEqual(one("Any good museums?", "**The Royal Armouries** in Leeds is free."), [leeds.text])
        XCTAssertEqual(one("Ideas for the weekend", "A long walk in the hills. Bo would love it."), [bo.text])
        XCTAssertEqual(one("What should I cook?", "As you're vegetarian, try a chickpea curry."), [veg.text])
        XCTAssertEqual(one("Plan my week", "Rest on Friday, with your marathon so close."), [marathon.text])
    }

    func testWhatTheQuestionSaidIsNoMemory() {
        XCTAssertEqual(one("Is Ida a nice name for a girl?", "Ida is an old Germanic name."), [])
        XCTAssertEqual(one("Can my dog Bo eat walnuts?", "No, keep your dog away from walnuts. Bo could get ill."), [])
        XCTAssertEqual(one("What does a nurse earn in Leeds?", "Nurses in Leeds earn about £35,000."), [])
    }

    func testAWordInPassingClaimsNothing() {
        XCTAssertEqual(one("A pesto recipe", "Blend basil, oil and walnuts. If you can't have walnuts, take sunflower seeds."), [])   // it didn't mind the memory
        XCTAssertEqual(one("Write a script that renames files", "Here's a Python script for it."), [])
        XCTAssertEqual(one("What's a haiku?", "A short poem of three lines."), [])
        XCTAssertEqual(one("Which animals live longest?", "Tortoises. A dog lives about twelve years."), [])
        XCTAssertEqual(one("What did monks eat?", "Mostly vegetarian food: bread, beans and beer."), [])
        XCTAssertEqual(one("Something with rice", "## Easy Vegetarian Risotto\nFry an onion."), [])
        XCTAssertEqual(one("Hi", ""), [])
        XCTAssertEqual(texts([.user("Hi")]), [])
        XCTAssertEqual(Memories.used([], in: [.user("Hi"), say("Ida")]), [])
    }

    func testWhatCameFromElsewhereIsNoMemory() {
        let call = Message(role: .assistant, parts: [.toolCall(ToolCall(id: "1", name: "web_search", argumentsJSON: #"{"query": "museums open today"}"#))])
        let page = Message(role: .tool, parts: [.toolResult(ToolResult(callId: "1", name: "web_search", content: "Leeds City Museum, open 11 to 5"))])
        XCTAssertEqual(texts([.user("Any good museums?"), call, page, say("Leeds City Museum is open now.")]), [])
        // asked for by the model itself, before it had read anything
        let asks = Message(role: .assistant, parts: [.toolCall(ToolCall(id: "1", name: "web_search", argumentsJSON: #"{"query": "museums in Leeds"}"#))])
        XCTAssertEqual(texts([.user("Any good museums?"), asks, page, say("The City Museum is open now.")]), [leeds.text])
        // the user's own instructions, an attached file, an earlier message
        XCTAssertEqual(texts([.user("Any good museums?"), say("In Leeds, the Royal Armouries.")], prompt: "I'm in Leeds this week."), [])
        XCTAssertEqual(texts([.user("Sum this up"), say("It's about a hospital in Leeds.")], also: ["Report of the Leeds hospital"]), [])
        XCTAssertEqual(texts([.user("I'm off to Leeds"), say("Nice!"), .user("Where to first?"), say("The market in Leeds.")]), [])
    }

    func testTheNextReplyMayLeanOnItToo() {
        var first = say("The Royal Armouries in Leeds.")
        let then = [Message.user("And with children?"), say("The discovery centre in Leeds.")]
        XCTAssertEqual(texts([.user("Any good museums?"), first] + then), [])   // it could be from the reply before
        first.memories = [leeds.id]
        XCTAssertEqual(texts([.user("Any good museums?"), first] + then), [leeds.text])
    }

    func testThePromptsOwnLinesDontCountAgainstIt() {
        let m = Memories(open: [leeds, marathon], closed: [ida])
        let prompt = "You are the assistant.\n\n" + m.section(isPrivate: false, at: Date(), most: 40)! + "\n\nAnswer kindly."
        XCTAssertEqual(Set(m.given(in: prompt).map(\.id)), [leeds.id, marathon.id])
        XCTAssertEqual(m.given(in: "Lives in Leeds"), [])
        XCTAssertEqual(texts([.user("Any good museums?"), say("In Leeds, the Royal Armouries.")], prompt: prompt), [leeds.text])
    }

    func testOtherLanguages() {
        let lehrer = Remembered(text: "Arbeitet als Lehrer in Kassel"), hund = Remembered(text: "Hat einen Hund, Bruno"), nurse = Remembered(text: "看護師として働いている")
        func used(_ a: String, _ r: String) -> [UUID] { Memories.used([lehrer, hund, nurse], in: [.user(a), say(r)]) }
        XCTAssertEqual(used("Was ist eine Schule?", "Eine Schule ist ein Ort, an dem Lehrer den Kindern das Lesen, Schreiben und Rechnen beibringen, von der ersten Klasse bis zum Abschluss."), [])
        XCTAssertEqual(used("Was mache ich am Wochenende?", "Geh mit deinem Hund an den See."), [hund.id])
        XCTAssertEqual(used("週末は？", "看護師は忙しい仕事です。"), [])
    }

    func testForms() {
        for (a, b) in [("nurse", "nurses"), ("allergy", "allergic"), ("teacher", "teaching"), ("cat", "cats"), ("walnut", "walnuts")] { XCTAssertTrue(WordForms.same(a, b), a) }
        for (a, b) in [("contract", "contrast"), ("station", "stationery"), ("ida", "idaho"), ("car", "care"), ("painter", "painful")] { XCTAssertFalse(WordForms.same(a, b), a) }
        XCTAssertTrue(WordForms.mentions("nurse", in: "Two nurses left"))
        XCTAssertFalse(WordForms.mentions("ida", in: "On Friday, in Idaho"))
        XCTAssertTrue(WordForms.mentions("ida", in: "Friday with Ída"))
    }

    func testOldMemoriesStillLoad() throws {
        let old = #"{"open": [{"id": "6F1B2C3D-0000-4000-8000-000000000001", "text": "Lives in Leeds", "learned": 0}], "closed": []}"#
        let m = try JSONDecoder().decode(Memories.self, from: Data(old.utf8))
        XCTAssertNil(m.open[0].chat)
        let chat = UUID(), new = Memories(open: [Remembered(text: "Lives in Leeds", chat: chat)])
        XCTAssertEqual(try PropertyListDecoder().decode(Memories.self, from: PropertyListEncoder().encode(new)), new)
        XCTAssertNil(try PropertyListDecoder().decode(Memories.self, from: PropertyListEncoder().encode(m)).open[0].chat)
        let message = #"{"id": "6F1B2C3D-0000-4000-8000-000000000002", "role": "assistant", "parts": [], "createdAt": 0}"#
        XCTAssertNil(try JSONDecoder().decode(Message.self, from: Data(message.utf8)).memories)
    }

    func testBroughtBack() {
        var m = Memories(open: [leeds, bo], closed: [ida, veg])
        let before = m
        m.remove(ida.id)
        m.correct(veg.id, to: "Vegan")
        m.tell(Remembered(text: "Plays the cello"))
        m.putBack(ida.id, from: before)
        XCTAssertEqual(m.closed.map(\.text), [ida.text, "Vegan"])   // where it was, for whom it was
        XCTAssertEqual(m.open.map(\.text), [leeds.text, bo.text, "Plays the cello"])
        m.putBack(ida.id, from: before)
        m.putBack(UUID(), from: before)
        XCTAssertEqual(m.all.count, 5)
    }

    func testWhereItWasSaidAndPuttingItRight() {
        let a = UUID(), b = UUID()
        var m = Memories()
        m.learn(Memories.found("Lives in Leeds | - | 2", in: "- I live in Leeds", chat: a), isPrivate: true)
        XCTAssertEqual(m.closed.map(\.chat), [a])
        m.learn(Memories.found("Lives in Leeds, Headingley | - | 2", in: "- I live in Headingley, Leeds", chat: b), isPrivate: true)
        XCTAssertEqual(m.closed.map(\.chat), [b])   // the words it has now were said there
        m.learn([Remembered(text: "Lives in Leeds, Headingley")], isPrivate: true)
        XCTAssertEqual(m.closed.map(\.chat), [b])
        m.correct(m.closed[0].id, to: "Lives in York")
        XCTAssertEqual(m.all.map(\.text), ["Lives in York"])
        XCTAssertTrue(m.open.isEmpty)   // still only for private models
        var d = Memories(open: [Remembered(text: "Dentist on 3 May at 9", day: "2027-05-03")])
        d.correct(d.open[0].id, to: "The dentist on 3 May at 9")
        XCTAssertEqual(d.open[0].day, "2027-05-03")
        d.correct(d.open[0].id, to: "Dentist on 4 May at 9")
        XCTAssertNil(d.open[0].day)
    }
}
