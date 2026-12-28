/*
 * ScreenWatch.swift — while a model on the phone thinks or writes: whether the screen keeps
 * up, and if not, what held it. The app itself (the main thread was late), or the graphics
 * chip (a tiny piece of work had to wait its turn). One line in the log for each stretch.
 */

import UIKit
import Metal
import os

@MainActor
final class ScreenWatch: NSObject {
    static let shared = ScreenWatch()

    private struct Waits: Sendable { var count = 0, sum = 0.0, longest = 0.0 }
    private nonisolated static let graphics = OSAllocatedUnfairLock(initialState: Waits())

    private var link: CADisplayLink?
    private var doing = ""
    private var began = 0.0, last = 0.0, asked = 0.0
    private var late = 0, longest = 0.0
    private lazy var queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue()
    private lazy var scrap = queue?.device.makeBuffer(length: 256, options: .storageModePrivate)

    /// Nil: it's over.
    func look(at what: String?) {
        if link != nil { report() }
        link?.invalidate()
        link = nil
        guard let what else { return }
        doing = what
        began = CACurrentMediaTime()
        (last, asked, late, longest) = (0, 0, 0, 0)
        Self.graphics.withLock { $0 = Waits() }
        let l = CADisplayLink(target: self, selector: #selector(tick))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        defer { last = now }
        guard UIApplication.shared.applicationState == .active else { last = 0; return }
        if last > 0, now - last > 0.1, now - last < 5 { late += 1; longest = max(longest, now - last) }
        if now - asked > 0.5 { asked = now; probe() }
    }

    private func probe() {
        guard let scrap, let c = queue?.makeCommandBuffer(), let b = c.makeBlitCommandEncoder() else { return }
        b.fill(buffer: scrap, range: 0..<256, value: 0)
        b.endEncoding()
        let sent = CACurrentMediaTime()
        c.addCompletedHandler { done in
            guard done.status == .completed else { return }
            let waited = CACurrentMediaTime() - sent
            Self.graphics.withLock { $0.count += 1; $0.sum += waited; $0.longest = max($0.longest, waited) }
        }
        c.commit()
    }

    private func report() {
        let time = CACurrentMediaTime() - began
        guard time > 3 else { return }
        let g = Self.graphics.withLock { $0 }
        func ms(_ s: Double) -> String { "\(Int((s * 1000).rounded())) ms" }
        DiagnosticsCenter.shared.log("screen: \(doing) \(Int(time)) s, late \(late) times" + (late > 0 ? " (longest \(ms(longest)))" : "")
            + (g.count > 0 ? ", graphics chip answers in \(ms(g.sum / Double(g.count))), longest \(ms(g.longest))" : ""))
    }
}
