import XCTest
@testable import HubKit

final class SentLogTests: XCTestCase {
    private var dir: URL!
    private var log: SentLog!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("sent-\(UUID().uuidString)", isDirectory: true)
        log = SentLog()
        log.open(dir)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    /// Everything the log wrote, as bytes.
    private func written() -> String {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined()
    }

    private func send(_ text: String, _ kind: SentKind = .search, to host: String = "html.duckduckgo.com", date: Date = Date()) {
        try? log.leaves(kind, to: host, date: date) { [SentPart(.you, text)] }
    }

    func testAnEntryIsKeptWordForWord() async throws {
        let chat = UUID(), words = "Tea in Kyoto,\n\twith “quotes”, émoji 🍵 and 日本語."
        try SentFrom.$now.withValue(SentFrom(chat: chat, page: "Kyoto")) {
            try log.leaves(.model, to: "api.anthropic.com") { [SentPart(.instructions, "Be brief."), SentPart(.you, words)] }
        }
        let all = await log.entries(), e = try XCTUnwrap(all.first)
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(e.name, "Claude"); XCTAssertEqual(e.host, "api.anthropic.com"); XCTAssertEqual(e.place, .cloud)
        XCTAssertEqual(e.kind, .model); XCTAssertEqual(e.chat, chat); XCTAssertEqual(e.from, "Kyoto")
        XCTAssertEqual(e.line, "Tea in Kyoto, with “quotes”, émoji 🍵 and 日本語.")
        let said = await log.words(of: e)
        XCTAssertEqual(said, [SentPart(.instructions, "Be brief."), SentPart(.you, words)])
    }

    func testNewestFirstAndAcrossARestart() async throws {
        send("one"); send("two")
        _ = await log.entries()
        let again = SentLog()
        again.open(dir)
        try again.leaves(.search, to: "html.duckduckgo.com") { [SentPart(.you, "three")] }
        let all = await again.entries()
        XCTAssertEqual(all.map(\.line), ["three", "two", "one"])
        for e in all { let w = await again.words(of: e); XCTAssertEqual(w.map(\.text), [e.line]) }
    }

    /// A chat sends everything again with every message.
    func testWordsSentAgainArentWrittenAgain() async throws {
        let long = String(repeating: "The quick brown fox. ", count: 2000)
        for i in 1...20 { try log.leaves(.model, to: "api.openai.com") { [SentPart(.instructions, long), SentPart(.you, "message \(i)")] } }
        let all = await log.entries()
        XCTAssertEqual(all.count, 20)
        XCTAssertLessThan(written().utf8.count, long.utf8.count * 2)
        let first = await log.words(of: all[0]), last = await log.words(of: all[19])
        XCTAssertEqual(first.map(\.text), [long, "message 20"]); XCTAssertEqual(last.map(\.text), [long, "message 1"])
    }

    func testSearch() async throws {
        send("Trains to Zürich"); send("Rice recipes")
        try SentFrom.$now.withValue(SentFrom(chat: UUID(), page: "Holiday")) { try log.leaves(.weather, to: "api.open-meteo.com") { [SentPart(.you, "Bern")] } }
        let all = await log.entries()
        func found(_ q: String) async -> [String] { let ids = Set(await log.search(q)); return all.filter { ids.contains($0.id) }.map(\.line) }
        let a = await found("zurich train"), b = await found("holiday"), c = await found("open-meteo bern"), d = await found("nothing like it"), e = await found("duckduckgo"), f = await found("  ")
        XCTAssertEqual(a, ["Trains to Zürich"]); XCTAssertEqual(b, ["Bern"]); XCTAssertEqual(c, ["Bern"]); XCTAssertEqual(d, [])
        XCTAssertEqual(e.count, 2); XCTAssertEqual(f, [])
    }

    func testOldOnesGo() async throws {
        let now = Date(), days = { (n: Double) in now.addingTimeInterval(-n * 86_400) }
        send("long ago", date: days(40)); send("last week", date: days(7)); send("today", date: now)
        let all = await log.entries()
        XCTAssertEqual(all.map(\.line), ["today", "last week"])
    }

