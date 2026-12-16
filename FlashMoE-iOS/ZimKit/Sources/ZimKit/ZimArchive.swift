/*
 * ZimArchive.swift — read .zim files (openZIM format, used by Kiwix for offline
 * Wikipedia, Stack Exchange, Gutenberg...) without libzim.
 *
 * Layout (all integers little-endian):
 *   header (80 bytes): magic 72173914, major/minor version, uuid, entry count, cluster
 *     count, path pointer list, title index, cluster pointer list, MIME list, main page,
 *     layout page, checksum position
 *   path pointer list: u64 offset of each directory entry, sorted by (namespace, path)
 *   directory entry: u16 mime (0xffff redirect), u8 extra length, char namespace, u32
 *     revision, then u32 redirect target or u32 cluster + u32 blob, path\0 title\0 extra
 *   title index: u32 entry indexes sorted by title. Newer files keep the "front articles"
 *     (real pages) in the item X/listing/titleOrdered/v1; the header points at v0 (all).
 *   cluster: one info byte (low 4 bits: 0/1 none, 4 xz, 5 zstd; 0x10: 64-bit offsets), then,
 *     possibly compressed, a table of blob offsets followed by the blobs.
 *
 * Files are read with pread, so a 100 GB Wikipedia never has to fit in memory. A few
 * decompressed clusters are cached.
 */

import Foundation
import libzstd
#if canImport(Compression)
import Compression
#endif
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public enum ZimError: Error, LocalizedError, Sendable {
    case cannotOpen(String), notZim, corrupt(String), unsupportedCompression(Int), decompression(String)
    public var errorDescription: String? {
        switch self {
        case .cannotOpen(let p): return "Can't open \(p)."
        case .notZim: return "Not a ZIM file."
        case .corrupt(let what): return "The ZIM file looks damaged (\(what))."
        case .unsupportedCompression(let c): return "This ZIM file uses an old compression (\(c)) the app can't read. Download a newer copy."
        case .decompression(let m): return "Couldn't decompress part of the ZIM file (\(m))."
        }
    }
}

public struct ZimEntry: Sendable, Hashable {
    public let index: UInt32
    public let namespace: Character
    public let path: String
    /// The page title (the path when the file stores none).
    public let title: String
    public let mimeIndex: UInt16
    public let cluster: UInt32
    public let blob: UInt32
    public let redirect: UInt32?

    public var isRedirect: Bool { redirect != nil }
}

public final class ZimArchive: @unchecked Sendable {
    public struct Header: Sendable {
        public var majorVersion: UInt16, minorVersion: UInt16
        public var entryCount: UInt32, clusterCount: UInt32
        public var pathPtrPos: UInt64, titlePtrPos: UInt64, clusterPtrPos: UInt64, mimeListPos: UInt64
        public var mainPage: UInt32, checksumPos: UInt64
    }

    public let url: URL
    public let header: Header
    public let mimeTypes: [String]
    public let fileSize: UInt64
    private let fd: Int32
    private let lock = NSLock()
    private var cache: [UInt32: (bytes: [UInt8], wide: Bool)] = [:]   // decompressed clusters
    private var cacheOrder: [UInt32] = []
    private let cacheLimit = 6
    private var titleIndex: (offset: UInt64, count: Int)?

    /// Content entries live in namespace "C" in files made since 2021 (minor version 1+), "A" before.
    public var contentNamespace: Character { header.minorVersion >= 1 ? "C" : "A" }

    public init(url: URL) throws {
        let file = open(url.path, O_RDONLY)
        guard file >= 0 else { throw ZimError.cannotOpen(url.lastPathComponent) }
        do {
            var st = stat()
            fstat(file, &st)
            let size = UInt64(max(0, st.st_size))
            let (hdr, types) = try Self.readHeader(file, size: size)
            self.url = url
            self.fd = file
            self.fileSize = size
            self.header = hdr
            self.mimeTypes = types
        } catch {
            close(file)
            throw error
        }
    }

