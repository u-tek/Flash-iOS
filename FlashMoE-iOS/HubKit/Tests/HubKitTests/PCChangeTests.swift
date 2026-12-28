import XCTest
@testable import HubKit

final class PCChangeTests: XCTestCase {
    private func change(_ json: String) throws -> PCChange { try JSONDecoder().decode(PCChange.self, from: Data(json.utf8)) }

    func testOneThatIsReady() throws {
        let c = try change(#"""
        {"id":"ab12cd34-0000","wish":"A clock on Home","asks":["Bigger"],"state":"ready","step":"","step_at":1766900000,"title":"Home shows a clock","summary":"It's over the ask box.",
         "files":[{"path":"FlashMoE-iOS/Hub/Views/HomeView.swift","added":12,"removed":3},{"path":"FlashMoE-iOS/project.yml","added":1,"removed":0,"care":true},{"path":"a.png","added":0,"removed":0,"binary":true}],
         "checks":[{"name":"App code","state":"good"},{"name":"HubKit's tests","state":"skipped","text":"Swift isn't on your computer."}],
         "tree":"abc","blocked":"","problem":"","errors":[],"build":"","at":1766900000,"base":"x","session":"y","begun":true,"pushed":"","compiled":false,"broken":false,"compile":0,"release":0}
        """#)
        XCTAssertTrue(c.canBuild)
        XCTAssertEqual(c.line, "Ready to look at")
        XCTAssertEqual(c.name, "Home shows a clock")
        XCTAssertEqual(c.files.map(\.counts), ["+12 −3", "+1", ""])
        XCTAssertEqual(c.files[0].name, "HomeView.swift")
        XCTAssertEqual(c.files[0].folder, "FlashMoE-iOS/Hub/Views")
        XCTAssertEqual(c.acts, [.push, .compile, .release])
        XCTAssertEqual(c.question, "Push it to main on GitHub, and to Flash-iOS, where it’s built\nStart a compile check\nThen a TestFlight build, if that passes\nLook closely at: project.yml")
    }

    func testWhatCannotBeBuilt() throws {
        func can(_ more: String) throws -> Bool { try change(#"{"id":"a","state":"ready","tree":"t","files":[{"path":"x","added":1,"removed":0}]\#(more)}"#).canBuild }
        XCTAssertTrue(try can(""))
        XCTAssertFalse(try can(#","blocked":"It has a key in it.""#))
        XCTAssertFalse(try can(#","broken":true"#))
        XCTAssertFalse(try change(#"{"id":"a","state":"ready","tree":"t","files":[]}"#).canBuild)
        XCTAssertFalse(try change(#"{"id":"a","state":"ready","files":[{"path":"x","added":1,"removed":0}]}"#).canBuild)
        XCTAssertFalse(try change(#"{"id":"a","state":"working","tree":"t","files":[{"path":"x","added":1,"removed":0}]}"#).canBuild)
        XCTAssertEqual(try change(#"{"id":"a","state":"ready"}"#).line, "Nothing was changed")
        // something a newer one says
        XCTAssertEqual(try change(#"{"id":"a","state":"dreaming"}"#).state, .working)
    }

    func testAYesDoesOnlyWhatIsLeft() throws {
        let c = try change(#"{"id":"a","state":"ready","tree":"t","pushed":"0123","compiled":true,"problem":"The TestFlight build failed."}"#)
        XCTAssertTrue(c.canBuild)
        XCTAssertEqual(c.acts, [.release])
        XCTAssertEqual(c.question, "Then a TestFlight build, if that passes")
        XCTAssertEqual(c.line, "The TestFlight build failed.")
        XCTAssertEqual(try change(#"{"id":"a","state":"done","build":"1077"}"#).line, "Build 1077 is on TestFlight")
    }

    func testWhatAYesIsToldFirst() throws {
        func warning(_ checks: String, _ more: String = "") throws -> String? {
            try change(#"{"id":"a","state":"ready","tree":"t","files":[{"path":"a/x.swift","added":1,"removed":0}],"checks":[\#(checks)]\#(more)}"#).warning
        }
        let good = #"{"name":"App code","state":"good"}"#, look = #"{"name":"The PC app","state":"look","text":"FAIL"}"#, skipped = #"{"name":"HubKit's tests","state":"skipped"}"#
        XCTAssertNil(try warning(good))
        XCTAssertNil(try warning(good + "," + skipped))
        XCTAssertEqual(try warning(good + "," + look), "Something was found by: The PC app")
        XCTAssertEqual(try warning(skipped), "Nothing was checked")
        XCTAssertEqual(try warning(""), "Nothing was checked")
        // it's in already: only the build is left
        XCTAssertNil(try warning(look, #","pushed":"0123""#))
    }

    func testWhatIsMissingThere() throws {
        func problem(_ t: String) throws -> String? { try JSONDecoder().decode(PCChanges.self, from: Data(#"{"tools":\#(t),"busy":"","changes":[]}"#.utf8)).tools.problem }
        XCTAssertNil(try problem(#"{"missing":[],"sign_in":[],"paid":false}"#))
        XCTAssertEqual(try problem(#"{"missing":["Git","Claude Code"],"sign_in":[],"paid":false}"#), "Not on your computer: Git, Claude Code")
        XCTAssertEqual(try problem(#"{"missing":[],"sign_in":["GitHub CLI"],"paid":false}"#), "Not signed in on your computer: GitHub CLI")
    }

    func testReadingADiff() {
        let all = DiffFile.read("""
        diff --git a/Hub/A b/B.swift b/Hub/A b/B.swift
        index 111..222 100644
        --- a/Hub/A b/B.swift
        +++ b/Hub/A b/B.swift
        @@ -10,4 +10,5 @@ struct A {
             one
        -    two
        +    Two
        +--- a line that looks like a head
             three
         
        @@ -40 +41 @@
        -diff --git a/x b/x
        +after
        \\ No newline at end of file
        diff --git a/new.txt b/new.txt
        new file mode 100644
        index 000..333
        --- /dev/null
        +++ b/new.txt
        @@ -0,0 +1,2 @@
        +a
        +b
        diff --git a/gone.txt b/gone.txt
        deleted file mode 100644
        --- a/gone.txt
        +++ /dev/null
        @@ -1 +0,0 @@
        -a
        diff --git a/p.png b/p.png
        index 1..2 100644
        Binary files a/p.png and b/p.png differ

        """)
        XCTAssertEqual(all.map(\.path), ["Hub/A b/B.swift", "new.txt", "gone.txt", "p.png"])
        XCTAssertEqual(all[0].lines.map(\.kind), [.gap, .same, .gone, .new, .new, .same, .same, .gap, .gone, .new])
        XCTAssertEqual(all[0].lines.map(\.number), [10, 10, 11, 11, 12, 13, 14, 41, 40, 41])
        XCTAssertEqual(all[0].lines[0].text, "struct A {")
        XCTAssertEqual(all[0].lines[4].text, "--- a line that looks like a head")
        XCTAssertEqual(all[0].lines[8].text, "diff --git a/x b/x")
        XCTAssertTrue(all[1].isNew)
        XCTAssertEqual(all[1].lines.map(\.text), ["a", "b"])
        XCTAssertTrue(all[2].isGone)
        XCTAssertTrue(all[3].isBinary)
        // a file with Windows' line ends doesn't swallow the ones after it, and an accent on its own is a line like others
        let two = DiffFile.read("diff --git a/w b/w\n--- a/w\n+++ b/w\n@@ -1,2 +1,3 @@\n one\r\n-two\r\n+Two\r\n+\u{301}\r\ndiff --git a/n b/n\n+++ b/n\n@@ -0,0 +1 @@\n+after\n")
        XCTAssertEqual(two.map(\.path), ["w", "n"])
        XCTAssertEqual(two[0].lines.map(\.text), ["one", "two", "Two", "\u{301}"])
        XCTAssertEqual(two[0].lines.map(\.kind), [.same, .gone, .new, .new])
        XCTAssertEqual(two[1].lines.map(\.text), ["after"])
        XCTAssertTrue(DiffFile.read("").isEmpty)
        XCTAssertTrue(DiffFile.read("@@ -1 +1 @@\n+x").isEmpty)
        XCTAssertEqual(DiffFile.read("diff --git a/x b/x\n@@ -a,b +c @@\n+x").first?.lines, [])
    }

    func testSayingAWish() {
        for s in ["I wish the app could play chess with me", "i wish this app had a sleep timer.", "Oh, I really wish the app would read my letters aloud", "I wish the app didn’t ask twice"] {
            XCTAssertEqual(AppWish.read(" \(s)\n"), s)
        }
        for s in ["I wish the weather was better", "I wish you could sing", "The app could be faster", "I wish the app", "I wish the app could", "Write a story: I wish the app could talk"] { XCTAssertNil(AppWish.read(s), s) }
        XCTAssertEqual(AppSpeech().read("I wish the app could play chess with me, and keep the score?")?.steps, [.wish("I wish the app could play chess with me, and keep the score?")])
        XCTAssertFalse(AppStep.wish("x").repeats)
        XCTAssertFalse(AppStep.wish("x").isForPages)
    }

    func testOpeningThem() {
        XCTAssertEqual(AppSpeech().read("open my changes")?.steps, [.open(.changes)])
        XCTAssertEqual(AppSpeech().read("show me the changes to the app")?.steps, [.open(.changes)])
        XCTAssertEqual(AppSpeech().read("open videos")?.steps, [.open(.videos)])
    }
}
