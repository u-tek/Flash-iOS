/*
 * SafeFile.swift — a file somebody's data is kept in. What couldn't be read is never written over: one that
 * can't be opened, as on a locked phone, is left alone, and one that makes no sense is put aside.
 */

import Foundation

public struct SafeFile<T: Codable> {
    private let url: URL
    private let decode: (Data) throws -> T
    /// It's there and couldn't be opened.
    public private(set) var isShut = false
    /// What was there made no sense.
    public private(set) var isAside = false

    /// JSON, or a property list when it's called that. `decode`: when a part of it that can't be read is no reason to give up the rest.
    public init(_ url: URL, decode: ((Data) throws -> T)? = nil) {
        self.url = url
        self.decode = decode ?? { url.isPlist ? try PropertyListDecoder().decode(T.self, from: $0) : try JSONDecoder().decode(T.self, from: $0) }
    }

    /// Nil: there's nothing, or nothing that can be read.
    public mutating func read() -> T? {
        guard let d = try? Data(contentsOf: url) else {
            isShut = FileManager.default.fileExists(atPath: url.path)
            return nil
        }
        isShut = false
        if let v = try? decode(d) { return v }
        url.putAside()
        isAside = true
        return nil
    }

    public func write(_ v: T) throws {
        guard !isShut else { return }
        let d = url.isPlist ? try PropertyListEncoder().encode(v) : try JSONEncoder().encode(v)
        try d.write(to: url, options: .atomic)
    }
}

public extension URL {
    fileprivate var isPlist: Bool { pathExtension == "plist" }

    /// Where a file is kept that can't be read, so that saving doesn't write over it.
    var aside: URL { deletingPathExtension().appendingPathExtension("unread") }
    func putAside() {
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: self, to: aside)
    }
}
