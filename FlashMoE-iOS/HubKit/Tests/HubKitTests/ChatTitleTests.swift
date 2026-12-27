import XCTest
@testable import HubKit

final class ChatTitleTests: XCTestCase {
    func testTheNameIsWhatWasAskedFor() {
        let cases = [
            "can you create a beautiful landing page for my café": "Create a beautiful landing page for my café",
            "can you create a beautiful landing page for a new coffee shop in Paris": "Create a beautiful landing page for a new coffee",
            "Hey, could you please write a letter to my landlord please": "Write a letter to my landlord",
            "Hi there! Can you help me plan a trip to Kyoto?": "Plan a trip to Kyoto?",
            "how to increase gluteofemoral mass in 3 months": "How to increase gluteofemoral mass in 3 months",
            "iPhone 15 vs 16": "iPhone 15 vs 16",
            "what is\n\n the capital of France": "What is the capital of France",
            "I want to learn Spanish. I have 3.5 weeks.": "Learn Spanish",
            "tell me about black holes": "Black holes",
            "https://example.com/a": "https://example.com/a",
            "can you swim": "Can you swim",
            "hi": "Hi",
            "Hello!": "Hello",
            "": "",
        ]
        for (said, name) in cases { XCTAssertEqual(ChatTitle.plain(said), name, said) }
    }

    func testItNeverEndsInTheMiddleOfAWord() {
        let t = ChatTitle.plain("explain photosynthesis and thermodynamics to my daughter who is seven")
        XCTAssertEqual(t, "Explain photosynthesis and thermodynamics")
        XCTAssertEqual(ChatTitle.plain(String(repeating: "a", count: 90)).count, 48)
    }

    func testAnAnswerIsNoName() {
        for bad in ["Hello! How can I help you today?", "Hello! How can I help you t", "Hi there! What's up", "Hey, how can I assist you?", "Sure! Here is a title", "I'm sorry, but I can't", "", "Hello"] {
            XCTAssertNil(ChatTitle.named(bad), bad)
        }
        let good = ["Title: \"Paris weather this week\".": "Paris weather this week", "Hello World in Python": "Hello World in Python", "**Hi-fi speakers under $500**": "Hi-fi speakers under $500",
                    "How can I fix a leaking tap?": "How can I fix a leaking tap?", "\n\nhistory of Rome\nmore": "History of Rome", "Sure Start centres": "Sure Start centres"]
        for (raw, name) in good { XCTAssertEqual(ChatTitle.named(raw), name, raw) }
    }

    func testAHelloIsNotWhatAChatIsAbout() {
        for s in ["hi", "Hello!", "hey there", "Hi, how are you?", "yo"] { XCTAssertTrue(ChatTitle.isGreeting(s), s) }
        for s in ["hi can you make a website", "hello world in python", "what's up with the weather", "", "test this code"] { XCTAssertFalse(ChatTitle.isGreeting(s), s) }
    }

    func testTheSecondLineDoesNotSayItAgain() {
        XCTAssertTrue(ChatTitle.repeats("how to increase gluteofemoral mass in 3 months without a gym", "How to increase gluteofemoral mass in 3 months"))
        XCTAssertTrue(ChatTitle.repeats("can you create a beautiful landing page", "Create a beautiful landing page"))
        XCTAssertTrue(ChatTitle.repeats("Hi", "Hi"))
        XCTAssertFalse(ChatTitle.repeats("This creates a simple flashcard website", "Flashcard website"))
        XCTAssertFalse(ChatTitle.repeats("The site is ready to go", "Create a beautiful landing page"))
        XCTAssertFalse(ChatTitle.repeats("", "Create"))
    }
}
