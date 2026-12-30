import XCTest
@testable import HubKit

final class GoneModelsTests: XCTestCase {
    private func isLeft(_ folder: String, _ config: String?, experts: Bool = true) -> Bool {
        GoneModels.isLeft(folder: folder, hasExperts: experts, config: config.map { Data($0.utf8) })
    }

    func testKnowsThemByTheirName() {
        XCTAssertTrue(isLeft("qwen3.5-35b-a3b-q4", nil, experts: false), "also half a download")
        XCTAssertTrue(isLeft("qwen3.5-35b-a3b-tiered", nil))
        XCTAssertTrue(isLeft("hf-alexintosh--Qwen3.5-35B-A3B-Q4-Tiered-FlashMoE", nil))
    }

    func testDownloadsThatWereBegunForThem() {
        for id in ["qwen3.5-35b-a3b-tiered", "sd-rev-animated-6bit", "sd-hf-apple--coreml"] { XCTAssertTrue(GoneModels.isGone(download: id), id) }
        for id in ["qwen4-35b-a3b-q4", "comfy-zimage-turbo", "lora-sd-style", "hf-unsloth--Qwen3.5-35B-A3B-GGUF--Q4_K_M"] {
            XCTAssertFalse(GoneModels.isGone(download: id), id)
        }
    }

    func testKnowsThemByWhatIsInTheFolder() {
        XCTAssertTrue(isLeft("My Qwen", #"{"text_config": {"num_hidden_layers": 40}}"#))
        XCTAssertTrue(isLeft("My Qwen", #"{"num_hidden_layers": 40, "hc_count": 1}"#))
    }

    func testLeavesEveryOtherFolderAlone() {
        let qwen4 = #"{"text_config": {"hc_count": 4, "num_hidden_layers": 40}, "flashmoe": {}}"#
        XCTAssertFalse(isLeft("qwen4-35b-a3b-q4", qwen4))
        XCTAssertFalse(isLeft("My Qwen4", #"{"hc_count": 4}"#))
        XCTAssertFalse(isLeft("qwen4-35b-a3b-q4", nil), "nothing but experts so far")
        XCTAssertFalse(isLeft("qwen4-35b-a3b-q4", "{", experts: true), "half a config.json")
        XCTAssertFalse(isLeft("some-mlx-model", #"{"model_type": "qwen3_5_moe"}"#, experts: false))
        XCTAssertFalse(isLeft("Inbox", nil, experts: false))
    }
}
