// ImageCodec — PNG writing with ComfyUI's metadata (the "prompt" and "workflow"
// text chunks, so a saved picture dragged onto ComfyUI anywhere brings its workflow
// back), JPEG previews and decoding uploads. Pure Swift PNG on Linux; ImageIO and
// zlib (Compression) on Apple platforms.

import Foundation
#if canImport(ImageIO)
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
#endif
#if canImport(Compression)
import Compression
#endif

public enum ImageCodec {

    /// PNG of an RGB picture with tEXt chunks.
    /// With `alpha` (0…1 opacity per pixel), an RGBA PNG.
    public static func png(_ img: ComfyImage, alpha: [Float]? = nil, text: [(String, String)] = []) -> Data {
        let w = img.width, h = img.height
        let rgb = img.rgb8()
        let a = alpha.flatMap { $0.count == w * h ? $0 : nil }
        let ch = a == nil ? 3 : 4
        // filter byte 0 before every row
        var raw = [UInt8](); raw.reserveCapacity((w * ch + 1) * h)
        for y in 0..<h {
            raw.append(0)
            if let a {
                for x in 0..<w {
                    let i = y * w + x
                    raw.append(rgb[i * 3]); raw.append(rgb[i * 3 + 1]); raw.append(rgb[i * 3 + 2])
                    raw.append(UInt8(max(0, min(255, (a[i] * 255).rounded()))))
                }
            } else {
                raw.append(contentsOf: rgb[(y * w * 3)..<((y + 1) * w * 3)])
            }
        }
        var out = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        var ihdr = Data()
        ihdr.append(be32(UInt32(w))); ihdr.append(be32(UInt32(h)))
        // 8-bit, RGB or RGBA, deflate, no filter, no interlace
        ihdr.append(contentsOf: [8, a == nil ? 2 : 6, 0, 0, 0])
        chunk(&out, "IHDR", ihdr)
        for (k, v) in text {
            var t = Data(k.utf8); t.append(0); t.append(Data(v.utf8))
            chunk(&out, "tEXt", t)
        }
        chunk(&out, "IDAT", zlib(raw))
        chunk(&out, "IEND", Data())
        return out
    }

    /// JPEG for live previews (PNG where JPEG isn't available). Returns (data, isJPEG).
    public static func preview(_ img: ComfyImage, maxSide: Int = 512) -> (Data, Bool) {
        let small = downscale(img, maxSide: maxSide)
        #if canImport(ImageIO)
        if let cg = cgImage(small) {
            let d = NSMutableData()
            if let dest = CGImageDestinationCreateWithData(d, UTType.jpeg.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
                if CGImageDestinationFinalize(dest) { return (d as Data, true) }
            }
        }
        #endif
        return (png(small), false)
    }

