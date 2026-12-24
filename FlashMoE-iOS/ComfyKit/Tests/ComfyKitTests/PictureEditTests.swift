import XCTest
@testable import ComfyKit

final class PictureEditTests: XCTestCase {
    private func picture(_ w: Int, _ h: Int) -> ComfyImage {
        var p = [Float]()
        for y in 0..<h { for x in 0..<w { p += [Float(x) / Float(w), Float(y) / Float(h), Float((x / 8 + y / 8) % 2) * 0.5] } }
        return ComfyImage(width: w, height: h, pixels: p)
    }
    private func paint(_ w: Int, _ h: Int, _ a: PictureArea) -> ComfyMask {
        var v = [Float](repeating: 0, count: w * h)
        for y in a.y..<(a.y + a.height) { for x in a.x..<(a.x + a.width) { v[y * w + x] = 1 } }
        return ComfyMask(width: w, height: h, values: v)
    }

    func testWhatIsOutsideStays() throws {
        let p = picture(640, 480), spot = PictureArea(x: 400, y: 200, width: 60, height: 40)
        let job = try XCTUnwrap(PictureRedraw(p, painted: paint(640, 480, spot), side: 256))
        XCTAssertTrue(job.area.x <= 400 - 24 && job.area.x + job.area.width >= 460 + 24 && job.area.y <= 200 - 24)
        XCTAssertLessThanOrEqual(job.area.x + job.area.width, 640)
        XCTAssertEqual([job.width % 32, job.height % 32], [0, 0])
        XCTAssertEqual([job.start.width, job.mask.width, job.hidden.width], [job.width, job.width, job.width])
        let r = job.result(ComfyImage(width: job.width, height: job.height, pixels: [Float](repeating: 0.5, count: job.width * job.height * 3)))
        for y in 0..<480 {
            for x in 0..<640 {
                let i = (y * 640 + x) * 3, away = max(400 - x, x - 459, 200 - y, y - 239)
                if away > 25 { XCTAssertEqual(r.pixels[i], p.pixels[i]); XCTAssertEqual(r.pixels[i + 2], p.pixels[i + 2]) }
            }
        }
        XCTAssertNil(PictureRedraw(p, painted: ComfyMask(width: 640, height: 480, values: [Float](repeating: 0, count: 640 * 480))))
        XCTAssertNil(PictureRedraw(p, painted: ComfyMask(width: 64, height: 48, values: [Float](repeating: 1, count: 64 * 48))))
    }

    /// A model that gives everything back a shade darker leaves no trace.
    func testAShadeIsTakenBack() throws {
        let flat = ComfyImage(width: 320, height: 320, pixels: [Float](repeating: 0.6, count: 320 * 320 * 3))
        let job = try XCTUnwrap(PictureRedraw(flat, painted: paint(320, 320, PictureArea(x: 120, y: 120, width: 80, height: 80)), side: 320))
        let r = job.result(ComfyImage(width: job.width, height: job.height, pixels: [Float](repeating: 0.55, count: job.width * job.height * 3)))
        XCTAssertLessThan(r.pixels.map { abs($0 - 0.6) }.max()!, 0.005)
    }

    func testMasksGrowAndSoften() {
        let m = paint(40, 30, PictureArea(x: 15, y: 10, width: 5, height: 5))
        XCTAssertEqual(PictureEdit.painted(PictureEdit.grow(m, by: 3)), PictureArea(x: 12, y: 7, width: 11, height: 11))
        XCTAssertEqual(PictureEdit.painted(PictureEdit.grow(m, by: 100)), PictureArea(x: 0, y: 0, width: 40, height: 30))
        let s = PictureEdit.soften(PictureEdit.grow(m, by: 6), by: 6)
        XCTAssertEqual(s.values[12 * 40 + 17], 1, accuracy: 0.01)
        XCTAssertEqual(s.values[12 * 40 + 35], 0)
        XCTAssertTrue((8..<16).allSatisfy { s.values[12 * 40 + $0] <= s.values[12 * 40 + $0 + 1] })
    }

    func testExtending() {
        let p = picture(96, 64)
        let (big, m) = PictureEdit.extend(p, left: 32, top: 0, right: 16, bottom: 10)
        XCTAssertEqual([big.width, big.height], [144, 74])
        XCTAssertEqual(PictureEdit.crop(big, PictureArea(x: 32, y: 0, width: 96, height: 64)).pixels, p.pixels)
        XCTAssertEqual(m.values.filter { $0 == 1 }.count, 144 * 74 - 96 * 64)
        XCTAssertTrue(big.pixels.allSatisfy { $0 >= 0 && $0 <= 1 })
    }

