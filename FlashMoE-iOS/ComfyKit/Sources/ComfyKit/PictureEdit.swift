// PictureEdit — the pixel work around redrawing part of a picture. A model works at about
// 768×768, so it gets a window around what was painted, with enough of the surroundings to
// match them; what it draws goes back into the full-size picture under a soft edge, with
// its tone brought in line with what was there. Everything outside stays as it was.

import Foundation

/// A rectangle of whole pixels.
public struct PictureArea: Equatable, Sendable {
    public var x: Int, y: Int, width: Int, height: Int
    public init(x: Int, y: Int, width: Int, height: Int) { self.x = x; self.y = y; self.width = width; self.height = height }
}

/// One redraw: what the model gets, and how its answer goes back into the picture.
public struct PictureRedraw: @unchecked Sendable {
    /// The whole picture, grown when it was extended.
    public let picture: ComfyImage
    /// The part of it the model works on, and the size it works at.
    public let area: PictureArea
    public let width: Int, height: Int
    /// That part as it is, and with what's to go painted over by its surroundings.
    public let start: ComfyImage, hidden: ComfyImage
    /// What the model may change (1), at its size.
    public let mask: ComfyMask
    /// What of its answer is taken, at the picture's size.
    let taken: ComfyMask

    /// `painted`: 1 where the picture is to change. nil when nothing is painted.
    public init?(_ picture: ComfyImage, painted: ComfyMask, side: Int = 768) {
        guard painted.width == picture.width, painted.height == picture.height, let spot = PictureEdit.painted(painted) else { return nil }
        self.picture = picture
        area = PictureEdit.window(around: spot, width: picture.width, height: picture.height, side: side)
        (width, height) = PictureEdit.modelSize(area.width, area.height, side: side)
        // a model changes whole blocks of 16 pixels: let it have a bit more than was painted, and
        // fade out before the end of that
        let scale = Double(area.width) / Double(width)
        let edge = max(4, Int((24 * scale).rounded()))
        let mine = PictureEdit.crop(painted, area)
        let wide = PictureEdit.grow(mine, by: edge)
        taken = PictureEdit.soften(PictureEdit.grow(mine, by: edge / 2), by: edge / 2)
        start = PictureEdit.scale(PictureEdit.crop(picture, area), width, height)
        mask = PictureEdit.harden(PictureEdit.scale(wide, width, height))
        hidden = PictureEdit.hide(start, mask)
    }

    /// Everything but what's in front: `front` is 1 where that is, and keeps its edges to the pixel.
    public init?(_ picture: ComfyImage, behind front: ComfyMask, side: Int = 768) {
        guard front.width == picture.width, front.height == picture.height, front.values.contains(where: { $0 < 0.5 }) else { return nil }
        self.picture = picture
        area = PictureArea(x: 0, y: 0, width: picture.width, height: picture.height)
        (width, height) = PictureEdit.modelSize(area.width, area.height, side: side)
        taken = ComfyMask(width: front.width, height: front.height, values: front.values.map { 1 - $0 })
        start = PictureEdit.scale(picture, width, height)
        mask = PictureEdit.harden(PictureEdit.scale(taken, width, height))
        hidden = PictureEdit.hide(start, mask)
    }

    /// What the model may change as one flat colour, for asking it to replace that.
    public var grey: ComfyImage { flat(0.5, 0.5, 0.5) }
    public var green: ComfyImage { flat(0, 1, 0) }

    private func flat(_ r: Float, _ g: Float, _ b: Float) -> ComfyImage {
        var p = start
        for i in 0..<mask.values.count where mask.values[i] > 0 { p.pixels[i * 3] = r; p.pixels[i * 3 + 1] = g; p.pixels[i * 3 + 2] = b }
        return p
    }

    /// The picture with what the model drew (any size) in its place.
    public func result(_ drawn: ComfyImage) -> ComfyImage {
        let old = PictureEdit.crop(picture, area)
        let new = PictureEdit.toned(PictureEdit.scale(drawn, area.width, area.height), like: old, outside: taken)
        var out = picture
        for y in 0..<area.height {
            for x in 0..<area.width {
                let i = y * area.width + x, m = taken.values[i]
                if m <= 0 { continue }
                let o = ((area.y + y) * picture.width + area.x + x) * 3
                for c in 0..<3 { out.pixels[o + c] = min(1, max(0, old.pixels[i * 3 + c] * (1 - m) + new.pixels[i * 3 + c] * m)) }
            }
        }
        return out
    }
}

