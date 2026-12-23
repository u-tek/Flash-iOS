// Executor — validates a prompt (ComfyUI's API format) the way ComfyUI does and
// runs it: only what the output nodes need, skipping nodes whose inputs haven't
// changed since the last run (so models stay loaded), with ComfyUI's events.

import Foundation

/// A prompt: node id → {"class_type": …, "inputs": {name: literal | [node id, output index]}}.
public typealias ComfyPrompt = [String: Any]

struct Validation {
    var error: [String: Any]?
    var outputs: [String]
    var nodeErrors: [String: Any]
    var ok: Bool { error == nil || !outputs.isEmpty }
}

final class Executor: @unchecked Sendable {
    let registry: NodeRegistry
    let files: ComfyFiles
    /// node id → (signature, outputs, ui) from earlier runs
    private var cache: [String: (sig: String, outputs: [Any], ui: [String: Any]?)] = [:]
    private let lock = NSLock()

    init(registry: NodeRegistry, files: ComfyFiles) {
        self.registry = registry; self.files = files
    }

    /// Forget every cached result (ComfyUI's "free memory" / unload models).
    func clearCache() {
        locked { cache.removeAll() }
    }

    /// Runs `body` holding the cache lock (a plain function, so callable from async code).
    private func locked<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    // MARK: - Validation

    static func link(_ v: Any) -> (String, Int)? {
        guard let a = v as? [Any], a.count == 2, let idx = (a[1] as? Int) ?? (a[1] as? Double).map(Int.init) else { return nil }
        if let s = a[0] as? String { return (s, idx) }
        if let n = a[0] as? Int { return (String(n), idx) }
        return nil
    }

    private func err(_ type: String, _ message: String, _ details: String = "", _ extra: [String: Any] = [:]) -> [String: Any] {
        ["type": type, "message": message, "details": details, "extra_info": extra]
    }

    func validate(_ prompt: ComfyPrompt, targets: [String]? = nil) -> Validation {
        // every node needs a known class
        for (id, v) in prompt {
            guard let node = v as? [String: Any], let cls = node["class_type"] as? String else {
                return Validation(error: err("invalid_prompt", "Cannot execute because a node is missing the class_type property.", "Node ID '#\(id)'"),
                                  outputs: [], nodeErrors: [:])
            }
            if registry.definition(cls) == nil {
                let title = ((node["_meta"] as? [String: Any])?["title"] as? String) ?? cls
                return Validation(error: err("missing_node_type", "Cannot execute because node \(cls) does not exist.",
                                             "Node ID '#\(id)'", ["node_id": id, "class_type": cls, "node_title": title]),
                                  outputs: [], nodeErrors: [:])
            }
        }
        var outputs: [String] = []
        if let targets {
            outputs = targets.filter { prompt[$0] != nil }
        } else {
            for (id, v) in prompt {
                if let cls = (v as? [String: Any])?["class_type"] as? String, registry.isOutputNode(cls) { outputs.append(id) }
            }
        }
        outputs.sort { (Int($0) ?? 0, $0) < (Int($1) ?? 0, $1) }
        if outputs.isEmpty {
            return Validation(error: err("prompt_no_outputs", "Prompt has no outputs"), outputs: [], nodeErrors: [:])
        }

        var nodeErrors: [String: [String: Any]] = [:]
        var checked: [String: Bool] = [:]
        var good: [String] = []
        var details: [String] = []
        for out in outputs {
            var visiting = Set<String>()
            if check(out, prompt, &checked, &nodeErrors, &visiting) {
                good.append(out)
            } else {
                details.append("\((prompt[out] as? [String: Any])?["class_type"] ?? out)")
                // mark which outputs a failing node blocks
                for (id, var e) in nodeErrors {
                    var deps = e["dependent_outputs"] as? [String] ?? []
                    if !deps.contains(out), reaches(out, id, prompt) { deps.append(out) }
                    e["dependent_outputs"] = deps
                    nodeErrors[id] = e
                }
            }
        }
        if good.isEmpty {
            return Validation(error: err("prompt_outputs_failed_validation", "Prompt outputs failed validation",
                                         details.joined(separator: "\n")),
                              outputs: [], nodeErrors: nodeErrors)
        }
        return Validation(error: nil, outputs: good, nodeErrors: nodeErrors)
    }