    func testReframing() throws {
        let p = picture(100, 80)
        let (cut, none) = try XCTUnwrap(PictureEdit.reframe(p, to: PictureArea(x: 10, y: 20, width: 50, height: 40)))
        XCTAssertNil(none)
        XCTAssertEqual(cut.pixels, PictureEdit.crop(p, PictureArea(x: 10, y: 20, width: 50, height: 40)).pixels)
        let (moved, new) = try XCTUnwrap(PictureEdit.reframe(p, to: PictureArea(x: -20, y: 10, width: 100, height: 100)))
        XCTAssertEqual([moved.width, moved.height], [100, 100])
        XCTAssertEqual(new?.values.filter { $0 == 0 }.count, 80 * 70)
        XCTAssertEqual(PictureEdit.crop(moved, PictureArea(x: 20, y: 0, width: 80, height: 70)).pixels, PictureEdit.crop(p, PictureArea(x: 0, y: 10, width: 80, height: 70)).pixels)
        XCTAssertNil(PictureEdit.reframe(p, to: PictureArea(x: 200, y: 0, width: 10, height: 10)))
    }

    func testWhatIsInFrontStays() throws {
        let p = picture(320, 320), front = paint(320, 320, PictureArea(x: 100, y: 60, width: 120, height: 260))
        let job = try XCTUnwrap(PictureRedraw(p, behind: front, side: 320))
        XCTAssertEqual(job.mask.values[(200 * 320 + 160)], 0)
        XCTAssertEqual(job.grey.pixels[0], 0.5)
        XCTAssertEqual(Array(job.green.pixels[0..<3]), [0, 1, 0])
        let r = job.result(ComfyImage(width: 320, height: 320, pixels: p.pixels.map { $0 * 0.5 }))
        XCTAssertEqual(PictureEdit.crop(r, PictureArea(x: 100, y: 60, width: 120, height: 260)).pixels, PictureEdit.crop(p, PictureArea(x: 100, y: 60, width: 120, height: 260)).pixels)
        XCTAssertNotEqual(r.pixels[320 * 3 * 10 + 30], p.pixels[320 * 3 * 10 + 30])
    }

    func testSizes() {
        XCTAssertTrue(PictureEdit.modelSize(1024, 1024, side: 768) == (768, 768))
        XCTAssertTrue(PictureEdit.modelSize(1344, 768, side: 768) == (1024, 576))
        let a = PictureEdit.scale(picture(64, 48), 128, 96), b = PictureEdit.scale(a, 64, 48)
        XCTAssertLessThan(zip(b.pixels, picture(64, 48).pixels).reduce(Float(0)) { $0 + abs($1.0 - $1.1) } / Float(b.pixels.count), 0.03)
        XCTAssertEqual(PictureEdit.scale(ComfyImage(width: 7, height: 5, pixels: [Float](repeating: 0.3, count: 105)), 20, 3).pixels.max()!, 0.3, accuracy: 0.0001)
    }

    func testTheRedrawingWorkflow() {
        let f = KleinFlow.prompt("x", unet: "u", width: 512, height: 512, seed: 1, reference: "a.png", start: "b.png", mask: "m.png")
        func inputs(_ n: String) -> [String: Any]? { (f[n] as? [String: Any])?["inputs"] as? [String: Any] }
        XCTAssertEqual((inputs("7")?["latent_image"] as? [Any])?.first as? String, "21")
        XCTAssertEqual((inputs("21")?["samples"] as? [Any])?.first as? String, "19")
        XCTAssertNil(f["6"])
        XCTAssertNil(KleinFlow.prompt("x", unet: "u", width: 512, height: 512, seed: 1, reference: "a.png", start: "a.png", mask: "m.png")["19"])
        XCTAssertNil(KleinFlow.prompt("x", unet: "u", width: 512, height: 512, seed: 1)["17"])
        XCTAssertTrue(PictureEdit.maskFile(ComfyMask(width: 2, height: 2, values: [0, 1, 0.5, 1])).starts(with: [0x89, 0x50]))
    }
}
