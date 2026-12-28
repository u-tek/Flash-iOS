import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public extension SitePictures {
    /// Gets every picture it can: file name → bytes, and who made them.
    /// `shrink`: checks it really is a picture and makes it small enough for a page.
    /// `note`: what a library answered when it wasn't pictures.
    static func get(_ wanted: [Wanted], session: URLSession = .shared,
                           shrink: @escaping @Sendable (Data) -> Data? = { looksLikePicture($0) ? $0 : nil },
                           note: @escaping @Sendable (String) -> Void = { _ in }) async -> (pictures: [String: Data], credits: [String]) {
        let used = Used(), desk = Desk(session: session, note: note)
        return await withTaskGroup(of: (String, Data, String?)?.self) { group in
            var waiting = wanted.prefix(24).makeIterator()
            func next() -> Bool {
                guard let w = waiting.next() else { return false }
                group.addTask {
                    if let f = w.from, let u = URL(string: f.hasPrefix("//") ? "https:" + f : f), !invented(f), let d = await data(u, session), let s = shrink(d) { return (w.file, s, nil) }
                    for (library, q) in plan(w.words) {
                        guard !Task.isCancelled else { return nil }
                        guard let u = address(library, q), let d = await desk.ask(library, u), let j = JSONValue.parse(d) else { continue }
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
    }

    /// Asks the libraries one question at a time each: they turn away whoever asks many at once.
    private actor Desk {
        let session: URLSession
        let note: @Sendable (String) -> Void
        private var last: [Library: Task<Data?, Never>] = [:]
        /// A library that has answered as often as it will for now.
        private var closed: Set<Library> = []
        private var waited = 0

        init(session: URLSession, note: @escaping @Sendable (String) -> Void) { self.session = session; self.note = note }

        func ask(_ library: Library, _ u: URL) async -> Data? {
            guard !closed.contains(library) else { return nil }
            let before = last[library]
            let t = Task { () -> Data? in
                _ = await before?.value
                return await self.answer(u, library)
            }
            last[library] = t
            return await withTaskCancellationHandler { await t.value } onCancel: { t.cancel() }
        }

        private func answer(_ u: URL, _ library: Library) async -> Data? {
            while !Task.isCancelled, !closed.contains(library) {
                let (d, status, wait) = await SitePictures.fetch(u, session, asks: true)
                if let d { return d }
                note("\(library == .stock ? "Openverse" : "Commons") answered \(status)\(wait.map { ", wait \($0) s" } ?? "")")
                guard status == 429 || status == 503 else { return nil }
                // Commons counts by the minute, Openverse by the day
                let pause = (wait ?? 5) + 1
                guard waited + pause <= 90 else { closed.insert(library); return nil }
                waited += pause
                try? await Task.sleep(for: .seconds(pause))
            }
            return nil
        }
    }

    private static func data(_ u: URL, _ session: URLSession) async -> Data? { await fetch(u, session).data }

    /// The answer, or why there is none and after how many seconds to ask again.
    /// `asks`: it has words to look for in it.
    private static func fetch(_ u: URL, _ session: URLSession, asks: Bool = false) async -> (data: Data?, status: Int, wait: Int?) {
        var r = URLRequest(url: u, timeoutInterval: 15)
        r.setValue("PhotoSearch/1.0 (photos for a page being written)", forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await session.data(for: asks ? r.leaving(.search) : r), let h = resp as? HTTPURLResponse else { return (nil, 0, nil) }
        guard h.statusCode == 200, d.count < 25_000_000 else { return (nil, h.statusCode, h.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)) }
        return (d, 200, nil)
    }
}
