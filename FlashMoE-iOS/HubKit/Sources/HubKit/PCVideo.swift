/*
 * PCVideo.swift — a video made on the user's computer: what's asked for, how far it is, what's
 * missing there, and what's kept of it here. pc/video.go is the other end; what may be in one is
 * VideoRules.
 */

import Foundation

public enum PCVideo {
    /// The model there, as people know it.
    public static let model = "Wan 2.2"
    /// All of its files, in GB.
    static let whole = 18.8

    public enum Shape: String, Codable, CaseIterable, Sendable, Identifiable {
        case tall, square, wide
        public var id: String { rawValue }
        public var name: String { rawValue.capitalized }
        public var ratio: Double { let s = size(large: true); return s.ratio }

        /// The same as in pc/video.go.
        public func size(large: Bool) -> PictureSize {
            switch self {
            case .tall: return large ? PictureSize(704, 1280) : PictureSize(480, 832)
            case .square: return large ? PictureSize(960, 960) : PictureSize(640, 640)
            case .wide: return large ? PictureSize(1280, 704) : PictureSize(832, 480)
            }
        }

        /// The one a picture loses the least in.
        public static func nearest(width: Double, height: Double) -> Shape {
            guard width > 0, height > 0 else { return .tall }
            let r = log(width / height)
            return allCases.min { abs(log($0.ratio) - r) < abs(log($1.ratio) - r) } ?? .tall
        }
        public static func nearest(_ s: PictureShape) -> Shape { nearest(width: s.ratio, height: 1) }
    }

    public static let lengths = [3, 5]

    /// One that's wanted.
    public struct Ask: Codable, Equatable, Sendable {
        public var id: String
        public var words: String
        public var shape: Shape
        public var seconds: Int
        public var large: Bool
        /// twenty steps instead of three
        public var fine: Bool
        public var seed: Int
        /// The picture it starts from, and the words that one was made with.
        public var picture: Data?
        public var pictureWords: String?

        enum CodingKeys: String, CodingKey { case id, words, shape, seconds, large, fine, seed, picture, pictureWords = "picture_words" }

        public init(id: UUID, words: String, shape: Shape, seconds: Int, large: Bool, fine: Bool, seed: Int, picture: Data? = nil, pictureWords: String? = nil) {
            self.id = id.uuidString; self.words = words; self.shape = shape; self.seconds = seconds; self.large = large; self.fine = fine
            self.seed = seed; self.picture = picture; self.pictureWords = pictureWords
        }

        /// Both have to be all right: what's typed, and what the picture shows.
        public var isAllowed: Bool { VideoRules.allows(words) && VideoRules.allows(pictureWords ?? "") }
    }

    /// One there, and how far it is.
    public struct Clip: Codable, Equatable, Sendable {
        public var id: String
        public var state: String
        public var step: Int?
        public var of: Int?
        public var problem: String?

        public var isDone: Bool { state == "done" }
        public var hasFailed: Bool { state == "failed" }
        /// 0…1, once it's being made.
        public var share: Double? { state == "making" ? min(1, Double(step ?? 0) / Double(max(1, of ?? 1))) : nil }
        /// "Step 2 of 3"
        public var line: String {
            switch state {
            case "waiting": return "Waiting for its turn"
            case "making":
                guard let step, let of, step > 0 else { return "Loading \(PCVideo.model)" }
                return step >= of ? "Finishing" : "Step \(step + 1) of \(of)"
            case "done": return "Fetching it"
            default: return problem ?? "The video didn't work."
            }
        }
        public init(id: String, state: String, step: Int? = nil, of: Int? = nil, problem: String? = nil) {
            self.id = id; self.state = state; self.step = step; self.of = of; self.problem = problem
        }
    }

    /// Whether videos can be made there.
    public struct Films: Codable, Equatable, Sendable {
        public struct Download: Codable, Equatable, Sendable { public var name: String, done: Int64, size: Int64, problem: String? }
        /// ComfyUI runs, and it's an old one.
        public var running: Bool
        public var old: Bool?
        public var missing: [String]?
        public var gb: Double?
        public var downloads: [Download]?
        public var clips: [Clip]?

        public enum Standing: Equatable, Sendable {
            case ready
            case notRunning, old
            /// What isn't there yet, in GB.
            case missing(Double)
            /// On its way, 0…1.
            case coming(Double)
        }

        public var standing: Standing {
            if !running { return .notRunning }
            if old == true { return .old }
            let on = (downloads ?? []).filter { $0.problem == nil }
            if !on.isEmpty {
                // what's finished isn't in the list any more, but it isn't missing either
                let got = max(0, PCVideo.whole - (gb ?? PCVideo.whole)) + Double(on.map(\.done).reduce(0, +)) / 1e9
                return .coming(min(1, got / PCVideo.whole))
            }
            return (missing ?? []).isEmpty ? .ready : .missing(gb ?? 0)
        }
        /// Why the last download stopped.
        public var problem: String? { (downloads ?? []).compactMap(\.problem).first }
    }

    /// "18.8 GB"
    public static func size(_ gb: Double) -> String { String(format: "%.1f GB", locale: Locale(identifier: "en_US_POSIX"), gb) }
}

/// One that's kept on the phone.
public struct KeptVideo: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var words: String
    public var shape: PCVideo.Shape
    public var seconds: Int
    public var width: Int
    public var height: Int
    public var seed: Int
    public var at: Date
    public var bytes: Int
    public var large: Bool?
    public var fine: Bool?
    /// The chat its first picture is from, and whether that was sealed.
    public var chat: UUID?
    public var sealed: Bool?

    public init(_ ask: PCVideo.Ask, id: UUID, bytes: Int, at: Date = Date(), chat: UUID? = nil, sealed: Bool = false) {
        let s = ask.shape.size(large: ask.large)
        self.id = id; words = ask.words; shape = ask.shape; seconds = ask.seconds; width = s.width; height = s.height; seed = ask.seed
        self.at = at; self.bytes = bytes; large = ask.large; fine = ask.fine; self.chat = chat; self.sealed = sealed ? true : nil
    }

    public var file: String { "\(id.uuidString).mp4" }
    /// Its first picture, for where it stands small.
    public var still: String { "\(id.uuidString).jpg" }
    public var ratio: Double { Double(width) / Double(max(1, height)) }

    /// What it's called when it's shared: the start of its words.
    public var title: String {
        let line = words.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        guard line.count > 60 else { return line.isEmpty ? "Video" : line }
        let cut = line.prefix(60)
        return cut[..<(cut.lastIndex(of: " ") ?? cut.endIndex)].trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:")) + "…"
    }
    public var fileName: String {
        let t = title.replacingOccurrences(of: "…", with: "").components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|").union(.newlines).union(.controlCharacters)).joined(separator: " ")
        return (t.trimmingCharacters(in: CharacterSet(charactersIn: " .")).isEmpty ? "Video" : t.trimmingCharacters(in: CharacterSet(charactersIn: " ."))) + ".mp4"
    }
}