    /// Decodes a picture file: RGB and, when it has transparency, a mask (1 - alpha, as ComfyUI).
    /// `longest`: made smaller while it's read when a side is longer than this.
    public static func decode(_ data: Data, longest: Int? = nil) throws -> (ComfyImage, ComfyMask?) {
        #if canImport(ImageIO)
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { throw NodeError("Couldn't read that picture.") }
        let info = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let big = max((info?[kCGImagePropertyPixelWidth] as? Int) ?? 0, (info?[kCGImagePropertyPixelHeight] as? Int) ?? 0)
        let small = longest.map { big > $0 } == true
        guard let cg = small
                ? CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                               kCGImageSourceThumbnailMaxPixelSize: longest ?? big] as CFDictionary)
                : CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { throw NodeError("Couldn't read that picture.") }
        // apply EXIF orientation the way ComfyUI's ImageOps.exif_transpose does
        var image = cg
        if !small, let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
           let o = props[kCGImagePropertyOrientation] as? UInt32, o != 1, let r = oriented(cg, o) { image = r }
        let w = image.width, h = image.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let hasAlpha: Bool = {
            switch image.alphaInfo { case .none, .noneSkipFirst, .noneSkipLast: return false; default: return true }
        }()
        let space = CGColorSpaceCreateDeviceRGB()
        let ok: Bool = rgba.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { throw NodeError("Couldn't read that picture.") }
        var px = [Float](repeating: 0, count: w * h * 3)
        var mask = [Float](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            let a = Float(rgba[i * 4 + 3]) / 255
            // un-premultiply
            let inv: Float = a > 0 ? 1 / a : 0
            px[i * 3] = min(1, Float(rgba[i * 4]) / 255 * (hasAlpha ? inv : 1))
            px[i * 3 + 1] = min(1, Float(rgba[i * 4 + 1]) / 255 * (hasAlpha ? inv : 1))
            px[i * 3 + 2] = min(1, Float(rgba[i * 4 + 2]) / 255 * (hasAlpha ? inv : 1))
            mask[i] = 1 - a
        }
        return (ComfyImage(width: w, height: h, pixels: px), hasAlpha ? ComfyMask(width: w, height: h, values: mask) : nil)
        #else
        throw NodeError("Reading pictures needs ImageIO (Apple platforms).")
        #endif
    }

    /// Reads ComfyUI's text chunks (prompt, workflow) from a PNG.
    public static func pngText(_ data: Data) -> [String: String] {
        var out: [String: String] = [:]
        let b = [UInt8](data)
        guard b.count > 8 else { return out }
        var i = 8
        while i + 8 <= b.count {
            let len = Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
            let type = String(bytes: b[(i + 4)..<(i + 8)], encoding: .ascii) ?? ""
            let start = i + 8, end = start + len
            guard end <= b.count else { break }
            if type == "tEXt", let z = b[start..<end].firstIndex(of: 0) {
                let k = String(bytes: b[start..<z], encoding: .isoLatin1) ?? ""
                let v = String(bytes: b[(z + 1)..<end], encoding: .utf8) ?? ""
                out[k] = v
            }
            if type == "IEND" { break }
            i = end + 4
        }
        return out
    }

    public static func downscale(_ img: ComfyImage, maxSide: Int) -> ComfyImage {
        let side = max(img.width, img.height)
        guard side > maxSide else { return img }
        let s = Double(maxSide) / Double(side)
        let w = max(1, Int(Double(img.width) * s)), h = max(1, Int(Double(img.height) * s))
        var px = [Float](repeating: 0, count: w * h * 3)
        for y in 0..<h {
            let sy = min(img.height - 1, Int(Double(y) / s))
            for x in 0..<w {
                let sx = min(img.width - 1, Int(Double(x) / s))
                for c in 0..<3 { px[(y * w + x) * 3 + c] = img.pixels[(sy * img.width + sx) * 3 + c] }
            }
        }
        return ComfyImage(width: w, height: h, pixels: px)
    }

    #if canImport(ImageIO)
    public static func cgImage(_ img: ComfyImage) -> CGImage? {
        let rgb = img.rgb8()
        var rgba = [UInt8](repeating: 255, count: img.width * img.height * 4)
        for i in 0..<(img.width * img.height) {
            rgba[i * 4] = rgb[i * 3]; rgba[i * 4 + 1] = rgb[i * 3 + 1]; rgba[i * 4 + 2] = rgb[i * 3 + 2]
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(width: img.width, height: img.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: img.width * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private static func oriented(_ cg: CGImage, _ o: UInt32) -> CGImage? {
        let w = cg.width, h = cg.height
        let swap = o >= 5
        let ow = swap ? h : w, oh = swap ? w : h
        guard let ctx = CGContext(data: nil, width: ow, height: oh, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var t = CGAffineTransform.identity
        let W = CGFloat(ow), H = CGFloat(oh)
        switch o {
        case 2: t = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: W, ty: 0)
        case 3: t = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: W, ty: H)
        case 4: t = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: H)
        case 5: t = CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: W, ty: H)
        case 6: t = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: H)
        case 7: t = CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case 8: t = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: W, ty: 0)
        default: break
        }
        ctx.concatenate(t)
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
    #endif

    // MARK: - PNG internals

    private static func be32(_ v: UInt32) -> Data {
        Data([UInt8(v >> 24), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)])
    }

    private static func chunk(_ out: inout Data, _ type: String, _ data: Data) {
        out.append(be32(UInt32(data.count)))
        var td = Data(type.utf8); td.append(data)
        out.append(td)
        out.append(be32(crc32(td)))
    }

    private static let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in d { c = crcTable[Int((c ^ UInt32(b)) & 0xff)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }

    private static func adler32(_ d: [UInt8]) -> UInt32 {
        var a: UInt32 = 1, b: UInt32 = 0
        var i = 0
        while i < d.count {
            let n = min(5552, d.count - i)
            for j in i..<(i + n) { a += UInt32(d[j]); b += a }
            a %= 65521; b %= 65521
            i += n
        }
        return b << 16 | a
    }

    /// zlib stream: compressed with Apple's zlib where available, else stored blocks.
    static func zlib(_ raw: [UInt8]) -> Data {
        var out = Data([0x78, 0x01])
        #if canImport(Compression)
        let cap = raw.count + raw.count / 10 + 1024
        var dst = [UInt8](repeating: 0, count: cap)
        let n = raw.withUnsafeBufferPointer { src in
            compression_encode_buffer(&dst, cap, src.baseAddress!, raw.count, nil, COMPRESSION_ZLIB)
        }
        if n > 0 {
            out = Data([0x78, 0x5E])
            out.append(contentsOf: dst[0..<n])
            out.append(be32(adler32(raw)))
            return out
        }
        #endif
        var i = 0
        repeat {
            let n = min(65535, raw.count - i)
            let last: UInt8 = i + n >= raw.count ? 1 : 0
            out.append(last)
            out.append(UInt8(n & 0xff)); out.append(UInt8(n >> 8))
            out.append(UInt8(~n & 0xff)); out.append(UInt8((~n >> 8) & 0xff))
            out.append(contentsOf: raw[i..<(i + n)])
            i += n
        } while i < raw.count
        out.append(be32(adler32(raw)))
        return out
    }
}
