/*
 * SitePictures.swift — photos for a site from the internet. A page links a picture that
 * isn't there yet (images/sourdough-loaf.jpg), and one of what it's named after is found
 * in the free photo libraries (Openverse, Wikimedia Commons; no account) and saved there.
 * Pictures linked from elsewhere are fetched too, so the site has everything it needs.
 */

import Foundation

public enum SitePictures {
    public struct Wanted: Sendable, Equatable {
        /// Where it goes in the site's folder.
        public var file: String
        /// What to look for, best first.
        public var words: [String]
        /// Where the page linked it from, when that's another site.
        public var from: String?
        public init(file: String, words: [String], from: String? = nil) { self.file = file; self.words = words; self.from = from }
    }

    public struct Found: Sendable, Equatable {
        public var url: String
        public var title: String
        public var by: String
        public var license: String
        public var page: String
        public var width: Int
        /// What the library says about it.
        public var about = ""
    }

    // MARK: What the site needs

    private static let ends = "(?:jpe?g|png|webp|gif|avif)"

    /// The pictures a site links and doesn't have, and the site with those from elsewhere
    /// given a place of their own in it.
    public static func wanted(_ files: [String: String], having: Set<String>) -> (files: [String: String], pictures: [Wanted]) {
        var out = files, list: [Wanted] = []
        func want(_ w: Wanted) { if !list.contains(where: { $0.file == w.file }) { list.append(w) } }
        for name in files.keys.sorted() {
            var code = files[name]!
            let dir = name.contains("/") ? String(name[..<name.lastIndex(of: "/")!]) + "/" : ""
            // <img src alt>: the alt text says what's in it
            for tag in matches(#"<img\b[^>]*>"#, code) {
                guard let src = attribute("src", tag), !src.hasPrefix("data:"), !src.contains("${"), !src.contains("{{"), !src.isEmpty else { continue }
                let alt = attribute("alt", tag) ?? ""
                if src.hasPrefix("http") || src.hasPrefix("//") {
                    if src.lowercased().contains(".svg") { continue }
                    let file = "images/" + place(alt.isEmpty ? src : alt, taken: having.union(list.map(\.file)))
                    want(Wanted(file: file, words: words(alt.isEmpty ? "" : file, alt), from: src))
                    code = code.replacingOccurrences(of: tag, with: tag.replacingOccurrences(of: src, with: String(repeating: "../", count: dir.split(separator: "/").count) + file))
                } else if src.range(of: "\\." + ends + "$", options: [.regularExpression, .caseInsensitive]) != nil {
                    let file = PageWriting.plain(src.hasPrefix("/") ? src : dir + src)
                    if !having.contains(file) { want(Wanted(file: file, words: words(file, alt))) }
                }
            }
            // anywhere else: url(…) in styles, names in scripts
            for m in matches(#"["'(](?:https?:)?[A-Za-z0-9_./~%:?=&;,@+-]+\."# + ends + #"(?:\?[^"')\s]*)?["')]"#, code) {
                let src = String(m.dropFirst().dropLast())
                if src.hasPrefix("http") || src.hasPrefix("//") {
                    guard name.hasSuffix(".css") || m.hasPrefix("(") else { continue }   // a script may mean the address itself
                    let file = "images/" + place(src, taken: having.union(list.map(\.file)))
                    want(Wanted(file: file, words: [], from: src))
                    code = code.replacingOccurrences(of: src, with: String(repeating: "../", count: dir.split(separator: "/").count) + file)
                } else {
                    // a script's paths count from the page, a stylesheet's from itself
                    let file = PageWriting.plain(src.hasPrefix("/") || !name.hasSuffix(".css") ? src : dir + src)
                    if !having.contains(file) { want(Wanted(file: file, words: words(file, ""))) }
                }
            }
            out[name] = code
        }
        return (out, list)
    }

    private static let empty: Set<String> = ["image", "images", "img", "photo", "photos", "picture", "pic", "hero", "banner", "header", "background", "bg", "cover", "about", "team",
                                             "gallery", "main", "thumb", "thumbnail", "small", "large", "section", "card", "item", "product", "feature", "featured", "assets", "the", "a", "an",
                                             "of", "on", "in", "at", "with", "and", "for", "our", "your", "my", "from", "to", "by", "is", "are", "jpg", "jpeg", "png", "webp", "gif", "avif",
                                             "showing", "view", "close", "up", "closeup", "beautiful", "freshly", "fresh", "new", "logo", "icon", "avatar", "interior", "over", "under", "near", "next"]

