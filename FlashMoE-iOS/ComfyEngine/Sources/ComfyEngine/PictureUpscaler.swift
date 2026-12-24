// PictureUpscaler — makes pictures sharper and bigger with Real-ESRGAN's small network
// (SRVGGNetCompact: 32 3x3 convolutions, 1.2M weights; realesr-general-x4v3, BSD-3-Clause).
// Works through a picture in tiles that overlap by all the network can see, so there are no
// seams and the memory it takes doesn't grow with the picture.
import ComfyKit
import Foundation
import MLX

public final class PictureUpscaler: @unchecked Sendable {
    /// How many times wider and taller the network makes a picture.
    public let scale: Int
    private var convs: [(weight: MLXArray, bias: MLXArray)] = []
    private var slopes: [MLXArray] = []
    /// Pixels around a tile that change its result: one for each convolution.
    private var reach: Int { convs.count }
    static let tile = 256

    public init(file: URL) throws {
        EngineHooks.inUse = true
        let all = try loadArrays(url: file)
        // PyTorch checkpoints call them params.body.N or body.N; N counts convolutions and their PReLUs in turn
        func at(_ i: Int, _ k: String) -> MLXArray? { all["body.\(i).\(k)"] ?? all["params.body.\(i).\(k)"] ?? all["params_ema.body.\(i).\(k)"] }
        var i = 0
        while let w = at(i, "weight") {
            if w.ndim == 1 { slopes.append(w.asType(.float32)) }
            else if w.ndim == 4, let b = at(i, "bias") {
                let torchLayout = w.dim(3) == 3 && w.dim(2) == 3 && w.dim(1) != 3 || (w.dim(3) == 3 && w.dim(2) == 3 && i == 0 && at(2, "weight")?.dim(3) == 3)
                convs.append(((torchLayout ? w.transposed(0, 2, 3, 1) : w).asType(.float32), b.asType(.float32)))
            } else { break }
            i += 1
        }
        guard let last = convs.last, slopes.count == convs.count - 1, convs[0].weight.dim(3) == 3,
              let s = [1, 2, 3, 4].first(where: { 3 * $0 * $0 == last.bias.dim(0) }) else {
            throw NodeError("\(file.lastPathComponent) isn't an upscale model this phone can run (Real-ESRGAN's compact models are).")
        }
        scale = s
        eval(convs.map(\.weight) + convs.map(\.bias) + slopes)
    }

    /// [1, H, W, 3] in 0…1 → [1, H·scale, W·scale, 3], not clipped.
    func forward(_ x: MLXArray) -> MLXArray {
        let h = x.dim(1), w = x.dim(2), s = scale
        var y = x
        for (i, c) in convs.enumerated() {
            y = conv2d(y, c.weight, padding: 1) + c.bias
            if i < slopes.count { y = maximum(y, 0) + slopes[i] * minimum(y, 0) }
        }
        y = y.reshaped([1, h, w, 3, s, s]).transposed(0, 1, 4, 2, 5, 3).reshaped([1, h * s, w * s, 3])
        let near = broadcast(x.reshaped([1, h, 1, w, 1, 3]), to: [1, h, s, w, s, 3]).reshaped([1, h * s, w * s, 3])
        return y + near
    }

    /// `by`: how much bigger the result is, the network's own `scale` or a whole part of it (4 → 2).
    /// `onTile` is told about every tile; it can throw to stop.
    public func upscale(_ p: ComfyImage, by: Int? = nil, onTile: (Int, Int) throws -> Void = { _, _ in }) throws -> ComfyImage {
        let out = by ?? scale, down = scale / max(1, out)
        guard out >= 1, down * out == scale else { throw NodeError("This model makes pictures \(scale) times bigger, not \(out).") }
        let W = p.width * out, H = p.height * out
        var px = [Float](repeating: 0, count: W * H * 3)
        let whole = MLXArray(p.pixels, [1, p.height, p.width, 3])
        let cols = (p.width + Self.tile - 1) / Self.tile, rows = (p.height + Self.tile - 1) / Self.tile
        for r in 0..<rows {
            for c in 0..<cols {
                EngineHooks.pausePoint()
                try onTile(r * cols + c, rows * cols)
                let x0 = c * Self.tile, y0 = r * Self.tile, x1 = min(p.width, x0 + Self.tile), y1 = min(p.height, y0 + Self.tile)
                // the picture's own edges stay edges: the network pads those itself
                let ax = max(0, x0 - reach), ay = max(0, y0 - reach), bx = min(p.width, x1 + reach), by = min(p.height, y1 + reach)
                var t = forward(whole[0..., ay..<by, ax..<bx, 0...])
                t = t[0..., ((y0 - ay) * scale)..<((y1 - ay) * scale), ((x0 - ax) * scale)..<((x1 - ax) * scale), 0...]
                let tw = (x1 - x0) * out, th = (y1 - y0) * out
                if down > 1 { t = t.reshaped([1, th, down, tw, down, 3]).mean(axes: [2, 4]) }
                let v = clip(t, min: 0, max: 1).asType(.float32).asArray(Float.self)
                for y in 0..<th {
                    let at = ((y0 * out + y) * W + x0 * out) * 3
                    px.replaceSubrange(at..<(at + tw * 3), with: v[(y * tw * 3)..<((y + 1) * tw * 3)])
                }
            }
        }
        try onTile(rows * cols, rows * cols)
        EngineMemory.log("sharpening")
        return ComfyImage(width: W, height: H, pixels: px)
    }
}