    private static func readHeader(_ file: Int32, size: UInt64) throws -> (Header, [String]) {
        let h = try pread(file, 0, 80, fileSize: size)
        guard h.count == 80, u32(h, 0) == 72_173_914 else { throw ZimError.notZim }
        let hdr = Header(majorVersion: u16(h, 4), minorVersion: u16(h, 6),
                         entryCount: u32(h, 24), clusterCount: u32(h, 28),
                         pathPtrPos: u64(h, 32), titlePtrPos: u64(h, 40),
                         clusterPtrPos: u64(h, 48), mimeListPos: u64(h, 56),
                         mainPage: u32(h, 64), checksumPos: u64(h, 72))
        guard hdr.mimeListPos < hdr.pathPtrPos, hdr.pathPtrPos < size, hdr.clusterPtrPos < size,
              (size - hdr.pathPtrPos) / 8 >= UInt64(hdr.entryCount),
              (size - hdr.clusterPtrPos) / 8 >= UInt64(hdr.clusterCount) else {
            throw ZimError.corrupt("pointer lists out of range")
        }
        // MIME list: NUL-terminated strings ending with an empty one
        let raw = try pread(file, hdr.mimeListPos, Int(min(UInt64(65_536), hdr.pathPtrPos - hdr.mimeListPos)), fileSize: size)
        var types: [String] = []
        var start = raw.startIndex
        for i in raw.indices where raw[i] == 0 {
            if i == start { break }
            types.append(String(decoding: raw[start..<i], as: UTF8.self))
            start = i + 1
        }
        return (hdr, types)
    }

    deinit { close(fd) }

    // MARK: - Entries

    public func entry(at index: UInt32) throws -> ZimEntry {
        guard index < header.entryCount else { throw ZimError.corrupt("entry \(index) out of range") }
        let ptr = Self.u64(try read(header.pathPtrPos + UInt64(index) * 8, 8), 0)
        var want = 512
        while true {
            let d = try read(ptr, Int(min(UInt64(want), fileSize - min(ptr, fileSize))))
            if let e = Self.parseEntry(d, index: index) { return e }
            if want >= 65_536 || UInt64(d.count) < UInt64(want) { throw ZimError.corrupt("entry \(index)") }
            want *= 4
        }
    }