public enum PictureEdit {
    /// The smallest rectangle around everything that's painted.
    public static func painted(_ m: ComfyMask) -> PictureArea? {
        var x0 = Int.max, y0 = Int.max, x1 = -1, y1 = -1
        for y in 0..<m.height { for x in 0..<m.width where m.values[y * m.width + x] >= 0.5 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = y } }
        return x1 < 0 ? nil : PictureArea(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }

    /// A window around a spot: half as much again on every side, never smaller than the model's
    /// own size (or the picture), and no thinner than 1:2.
    public static func window(around a: PictureArea, width: Int, height: Int, side: Int) -> PictureArea {
        let pad = max(a.width, a.height) / 2
        var w = max(a.width + 2 * pad, side), h = max(a.height + 2 * pad, side)
        w = max(w, h / 2); h = max(h, w / 2)
        w = min(w, width); h = min(h, height)
        let x = min(max(0, a.x + a.width / 2 - w / 2), width - w), y = min(max(0, a.y + a.height / 2 - h / 2), height - h)
        return PictureArea(x: x, y: y, width: w, height: h)
    }

    /// The size a model works at for a part of w×h: about side² pixels at most, whole blocks of 32.
    public static func modelSize(_ w: Int, _ h: Int, side: Int) -> (Int, Int) {
        let s = min(2, sqrt(Double(side * side) / Double(max(1, w * h))))
        func whole(_ v: Int) -> Int { max(256, Int((Double(v) * s / 32).rounded()) * 32) }
        return (whole(w), whole(h))
    }

    /// The picture on a larger canvas, the new parts filled from its edges, and a mask of them.
    public static func extend(_ img: ComfyImage, left: Int, top: Int, right: Int, bottom: Int) -> (ComfyImage, ComfyMask) {
        let l = max(0, left), t = max(0, top), w = img.width + l + max(0, right), h = img.height + t + max(0, bottom)
        var out = ComfyImage(width: w, height: h, pixels: [Float](repeating: 0, count: w * h * 3))
        var mask = ComfyMask(width: w, height: h, values: [Float](repeating: 1, count: w * h))
        for y in 0..<img.height {
            let from = y * img.width * 3, to = ((y + t) * w + l) * 3
            out.pixels.replaceSubrange(to..<(to + img.width * 3), with: img.pixels[from..<(from + img.width * 3)])
            for x in 0..<img.width { mask.values[(y + t) * w + l + x] = 0 }
        }
        out = hide(out, mask)
        return (out, mask)
    }

