import XCTest
@testable import HubKit

/// With the real files (LANGUAGE_DATA=folder with zh-words.bin and the others), which aren't in the repository.
final class WordsRealTests: XCTestCase {
    static func study(_ id: String = "zh-Hans", _ file: String = "zh-words.bin") throws -> LanguageStudy {
        guard let folder = ProcessInfo.processInfo.environment["LANGUAGE_DATA"] else { throw XCTSkip("no LANGUAGE_DATA") }
        return LanguageStudy(LanguagePacks.pack(id)!, words: try WordsFile(URL(fileURLWithPath: folder).appendingPathComponent(file)))
    }

    func testCutsALine() throws {
        let s = try Self.study()
        guard let path = ProcessInfo.processInfo.environment["WORDS_LINES"] else { return }
        let lines = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n")
        var out = ""
        let t = Date()
        for l in lines {
            let w = s.seen(String(l))
            for p in w {
                guard p.piece.isWord else { out += p.text + " "; continue }
                let more = p.spoken.isEmpty ? "" : ">" + p.spoken
                out += p.text + (p.piece.isName ? "*" : "") + "[" + p.reading + more + "] "
            }
            out += "\n"
        }
        print("TIME", Date().timeIntervalSince(t), lines.count)
        try out.write(toFile: path + ".out", atomically: true, encoding: .utf8)
    }
}