    private func reaches(_ from: String, _ target: String, _ prompt: ComfyPrompt) -> Bool {
        var stack = [from], seen = Set<String>()
        while let n = stack.popLast() {
            if n == target { return true }
            guard seen.insert(n).inserted, let inputs = (prompt[n] as? [String: Any])?["inputs"] as? [String: Any] else { continue }
            for v in inputs.values { if let (up, _) = Self.link(v) { stack.append(up) } }
        }
        return false
    }

    /// Checks a node and everything it depends on.
    private func check(_ id: String, _ prompt: ComfyPrompt, _ checked: inout [String: Bool],
                       _ nodeErrors: inout [String: [String: Any]], _ visiting: inout Set<String>) -> Bool {
        if let r = checked[id] { return r }
        guard visiting.insert(id).inserted else { return false }   // a loop
        guard let node = prompt[id] as? [String: Any], let cls = node["class_type"] as? String,
              let def = registry.definition(cls) else { return false }
        let inputs = node["inputs"] as? [String: Any] ?? [:]
        let spec = def["input"] as? [String: Any] ?? [:]
        let required = spec["required"] as? [String: Any] ?? [:]
        let optional = spec["optional"] as? [String: Any] ?? [:]
        var errors: [[String: Any]] = []
        var ok = true

        for (name, s) in required.merging(optional, uniquingKeysWith: { a, _ in a }) {
            let isRequired = required[name] != nil
            guard let conf = s as? [Any], let type = conf.first else { continue }
            let options = conf.count > 1 ? conf[1] as? [String: Any] ?? [:] : [:]
            guard let value = inputs[name] else {
                if isRequired {
                    errors.append(err("required_input_missing", "Required input is missing", name,
                                      ["input_name": name, "input_config": conf]))
                }
                continue
            }
            if let (up, idx) = Self.link(value) {
                guard let upNode = prompt[up] as? [String: Any], let upCls = upNode["class_type"] as? String else {
                    errors.append(err("bad_linked_input", "Bad linked input, must be a length-2 list of [node_id, slot_index]", name,
                                      ["input_name": name, "input_config": conf, "received_value": value]))
                    continue
                }
                let outs = registry.outputTypes(upCls)
                if idx < 0 || idx >= outs.count {
                    errors.append(err("bad_linked_input", "Bad linked input", name, ["input_name": name, "received_value": value]))
                    continue
                }
                if let t = type as? String, !typesMatch(outs[idx], t) {
                    errors.append(err("return_type_mismatch", "Return type mismatch between linked nodes",
                                      "\(name), received_type(\(outs[idx])) mismatch input_type(\(t))",
                                      ["input_name": name, "input_config": conf, "received_type": outs[idx], "linked_node": value]))
                    continue
                }
                if !check(up, prompt, &checked, &nodeErrors, &visiting) {
                    ok = false
                }
                continue
            }
            // a literal
            if let list = type as? [Any] {
                let choices = list.map { "\($0)" }
                if !choices.contains("\(value)") {
                    let shown = choices.count > 20 ? Array(choices.prefix(20)) + ["…"] : choices
                    errors.append(err("value_not_in_list", "Value not in list", "\(name): '\(value)' not in \(shown)",
                                      ["input_name": name, "input_config": conf, "received_value": value]))
                }
                continue
            }
            switch type as? String {
            case "INT", "FLOAT":
                guard let n = number(value) else {
                    errors.append(err("invalid_input_type", "Failed to convert an input value to a \(type) value", "\(name), \(value)",
                                      ["input_name": name, "input_config": conf, "received_value": value]))
                    continue
                }
                if let mn = number(options["min"] as Any), n < mn {
                    errors.append(err("value_smaller_than_min", "Value \(value) smaller than min of \(options["min"]!)", name,
                                      ["input_name": name, "input_config": conf, "received_value": value]))
                }
                if let mx = number(options["max"] as Any), n > mx {
                    errors.append(err("value_bigger_than_max", "Value \(value) bigger than max of \(options["max"]!)", name,
                                      ["input_name": name, "input_config": conf, "received_value": value]))
                }
            default: break
            }
        }
        visiting.remove(id)
        if !errors.isEmpty {
            nodeErrors[id] = ["errors": errors, "dependent_outputs": [String](), "class_type": cls]
            ok = false
        }
        checked[id] = ok
        return ok
    }

