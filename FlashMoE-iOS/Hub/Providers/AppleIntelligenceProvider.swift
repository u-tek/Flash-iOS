/*
 * AppleIntelligenceProvider.swift — Apple's on-device foundation model (iOS 26
 * FoundationModels). Free, private, no download; needs Apple Intelligence turned on.
 * Its context is small (~4k tokens), so older turns are summarised into the
 * instructions and trimmed.
 */

import Foundation
import HubKit
#if canImport(FoundationModels)
import FoundationModels
#endif

enum AppleIntelligence {
    /// Prompt and reply together.
    static let contextTokens = 4096
    /// A guess at how fast it is, on the slow side.
    static let pace = ModelPace(reads: 700, writes: 25)

    /// nil when available, otherwise why not.
    static var unavailableReason: String? {
#if canImport(FoundationModels)
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: return "This iPhone doesn't support Apple Intelligence."
            case .appleIntelligenceNotEnabled: return "Turn on Apple Intelligence in Settings."
            case .modelNotReady: return "Apple Intelligence is still downloading its model."
            @unknown default: return "Apple Intelligence is unavailable."
            }
        }
#else
        return "Needs iOS 26."
#endif
    }
}

struct AppleIntelligenceProvider: ChatProvider {
    func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
#if canImport(FoundationModels)
                do {
                    if let why = AppleIntelligence.unavailableReason { throw ProviderError(why) }
                    let prompt = request.messages.last.map { LocalEngineProvider.userText($0) } ?? ""
                    var instructions = (request.system ?? "").isEmpty ? "You are a helpful assistant. Answer clearly; use Markdown when it helps." : request.system!
                    let history = request.messages.dropLast().filter { $0.role == .user || $0.role == .assistant }
                    if !history.isEmpty {
                        var lines: [String] = []
                        for m in history {
                            lines.append("\(m.role == .user ? "User" : "Assistant"): \(m.text)")
                        }
                        var transcript = lines.joined(separator: "\n")
                        if transcript.count > 6000 { transcript = "…" + String(transcript.suffix(6000)) }
                        instructions += "\n\nThe conversation so far:\n" + transcript
                    }
                    let session = LanguageModelSession(instructions: instructions)
                    var sent = ""
                    for try await snapshot in session.streamResponse(to: prompt) {
                        let full = snapshot.content
                        if full.hasPrefix(sent) {
                            let delta = String(full.dropFirst(sent.count))
                            if !delta.isEmpty { continuation.yield(.text(delta)) }
                        } else {
                            continuation.yield(.text(full))
                        }
                        sent = full
                    }
                    continuation.yield(.done(.endTurn))
                    continuation.finish()
                } catch is CancellationError {
                    continuation.yield(.done(.cancelled))
                    continuation.finish()
                } catch LanguageModelSession.GenerationError.exceededContextWindowSize {
                    continuation.finish(throwing: ProviderError("This is longer than Apple Intelligence’s \(AppleIntelligence.contextTokens / 1024)K context window. Pick another model, or start a new chat."))
                } catch {
                    continuation.finish(throwing: error)
                }
#else
                continuation.finish(throwing: ProviderError("Apple Intelligence needs iOS 26."))
#endif
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
