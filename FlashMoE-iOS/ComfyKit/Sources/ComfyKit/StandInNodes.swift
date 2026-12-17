// StandInNodes — fake model nodes for testing the server and the frontend without
// a GPU: the default workflow's nodes, where KSampler "samples" a gradient whose
// colours depend on the seed and prompt, with progress and live previews.

import Foundation

public enum StandInNodes {
    struct Latent { var width: Int; var height: Int; var batch: Int; var seed: UInt64; var text: String }

    public static func register(on r: NodeRegistry, stepDelay: Double = 0.03) {
        r.register("CheckpointLoaderSimple") { run in
            let name = try run.string("ckpt_name")
            return NodeResult(["model:" + name, "clip:" + name, "vae:" + name])
        }
        r.register("CLIPTextEncode") { run in
            NodeResult([try run.string("text")])
        }
        r.register("EmptyLatentImage") { run in
            NodeResult([Latent(width: try run.int("width"), height: try run.int("height"),
                               batch: try run.int("batch_size"), seed: 0, text: "")])
        }
        r.register("KSampler") { run in
            var latent = try run.value("latent_image", as: Latent.self)
            let steps = try run.int("steps")
            latent.seed = try run.uint64("seed")
            latent.text = (run.optional("positive", as: String.self) ?? "")
            for i in 0..<steps {
                try run.checkInterrupted()
                if stepDelay > 0 { try await Task.sleep(nanoseconds: UInt64(stepDelay * 1e9)) }
                let partial = gradient(latent, fraction: Float(i + 1) / Float(max(1, steps)))
                run.progress(i + 1, steps, partial)
            }
            return NodeResult([latent])
        }
        r.register("VAEDecode") { run in
            let latent = try run.value("samples", as: Latent.self)
            return NodeResult([Array(repeating: gradient(latent, fraction: 1), count: max(1, latent.batch))])
        }
    }

    static func gradient(_ l: Latent, fraction: Float) -> ComfyImage {
        var h: UInt64 = l.seed &* 0x9E3779B97F4A7C15
        for b in l.text.utf8 { h = (h ^ UInt64(b)) &* 0x100000001B3 }
        let a = [Float(h & 0xFF), Float((h >> 8) & 0xFF), Float((h >> 16) & 0xFF)].map { $0 / 255 }
        let b = [Float((h >> 24) & 0xFF), Float((h >> 32) & 0xFF), Float((h >> 40) & 0xFF)].map { $0 / 255 }
        let w = max(1, l.width), hh = max(1, l.height)
        var px = [Float](repeating: 0, count: w * hh * 3)
        for y in 0..<hh {
            for x in 0..<w {
                let t = Float(x + y) / Float(max(1, w + hh - 2))
                for c in 0..<3 {
                    let v = a[c] * (1 - t) + b[c] * t
                    px[(y * w + x) * 3 + c] = 0.5 + (v - 0.5) * fraction
                }
            }
        }
        return ComfyImage(width: w, height: hh, pixels: px)
    }
}
