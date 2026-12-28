/*
 * PromptBuilder.swift — from "a fox in a library" to a prompt worth making: a model asks a few
 * questions with answers to tap, then writes the prompt. The lines it writes are simple enough
 * for a small model. Without a model, or when what it wrote can't be read, the app's own
 * questions are asked and the answers are put together as they are.
 */

import Foundation

public enum PromptBuilder {
    /// What the prompt is for.
    public enum Making: Equatable, Sendable {
        /// a picture model that reads sentences, or one that reads a list of words (Stable Diffusion)
        case picture(sentences: Bool)
        case song
        case video

        var thing: String { switch self { case .picture: "picture"; case .song: "song"; case .video: "video" } }
    }

    public struct Question: Equatable, Sendable, Identifiable {
        public var ask: String
        public var options: [String]
        public var id: String { ask }
        public init(_ ask: String, _ options: [String]) { self.ask = ask; self.options = options }
    }

    public struct Answer: Equatable, Sendable {
        public var ask: String
        /// nil: it's left to the model
        public var said: String?
        public init(ask: String, said: String?) { self.ask = ask; self.said = said }
    }

    public struct Built: Equatable, Sendable {
        public var prompt: String
        /// "tall", "wide", "square"
        public var shape: PictureShape?
        public var leaveOut: String
        /// a song's words, with [verse] and [chorus]; empty: nobody sings
        public var lyrics: String
        /// seconds
        public var length: Int?

        public init(prompt: String, shape: PictureShape? = nil, leaveOut: String = "", lyrics: String = "", length: Int? = nil) {
            self.prompt = prompt; self.shape = shape; self.leaveOut = leaveOut; self.lyrics = lyrics; self.length = length
        }
    }

    public static let most = 5

    // MARK: the questions

    public static func asking(_ m: Making) -> String {
        let about = switch m {
        case .picture: "what exactly is seen and what it is doing, where it is, the style (photo, painting, drawing…), the light and mood, how close or from where it is seen"
        case .song: "the kind of music, the mood and speed, who sings and in which language (or nobody), the instruments, what the words are about, how long it is"
        case .video: "what happens from beginning to end, where it is, how the camera moves, the style, the light and mood"
        }
        return """
        Someone wants a \(m.thing) made and says what they want in a few words. You find out what they see in their head.
        Ask 3 to 5 short questions that would change this \(m.thing) the most. Leave out what they already said.
        They can be about: \(about).
        Give 3 to 5 different answers for each, under 6 words, made for this idea, none of them generic.
        Write in the language they use. Write only lines like this, one question on each:
        Q: What is the fox doing? | Reading by candlelight | Asleep on a shelf | Stealing a book
        """
    }

