/*
 * ContextChoice.swift — how long a chat each on-device model can hold: the size picked for
 * it, or the automatic one (HubKit's ContextWindow does the sums). Settings → Context
 * window and the model picker change it; the providers load models with it.
 */

import Foundation
import HubKit
import SwiftUI

/// What a downloaded model's own files say about its size and its context. Read once per model.
struct ModelFacts {
    var attention: AttentionLayout?
    var longest: Int?
    /// the file its engine loads: the GGUF, or what the big model keeps in memory
    var fileBytes: UInt64?
    var looping: Looping?
    /// GGUF: what kind of model it is, as llama.cpp calls it.
    var architecture: String?

    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [String: ModelFacts] = [:]

    static func of(_ m: LocalModel) -> ModelFacts {
        let key = "\(m.path)|\(m.sizeBytes)|\(m.mainFile ?? "")"   // the same folder can be downloaded anew
        lock.lock(); defer { lock.unlock() }
        if let f = known[key] { return f }
        let folder = URL(fileURLWithPath: m.path)
        var f = ModelFacts()
        if m.engine == .gguf, let file = m.mainFile {
            if let h = GGUFHeader(file: folder.appendingPathComponent(file)) {
                f = ModelFacts(attention: AttentionLayout(gguf: h), longest: h.contextLength, looping: h.looping,
                               architecture: h.values["general.architecture"]?.stringValue)
            }
        } else if m.engine == .forge {
            f.longest = 65_536   // what its engine takes on a 12 GB phone
        } else if let d = try? Data(contentsOf: folder.appendingPathComponent("config.json")), let c = JSONValue.parse(d) {
            f = ModelFacts(attention: AttentionLayout(config: c),
                           longest: c["text_config"]?["max_position_embeddings"]?.intValue ?? c["max_position_embeddings"]?.intValue)
        }
        if let file = m.engine == .gguf ? m.mainFile : m.engine == .flashMoE ? "model_weights.bin" : nil {
            f.fileBytes = ((try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(file).path))?[.size] as? NSNumber)?.uint64Value
        }
        known[key] = f
        return f
    }
}

enum ContextChoice {
    private static func key(_ m: LocalModel) -> String { "context." + m.key }

    /// What was picked for this model; 0 is automatic.
    static func picked(_ m: LocalModel) -> Int { UserDefaults.standard.integer(forKey: key(m)) }

    static func pick(_ tokens: Int, for m: LocalModel) {
        if tokens > 0 { UserDefaults.standard.set(tokens, forKey: key(m)) } else { UserDefaults.standard.removeObject(forKey: key(m)) }
    }

    static func options(_ m: LocalModel) -> [ContextWindow.Option] {
        ContextWindow.options(m.plainSpec, longest: ModelFacts.of(m).longest, on: DeviceProfile.current)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var automatics: [String: Int] = [:]

    /// The automatic size. Worked out once per launch: a model is loaded again when its
    /// size changes, so it mustn't move with the memory of the moment.
    static func automatic(_ m: LocalModel) -> Int {
        let key = "\(m.path) \(m.loops ?? 0)"
        lock.lock(); defer { lock.unlock() }
        if let a = automatics[key] { return a }
        let a = ContextWindow.automatic(m.plainSpec, longest: ModelFacts.of(m).longest, on: DeviceProfile.current)
        automatics[key] = a
        return a
    }

    /// The tokens this model is loaded with.
    static func tokens(_ m: LocalModel) -> Int {
        let p = picked(m)
        return p > 0 ? ContextWindow.resolve(p, m.plainSpec, longest: ModelFacts.of(m).longest, on: DeviceProfile.current) : automatic(m)
    }

    /// Characters of a long document that leave room for the tools, the chat and the reply.
    static func documentRoom(_ tokens: Int, tools: Bool) -> Int {
        max(5000, min(60_000, (tokens - (tools ? 5500 : 2600)) * 5 / 2))
    }

    static func full(_ tokens: Int) -> String {
        "This chat is longer than the model’s \(ContextWindow.label(tokens)) context window. Pick a bigger one in Settings, or start a new chat."
    }
}

/// How many times over a model runs the layers it can run again: more is smarter and slower.
enum LoopChoice {
    private static func key(_ m: LocalModel) -> String { "loops." + m.key }

    static func count(_ m: LocalModel) -> Int? {
        guard let l = ModelFacts.of(m).looping else { return nil }
        let p = UserDefaults.standard.integer(forKey: key(m))
        return p > 0 ? min(p, l.most) : l.usual
    }

    static func pick(_ n: Int, for m: LocalModel) { UserDefaults.standard.set(n, forKey: key(m)) }

    /// What its engine is told, going round `loops` times (nil: as often as picked).
    static func settings(_ m: LocalModel, loops: Int? = nil) -> [String: Int] {
        guard let l = ModelFacts.of(m).looping, let n = loops ?? count(m) else { return [:] }
        return [l.key: min(n, l.most)]
    }
}

/// How hard a model with loops works, on models that have them.
struct EffortSlider: View {
    let model: LocalModel
    @Binding var loops: Int
    private var most: Int { max(2, ModelFacts.of(model).looping?.most ?? 2) }

    var body: some View {
        Slider(value: Binding(get: { Double(min(max(loops, 1), most)) }, set: { new in
            let n = Int(new.rounded())
            guard n != loops else { return }
            loops = n
            LoopChoice.pick(n, for: model)
            Feel.notch()
        }), in: 1...Double(most), step: 1) { Text("Effort") }
            .tint(Theme.Palette.text)
            .accessibilityValue("\(loops) of \(most)")
    }
}

/// The sizes one model can have, as a menu.
struct ContextPicker<L: View>: View {
    let model: LocalModel
    @ViewBuilder var label: L
    @State private var picked = 0

    var body: some View {
        Picker(selection: Binding(get: { picked }, set: { picked = $0; ContextChoice.pick($0, for: model) })) {
            Text("Automatic (\(ContextWindow.label(ContextChoice.automatic(model))))").tag(0)
            ForEach(ContextChoice.options(model)) { o in
                Text("\(ContextWindow.label(o.tokens)), \(memory(o.bytes))").tag(o.tokens)
            }
        } label: { label }
        .pickerStyle(.menu)
        .tint(Theme.Palette.textSecondary)
        .onAppear {
            // a size this phone no longer offers shows as the one that's used
            let p = ContextChoice.picked(model)
            picked = p == 0 ? 0 : ContextChoice.tokens(model)
        }
    }

    private func memory(_ b: UInt64) -> String {
        let gb = Double(b) / 1e9
        return gb >= 0.95 ? String(format: "%.1f GB", gb) : "\(max(1, Int(Double(b) / 1e6))) MB"
    }
}
