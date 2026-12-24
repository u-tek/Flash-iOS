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

/// MOSS-Image through the pack's files, set up several ways so they can be compared by eye.
/// MOSS_RUNS lists them: "<setup>-<width>x<height>-<steps>-<subject>", comma separated.
///   fox     as the first picture CI made (guidance 4, no layer skipping)
///   app     what the app sent up to build 1022
///   makers  the makers' settings: guidance 3, layer 22 left out of the negative pass
///   turbo   the 4-step LoRA, no guidance
final class MOSSImageRealModelTests: XCTestCase {
    static let subjects = [
        "fox": "a red fox curled up asleep in fresh snow at dawn, soft golden light, photograph",
        "woman": "a woman laughing in a cafe",
        "hands": "an old man playing the guitar on his porch, photo",
        "sign": "a market stall with a wooden sign that says FRESH FISH",
    ]
    static let leaveOut = ["fox": "blurry, low quality", "app": "blurry, low quality, distorted",
                           "makers": "nsfw, worst quality, bad anatomy, watermark, jpeg artifact", "turbo": ""]

    func testMOSSImagePictures() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let pack = env["MOSS_PACK"], !pack.isEmpty else { throw XCTSkip("MOSS_PACK not set") }
        for run in (env["MOSS_RUNS"] ?? "fox-512x512-20-fox").split(separator: ",") {
            let p = run.split(separator: "-").map(String.init)
            let side = p.count == 4 ? p[1].split(separator: "x").compactMap { Int($0) } : []
            guard side.count == 2, let steps = Int(p[2]), let subject = Self.subjects[p[3]], let negative = Self.leaveOut[p[0]] else {
                XCTFail("can't read the run \(run)"); continue
            }
            let setup = p[0]
            var prompt: ComfyPrompt = [
                "1": ["class_type": "UNETLoader",
                      "inputs": ["unet_name": "moss_image_sft_mlx_4bit-00001-of-00002.safetensors", "weight_dtype": "default"]],
                "2": ["class_type": "ModelSamplingAuraFlow", "inputs": ["model": [setup == "turbo" ? "11" : "1", 0], "shift": 5.0]],
                "3": ["class_type": "CLIPLoader",
                      "inputs": ["clip_name": "qwen35_9b_mlx_4bit-00001-of-00002.safetensors", "type": "moss_image", "device": "default"]],
                "4": ["class_type": "CLIPTextEncode", "inputs": ["clip": ["3", 0], "text": subject]],
                "5": ["class_type": "CLIPTextEncode", "inputs": ["clip": ["3", 0], "text": negative]],
                "6": ["class_type": "EmptyFlux2LatentImage", "inputs": ["width": side[0], "height": side[1], "batch_size": 1]],
                "7": ["class_type": "KSampler",
                      "inputs": ["model": [setup == "makers" ? "12" : "2", 0], "seed": 42, "steps": steps,
                                 "cfg": setup == "turbo" ? 1.0 : setup == "makers" ? 3.0 : 4.0, "sampler_name": "euler",
                                 "scheduler": "simple", "positive": ["4", 0], "negative": ["5", 0],
                                 "latent_image": ["6", 0], "denoise": 1.0]],
                "8": ["class_type": "VAELoader", "inputs": ["vae_name": "flux2_vae.safetensors"]],
                "9": ["class_type": "VAEDecode", "inputs": ["samples": ["7", 0], "vae": ["8", 0]]],
                "10": ["class_type": "SaveImage", "inputs": ["images": ["9", 0], "filename_prefix": "moss"]],
            ]
            if setup == "turbo" {
                prompt["11"] = ["class_type": "LoraLoaderModelOnly",
                                "inputs": ["model": ["1", 0], "lora_name": "moss_image_sft_4step.safetensors", "strength_model": 1.0]]
            } else if setup == "makers" {
                prompt["12"] = ["class_type": "SkipLayerGuidanceDiTSimple",
                                "inputs": ["model": ["2", 0], "double_layers": "", "single_layers": "22",
                                           "start_percent": 0.0, "end_percent": 1.0]]
            }
            try await RealPicture.run(name: "moss-\(run)", pack: pack, prompt: prompt, width: side[0], height: side[1], out: env["MOSS_OUT"])
        }
    }
}

