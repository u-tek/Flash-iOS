/*
 * PCChange.swift — a wish for the app itself: Claude Code on the user's computer changes a copy
 * of its code, the user looks at it here, and only their yes makes a build of it. This is what
 * the phone knows of one, and how a diff is read. pc/wish.go is the other end and decides what
 * may run; nothing here can start a command.
 */

import Foundation

public struct PCChange: Decodable, Equatable, Identifiable, Sendable {
    public enum State: String, Sendable { case working, ready, building, done }

    /// A file it touches.
    public struct Touched: Decodable, Equatable, Identifiable, Sendable {
        public var path: String, added: Int, removed: Int
        public var binary: Bool?
        /// It holds a rule of the app, or how it's built.
        public var care: Bool?
        public var id: String { path }
        public var name: String { path.split(separator: "/").last.map(String.init) ?? path }
        public var folder: String { path.split(separator: "/").dropLast().joined(separator: "/") }
        public var counts: String { binary == true ? "" : [added > 0 ? "+\(added)" : nil, removed > 0 ? "−\(removed)" : nil].compactMap { $0 }.joined(separator: " ") }
    }
    /// What a check said.
    public struct Checked: Decodable, Equatable, Identifiable, Sendable {
        public var name: String, state: String, text: String?
        public var id: String { name }
        public var isGood: Bool { state == "good" }
        public var isSkipped: Bool { state == "skipped" }
    }

    public var id: String
    public var wish: String
    public var asks: [String]
    public var state: State
    public var step: String
    public var title: String
    public var summary: String
    public var files: [Touched]
    public var checks: [Checked]
    public var tree: String
    public var blocked: String
    public var problem: String
    public var errors: [String]
    public var build: String
    public var at: Date
    public var stepAt: Date?
    public var isPushed: Bool
    public var isCompiled: Bool
    public var isBroken: Bool

    enum CodingKeys: String, CodingKey { case id, wish, asks, state, step, title, summary, files, checks, tree, blocked, problem, errors, build, at, stepAt = "step_at", pushed, compiled, broken }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ k: CodingKeys) throws -> String { try c.decodeIfPresent(String.self, forKey: k) ?? "" }
        func yes(_ k: CodingKeys) throws -> Bool { try c.decodeIfPresent(Bool.self, forKey: k) ?? false }
        id = try c.decode(String.self, forKey: .id)
        wish = try text(.wish); step = try text(.step); title = try text(.title); summary = try text(.summary); tree = try text(.tree)
        blocked = try text(.blocked); problem = try text(.problem); build = try text(.build)
        asks = try c.decodeIfPresent([String].self, forKey: .asks) ?? []
        errors = try c.decodeIfPresent([String].self, forKey: .errors) ?? []
        files = try c.decodeIfPresent([Touched].self, forKey: .files) ?? []
        checks = try c.decodeIfPresent([Checked].self, forKey: .checks) ?? []
        state = State(rawValue: try text(.state)) ?? .working
        at = Date(timeIntervalSince1970: try c.decodeIfPresent(Double.self, forKey: .at) ?? 0)
        stepAt = try c.decodeIfPresent(Double.self, forKey: .stepAt).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        isPushed = try !text(.pushed).isEmpty
        isCompiled = try yes(.compiled); isBroken = try yes(.broken)
    }

    public var name: String { title.isEmpty ? wish : title }
    public var isBusy: Bool { state == .working || state == .building }

    /// There's something to say yes to. The computer decides it once more.
    public var canBuild: Bool { state == .ready && blocked.isEmpty && !isBroken && !tree.isEmpty && (isPushed || !files.isEmpty) }

    /// What a yes does, in order. What's been done already isn't done again.
    public enum Act: String, CaseIterable, Sendable {
        case push, compile, release
        public var words: String {
            switch self {
            case .push: return "Push it to main on GitHub, and to Flash-iOS, where it’s built"
            case .compile: return "Start a compile check"
            case .release: return "Then a TestFlight build, if that passes"
            }
        }
    }
    public var acts: [Act] { Act.allCases.filter { $0 == .push ? !isPushed : $0 == .compile ? !isCompiled : true } }
    /// Everything a yes does, for the question that asks for it.
    public var question: String { (acts.map(\.words) + [warning].compactMap { $0 }).joined(separator: "\n") }

    /// What's worth another look before a yes. Nil once it's pushed: then it's in.
    public var warning: String? {
        guard !isPushed else { return nil }
        let found = checks.filter { !$0.isGood && !$0.isSkipped }.map(\.name), close = files.filter { $0.care == true }.map(\.name)
        var out: [String] = []
        if !found.isEmpty { out.append("Something was found by: \(found.joined(separator: ", "))") }
        if !checks.contains(where: \.isGood), found.isEmpty { out.append("Nothing was checked") }
        if !close.isEmpty { out.append("Look closely at: \(close.prefix(6).joined(separator: ", "))\(close.count > 6 ? "…" : "")") }
        return out.isEmpty ? nil : out.joined(separator: "\n")
    }

    /// One word where it's in a list.
    public var line: String {
        switch state {
        case .working, .building: return step.isEmpty ? "Working" : step
        case .done: return build.isEmpty ? "On TestFlight" : "Build \(build) is on TestFlight"
        case .ready:
            if !problem.isEmpty { return problem }
            if files.isEmpty, !isPushed { return "Nothing was changed" }
            return "Ready to look at"
        }
    }
    public var wantsLook: Bool { state == .ready }
}