    /// The questions in what the model wrote.
    public static func questions(in text: String) -> [Question] {
        var out: [Question] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            line = line.replacingOccurrences(of: #"^([-*•]|\d+[.)])\s*"#, with: "", options: .regularExpression).replacingOccurrences(of: "**", with: "")
            guard let c = line.firstIndex(of: ":"), line[..<c].range(of: #"^(q|question)\s*\d*$"#, options: [.regularExpression, .caseInsensitive]) != nil else { continue }
            let parts = line[line.index(after: c)...].split(separator: "|").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”.").union(.whitespaces)) }.filter { !$0.isEmpty }
            guard parts.count >= 3, let ask = parts.first, !out.contains(where: { $0.ask == ask }) else { continue }
            var seen = Set<String>()
            let options = parts.dropFirst().filter { $0.count <= 60 && seen.insert($0.lowercased()).inserted }
            if options.count >= 2 { out.append(Question(ask, Array(options.prefix(5)))) }
        }
        return Array(out.prefix(most))
    }

    /// The app's own, for when there's no model to ask them.
    public static func usual(_ m: Making) -> [Question] {
        switch m {
        case .picture: [Question("What should it look like?", ["A photo", "An oil painting", "A watercolour", "An animated film", "A pencil drawing"]),
                        Question("What light is there?", ["Golden evening sun", "Soft morning light", "Night with neon signs", "A single candle", "Bright studio light"]),
                        Question("How close are you?", ["Very close", "From the waist up", "All of it", "Far away and small"]),
                        Question("How should it feel?", ["Calm", "Funny", "Mysterious", "Grand", "Lonely"]),
                        Question("Which shape?", ["Tall", "Square", "Wide"])]
        case .song: [Question("What kind of music?", ["Indie pop", "Lo-fi hip hop", "Acoustic folk", "Electronic dance", "Film music"]),
                     Question("How should it feel?", ["Happy and bright", "Sad and slow", "Full of energy", "Dreamy", "Dark"]),
                     Question("Who sings?", ["A woman", "A man", "A duet", "Nobody"]),
                     Question("Which instrument leads?", ["Piano", "Acoustic guitar", "Synths", "Strings", "Drums"]),
                     Question("How long?", ["30 seconds", "1 minute", "2 minutes", "3 minutes"])]
        case .video: [Question("What happens?", ["It moves slowly", "It walks past", "Something appears", "The light changes"]),
                      Question("How does the camera move?", ["It stays still", "It moves closer", "It circles around", "It follows along"]),
                      Question("What should it look like?", ["A film", "A phone video", "An animated film", "Stop motion"]),
                      Question("What light is there?", ["Golden evening sun", "Soft morning light", "Night with neon signs", "Bright studio light"])]
        }
    }

    // MARK: the prompt

    public static func writing(_ m: Making) -> String {
        let how = switch m {
        case .picture(sentences: true): """
            Write the prompt for a picture model that reads whole sentences: 40 to 90 words of plain, concrete description. \
            Begin with the subject and what it does, then the place, the style, the light, and from where it is seen. Say only what can be seen. No “create” or “generate”, no lists, no words like “masterpiece”.
            PROMPT: the prompt, in English, on one line
            SHAPE: tall, wide or square
            """
        case .picture(sentences: false): """
            Write the prompt for Stable Diffusion: 15 to 40 words, short phrases with commas between them, the most important first: subject, action, place, style, light, view.
            PROMPT: the prompt, in English, on one line
            LEAVE OUT: a few things that would spoil it, with commas between them
            SHAPE: tall, wide or square
            """
        case .song: """
            Write what a music model needs. The style says the kind of music, mood, speed, instruments and voice in 20 to 50 words. The words of the song are in the language they want, with [verse], [chorus], [bridge] and [outro] on lines of their own, each line short enough to sing; about 12 lines for one minute.
            PROMPT: the style, in English, on one line
            LENGTH: seconds
            LYRICS:
            the words, or [instrumental] when nobody sings
            """
        case .video: """
            Write the prompt for a video model: 50 to 100 words of plain description in the order things happen: the subject and its movement, the place, how the camera moves, the style and the light. One shot, no cuts.
            PROMPT: the prompt, in English, on one line
            SHAPE: tall, wide or square
            """
        }
        return "Someone said what they want and answered a few questions. Keep everything they said and make up the rest so that it fits.\n\(how)\nWrite only these lines."
    }

    public static func brief(_ idea: String, _ answers: [Answer], change: String? = nil, before: Built? = nil) -> String {
        var out = "What they want: \(idea.trimmingCharacters(in: .whitespacesAndNewlines))\n"
        for a in answers { out += "\(a.ask) \(a.said ?? "(you choose)")\n" }
        if let before, let change {
            out += "\nThe prompt so far:\nPROMPT: \(before.prompt)\n" + (before.lyrics.isEmpty ? "" : "LYRICS:\n\(before.lyrics)\n") + "\nChange this and keep the rest: \(change)"
        }
        return out
    }

    // MARK: only the words of a song

    /// "Write them for me": the words for a song that's described.
    public static func wording(seconds: Int) -> String {
        """
        You write the words of a song. Only the words, with [verse], [chorus], [bridge] and [outro] on lines of their own. Each line is short enough to sing. \
        The song is \(Songs.clock(Double(seconds))) long: about \(max(4, seconds / 5)) lines. Write in the language of what they said, unless they ask for another one. \
        Say something of your own about it, in concrete pictures, not in phrases every song has. No title, no notes on the music, nothing before or after the words.
        """
    }

    public static func wordsAsked(style: String, have: String) -> String {
        let about = style.trimmingCharacters(in: .whitespacesAndNewlines), there = have.trimmingCharacters(in: .whitespacesAndNewlines)
        return (about.isEmpty ? "They haven’t said what it’s about: you choose." : "The song: \(about)")
            + (there.isEmpty ? "" : "\n\nThey began the words. Keep these lines and write the whole song around them:\n\(there)")
    }

    /// The words in what the model wrote, without what it says around them. Nil when there are none.
    public static func words(in text: String) -> String? {
        var lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "**", with: "") }
            .filter { !$0.hasPrefix("```") }
        func isPart(_ l: String) -> Bool { l.hasPrefix("[") && l.hasSuffix("]") }
        // "Here are the words:", and what it thinks of them afterwards
        if let first = lines.firstIndex(where: isPart) { lines.removeFirst(first) }
        else if let first = lines.first(where: { !$0.isEmpty }), first.hasSuffix(":") { lines.removeFirst(lines.firstIndex(of: first)! + 1) }
        if let end = lines.firstIndex(where: { $0 == "---" }) { lines.removeSubrange(end...) }
        let all = lines.joined(separator: "\n").replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        return lines.contains { !$0.isEmpty && !isPart($0) } ? all : nil
    }

    /// The prompt in what the model wrote. Nil when there's none.
    public static func read(_ text: String, for m: Making) -> Built? {
        var b = Built(prompt: ""), inLyrics = false, inPrompt = false, words: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "**", with: "")
            let head = line.firstIndex(of: ":").map { line[..<$0].uppercased().trimmingCharacters(in: .whitespaces) } ?? ""
            let rest = line.firstIndex(of: ":").map { line[line.index(after: $0)...].trimmingCharacters(in: CharacterSet(charactersIn: " \"“”")) } ?? ""
            switch head {
            case "PROMPT", "STYLE": b.prompt = rest; inPrompt = true; inLyrics = false
            case "SHAPE": b.shape = shape(rest); inPrompt = false; inLyrics = false
            case "LEAVE OUT", "NEGATIVE", "NEGATIVE PROMPT": b.leaveOut = rest; inPrompt = false; inLyrics = false
            case "LENGTH": b.length = seconds(rest); inPrompt = false; inLyrics = false
            case "LYRICS": inLyrics = true; inPrompt = false; if !rest.isEmpty { words.append(rest) }
            default:
                if inLyrics { words.append(line) }
                else if inPrompt, !line.isEmpty { b.prompt += (b.prompt.isEmpty ? "" : " ") + line }
            }
        }
        let lyrics = words.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        b.lyrics = lyrics.lowercased().hasPrefix("[instrumental]") ? "" : lyrics
        b.prompt = b.prompt.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”").union(.whitespacesAndNewlines))
        if b.prompt.isEmpty {
            // some just write the prompt
            let whole = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard case .picture = m, whole.count > 40, whole.count < 900, !whole.contains("\n") else { return nil }
            b.prompt = whole
        }
        return b
    }

    /// The answers put together as they are.
    public static func plain(_ idea: String, _ answers: [Answer], for m: Making) -> Built {
        var parts = [idea.trimmingCharacters(in: CharacterSet(charactersIn: " .").union(.whitespacesAndNewlines))], b = Built(prompt: "")
        for a in answers {
            guard let said = a.said?.trimmingCharacters(in: .whitespacesAndNewlines), !said.isEmpty else { continue }
            if a.ask.lowercased().contains("shape"), let s = shape(said) { b.shape = s; continue }
            if a.ask.lowercased().contains("how long"), let s = seconds(said) { b.length = s; continue }
            if m == .song, a.ask.lowercased().contains("who sings") { parts.append(said.lowercased() == "nobody" ? "instrumental" : "sung by \(said.lowercased())"); continue }
            parts.append(said.prefix(1).lowercased() + said.dropFirst())
        }
        b.prompt = parts.joined(separator: ", ")
        return b
    }

    static func shape(_ s: String) -> PictureShape? {
        let t = s.lowercased()
        if let exact = PictureShape.allCases.first(where: { t.contains($0.rawValue) }) { return exact }
        if t.contains("square") { return .square }
        if t.contains("tall") || t.contains("portrait") || t.contains("vertical") { return .classicTall }
        if t.contains("wide") || t.contains("landscape") || t.contains("horizontal") { return .wide }
        return nil
    }

    static func seconds(_ s: String) -> Int? {
        let t = s.lowercased()
        if let r = t.range(of: #"\d+:\d\d"#, options: .regularExpression) {
            let p = t[r].split(separator: ":").compactMap { Int($0) }
            return p[0] * 60 + p[1]
        }
        guard let r = t.range(of: #"\d+(\.\d+)?"#, options: .regularExpression), let n = Double(t[r]) else { return nil }
        let k = Int((t[r.upperBound...].trimmingCharacters(in: .whitespaces).hasPrefix("m") ? n * 60 : n).rounded())
        return k > 0 ? min(600, k) : nil
    }
}
