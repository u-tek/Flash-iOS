// A whole picture from a real model pack (Z-Image Turbo, MOSS-Image, FLUX.2 klein: the files the phone downloads,
// laid out as the app installs them), through the app's own path: ComfyServer with
// the engine's nodes, an API-format prompt like the starting workflow's, SaveImage.
// CI points ZIMAGE_PACK / MOSS_PACK at the pack folder (TEST_RUNNER_ prefix with
// xcodebuild); without it the test skips. The picture is copied to ZIMAGE_OUT / MOSS_OUT
// for a person to see.
import CoreGraphics
import Foundation
import ImageIO
import MLX
import XCTest
import ComfyKit
@testable import ComfyEngine

final class ZImageRealModelTests: XCTestCase {
    func testZImageTurboPicture() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let pack = env["ZIMAGE_PACK"], !pack.isEmpty else { throw XCTSkip("ZIMAGE_PACK not set") }
        let size = Int(env["ZIMAGE_SIZE"] ?? "") ?? 768
        let prompt: ComfyPrompt = [
            "1": ["class_type": "UNETLoader",
                  "inputs": ["unet_name": "z_image_turbo_mlx_4bit-00001-of-00002.safetensors", "weight_dtype": "default"]],
            "2": ["class_type": "ModelSamplingAuraFlow", "inputs": ["model": ["1", 0], "shift": 3.0]],
            "3": ["class_type": "CLIPLoader",
                  "inputs": ["clip_name": "qwen_3_4b_mlx_4bit.safetensors", "type": "lumina2", "device": "default"]],
            "4": ["class_type": "CLIPTextEncode",
                  "inputs": ["clip": ["3", 0],
                             "text": "A photo of a red fox sitting in fresh snow in a pine forest at sunrise, sharp focus"]],
            "5": ["class_type": "ConditioningZeroOut", "inputs": ["conditioning": ["4", 0]]],
            "6": ["class_type": "EmptySD3LatentImage", "inputs": ["width": size, "height": size, "batch_size": 1]],
            "7": ["class_type": "KSampler",
                  "inputs": ["model": ["2", 0], "seed": 42, "steps": 8, "cfg": 1.0, "sampler_name": "res_multistep",
                             "scheduler": "simple", "positive": ["4", 0], "negative": ["5", 0],
                             "latent_image": ["6", 0], "denoise": 1.0]],
            "8": ["class_type": "VAELoader", "inputs": ["vae_name": "z_image_ae.safetensors"]],
            "9": ["class_type": "VAEDecode", "inputs": ["samples": ["7", 0], "vae": ["8", 0]]],
            "10": ["class_type": "SaveImage", "inputs": ["images": ["9", 0], "filename_prefix": "zimage"]],
        ]
        try await RealPicture.run(name: "zimage", pack: pack, prompt: prompt, size: size, out: env["ZIMAGE_OUT"])
    }
}

/// MOSS-Image as the bundled starting workflow has it (Qwen3.5-9B text encoder, Flux2
/// VAE, a negative prompt and cfg 4), fewer steps so a CI Mac finishes it.
final class MOSSImageRealModelTests: XCTestCase {
    func testMOSSImagePicture() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let pack = env["MOSS_PACK"], !pack.isEmpty else { throw XCTSkip("MOSS_PACK not set") }
        let size = Int(env["MOSS_SIZE"] ?? "") ?? 768
        let steps = Int(env["MOSS_STEPS"] ?? "") ?? 28
        let prompt: ComfyPrompt = [
            "1": ["class_type": "UNETLoader",
                  "inputs": ["unet_name": "moss_image_sft_mlx_4bit-00001-of-00002.safetensors", "weight_dtype": "default"]],
            "2": ["class_type": "ModelSamplingAuraFlow", "inputs": ["model": ["1", 0], "shift": 5.0]],
            "3": ["class_type": "CLIPLoader",
                  "inputs": ["clip_name": "qwen35_9b_mlx_4bit-00001-of-00002.safetensors", "type": "moss_image", "device": "default"]],
            "4": ["class_type": "CLIPTextEncode",
                  "inputs": ["clip": ["3", 0],
                             "text": "a red fox curled up asleep in fresh snow at dawn, soft golden light, photograph"]],
            "5": ["class_type": "CLIPTextEncode", "inputs": ["clip": ["3", 0], "text": "blurry, low quality"]],
            "6": ["class_type": "EmptyFlux2LatentImage", "inputs": ["width": size, "height": size, "batch_size": 1]],
            "7": ["class_type": "KSampler",
                  "inputs": ["model": ["2", 0], "seed": 42, "steps": steps, "cfg": 4.0, "sampler_name": "euler",
                             "scheduler": "simple", "positive": ["4", 0], "negative": ["5", 0],
                             "latent_image": ["6", 0], "denoise": 1.0]],
            "8": ["class_type": "VAELoader", "inputs": ["vae_name": "flux2_vae.safetensors"]],
            "9": ["class_type": "VAEDecode", "inputs": ["samples": ["7", 0], "vae": ["8", 0]]],
            "10": ["class_type": "SaveImage", "inputs": ["images": ["9", 0], "filename_prefix": "moss"]],
        ]
        try await RealPicture.run(name: "moss", pack: pack, prompt: prompt, size: size, out: env["MOSS_OUT"])
    }
}