    private func number(_ v: Any) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    private func typesMatch(_ received: String, _ expected: String) -> Bool {
        if received == "*" || expected == "*" || received == expected { return true }
        // "IMAGE,MASK" style unions
        let a = Set(received.split(separator: ",").map(String.init)), b = Set(expected.split(separator: ",").map(String.init))
        return !a.isDisjoint(with: b)
    }

    // MARK: - Running

    struct Hooks {
        var send: (String, [String: Any]) -> Void
        var preview: (String, ComfyImage) -> Void
        var interrupted: () -> Bool
        var executingNode: (String?) -> Void
    }

    struct Outcome {
        var outputs: [String: Any] = [:]   // node id → ui
        var messages: [[Any]] = []
        var success = true
        var meta: [String: Any] = [:]
    }

    func execute(prompt: ComfyPrompt, promptId: String, outputs: [String], extra: [String: Any], hooks: Hooks) async -> Outcome {
        var result = Outcome()
        func message(_ event: String, _ data: [String: Any]) {
            var d = data
            d["timestamp"] = Int(Date().timeIntervalSince1970 * 1000)
            result.messages.append([event, d])
            hooks.send(event, d)
        }
        message("execution_start", ["prompt_id": promptId])

        // what the outputs need, dependencies first
        var order: [String] = []
        var seen = Set<String>()
        func visit(_ id: String) {
            guard seen.insert(id).inserted, let node = prompt[id] as? [String: Any] else { return }
            for (_, v) in (node["inputs"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
                if let (up, _) = Self.link(v) { visit(up) }
            }
            order.append(id)
        }
        for o in outputs { visit(o) }

        // signatures: class + literal inputs + upstream signatures (+ IS_CHANGED)
        var sigs: [String: String] = [:]
        for id in order {
            guard let node = prompt[id] as? [String: Any], let cls = node["class_type"] as? String else { continue }
            let inputs = node["inputs"] as? [String: Any] ?? [:]
            var parts = [cls]
            var literals: [String: Any] = [:]
            for (k, v) in inputs.sorted(by: { $0.key < $1.key }) {
                if let (up, idx) = Self.link(v) {
                    parts.append("\(k)=<\(sigs[up] ?? up)#\(idx)>")
                } else {
                    literals[k] = v
                    let j = (try? JSONSerialization.data(withJSONObject: [v], options: [.sortedKeys, .fragmentsAllowed]))
                        .flatMap { String(data: $0, encoding: .utf8) } ?? "\(v)"
                    parts.append("\(k)=\(j)")
                }
            }
            if let ck = registry.changeKey(cls) {
                parts.append("changed=" + ck(makeRun(id, cls, promptId, literals, prompt, extra, hooks)))
            }
            sigs[id] = parts.joined(separator: "|")
        }

        // drop results of nodes that are gone (frees their models)
        let cached: [String] = locked {
            cache = cache.filter { prompt[$0.key] != nil }
            return order.filter { cache[$0]?.sig == sigs[$0] }
        }
        message("execution_cached", ["nodes": cached, "prompt_id": promptId])

        var values: [String: [Any]] = [:]
        var executed: [String] = []
        for id in order {
            let node = prompt[id] as? [String: Any] ?? [:]
            let cls = node["class_type"] as? String ?? ""
            result.meta[id] = ["node_id": id, "display_node": id, "parent_node": NSNull(), "real_node_id": id]
            let hit = locked { cache[id].flatMap { $0.sig == sigs[id] ? $0 : nil } }
            if let hit {
                values[id] = hit.outputs
                if let ui = hit.ui {
                    result.outputs[id] = ui
                    hooks.send("executed", ["node": id, "display_node": id, "output": ui, "prompt_id": promptId])
                }
                continue
            }
            if hooks.interrupted() {
                message("execution_interrupted", ["prompt_id": promptId, "node_id": id, "node_type": cls, "executed": executed])
                result.success = false
                break
            }
            hooks.executingNode(id)
            ComfyHooks.node(cls)
            hooks.send("executing", ["node": id, "display_node": id, "prompt_id": promptId])

            // resolve inputs
            var inputs: [String: Any] = [:]
            var missing: String?
            for (k, v) in node["inputs"] as? [String: Any] ?? [:] {
                if let (up, idx) = Self.link(v) {
                    guard let outs = values[up], idx < outs.count else { missing = k; break }
                    inputs[k] = outs[idx]
                } else {
                    inputs[k] = v
                }
            }
            if let missing {
                message("execution_error", errorData(promptId, id, cls, executed, NodeError("Input \(missing) has no value.")))
                result.success = false
                break
            }
            let run = makeRun(id, cls, promptId, inputs, prompt, extra, hooks)
            do {
                guard let fn = registry.function(cls) else { throw NodeError("Node \(cls) isn't available on this phone.") }
                let r = try await fn(run)
                values[id] = r.outputs
                locked { cache[id] = (sigs[id] ?? "", r.outputs, r.ui) }
                executed.append(id)
                if let ui = r.ui {
                    result.outputs[id] = ui
                    hooks.send("executed", ["node": id, "display_node": id, "output": ui, "prompt_id": promptId])
                }
            } catch is InterruptedError {
                message("execution_interrupted", ["prompt_id": promptId, "node_id": id, "node_type": cls, "executed": executed])
                result.success = false
                break
            } catch is CancellationError {
                message("execution_interrupted", ["prompt_id": promptId, "node_id": id, "node_type": cls, "executed": executed])
                result.success = false
                break
            } catch {
                ComfyHooks.failed(cls, error)
                message("execution_error", errorData(promptId, id, cls, executed, error))
                result.success = false
                break
            }
        }
        if result.success { message("execution_success", ["prompt_id": promptId]) }
        hooks.executingNode(nil)
        ComfyHooks.node(nil)
        hooks.send("executing", ["node": NSNull(), "prompt_id": promptId])
        return result
    }

    private func errorData(_ promptId: String, _ id: String, _ cls: String, _ executed: [String], _ error: Error) -> [String: Any] {
        ["prompt_id": promptId, "node_id": id, "node_type": cls, "executed": executed,
         "exception_message": error.localizedDescription, "exception_type": String(describing: type(of: error)),
         "traceback": [String](), "current_inputs": [String: Any](), "current_outputs": [String: Any]()]
    }

    private func makeRun(_ id: String, _ cls: String, _ promptId: String, _ inputs: [String: Any], _ prompt: ComfyPrompt,
                         _ extra: [String: Any], _ hooks: Hooks) -> NodeRun {
        NodeRun(nodeId: id, classType: cls, promptId: promptId, inputs: inputs, prompt: prompt,
                extraPNGInfo: extra["extra_pnginfo"] as? [String: Any], files: files,
                progress: { value, total, img in
                    hooks.send("progress", ["value": value, "max": total, "prompt_id": promptId, "node": id])
                    if let img { hooks.preview(id, img) }
                },
                checkInterrupted: { if hooks.interrupted() { throw InterruptedError() } })
    }
}

/// Set by the app, for its log: the node being worked on (nil when the run is over), and what failed.
public enum ComfyHooks {
    nonisolated(unsafe) public static var node: (String?) -> Void = { _ in }
    nonisolated(unsafe) public static var failed: (String, any Error) -> Void = { _, _ in }
}
