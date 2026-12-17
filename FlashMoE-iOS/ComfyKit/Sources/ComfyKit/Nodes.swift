// Nodes.swift — node definitions (what /object_info reports, taken from ComfyUI's
// own nodes.py by tools/comfy/extract_nodes.py) and their implementations.
//
// Values between nodes are plain Swift values: IMAGE is [ComfyImage] (a batch),
// MASK is [ComfyMask], INT/FLOAT/STRING/BOOLEAN are Int/Double/String/Bool, and
// MODEL, CLIP, VAE, LATENT, CONDITIONING are whatever the engine passes around.

import Foundation

/// One RGB picture, values 0…1, row-major, interleaved (ComfyUI's IMAGE is [B,H,W,C]).
public struct ComfyImage: @unchecked Sendable {
    public var width: Int
    public var height: Int
    public var pixels: [Float]   // width * height * 3

    public init(width: Int, height: Int, pixels: [Float]) {
        self.width = width; self.height = height; self.pixels = pixels
    }

    /// 8-bit RGB, clamped.
    public func rgb8() -> [UInt8] {
        pixels.map { UInt8(max(0, min(255, ($0 * 255).rounded()))) }
    }
}

/// One mask, values 0…1 (1 = masked), row-major.
public struct ComfyMask: @unchecked Sendable {
    public var width: Int
    public var height: Int
    public var values: [Float]
    public init(width: Int, height: Int, values: [Float]) {
        self.width = width; self.height = height; self.values = values
    }
}

/// What a node sees while it runs.
public struct NodeRun: @unchecked Sendable {
    public let nodeId: String
    public let classType: String
    public let promptId: String
    /// Inputs by name: literals as Int/Double/String/Bool, links resolved to upstream values.
    public let inputs: [String: Any]
    /// The whole prompt (API format) and the frontend's workflow, for PNG metadata.
    public let prompt: [String: Any]
    public let extraPNGInfo: [String: Any]?
    public let files: ComfyFiles
    /// Report sampling progress (step, total) and optionally a preview picture.
    public let progress: (Int, Int, ComfyImage?) -> Void
    /// Throws once the user pressed cancel.
    public let checkInterrupted: () throws -> Void

    public func int(_ k: String) throws -> Int {
        if let v = inputs[k] as? Int { return v }
        if let v = inputs[k] as? Double { return Int(v) }
        if let v = inputs[k] as? Bool { return v ? 1 : 0 }
        if let s = inputs[k] as? String, let v = Int(s) { return v }
        throw NodeError("\(classType): input \(k) should be a whole number.")
    }
    /// Seeds go up to 2^64-1, more than Int holds.
    public func uint64(_ k: String) throws -> UInt64 {
        if let v = inputs[k] as? UInt64 { return v }
        if let v = inputs[k] as? Int { return UInt64(bitPattern: Int64(v)) }
        if let v = inputs[k] as? Double { return v >= 1.8e19 ? UInt64.max : UInt64(max(0, v)) }
        if let n = inputs[k] as? NSNumber { return n.uint64Value }
        if let s = inputs[k] as? String, let v = UInt64(s) { return v }
        throw NodeError("\(classType): input \(k) should be a whole number.")
    }
    public func double(_ k: String) throws -> Double {
        if let v = inputs[k] as? Double { return v }
        if let v = inputs[k] as? Int { return Double(v) }
        if let s = inputs[k] as? String, let v = Double(s) { return v }
        throw NodeError("\(classType): input \(k) should be a number.")
    }
    public func string(_ k: String) throws -> String {
        if let v = inputs[k] as? String { return v }
        if let v = inputs[k] { return "\(v)" }
        throw NodeError("\(classType): input \(k) is missing.")
    }
    public func bool(_ k: String) throws -> Bool {
        if let v = inputs[k] as? Bool { return v }
        if let v = inputs[k] as? Int { return v != 0 }
        if let s = inputs[k] as? String { return s == "true" || s == "enable" }
        throw NodeError("\(classType): input \(k) should be true or false.")
    }
    public func value<T>(_ k: String, as: T.Type = T.self) throws -> T {
        guard let v = inputs[k] as? T else {
            throw NodeError("\(classType): input \(k) is missing or of the wrong type (\(T.self)).")
        }
        return v
    }
    public func optional<T>(_ k: String, as: T.Type = T.self) -> T? { inputs[k] as? T }
    public func images(_ k: String) throws -> [ComfyImage] { try value(k, as: [ComfyImage].self) }
}

