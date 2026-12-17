import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ComfyKit

/// ComfyUI's default workflow in API format (what the frontend sends to /prompt).
func defaultPrompt(seed: Int = 156680208700286, text: String = "beautiful scenery nature glass bottle landscape") -> [String: Any] {
    [
        "3": ["class_type": "KSampler", "inputs": ["seed": seed, "steps": 4, "cfg": 8, "sampler_name": "euler",
                                                    "scheduler": "normal", "denoise": 1, "model": ["4", 0],
                                                    "positive": ["6", 0], "negative": ["7", 0], "latent_image": ["5", 0]]],
        "4": ["class_type": "CheckpointLoaderSimple", "inputs": ["ckpt_name": "standin-v1.safetensors"]],
        "5": ["class_type": "EmptyLatentImage", "inputs": ["width": 64, "height": 48, "batch_size": 1]],
        "6": ["class_type": "CLIPTextEncode", "inputs": ["text": text, "clip": ["4", 1]]],
        "7": ["class_type": "CLIPTextEncode", "inputs": ["text": "text, watermark", "clip": ["4", 1]]],
        "8": ["class_type": "VAEDecode", "inputs": ["samples": ["3", 0], "vae": ["4", 2]]],
        "9": ["class_type": "SaveImage", "inputs": ["filename_prefix": "ComfyUI", "images": ["8", 0]]],
    ]
}

