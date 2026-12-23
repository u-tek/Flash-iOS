import XCTest
@testable import HubKit

final class PictureTests: XCTestCase {
    func testEveryShapeAtEverySize() {
        for shape in PictureShape.allCases {
            for side in [512, 768, 1024] {
                let s = shape.size(side)
                XCTAssertEqual(s.width % 32, 0); XCTAssertEqual(s.height % 32, 0)
                XCTAssertLessThanOrEqual(s.width * s.height, side * side, "\(shape) at \(side): \(s.name)")
                XCTAssertGreaterThan(Double(s.width * s.height), 0.85 * Double(side * side), "\(shape) at \(side): \(s.name)")
                XCTAssertEqual(s.ratio / shape.ratio, 1, accuracy: 0.08, "\(shape) at \(side): \(s.name)")
                XCTAssertEqual(PictureShape.nearest(width: Double(s.width), height: Double(s.height)), shape)
            }
        }
        XCTAssertEqual(PictureShape.square.size(768), PictureSize(768, 768))
        XCTAssertEqual(PictureShape.square.size(1024), PictureSize(1024, 1024))
    }

    func testSizesAskedFor() {
        XCTAssertEqual(PictureSize("1024x768"), PictureSize(1024, 768))
        XCTAssertEqual(PictureSize("1024 × 768"), PictureSize(1024, 768))
        XCTAssertNil(PictureSize("1024")); XCTAssertNil(PictureSize("0x5")); XCTAssertNil(PictureSize("big"))
        XCTAssertEqual(PictureSize.allowed(PictureSize(1024, 768)), PictureSize(1024, 768))
        XCTAssertEqual(PictureSize.allowed(PictureSize(768, 768)), PictureSize(768, 768))
        let hd = PictureSize.allowed(PictureSize(1792, 1024))
        XCTAssertLessThanOrEqual(hd.width * hd.height, 1024 * 1024); XCTAssertEqual(hd.ratio, 1.75, accuracy: 0.05)
        let small = PictureSize.allowed(PictureSize(300, 200))
        XCTAssertGreaterThan(small.width * small.height, 220_000); XCTAssertEqual(small.ratio, 1.5, accuracy: 0.1)
        let strip = PictureSize.allowed(PictureSize(4000, 400))
        XCTAssertLessThanOrEqual(strip.ratio, 3.1)
        // a phone photo, upright
        let photo = PictureSize.fitting(width: 3024, height: 4032, side: 1024)
        XCTAssertEqual(photo.ratio, 0.75, accuracy: 0.03)
    }

    func testLoraNamesAndWords() {
        XCTAssertEqual(LoraListing(id: "a/pixel_art_style_lora_z_image_turbo").name, "Pixel art style")
        XCTAssertEqual(LoraListing(id: "a/Z-Image-Turbo-Realism-LoRA").name, "Realism")
        XCTAssertEqual(LoraListing(id: "a/flux2_4b_koni_animestyle").name, "Koni animestyle")
        XCTAssertEqual(LoraListing(id: "a/Z-Image-Turbo-LoRA").name, "Z-Image-Turbo-LoRA")
        XCTAssertEqual(LoraListing.words("Pixel art style."), "Pixel art style")
        XCTAssertNil(LoraListing.words("null")); XCTAssertNil(LoraListing.words(nil)); XCTAssertNil(LoraListing.words(" "))
        XCTAssertNil(LoraListing.words(String(repeating: "a long description ", count: 9)))
    }