    /// The picture in another frame, given in its own pixels: cut down where the frame is inside it,
    /// grown where it's outside. The mask is of the new parts (nil: there are none).
    public static func reframe(_ img: ComfyImage, to f: PictureArea) -> (ComfyImage, ComfyMask?)? {
        let x0 = max(0, f.x), y0 = max(0, f.y), x1 = min(img.width, f.x + f.width), y1 = min(img.height, f.y + f.height)
        guard x1 > x0, y1 > y0 else { return nil }
        let inside = crop(img, PictureArea(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
        if inside.width == f.width, inside.height == f.height { return (inside, nil) }
        return extend(inside, left: x0 - f.x, top: y0 - f.y, right: f.x + f.width - x1, bottom: f.y + f.height - y1)
    }

    /// A mask as a file for ComfyUI's Load Image, which reads it from how see-through a picture is.
    public static func maskFile(_ m: ComfyMask) -> Data {
        ImageCodec.png(ComfyImage(width: m.width, height: m.height, pixels: [Float](repeating: 0, count: m.width * m.height * 3)), alpha: m.values.map { 1 - $0 })
    }

    // MARK: Parts and sizes

    public static func crop(_ img: ComfyImage, _ a: PictureArea) -> ComfyImage {
        var px = [Float](); px.reserveCapacity(a.width * a.height * 3)
        for y in a.y..<(a.y + a.height) { let i = (y * img.width + a.x) * 3; px.append(contentsOf: img.pixels[i..<(i + a.width * 3)]) }
        return ComfyImage(width: a.width, height: a.height, pixels: px)
    }

    public static func crop(_ m: ComfyMask, _ a: PictureArea) -> ComfyMask {
        var v = [Float](); v.reserveCapacity(a.width * a.height)
        for y in a.y..<(a.y + a.height) { let i = y * m.width + a.x; v.append(contentsOf: m.values[i..<(i + a.width)]) }
        return ComfyMask(width: a.width, height: a.height, values: v)
    }

    public static func scale(_ img: ComfyImage, _ w: Int, _ h: Int) -> ComfyImage {
        ComfyImage(width: w, height: h, pixels: scale(img.pixels, 3, img.width, img.height, w, h))
    }

    public static func scale(_ m: ComfyMask, _ w: Int, _ h: Int) -> ComfyMask {
        ComfyMask(width: w, height: h, values: scale(m.values, 1, m.width, m.height, w, h))
    }

    /// Smaller by averaging, larger by blending neighbours; one direction at a time.
    static func scale(_ px: [Float], _ ch: Int, _ iw: Int, _ ih: Int, _ w: Int, _ h: Int) -> [Float] {
        if iw == w, ih == h { return px }
        let xs = weights(iw, w), ys = weights(ih, h)
        var mid = [Float](repeating: 0, count: w * ih * ch), out = [Float](repeating: 0, count: w * h * ch)
        px.withUnsafeBufferPointer { px in mid.withUnsafeMutableBufferPointer { mid in
            for y in 0..<ih { for x in 0..<w { for (k, f) in xs[x] { for c in 0..<ch { mid[(y * w + x) * ch + c] += px[(y * iw + k) * ch + c] * f } } } }
        } }
        let row = w * ch
        mid.withUnsafeBufferPointer { mid in out.withUnsafeMutableBufferPointer { out in
            for y in 0..<h { for (k, f) in ys[y] { for i in 0..<row { out[y * row + i] += mid[k * row + i] * f } } }
        } }
        return out
    }

    /// Which old pixels make up each new one, and how much of each.
    private static func weights(_ from: Int, _ to: Int) -> [[(Int, Float)]] {
        let f = Double(from) / Double(to)
        return (0..<to).map { i in
            let centre = (Double(i) + 0.5) * f, reach = max(1, f)   // a tent as wide as the step
            var w: [(Int, Float)] = [], sum: Float = 0
            for k in Int((centre - reach - 0.5).rounded(.up))...max(Int((centre - reach - 0.5).rounded(.up)), Int((centre + reach - 0.5).rounded(.down))) {
                let v = Float(1 - abs(Double(k) + 0.5 - centre) / reach)
                if v > 0 { w.append((min(from - 1, max(0, k)), v)); sum += v }
            }
            return w.map { ($0.0, $0.1 / sum) }
        }
    }

    // MARK: Masks

    static func harden(_ m: ComfyMask) -> ComfyMask { ComfyMask(width: m.width, height: m.height, values: m.values.map { $0 >= 0.5 ? 1 : 0 }) }

    /// Everything within `r` pixels (as a square) of what's masked.
    public static func grow(_ m: ComfyMask, by r: Int) -> ComfyMask {
        guard r > 0 else { return m }
        return ComfyMask(width: m.width, height: m.height, values: lines(m.values, m.width, m.height) { line, out in
            var last = -1_000_000, n = line.count
            for i in 0..<n { if line[i] >= 0.5 { last = i }; out[i] = i - last <= r ? 1 : 0 }
            last = 1_000_000; n -= 1
            while n >= 0 { if line[n] >= 0.5 { last = n }; if last - n <= r { out[n] = 1 }; n -= 1 }
        })
    }

    /// A soft edge that reaches `r` pixels to each side of the hard one.
    public static func soften(_ m: ComfyMask, by r: Int) -> ComfyMask {
        guard r > 0 else { return m }
        var v = m.values
        for part in [r - r / 2, r / 2] where part > 0 {   // two averages in a row: a smooth ramp
            v = lines(v, m.width, m.height) { line, out in
                let n = line.count
                var sum: Float = 0
                for k in -part...part { sum += line[min(n - 1, max(0, k))] }
                for i in 0..<n {
                    out[i] = sum / Float(2 * part + 1)
                    sum += line[min(n - 1, i + part + 1)] - line[max(0, i - part)]
                }
            }
        }
        return ComfyMask(width: m.width, height: m.height, values: v.map { $0 < 0.001 ? 0 : $0 > 0.999 ? 1 : $0 })
    }

    /// The same work on every row, then on every column.
    private static func lines(_ v: [Float], _ w: Int, _ h: Int, _ work: ([Float], inout [Float]) -> Void) -> [Float] {
        var out = v, a = [Float](repeating: 0, count: w), b = a
        for y in 0..<h {
            for x in 0..<w { a[x] = out[y * w + x] }
            work(a, &b)
            for x in 0..<w { out[y * w + x] = b[x] }
        }
        a = [Float](repeating: 0, count: h); b = a
        for x in 0..<w {
            for y in 0..<h { a[y] = out[y * w + x] }
            work(a, &b)
            for y in 0..<h { out[y * w + x] = b[y] }
        }
        return out
    }

    // MARK: Filling

    /// The masked part painted over with a smooth blend of what's around it.
    public static func hide(_ img: ComfyImage, _ m: ComfyMask) -> ComfyImage {
        ComfyImage(width: img.width, height: img.height, pixels: spread(img.pixels, 3, m.values.map { $0 >= 0.5 ? 0 : 1 }, img.width, img.height))
    }

    /// Values where `known` is 0 worked out from the ones where it's 1: averaged into ever smaller
    /// pictures until every gap is closed, then blended back up.
    static func spread(_ v: [Float], _ ch: Int, _ known: [Float], _ w: Int, _ h: Int) -> [Float] {
        if !known.contains(where: { $0 < 1 }) || (w == 1 && h == 1) { return v }
        let hw = (w + 1) / 2, hh = (h + 1) / 2
        var small = [Float](repeating: 0, count: hw * hh * ch), sure = [Float](repeating: 0, count: hw * hh)
        for y in 0..<h {
            for x in 0..<w {
                let k = known[y * w + x], j = (y / 2) * hw + x / 2
                if k <= 0 { continue }
                sure[j] += k
                for c in 0..<ch { small[j * ch + c] += v[(y * w + x) * ch + c] * k }
            }
        }
        for j in 0..<(hw * hh) where sure[j] > 0 {
            for c in 0..<ch { small[j * ch + c] /= sure[j] }
            sure[j] = min(1, sure[j])
        }
        small = spread(small, ch, sure, hw, hh)
        var out = v
        for y in 0..<h {
            let fy = (Float(y) + 0.5) / 2 - 0.5, y0 = Int(fy.rounded(.down)), dy = fy - Float(y0)
            let ya = min(hh - 1, max(0, y0)), yb = min(hh - 1, y0 + 1)
            for x in 0..<w {
                let k = known[y * w + x]
                if k >= 1 { continue }
                let fx = (Float(x) + 0.5) / 2 - 0.5, x0 = Int(fx.rounded(.down)), dx = fx - Float(x0)
                let xa = min(hw - 1, max(0, x0)), xb = min(hw - 1, x0 + 1)
                for c in 0..<ch {
                    let top = small[(ya * hw + xa) * ch + c] * (1 - dx) + small[(ya * hw + xb) * ch + c] * dx
                    let low = small[(yb * hw + xa) * ch + c] * (1 - dx) + small[(yb * hw + xb) * ch + c] * dx
                    let i = (y * w + x) * ch + c
                    out[i] = v[i] * k + (top * (1 - dy) + low * dy) * (1 - k)
                }
            }
        }
        return out
    }

    /// `new` with its tone shifted so that it meets `old` where nothing is taken: a model gives
    /// back even the parts it was told to keep a shade lighter or darker, and that shows as a seam.
    static func toned(_ new: ComfyImage, like old: ComfyImage, outside m: ComfyMask) -> ComfyImage {
        let w = new.width, h = new.height
        // the difference over coarse blocks, so that detail doesn't leak
        let bw = max(1, w / 16), bh = max(1, h / 16)
        var diff = [Float](repeating: 0, count: bw * bh * 3), n = [Float](repeating: 0, count: bw * bh)
        for y in 0..<h {
            for x in 0..<w where m.values[y * w + x] <= 0 {
                let j = min(bh - 1, y * bh / h) * bw + min(bw - 1, x * bw / w), i = (y * w + x) * 3
                n[j] += 1
                for c in 0..<3 { diff[j * 3 + c] += old.pixels[i + c] - new.pixels[i + c] }
            }
        }
        guard n.contains(where: { $0 > 0 }) else { return new }
        for j in 0..<n.count where n[j] > 0 {
            for c in 0..<3 { diff[j * 3 + c] = min(0.12, max(-0.12, diff[j * 3 + c] / n[j])) }
            n[j] = 1
        }
        let shift = scale(spread(diff, 3, n, bw, bh), 3, bw, bh, w, h)
        var out = new
        for i in 0..<out.pixels.count { out.pixels[i] += shift[i] }
        return out
    }
}
