// BuiltinNodes — ComfyUI's nodes that need no model: saving, previewing and
// loading pictures, and simple picture operations. Behaviour follows nodes.py.

import Foundation

enum BuiltinNodes {
    static func register(on r: NodeRegistry) {
        r.register("SaveImage") { run in
            let images = try run.images("images")
            let ui = try save(run, images, prefix: try run.string("filename_prefix"), folder: run.files.output, type: "output")
            return NodeResult([images], ui: ui)
        }
        r.register("PreviewImage") { run in
            let images = try run.images("images")
            let letters = "abcdefghijklmnopqrstuvwxyz"
            let tag = String((0..<5).map { _ in letters.randomElement()! })
            let ui = try save(run, images, prefix: "ComfyUI_temp_" + tag, folder: run.files.temp, type: "temp")
            return NodeResult([images], ui: ui)
        }
        r.register("LoadImage", changeKey: { run in
            guard let name = run.inputs["image"] as? String, let url = inputFile(run.files, name),
                  let a = try? FileManager.default.attributesOfItem(atPath: url.path) else { return "missing" }
            return "\((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)-\((a[.size] as? NSNumber)?.intValue ?? 0)"
        }) { run in
            let name = try run.string("image")
            guard let url = inputFile(run.files, name), let data = try? Data(contentsOf: url) else {
                throw NodeError("Load Image: \(name) isn't in the input folder.")
            }
            let (img, mask) = try ImageCodec.decode(data)
            let m = mask ?? ComfyMask(width: 64, height: 64, values: [Float](repeating: 0, count: 64 * 64))
            return NodeResult([[img], [m]])
        }
        r.register("ImageInvert") { run in
            NodeResult([try run.images("image").map { i in
                ComfyImage(width: i.width, height: i.height, pixels: i.pixels.map { 1 - $0 })
            }])
        }
        r.register("EmptyImage") { run in
            let w = try run.int("width"), h = try run.int("height"), n = try run.int("batch_size"), c = try run.int("color")
            let rgb = [Float((c >> 16) & 0xFF) / 255, Float((c >> 8) & 0xFF) / 255, Float(c & 0xFF) / 255]
            var px = [Float](repeating: 0, count: w * h * 3)
            for i in 0..<(w * h) { px[i * 3] = rgb[0]; px[i * 3 + 1] = rgb[1]; px[i * 3 + 2] = rgb[2] }
            return NodeResult([Array(repeating: ComfyImage(width: w, height: h, pixels: px), count: n)])
        }
        r.register("ImageScale") { run in
            let method = try run.string("upscale_method"), crop = try run.string("crop") == "center"
            var w = try run.int("width"), h = try run.int("height")
            let images = try run.images("image")
            if w == 0 && h == 0 { return NodeResult([images]) }
            if let f = images.first {
                if w == 0 { w = max(1, Int((Double(f.width) * Double(h) / Double(f.height)).rounded())) }
                if h == 0 { h = max(1, Int((Double(f.height) * Double(w) / Double(f.width)).rounded())) }
            }
            return NodeResult([images.map { resize($0, w, h, method: method, cropCenter: crop) }])
        }
        r.register("ImageScaleBy") { run in
            let method = try run.string("upscale_method"), s = try run.double("scale_by")
            return NodeResult([try run.images("image").map {
                resize($0, max(1, Int((Double($0.width) * s).rounded())), max(1, Int((Double($0.height) * s).rounded())),
                       method: method, cropCenter: false)
            }])
        }
        r.register("ImageBatch") { run in
            let a = try run.images("image1"), b = try run.images("image2")
            guard let f = a.first else { return NodeResult([b]) }
            let fitted = b.map { $0.width == f.width && $0.height == f.height ? $0
                : resize($0, f.width, f.height, method: "bilinear", cropCenter: true) }
            return NodeResult([a + fitted])
        }
        r.register("ImagePadForOutpaint") { run in
            let images = try run.images("image")
            let l = try run.int("left"), t = try run.int("top"), rt = try run.int("right"), b = try run.int("bottom")
            let feather = try run.int("feathering")
            var outImages: [ComfyImage] = [], outMasks: [ComfyMask] = []
            for img in images {
                let (w, h) = (img.width, img.height)
                let W = w + l + rt, H = h + t + b
                var px = [Float](repeating: 0.5, count: W * H * 3)
                for y in 0..<h {
                    let src = y * w * 3, dst = ((y + t) * W + l) * 3
                    px.replaceSubrange(dst..<(dst + w * 3), with: img.pixels[src..<(src + w * 3)])
                }
                var mask = [Float](repeating: 1, count: W * H)
                let useFeather = feather > 0 && feather * 2 < h && feather * 2 < w
                for i in 0..<h {
                    for j in 0..<w {
                        var v: Float = 0
                        if useFeather {
                            let dt = t != 0 ? i : h, db = b != 0 ? h - i : h
                            let dl = l != 0 ? j : w, dr = rt != 0 ? w - j : w
                            let d = min(dt, db, dl, dr)
                            if d < feather { let x = Float(feather - d) / Float(feather); v = x * x }
                        }
                        mask[(i + t) * W + j + l] = v
                    }
                }
                outImages.append(ComfyImage(width: W, height: H, pixels: px))
                outMasks.append(ComfyMask(width: W, height: H, values: mask))
            }
            return NodeResult([outImages, outMasks])
        }
    }

