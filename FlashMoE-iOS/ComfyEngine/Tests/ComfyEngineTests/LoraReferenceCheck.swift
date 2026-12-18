// LoRA checks shared by the three models' reference tests: the key map against ComfyUI's
// (comfy.lora.model_lora_keys_unet, dumped by tools/comfy/lora_reference.py) and the LoRA
// file the reference script applied with ComfyUI's own loader.

import Foundation
import MLX
import XCTest
@testable import ComfyEngine

enum LoraReferenceCheck {
    static let strength: Float = 0.8

    /// Loads the reference LoRA after checking every ComfyUI key for the model's linear layers
    /// resolves to the same layer and rows here, and that nothing resolves that ComfyUI ignores.
    static func load(dir: URL, arch: ImageModelArch, store: WeightStore) throws -> LoraSet {
        let data = try Data(contentsOf: dir.appendingPathComponent("lora_keymap.json"))
        let comfy = try JSONSerialization.jsonObject(with: data) as! [String: [Any]]
        let ours = LoraKeys.map(arch: arch, linears: store.linears)
        var checked = 0, missing: [String] = [], wrong: [String] = []
        for (key, v) in comfy {
            let layer = v[0] as! String
            guard store.linears[layer] != nil else { continue }
            let want = LoraTarget(layer, offset: v[1] as! Int, size: v[2] as? Int)
            guard let got = ours[key] else { missing.append(key); continue }
            if got != want { wrong.append("\(key): \(got) vs ComfyUI \(want)") }
            checked += 1
        }
        let extra = ours.keys.filter { comfy[$0] == nil }.sorted()
        print("CHECK LoRA key map \(arch.rawValue): \(checked) keys match ComfyUI, \(missing.count) missing, \(wrong.count) wrong, \(extra.count) extra")
        XCTAssertGreaterThan(checked, 0)
        XCTAssert(missing.isEmpty, "missing: \(missing.sorted().prefix(20))")
        XCTAssert(wrong.isEmpty, "wrong: \(wrong.sorted().prefix(20))")
        XCTAssert(extra.isEmpty, "not in ComfyUI's map: \(extra.prefix(20))")

        let set = try LoraSet.load(dir.appendingPathComponent("lora.safetensors"), strength: strength, arch: arch,
                                   linears: store.linears, dtype: .float32)
        print("CHECK LoRA \(arch.rawValue): \(set.matched) modules on \(set.layerCount) layers, unused \(set.unused)")
        XCTAssertEqual(set.unused.count, 2, "only the text-encoder pair is left: \(set.unused)")
        return set
    }
}
