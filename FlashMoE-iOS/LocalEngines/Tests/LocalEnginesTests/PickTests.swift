/*
 * PickTests.swift — one of the app's recommended models (Models/SuggestedModels.swift),
 * the very file the app downloads, through the same calls the app makes. Skipped unless named:
 *
 *   LOCAL_PICK         an MLX model folder, or a GGUF file
 *   LOCAL_PICK_MMPROJ  the GGUF's vision file, if it has one
 *   LOCAL_PICK_SEES    "1" if it reads photos
 *   LOCAL_PICK_HELPER  the GGUF's helper model (DFlash2): the same questions with and without it
 */

import XCTest
import Foundation
import Metal
@testable import LocalEngines

final class PickTests: XCTestCase {
    /// As the app asks when thinking is off (its default).
    private static let quick = LocalOptions(maxTokens: 120, temperature: 0, topP: 1, contextTokens: 2048, thinking: false)

    private func env(_ key: String) -> String? {
        guard let v = ProcessInfo.processInfo.environment[key], !v.isEmpty else { return nil }
        return v
    }

    private func ask(_ messages: [LocalMessage], tools: [[String: any Sendable]]? = nil, on path: String) async throws -> Collected {
        let c = Collected()
        if path.hasSuffix(".gguf") {
            try await LlamaRunner.shared.generate(messages, tools: tools, options: Self.quick) { c.add($0) }
        } else {
            try await MLXRunner.shared.generate(messages, tools: tools, options: Self.quick) { c.add($0) }
        }
        return c
    }

    /// The reply without the empty think block a template can leave in it.
    private func answer(_ c: Collected) -> String {
        var t = c.text
        if let r = t.range(of: "</think>") { t = String(t[r.upperBound...]) }
        return t.lowercased()
    }

    /// What iOS would count against the app, and what the GPU was given (which counts there too
    /// only as far as it isn't the model file itself, mapped).
    private func memory() -> String {
        var info = task_vm_info_data_t()
        var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) }
        }
        let gpu = MTLCreateSystemDefaultDevice()?.currentAllocatedSize ?? 0
        return String(format: "footprint %.2f GB, GPU %.2f GB", ok == KERN_SUCCESS ? Double(info.phys_footprint) / 1e9 : -1, Double(gpu) / 1e9)
    }

    /// The helper only makes it faster: at temperature 0 every word has to stay the same.
    func testHelper() async throws {
        guard let path = env("LOCAL_PICK"), let helper = env("LOCAL_PICK_HELPER") else { throw XCTSkip("LOCAL_PICK_HELPER is not set") }
        let name = (path as NSString).lastPathComponent
        let questions = ["Write a Swift function that checks whether a string is a palindrome, with a short explanation.",
                         "Explain how a heat pump works to a ten year old.",
                         "Write the opening of a story about a lighthouse keeper."]
        let options = LocalOptions(maxTokens: 300, temperature: 0, topP: 1, contextTokens: 4096, thinking: false)
        var plain: [Collected] = []
        LocalEngineHooks.keepsHelper = true
        LocalEngineHooks.log = { if $0.contains("GGUF helper") || $0.contains("a pass") { print("CHECK \(name) log: \($0)") } }
        defer { LocalEngineHooks.keepsHelper = false; LocalEngineHooks.log = { _ in } }
        for h in [nil, helper] {
            let before = memory()
            try await LlamaRunner.shared.load(path, contextTokens: 4096, helper: h)
            _ = try await ask([LocalMessage(role: "user", content: "Hi")], on: path)   // the shaders compile here
            print("CHECK \(name) \(h == nil ? "alone" : "with helper"): \(before) -> \(memory())")
            for (i, q) in questions.enumerated() {
                let c = Collected()
                try await LlamaRunner.shared.generate([LocalMessage(role: "user", content: q)], options: options) { c.add($0) }
                print(String(format: "CHECK \(name) question \(i + 1) \(h == nil ? "alone" : "with helper"): \(c.generated) tokens at %.1f tok/s", c.tokensPerSecond))
                if h == nil { plain.append(c); continue }
                let was = plain[i]
                let same = c.text == was.text
                print(String(format: "CHECK \(name) question \(i + 1): %.2fx, \(same ? "same text" : "DIFFERENT TEXT")", c.tokensPerSecond / max(was.tokensPerSecond, 0.01)))
                if !same {
                    // on a GPU a batch rounds differently from one token at a time, so near ties can flip
                    let n = zip(c.text, was.text).prefix { $0 == $1 }.count
                    print("CHECK \(name) parts after \(n) characters: \"\(was.text.dropFirst(n).prefix(40))\" / \"\(c.text.dropFirst(n).prefix(40))\"")
                    XCTAssertGreaterThan(n, 40, "the helper changed the answer from the start")
                }
            }
            await LlamaRunner.shared.unload()
        }
    }

    func testPick() async throws {
        guard let path = env("LOCAL_PICK") else { throw XCTSkip("LOCAL_PICK is not set") }
        let name = (path as NSString).lastPathComponent
        let t0 = Date()
        if path.hasSuffix(".gguf") {
            try await LlamaRunner.shared.load(path, contextTokens: 2048, vision: env("LOCAL_PICK_MMPROJ"))
        } else {
            try await MLXRunner.shared.load(URL(fileURLWithPath: path))
        }
        print("CHECK \(name) load: \(String(format: "%.1f", Date().timeIntervalSince(t0))) s, \(memory())")

        let first = [LocalMessage(role: "system", content: "You are a helpful assistant."),
                     LocalMessage(role: "user", content: "What is the capital of France? Answer with one word.")]
        let a = try await ask(first, on: path)
        print("CHECK \(name) text: \(a.summary)")
        XCTAssertTrue(answer(a).contains("paris"), "should name Paris: \(a.summary)")
        XCTAssertLessThan(a.generated, 60, "asked not to think, it should answer at once: \(a.summary)")

        let b = try await ask(first + [LocalMessage(role: "assistant", content: a.text),
                                       LocalMessage(role: "user", content: "And of Japan? Answer with one word.")], on: path)
        print("CHECK \(name) follow-up: \(b.summary)")
        XCTAssertTrue(answer(b).contains("tokyo"), "should name Tokyo: \(b.summary)")

        let t = try await ask([LocalMessage(role: "user", content: "What's the weather in Tokyo right now? Use the get_weather tool.")],
                              tools: [RealModelTests.weatherTool], on: path)
        let calls = t.calls.map { "\($0.name)(\($0.argumentsJSON))" }.joined(separator: ", ")
        print("CHECK \(name) tool call: [\(calls)] | \(t.summary)")
        XCTAssertTrue(t.calls.contains { $0.name == "get_weather" && $0.argumentsJSON.lowercased().contains("tokyo") },
                      "expected get_weather(city: Tokyo), got [\(calls)]: \(t.summary)")
        for mark in ["<function", "<tool_call", "<param"] {
            XCTAssertFalse(t.text.contains(mark), "the call's own markup shouldn't show: \(t.summary)")
        }

        if env("LOCAL_PICK_SEES") == "1" {
            let png = try RealModelTests.solidPNG(red: 1, green: 0, blue: 0)
            let i = try await ask([LocalMessage(role: "user", content: "What colour is this image? Answer with one word.", images: [png])], on: path)
            print("CHECK \(name) photo: \(i.summary)")
            XCTAssertTrue(answer(i).contains("red"), "should see red: \(i.summary)")
        }
        print("CHECK \(name) at the end: \(memory())")
        await LlamaRunner.shared.unload()
        await MLXRunner.shared.unload()
    }
}