/// FLUX.2 klein as the app runs it: a picture from words (4 steps), a change to that picture,
/// and parts of it redrawn. KLEIN_PICTURE and KLEIN_SCARF are the pictures to work on.
final class Flux2KleinRealModelTests: XCTestCase {
    let unet = "flux2_klein_4b_mlx_4bit-00001-of-00002.safetensors"

    func testKleinPictureAndEdit() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let pack = env["KLEIN_PACK"], !pack.isEmpty, env["KLEIN_REDRAW"] != "1" else { throw XCTSkip("KLEIN_PACK not set") }
        let size = Int(env["KLEIN_SIZE"] ?? "") ?? 768
        let first = try await RealPicture.run(
            name: "klein", pack: pack, size: size, out: env["KLEIN_OUT"],
            prompt: KleinFlow.prompt("A photo of a red fox sitting in fresh snow in a pine forest at sunrise, sharp focus",
                                     unet: unet, width: size, height: size, seed: 42))
        guard let first else { return }
        _ = try await RealPicture.run(
            name: "klein-edit", pack: pack, size: size, out: env["KLEIN_OUT"], inputs: [first],
            prompt: KleinFlow.prompt("Put a knitted blue scarf around the fox's neck. Keep everything else the same.",
                                     unet: unet, width: size, height: size, seed: 7, reference: first.lastPathComponent))
    }

    /// Taking things out, putting things in and widening the picture, each asked in several ways,
    /// to be compared by eye: the part to redraw blurred out (soft), a flat grey (grey), or still
    /// there in the picture the model looks at (seen).
    func testRedrawingParts() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let pack = env["KLEIN_PACK"], !pack.isEmpty, let a = env["KLEIN_PICTURE"], let b = env["KLEIN_SCARF"], let out = env["KLEIN_OUT"] else { throw XCTSkip("KLEIN_PICTURE not set") }
        let fox = try ImageCodec.decode(Data(contentsOf: URL(fileURLWithPath: a))).0, scarf = try ImageCodec.decode(Data(contentsOf: URL(fileURLWithPath: b))).0
        func paint(_ p: ComfyImage, _ inside: (Double, Double) -> Bool) -> ComfyMask {
            var m = ComfyMask(width: p.width, height: p.height, values: [Float](repeating: 0, count: p.width * p.height))
            for y in 0..<p.height { for x in 0..<p.width where inside((Double(x) + 0.5) / Double(p.width), (Double(y) + 0.5) / Double(p.height)) { m.values[y * p.width + x] = 1 } }
            return m
        }
        func oval(_ x: Double, _ y: Double, _ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double) -> Bool { pow((x - cx) / rx, 2) + pow((y - cy) / ry, 2) < 1 }
        let wholeFox = paint(fox) { x, y in oval(x, y, 0.55, 0.57, 0.31, 0.37) || (0.24...0.86).contains(x) && (0.64...0.89).contains(y) }
        let itsScarf = paint(scarf) { x, y in (0.33...0.68).contains(x) && (0.41...0.8).contains(y) || (0.32...0.44).contains(x) && (0.8...0.93).contains(y) }
        let corner = paint(fox) { x, y in oval(x, y, 0.14, 0.62, 0.12, 0.17) }
        let (wide, sides) = PictureEdit.extend(fox, left: fox.width * 3 / 8, top: 0, right: fox.width * 3 / 8, bottom: 0)

        let (tall, ends) = PictureEdit.extend(fox, left: 0, top: fox.height / 4, right: 0, bottom: fox.height / 4)

        let runs: [(String, ComfyImage, ComfyMask, String, String)] = [
            ("fox-soft", fox, wholeFox, "soft", "Fill in the blurred area so that the photo looks complete: only the background that belongs there, continuing the surroundings, and nothing else."),
            ("fox-grey", fox, wholeFox, "grey", "Replace the gray area with the background that belongs there, continuing the surroundings, and nothing else."),
            ("fox-seen", fox, wholeFox, "seen", "Remove the main subject and show only the background behind it."),
            ("scarf-soft", scarf, itsScarf, "soft", "Fill in the blurred area so that the photo looks complete, continuing the surroundings, and add nothing else."),
            ("scarf-grey", scarf, itsScarf, "grey", "Replace the gray area so that the photo looks complete, continuing the surroundings, and add nothing else."),
            ("add-soft", fox, corner, "soft", "In the blurred area, show a small snowman with a carrot nose. Match the light and style of the photo."),
            ("add-grey", fox, corner, "grey", "Replace the gray area with a small snowman with a carrot nose. Match the light and style of the photo."),
            ("add-seen", fox, corner, "seen", "Add a small snowman with a carrot nose on the left. Match the light and style of the photo."),
            ("wide-soft", wide, sides, "soft", "Fill in the blurred sides so that the photo continues naturally to its edges."),
            ("wide-grey", wide, sides, "grey", "Replace the gray sides so that the photo continues naturally to its edges."),
            // with fal's small add-ons, and the same without them
            ("wide-green+outpaint", wide, sides, "green", "Fill the green spaces according to the image"),
            ("wide-green", wide, sides, "green", "Fill the green spaces according to the image"),
            ("tall-green+outpaint", tall, ends, "green", "Fill the green spaces according to the image"),
            ("scarf-box+remove", scarf, itsScarf, "box", "Remove the highlighted object from the scene"),
            ("scarf-box", scarf, itsScarf, "box", "Remove the scarf-like object inside the red box, and the red box. Show what is behind it."),
            ("scarf-red", scarf, itsScarf, "red", "Remove everything highlighted in red and show what is behind it. Keep the rest of the photo the same."),
            ("fox-box+remove", fox, wholeFox, "box", "Remove the highlighted object from the scene"),
        ]
        let only = env["KLEIN_ONLY"].map { Set($0.split(separator: ",").map(String.init)) } ?? []
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, picture, painted, way, text) in runs where only.isEmpty || only.contains(name) {
            let job = try XCTUnwrap(PictureRedraw(picture, painted: painted))
            var seen = way == "seen" ? job.start : job.hidden
            if way == "grey" { for i in 0..<job.mask.values.count where job.mask.values[i] > 0 { for c in 0..<3 { seen.pixels[i * 3 + c] = 0.5 } } }
            if way == "green" { for i in 0..<job.mask.values.count where job.mask.values[i] > 0 { seen.pixels.replaceSubrange(i * 3..<i * 3 + 3, with: [0, 1, 0]) } }
            if way == "red" { seen = job.start; for i in 0..<job.mask.values.count where job.mask.values[i] > 0 { seen.pixels[i * 3] = seen.pixels[i * 3] / 2 + 0.5; seen.pixels[i * 3 + 1] /= 2; seen.pixels[i * 3 + 2] /= 2 } }
            if way == "box", let b = PictureEdit.painted(job.mask) {
                seen = job.start
                for y in b.y..<b.y + b.height { for x in b.x..<b.x + b.width where min(x - b.x, y - b.y, b.x + b.width - 1 - x, b.y + b.height - 1 - y) < 4 {
                    seen.pixels.replaceSubrange((y * seen.width + x) * 3..<(y * seen.width + x) * 3 + 3, with: [1, 0, 0])
                } }
            }
            let files = [("\(name)-start.png", ImageCodec.png(job.start)), ("\(name)-seen.png", ImageCodec.png(seen)), ("\(name)-mask.png", PictureEdit.maskFile(job.mask))]
            for (n, d) in files { try d.write(to: dir.appendingPathComponent(n)) }
            var flow = KleinFlow.prompt(text, unet: unet, width: job.width, height: job.height, seed: 11, reference: files[1].0, start: files[0].0, mask: files[2].0)
            if let plus = name.split(separator: "+").dropFirst().first {
                flow["30"] = ["class_type": "LoraLoaderModelOnly", "inputs": ["model": ["1", 0], "lora_name": "klein-\(plus).safetensors", "strength_model": 1.1]]
                flow["15"] = ["class_type": "BasicGuider", "inputs": ["model": ["30", 0], "conditioning": ["17", 0]]]
            }
            let drawn = try await RealPicture.run(name: "klein-\(name)", pack: pack,
                prompt: flow,
                width: job.width, height: job.height, out: nil, inputs: files.map { dir.appendingPathComponent($0.0) })
            guard let drawn else { continue }
            let done = job.result(try ImageCodec.decode(Data(contentsOf: drawn)).0)
            try ImageCodec.png(done).write(to: URL(fileURLWithPath: out).appendingPathComponent("klein-\(name.replacingOccurrences(of: "+", with: "-lora-")).png"))
            if name.hasPrefix("scarf") || name.hasSuffix("outpaint") { try files[1].1.write(to: URL(fileURLWithPath: out).appendingPathComponent("klein-\(name.replacingOccurrences(of: "+", with: "-lora-"))-seen.png")) }
        }
    }

    /// The fox at twice its size through the sharpening model.
    func testSharpening() throws {
        let env = ProcessInfo.processInfo.environment
        guard let model = env["UPSCALE_MODEL"], let a = env["KLEIN_PICTURE"], let out = env["KLEIN_OUT"] else { throw XCTSkip("UPSCALE_MODEL not set") }
        let fox = try ImageCodec.decode(Data(contentsOf: URL(fileURLWithPath: a))).0
        let t = Date()
        let big = try PictureUpscaler(file: URL(fileURLWithPath: model)).upscale(fox, by: 2)
        XCTAssertEqual([big.width, big.height], [fox.width * 2, fox.height * 2])
        // it's the same picture: averaged back down it hardly differs
        let back = PictureEdit.scale(big, fox.width, fox.height)
        let off = zip(back.pixels, fox.pixels).reduce(Float(0)) { $0 + abs($1.0 - $1.1) } / Float(fox.pixels.count)
        print(String(format: "CHECK sharpen: %.1f s, off by %.4f on average", Date().timeIntervalSince(t), off))
        XCTAssertLessThan(off, 0.03)
        try ImageCodec.png(big).write(to: URL(fileURLWithPath: out).appendingPathComponent("klein-sharpened.png"))
    }
}

