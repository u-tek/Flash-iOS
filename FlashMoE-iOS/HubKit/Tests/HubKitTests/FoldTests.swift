import XCTest
@testable import HubKit

/// With the numbers of the iPhone Duo, open: 951 x 669 on its side, the strip 455.5...495.5.
final class FoldTests: XCTestCase {
    private let book = Fold(CGRect(x: 455.5, y: 0, width: 40, height: 669), isActive: true)
    private let laptop = Fold(CGRect(x: 0, y: 455.5, width: 669, height: 40), isActive: true)
    /// a page without the clock's column and the foot
    private let page = CGRect(x: 0, y: 0, width: 863, height: 635)
    private let tall = CGRect(x: 0, y: 0, width: 669, height: 835)

    func testWhatThePhoneSays() {
        XCTAssertEqual(book.way, .book)
        XCTAssertEqual(laptop.way, .laptop)
        XCTAssertFalse(Fold(CGRect(x: 455.5, y: 0, width: 40, height: 669), isActive: false).isOn)   // flat, the strip is there all the same
        XCTAssertEqual(Fold(nil, isActive: true), .none)
        XCTAssertEqual(Fold(.zero, isActive: true), .none)
        XCTAssertTrue(Fold(CGRect(x: 475.5, y: 0, width: 0, height: 669), isActive: true).isOn)      // no width, still a fold
    }

    func testAViewSeesItInItsOwnCoordinates() {
        XCTAssertEqual(book.seen(from: page).frame, CGRect(x: 455.5, y: 0, width: 40, height: 669))
        // the page beside a list of 340
        let beside = book.seen(from: CGRect(x: 340, y: 100, width: 523, height: 500))
        XCTAssertEqual(beside.frame, CGRect(x: 115.5, y: 0, width: 40, height: 669))
        // one that ends before it, or begins after it
        XCTAssertEqual(book.seen(from: CGRect(x: 0, y: 0, width: 455.5, height: 635)), .none)
        XCTAssertEqual(book.seen(from: CGRect(x: 495.5, y: 0, width: 367.5, height: 635)), .none)
        // scrolled down the page, or with the keyboard up, nothing changes
        XCTAssertEqual(book.seen(from: page), book.seen(from: CGRect(x: 0, y: 0, width: 863, height: 300)))
        XCTAssertEqual(laptop.seen(from: tall), laptop.seen(from: CGRect(x: 0, y: 0, width: 669, height: 520)))
        XCTAssertEqual(book.seen(from: CGRect(x: 24, y: -900, width: 815, height: 300)), book.seen(from: CGRect(x: 24, y: 40, width: 815, height: 300)))
        XCTAssertEqual(laptop.seen(from: CGRect(x: 0, y: 82, width: 669, height: 835)).frame, CGRect(x: 0, y: 373.5, width: 669, height: 40))
        XCTAssertEqual(laptop.seen(from: CGRect(x: 0, y: 600, width: 669, height: 200)), .none)
        XCTAssertEqual(Fold.none.seen(from: page), .none)
        XCTAssertEqual(book.seen(from: .zero), .none)   // not laid out yet
    }

    func testFromRightToLeft() {
        // the clock's column stays on the right, and the page begins there: 863 wide, 455.5 from the left is 367.5 from its right
        let arabic = Fold(CGRect(x: 455.5, y: 0, width: 40, height: 669), isActive: true, isMirrored: true)
        XCTAssertEqual(arabic.seen(from: page).frame, CGRect(x: 367.5, y: 0, width: 40, height: 669))
        XCTAssertFalse(arabic.seen(from: page).isMirrored)
        // the list is at the right then, and ends on the fold
        XCTAssertEqual(arabic.seen(from: page).half(.first, of: page), 387.5)
        // the page beside it stands at the left
        XCTAssertEqual(arabic.seen(from: CGRect(x: 0, y: 0, width: 475.5, height: 635)).frame.minX, -20)
        // sliding in from the left
        XCTAssertEqual(arabic.seen(from: page.offsetBy(dx: -863, dy: 0), on: page), arabic.seen(from: page))
        // lying, it's the same either way
        let lying = Fold(CGRect(x: 0, y: 455.5, width: 669, height: 40), isActive: true, isMirrored: true)
        XCTAssertEqual(lying.seen(from: tall), laptop.seen(from: tall))
        XCTAssertFalse(Fold(nil, isActive: true, isMirrored: true).isMirrored)
    }