/// What a node returns: one value per output, plus what the frontend shows under the node.
public struct NodeResult: @unchecked Sendable {
    public var outputs: [Any]
    public var ui: [String: Any]?
    public init(_ outputs: [Any], ui: [String: Any]? = nil) { self.outputs = outputs; self.ui = ui }
}

public struct NodeError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct InterruptedError: Error { public init() {} }

public typealias NodeFunction = (NodeRun) async throws -> NodeResult

/// The node catalog: definitions (ComfyUI's object_info format) and implementations.
public final class NodeRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var definitions: [String: [String: Any]] = [:]
    private var functions: [String: NodeFunction] = [:]
    private var changeKeys: [String: (NodeRun) -> String] = [:]
    /// Lists for "__LIST__<kind>" placeholders in definitions (model files, input pictures, …).
    public var listProvider: (String) -> [String] = { _ in [] }

    /// ComfyUI's definitions of its core nodes, as extracted from nodes.py.
    public static let bundledDefinitions: [String: [String: Any]] = {
        guard let url = Bundle.module.url(forResource: "object_info", withExtension: "json"),
              let d = try? Data(contentsOf: url),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: [String: Any]] else { return [:] }
        return j
    }()

    public init() {}

    /// Adds a node. `definition` defaults to ComfyUI's own for that name.
    /// `changeKey`: extra cache key (ComfyUI's IS_CHANGED), e.g. a file's modification time.
    public func register(_ name: String, definition: [String: Any]? = nil,
                         changeKey: ((NodeRun) -> String)? = nil, run: @escaping NodeFunction) {
        lock.lock(); defer { lock.unlock() }
        guard let def = definition ?? Self.bundledDefinitions[name] else {
            assertionFailure("no definition for \(name)")
            return
        }
        definitions[name] = def
        functions[name] = run
        if let changeKey { changeKeys[name] = changeKey }
    }

    /// Change a combo's choices in a node's definition (e.g. only the samplers this engine has).
    public func setChoices(_ node: String, input: String, _ choices: [String], default def: String? = nil) {
        lock.lock(); defer { lock.unlock() }
        guard var d = definitions[node], var inp = d["input"] as? [String: Any] else { return }
        for section in ["required", "optional"] {
            guard var sec = inp[section] as? [String: Any], var spec = sec[input] as? [Any] else { continue }
            spec[0] = choices
            if let def {
                var opts = (spec.count > 1 ? spec[1] as? [String: Any] : nil) ?? [:]
                opts["default"] = def
                if spec.count > 1 { spec[1] = opts } else { spec.append(opts) }
            }
            sec[input] = spec
            inp[section] = sec
        }
        d["input"] = inp
        definitions[node] = d
    }

    public func function(_ name: String) -> NodeFunction? {
        lock.lock(); defer { lock.unlock() }
        return functions[name]
    }

    public func changeKey(_ name: String) -> ((NodeRun) -> String)? {
        lock.lock(); defer { lock.unlock() }
        return changeKeys[name]
    }

    public func definition(_ name: String) -> [String: Any]? {
        lock.lock(); defer { lock.unlock() }
        return definitions[name].map(fillLists)
    }

    public var names: [String] {
        lock.lock(); defer { lock.unlock() }
        return Array(definitions.keys)
    }

    /// /object_info: every node with its file lists filled in.
    public func objectInfo() -> [String: Any] {
        lock.lock()
        let defs = definitions
        lock.unlock()
        var out: [String: Any] = [:]
        for (k, v) in defs { out[k] = fillLists(v) }
        return out
    }

    private func fillLists(_ def: [String: Any]) -> [String: Any] {
        func fill(_ v: Any) -> Any {
            if let s = v as? String, s.hasPrefix("__LIST__") { return listProvider(String(s.dropFirst(8))) }
            if let a = v as? [Any] {
                if a.count == 1, let s = a[0] as? String, s.hasPrefix("__LIST__") {
                    return listProvider(String(s.dropFirst(8)))
                }
                return a.map(fill)
            }
            if let d = v as? [String: Any] { return d.mapValues(fill) }
            return v
        }
        return fill(def) as? [String: Any] ?? def
    }

    /// Output types of a node (for validating links).
    func outputTypes(_ name: String) -> [String] {
        (definition(name)?["output"] as? [Any])?.map { "\($0)" } ?? []
    }

    func isOutputNode(_ name: String) -> Bool {
        definition(name)?["output_node"] as? Bool ?? false
    }
}
