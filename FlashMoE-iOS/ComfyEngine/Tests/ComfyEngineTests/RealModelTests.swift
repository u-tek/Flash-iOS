// A whole picture from the real Z-Image Turbo pack (the files the phone downloads,
// laid out as the app installs them), through the app's own path: ComfyServer with
// the engine's nodes, an API-format prompt like the starting workflow's, SaveImage.
// CI points ZIMAGE_PACK at the pack folder (TEST_RUNNER_ prefix with xcodebuild);
// without it the test skips. The picture is copied to ZIMAGE_OUT for a person to see.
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
        let data = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("comfy-real-\(UUID().uuidString)")
        let server = ComfyServer(frontend: nil, dataRoot: data)
        server.files.extraModelRoots = { [URL(fileURLWithPath: pack)] }
        EngineNodes.register(on: server.registry)
        _ = try server.start(host: "127.0.0.1", port: 0)
        defer { server.stop() }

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

        Memory.peakMemory = 0
        let t0 = Date()
        let id: String
        switch server.enqueue(prompt: prompt) {
        case .success(let i): id = i
        case .failure(let e): XCTFail("prompt rejected: \(e.localizedDescription)"); return
        }
        var item: [String: Any]?
        for _ in 0..<3600 {
            item = server.historyItem(id)
            if item != nil { break }
            try await Task.sleep(for: .seconds(1))
        }
        let secs = Date().timeIntervalSince(t0)
        let status = item?["status"] as? [String: Any]
        print(String(format: "CHECK zimage run: %@ in %.0f s, peak MLX memory %.2f GB", (status?["status_str"] as? String) ?? "timeout",
                     secs, Double(Memory.peakMemory) / 1e9))
        if (status?["status_str"] as? String) != "success" {
            XCTFail("run failed: \(String(describing: status?["messages"]))")
            return
        }

        let outDir = data.appendingPathComponent("output")
        let pngs = try FileManager.default.contentsOfDirectory(at: outDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "png" }
        guard let png = pngs.first else { XCTFail("no picture in \(outDir.path)"); return }

        // a real picture: the right size, and not one flat colour or noise-free black
        guard let src = CGImageSourceCreateWithURL(png as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { XCTFail("unreadable PNG"); return }
        XCTAssertEqual(img.width, size); XCTAssertEqual(img.height, size)
        let (mean, std) = Self.lumaStats(img)
        print(String(format: "CHECK zimage picture: %dx%d, mean brightness %.1f, contrast (std) %.1f", img.width, img.height, mean, std))
        XCTAssertGreaterThan(std, 12, "the picture is almost one flat colour")
        XCTAssertTrue(mean > 8 && mean < 247, "the picture is almost all black or all white")

        if let out = env["ZIMAGE_OUT"], !out.isEmpty {
            let dest = URL(fileURLWithPath: out).appendingPathComponent("zimage-\(size).png")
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
