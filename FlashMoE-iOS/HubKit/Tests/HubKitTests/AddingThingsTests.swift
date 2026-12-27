import XCTest
@testable import HubKit

final class AddingThingsTests: XCTestCase {
    func testWhoseKeyItIs() {
        XCTAssertEqual(AddingThings.service(of: " sk-ant-api03-abc "), "anthropic")
        XCTAssertEqual(AddingThings.service(of: "sk-or-v1-0123"), "openrouter")
        XCTAssertEqual(AddingThings.service(of: "sk-proj-AbC_123"), "openai")
        XCTAssertEqual(AddingThings.service(of: "sk-" + String(repeating: "0a", count: 16)), "deepseek")
        XCTAssertEqual(AddingThings.service(of: "AIzaSyD"), "gemini")
        XCTAssertEqual(AddingThings.service(of: "gsk_123"), "groq")
        XCTAssertEqual(AddingThings.service(of: "xai-123"), "xai")
        XCTAssertNil(AddingThings.service(of: "aB3dE5"))
    }

    func testAServiceThatWasPicked() {
        XCTAssertEqual(AddingThings.service(of: "sk-0123abc", picked: "together"), "together")
        XCTAssertEqual(AddingThings.service(of: "aB3dE5", picked: "mistral"), "mistral")
        XCTAssertEqual(AddingThings.service(of: "sk-ant-1", picked: "openai"), "anthropic")
        XCTAssertNil(AddingThings.service(of: "aB3dE5", picked: nil))
    }

    func testTheModelsToPickFrom() {
        let claude = ["claude-haiku-5-5", "claude-opus-4-1-20250805", "claude-opus-5-6", "claude-opus-5-6-20261101", "claude-sonnet-4-5", "claude-sonnet-5-6", "claude-fable-5-2", "claude-haiku-4-5", "claude-3-haiku-20240307"]
        XCTAssertEqual(Set(AddingThings.suggested(claude, most: 4)), ["claude-opus-5-6", "claude-sonnet-5-6", "claude-haiku-5-5", "claude-fable-5-2"])
        let open = ["gpt-5.5", "gpt-5.5-mini", "gpt-4o", "gpt-4o-mini", "whisper-1", "tts-1", "text-embedding-3-large", "gpt-5.4", "gpt-5.4-mini", "gpt-3.5-turbo-1106", "dall-e-3"]
        let o = AddingThings.suggested(open, most: 3)
        XCTAssertEqual(Array(o.prefix(2)), ["gpt-5.5", "gpt-5.5-mini"])
        let router = ["qwen/qwen4-35b-a3b", "anthropic/claude-sonnet-5.6", "openai/gpt-5.5", "aaa/x-9", "bbb/y-1", "google/gemini-3.5-flash", "google/gemini-2.5-flash", "ccc/z", "ddd/w"]
        XCTAssertEqual(Array(AddingThings.suggested(router, most: 4)), ["anthropic/claude-sonnet-5.6", "openai/gpt-5.5", "google/gemini-3.5-flash", "qwen/qwen4-35b-a3b"])
        XCTAssertEqual(AddingThings.suggested(["b", "a"]), ["b", "a"])
        XCTAssertEqual(AddingThings.suggested([]), [])
    }

    func testAnAddressOrAKey() {
        for a in ["http://192.168.1.20:1234", "192.168.1.20", "pc.tail1234.ts.net:11434", "studio:1234", "https://llm.example.com/v1", "localhost"] { XCTAssertTrue(AddingThings.isAddress(a), a) }
        for k in ["sk-ant-api03-a.b", "aB3dE5fG7", "", "how are you", "AIzaSy.x"] { XCTAssertFalse(AddingThings.isAddress(k), k) }
    }

    func testTheWholeAddress() {
        XCTAssertEqual(AddingThings.url("192.168.1.20:8188/")?.absoluteString, "http://192.168.1.20:8188")
        XCTAssertEqual(AddingThings.url("mcp.linear.app/sse")?.absoluteString, "https://mcp.linear.app/sse")
        XCTAssertEqual(AddingThings.url("studio.local:7860")?.absoluteString, "http://studio.local:7860")
        XCTAssertNil(AddingThings.url("ftp://x.de"))
        XCTAssertNil(AddingThings.url("a b"))
        XCTAssertNil(AddingThings.url(""))
    }

