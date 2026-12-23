import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public extension SitePictures {
    /// Gets every picture it can: file name → bytes, and who made them.
    /// `shrink`: checks it really is a picture and makes it small enough for a page.
    static func get(_ wanted: [Wanted], session: URLSession = .shared,
                           shrink: @escaping @Sendable (Data) -> Data? = { looksLikePicture($0) ? $0 : nil }) async -> (pictures: [String: Data], credits: [String]) {
        let used = Used()
        return await withTaskGroup(of: (String, Data, String?)?.self) { group in
            var waiting = wanted.prefix(24).makeIterator()
            func next() -> Bool {
                guard let w = waiting.next() else { return false }
                group.addTask {
                    if let f = w.from, let u = URL(string: f.hasPrefix("//") ? "https:" + f : f), !invented(f), let d = await data(u, session), let s = shrink(d) { return (w.file, s, nil) }
                    for (library, q) in plan(w.words) {
                        guard !Task.isCancelled else { return nil }
                        if library == .stock, await used.stockIsDone { continue }
                        guard let u = address(library, q) else { continue }
                        guard let d = await data(u, session), let j = JSONValue.parse(d) else {
                            if library == .stock { await used.noMoreStock() }
                            continue
                        }
                        for f in ranked(library == .stock ? fromOpenverse(j) : fromCommons(j), q).prefix(4) {
                            guard let pic = URL(string: f.url), await used.take(f.url) else { continue }
                            if let d = await data(pic, session), let s = shrink(d) {
                                return (w.file, s, "\(w.file): \(f.title)\(f.by.isEmpty ? "" : ", by \(f.by)") (\(f.license)) \(f.page)")
                            }
                        }
                    }
                    return nil
                }
                return true
            }
            for _ in 0..<4 { if !next() { break } }
            var out: [String: Data] = [:], credits: [String] = []
            for await r in group {
                if let r { out[r.0] = r.1; if let c = r.2 { credits.append(c) } }
                _ = next()
            }
            return (out, credits.sorted())
        }
    }

    private actor Used {
        var seen: Set<String> = []
        func take(_ u: String) -> Bool { seen.insert(u).inserted }
        /// It has answered as often as it will today.
        private(set) var stockIsDone = false
        func noMoreStock() { stockIsDone = true }
    }

    private static func data(_ u: URL, _ session: URLSession) async -> Data? {
        var r = URLRequest(url: u, timeoutInterval: 15)
        r.setValue("FlashMoE/1.0 (photo search for a page)", forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await session.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200, d.count < 25_000_000 else { return nil }
        return d
    }
}
