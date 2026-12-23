/*
 * ChatTemplate.swift — writes a chat with a model's own Jinja template, letter for letter as
 * the makers' tools do (checked against Python's jinja2 for every recommended model).
 * swift-jinja alone differs in two places: it keeps a space where a template asks for none,
 * and a Swift dictionary has no order, so a tool's fields came out alphabetically.
 */

import Foundation
import Jinja
import OrderedCollections

enum ChatTemplate {
    static func render(_ template: String, messages: [[String: any Sendable]], tools: [[String: any Sendable]],
                       thinking: Bool, bos: String, eos: String) throws -> String {
        let t = try Template(tight(template), with: .init(lstripBlocks: true, trimBlocks: true))
        return try t.render([
            "messages": .array(messages.map { try value($0) }),
            "tools": tools.isEmpty ? .null : .array(tools.map { try value($0) }),
            "add_generation_prompt": .boolean(true),
            "enable_thinking": .boolean(thinking),
            "bos_token": .string(bos),
            "eos_token": .string(eos),
        ])
    }

    /// The template without the space its `{%-` and `-%}` marks take away. A "{" of the text
    /// that would then touch a mark is written as a string, or the two would read as one mark.
    static func tight(_ template: String) -> String {
        template
            .replacing(#/(-[%}#]\})\s+/#) { $0.output.1 }
            .replacing(#/\{\s+(\{[%{#]-)/#) { "{{ \"{\" }}" + $0.output.1 }
            .replacing(#/\s+(\{[%{#]-)/#) { $0.output.1 }
    }

    /// The order tools are written in everywhere, and so in what the models learned from.
    private static let order = ["type", "function", "name", "description", "parameters", "properties", "required", "enum", "items"]

    static func value(_ v: any Sendable) throws -> Jinja.Value {
        switch v {
        case let d as [String: any Sendable]:
            var out = OrderedDictionary<ObjectKey, Jinja.Value>()
            for k in order where d[k] != nil { out[.string(k)] = try value(d[k]!) }
            for k in d.keys.sorted() where !order.contains(k) { out[.string(k)] = try value(d[k]!) }
            return .object(out)
        case let a as [any Sendable]:
            return .array(try a.map(value))
        default:
            return try Jinja.Value(any: v)
        }
    }
}