    func testWhereAModelServerAnswers() {
        XCTAssertEqual(AddingThings.modelServers("http://192.168.1.20:1234/v1"), ["http://192.168.1.20:1234/v1"])
        XCTAssertEqual(AddingThings.modelServers("192.168.1.20:5000"), ["http://192.168.1.20:5000/v1", "http://192.168.1.20:5000"])
        XCTAssertEqual(AddingThings.modelServers("192.168.1.20").first, "http://192.168.1.20:1234/v1")
        XCTAssertEqual(AddingThings.modelServers("llm.example.com"), ["https://llm.example.com/v1", "https://llm.example.com"])
    }

    func testAtHome() {
        for h in ["192.168.0.1", "10.1.2.3", "172.20.0.1", "100.90.1.2", "studio", "pc.local", "pc.tail12.ts.net"] { XCTAssertTrue(AddingThings.isAtHome(h), h) }
        for h in ["8.8.8.8", "example.com", "172.40.0.1", "100.200.1.1"] { XCTAssertFalse(AddingThings.isAtHome(h), h) }
    }

    func testNames() {
        XCTAssertEqual(AddingThings.name(from: "https://mcp.linear.app/sse"), "Linear")
        XCTAssertEqual(AddingThings.name(from: "https://notion.com/mcp"), "Notion")
        XCTAssertEqual(AddingThings.name(from: "https://api.tools.example.co.uk"), "Example")
        XCTAssertEqual(AddingThings.name(from: "studio-pc.tail1234.ts.net"), "Studio pc")
        XCTAssertEqual(AddingThings.name(from: "192.168.1.20:8188"), "")
    }

    func testComputers() {
        XCTAssertEqual(AddingThings.computer("sam@192.168.1.20:2222"), .init(user: "sam", host: "192.168.1.20", port: 2222))
        XCTAssertEqual(AddingThings.computer("ssh sam@pc -p 2200"), .init(user: "sam", host: "pc", port: 2200))
        XCTAssertEqual(AddingThings.computer("pc.tail1234.ts.net"), .init(user: nil, host: "pc.tail1234.ts.net", port: nil))
        XCTAssertNil(AddingThings.computer("my pc"))
        XCTAssertNil(AddingThings.computer("pc:abc"))
        XCTAssertNil(AddingThings.computer("@pc"))
        XCTAssertNil(AddingThings.computer(""))
    }

    func testToolsThatChangeSomething() {
        XCTAssertFalse(AddingThings.changes("list_issues", readOnly: nil, destructive: nil))
        XCTAssertTrue(AddingThings.changes("create_issue", readOnly: nil, destructive: nil))
        XCTAssertTrue(AddingThings.changes("issues-delete", readOnly: nil, destructive: nil))
        XCTAssertFalse(AddingThings.changes("getOrder", readOnly: nil, destructive: nil))
        XCTAssertTrue(AddingThings.changes("list_issues", readOnly: false, destructive: nil))
        XCTAssertFalse(AddingThings.changes("run_query", readOnly: true, destructive: nil))
        XCTAssertTrue(AddingThings.changes("weather", readOnly: nil, destructive: true))
        XCTAssertEqual(AddingThings.title(of: "list_issues"), "List issues")
        XCTAssertEqual(AddingThings.title(of: "HassTurnOn"), "Hass turn on")
    }

    func testACommandOrAQuestion() {
        for c in ["uptime", "df -h /", "nvidia-smi", "ls -la", "find . -name x", "./run.sh now", "docker ps", "git status", "Get-Process -Name code", "ollama list", "check --all", "cat a.txt | wc"] {
            XCTAssertFalse(AddingThings.isQuestion(c), c)
        }
        for q in ["How full is the disk?", "how hot is the gpu", "which models are there", "docker still running?", "Free up some space", "wie voll ist die platte", "restart the web server"] {
            XCTAssertTrue(AddingThings.isQuestion(q), q)
        }
    }

    func testTheCommandInAReply() {
        XCTAssertEqual(AddingThings.command(in: "df -h /"), "df -h /")
        XCTAssertEqual(AddingThings.command(in: "```bash\n$ df -h /\n```"), "df -h /")
        XCTAssertEqual(AddingThings.command(in: "<think>\ndu?\n</think>\n\n`du -sh ~`"), "du -sh ~")
        XCTAssertNil(AddingThings.command(in: "NONE"))
        XCTAssertNil(AddingThings.command(in: "  \n"))
    }
}