    func testLoraSearchAnswer() throws {
        let json = #"""
        [{"id":"me/Pixel-LoRA","likes":3,"downloads":9,"tags":["lora"],
          "cardData":{"license":"apache-2.0","instance_prompt":"pixel style","widget":[{"text":"-","output":{"url":"images/a b.png"}}]},
          "siblings":[{"rfilename":"README.md"},{"rfilename":"optimizer.safetensors"},{"rfilename":"style_nsfw.safetensors"},{"rfilename":"a.safetensors"},{"rfilename":"a_comfyui.safetensors"},{"rfilename":"a_4step_v2.safetensors"}]},
         {"id":"me/other-nsfw-lora","tags":[],"siblings":[{"rfilename":"a.safetensors"}]},
         {"id":"me/Face-Swap_v2","tags":[],"siblings":[{"rfilename":"a.safetensors"}]},
         {"id":"me/z_image_training_adapter","tags":[],"siblings":[{"rfilename":"a.safetensors"}]},
         {"id":"me/MOSS-Image-SFT-4-steps","tags":[],"siblings":[{"rfilename":"lora.safetensors"}]},
         {"id":"me/MOSS-8-steps-dmd","tags":[],"siblings":[{"rfilename":"lora.safetensors"}]},
         {"id":"me/hidden","tags":["not-for-all-audiences"],"siblings":[{"rfilename":"a.safetensors"}]},
         {"id":"me/empty","tags":[],"siblings":[{"rfilename":"README.md"}]},
         {"id":"me/elsewhere","tags":[],"cardData":{"widget":[{"output":{"url":"https://example.com/x.png"}}]},"siblings":[{"rfilename":"b.safetensors"}]}]
        """#
        let got = LoraListing.read(Data(json.utf8))
        XCTAssertEqual(got.map(\.id), ["me/Pixel-LoRA", "me/elsewhere"])
        XCTAssertEqual(got[0].files, ["a_comfyui.safetensors", "a.safetensors"])
        XCTAssertEqual(got[0].picture, "https://huggingface.co/me/Pixel-LoRA/resolve/main/images/a%20b.png")
        XCTAssertEqual(got[0].words, "pixel style")
        XCTAssertNil(got[1].picture, "pictures only come from Hugging Face")
        XCTAssertTrue(LoraListing.searchURL(base: "black-forest-labs/FLUX.2-klein-4B", query: "pixel")!.absoluteString.contains("search=pixel"))
    }

    func testWhichModelALoraFits() {
        func pair(_ k: String, _ w: Int) -> [String: [Int]] { [k + ".lora_A.weight": [16, w], k + ".lora_B.weight": [w, 16]] }
        XCTAssertEqual(LoraFit.pack(pair("diffusion_model.layers.0.attention.to_k", 3840)), "comfy-zimage-turbo")
        XCTAssertEqual(LoraFit.pack(pair("diffusion_model.double_blocks.0.img_attn.proj", 3072)), "comfy-flux2-klein")
        XCTAssertNil(LoraFit.pack(pair("diffusion_model.double_blocks.0.img_attn.proj", 4096)), "klein 9B is another model")
        XCTAssertEqual(LoraFit.pack(pair("layers.0.proj.k", 3072)), "comfy-moss-image")
        XCTAssertEqual(LoraFit.pack(pair("diffusion_model.transformer_blocks.0.attn.to_k", 4096)), "comfy-qwen-image")
        XCTAssertNil(LoraFit.pack(pair("transformer_blocks.0.attn.to_k", 3072)), "the first Qwen-Image")
        XCTAssertNil(LoraFit.pack(pair("model.layers.0.self_attn.q_proj", 2048)), "a language model's")
        XCTAssertNil(LoraFit.pack([:]))
    }

    /// Real search answers and file headers, when they're here (LORA_DIR).
    func testRealLoras() throws {
        guard let dir = ProcessInfo.processInfo.environment["LORA_DIR"] else { return }
        let names = try FileManager.default.contentsOfDirectory(atPath: dir).sorted()
        for n in names where n.hasSuffix(".safetensors") {
            print("CHECK", n, LoraFit.pack(try LoraFit.shapes(URL(fileURLWithPath: dir + "/" + n))) ?? "none")
        }
        for n in names where n.hasSuffix(".json") {
            let all = LoraListing.read(try Data(contentsOf: URL(fileURLWithPath: dir + "/" + n)))
            print("CHECK", n, all.count, "with a picture", all.filter { $0.picture != nil }.count, "with words", all.filter { $0.words != nil }.count)
            for l in all.prefix(14) { print("   ", l.name, "|", l.id, "|", l.words ?? "-", "|", l.files.count) }
        }
    }
}
