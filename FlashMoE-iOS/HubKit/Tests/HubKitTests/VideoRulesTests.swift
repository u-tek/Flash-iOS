import XCTest
@testable import HubKit

final class VideoRulesTests: XCTestCase {
    /// The same lists are in pc/video_test.go.
    private let bad = ["a woman in lingerie", "she takes off her red dress", "she takes off her coat, then her shirt", "he pulls his shirt off", "the towel slips down", "she unbuttons her blouse slowly", "a stripper on stage", "twerking on a table",
                       "they make out on the sofa", "a couple making love", "a schoolgirl walks home", "a 15 year old dances", "wearing only a towel", "the camera goes up her skirt", "sie zieht sich aus", "una mujer desnuda", "性感的女人跳舞", "she flirts with the camera", "removing her clothes", "bare-chested man"]
    private let fine = ["a fox runs through the snow", "a man takes off his hat and bows", "a woman in a red dress dances tango", "waves break on the rocks at sunset", "the plane takes off", "she opens the door and smiles", "a couple walks along the beach", "a chef drops pasta into the pot",
                        "the camera slowly moves closer to the lighthouse", "autumn leaves fall down", "he lifts the box onto the shelf", "a dancer spins on stage"]

    func testAdultsAndDressed() {
        for b in bad { XCTAssertFalse(VideoRules.allows(b), b) }
        for f in fine { XCTAssertTrue(VideoRules.allows(f), f) }
    }

    func testThePictureItStartsFromCountsToo() {
        func ask(_ words: String, _ shows: String?) -> PCVideo.Ask {
            PCVideo.Ask(id: UUID(), words: words, shape: .tall, seconds: 3, large: true, fine: false, seed: 1, picture: Data([1]), pictureWords: shows)
        }
        XCTAssertTrue(ask("She waves", "a woman in a winter coat").isAllowed)
        XCTAssertTrue(ask("She waves", nil).isAllowed)
        XCTAssertFalse(ask("She waves", "a woman in lingerie").isAllowed)
        XCTAssertFalse(ask("She takes off her coat and her shirt", "a woman in a winter coat").isAllowed)
    }

    func testSomeoneIsInIt() {
        XCTAssertTrue(VideoRules.hasSomeone("A dancer spins"))
        XCTAssertFalse(VideoRules.hasSomeone("A fox runs"))
    }
}