    /// What to look for: the file's own name first, then what the alt text says, then less of it.
    static func words(_ file: String, _ alt: String) -> [String] {
        func split(_ s: String) -> [String] {
            s.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count > 1 }
        }
        let base = file.split(separator: "/").last.map { String($0.prefix { $0 != "." }) } ?? ""
        let all = split(base), a = split(base).filter { !empty.contains($0) }, b = split(alt).filter { !empty.contains($0) }
        var out: [String] = []
        func add(_ w: ArraySlice<String>) { let s = w.joined(separator: " "); if !s.isEmpty, !out.contains(s) { out.append(s) } }
        if a.isEmpty { add(b.prefix(3)); add(b.prefix(2)) } else { add(all.filter { !["image", "img", "photo", "hero", "bg", "background", "banner"].contains($0) }.prefix(4)); add(a.prefix(3)) }
        if !a.isEmpty, a.count > 2 { add(a.prefix(2)) }
        add(b.prefix(3)); add(b.prefix(2))
        if a.isEmpty, b.isEmpty { add(all.prefix(3)) }
        // one word: "yoga" says more than "class", "bicycle" more than "red"
        let one = (a.isEmpty ? b : a).filter { !plain.contains($0) }
        if let f = one.first { add([f]) }
        if let l = one.last { add([l]) }
        return out
    }

    /// Words that say how something looks, not what it is.
    private static let plain: Set<String> = ["red", "blue", "green", "yellow", "black", "white", "golden", "brown", "pink", "orange", "purple", "dark", "light", "bright", "colorful", "colourful",
                                             "vintage", "modern", "old", "young", "happy", "cozy", "cosy", "rustic", "wooden", "traditional", "professional", "delicious", "homemade", "handmade",
                                             "artisan", "local", "smiling", "people", "person", "woman", "man", "big", "elegant", "luxury", "classic"]

    /// Openverse's stock photos (it answers ten questions a day), and Wikimedia Commons:
    /// what it has from Unsplash, what its people judged to be good photos, all of it.
    public enum Library: Sendable { case stock, unsplash, quality, commons }

    /// Where to look for what, in order: photos made to look good on a page first.
    static func plan(_ words: [String]) -> [(library: Library, words: String)] {
        guard let first = words.first else { return [] }
        return [(.stock, first), (.unsplash, first), (.quality, first)]
            + words.dropFirst().prefix(2).flatMap { [(.unsplash, $0), (.quality, $0)] }
            + words.prefix(2).map { (.commons, $0) }
            + words.dropFirst(3).flatMap { [(.unsplash, $0), (.quality, $0), (.commons, $0)] }
    }

    public static func address(_ library: Library, _ words: String) -> URL? {
        switch library {
        case .stock: return openverse(words)
        case .unsplash: return commons(words + " insource:unsplash")
        case .quality: return commons(words + " haswbstatement:P6731=Q63348069|P6731=Q63348049")
        case .commons: return commons(words)
        }
    }

    /// "Sourdough loaf on a board" → "sourdough-loaf-board.jpg"
    private static func place(_ s: String, taken: Set<String>) -> String {
        let source = s.contains("/") ? s.split(separator: "/").last.map { String($0.prefix { $0 != "?" && $0 != "." }) } ?? "" : s
        let w = source.lowercased().folding(options: .diacriticInsensitive, locale: nil).split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) }).map(String.init)
        let good = w.filter { !empty.contains($0) }.prefix(4).joined(separator: "-")
        let base = String((good.isEmpty ? "picture" : good).prefix(40))
        var n = 1, name = base + ".jpg"
        while taken.contains("images/" + name) { n += 1; name = "\(base)-\(n).jpg" }
        return name
    }

    private static func matches(_ pattern: String, _ s: String) -> [String] {
        var out: [String] = [], from = s.startIndex
        while let r = s.range(of: pattern, options: [.regularExpression, .caseInsensitive], range: from..<s.endIndex) {
            out.append(String(s[r]))
            from = r.upperBound > r.lowerBound ? s.index(before: r.upperBound) : s.index(after: r.lowerBound)   // a closing quote may open the next
            if from <= r.lowerBound { from = r.upperBound }
            if out.count > 400 { break }
        }
        return out
    }

    private static func attribute(_ name: String, _ tag: String) -> String? {
        for q in ["\"", "'"] {
            if let r = tag.range(of: "\\s\(name)\\s*=\\s*\(q)[^\(q)]*\(q)", options: [.regularExpression, .caseInsensitive]), let open = tag[r].firstIndex(of: Character(q)) {
                return String(tag[tag.index(after: open)..<tag.index(before: r.upperBound)]).replacingOccurrences(of: "&amp;", with: "&")
            }
        }
        return nil
    }

    // MARK: Finding them

    public static func openverse(_ words: String) -> URL? {
        var c = URLComponents(string: "https://api.openverse.org/v1/images/")!
        c.queryItems = [URLQueryItem(name: "q", value: words), URLQueryItem(name: "license", value: "cc0,pdm,by,by-sa"), URLQueryItem(name: "page_size", value: "20"),
                        URLQueryItem(name: "mature", value: "false"), URLQueryItem(name: "extension", value: "jpg"), URLQueryItem(name: "category", value: "photograph"),
                        URLQueryItem(name: "source", value: "stocksnap,rawpixel")]
        return c.url
    }

    public static func commons(_ words: String) -> URL? {
        var c = URLComponents(string: "https://commons.wikimedia.org/w/api.php")!
        c.queryItems = [URLQueryItem(name: "action", value: "query"), URLQueryItem(name: "format", value: "json"), URLQueryItem(name: "generator", value: "search"),
                        URLQueryItem(name: "gsrnamespace", value: "6"), URLQueryItem(name: "gsrlimit", value: "20"), URLQueryItem(name: "gsrsearch", value: "filetype:bitmap filemime:jpeg fileres:>1000 \(words)"),
                        URLQueryItem(name: "prop", value: "imageinfo"), URLQueryItem(name: "iiprop", value: "url|size|extmetadata"), URLQueryItem(name: "iiurlwidth", value: "1280")]
        return c.url
    }

    public static func fromOpenverse(_ j: JSONValue) -> [Found] {
        (j["results"]?.arrayValue ?? []).compactMap { r in
            guard let u = r["url"]?.stringValue, u.hasPrefix("https") else { return nil }
            let version = r["license_version"]?.stringValue ?? ""
            let license = r["license"]?.stringValue ?? ""
            return Found(url: u, title: r["title"]?.stringValue ?? "", by: r["creator"]?.stringValue ?? "",
                         license: license == "cc0" || license == "pdm" ? "public domain" : "CC \(license.uppercased()) \(version)".trimmingCharacters(in: .whitespaces),
                         page: r["foreign_landing_url"]?.stringValue ?? "", width: r["width"]?.intValue ?? 0)
        }.filter { $0.width == 0 || $0.width >= 600 }
    }

    public static func fromCommons(_ j: JSONValue) -> [Found] {
        (j["query"]?["pages"]?.objectValue ?? [:]).values.sorted { ($0["index"]?.intValue ?? 0) < ($1["index"]?.intValue ?? 0) }.compactMap { p in
            guard let i = p["imageinfo"]?[0], let u = i["thumburl"]?.stringValue ?? i["url"]?.stringValue else { return nil }
            let m = i["extmetadata"]
            func text(_ k: String) -> String { (m?[k]?["value"]?.stringValue ?? "").replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines) }
            let title = (p["title"]?.stringValue ?? "").replacingOccurrences(of: "File:", with: "")
            return Found(url: u, title: title, by: String(text("Artist").prefix(80)), license: text("LicenseShortName"), page: i["descriptionurl"]?.stringValue ?? "", width: i["width"]?.intValue ?? 0,
                         about: String((text("ImageDescription") + " " + text("Categories")).prefix(600)))
        }
    }

    /// The ones to try, best first: those whose title says what was asked for, freely usable
    /// ones without conditions before the others, no charts or scans.
    static func ranked(_ list: [Found], _ words: String) -> [Found] {
        let sought = words.lowercased().split(separator: " ").filter { $0.count > 2 }.map { String($0.prefix(max(4, $0.count - 2))) }
        /// Nil: it isn't what was asked for.
        func score(_ f: Found) -> Int? {
            let t = f.title.lowercased()
            let hits = sought.filter(t.contains).count, about = f.about.lowercased()
            let all = sought.filter { t.contains($0) || about.contains($0) }.count
            guard hits > 0, hits * 2 >= sought.count || all == sought.count else { return nil }
            var s = hits * 3 + all
            if f.license == "public domain" || f.license.hasPrefix("CC0") { s += 1 }
            for bad in ["map", "logo", "diagram", "chart", "poster", "sign", "stamp", "engraving", "drawing", "painting", "coat of arms", "plate ", "page ", "bulletin", "newspaper",
                        "embroider", "tapestry", "woodcut", "etching", "illustration", "vector", "century", "museum", "00s", "png "]
            where t.contains(bad) && !words.contains(bad) { return nil }
            return s
        }
        return list.enumerated().compactMap { i, f in score(f).map { (f, $0, i) } }.sorted { ($0.1, -$0.2) > ($1.1, -$1.2) }.map(\.0)
    }

    /// Addresses models make up: stand-ins, and photo ids nobody can know by heart.
    static func invented(_ url: String) -> Bool {
        ["placeholder", "placehold.", "example.com", "picsum.photos", "source.unsplash.com", "loremflickr", "dummyimage", "via.placeholder", "yourdomain", "path/to"].contains { url.contains($0) }
    }

    public static func looksLikePicture(_ d: Data) -> Bool {
        let b = [UInt8](d.prefix(12))
        guard b.count == 12, d.count > 2000 else { return false }
        return b[0...2] == [0xFF, 0xD8, 0xFF] || b[0...3] == [0x89, 0x50, 0x4E, 0x47] || b[0...3] == [0x47, 0x49, 0x46, 0x38]
            || (b[0...3] == [0x52, 0x49, 0x46, 0x46] && b[8...11] == [0x57, 0x45, 0x42, 0x50])
    }
}