/// What's on the computer, and every change there.
public struct PCChanges: Decodable, Equatable, Sendable {
    public struct Tools: Decodable, Equatable, Sendable {
        public var missing: [String]?
        public var signIn: [String]?
        public var paid: Bool?
        enum CodingKeys: String, CodingKey { case missing, signIn = "sign_in", paid }

        /// "Not on your computer: Git, Claude Code"
        public var problem: String? {
            if let m = missing, !m.isEmpty { return "Not on your computer: \(m.joined(separator: ", "))" }
            if let s = signIn, !s.isEmpty { return "Not signed in on your computer: \(s.joined(separator: ", "))" }
            return nil
        }
    }
    public var tools: Tools
    public var changes: [PCChange]
    public var busy: String?
}

// MARK: - a diff

/// One file of a diff, as `git diff` writes it.
public struct DiffFile: Equatable, Identifiable, Sendable {
    public struct Line: Equatable, Sendable {
        public enum Kind: Sendable { case same, new, gone, gap }
        public var kind: Kind
        public var text: String
        /// where it is in the file as it is now; for one that's gone, as it was
        public var number: Int
    }
    public var path: String
    public var isNew = false
    public var isGone = false
    public var isBinary = false
    public var lines: [Line] = []
    public var id: String { path }

    /// Every file of it. What it can't read it leaves out.
    public static func read(_ diff: String) -> [DiffFile] {
        var out: [DiffFile] = [], was = 0, now = 0, left = 0, right = 0   // lines the hunk still has, as it was and as it is
        // to Swift "\r\n" is one character, and not the same as "\n"
        for l in diff.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" }).map(String.init) {
            if left > 0 || right > 0 {
                guard !out.isEmpty else { continue }
                let i = out.count - 1
                let text = String(l.unicodeScalars.dropFirst())   // not a whole character: a line can start with an accent for the "+"
                switch l.unicodeScalars.first {
                case "+": out[i].lines.append(Line(kind: .new, text: text, number: now)); now += 1; right -= 1
                case "-": out[i].lines.append(Line(kind: .gone, text: text, number: was)); was += 1; left -= 1
                case "\\": break
                default: out[i].lines.append(Line(kind: .same, text: text, number: now)); was += 1; now += 1; left -= 1; right -= 1
                }
                continue
            }
            if l.hasPrefix("diff --git ") {
                out.append(DiffFile(path: name(l)))
            } else if out.isEmpty {
                continue
            } else if l.hasPrefix("@@ "), let h = hunk(l) {
                let i = out.count - 1
                if !out[i].lines.isEmpty || h.now > 1 { out[i].lines.append(Line(kind: .gap, text: h.about, number: h.now)) }
                (was, left, now, right) = (h.was, h.left, h.now, h.right)
            } else if l.hasPrefix("new file") { out[out.count - 1].isNew = true }
            else if l.hasPrefix("deleted file") { out[out.count - 1].isGone = true }
            else if l.hasPrefix("Binary files ") { out[out.count - 1].isBinary = true }
            else if l.hasPrefix("+++ b/") { out[out.count - 1].path = plain(String(l.dropFirst(6))) }
            else if l.hasPrefix("--- a/"), out[out.count - 1].isGone { out[out.count - 1].path = plain(String(l.dropFirst(6))) }
        }
        return out
    }

    private static func plain(_ s: String) -> String { s.hasSuffix("\t") ? String(s.dropLast()) : s }

    /// "diff --git a/x b/x": both are the same, as nothing is ever renamed.
    private static func name(_ l: String) -> String {
        let both = l.dropFirst("diff --git a/".count)
        guard let r = both.range(of: " b/", options: .backwards) else { return String(both) }
        let half = both.prefix((both.count - 3) / 2)
        return both == half + " b/" + half ? String(half) : String(both[r.upperBound...])
    }

    /// "@@ -12,5 +12,7 @@ func body"
    private static func hunk(_ l: String) -> (was: Int, left: Int, now: Int, right: Int, about: String)? {
        guard let end = l.range(of: " @@", range: l.index(l.startIndex, offsetBy: 2)..<l.endIndex) else { return nil }
        let p = l[..<end.lowerBound].split(separator: " ").dropFirst()
        guard p.count == 2, let a = p.first, let b = p.last, a.hasPrefix("-"), b.hasPrefix("+") else { return nil }
        func two(_ s: Substring) -> (Int, Int)? {
            let n = s.dropFirst().split(separator: ",").map { Int($0) }
            guard let f = n.first, let from = f, from >= 0 else { return nil }
            guard n.count > 1 else { return (from, 1) }
            guard let many = n[1], many >= 0 else { return nil }
            return (from, many)
        }
        guard let x = two(a), let y = two(b) else { return nil }
        return (x.0, x.1, y.0, y.1, l[end.upperBound...].trimmingCharacters(in: .whitespaces))
    }
}

// MARK: - saying it

public enum AppWish {
    /// "I wish the app could play chess": what's wished for, as it was said. Nil when it isn't that.
    public static func read(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count <= 4000, t.range(of: #"(?i)^(oh[, ]+)?(i|we) (really |just )?wish (the|this|that|your|my) app (could|can|would|will|had|has|was|were|did|didn['’]?t|wouldn['’]?t|couldn['’]?t|wasn['’]?t|weren['’]?t|showed|let|also|always|never)\s+\S+\s*\S"#,
                                   options: .regularExpression) != nil else { return nil }
        return t
    }
}
