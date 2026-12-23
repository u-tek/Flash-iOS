/*
 * ContextChoice.swift — how long a chat each on-device model can hold: the size picked for
 * it, or the automatic one (HubKit's ContextWindow does the sums). Settings → Context
 * window and the model picker change it; the providers load models with it.
 */

import Foundation
import HubKit
import SwiftUI

/// What a downloaded model's own files say about its context. Read once per model.
struct ModelFacts {
    var attention: AttentionLayout?
    var longest: Int?

    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [String: ModelFacts] = [:]

    static func of(_ m: LocalModel) -> ModelFacts {
        lock.lock(); defer { lock.unlock() }
        if let f = known[m.path] { return f }
        let folder = URL(fileURLWithPath: m.path)
        var f = ModelFacts()
        if m.engine == .gguf, let file = m.mainFile {
            if let h = GGUFHeader(file: folder.appendingPathComponent(file)) {
                f = ModelFacts(attention: AttentionLayout(gguf: h), longest: h.contextLength)
            }
        } else if let d = try? Data(contentsOf: folder.appendingPathComponent("config.json")), let c = JSONValue.parse(d) {
            f = ModelFacts(attention: AttentionLayout(config: c),
                           longest: c["text_config"]?["max_position_embeddings"]?.intValue ?? c["max_position_embeddings"]?.intValue)
        }
        known[m.path] = f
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
        lock.lock(); defer { lock.unlock() }
        if let a = automatics[m.path] { return a }
        let a = ContextWindow.automatic(m.plainSpec, longest: ModelFacts.of(m).longest, on: DeviceProfile.current)
        automatics[m.path] = a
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

/// Settings → Context window: every model on the phone and its size.
struct ContextWindowView: View {
    @Environment(ProviderStore.self) private var providers

    var body: some View {
        Form {
            SettingsGroup {
                ForEach(providers.localModels) { m in
                    ContextPicker(model: m) { Text(m.name).foregroundStyle(Theme.Palette.text).lineLimit(1) }
                }
                if providers.localModels.isEmpty {
                    NavigationLink { ModelListView() } label: { SettingsLabel("Get a model", "arrow.down.circle") }
                }
            }
        }
        .settingsPage()
        .screenBackground()
        .navigationTitle("Context window")
        .navigationBarTitleDisplayMode(.inline)
        .task { await providers.refreshLocalModels() }
    }
}