    /// `name` in input/ ("sub/a.png", or "a.png [output]" to take it from another folder).
    static func inputFile(_ files: ComfyFiles, _ name: String) -> URL? {
        var n = name, base = files.input
        for t in ["input", "output", "temp"] where n.hasSuffix(" [\(t)]") {
            n = String(n.dropLast(t.count + 3)); base = files.folder(type: t) ?? base
        }
        return files.safeJoin(base, n)
    }

    /// Saves pictures as ComfyUI does ("<prefix>_00001_.png", the workflow in the PNG).
    static func save(_ run: NodeRun, _ images: [ComfyImage], prefix rawPrefix: String, folder: URL, type: String) throws -> [String: Any] {
        guard let first = images.first else { return ["images": [Any]()] }
        var prefix = rawPrefix
        if prefix.contains("%") {
            let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
            func two(_ v: Int?) -> String { String(format: "%02ld", v ?? 0) }
            let vars = ["%width%": "\(first.width)", "%height%": "\(first.height)", "%year%": "\(c.year ?? 0)",
                        "%month%": two(c.month), "%day%": two(c.day), "%hour%": two(c.hour),
                        "%minute%": two(c.minute), "%second%": two(c.second)]
            for (k, v) in vars { prefix = prefix.replacingOccurrences(of: k, with: v) }
        }
        let norm = (prefix as NSString).standardizingPath
        let sub = (norm as NSString).deletingLastPathComponent
        let base = (norm as NSString).lastPathComponent.isEmpty ? "ComfyUI" : (norm as NSString).lastPathComponent
        guard let dir = sub.isEmpty || sub == "." ? folder : run.files.safeJoin(folder, sub) else {
            throw NodeError("Saving outside the output folder isn't allowed.")
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var text: [(String, String)] = []
        if type == "output" {
            text.append(("prompt", String(decoding: JSONText.data(run.prompt), as: UTF8.self)))
            for (k, v) in (run.extraPNGInfo ?? [:]).sorted(by: { $0.key < $1.key }) {
                text.append((k, String(decoding: JSONText.data(v), as: UTF8.self)))
            }
        }
        var counter = run.files.nextCounter(in: dir, prefix: base)
        var results: [[String: Any]] = []
        for (i, img) in images.enumerated() {
            let name = base.replacingOccurrences(of: "%batch_num%", with: "\(i)") + String(format: "_%05ld_.png", counter)
            try ImageCodec.png(img, text: text).write(to: dir.appendingPathComponent(name), options: .atomic)
            results.append(["filename": name, "subfolder": sub == "." ? "" : sub, "type": type])
            counter += 1
        }
        return ["images": results]
    }

    /// Resizes (nearest for "nearest-exact", box average when shrinking with "area",
    /// bilinear otherwise), cropping to the new aspect ratio first when asked.
    static func resize(_ img: ComfyImage, _ w: Int, _ h: Int, method: String, cropCenter: Bool) -> ComfyImage {
        var x0 = 0.0, y0 = 0.0, sw = Double(img.width), sh = Double(img.height)
        if cropCenter {
            let oldAspect = sw / sh, newAspect = Double(w) / Double(h)
            if oldAspect > newAspect { let cw = sh * newAspect; x0 = (sw - cw) / 2; sw = cw }
            else if oldAspect < newAspect { let ch = sw / newAspect; y0 = (sh - ch) / 2; sh = ch }
        }
        var px = [Float](repeating: 0, count: w * h * 3)
        let fx = sw / Double(w), fy = sh / Double(h)
        let iw = img.width, ih = img.height
        @inline(__always) func at(_ x: Int, _ y: Int, _ c: Int) -> Float {
            img.pixels[(min(ih - 1, max(0, y)) * iw + min(iw - 1, max(0, x))) * 3 + c]
        }
        for y in 0..<h {
            for x in 0..<w {
                for c in 0..<3 {
                    var v: Float
                    if method == "nearest-exact" {
                        v = at(Int(x0 + (Double(x) + 0.5) * fx), Int(y0 + (Double(y) + 0.5) * fy), c)
                    } else if method == "area" && (fx > 1 || fy > 1) {
                        let ax = Int(x0 + Double(x) * fx), bx = max(ax + 1, Int(x0 + Double(x + 1) * fx))
                        let ay = Int(y0 + Double(y) * fy), by = max(ay + 1, Int(y0 + Double(y + 1) * fy))
                        var s: Float = 0
                        for yy in ay..<by { for xx in ax..<bx { s += at(xx, yy, c) } }
                        v = s / Float((bx - ax) * (by - ay))
                    } else {
                        let sx = x0 + (Double(x) + 0.5) * fx - 0.5, sy = y0 + (Double(y) + 0.5) * fy - 0.5
                        let xi = Int(sx.rounded(.down)), yi = Int(sy.rounded(.down))
                        let dx = Float(sx - Double(xi)), dy = Float(sy - Double(yi))
                        let top = at(xi, yi, c) * (1 - dx) + at(xi + 1, yi, c) * dx
                        let bottom = at(xi, yi + 1, c) * (1 - dx) + at(xi + 1, yi + 1, c) * dx
                        v = top * (1 - dy) + bottom * dy
                    }
                    px[(y * w + x) * 3 + c] = v
                }
            }
        }
        return ComfyImage(width: w, height: h, pixels: px)
    }
}
