// Night — the decisions behind long unattended work on the phone: when it has to wait,
// which model to give it, and how long it will take. No clocks or sensors in here, so it
// can be tested.

import Foundation

/// The phone's condition, as far as long work cares.
public struct PhoneState: Hashable, Sendable {
    public enum Heat: Int, Comparable, Sendable {
        case cool, warm, hot, critical
        public static func < (a: Heat, b: Heat) -> Bool { a.rawValue < b.rawValue }
    }
    public var heat: Heat
    public var charging: Bool
    /// 0...1, or nil when unknown.
    public var battery: Double?
    public var lowPower: Bool
    public init(heat: Heat = .cool, charging: Bool = true, battery: Double? = nil, lowPower: Bool = false) {
        self.heat = heat; self.charging = charging; self.battery = battery; self.lowPower = lowPower
    }
}

public enum NightRules {
    public enum Wait: String, Codable, Sendable { case tooHot, unplugged, lowBattery, offline }

    /// Why work on the phone should wait now, or nil to go on. `waiting`: what it's
    /// already waiting for and for how long, so it doesn't start and stop around a limit.
    /// `overnight`: the user left it to run and isn't watching the battery.
    public static func wait(_ s: PhoneState, overnight: Bool, waiting: Wait? = nil, waited: Double = 0) -> Wait? {
        // a phone on a charger can stay warm all night, so after a hot spell it gets a
        // few minutes' rest rather than having to turn cold
        if s.heat >= .hot || (waiting == .tooHot && s.heat == .warm && waited < 180) { return .tooHot }
        if s.charging { return nil }
        let level = s.battery ?? 1
        if overnight { return level < (waiting == .unplugged ? 0.6 : 0.5) || s.lowPower ? .unplugged : nil }
        return level < (waiting == .lowBattery ? 0.15 : 0.1) ? .lowBattery : nil
    }

    /// Whether to spend battery on work nobody asked for yet (reading ahead, answering
    /// follow-ups before they're tapped).
    public static func canWorkAhead(_ s: PhoneState) -> Bool {
        guard s.heat == .cool, !s.lowPower else { return false }
        return s.charging || (s.battery ?? 0) > 0.4
    }

    /// Whether an error means "no connection" rather than "this step can't be done".
    public static func isOffline(_ error: Error) -> Bool {
        let e = error as NSError
        guard e.domain == NSURLErrorDomain else { return false }
        // not connected, lost, no DNS, roaming off, data not allowed
        return [-1009, -1005, -1003, -1018, -1020].contains(e.code)
    }
}

/// How fast a model reads a prompt and writes, tokens a second.
public struct ModelPace: Hashable, Sendable {
    public var reads: Double
    public var writes: Double
    public init(reads: Double, writes: Double) { self.reads = reads; self.writes = writes }

    /// From its writing speed. Models held in memory read a prompt in big batches; the
    /// ones streamed from storage read it about as fast as they write.
    public init(writes: Double, streamed: Bool) { self.init(reads: writes * (streamed ? 1 : 8), writes: writes) }
}

extension ResearchBudget {
    /// Seconds the model needs for all of it, at most (most runs find fewer pages).
    public func seconds(at pace: ModelPace) -> Double {
        guard pace.reads > 0, pace.writes > 0 else { return .infinity }
        let takes = Double(topics * pagesPerSearch * partsPerPage + (rounds - 1) * 2 * pagesPerSearch * partsPerPage)
        // about four characters a token, plus the instructions; a few short lines back
        let take = (Double(partCharacters) / 4 + 220) / pace.reads + Double(claimsPerPart) * 28 / pace.writes
        let write = 900 / pace.reads + 260 / pace.writes
        let plan = 180 / pace.reads + 150 / pace.writes
        return takes * take + Double(topics + 1) * write + Double(rounds) * plan
    }
}

extension ResearchBudget {
    /// Tokens a cloud model reads and writes for all of it, at most.
    public var usage: Usage {
        let takes = topics * pagesPerSearch * partsPerPage + (rounds - 1) * 2 * pagesPerSearch * partsPerPage
        return Usage(inputTokens: takes * (partCharacters / 4 + 220) + (topics + 1) * 900 + rounds * 180,
                     outputTokens: takes * claimsPerPart * 28 + (topics + 1) * 260 + rounds * 150)
    }
}

public enum NightPlan {
    public struct Candidate: Hashable, Sendable {
        public var name: String
        public var pace: ModelPace
        /// Billions of parameters: a stand-in for how good it is.
        public var size: Double
        public var fits: Bool
        public init(name: String, pace: ModelPace, size: Double, fits: Bool = true) {
            self.name = name; self.pace = pace; self.size = size; self.fits = fits
        }
    }

    public struct Choice: Hashable, Sendable {
        public var name: String
        public var budget: ResearchBudget
        public var seconds: Double
    }

    /// The best model that gets through a proper run in the time there is; failing that,
    /// the best that gets through a small one; failing that, the quickest.
    public static func pick(_ all: [Candidate], hours: Double, budgets: [ResearchBudget] = [.night, .slowNight]) -> Choice? {
        let c = all.filter { $0.fits && $0.pace.writes > 0 }.sorted { ($0.size, $0.pace.writes) > ($1.size, $1.pace.writes) }
        for budget in budgets {
            if let m = c.first(where: { budget.seconds(at: $0.pace) <= hours * 3600 }) {
                return Choice(name: m.name, budget: budget, seconds: budget.seconds(at: m.pace))
            }
        }
        guard let q = c.min(by: { ResearchBudget.slowNight.seconds(at: $0.pace) < ResearchBudget.slowNight.seconds(at: $1.pace) }) else { return nil }
        return Choice(name: q.name, budget: .slowNight, seconds: ResearchBudget.slowNight.seconds(at: q.pace))
    }

    /// "about 3 hours", "about 40 minutes".
    public static func about(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "a long time" }
        let m = seconds / 60
        if m < 1.5 { return "about a minute" }
        if m < 55 { return "about \(m < 10 ? Int(m.rounded()) : Int((m / 5).rounded()) * 5) minutes" }
        let h = (m / 30).rounded() / 2
        return h == 1 ? "about an hour" : "about \(h == h.rounded() ? "\(Int(h))" : String(format: "%.1f", h)) hours"
    }

    /// Seconds still to go, from how long the part done took. Nil too early to say.
    public static func remaining(progress: Double, seconds: Double) -> Double? {
        guard progress > 0.04, progress < 1, seconds > 20 else { return nil }
        return seconds / progress * (1 - progress)
    }
}