    /// Exact lookup by namespace and path (binary search over the path pointer list).
    public func entry(namespace: Character, path: String) throws -> ZimEntry? {
        let key = Array(String(namespace).utf8) + Array(path.utf8)
        var lo: UInt32 = 0, hi = header.entryCount
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            let e = try entry(at: mid)
            let k = Array(String(e.namespace).utf8) + Array(e.path.utf8)
            if k == key { return e }
            if k.lexicographicallyPrecedes(key) { lo = mid + 1 } else { hi = mid }
        }
        return nil
    }

    /// Follows redirects to the entry holding the content.
    public func resolve(_ e: ZimEntry) throws -> ZimEntry {
        var cur = e
        var hops = 0
        while let target = cur.redirect {
            hops += 1
            if hops > 50 { throw ZimError.corrupt("redirect loop at \(e.path)") }
            cur = try entry(at: target)
        }
        return cur
    }

    public func mimeType(_ e: ZimEntry) -> String {
        Int(e.mimeIndex) < mimeTypes.count ? mimeTypes[Int(e.mimeIndex)] : "application/octet-stream"
    }

    /// The bytes of an entry (redirects are followed).
    public func content(_ e: ZimEntry) throws -> Data {
        let r = try resolve(e)
        guard r.mimeIndex < 0xfffd else { return Data() }
        return try blob(cluster: r.cluster, blob: r.blob)
    }

    /// A metadata value such as "Title", "Language", "Description", "Date".
    public func metadata(_ name: String) -> String? {
        guard let e = try? entry(namespace: "M", path: name), let d = try? content(e) else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    /// The file's home page, if it has one.
    public func mainPage() throws -> ZimEntry? {
        if let w = try entry(namespace: "W", path: "mainPage") { return try resolve(w) }
        guard header.mainPage != 0xffff_ffff, header.mainPage < header.entryCount else { return nil }
        return try resolve(try entry(at: header.mainPage))
    }

    // MARK: - Titles

    /// Number of entries in the title index (real articles, when the file lists them).
    public func titleCount() throws -> Int { try titles().count }

    /// The entry at a position of the title-ordered index.
    public func entry(titleRank i: Int) throws -> ZimEntry {
        let t = try titles()
        let idx = Self.u32(try read(t.offset + UInt64(i) * 4, 4), 0)
        return try entry(at: idx)
    }

    /// Entries whose titles start with `prefix`, ignoring case, in title order. Titles are
    /// sorted byte-wise (case-sensitive), so a few spellings of the prefix are looked up.
    public func titles(startingWith prefix: String, limit: Int = 10) throws -> [ZimEntry] {
        let p = prefix.trimmingCharacters(in: .whitespaces)
        guard !p.isEmpty else { return [] }
        let folded = p.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        var variants: [String] = [p, p.prefix(1).uppercased() + p.dropFirst(), p.capitalized, p.lowercased(), p.uppercased()]
        variants = variants.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        var seen = Set<UInt32>()
        var out: [ZimEntry] = []
        let count = try titleCount()
        for v in variants {
            var i = try lowerBound(title: v)
            var scanned = 0
            while i < count, out.count < limit * 3, scanned < limit * 4 {
                let e = try entry(titleRank: i)
                if e.namespace != contentNamespace { break }
                let t = e.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                if !t.hasPrefix(folded) { break }
                if seen.insert(e.index).inserted { out.append(e) }
                i += 1; scanned += 1
            }
        }
        // exact matches first, then shorter titles
        out.sort { a, b in
            let ea = a.title.compare(p, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            let eb = b.title.compare(p, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            if ea != eb { return ea }
            return a.title.count < b.title.count
        }
        return Array(out.prefix(limit))
    }

    /// The article with this title (any capitalisation), redirects followed. Wikipedia-style
    /// files name pages by title with underscores, which also finds redirects ("Global
    /// warming") that the front-article index leaves out.
    public func article(titled title: String) throws -> ZimEntry? {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        var paths: [String] = []
        for v in [t, t.prefix(1).uppercased() + t.dropFirst()] {
            let p = v.replacingOccurrences(of: " ", with: "_")
            if !paths.contains(p) { paths.append(p) }
        }
        for p in paths {
            if let e = try entry(namespace: contentNamespace, path: p) {
                let r = try resolve(e)
                if isArticle(r) { return r }
            }
        }
        let hits = try titles(startingWith: t, limit: 5)
        guard let e = hits.first(where: { $0.title.compare(t, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame })
        else { return nil }
        let r = try resolve(e)
        return isArticle(r) ? r : nil
    }

    /// An HTML page (not an image, script or stylesheet).
    public func isArticle(_ e: ZimEntry) -> Bool {
        !e.isRedirect && mimeType(e).hasPrefix("text/html")
    }

    private func lowerBound(title: String) throws -> Int {
        let key = Array(title.utf8)
        var lo = 0, hi = try titleCount()
        while lo < hi {
            let mid = (lo + hi) / 2
            let e = try entry(titleRank: mid)
            // v0 indexes span all namespaces: order by namespace first
            let k = Array(e.title.utf8)
            let before = e.namespace != contentNamespace
                ? String(e.namespace) < String(contentNamespace)
                : k.lexicographicallyPrecedes(key)
            if before { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    private func titles() throws -> (offset: UInt64, count: Int) {
        lock.lock()
        if let t = titleIndex { lock.unlock(); return t }
        lock.unlock()
        var found: (UInt64, Int)?
        // v1: front articles, an item stored in an uncompressed cluster
        if let v1 = try entry(namespace: "X", path: "listing/titleOrdered/v1"), !v1.isRedirect,
           let r = try uncompressedBlobRange(cluster: v1.cluster, blob: v1.blob) {
            found = (r.lowerBound, Int(r.count / 4))
        }
        if found == nil {
            guard header.titlePtrPos != UInt64.max, header.titlePtrPos < fileSize else { throw ZimError.corrupt("no title index") }
            found = (header.titlePtrPos, Int(header.entryCount))
        }
        lock.lock(); titleIndex = found; lock.unlock()
        return found!
    }

    // MARK: - Clusters

    private func clusterRange(_ n: UInt32) throws -> Range<UInt64> {
        guard n < header.clusterCount else { throw ZimError.corrupt("cluster \(n) out of range") }
        let start = Self.u64(try read(header.clusterPtrPos + UInt64(n) * 8, 8), 0)
        var end = header.checksumPos < fileSize ? header.checksumPos : fileSize
        if n + 1 < header.clusterCount {
            let next = Self.u64(try read(header.clusterPtrPos + UInt64(n + 1) * 8, 8), 0)
            if next > start { end = next }
        }
        guard start < end, end <= fileSize else { throw ZimError.corrupt("cluster \(n) bounds") }
        return start..<end
    }

    /// File range of a blob in an uncompressed cluster (nil if the cluster is compressed).
    private func uncompressedBlobRange(cluster n: UInt32, blob b: UInt32) throws -> Range<UInt64>? {
        let r = try clusterRange(n)
        let info = try read(r.lowerBound, 1)[0]
        guard info & 0x0f <= 1 else { return nil }
        let w: UInt64 = info & 0x10 != 0 ? 8 : 4
        let base = r.lowerBound + 1
        func off(_ i: UInt64) throws -> UInt64 {
            let d = try read(base + i * w, Int(w))
            return w == 8 ? Self.u64(d, 0) : UInt64(Self.u32(d, 0))
        }
        let first = try off(0)
        guard first >= w, UInt64(b) + 1 < first / w else { throw ZimError.corrupt("blob \(b) in cluster \(n)") }
        let s = try off(UInt64(b)), e = try off(UInt64(b) + 1)
        guard s <= e, base + e <= r.upperBound else { throw ZimError.corrupt("blob \(b) bounds") }
        return (base + s)..<(base + e)
    }

    private func blob(cluster n: UInt32, blob b: UInt32) throws -> Data {
        if let r = try uncompressedBlobRange(cluster: n, blob: b) {
            return try read(r.lowerBound, Int(r.count))
        }
        let c = try decompressedCluster(n)
        let w = c.wide ? 8 : 4
        let buf = c.bytes
        func off(_ i: Int) -> Int {
            guard i >= 0, (i + 1) * w <= buf.count else { return -1 }
            var v: UInt64 = 0
            for k in 0..<w { v |= UInt64(buf[i * w + k]) << (8 * UInt64(k)) }
            return v > UInt64(Int.max) ? -1 : Int(v)
        }
        let first = off(0)
        guard first >= w, Int(b) + 1 < first / w else { throw ZimError.corrupt("blob \(b) in cluster \(n)") }
        let s = off(Int(b)), e = off(Int(b) + 1)
        guard s >= 0, s <= e, e <= buf.count else { throw ZimError.corrupt("blob \(b) bounds") }
        return Data(buf[s..<e])
    }

    private func decompressedCluster(_ n: UInt32) throws -> (bytes: [UInt8], wide: Bool) {
        lock.lock()
        if let c = cache[n] {
            cacheOrder.removeAll { $0 == n }; cacheOrder.append(n)
            lock.unlock(); return c
        }
        lock.unlock()
        let r = try clusterRange(n)
        let raw = try read(r.lowerBound, Int(r.count))
        let info = raw[raw.startIndex]
        let comp = Int(info & 0x0f)
        let bytes: [UInt8]
        switch comp {
        case 5: bytes = try Self.zstdDecompress(raw.dropFirst())
        case 4: bytes = try Self.xzDecompress(raw.dropFirst())
        default: throw ZimError.unsupportedCompression(comp)
        }
        let out = (bytes: bytes, wide: info & 0x10 != 0)
        lock.lock()
        cache[n] = out
        cacheOrder.append(n)
        while cacheOrder.count > cacheLimit { cache[cacheOrder.removeFirst()] = nil }
        lock.unlock()
        return out
    }

    static func zstdDecompress(_ input: Data) throws -> [UInt8] {
        guard let ds = ZSTD_createDStream() else { throw ZimError.decompression("no memory") }
        defer { ZSTD_freeDStream(ds) }
        ZSTD_initDStream(ds)
        var out: [UInt8] = []
        out.reserveCapacity(input.count * 4)
        let chunk = ZSTD_DStreamOutSize()
        var buffer = [UInt8](repeating: 0, count: chunk)
        try input.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            var inBuf = ZSTD_inBuffer(src: src.baseAddress, size: src.count, pos: 0)
            while true {
                let ret: Int = buffer.withUnsafeMutableBytes { dst in
                    var outBuf = ZSTD_outBuffer(dst: dst.baseAddress, size: dst.count, pos: 0)
                    let r = ZSTD_decompressStream(ds, &outBuf, &inBuf)
                    if ZSTD_isError(r) != 0 { return -1 }
                    out.append(contentsOf: UnsafeRawBufferPointer(rebasing: dst[0..<outBuf.pos]))
                    return r == 0 ? 0 : (inBuf.pos < inBuf.size || outBuf.pos == outBuf.size ? 1 : 2)
                }
                if ret < 0 { throw ZimError.decompression("zstd error") }
                if ret == 0 || ret == 2 { break }    // frame done, or input used up
            }
        }
        return out
    }

    /// xz (LZMA2), used by ZIM files made before about 2021.
    static func xzDecompress(_ input: Data) throws -> [UInt8] {
        #if canImport(Compression)
        let s = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { s.deallocate() }
        guard compression_stream_init(s, COMPRESSION_STREAM_DECODE, COMPRESSION_LZMA) == COMPRESSION_STATUS_OK else {
            throw ZimError.decompression("xz init")
        }
        defer { compression_stream_destroy(s) }
        let chunk = 1 << 16
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { dst.deallocate() }
        var out: [UInt8] = []
        try input.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            guard let base = src.baseAddress, src.count > 0 else { return }
            s.pointee.src_ptr = base.assumingMemoryBound(to: UInt8.self)
            s.pointee.src_size = src.count
            while true {
                s.pointee.dst_ptr = dst
                s.pointee.dst_size = chunk
                let st = compression_stream_process(s, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                if st == COMPRESSION_STATUS_ERROR { throw ZimError.decompression("xz") }
                let produced = chunk - s.pointee.dst_size
                out.append(contentsOf: UnsafeBufferPointer(start: dst, count: produced))
                if st == COMPRESSION_STATUS_END { break }
                if produced == 0 && s.pointee.src_size == 0 { break }   // input used up
            }
        }
        return out
        #else
        throw ZimError.unsupportedCompression(4)
        #endif
    }

    // MARK: - Low level

    /// Exactly `count` bytes, or an error (a short read means the file is damaged).
    private func read(_ offset: UInt64, _ count: Int) throws -> Data {
        let d = try Self.pread(fd, offset, count, fileSize: fileSize)
        guard d.count == count else { throw ZimError.corrupt("read past end") }
        return d
    }

    private static func pread(_ fd: Int32, _ offset: UInt64, _ count: Int, fileSize: UInt64) throws -> Data {
        guard count > 0 else { return Data() }
        guard offset < fileSize else { throw ZimError.corrupt("read past end") }
        let n = Int(min(UInt64(count), fileSize - offset))
        var d = Data(count: n)
        var got = 0
        try d.withUnsafeMutableBytes { (p: UnsafeMutableRawBufferPointer) in
            while got < n {
                let r = Glue.pread(fd, p.baseAddress! + got, n - got, off_t(offset) + off_t(got))
                if r <= 0 { throw ZimError.corrupt("read failed") }
                got += r
            }
        }
        return d
    }

    static func parseEntry(_ d: Data, index: UInt32) -> ZimEntry? {
        let b = [UInt8](d)
        guard b.count >= 12 else { return nil }
        let mime = UInt16(b[0]) | UInt16(b[1]) << 8
        let extra = Int(b[2])
        let ns = Character(UnicodeScalar(b[3]))
        var p = 8
        var cluster: UInt32 = 0, blob: UInt32 = 0
        var redirect: UInt32?
        if mime == 0xffff {
            redirect = u32(b, p); p += 4
        } else if mime == 0xfffe || mime == 0xfffd {
            // link target / deleted: no cluster fields
        } else {
            guard b.count >= p + 8 else { return nil }
            cluster = u32(b, p); blob = u32(b, p + 4); p += 8
        }
        guard let pathEnd = b[p...].firstIndex(of: 0) else { return nil }
        let path = String(decoding: b[p..<pathEnd], as: UTF8.self)
        guard pathEnd + 1 <= b.count, let titleEnd = b[(pathEnd + 1)...].firstIndex(of: 0) else { return nil }
        let title = String(decoding: b[(pathEnd + 1)..<titleEnd], as: UTF8.self)
        guard titleEnd + 1 + extra <= b.count else { return nil }
        return ZimEntry(index: index, namespace: ns, path: path, title: title.isEmpty ? path : title,
                        mimeIndex: mime, cluster: cluster, blob: blob, redirect: redirect)
    }

    static func u16<C: Collection>(_ d: C, _ o: Int) -> UInt16 where C.Element == UInt8, C.Index == Int {
        UInt16(d[d.startIndex + o]) | UInt16(d[d.startIndex + o + 1]) << 8
    }
    static func u32<C: Collection>(_ d: C, _ o: Int) -> UInt32 where C.Element == UInt8, C.Index == Int {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(d[d.startIndex + o + $1]) << (8 * UInt32($1)) }
    }
    static func u64<C: Collection>(_ d: C, _ o: Int) -> UInt64 where C.Element == UInt8, C.Index == Int {
        (0..<8).reduce(UInt64(0)) { $0 | UInt64(d[d.startIndex + o + $1]) << (8 * UInt64($1)) }
    }
}

/// System pread, named apart from ZimArchive.pread.
enum Glue {
    static func pread(_ fd: Int32, _ buf: UnsafeMutableRawPointer, _ n: Int, _ off: off_t) -> Int {
        #if canImport(Darwin)
        return Darwin.pread(fd, buf, n, off)
        #else
        return Glibc.pread(fd, buf, n, off)
        #endif
    }
}