final class ComfyKitTests: XCTestCase {
    var dir: URL!
    var server: ComfyServer!
    var base: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("comfykit-\(UUID().uuidString)")
        server = ComfyServer(frontend: nil, dataRoot: dir)
        StandInNodes.register(on: server.registry, stepDelay: 0)
        let ckpt = server.files.modelFolder("checkpoints").appendingPathComponent("standin-v1.safetensors")
        FileManager.default.createFile(atPath: ckpt.path, contents: Data("{}".utf8))
        let port = try server.start(host: "127.0.0.1", port: 0)
        base = URL(string: "http://127.0.0.1:\(port)")!
    }

    override func tearDown() {
        server.stop()
        try? FileManager.default.removeItem(at: dir)
    }

    func request(_ method: String, _ path: String, json: Any? = nil, body: Data? = nil,
                 contentType: String? = nil) async throws -> (Int, Data) {
        var r = URLRequest(url: URL(string: path, relativeTo: base)!)
        r.httpMethod = method
        if let json {
            r.httpBody = try JSONSerialization.data(withJSONObject: json)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else if let body {
            r.httpBody = body
            if let contentType { r.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        }
        let (d, resp) = try await URLSession.shared.data(for: r)
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, d)
    }

    func getJSON(_ path: String) async throws -> Any {
        let (code, d) = try await request("GET", path)
        XCTAssertEqual(code, 200, path)
        return try JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed])
    }

    func waitForHistory(_ id: String) async throws -> [String: Any] {
        for _ in 0..<200 {
            if let h = try await getJSON("/api/history/\(id)") as? [String: Any], let item = h[id] as? [String: Any] {
                return item
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("prompt \(id) never finished")
        return [:]
    }

    func testObjectInfoFillsFileLists() async throws {
        let info = try await getJSON("/api/object_info") as! [String: Any]
        XCTAssertNotNil(info["KSampler"])
        let loader = info["CheckpointLoaderSimple"] as! [String: Any]
        let req = (loader["input"] as! [String: Any])["required"] as! [String: Any]
        let names = (req["ckpt_name"] as! [Any])[0] as! [String]
        XCTAssertEqual(names, ["standin-v1.safetensors"])
        let one = try await getJSON("/object_info/SaveImage") as! [String: Any]
        XCTAssertNotNil(one["SaveImage"])
    }

    func testValidationErrorsLikeComfyUI() throws {
        var p = defaultPrompt()
        p["4"] = ["class_type": "CheckpointLoaderSimple", "inputs": ["ckpt_name": "nope.safetensors"]]
        let v = server.executor.validate(p)
        XCTAssertEqual((v.error?["type"] as? String), "prompt_outputs_failed_validation")
        let e = ((v.nodeErrors["4"] as? [String: Any])?["errors"] as? [[String: Any]])?.first
        XCTAssertEqual(e?["type"] as? String, "value_not_in_list")
        XCTAssertEqual((v.nodeErrors["4"] as? [String: Any])?["dependent_outputs"] as? [String], ["9"])

        var q = defaultPrompt()
        q["3"] = ["class_type": "FancySampler", "inputs": [:] as [String: Any]]
        XCTAssertEqual(server.executor.validate(q).error?["type"] as? String, "missing_node_type")

        var r = defaultPrompt()
        var ks = (r["3"] as! [String: Any])["inputs"] as! [String: Any]
        ks["steps"] = 0
        r["3"] = ["class_type": "KSampler", "inputs": ks]
        let e2 = ((server.executor.validate(r).nodeErrors["3"] as? [String: Any])?["errors"] as? [[String: Any]])?.first
        XCTAssertEqual(e2?["type"] as? String, "value_smaller_than_min")

        XCTAssertNil(server.executor.validate(defaultPrompt()).error)
        XCTAssertEqual(server.executor.validate(["1": ["class_type": "EmptyLatentImage",
                                                       "inputs": ["width": 64, "height": 64, "batch_size": 1]]]).error?["type"] as? String,
                       "prompt_no_outputs")
    }

    func testPromptRunsSavesAndCaches() async throws {
        let (code, d) = try await request("POST", "/api/prompt", json: [
            "prompt": defaultPrompt(), "client_id": "test",
            "extra_data": ["extra_pnginfo": ["workflow": ["id": "wf-1", "nodes": [Any]()]]]])
        XCTAssertEqual(code, 200, String(decoding: d, as: UTF8.self))
        let id = (try JSONSerialization.jsonObject(with: d) as! [String: Any])["prompt_id"] as! String
        let h = try await waitForHistory(id)
        let status = h["status"] as! [String: Any]
        XCTAssertEqual(status["status_str"] as? String, "success")
        let images = ((h["outputs"] as! [String: Any])["9"] as! [String: Any])["images"] as! [[String: Any]]
        XCTAssertEqual(images.first?["filename"] as? String, "ComfyUI_00001_.png")
        XCTAssertEqual(images.first?["type"] as? String, "output")

        // /view gives the PNG, with the prompt and workflow inside
        let (vc, png) = try await request("GET", "/view?filename=ComfyUI_00001_.png&type=output&subfolder=")
        XCTAssertEqual(vc, 200)
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        let text = ImageCodec.pngText(png)
        XCTAssertNotNil(text["prompt"])
        XCTAssertTrue(text["workflow"]?.contains("wf-1") ?? false)

        // the same prompt again: everything but the output comes from the cache
        let (_, d2) = try await request("POST", "/prompt", json: ["prompt": defaultPrompt()])
        let id2 = (try JSONSerialization.jsonObject(with: d2) as! [String: Any])["prompt_id"] as! String
        let h2 = try await waitForHistory(id2)
        let msgs = (h2["status"] as! [String: Any])["messages"] as! [[Any]]
        let cached = msgs.first { $0[0] as? String == "execution_cached" }?[1] as? [String: Any]
        XCTAssertEqual(Set(cached?["nodes"] as? [String] ?? []), Set(["3", "4", "5", "6", "7", "8", "9"]))

        // a new seed reruns the sampler but not the loader or text encoders
        let (_, d3) = try await request("POST", "/prompt", json: ["prompt": defaultPrompt(seed: 7)])
        let id3 = (try JSONSerialization.jsonObject(with: d3) as! [String: Any])["prompt_id"] as! String
        let h3 = try await waitForHistory(id3)
        let msgs3 = (h3["status"] as! [String: Any])["messages"] as! [[Any]]
        let cached3 = msgs3.first { $0[0] as? String == "execution_cached" }?[1] as? [String: Any]
        XCTAssertEqual(Set(cached3?["nodes"] as? [String] ?? []), Set(["4", "5", "6", "7"]))
        let img3 = ((h3["outputs"] as! [String: Any])["9"] as! [String: Any])["images"] as! [[String: Any]]
        XCTAssertEqual(img3.first?["filename"] as? String, "ComfyUI_00003_.png")

        // jobs API
        let jobs = try await getJSON("/api/jobs?status=completed&limit=2") as! [String: Any]
        let list = jobs["jobs"] as! [[String: Any]]
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list.first?["id"] as? String, id3)
        XCTAssertEqual((jobs["pagination"] as! [String: Any])["total"] as? Int, 3)
        XCTAssertEqual((list.first?["preview_output"] as? [String: Any])?["filename"] as? String, "ComfyUI_00003_.png")
        let job = try await getJSON("/api/jobs/\(id)") as! [String: Any]
        XCTAssertEqual(job["workflow_id"] as? String, "wf-1")
        XCTAssertNotNil(job["outputs"])
    }

    func testInvalidPromptIs400() async throws {
        let (code, d) = try await request("POST", "/api/prompt", json: ["prompt": ["1": ["class_type": "Nope", "inputs": [:] as [String: Any]]]])
        XCTAssertEqual(code, 400)
        let j = try JSONSerialization.jsonObject(with: d) as! [String: Any]
        XCTAssertEqual((j["error"] as? [String: Any])?["type"] as? String, "missing_node_type")
    }

    func testUserDataAndSettings() async throws {
        let wf = Data(#"{"nodes":[]}"#.utf8)
        let (c1, r1) = try await request("POST", "/api/userdata/workflows%2Fmine.json?overwrite=true&full_info=true", body: wf)
        XCTAssertEqual(c1, 200, String(decoding: r1, as: UTF8.self))
        XCTAssertEqual((try JSONSerialization.jsonObject(with: r1) as? [String: Any])?["path"] as? String, "workflows/mine.json")
        let list = try await getJSON("/api/userdata?dir=workflows&recurse=true&split=false&full_info=true") as! [[String: Any]]
        XCTAssertEqual(list.first?["path"] as? String, "mine.json")
        let (c2, got) = try await request("GET", "/api/userdata/workflows%2Fmine.json")
        XCTAssertEqual(c2, 200)
        XCTAssertEqual(got, wf)
        let (c3, _) = try await request("POST", "/api/userdata/workflows%2Fmine.json/move/workflows%2Fours.json")
        XCTAssertEqual(c3, 200)
        let v2 = try await getJSON("/api/v2/userdata?path=workflows") as! [[String: Any]]
        XCTAssertEqual(v2.map { $0["name"] as? String }, ["ours.json"])
        let (c4, _) = try await request("DELETE", "/api/userdata/workflows%2Fours.json")
        XCTAssertEqual(c4, 204)

        let (c5, _) = try await request("POST", "/api/settings", json: ["Comfy.ColorPalette": "dark"])
        XCTAssertEqual(c5, 200)
        let (c6, _) = try await request("POST", "/api/settings/Comfy.Locale", json: "en")
        XCTAssertEqual(c6, 200)
        let s = try await getJSON("/api/settings") as! [String: Any]
        XCTAssertEqual(s["Comfy.ColorPalette"] as? String, "dark")
        let locale = try await getJSON("/api/settings/Comfy.Locale") as? String
        XCTAssertEqual(locale, "en")
        let users = try await getJSON("/api/users") as! [String: Any]
        XCTAssertEqual(users["storage"] as? String, "server")
    }

    func testUploadImage() async throws {
        let img = ComfyImage(width: 2, height: 2, pixels: [Float](repeating: 0.5, count: 12))
        let png = ImageCodec.png(img)
        let boundary = "----comfykit"
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"cat.png\"\r\nContent-Type: image/png\r\n\r\n".utf8))
        body.append(png)
        body.append(Data("\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"type\"\r\n\r\ninput\r\n--\(boundary)--\r\n".utf8))
        let (c, d) = try await request("POST", "/api/upload/image", body: body, contentType: "multipart/form-data; boundary=\(boundary)")
        XCTAssertEqual(c, 200, String(decoding: d, as: UTF8.self))
        XCTAssertEqual((try JSONSerialization.jsonObject(with: d) as? [String: Any])?["name"] as? String, "cat.png")
        // same picture again: reused, not renamed
        let (_, d2) = try await request("POST", "/api/upload/image", body: body, contentType: "multipart/form-data; boundary=\(boundary)")
        XCTAssertEqual((try JSONSerialization.jsonObject(with: d2) as? [String: Any])?["name"] as? String, "cat.png")
        XCTAssertEqual(server.files.inputImages(), ["cat.png"])
        let (vc, back) = try await request("GET", "/api/view?filename=cat.png&type=input")
        XCTAssertEqual(vc, 200)
        XCTAssertEqual(back, png)
    }

    func testQueueAndInterrupt() async throws {
        server.stop()
        server = ComfyServer(frontend: nil, dataRoot: dir)
        StandInNodes.register(on: server.registry, stepDelay: 0.2)
        let port = try server.start(host: "127.0.0.1", port: 0)
        base = URL(string: "http://127.0.0.1:\(port)")!
        var p = defaultPrompt()
        var ks = (p["3"] as! [String: Any])["inputs"] as! [String: Any]
        ks["steps"] = 50
        p["3"] = ["class_type": "KSampler", "inputs": ks]
        let (_, d1) = try await request("POST", "/api/prompt", json: ["prompt": p])
        let id1 = (try JSONSerialization.jsonObject(with: d1) as! [String: Any])["prompt_id"] as! String
        let (_, d2) = try await request("POST", "/api/prompt", json: ["prompt": p])
        let id2 = (try JSONSerialization.jsonObject(with: d2) as! [String: Any])["prompt_id"] as! String
        try await Task.sleep(nanoseconds: 400_000_000)
        let q = try await getJSON("/api/queue") as! [String: Any]
        XCTAssertEqual(((q["queue_running"] as! [[Any]]).first?[1]) as? String, id1)
        XCTAssertEqual(((q["queue_pending"] as! [[Any]]).first?[1]) as? String, id2)
        let (_, c2) = try await request("POST", "/api/queue", json: ["delete": [id2]])
        _ = c2
        let (ic, _) = try await request("POST", "/api/interrupt", json: [String: Any]())
        XCTAssertEqual(ic, 200)
        let h = try await waitForHistory(id1)
        XCTAssertEqual((h["status"] as! [String: Any])["status_str"] as? String, "error")
        let job = try await getJSON("/api/jobs/\(id1)") as! [String: Any]
        XCTAssertEqual(job["status"] as? String, "cancelled")
        let (nf, _) = try await request("GET", "/api/jobs/\(id2)")
        XCTAssertEqual(nf, 404)
    }

    func testMultipartAndPNGText() {
        let img = ComfyImage(width: 3, height: 1, pixels: [1, 0, 0, 0, 1, 0, 0, 0, 1])
        let png = ImageCodec.png(img, alpha: [1, 0.5, 0], text: [("prompt", "{\"a\":1}")])
        XCTAssertEqual(ImageCodec.pngText(png)["prompt"], "{\"a\":1}")
        XCTAssertEqual(png[png.startIndex + 25], 6)   // colour type RGBA
    }
}
