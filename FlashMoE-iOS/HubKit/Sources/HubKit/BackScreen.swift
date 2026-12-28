/*
 * BackScreen.swift — the screen on the back of the unfolded iPhone Duo: whether it's on, whether
 * it shows, and why not. iOS lends it to an app only while the phone is open, the app is in front
 * and a camera runs, and takes it back when it likes. So it's off until it's switched on, and the
 * camera runs for exactly as long as `isOn` is true.
 *
 * Also what stands there: how large words are (`BackWords`), and a quiz for a friend (`QuizRound`).
 */

import Foundation

extension Hinge {
    /// How the phone is held, for what only works in one of these.
    public enum Pose: Equatable, Sendable {
        /// it has no hinge, or iOS doesn't say
        case none
        case shut, partly, open
    }
}

public struct BackScreen: Equatable, Sendable {
    public enum Trouble: Equatable, Sendable {
        /// it has to be open all the way
        case notOpen
        /// iOS had it and took it back
        case taken
        /// iOS never gave it
        case refused
        /// the app may not use the camera
        case blocked
        /// the camera didn't start, or something else has it
        case camera
    }

    /// How long it waits for iOS before it gives up and lets go of the camera.
    public static let patience: TimeInterval = 8

    /// It's switched on: the camera runs.
    public private(set) var isOn = false
    public private(set) var trouble: Trouble?
    public private(set) var pose = Hinge.Pose.none
    /// iOS says it can be used
    private var isThere = false
    /// since when it's on without showing
    private var waits: Date?

    public init() {}

    /// Somebody opposite can see something.
    public var isShowing: Bool { isOn && isThere }

    public mutating func flip(_ on: Bool, at now: Date = Date()) {
        trouble = nil
        guard on else { off(); return }
        guard pose != .shut else { trouble = .notOpen; return }
        isOn = true
        waits = isThere ? nil : now
    }

    /// The camera has started, which took a moment, or a question from iOS: only now it waits.
    public mutating func runs(_ now: Date = Date()) { if waits != nil { waits = now } }

    /// The phone was opened or folded. Shut, it's over at once.
    public mutating func turns(_ new: Hinge.Pose) {
        let was = pose
        pose = new
        if isOn, new == .shut { off() }
        // it was folded only to be told that it has to be open
        if was != .open, new == .open, trouble == .notOpen { trouble = nil }
    }

    /// iOS gives it or takes it away. For a moment that may be a change of its mind.
    public mutating func available(_ yes: Bool, at now: Date = Date()) {
        guard yes != isThere else { return }
        isThere = yes
        guard isOn else { return }
        waits = yes ? nil : now
        trouble = yes ? nil : pose == .partly ? .notOpen : .taken
    }

    /// Time has passed: nobody sees anything, so the camera needn't run.
    public mutating func passes(_ now: Date = Date()) {
        guard isOn, let waits, now.timeIntervalSince(waits) >= Self.patience else { return }
        let why = trouble ?? (pose == .partly ? .notOpen : .refused)
        off()
        trouble = why
    }

    public mutating func fails(_ why: Trouble) {
        off()
        trouble = why
    }

    /// The page was left, or the app: nothing goes on, and nothing is left to say.
    public mutating func leaves() {
        off()
        isThere = false
        trouble = nil
    }

    private mutating func off() {
        isOn = false
        waits = nil
    }
}

/// Words, and a picture, for someone who stands opposite.
public enum BackWords {
    /// As large as they still fit in a few lines, in points. What's longer gets smaller by itself.
    public static func size(_ text: String) -> Double {
        switch text.count {
        case ...24: 72
        case ...40: 56
        default: 44
        }
    }

    /// Whether a picture fills the screen, a little of it cut off, or stands on it whole.
    public static func fills(_ picture: CGSize, _ screen: CGSize) -> Bool {
        guard picture.width > 0, picture.height > 0, screen.width > 0, screen.height > 0 else { return false }
        let a = picture.width / picture.height, b = screen.width / screen.height
        return min(a, b) / max(a, b) > 0.65
    }

    /// The most a code holds that a phone still reads from another's screen.
    public static let mostInCode = 600
}

/// Once through a quiz with a friend: they answer, you see what's right. What you know yourself
/// isn't touched by it.
public struct QuizRound: Equatable, Sendable {
    public let questions: [QuizQuestion]
    public private(set) var at = 0
    /// The answers to pick from, in the order they're shown; none: it's answered out loud.
    public private(set) var choices: [String] = []
    /// What the friend picked.
    public private(set) var picked: String?
    /// How it went; nil: not answered yet.
    public private(set) var wasRight: Bool?
    public private(set) var asked = 0
    public private(set) var rights = 0

    public init<R: RandomNumberGenerator>(_ questions: [QuizQuestion], using r: inout R) {
        self.questions = questions
        load(using: &r)
    }

    public init(_ questions: [QuizQuestion]) {
        var r = SystemRandomNumberGenerator()
        self.init(questions, using: &r)
    }

    public var question: QuizQuestion? { questions.indices.contains(at) ? questions[at] : nil }
    public var isOver: Bool { at >= questions.count }
    public var isAnswered: Bool { wasRight != nil }
    /// "2 of 8  ·  1 right"
    public var place: String { "\(min(at + 1, questions.count)) of \(questions.count)" + (asked > 0 ? "  ·  \(rights) right" : "") }

    private mutating func load<R: RandomNumberGenerator>(using r: inout R) {
        picked = nil
        wasRight = nil
        choices = question?.choices(using: &r) ?? []
    }

    /// The first tap counts, on whichever screen.
    public mutating func pick(_ choice: String) {
        guard let q = question, !isAnswered, choices.contains(choice) else { return }
        picked = choice
        judge(choice == q.answer)
    }

    /// For what was said out loud.
    public mutating func judge(_ right: Bool) {
        guard question != nil, !isAnswered else { return }
        wasRight = right
        asked += 1
        if right { rights += 1 }
    }

    public mutating func next<R: RandomNumberGenerator>(using r: inout R) {
        guard isAnswered else { return }
        at += 1
        load(using: &r)
    }

    public mutating func next() {
        var r = SystemRandomNumberGenerator()
        next(using: &r)
    }
}