    func testAPageOnItsWay() {
        // coming in from the right, and leaving a little to the left: as if it stood there already
        XCTAssertEqual(book.seen(from: page.offsetBy(dx: 863, dy: 0), on: page), book.seen(from: page))
        XCTAssertEqual(book.seen(from: page.offsetBy(dx: -259, dy: 0), on: page), book.seen(from: page))
        // beside a list that ends on the fold it only has half the strip
        let half = CGRect(x: 475.5, y: 0, width: 387.5, height: 635)
        XCTAssertEqual(book.seen(from: half.offsetBy(dx: 200, dy: 0), on: half), book.seen(from: half))
        XCTAssertEqual(book.seen(from: half.offsetBy(dx: -116, dy: 0), on: half).frame.minX, -20)
        // a grid with a margin settles at the edge it came over, close enough to have both halves
        XCTAssertNotNil(book.seen(from: CGRect(x: 500, y: 0, width: 815, height: 300), on: page).sides(of: CGRect(x: 0, y: 0, width: 815, height: 300)))
        // a sheet under the clock's column isn't a page
        XCTAssertEqual(book.seen(from: CGRect(x: 495.5, y: 0, width: 455.5, height: 669), on: page), .none)
        // and neither is a cover over everything
        let whole = CGRect(x: 0, y: 0, width: 951, height: 669)
        XCTAssertEqual(book.seen(from: whole, on: page), book.seen(from: whole))
    }

    func testAMarginMayLieOnTheStrip() {
        let own = book.thinner(by: 12)
        XCTAssertEqual(own.frame, CGRect(x: 467.5, y: 0, width: 16, height: 669))
        // a box with 12 round it: what's in it begins where the strip ends
        XCTAssertEqual(own.room(for: CGRect(x: 0, y: 500, width: 863, height: 80), in: page).minX, 483.5)
        // more margin than strip: only the crease itself is left
        XCTAssertEqual(book.thinner(by: 30).frame.width, 0)
        XCTAssertTrue(book.thinner(by: 30).isOn)
        XCTAssertTrue(book.thinner(by: 30).touches(page))
        XCTAssertEqual(laptop.thinner(by: 5).frame, CGRect(x: 0, y: 460.5, width: 669, height: 30))
        XCTAssertEqual(book.thinner(by: 0), book)
        XCTAssertEqual(Fold.none.thinner(by: 12), .none)
    }

    func testTheTwoHalves() throws {
        let b = try XCTUnwrap(book.sides(of: page))
        XCTAssertEqual(b.first, CGRect(x: 0, y: 0, width: 455.5, height: 635))
        XCTAssertEqual(b.second, CGRect(x: 495.5, y: 0, width: 367.5, height: 635))
        XCTAssertEqual(b.side(for: .controls), b.second)
        XCTAssertEqual(b.side(for: .looks), b.second)
        let l = try XCTUnwrap(laptop.sides(of: tall))
        XCTAssertEqual(l.first, CGRect(x: 0, y: 0, width: 669, height: 455.5))
        XCTAssertEqual(l.second, CGRect(x: 0, y: 495.5, width: 669, height: 339.5))
        XCTAssertEqual(l.side(for: .controls), l.second)
        XCTAssertEqual(l.side(for: .looks), l.first)
    }

    func testTooSmallToSplit() {
        XCTAssertNil(Fold.none.sides(of: page))
        XCTAssertNil(book.sides(of: CGRect(x: 0, y: 0, width: 440, height: 635)))     // it isn't on the fold
        XCTAssertNil(book.sides(of: CGRect(x: 0, y: 0, width: 600, height: 635)))     // 104 on the right
        XCTAssertNil(book.sides(of: CGRect(x: 340, y: 0, width: 523, height: 635)))   // 115 on the left
        XCTAssertNil(laptop.sides(of: CGRect(x: 0, y: 0, width: 669, height: 590)))   // the keyboard is up
        XCTAssertNil(book.sides(of: .zero))
        XCTAssertNotNil(book.sides(of: CGRect(x: 340, y: 0, width: 523, height: 635), least: CGSize(width: 100, height: 100)))
    }

