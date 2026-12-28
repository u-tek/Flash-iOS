import XCTest
@testable import HubKit

final class PCVideoTests: XCTestCase {
    private func films(_ json: String) throws -> PCVideo.Films { try JSONDecoder().decode(PCVideo.Films.self, from: Data(json.utf8)) }

    func testWhatIsAskedForIsWhatTheComputerReads() throws {
        let id = UUID()
        let ask = PCVideo.Ask(id: id, words: "a fox", shape: .wide, seconds: 5, large: true, fine: true, seed: 7, picture: Data([1, 2, 3]), pictureWords: "a fox sits")
        let j = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ask)) as? [String: Any])
        XCTAssertEqual(j["id"] as? String, id.uuidString)
        XCTAssertEqual(j["shape"] as? String, "wide")
        XCTAssertEqual(j["seconds"] as? Int, 5)
        XCTAssertEqual(j["picture"] as? String, "AQID")
        XCTAssertEqual(j["picture_words"] as? String, "a fox sits")
        XCTAssertEqual(Set(j.keys), ["id", "words", "shape", "seconds", "large", "fine", "seed", "picture", "picture_words"])
        // kept until the video is there, without the picture
        var plain = ask; plain.picture = nil
        XCTAssertEqual(try JSONDecoder().decode(PCVideo.Ask.self, from: JSONEncoder().encode(plain)), plain)
    }

    func testWhatIsMissingThere() throws {
        XCTAssertEqual(try films(#"{"running":false,"old":false,"missing":[],"gb":0,"downloads":[],"clips":[]}"#).standing, .notRunning)
        XCTAssertEqual(try films(#"{"running":true,"old":true,"missing":[]}"#).standing, .old)
        XCTAssertEqual(try films(#"{"running":true,"old":false,"missing":["a","b"],"gb":18.8,"downloads":[]}"#).standing, .missing(18.8))
        XCTAssertEqual(try films(#"{"running":true,"missing":["a","b"],"gb":18.8,"downloads":[{"name":"a","done":0,"size":0},{"name":"b","done":4700000000,"size":9400000000}]}"#).standing, .coming(0.25))
        // one is there already
        XCTAssertEqual(try films(#"{"running":true,"missing":["b"],"gb":9.4,"downloads":[{"name":"b","done":4700000000,"size":9400000000}]}"#).standing, .coming(0.75))
        let stopped = try films(#"{"running":true,"missing":["a"],"gb":9,"downloads":[{"name":"a","done":5,"size":10,"problem":"The disk is full."}]}"#)
        XCTAssertEqual(stopped.standing, .missing(9))
        XCTAssertEqual(stopped.problem, "The disk is full.")
        XCTAssertEqual(try films(#"{"running":true,"missing":[]}"#).standing, .ready)
        XCTAssertEqual(PCVideo.size(18.84), "18.8 GB")
    }

    func testHowFarItIs() throws {
        func clip(_ json: String) throws -> PCVideo.Clip { try JSONDecoder().decode(PCVideo.Clip.self, from: Data(json.utf8)) }
        XCTAssertEqual(try clip(#"{"id":"x","state":"waiting","step":0,"of":3,"seconds":3,"width":704,"height":1280,"size":0,"at":1}"#).line, "Waiting for its turn")
        let loads = try clip(#"{"id":"x","state":"making","step":0,"of":3}"#)
        XCTAssertEqual(loads.line, "Loading Wan 2.2")
        XCTAssertEqual(loads.share, 0)
        XCTAssertEqual(try clip(#"{"id":"x","state":"making","step":1,"of":3}"#).line, "Step 2 of 3")
        XCTAssertEqual(try clip(#"{"id":"x","state":"making","step":3,"of":3}"#).line, "Finishing")
        XCTAssertEqual(try clip(#"{"id":"x","state":"failed","problem":"It ran out of memory."}"#).line, "It ran out of memory.")
        XCTAssertTrue(try clip(#"{"id":"x","state":"done"}"#).isDone)
    }

    func testShapes() {
        XCTAssertEqual(PCVideo.Shape.nearest(width: 768, height: 1152), .tall)
        XCTAssertEqual(PCVideo.Shape.nearest(width: 1000, height: 1100), .square)
        XCTAssertEqual(PCVideo.Shape.nearest(.screen), .wide)
        XCTAssertEqual(PCVideo.Shape.nearest(width: 0, height: 0), .tall)
        for s in PCVideo.Shape.allCases {
            for large in [true, false] {
                let p = s.size(large: large)
                XCTAssertEqual(p.width % 32, 0); XCTAssertEqual(p.height % 32, 0)   // the model's own steps
            }
        }
    }

    func testWhatIsKept() throws {
        let ask = PCVideo.Ask(id: UUID(), words: "A red fox runs through deep snow at dawn: slow motion, the camera follows along beside it", shape: .tall, seconds: 3, large: false, fine: false, seed: 9)
        let v = KeptVideo(ask, id: UUID(), bytes: 1000)
        XCTAssertEqual([v.width, v.height], [480, 832])
        XCTAssertEqual(v.title, "A red fox runs through deep snow at dawn: slow motion, the…")
        XCTAssertEqual(v.fileName, "A red fox runs through deep snow at dawn  slow motion, the.mp4")
        XCTAssertNil(v.sealed)
        XCTAssertEqual(try JSONDecoder().decode(KeptVideo.self, from: JSONEncoder().encode(v)), v)
        XCTAssertEqual(KeptVideo(PCVideo.Ask(id: UUID(), words: "\n", shape: .tall, seconds: 3, large: false, fine: false, seed: 9), id: UUID(), bytes: 1).fileName, "Video.mp4")
    }
}
