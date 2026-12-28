/*
 * SongSound.swift — a song while it's made and while it's looked at: its sound as far as it has
 * come (SongPCM, for playing a song before it's done), and its wave, however many bars there's
 * room for (SongWave).
 */

import Foundation

/// A song's sound while it's being made: 16 bits a sample, left and right in turn, in a file that
/// has no name any more. So ten minutes don't sit in memory, and nothing is left behind when it's
/// let go of. The maker adds to it from one thread while the player reads from another; who still
/// plays it when the song is done can go on.
public final class SongPCM: @unchecked Sendable {
    public let rate: Int
    private let file: FileHandle
    private let lock = NSLock()
    private var written = 0
    private var over = false

    public init(rate: Int, in folder: URL = FileManager.default.temporaryDirectory) throws {
        self.rate = max(1, rate)
        let url = folder.appendingPathComponent("sound-\(UUID().uuidString).pcm")
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        defer { try? FileManager.default.removeItem(at: url) }
        file = try FileHandle(forUpdating: url)
    }

    /// What there is so far; one frame is a left and a right.
    public var frames: Int { lock.withLock { written } }
    public var seconds: Double { Double(frames) / Double(rate) }
    /// No more comes.
    public var isDone: Bool { lock.withLock { over } }
    public func finish() { lock.withLock { over = true } }

    /// left, right, left, …
    public func add(_ sound: [Float]) throws {
        let n = sound.count / 2
        guard n > 0, !isDone else { return }
        let small = (0..<n * 2).map { i -> Int16 in let v = sound[i]; return v.isFinite ? Int16((min(1, max(-1, v)) * 32_767).rounded()) : 0 }
        let start = frames * 4
        try small.withUnsafeBytes { all in
            var done = 0
            while done < all.count {
                let k = pwrite(file.fileDescriptor, all.baseAddress! + done, all.count - done, off_t(start + done))
                if k < 0, errno == EINTR { continue }
                guard k > 0 else { throw CocoaError(errno == ENOSPC ? .fileWriteOutOfSpace : .fileWriteUnknown) }
                done += k
            }
        }
        lock.withLock { written += n }
    }

    /// From `frame` on, `count` of them or as many as there are.
    public func read(from frame: Int, count: Int) -> (left: [Float], right: [Float]) {
        let n = min(count, frames - frame)
        guard frame >= 0, n > 0 else { return ([], []) }
        var small = [Int16](repeating: 0, count: n * 2)
        let got = small.withUnsafeMutableBytes { to in
            var done = 0
            while done < to.count {
                let k = pread(file.fileDescriptor, to.baseAddress! + done, to.count - done, off_t(frame * 4 + done))
                if k < 0, errno == EINTR { continue }
                guard k > 0 else { break }
                done += k
            }
            return done / 4
        }
        var left = [Float](repeating: 0, count: got), right = left
        for i in 0..<got { left[i] = Float(small[2 * i]) / 32_767; right[i] = Float(small[2 * i + 1]) / 32_767 }
        return (left, right)
    }
}

/// A song drawn as bars, played ones first.
public enum SongWave {
    /// How many bars there's room for, never more than are measured.
    public static func fits(_ width: Double, bar: Double = 2.4, gap: Double = 3) -> Int {
        guard width.isFinite, width > 0 else { return 0 }
        return min(SongBars.count, max(1, Int((width + gap) / (bar + gap))))
    }

    /// The bars, made into `n`. `whole`: how many there are once the song is done; what isn't there yet is nil.
    public static func spread(_ bars: [Float], of whole: Int, to n: Int) -> [Float?] {
        guard n > 0 else { return [] }
        let whole = max(whole, bars.count, 1)
        return (0..<n).map { k in
            let from = k * whole / n, to = max(from + 1, (k + 1) * whole / n)
            return to <= bars.count ? bars[from..<to].max() : nil
        }
    }

    /// How many of `n` bars have been played.
    public static func lit(_ at: Double, of long: Double, _ n: Int) -> Int {
        guard long > 0, at.isFinite else { return 0 }
        return min(n, max(0, Int(at / long * Double(n) + 0.5)))
    }

    /// Where in the song a finger is, as far as there is any of it.
    public static func time(at x: Double, of width: Double, long: Double, made: Double) -> Double {
        guard width > 0, x.isFinite else { return 0 }
        return max(0, min(made, min(1, max(0, x / width)) * long))
    }
}