    func testTheBorderBetweenTwoThings() {
        // a list at the left and the page beside it: the border is on the fold itself, not on the edge of the strip
        XCTAssertEqual(book.half(.first, of: page), 475.5)
        XCTAssertEqual(book.half(.second, of: page), 387.5)
        XCTAssertEqual(laptop.half(.first, of: tall), 475.5)
        XCTAssertEqual(laptop.half(.second, of: tall), 359.5)
        XCTAssertNil(Fold.none.half(.first, of: page))
        XCTAssertNil(book.half(.second, of: CGRect(x: 0, y: 0, width: 600, height: 635)))
        // a row that doesn't begin at the screen's edge
        XCTAssertEqual(book.half(.first, of: CGRect(x: 20, y: 0, width: 843, height: 635)), 455.5)
    }

    func testAnAskBoxInTheBook() {
        // as wide as it gets, in the middle: the right half, narrower
        let box = CGRect(x: 79.5, y: 560, width: 704, height: 75)
        XCTAssertEqual(book.room(for: box, in: page), CGRect(x: 495.5, y: 0, width: 367.5, height: 635))
        // with the list beside it, it's right of the fold already but for its margin
        let own = book.seen(from: CGRect(x: 475.5, y: 0, width: 387.5, height: 635))
        XCTAssertEqual(own.frame.minX, -20)
        let r = own.room(for: CGRect(x: 0, y: 560, width: 387.5, height: 75), in: CGRect(x: 0, y: 0, width: 387.5, height: 635))
        XCTAssertEqual(r, CGRect(x: 20, y: 0, width: 367.5, height: 635))
        // beside a site it stays with its chat on the left
        let chat = CGRect(x: 0, y: 0, width: 475.5, height: 635)
        XCTAssertEqual(book.room(for: CGRect(x: 0, y: 560, width: 475.5, height: 75), in: chat), CGRect(x: 0, y: 0, width: 455.5, height: 635))
    }

    func testWhatDoesNotTouchStays() {
        XCTAssertEqual(book.room(for: CGRect(x: 520, y: 0, width: 200, height: 40), in: page), page)
        XCTAssertEqual(book.room(for: CGRect(x: 255.5, y: 0, width: 200, height: 40), in: page), page)   // up to the strip
        XCTAssertEqual(laptop.room(for: CGRect(x: 0, y: 760, width: 669, height: 75), in: tall), tall)   // the ask box at the foot
        XCTAssertEqual(Fold.none.room(for: page, in: page), page)
    }

    func testWhatItBelongsTo() {
        let toast = CGRect(x: 371.5, y: 500, width: 120, height: 40)
        XCTAssertEqual(book.room(for: toast, in: page).minX, 495.5)
        XCTAssertEqual(book.room(for: toast, in: page, near: CGPoint(x: 200, y: 600)), CGRect(x: 0, y: 0, width: 455.5, height: 635))
        XCTAssertEqual(book.room(for: toast, in: page, near: CGPoint(x: 700, y: 600)).minX, 495.5)
    }

    func testTheLaptop() {
        let menu = CGRect(x: 100, y: 400, width: 400, height: 300)
        XCTAssertEqual(laptop.room(for: menu, in: tall).minY, 495.5)
        XCTAssertEqual(laptop.room(for: menu, in: tall, use: .looks), CGRect(x: 0, y: 0, width: 669, height: 455.5))
        // the keyboard is up: under the fold there isn't room for the box any more, so it goes above
        let short = CGRect(x: 0, y: 0, width: 669, height: 540)
        XCTAssertEqual(laptop.room(for: CGRect(x: 0, y: 460, width: 669, height: 80), in: short), CGRect(x: 0, y: 0, width: 669, height: 455.5))
        XCTAssertEqual(laptop.room(for: CGRect(x: 0, y: 497, width: 669, height: 43), in: short), short)
        // taller than either half: it stays, unless it can be made lower
        let long = CGRect(x: 0, y: 235, width: 669, height: 600)
        XCTAssertEqual(laptop.room(for: long, in: tall), tall)
        XCTAssertEqual(laptop.room(for: long, in: tall, least: CGSize(width: 300, height: 300)).minY, 495.5)
    }

