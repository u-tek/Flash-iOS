import XCTest
@testable import HubKit

final class ErrandTests: XCTestCase {
    func testWhatGoesToTheModelWithItsTools() {
        for yes in ["hey, can you make a website?", "make an SVG of a cat in space", "give me a graph of these numbers", "plot sin(x)", "quiz me on the French Revolution", "can you test me on Spanish verbs", "make a website for my bakery", "build me a snake game", "wake me at 7", "Remind me to call the dentist tomorrow", "set a timer for 10 minutes",
                    "can you set an alarm for 6:30", "draw a fox in the snow", "make me a logo for a coffee shop", "generate a picture of a fox", "I want a poster for my gig", "write a poem about the sea",
                    "Draft an email to my landlord about the heating", "text mum I'm running late", "Email Sarah the plan", "send a message to Tom", "add dinner with Sam to my calendar",
                    "what's on my calendar today", "do I have anything on my schedule tomorrow", "translate good morning to Japanese", "remember that I'm vegetarian", "write a python script that renames files",
                    "summarise this: the cat sat on the mat", "ok now put a dentist appointment on Friday in my calendar", "turn off the lights", "change my widget to show the weather", "find photos of my dog in my photos"] {
            XCTAssertTrue(Errand.isAsked(yes), yes)
        }
        for no in ["how do I make a website?", "best website builders 2026", "what is a timer relay", "who drew the first map of Australia", "how to write a cover letter", "when did the Sydney Harbour Bridge open?",
                   "iPhone Duo reviews", "what is an svg", "svg editor for iphone", "graph theory", "what's the weather in Leeds", "make up brands that are vegan", "how do alarms work", "why is my computer slow", "latest news about Apple", "how much does it cost to run a heat pump",
                   "text size in css", "call of duty release date", "picture frame sizes", "make a reservation at a restaurant in Leeds", "find cheap flights to Tokyo", "open source licences compared",
                   "show me the best cafes in Leeds", "message queue vs event bus", "what do foxes eat", "is it going to rain tomorrow", "set theory basics", "start-up costs for a bakery", "run times of Dune 3"] {
            XCTAssertFalse(Errand.isAsked(no), no)
        }
    }
}
