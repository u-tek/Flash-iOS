import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

public struct ArchiveError: LocalizedError {
    public var errorDescription: String?
    init(_ s: String) { errorDescription = s }
}

/// Reads .tar.gz archives (GitHub's repository tarballs) without any library.
public enum TarGz {
    public struct Entry: Sendable {
        public var path: String
        public var data: Data
        /// Unix permission bits (0o755 for executables).
        public var mode: Int = 0o644
        public var isExecutable: Bool { mode & 0o111 != 0 }
    }

    /// Unpack a gzip-compressed tar. `maxFileSize` skips bigger files; `maxTotal`
    /// bounds the unpacked size.
    public static func extract(_ gz: Data, maxFileSize: Int = 5_000_000, maxTotal: Int = 300_000_000) throws -> [Entry] {
        try untar(gunzip(gz, maxSize: maxTotal), maxFileSize: maxFileSize)
    }

    public static func gunzip(_ gz: Data, maxSize: Int = 300_000_000) throws -> Data {
        let b = [UInt8](gz)
        guard b.count >= 18, b[0] == 0x1f, b[1] == 0x8b, b[2] == 8 else { throw ArchiveError("Not a gzip file.") }
        let flags = b[3]
        var i = 10
        if flags & 4 != 0 {  // FEXTRA
            guard i + 2 <= b.count else { throw ArchiveError("Bad gzip header.") }
            i += 2 + Int(b[i]) + Int(b[i + 1]) << 8
        }
        if flags & 8 != 0 { while i < b.count, b[i] != 0 { i += 1 }; i += 1 }   // FNAME
        if flags & 16 != 0 { while i < b.count, b[i] != 0 { i += 1 }; i += 1 }  // FCOMMENT
        if flags & 2 != 0 { i += 2 }                                            // FHCRC
        guard i < b.count - 8 else { throw ArchiveError("Bad gzip header.") }
        let isize = Int(b[b.count - 4]) | Int(b[b.count - 3]) << 8 | Int(b[b.count - 2]) << 16 | Int(b[b.count - 1]) << 24
        let deflated = gz.subdata(in: gz.startIndex + i ..< gz.endIndex - 8)
        // NSData's .zlib is raw DEFLATE, which is what gzip wraps
        guard let out = try? (deflated as NSData).decompressed(using: .zlib) as Data else {
            throw ArchiveError("Couldn't decompress the archive.")
        }
        if out.count > maxSize { throw ArchiveError("The archive is too big to unpack (\(out.count / 1_000_000) MB).") }
        // ISIZE is the size mod 2^32: a cheap check that the whole stream was read
        if out.count & 0xffff_ffff != isize { throw ArchiveError("The archive is incomplete.") }
        return out
    }

    public static func untar(_ tar: Data, maxFileSize: Int = 5_000_000) throws -> [Entry] {
        let b = [UInt8](tar)
        var out: [Entry] = []
        var i = 0
        var paxPath: String?
        var gnuLongName: String?
        while i + 512 <= b.count {
            let h = b[i ..< i + 512]
            if h.allSatisfy({ $0 == 0 }) { break }   // end of archive
            func str(_ off: Int, _ len: Int) -> String {
                let s = b[(i + off) ..< (i + off + len)]
                let end = s.firstIndex(of: 0) ?? s.endIndex
                return String(decoding: s[s.startIndex ..< end], as: UTF8.self)
            }
            let sizeText = str(124, 12).trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
            guard let size = Int(sizeText, radix: 8) else { throw ArchiveError("Bad tar header.") }
            let type = b[i + 156]
            var name = str(0, 100)
            let prefix = str(345, 155)
            if str(257, 5) == "ustar", !prefix.isEmpty { name = prefix + "/" + name }
            let start = i + 512
            guard start + size <= b.count else { throw ArchiveError("The archive is cut short.") }
            let body = tar.subdata(in: tar.startIndex + start ..< tar.startIndex + start + size)
            switch type {
            case UInt8(ascii: "x"):
                paxPath = paxRecords(body)["path"]
            case UInt8(ascii: "g"):
                break  // global header (GitHub puts the commit id here)
            case UInt8(ascii: "L"):
                gnuLongName = String(decoding: body.prefix { $0 != 0 }, as: UTF8.self)
            case 0, UInt8(ascii: "0"), UInt8(ascii: "7"):
                let path = paxPath ?? gnuLongName ?? name
                paxPath = nil; gnuLongName = nil
                let mode = Int(str(100, 8).trimmingCharacters(in: CharacterSet(charactersIn: " \0")), radix: 8) ?? 0o644
                if size <= maxFileSize { out.append(Entry(path: path, data: body, mode: mode)) }
            default:
                paxPath = nil; gnuLongName = nil  // directories, links: skipped
            }
            i = start + (size + 511) / 512 * 512
        }
        return out
    }

    /// "len key=value\n" records of a pax extended header.
    static func paxRecords(_ d: Data) -> [String: String] {
        let b = [UInt8](d)
        var out: [String: String] = [:]
        var i = 0
        while i < b.count {
            guard let sp = b[i...].firstIndex(of: 0x20),
                  let len = Int(String(decoding: b[i ..< sp], as: UTF8.self)), len > 0, i + len <= b.count else { break }
            let rec = b[(sp + 1) ..< (i + len)]   // key=value\n
            if let eq = rec.firstIndex(of: 0x3d) {
                var end = rec.endIndex
                if end > eq + 1, b[end - 1] == 0x0a { end -= 1 }
                out[String(decoding: b[rec.startIndex ..< eq], as: UTF8.self)] = String(decoding: b[(eq + 1) ..< end], as: UTF8.self)
            }
            i += len
        }
        return out
    }

    /// Drop the single top-level folder GitHub wraps everything in ("owner-repo-sha/").
    public static func stripTopFolder(_ entries: [Entry]) -> [Entry] {
        guard let first = entries.first?.path.split(separator: "/").first else { return entries }
        let top = String(first) + "/"
        guard entries.allSatisfy({ $0.path.hasPrefix(top) }) else { return entries }
        return entries.map { Entry(path: String($0.path.dropFirst(top.count)), data: $0.data, mode: $0.mode) }.filter { !$0.path.isEmpty }
    }
}

public enum GitBlob {
    /// The id git gives a file's contents: SHA-1 of "blob <size>\0<bytes>".
    public static func sha(_ data: Data) -> String {
        var d = Data("blob \(data.count)\u{0}".utf8)
        d.append(data)
        return Insecure.SHA1.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }
}