    func testNoRoomOnTheSideItWants() {
        let narrow = CGRect(x: 0, y: 0, width: 600, height: 635)   // 104 right of the fold
        XCTAssertEqual(book.room(for: CGRect(x: 60, y: 0, width: 480, height: 80), in: narrow), CGRect(x: 0, y: 0, width: 455.5, height: 635))
        XCTAssertEqual(book.room(for: CGRect(x: 420, y: 0, width: 90, height: 80), in: narrow).minX, 495.5)   // a small thing fits
        let slit = CGRect(x: 440, y: 0, width: 80, height: 635)
        XCTAssertEqual(book.room(for: slit, in: slit), slit)
    }

    func testAsManyColumnsOnEitherSide() throws {
        let grid = CGRect(x: 24, y: 0, width: 815, height: 500)
        let own = book.seen(from: grid), at = CGRect(x: 0, y: 0, width: grid.width, height: grid.height)
        let c = try XCTUnwrap(own.columns(across: at, least: 108, gap: 10))
        XCTAssertEqual(c.each, 2)
        XCTAssertEqual(c.leading, 88)      // the clock's column, on the other side
        XCTAssertEqual(c.trailing, 0)
        XCTAssertEqual(c.middle, 40)
        // it adds up to the grid's width
        XCTAssertEqual(c.leading + c.trailing + c.middle + (c.width * 2 + 10) * 2, grid.width, accuracy: 0.001)
        // nothing on the strip
        XCTAssertEqual(c.leading + c.width * 2 + 10, own.frame.minX, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(own.columns(across: at, count: 3, gap: 3)).each, 2)
        XCTAssertEqual(try XCTUnwrap(own.columns(across: at, count: 6, gap: 3)).each, 3)
        XCTAssertEqual(try XCTUnwrap(own.columns(across: at, count: 4, gap: 14)).each, 2)
        XCTAssertNil(Fold.none.columns(across: at, least: 108, gap: 10))
        XCTAssertNil(laptop.seen(from: grid).columns(across: at, least: 108, gap: 10))
        // beside a list it's on one side already
        let beside = CGRect(x: 499.5, y: 0, width: 339.5, height: 500)
        XCTAssertNil(book.seen(from: beside).columns(across: CGRect(x: 0, y: 0, width: 339.5, height: 500), least: 108, gap: 10))
    }

    func testWhichOneIsUnderTheFinger() {
        // 2 and 2 of 100, 10 apart, 20 free at the left and 40 in the middle: 20, 130 | 270, 380
        let c = Fold.Columns(each: 2, width: 100, leading: 20, trailing: 0, middle: 40)
        func at(_ x: CGFloat, _ y: CGFloat, of n: Int = 12) -> Int? { c.index(x: x, y: y, count: n, gap: 10) }
        XCTAssertEqual([0, 25, 125, 140, 229].map { at($0, 5) }, [0, 0, 0, 1, 1])
        XCTAssertEqual([245, 255, 300, 379, 390, 900].map { at($0, 5) }, [1, 2, 2, 2, 3, 3])
        XCTAssertEqual(at(25, 112), 4)
        XCTAssertEqual(at(390, 230), 11)
        XCTAssertEqual(at(390, 900), 11)   // past the end: the last one
        XCTAssertEqual(at(25, -40), 0)
        XCTAssertNil(at(25, 5, of: 0))
    }

    func testTheHinge() {
        XCTAssertEqual(Hinge.flat.bend, 0)
        XCTAssertEqual(Hinge(partly: 90).bend, 0.5)
        XCTAssertEqual(Hinge(partly: 127.31).degrees, 127.5)
        XCTAssertEqual(Hinge(partly: 127.31), Hinge(partly: 127.4))
        XCTAssertEqual(Hinge(partly: 200).bend, 0)
        XCTAssertEqual(Hinge(partly: -3).bend, 1)
        XCTAssertTrue(Hinge(partly: 180).isPartly)
    }
}
