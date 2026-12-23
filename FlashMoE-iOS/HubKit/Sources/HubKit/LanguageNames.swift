/*
 * LanguageNames.swift — turns the language a model or a person writes ("Spanish",
 * "Brazilian Portuguese", "Deutsch", "zh-TW") into a language code, and back into a name.
 */

import Foundation

public enum LanguageNames {
    /// "es", "pt-BR", "zh-Hant"… or nil when it isn't a language.
    /// `locale` is the phone's own, so names in the user's language work too.
    public static func code(_ raw: String, locale: Locale = .current) -> String? {
        let s = fold(raw)
        guard !s.isEmpty else { return nil }
        if let c = special[s] { return c }
        // a code: "es", "es-MX", "zh_Hant_TW"
        let parts = s.replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init)
        if let first = parts.first, (2...3).contains(first.count), names[first] != nil,
           parts.dropFirst().allSatisfy({ (2...4).contains($0.count) && $0.allSatisfy { $0.isLetter || $0.isNumber } }) {
            return ([first] + parts.dropFirst().map { $0.count == 4 ? $0.capitalized : $0.uppercased() }).joined(separator: "-")
        }
        if let c = byName[s] { return c }
        for (c, _) in names.sorted(by: { ($0.key.count, $0.key) < ($1.key.count, $1.key) }) {
            if let n = locale.localizedString(forLanguageCode: c), fold(n) == s { return c }
        }
        // "Mexican Spanish", "Spanish (Mexico)", "the Spanish language"
        for w in s.split(whereSeparator: { !$0.isLetter }).map(String.init).reversed() where w.count > 3 {
            if let c = special[w] ?? byName[w] { return c }
        }
        return nil
    }

    /// "Spanish", "Portuguese (Brazil)"
    public static func name(_ code: String, locale: Locale = .current) -> String {
        locale.localizedString(forIdentifier: code) ?? locale.localizedString(forLanguageCode: code) ?? code
    }

    /// Whether two codes are the same language to a reader ("en" and "en-AU"; not "zh-Hans" and "zh-Hant").
    public static func same(_ a: String, _ b: String) -> Bool {
        let x = Locale.Language(identifier: a), y = Locale.Language(identifier: b)
        guard x.languageCode?.identifier == y.languageCode?.identifier else { return false }
        guard x.languageCode?.identifier == "zh" else { return true }
        return Locale.Language(identifier: x.maximalIdentifier).script == Locale.Language(identifier: y.maximalIdentifier).script
    }

    /// The one of `offered` (the codes a translator has) that serves `code` best: itself,
    /// then the same language as it's usually written, then any form of it.
    public static func best(_ code: String, among offered: [String]) -> String? {
        func full(_ c: String) -> String { Locale.Language(identifier: c).maximalIdentifier }
        let close = offered.filter { same($0, code) }
        let plain = Locale.Language(identifier: code)
        let usual = [plain.languageCode?.identifier, plain.script?.identifier].compactMap { $0 }.joined(separator: "-")
        return close.first { full($0) == full(code) } ?? close.first { full($0) == full(usual) } ?? close.first
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
            .lowercased().trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".\"'“”")))
    }

    /// names people use that aren't a language's listed name
    private static let special = [
        "chinese": "zh-Hans", "mandarin": "zh-Hans", "mandarin chinese": "zh-Hans", "simplified chinese": "zh-Hans", "chinese (simplified)": "zh-Hans",
        "chinese simplified": "zh-Hans", "zh": "zh-Hans", "zh-cn": "zh-Hans", "zh-hans": "zh-Hans", "中文": "zh-Hans", "简体中文": "zh-Hans", "putonghua": "zh-Hans",
        "traditional chinese": "zh-Hant", "chinese (traditional)": "zh-Hant", "chinese traditional": "zh-Hant", "taiwanese": "zh-Hant",
        "zh-tw": "zh-Hant", "zh-hk": "zh-Hant", "zh-hant": "zh-Hant", "繁體中文": "zh-Hant", "cantonese": "yue",
        "brazilian portuguese": "pt-BR", "brazilian": "pt-BR", "portuguese (brazil)": "pt-BR", "european portuguese": "pt-PT", "portuguese (portugal)": "pt-PT",
        "american english": "en-US", "us english": "en-US", "british english": "en-GB", "uk english": "en-GB", "australian english": "en-AU",
        "mexican spanish": "es-MX", "latin american spanish": "es-419", "castilian": "es", "canadian french": "fr-CA", "québécois": "fr-CA", "quebecois": "fr-CA",
        "farsi": "fa", "tagalog": "fil", "filipino": "fil", "bahasa": "id", "bahasa indonesia": "id", "flemish": "nl-BE", "norwegian": "nb",
        "iw": "he", "in": "id", "jp": "ja", "kr": "ko", "ua": "uk", "cz": "cs", "gr": "el", "burmese": "my", "gaelic": "ga",
    ]

    /// two- and three-letter codes with their English names
    private static let names: [String: String] = {
        let en = Locale(identifier: "en")
        var out: [String: String] = [:]
        for c in Locale.LanguageCode.isoLanguageCodes.map(\.identifier) + ["yue", "fil"] where c.count == 2 || c == "yue" || c == "fil" {
            if let n = en.localizedString(forLanguageCode: c), n.lowercased() != c { out[c] = n }
        }
        return out
    }()

    /// folded English names and names in the language itself ("deutsch") → code
    private static let byName: [String: String] = {
        var out: [String: String] = [:]
        for c in names.keys.sorted() {
            if let own = Locale(identifier: c).localizedString(forLanguageCode: c) { out[fold(own)] = c }
        }
        for c in names.keys.sorted().reversed() { out[fold(names[c]!)] = c }   // English names win
        return out
    }()
}
