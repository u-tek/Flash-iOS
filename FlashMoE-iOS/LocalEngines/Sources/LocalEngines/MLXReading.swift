/*
 * MLXReading.swift — reads a prompt into an MLX model, keeping what it has read: the next
 * prompt that starts the same goes on from there, where the library would read all of it again
 * for every reply.
 *
 * A model whose cache can drop its end keeps the one of the last reply. Others (recurrent
 * layers, sliding windows) go on from copies: after what every chat starts with, after the
 * user's last message, after the last tool result.
 */

import Foundation
import MLX
import MLXLMCommon

/// Used from inside the model container only, one reply at a time.
final class MLXReading: @unchecked Sendable {
    private struct Copy {
        var place: ReadPlace
        var tokens: [Int32]
        /// The photos in it, in order.
        var photos: [String]
        var cache: [KVCache]
        var state: LMOutput.State?
    }
    /// What the reply's own pass goes on with.
    struct Rest {
        var input: LMInput
        var cache: [KVCache]
        var state: LMOutput.State?
    }

    private var copies: [Copy] = []
    private var last: Copy?
    private var starts: SavedStarts?
    private let contextTokens: Int

    init(_ folder: URL, contextTokens: Int) {
        self.contextTokens = contextTokens
        // the cache's kind goes with the context, so a start read for another one doesn't fit
        starts = SavedStarts(file: folder.appendingPathComponent("config.json").path, engine: "mlx33-\(contextTokens)", ending: "safetensors")
    }

    /// How many of `tokens` needn't be read again.
    func known(_ tokens: [Int32], photos: [String]) -> Int {
        let kept = copies.filter { fits($0, tokens, photos) }.map(\.tokens.count).max() ?? 0
        let live = last.map { $0.photos == photos ? same($0.tokens, tokens) : 0 } ?? 0
        return max(kept, live, starts?.best(for: tokens)?.tokens.count ?? 0)
    }

