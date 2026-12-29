// measure.swift: every stroke of every character in the file, drawn as it should be and in many wrong ways, through the
// app's own check (HubKit/Stroke*.swift). check.sh builds it.  measure FILE
import Foundation

var dice: UInt64 = 88172645463325252
func random() -> Double { dice ^= dice << 13; dice ^= dice >> 7; dice ^= dice << 17; return Double(dice >> 11) / Double(1 << 53) * 2 - 1 }
/// A finger: a little beside it all along, softly, and a little off as a whole.
func shaken(_ p: [StrokePoint], by k: Double, scale: Double = 1, move: StrokePoint = .init(0, 0)) -> [StrokePoint] {
    let l = Stroke.along(p, 30), a = (random() * k, random() * k), b = (random() * .pi, random() * .pi), w = (random() * k, random() * k)
    return l.enumerated().map { i, q in
        let u = Double(i) / 29 * 2 * .pi
        let dx: Double = a.0 + w.0 * sin(u + b.0) + random() * k * 0.25, dy: Double = a.1 + w.1 * sin(u + b.1) + random() * k * 0.25
        let x: Double = (q.x - 0.5) * scale + 0.5 + move.x, y: Double = (q.y - 0.5) * scale + 0.5 + move.y
        return StrokePoint(x + dx, y + dy)
    }
}
struct Count { var good = 0, all = 0, wrong: [String: Int] = [:]
    mutating func add(_ ok: Bool, _ what: @autoclosure () -> String) { all += 1; if ok { good += 1 } else { wrong[what(), default: 0] += 1 } }
    var line: String { String(format: "%.2f%% of %d", 100 * Double(good) / Double(max(1, all)), all) + (wrong.isEmpty ? "" : "   else " + wrong.sorted { $0.value > $1.value }.prefix(6).map { "\($0.key) \($0.value)" }.joined(separator: ", ")) }
}
func name(_ f: StrokeFound) -> String { switch f { case .early: "early"; case .again: "again"; default: "\(f)" } }

let book = try StrokeBook(Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]), options: .mappedIfSafe))
let all = book.all.compactMap { book[$0] }
print(book.count, "characters,", all.count, "read,", all.reduce(0) { $0 + $1.strokes.count }, "strokes,", all.reduce(0) { $0 + $1.dots.count }, "dots")
var uncovered = 0
for c in all { for s in c.strokes where s.width > 0.35 { uncovered += 1 } }
print("strokes wider than a third of the square along their middle line:", uncovered)

for strict in [0.0, 0.3, 1.0] {
    var exact = Count(), shaky = Count(), moved = Count(), back = Count(), next = Count(), nextNear = Count(), again = Count(), wholeRight = Count(), wholeMissing = Count(), wholeOrder = Count()
    for c in all {
        /// As it should be, so that the one after it is asked for.
        func pen(_ to: Int) -> StrokeWriting { var p = StrokeWriting(c, strict: strict); for s in c.strokes.prefix(to) { p.draw(s.middle) }; return p }
        var a = StrokeWriting(c, strict: strict), b = a, m = a
        let scale = 1 + random() * 0.12, move = StrokePoint(random() * 0.05, random() * 0.05)
        for (i, s) in c.strokes.enumerated() {
            let f = a.draw(s.middle); exact.add(f == .right, name(f)); if f != .right { a.show() }
            let g = b.draw(shaken(s.middle, by: 0.025)); shaky.add(g == .right, name(g)); if g != .right { b.show() }
            let h = m.draw(shaken(s.middle, by: 0.012, scale: scale, move: move)); moved.add(h == .right, name(h)); if h != .right { m.show() }
            let p = pen(i)
            if !s.isDot, s.length > 0.12 { let r = p.judge(s.middle.reversed()); back.add(r == .backwards, name(r)) }
            if i + 1 < c.strokes.count {
                let r = p.judge(shaken(c.strokes[i + 1].middle, by: 0.01)); let isNear = StrokeMatch.fit(c.strokes[i + 1].middle, s.middle).apart < 0.08
                if case .early = r { isNear ? nextNear.add(true, "") : next.add(true, "") } else { isNear ? nextNear.add(r != .right, name(r)) : next.add(r != .right, name(r)) }
            }
            if i > 0 { let r = p.judge(c.strokes[i - 1].middle); again.add(r != .right, name(r)) }
        }
        // all at once, small and in a corner
        func put(_ l: [Stroke]) -> [[StrokePoint]] { l.map { shaken($0.middle, by: 0.008).map { StrokePoint($0.x * 0.7 + 0.2, $0.y * 0.7 + 0.05) } } }
        let w = StrokeWriting.whole(put(c.strokes), of: c, strict: strict)
        wholeRight.add(w.isRight, w.missing.isEmpty ? w.early.isEmpty ? "backwards" : "order" : "missing")
        if c.strokes.count > 2 {
            let k = Int(abs(random()) * Double(c.strokes.count)) % c.strokes.count
            var less = c.strokes; less.remove(at: k)
            let v = StrokeWriting.whole(put(less), of: c, strict: strict); wholeMissing.add(v.missing == [k], "missing \(v.missing.count)")
            var other = c.strokes; other.swapAt(k, k + 1 < other.count ? k + 1 : k - 1)
            let o = StrokeWriting.whole(put(other), of: c, strict: strict); wholeOrder.add(!o.early.isEmpty && o.missing.isEmpty, o.early.isEmpty ? "not noticed" : "missing")
        }
    }
    print("\nSTRICT \(strict)")
    print("  as it should be: right", exact.line); print("  shaken: right", shaky.line); print("  whole character moved, larger or smaller: right", moved.line)
    print("  drawn from its end (no dots): backwards", back.line)
    print("  the next stroke instead: not taken", next.line); print("  the same, where the two nearly lie on each other:", nextNear.line); print("  the last one again: not taken", again.line)
    print("  all at once: right", wholeRight.line); print("  one left out: found which", wholeMissing.line); print("  two swapped: noticed", wholeOrder.line)
}