/// Runs an API prompt through the app's ComfyServer with the engine's nodes and checks
/// the saved picture is real: the right size, not one flat colour, not all black/white.
enum RealPicture {
    static func run(name: String, pack: String, prompt: ComfyPrompt, size: Int, out: String?) async throws {
        try await run(name: name, pack: pack, prompt: prompt, width: size, height: size, out: out, file: "\(name)-\(size).png")
    }

    @discardableResult
    static func run(name: String, pack: String, size: Int, out: String?, inputs: [URL] = [], prompt: ComfyPrompt) async throws -> URL? {
        try await run(name: name, pack: pack, prompt: prompt, width: size, height: size, out: out, inputs: inputs, file: "\(name)-\(size).png")
    }

    /// The same, with pictures copied into ComfyUI's input folder first (for LoadImage);
    /// returns the saved picture (a copy that outlives the server), nil when the run failed.
    @discardableResult
    static func run(name: String, pack: String, prompt: ComfyPrompt, width: Int, height: Int, out: String?,
                    inputs: [URL] = [], file: String? = nil) async throws -> URL? {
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
        XCTAssertEqual(img.width, width); XCTAssertEqual(img.height, height)
        let (mean, std) = lumaStats(img)
        print(String(format: "CHECK %@ picture: %dx%d, mean brightness %.1f, contrast (std) %.1f", name, img.width, img.height, mean, std))
        XCTAssertGreaterThan(std, 12, "the picture is almost one flat colour")
        XCTAssertTrue(mean > 8 && mean < 247, "the picture is almost all black or all white")

        let keep = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(name)-\(UUID().uuidString.prefix(8)).png")
        try FileManager.default.copyItem(at: png, to: keep)
        if let out, !out.isEmpty {
            let dest = URL(fileURLWithPath: out).appendingPathComponent(file ?? "\(name).png")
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