    /// Reads `input` (its tokens are `tokens`, its last photo ends at `photosEnd`) up to `until`,
    /// stopping at `stops` to keep what's read so far.
    func read(_ input: LMInput, tokens: [Int32], photos: [String], photosEnd: Int, stops: [(at: Int, place: ReadPlace)], until: Int,
              parameters: GenerateParameters, context: ModelContext) throws -> Rest {
        let end = min(until, tokens.count - 1)   // the reply's own pass needs a token to start from
        var cache: [KVCache] = [], state: LMOutput.State?, at = 0

        let live = last
        last = nil
        copies.removeAll { !fits($0, tokens, photos) && $0.place != .start }
        // photos are read all at once: what was read has to hold every one of them
        let copy = copies.filter { $0.tokens.count <= end && $0.tokens.count >= photosEnd && fits($0, tokens, photos) }.max { $0.tokens.count < $1.tokens.count }
        if let live, live.photos == photos {
            let keep = min(same(live.tokens, tokens), end)
            let extra = (live.cache.first?.offset ?? 0) - keep
            if keep > copy?.tokens.count ?? 0, keep >= photosEnd, extra >= 0, dropsItsEnd(live.cache), canTrimPromptCache(live.cache, numTokens: extra) {
                if extra > 0 { trimPromptCache(live.cache, numTokens: extra) }
                (cache, state, at) = (live.cache, live.state, keep)
            }
        }
        if at == 0, let copy {
            (cache, state, at) = (copy.cache.map { $0.copy() }, copy.state, copy.tokens.count)
        }
        if photos.isEmpty, let s = starts?.best(for: tokens), s.tokens.count > at, s.tokens.count <= end {
            let began = Date()
            let saved = try? loadPromptCacheSnapshot(url: s.file)
            let far = saved?.cache.map(\.offset).max()   // recurrent layers may not count
            let well = far == s.tokens.count || far == 0
            starts?.opened(s, well: well)
            LocalEngineHooks.log("MLX start of the chat \(well ? "opened in \(seconds(since: began)) s" : "couldn't be opened")")
            if well, let saved {
                (cache, state, at) = (saved.cache, saved.state, s.tokens.count)
                if !dropsItsEnd(cache) { keep(.start, tokens, at, [], cache, state) }
            }
        }
        if at == 0 { cache = try context.model.newCache(parameters: parameters) }
        LocalEngineHooks.log("MLX prompt \(tokens.count) tokens, \(at) read before, room for \(contextTokens)\(photos.isEmpty ? "" : ", \(photos.count) photos")")

        for stop in stops.filter({ $0.at > at && $0.at >= photosEnd && $0.at < end }) + [(at: end, place: nil as ReadPlace?)] {
            let place = stop.place ?? stops.first { $0.at == end }?.place
            while at < stop.at {
                if Task.isCancelled {
                    last = Copy(place: .message, tokens: Array(tokens[..<at]), photos: photos, cache: cache, state: state)
                    throw CancellationError()
                }
                // photos are read in one go with the text around them
                let new = at == 0 && !photos.isEmpty
                let to = new ? stop.at : min(stop.at, at + 2048)
                state = try step(input, tokens[at..<to], photos: new, cache: cache, state: state, parameters: parameters, context: context)
                eval(cache)
                at = to
            }
            guard let place else { continue }
            if !dropsItsEnd(cache) { keep(place, tokens, at, photos, cache, state) }
            if place == .start, photos.isEmpty {
                let (c, s) = (cache, state)
                starts?.keep(Array(tokens[..<at]), bytes: bytes(cache)) { try savePromptCache(url: $0, cache: c, state: s); return true }
            }
        }
        last = Copy(place: .message, tokens: Array(tokens[..<at]), photos: photos, cache: cache, state: state)
        return Rest(input: LMInput(text: text(tokens[at...], like: input)), cache: cache, state: state)
    }

    // MARK: Pieces

    private func step(_ input: LMInput, _ part: ArraySlice<Int32>, photos: Bool, cache: [KVCache], state: LMOutput.State?,
                      parameters: GenerateParameters, context: ModelContext) throws -> LMOutput.State? {
        var piece = text(part, like: input)
        if photos, let mask = input.text.mask { piece = .init(tokens: piece.tokens, mask: mask[.ellipsis, ..<part.count]) }
        let whole = LMInput(text: piece, image: photos ? input.image : nil)
        switch try context.model.prepare(whole, cache: cache, state: state, prefill: parameters.prefill) {
        case .tokens(let rest):
            return context.model(rest.tokens.ndim == 1 ? rest[text: .newAxis] : rest, cache: cache, state: state).state
        case .logits(let out):
            return out.state
        }
    }

    /// Tokens in the shape the model's own processor gives them.
    private func text(_ tokens: ArraySlice<Int32>, like input: LMInput) -> LMInput.Text {
        let a = MLXArray(Array(tokens))
        return .init(tokens: input.text.tokens.ndim == 2 ? a.reshaped(1, -1) : a)
    }

    private func same(_ a: [Int32], _ b: [Int32]) -> Int { zip(a, b).prefix { $0 == $1 }.count }

    private func fits(_ c: Copy, _ tokens: [Int32], _ photos: [String]) -> Bool {
        c.photos == photos && c.tokens.count < tokens.count && tokens.starts(with: c.tokens)
    }

    /// Whether everything read is still in the cache, so that its end can be dropped.
    private func dropsItsEnd(_ cache: [KVCache]) -> Bool {
        guard let first = cache.first else { return false }
        return cache.allSatisfy { c in
            c.offset == first.offset && (type(of: c) == KVCacheSimple.self || (c is RotatingKVCache && (c.maxSize ?? 0) >= contextTokens))
        }
    }

    private func bytes(_ cache: [KVCache]) -> Int { cache.reduce(0) { $0 + $1.state.reduce(0) { $0 + $1.nbytes } } }

    private func keep(_ place: ReadPlace, _ tokens: [Int32], _ count: Int, _ photos: [String], _ cache: [KVCache], _ state: LMOutput.State?) {
        copies.removeAll { !$0.place.stays(after: place) }
        if copies.last?.tokens.count == count { return }
        guard memoryLeft() > bytes(cache) * 2 + 400 << 20 else { return }
        copies.append(Copy(place: place, tokens: Array(tokens[..<count]), photos: photos, cache: cache.map { $0.copy() }, state: state))
    }
}