/// FLUX.2 klein as the app's chat runs it: text to picture (4 steps, SamplerCustomAdvanced),
/// then an edit of that picture (ReferenceLatent), both through the real pack.
final class Flux2KleinRealModelTests: XCTestCase {
    func flow(_ text: String, size: Int, seed: Int, edit: String?) -> ComfyPrompt {
        var p: ComfyPrompt = [
            "1": ["class_type": "UNETLoader",
                  "inputs": ["unet_name": "flux2_klein_4b_mlx_4bit-00001-of-00002.safetensors", "weight_dtype": "default"]],
            "3": ["class_type": "CLIPLoader",
                  "inputs": ["clip_name": "qwen_3_4b_mlx_4bit.safetensors", "type": "flux2", "device": "default"]],
            "4": ["class_type": "CLIPTextEncode", "inputs": ["clip": ["3", 0], "text": text]],
            "6": ["class_type": "EmptyFlux2LatentImage", "inputs": ["width": size, "height": size, "batch_size": 1]],
            "12": ["class_type": "Flux2Scheduler", "inputs": ["steps": 4, "width": size, "height": size]],
            "13": ["class_type": "KSamplerSelect", "inputs": ["sampler_name": "euler"]],
            "14": ["class_type": "RandomNoise", "inputs": ["noise_seed": seed]],
            "15": ["class_type": "BasicGuider", "inputs": ["model": ["1", 0], "conditioning": ["4", 0]]],
            "7": ["class_type": "SamplerCustomAdvanced",
                  "inputs": ["noise": ["14", 0], "guider": ["15", 0], "sampler": ["13", 0], "sigmas": ["12", 0],
                             "latent_image": ["6", 0]]],
            "8": ["class_type": "VAELoader", "inputs": ["vae_name": "flux2_vae.safetensors"]],
            "9": ["class_type": "VAEDecode", "inputs": ["samples": ["7", 0], "vae": ["8", 0]]],
            "10": ["class_type": "SaveImage", "inputs": ["images": ["9", 0], "filename_prefix": "klein"]],
        ]
        if let edit {
            p["11"] = ["class_type": "LoadImage", "inputs": ["image": edit]]
            p["16"] = ["class_type": "VAEEncode", "inputs": ["pixels": ["11", 0], "vae": ["8", 0]]]
            p["17"] = ["class_type": "ReferenceLatent", "inputs": ["conditioning": ["4", 0], "latent": ["16", 0]]]
            p["15"] = ["class_type": "BasicGuider", "inputs": ["model": ["1", 0], "conditioning": ["17", 0]]]
        }
        return p
    }

    func testKleinPictureAndEdit() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let pack = env["KLEIN_PACK"], !pack.isEmpty else { throw XCTSkip("KLEIN_PACK not set") }
        let size = Int(env["KLEIN_SIZE"] ?? "") ?? 768
        let first = try await RealPicture.run(
            name: "klein", pack: pack, size: size, out: env["KLEIN_OUT"],
            prompt: flow("A photo of a red fox sitting in fresh snow in a pine forest at sunrise, sharp focus",
                         size: size, seed: 42, edit: nil))
        guard let first else { return }
        _ = try await RealPicture.run(
            name: "klein-edit", pack: pack, size: size, out: env["KLEIN_OUT"], inputs: [first],
            prompt: flow("Put a knitted blue scarf around the fox's neck. Keep everything else the same.",
                         size: size, seed: 7, edit: first.lastPathComponent))
    }
}

