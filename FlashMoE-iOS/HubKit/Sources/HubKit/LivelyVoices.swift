/*
 * LivelyVoices.swift: ZONOS3-Mini's voices and its files, all from one fixed version. A voice is 896
 * bytes of numbers, so all of them come along. Each speaks its own language; text in another one is
 * said by a voice that was made for it.
 */

import Foundation

public enum LivelyVoices {
    public struct Voice: Identifiable, Sendable, Hashable {
        public let id: String, name: String, detail: String, language: String, isWoman: Bool
        let folder: String
        /// Its place in the download.
        public var file: String { "voices/\(id).npy" }
        init(_ id: String, _ detail: String, _ language: String, _ folder: String) {
            self.id = id; self.detail = detail; self.language = language; self.folder = folder
            name = String(id.prefix { $0 != "_" })
            isWoman = id.contains("_F_")
        }
        /// As the app's other voices are named.
        public var title: String { "\(name) (\(detail))" }
    }

    public struct File: Sendable, Hashable { public let name: String, bytes: UInt64, url: String }

    public static let repo = "Zyphra/ZONOS3-Mini"
    static let version = "8843977b1f3340c2bd8d7082692809ad5189e33c"

    public static let all: [Voice] = [
        Voice("Savannah_en-American_F_1", "American", "en", "English"),
        Voice("Wyatt_en-American_M_1", "American", "en", "English"),
        Voice("Imogen_en-British_F_1", "British", "en", "English"),
        Voice("Rupert_en-British_M_1", "British", "en", "English"),
        Voice("Cillian_en-Irish_M_1", "Irish", "en", "English"),
        Voice("Jett_en-energetic_M_1", "energetic", "en", "English"),
        Voice("Willow_en-asrm_F_1", "very soft", "en", "English"),
        Voice("Thaddeus_en-announcervoice_M_1", "announcer", "en", "English"),
        Voice("Sakura_en-anime_F_1", "anime", "en", "English"),
        Voice("Morgana_en-witch_F_1", "witch", "en", "English"),
        Voice("Meilin_zh-energetic_F_1", "Chinese", "zh", "Mandarin Chinese"),
        Voice("Haoran_zh-energetic_M_1", "Chinese", "zh", "Mandarin Chinese"),
        Voice("Liesel_de_F_1", "German", "de", "German"),
        Voice("Wolfgang_de_M_1", "German", "de", "German"),
        Voice("Gaspard_fr_M_1", "French", "fr", "French"),
        Voice("Ximena_es_F_1", "Spanish", "es", "Spanish"),
        Voice("Rodrigo_es_M_1", "Spanish", "es", "Spanish"),
        Voice("Ginevra_it_F_1", "Italian", "it", "Italian"),
        Voice("Lorenzo_it_M_1", "Italian", "it", "Italian"),
        Voice("Leonor_pt_F_1", "Portuguese", "pt", "Portuguese"),
        Voice("Thiago_pt_M_1", "Portuguese", "pt", "Portuguese"),
        Voice("Seoyeon_ko_F_1", "Korean", "ko", "Korean"),
        Voice("Minjun_ko_M_1", "Korean", "ko", "Korean"),
        Voice("Ananya_hi_F_1", "Hindi", "hi", "Hindi"),
        Voice("Arjun_hi_M_1", "Hindi", "hi", "Hindi"),
        Voice("Sravya_te_F_1", "Telugu", "te", "Telugu"),
        Voice("Chaitanya_te_M_1", "Telugu", "te", "Telugu"),
    ]

    /// What's downloaded: the network, the part that makes the sound, the moods, and the voices.
    public static let files: [File] = {
        let base = "https://huggingface.co/\(repo)/resolve/\(version)/gguf/"
        return [File(name: "backbone-ptq.gguf", bytes: 663_150_624, url: base + "backbone-ptq.gguf"),
                File(name: "zac-keep2.gguf", bytes: 452_325_440, url: base + "zac-keep2.gguf"),
                File(name: "steer.gguf", bytes: 204_960, url: base + "steer.gguf")]
            + all.map { File(name: $0.file, bytes: 896, url: base + "voices/" + $0.folder.replacingOccurrences(of: " ", with: "%20") + "/\($0.id).embedding.npy") }
    }()
    public static let bytes = files.reduce(0) { $0 + $1.bytes }

    /// What a voice says when it's picked.
    public static func hello(_ language: String) -> String {
        [ "zh": "你好！我们聊天的时候，我就是这个声音。", "de": "Hey! So klinge ich, wenn wir miteinander reden.", "fr": "Salut ! Voilà ma voix quand on discute ensemble.",
          "es": "¡Hola! Así voy a sonar cuando hablemos.", "it": "Ciao! Ecco come suono quando parliamo insieme.", "pt": "Oi! É assim que eu vou soar quando a gente conversar.",
          "ko": "안녕하세요! 우리가 이야기할 때 제 목소리는 이래요.", "hi": "नमस्ते! जब हम बात करेंगे, तो मेरी आवाज़ ऐसी होगी।",
          "te": "నమస్తే! మనం మాట్లాడేటప్పుడు నా గొంతు ఇలా ఉంటుంది." ][language] ?? "Oh, hey! So, this is me. This is how I'd sound when we talk."
    }

    /// Whether `text` is long enough to tell its language. A script of its own says it in two letters.
    public static func tellsLanguage(_ text: String) -> Bool {
        if text.count >= 16 { return true }
        let letters = text.unicodeScalars.filter(\.properties.isAlphabetic)
        return letters.count >= 2 && letters.filter { $0.value >= 0x370 }.count * 2 > letters.count
    }

    /// Nil: it isn't one of these.
    public static func known(_ id: String?) -> Voice? { all.first { $0.id == id } }

    public static func voice(_ id: String?) -> Voice { known(id) ?? all[0] }

    /// Who says a text in `language` ("de", "zh-Hans"; nil: English or too short to tell) when `picked` is chosen.
    /// Nil: nobody here speaks it.
    public static func speaker(_ picked: String?, for language: String?) -> Voice? {
        let mine = voice(picked)
        guard let code = language?.prefix(while: { $0 != "-" }).lowercased() else { return mine }
        if code == mine.language { return mine }
        let there = all.filter { $0.language == code }
        return there.first { $0.isWoman == mine.isWoman } ?? there.first
    }
}
