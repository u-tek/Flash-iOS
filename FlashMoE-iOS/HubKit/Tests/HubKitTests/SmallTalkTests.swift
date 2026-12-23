import XCTest
@testable import HubKit

final class SmallTalkTests: XCTestCase {
    func testMessagesForTheAssistant() {
        for m in ["what can you do?", "What can you do", "hi", "Hey!", "hey, what can you do?", "who are you", "What’s your name?", "what's up",
                  "ok thanks", "Thank you so much!", "how are you today?", "hello there", "so what are you exactly?", "help", "yo bro"] {
            XCTAssertTrue(SmallTalk.isSmallTalk(m), m)
        }
    }

    func testRealQuestionsAreSearched() {
        for m in ["what can you do in Sydney", "what can you do with a history degree?", "who are you song lyrics", "hello kitty", "thanks giving date",
                  "how are you supposed to cook rice", "help with rent NSW", "what model are you driving in Gran Turismo", "test cricket score", "good morning america",
                  "why is the sky blue?", "", "?!", "cool places near me", "what are you allowed to bring on a plane"] {
            XCTAssertFalse(SmallTalk.isSmallTalk(m), m)
        }
    }
}