/// Runs an API prompt through the app's ComfyServer with the engine's nodes and checks
/// the saved picture is real: the right size, not one flat colour, not all black/white.
enum RealPicture {
    static func run(name: String, pack: String, prompt: ComfyPrompt, size: Int, out: String?) async throws {
        _ = try await run(name: name, pack: pack, size: size, out: out, prompt: prompt)
    }

    /// The same, with pictures copied into ComfyUI's input folder first (for LoadImage);
    /// returns the saved picture (a copy that outlives the server), nil when the run failed.
    @discardableResult
    static func run(name: String, pack: String, size: Int, out: String?, inputs: [URL] = [],
                    prompt: ComfyPrompt) async throws -> URL? {
        let data = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("comfy-real-\(UUID().uuidString)")
        let inputDir = data.appendingPathComponent("input")
        try FileManager.default.createDirectory(at: inputDir, withIntermediateDirectories: true)
        for u in inputs { try FileManager.default.copyItem(at: u, to: inputDir.appendingPathComponent(u.lastPathComponent)) }
        let server = ComfyServer(frontend: nil, dataRoot: data)
        server.files.extraModelRoots = { [URL(fileURLWithPath: pack)] }
        EngineNodes.register(on: server.registry)
        _ = try server.start(host: "127.0.0.1", port: 0)
        defer { server.stop() }

        Memory.peakMemory = 0
        EngineMemory.highest = 0
        let t0 = Date()
        let id: String
        switch server.enqueue(prompt: prompt) {
        case .success(let i): id = i
        case .failure(let e): XCTFail("prompt rejected: \(e.localizedDescription)"); return nil
        }
        var item: [String: Any]?
        for _ in 0..<5400 {
            item = server.historyItem(id)
            if item != nil { break }
            try await Task.sleep(for: .seconds(1))
        }
        let secs = Date().timeIntervalSince(t0)
        let status = item?["status"] as? [String: Any]
        print(String(format: "CHECK %@ run: %@ in %.0f s", name, (status?["status_str"] as? String) ?? "timeout", secs))
        if (status?["status_str"] as? String) != "success" {
            XCTFail("run failed: \(String(describing: status?["messages"]))")
            return nil
        }

        if let limit = EngineMemory.limit {   // acting like a phone: iOS would have stopped the app
            print(String(format: "CHECK %@ memory: %.2f GB at most, limit %.2f GB", name, Double(EngineMemory.highest) / 1e9, Double(limit) / 1e9))
            XCTAssertLessThan(EngineMemory.highest + EngineModels.cacheLimit, limit)
        }

        let outDir = data.appendingPathComponent("output")
        let pngs = try FileManager.default.contentsOfDirectory(at: outDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "png" }
        guard let png = pngs.first else { XCTFail("no picture in \(outDir.path)"); return nil }

        guard let src = CGImageSourceCreateWithURL(png as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { XCTFail("unreadable PNG"); return nil }
        XCTAssertEqual(img.width, size); XCTAssertEqual(img.height, size)
        let (mean, std) = lumaStats(img)
        print(String(format: "CHECK %@ picture: %dx%d, mean brightness %.1f, contrast (std) %.1f", name, img.width, img.height, mean, std))
        XCTAssertGreaterThan(std, 12, "the picture is almost one flat colour")
        XCTAssertTrue(mean > 8 && mean < 247, "the picture is almost all black or all white")

        let keep = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(name)-\(UUID().uuidString.prefix(8)).png")
        try FileManager.default.copyItem(at: png, to: keep)
        if let out, !out.isEmpty {
            let dest = URL(fileURLWithPath: out).appendingPathComponent("\(name)-\(size).png")
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: png, to: dest)
        }
        return keep
    }

    static func lumaStats(_ img: CGImage) -> (Double, Double) {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sum = 0.0, sq = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            let y = 0.299 * Double(px[i]) + 0.587 * Double(px[i + 1]) + 0.114 * Double(px[i + 2])
            sum += y; sq += y * y
        }
        let n = Double(w * h), m = sum / n
        return (m, (sq / n - m * m).squareRoot())
    }
}
