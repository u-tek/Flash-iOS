// A whole picture from a real model pack (Z-Image Turbo, MOSS-Image: the files the phone downloads,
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

/// Runs an API prompt through the app's ComfyServer with the engine's nodes and checks
/// the saved picture is real: the right size, not one flat colour, not all black/white.
enum RealPicture {
    static func run(name: String, pack: String, prompt: ComfyPrompt, size: Int, out: String?) async throws {
        let data = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("comfy-real-\(UUID().uuidString)")
        let server = ComfyServer(frontend: nil, dataRoot: data)
        server.files.extraModelRoots = { [URL(fileURLWithPath: pack)] }
        EngineNodes.register(on: server.registry)
        _ = try server.start(host: "127.0.0.1", port: 0)
        defer { server.stop() }

        Memory.peakMemory = 0
        let t0 = Date()
        let id: String
        switch server.enqueue(prompt: prompt) {
        case .success(let i): id = i
        case .failure(let e): XCTFail("prompt rejected: \(e.localizedDescription)"); return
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
            return
        }

        let outDir = data.appendingPathComponent("output")
        let pngs = try FileManager.default.contentsOfDirectory(at: outDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "png" }
        guard let png = pngs.first else { XCTFail("no picture in \(outDir.path)"); return }

        guard let src = CGImageSourceCreateWithURL(png as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { XCTFail("unreadable PNG"); return }
        XCTAssertEqual(img.width, size); XCTAssertEqual(img.height, size)
        let (mean, std) = lumaStats(img)
        print(String(format: "CHECK %@ picture: %dx%d, mean brightness %.1f, contrast (std) %.1f", name, img.width, img.height, mean, std))
        XCTAssertGreaterThan(std, 12, "the picture is almost one flat colour")
        XCTAssertTrue(mean > 8 && mean < 247, "the picture is almost all black or all white")

        if let out, !out.isEmpty {
            let dest = URL(fileURLWithPath: out).appendingPathComponent("\(name)-\(size).png")
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: png, to: dest)
        }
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
