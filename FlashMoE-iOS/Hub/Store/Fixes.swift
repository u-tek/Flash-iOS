/*
 * Fixes.swift — the one button next to what went wrong: what it says and what it does. The
 * same in a chat, in its row in Chats, on Home, in a companion's talk and under a search.
 */

import SwiftUI
import os
import HubKit

struct Fix {
    var word: String
    /// What the line says once it's tapped, when that's something new.
    var after: Trouble?
    var run: () -> Void
}

@MainActor
enum Fixes {
    /// The button for the last message of a chat, if something is wrong with it.
    static func fix(for c: Conversation) -> Fix? {
        guard let m = c.messages.last, m.role == .assistant, m.problem != nil else { return nil }
        let hub = HubServices.shared, runner = hub.runner, id = c.id, half = m.canGoOn
        guard !runner.isRunning else { return nil }
        func go(_ with: ModelRef? = nil) { if half { runner.writeOn(id, with: with) } else { runner.regenerate(id, with: with) } }
        func with(_ r: ModelRef) -> Fix {
            let name = ModelTitle.short(hub.providers.label(r))
            return Fix(word: half ? "Go on with \(name)" : "Use \(name)") { go(r) }
        }
        let again = Fix(word: half ? "Go on" : "Try again") { go() }
        let phone = PCLink.shared.phone, model = c.model ?? hub.providers.resolvedDefault()
        switch m.trouble?.kind {
        case .pcOff:
            return phone.map { with($0) } ?? again
        case .noInternet:
            guard let phone, let model, hub.providers.provider(model.providerId)?.kind != .onDevice else { return again }
            return with(phone)
        case .noModel:
            return hub.providers.resolvedDefault() == nil ? Fix(word: "Get a model") { hub.router.open(.chat(id)) } : again
        case .memory:
            guard let here = local(model) else { return again }
            if let n = m.trouble?.fits {
                let now = MemoryRoom.needs(here, context: n)
                return Fix(word: "Use \(ContextWindow.label(n)) context", after: now.map { Trouble(.memory, needs: $0, free: m.trouble?.free) }) {
                    ContextChoice.pick(n, for: here)
                    go()
                }
            }
            return smaller(than: here).map { with($0) } ?? again
        case .full:
            guard let n = m.trouble?.fits, let here = local(model) else { return nil }
            return Fix(word: "Use \(ContextWindow.label(n)) context") { ContextChoice.pick(n, for: here); go() }
        case .limit, .circles, .lost, .other, nil:
            return again
        }
    }

    /// Gives an error that came as words its name, so that the right button stands by it.
    static func named(_ m: inout Message, model: ModelRef) {
        guard let e = m.error, m.trouble == nil else { return }
        if e == PCLink.away {
            m.trouble = Trouble(.pcOff, name: PCLink.shared.pc?.name)
        } else if SourceReading.isTooLong(ProviderError(e)) {
            var t = Trouble(.full)
            if let here = local(model) {
                let now = ContextChoice.tokens(here)
                t.fits = ContextChoice.options(here).first { $0.tokens > now }?.tokens
            }
            m.trouble = t
        }
    }

    private static func local(_ ref: ModelRef?) -> LocalModel? {
        guard let ref, ref.providerId == ProviderStore.onDeviceId else { return nil }
        return HubServices.shared.providers.localModels.first { $0.name == ref.model }
    }

    /// The biggest model on the phone that takes less memory than this one.
    private static func smaller(than m: LocalModel) -> ModelRef? {
        guard let need = ModelFit.ramNeeded(m.plainSpec) else { return nil }
        let fits = HubServices.shared.providers.localModels.compactMap { o -> (LocalModel, Double)? in
            guard o.name != m.name, o.fit.runs, let n = ModelFit.ramNeeded(o.plainSpec), n < need * 0.9 else { return nil }
            return (o, n)
        }
        return fits.max { $0.1 < $1.1 }.map { ModelRef(providerId: ProviderStore.onDeviceId, model: $0.0.name) }
    }
}

/// Whether a model gets the memory it needs.
enum MemoryRoom {
    static var free: Double { max(0, Double(os_proc_available_memory()) - heldBack) }

    /// The switch in Settings: models may take more than the usual 6 GB.
    static let moreKey = "hub.moreMemory"
    static let usual = 6_442_450_944.0
    private static let ram = Double(ProcessInfo.processInfo.physicalMemory)
    /// A 12 GB iPhone: in Game Mode iOS allows the app 8 GB there.
    static let canGrow = ram > 11.0 * 1_073_741_824 && ram < 13.0 * 1_073_741_824

    /// What iOS allows the app now, used or not.
    static var limit: Double { DiagnosticsCenter.snapshot().limitMB * 1_048_576 }
    static var heldBack: Double { heldBack(of: limit) }
    /// The part of the limit models leave alone: what's over 6 GB, or with the switch on, what
    /// the phone itself needs (it runs out of real memory before an app gets to 8 GB).
    static func heldBack(of limit: Double) -> Double {
        guard canGrow else { return 0 }
        return max(0, limit - (UserDefaults.standard.bool(forKey: moreKey) ? ram * 0.66 : usual))
    }

    /// With the switch on, what a GGUF may take: 7.1 GB of 11.3. Its file doesn't count towards
    /// the app's limit (a 3.6 GB one added 4 MB), so the phone's own memory is what ends it.
    static var inPlace: UInt64? {
        canGrow && UserDefaults.standard.bool(forKey: moreKey) ? UInt64(ram * 0.63) : nil
    }

    /// Weights, the chat and what the engine takes on top.
    static func needs(_ m: LocalModel, context: Int) -> Double? {
        var s = m.plainSpec
        s.contextTokens = context
        return ModelFit.ramNeeded(s)
    }

    /// The error when a model that needs more than there is free can't be loaded, with the
    /// longest context that would fit. nil: memory isn't what's wrong. `surely`: only when the
    /// weights and the chat alone are more than there is.
    static func short(_ m: LocalModel, context: Int, free: Double, surely: Bool = false) -> Error? {
        guard let need = needs(m, context: context), need - (surely ? ModelFit.overheadBytes : 0) > free else { return nil }
        let fits = ContextChoice.options(m).last { $0.tokens < context && (needs(m, context: $0.tokens) ?? .infinity) <= free }
        DiagnosticsCenter.shared.log("memory: \(m.name) needs \(Int(need / 1e6)) MB at \(context) tokens, \(Int(free / 1e6)) MB free, \(fits.map { "\($0.tokens) would fit" } ?? "no size fits")")
        return Stopped(Trouble(.memory, needs: need, free: free, fits: fits?.tokens))
    }
}