    func testNoMoreThanItsSize() async throws {
        var l = SentLog.Limits()
        l.bytes = 60_000; l.file = 10_000
        log.open(dir, limits: l)
        for i in 0..<40 { send("\(i) " + String(repeating: UUID().uuidString, count: 100)) }   // 144 KB of words
        _ = await log.entries()
        XCTAssertLessThan(written().utf8.count, 60_000 + 15_000)   // the app stays open, and it's all the same day
        log.open(dir, limits: l)
        let all = await log.entries(), size = written().utf8.count
        XCTAssertLessThan(size, 60_000); XCTAssertGreaterThan(all.count, 5); XCTAssertTrue(all[0].line.hasPrefix("39 "))
        for e in all { let w = await log.words(of: e); XCTAssertEqual(w.first?.text.count, (e.line.split(separator: " ")[0].count) + 1 + 3600) }
    }

    func testAVeryLongMessageIsCutAndSaysSo() async throws {
        var l = SentLog.Limits()
        l.part = 1000
        log.open(dir, limits: l)
        send(String(repeating: "a", count: 5000))
        let all = await log.entries(), w = await log.words(of: all[0])
        XCTAssertTrue(w[0].text.hasSuffix("a\n[+ 4 KB]"))
    }

    func testClear() async {
        send("one")
        await log.clear()
        let none = await log.entries()
        XCTAssertEqual(none, []); XCTAssertEqual(written(), "")
        send("two")
        let one = await log.entries(), w = await log.words(of: one[0])
        XCTAssertEqual(w.map(\.text), ["two"])
    }

    func testALineCutOffHalfwayIsSkipped() async throws {
        send("one"); send("two")
        _ = await log.entries()
        let list = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first { $0.pathExtension == "list" })
        var d = try Data(contentsOf: list)
        d.removeLast(20)
        try d.write(to: list)
        let left = await log.entries()
        XCTAssertEqual(left.map(\.line), ["one"])
    }

    /// The log can't be written: what's sent goes all the same.
    func testNothingStopsWhenItCantBeWritten() async throws {
        let blocked = dir.appendingPathComponent("a file")
        _ = await log.entries()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: blocked)
        log.open(blocked)   // a file where the folder should be
        XCTAssertNoThrow(try log.leaves(.search, to: "example.com") { [SentPart(.you, "hello")] })
        let none = await log.entries()
        XCTAssertEqual(none, [])
        let closed = SentLog()   // never opened
        XCTAssertNoThrow(try closed.leaves(.search, to: "example.com") { [SentPart(.you, "hello")] })
    }

    // MARK: keys

    func testKeysAreNeverWritten() async throws {
        let keys = ["sk-ant-api03-Zz9Yy8Xx7Ww6Vv5Uu4", "AIzaSyA1234567890abcdefghijklmn", "ghp_0123456789abcdefghijABCDEF", "plainsecret-with-no-shape", "BSA-odd-header-key",
                    "eyJhbGciOiJIUzI1.eyJzdWIiOiIxMjM0.c2lnbmF0dXJl", "tvly-dev-a1b2c3d4e5f6g7h8", "hunter2hunter2"]
        let secrets = SentWords.secrets(in: ["Authorization": "Bearer plainsecret-with-no-shape", "X-Subscription-Token": "BSA-odd-header-key", "Content-Type": "application/json", "User-Agent": "weather-client/1.0"])
        XCTAssertEqual(Set(secrets), ["plainsecret-with-no-shape", "BSA-odd-header-key"])
        let json = """
        {"model":"m","api_key":"hunter2hunter2","messages":[{"role":"user","content":"My key is \(keys[0]) and Authorization: Bearer \(keys[5]) ok?"},
        {"role":"assistant","tool_calls":[{"id":"1","type":"function","function":{"name":"login","arguments":"{\\"password\\":\\"hunter2hunter2\\",\\"site\\":\\"example\\"}"}}]}],
        "metadata":{"token":"\(keys[2])","note":"\(keys[6]) plainsecret-with-no-shape"}}
        """
        let form = "q=tea&key=hunter2hunter2&other=BSA-odd-header-key"
        let address = "https://user:hunter2hunter2@api.example.com/v1/find?q=tea&key=\(keys[1])&access_token=hunter2hunter2&s=BSA-odd-header-key#a"
        let b = "--b1", multi = "\(b)\r\nContent-Disposition: form-data; name=\"api_key\"\r\n\r\nhunter2hunter2\r\n\(b)\r\nContent-Disposition: form-data; name=\"prompt\"\r\n\r\nA cat, \(keys[2])\r\n\(b)--\r\n"
        try log.leaves(.model, to: "api.example.com") {
            [SentPart(.address, SentWords.address(address, secrets: secrets))]
                + SentWords.parts(of: Data(json.utf8), type: "application/json", secrets: secrets)
                + SentWords.parts(of: Data(form.utf8), type: "application/x-www-form-urlencoded", secrets: secrets)
                + SentWords.parts(of: Data(multi.utf8), type: "multipart/form-data; boundary=b1", secrets: secrets)
                + SentWords.parts(of: Data("-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNz\n-----END OPENSSH PRIVATE KEY-----\nhello".utf8), secrets: secrets)
        }
        let all = await log.entries(), said = await log.words(of: all[0]).map(\.text).joined(separator: "\n"), file = written()
        XCTAssertFalse(file.isEmpty)
        for k in keys + ["b3BlbnNz"] { XCTAssertFalse(file.contains(k), k) }
        for w in ["My key is ••• and", "\"site\":\"example\"", "q=tea", "A cat, •••", "hello"] { XCTAssertTrue(said.contains(w), "\(w) in \(said)") }
    }

    func testWordsThatOnlyLookALittleLikeKeysStay() {
        for s in ["A key-value-store-implementation", "sk-learn is a library", "the task-force-of-many-people", "hf-transformers-documentation", "max_tokens: 4000"] {
            XCTAssertEqual(SentWords.clean(s, []), s)
        }
    }

    // MARK: what a request said

    func testOpenAIStyle() {
        let picture = Data(repeating: 7, count: 3000).base64EncodedString()
        let j = """
        {"model":"gpt","stream":true,"tools":[{"type":"function","function":{"name":"web_search"}}],"messages":[{"role":"system","content":"Be kind."},
        {"role":"user","content":[{"type":"image_url","image_url":{"url":"data:image/jpeg;base64,\(picture)"}},{"type":"text","text":"What is it?"}]},
        {"role":"assistant","content":null,"tool_calls":[{"id":"a","type":"function","function":{"name":"web_search","arguments":"{\\"query\\":\\"fox\\"}"}}]},
        {"role":"tool","tool_call_id":"a","content":"A fox."},{"role":"user","content":"Thanks"}]}
        """
        let p = SentWords.parts(of: Data(j.utf8), type: "application/json", files: [3000: "Fox.jpg"])
        XCTAssertEqual(p.map(\.kind), [.instructions, .you, .you, .call, .result, .you, .tools, .settings])
        XCTAssertEqual(p.prefix(6).map(\.text), ["Be kind.", "[Fox.jpg, 3 KB]", "What is it?", #"web_search {"query":"fox"}"#, "A fox.", "Thanks"])
        XCTAssertEqual(p[7].text, "model: gpt\nstream: true")
        XCTAssertEqual(SentWords.line(p), "Thanks")
        XCTAssertFalse(p.contains { $0.text.contains(picture.prefix(40)) })
    }

    func testAnthropicStyle() {
        let j = """
        {"model":"claude","max_tokens":10,"system":[{"type":"text","text":"Rules","cache_control":{"type":"ephemeral"}}],"messages":[
        {"role":"user","content":[{"type":"document","title":"Lease.pdf","source":{"type":"base64","media_type":"application/pdf","data":"JVBERi0="}},{"type":"text","text":"Read it"}]},
        {"role":"assistant","content":[{"type":"thinking","thinking":"Hm","signature":"c2ln"},{"type":"tool_use","id":"x","name":"read","input":{"page":2}}]},
        {"role":"user","content":[{"type":"tool_result","tool_use_id":"x","content":[{"type":"text","text":"Page two"}]}]}]}
        """
        let p = SentWords.parts(of: Data(j.utf8))
        XCTAssertEqual(p.map(\.text), ["Rules", "[Lease.pdf, 5 bytes]", "Read it", "Hm", "[4 bytes]", #"read {"page":2}"#, "Page two", "max_tokens: 10\nmodel: claude"])
        XCTAssertEqual(p.map(\.kind), [.instructions, .you, .you, .thinking, .thinking, .call, .result, .settings])
        XCTAssertEqual(SentWords.line(p), "Read it")
    }

    func testGeminiStyle() {
        let j = """
        {"systemInstruction":{"parts":[{"text":"Rules"}]},"contents":[{"role":"user","parts":[{"inlineData":{"mimeType":"image/png","data":"AQID"}},{"text":"What?"}]},
        {"role":"model","parts":[{"functionCall":{"name":"look","args":{"q":"a"}}}]},{"role":"user","parts":[{"functionResponse":{"name":"look","response":{"result":"b"}}}]}],"generationConfig":{"temperature":1}}
        """
        let p = SentWords.parts(of: Data(j.utf8))
        XCTAssertEqual(p.map(\.text), ["Rules", "[Picture, 3 bytes]", "What?", #"look {"q":"a"}"#, #"{"result":"b"}"#, #"generationConfig: {"temperature":1}"#])
    }

    func testResponsesStyle() {
        let j = """
        {"model":"gpt","instructions":"Rules","input":[{"role":"user","content":[{"type":"input_text","text":"Hi"},{"type":"input_image","image_url":"data:image/png;base64,AQID"}]},
        {"type":"function_call","name":"look","arguments":"{\\"q\\":1}","call_id":"c"},{"type":"function_call_output","call_id":"c","output":"found"}]}
        """
        let p = SentWords.parts(of: Data(j.utf8))
        XCTAssertEqual(p.map(\.text), ["Rules", "Hi", "[Picture, 3 bytes]", #"look {"q":1}"#, "found", "model: gpt"])
    }

    func testAJobForThePC() throws {
        let body = Data(#"{"messages":[{"role":"system","content":"You are Mia."},{"role":"user","content":"Hello"}],"max_tokens":50}"#.utf8)
        let photo = PCMail.Photo(prompt: "{scene}, soft light", fallback: "at home", face: Data(repeating: 1, count: 2000), seed: 1)
        let p = SentWords.parts(of: try PCMail.job(id: "1", chat: "c", companion: nil, request: body, lively: true, photo: photo, then: nil))
        XCTAssertEqual(p.prefix(2).map(\.text), ["You are Mia.", "Hello"])
        XCTAssertTrue(p[2].text.contains("soft light")); XCTAssertTrue(p[2].text.contains("[File, 2 KB]"))
    }

    func testPicturesSearchesAndCalls() {
        XCTAssertEqual(SentWords.parts(of: Data(#"{"model":"i","prompt":"A cat"}"#.utf8)), [SentPart(.you, "A cat"), SentPart(.settings, "model: i")])
        XCTAssertEqual(SentWords.parts(of: Data("q=tea%20in+Kyoto&kl=wt-wt".utf8), type: "application/x-www-form-urlencoded"), [SentPart(.you, "tea in Kyoto"), SentPart(.settings, "kl: wt-wt")])
        let b = "--hub-1", head = "\(b)\r\nContent-Disposition: form-data; name=\"prompt\"\r\n\r\nMake it blue\r\n\(b)\r\nContent-Disposition: form-data; name=\"image[]\"; filename=\"image0.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n"
        var d = Data(head.utf8)
        d.append(Data(repeating: 0xFF, count: 4000)); d.append(Data("\r\n\(b)--\r\n".utf8))
        XCTAssertEqual(SentWords.parts(of: d, type: "multipart/form-data; boundary=hub-1"), [SentPart(.you, "Make it blue"), SentPart(.you, "[image0.jpg, 4 KB]")])
        XCTAssertEqual(SentWords.parts(of: Data(#"{"jsonrpc":"2.0","method":"tools/call","params":{"name":"find"}}"#.utf8)), [SentPart(.text, "jsonrpc: 2.0\nmethod: tools/call\nparams: {\"name\":\"find\"}")])
        XCTAssertEqual(SentWords.parts(of: Data([0xFF, 0xFE, 0x00])), [SentPart(.text, "[3 bytes]")])
        XCTAssertEqual(SentWords.parts(of: Data()), [])
    }

    func testLineForAnAddress() {
        XCTAssertEqual(SentWords.line([SentPart(.address, "GET https://api.search.brave.com/res/v1/web/search?q=tea in Kyoto&count=6")]), "tea in Kyoto")
        XCTAssertEqual(SentWords.line([SentPart(.address, "GET https://example.com/a/b")]), "example.com/a/b")
        XCTAssertEqual(SentWords.line([SentPart(.address, "GET https://example.com/")]), "example.com")
        XCTAssertEqual(SentWords.line([SentPart(.you, String(repeating: "a", count: 200))]).count, 141)
        XCTAssertEqual(SentWords.line([]), "")
    }

    // MARK: where it went

    func testPlacesAndNames() {
        log.own(["100.90.1.2"])
        log.call("api.example.com", "My service")
        XCTAssertEqual(log.place(of: "100.90.1.2"), .pc); XCTAssertEqual(log.place(of: "100.90.1.3"), .near)
        XCTAssertEqual(log.place(of: "192.168.1.5"), .near); XCTAssertEqual(log.place(of: "pc.local"), .near)
        XCTAssertEqual(log.place(of: "api.openai.com"), .cloud); XCTAssertEqual(log.place(of: "8.8.8.8"), .cloud); XCTAssertEqual(log.place(of: "172.32.0.1"), .cloud)
        for h in ["localhost", "127.0.0.1", "::1", "[::1]"] { XCTAssertEqual(log.place(of: h), .phone, h) }
        XCTAssertEqual(log.place(of: ""), .cloud, "a message or a shortcut isn't on the user's network")
        XCTAssertEqual(log.name(of: "API.example.com"), "My service"); XCTAssertEqual(log.name(of: "html.duckduckgo.com"), "DuckDuckGo")
        XCTAssertEqual(log.name(of: "geocoding-api.open-meteo.com"), "Open-Meteo"); XCTAssertEqual(log.name(of: "www.bbc.co.uk"), "bbc.co.uk")
    }

    func testThePhoneItselfIsNowhere() async throws {
        try log.leaves(.model, to: "127.0.0.1") { [SentPart(.you, "hello")] }
        let none = await log.entries()
        XCTAssertEqual(none, [])
    }

    func testThePageOnScreenWhenNothingElseSays() async throws {
        log.show("Journal")
        send("a")
        try SentFrom.$now.withValue(SentFrom(page: "Compare")) { try log.leaves(.model, to: "x.com") { [SentPart(.you, "b")] } }
        try SentFrom.$now.withValue(SentFrom(chat: UUID())) { try log.leaves(.model, to: "x.com") { [SentPart(.you, "c")] } }
        let all = await log.entries()
        XCTAssertEqual(all.map(\.from), ["", "Compare", "Journal"])
    }

    func testWhatsBehindTheJournalsLock() async throws {
        send("Trains to Bern")
        try SentFrom.$now.withValue(SentFrom(page: "Journal", isShut: true)) { try log.leaves(.model, to: "100.90.1.2") { [SentPart(.you, "Dear diary, Bern was lovely")] } }
        let all = await log.entries()
        XCTAssertEqual(all.map(\.isShut), [true, false]); XCTAssertEqual(all.map(\.from), ["Journal", ""])
        XCTAssertFalse(written().contains("diary"), "not even in the files the rest is in")
        let w = await log.words(of: all[0]), every = await log.search("bern"), open = await log.search("bern", all: false)
        XCTAssertEqual(w.map(\.text), ["Dear diary, Bern was lovely"]); XCTAssertEqual(every.count, 2); XCTAssertEqual(open, [all[1].id])
        await log.clear()
        let none = await log.entries()
        XCTAssertEqual(none, [])
    }

    func testWhatHealthSaysIsntKept() async throws {
        let from = SentFrom(page: "Journal", isShut: true, hides: ["7.2 h sleep, 8,400 steps"])
        try SentFrom.$now.withValue(from) { try log.leaves(.model, to: "100.90.1.2") { [SentPart(.you, "Sunday (7.2 h sleep, 8,400 steps): a walk")] } }
        let all = await log.entries(), e = try XCTUnwrap(all.first), w = await log.words(of: e)
        XCTAssertEqual(w.map(\.text), ["Sunday (•••): a walk"])
        XCTAssertFalse(e.line.contains("8,400"))
    }

    func testKeysAreStruckOutOfWhateverIsNoted() async throws {
        let key = "sk-ant-api03-" + String(repeating: "a1B2", count: 8)
        try log.leaves(.computer, to: "pc.local") { SentWords.command("export KEY=\(key); run", input: Data("token \(key)".utf8)) }
        let all = await log.entries(), w = await log.words(of: all[0])
        XCTAssertEqual(w.map(\.text), ["export KEY=•••; run", "token •••"]); XCTAssertFalse(written().contains("a1B2")); XCTAssertFalse(all[0].line.contains("a1B2"))
    }

    func testDays() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        func at(_ t: Double) -> SentEntry { SentEntry(id: UUID(), date: Date(timeIntervalSince1970: t), name: "", host: "", place: .cloud, kind: .other, from: "", line: "", pieces: []) }
        let days = SentDay.split([at(200_000), at(180_000), at(100_000), at(5)], calendar: utc)
        XCTAssertEqual(days.map(\.entries.count), [2, 1, 1]); XCTAssertEqual(days.map(\.id.timeIntervalSince1970), [172_800, 86_400, 0])
        XCTAssertTrue(SentDay.split([]).isEmpty)
    }

    func testACommandCanBeRead() {
        var packed = Data()
        for u in "Get-ChildItem 'C:\\Bücher'".utf16 { packed.append(UInt8(u & 0xff)); packed.append(UInt8(u >> 8)) }
        XCTAssertEqual(SentWords.command("powershell -NoProfile -EncodedCommand \(packed.base64EncodedString())"), [SentPart(.call, "Get-ChildItem 'C:\\Bücher'")])
        XCTAssertEqual(SentWords.command("ls -la", input: Data([0xff, 0xd8, 0xff])), [SentPart(.call, "ls -la"), SentPart(.text, "[File, 3 bytes]")])
        XCTAssertEqual(SentWords.command("cat > a.txt", input: Data("hello".utf8), file: "a.txt").last, SentPart(.text, "[a.txt, 5 bytes]"), "a file isn't kept a second time")
        XCTAssertEqual(SentWords.command("cat > a.txt", input: Data("hello".utf8)).last, SentPart(.text, "hello"))
    }

    func testLongWordsInPages() {
        let lines = (0..<400).map { "Line \($0) with some words in it.\n" }.joined()
        let pages = SentWords.pages(lines, most: 500)
        XCTAssertEqual(pages.joined(), lines); XCTAssertTrue(pages.allSatisfy { $0.count <= 500 && $0.hasSuffix("\n") }); XCTAssertGreaterThan(pages.count, 20)
        let one = String(repeating: "é", count: 1200)
        XCTAssertEqual(SentWords.pages(one, most: 500).map(\.count), [500, 500, 200])
        XCTAssertEqual(SentWords.pages("short"), ["short"]); XCTAssertEqual(SentWords.pages(""), [""])
    }

    func testAModelAskedForSomethingElse() async throws {
        struct Model: ChatProvider {
            let log: SentLog
            func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
                AsyncThrowingStream { c in
                    Task {
                        do { try log.leaves(.model, to: "x.com") { [SentPart(.you, "hello")] }; c.finish() } catch { c.finish(throwing: error) }
                    }
                }
            }
        }
        let chat = UUID(), asked = AskedFrom(SentFrom(chat: chat, page: "Walks"), Model(log: log))
        for try await _ in asked.stream(ChatRequest(model: "m", messages: [])) {}
        let all = await log.entries()
        XCTAssertEqual(all.map(\.chat), [chat]); XCTAssertEqual(all.map(\.from), ["Walks"])
        log.seal(chat, true)
        do { for try await _ in asked.stream(ChatRequest(model: "m", messages: [])) {}; XCTFail("it went out") } catch { XCTAssertEqual((error as? ProviderError)?.message, Sealing.word) }
    }

    func testAnUnknownKindOrPlaceStillLoads() throws {
        let line = #"{"id":"6B0A1C1E-0000-4000-8000-000000000001","date":1,"name":"X","host":"x","place":"moon","kind":"telepathy","from":"","line":"","pieces":[{"kind":"smell","at":0,"size":1}]}"#
        let e = try JSONDecoder().decode(SentEntry.self, from: Data(line.utf8))
        XCTAssertEqual(e.kind, .other); XCTAssertEqual(e.place, .cloud); XCTAssertEqual(e.pieces[0].kind, .text); XCTAssertNil(e.chat)
    }
}
