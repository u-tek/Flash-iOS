/*
 * LlamaRunner.swift — runs a GGUF file with llama.cpp (Metal). One model at a
 * time. The KV cache is kept between replies: a follow-up only processes the
 * tokens that differ from what the cache already holds.
 *
 * Chats are formatted with the model's own template through
 * llama_chat_apply_template (llama.cpp's built-in list of formats, picked from
 * the template in the GGUF), falling back to ChatML.
 */

import Foundation
import llama

public actor LlamaRunner {
    public static let shared = LlamaRunner()

    private var model: OpaquePointer?
    private var ctx: OpaquePointer?
    private var vocab: OpaquePointer?
    private var path: String?
    private var template: String?
    private var nCtx = 4096
    /// Tokens the KV cache holds, in order.
    private var cached: [llama_token] = []

    private static let backend: Void = {
        llama_log_set({ _, _, _ in }, nil)
        llama_backend_init()
    }()

    public var loadedPath: String? { path }

    public func load(_ path: String, contextTokens: Int = 4096) throws {
        if self.path == path, ctx != nil { return }
        unload()
        _ = Self.backend
        var mp = llama_model_default_params()
        mp.n_gpu_layers = 999
        guard let m = llama_model_load_from_file(path, mp) else {
            throw LocalEngineError("llama.cpp couldn't open this GGUF file (it may be an architecture this llama.cpp build doesn't know, or too big for memory).")
        }
        var cp = llama_context_default_params()
        cp.n_ctx = UInt32(contextTokens)
        cp.n_batch = 512
        cp.n_ubatch = 512
        // the performance cores only: on 2 big + 4 small cores (A20 Pro), threads on the
        // small ones hold the big ones back at every sync point
        var perf: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let p = sysctlbyname("hw.perflevel0.physicalcpu", &perf, &size, nil, 0) == 0 && perf > 0
            ? Int(perf) : ProcessInfo.processInfo.activeProcessorCount - 2
        let threads = Int32(max(2, min(6, p)))
        cp.n_threads = threads
        cp.n_threads_batch = threads
        guard let c = llama_init_from_model(m, cp) else {
            llama_model_free(m)
            throw LocalEngineError("Not enough memory for this model's \(contextTokens)-token context.")
        }
        model = m
        ctx = c
        vocab = llama_model_get_vocab(m)
        self.path = path
        nCtx = Int(llama_n_ctx(c))
        template = llama_model_chat_template(m, nil).map { String(cString: $0) }
        cached = []
    }

    public func unload() {
        if let ctx { llama_free(ctx) }
        if let model { llama_model_free(model) }
        ctx = nil; model = nil; vocab = nil; path = nil; template = nil; cached = []
    }

    // MARK: Prompt

    /// The chat in the model's format, ending where the assistant's reply starts.
    func format(_ messages: [LocalMessage]) -> String {
        let flat = messages.map { m -> (String, String) in
            switch m.role {
            case "tool": return ("user", "Result of \(m.toolName ?? "the tool"):\n\(m.content)")
            case "system", "assistant", "user": return (m.role, m.content)
            default: return ("user", m.content)
            }
        }
        let roles = flat.map { strdup($0.0) }
        let contents = flat.map { strdup($0.1) }
        defer { roles.forEach { free($0) }; contents.forEach { free($0) } }
        var chat = zip(roles, contents).map { llama_chat_message(role: UnsafePointer($0), content: UnsafePointer($1)) }
        let total = flat.reduce(0) { $0 + $1.1.utf8.count } * 2 + 512

        func apply(_ tmpl: UnsafePointer<CChar>?) -> String? {
            var buf = [CChar](repeating: 0, count: total)
            var n = llama_chat_apply_template(tmpl, &chat, chat.count, true, &buf, Int32(buf.count))
            if n > Int32(buf.count) {
                buf = [CChar](repeating: 0, count: Int(n) + 1)
                n = llama_chat_apply_template(tmpl, &chat, chat.count, true, &buf, Int32(buf.count))
            }
            guard n > 0 else { return nil }
            return String(decoding: buf.prefix(Int(n)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        let formatted: String?
        if let t = template { formatted = t.withCString { apply($0) } } else { formatted = apply(nil) }
        if let formatted { return formatted }
        // ChatML, which most recent models use
        return flat.map { "<|im_start|>\($0.0)\n\($0.1)<|im_end|>\n" }.joined() + "<|im_start|>assistant\n"
    }

    func tokenize(_ text: String) -> [llama_token] {
        guard let vocab else { return [] }
        let len = Int32(text.utf8.count)
        var tokens = [llama_token](repeating: 0, count: Int(len) + 8)
        var n = llama_tokenize(vocab, text, len, &tokens, Int32(tokens.count), true, true)
        if n < 0 {
            tokens = [llama_token](repeating: 0, count: Int(-n))
            n = llama_tokenize(vocab, text, len, &tokens, Int32(tokens.count), true, true)
        }
        var out = Array(tokens.prefix(Int(max(0, n))))
        // the template may already start with the BOS text
        let bos = llama_vocab_bos(vocab)
        if out.count >= 2, out[0] == bos, out[1] == bos { out.removeFirst() }
        return out
    }

    // MARK: Generate

    public func generate(_ messages: [LocalMessage], options: LocalOptions,
                         onEvent: @Sendable (LocalEvent) -> Void) throws {
        guard let ctx, let vocab else { throw LocalEngineError("No GGUF model is loaded.") }
        let tokens = tokenize(format(messages))
        guard !tokens.isEmpty else { throw LocalEngineError("The prompt came out empty.") }
        if tokens.count >= nCtx - 16 {
            throw LocalEngineError("This chat no longer fits the model's \(nCtx)-token context. Start a new chat.")
        }

        // keep the part of the KV cache that matches this prompt
        var common = 0
        while common < cached.count, common < tokens.count, cached[common] == tokens[common] { common += 1 }
        if common == tokens.count { common -= 1 }   // the last prompt token must be decoded for logits
        let mem = llama_get_memory(ctx)
        if !llama_memory_seq_rm(mem, -1, llama_pos(common), -1) {
            llama_memory_clear(mem, true)
            common = 0
        }
        cached = Array(cached.prefix(common))

        var prompt = tokens
        var i = common
        while i < prompt.count {
            try Task.checkCancellation()
            LocalEngineHooks.pausePoint()
            let n = min(512, prompt.count - i)
            let rc = prompt.withUnsafeMutableBufferPointer { bp in
                llama_decode(ctx, llama_batch_get_one(bp.baseAddress! + i, Int32(n)))
            }
            if rc != 0 {
                llama_memory_clear(mem, true)
                cached = []
                throw LocalEngineError("llama.cpp couldn't process the prompt (error \(rc)).")
            }
            i += n
        }
        cached = tokens

        let smpl = llama_sampler_chain_init(llama_sampler_chain_default_params())
        defer { llama_sampler_free(smpl) }
        llama_sampler_chain_add(smpl, llama_sampler_init_top_p(options.topP, 1))
        llama_sampler_chain_add(smpl, llama_sampler_init_temp(options.temperature))
        llama_sampler_chain_add(smpl, llama_sampler_init_dist(UInt32.random(in: 0...UInt32.max)))

        var pending: [UInt8] = []
        var generated = 0
        let start = Date()
        while generated < options.maxTokens, cached.count < nCtx - 1, !Task.isCancelled {
            let tok = llama_sampler_sample(smpl, ctx, -1)
            if llama_vocab_is_eog(vocab, tok) { break }
            var buf = [CChar](repeating: 0, count: 64)
            var n = llama_token_to_piece(vocab, tok, &buf, Int32(buf.count), 0, false)
            if n < 0 {
                buf = [CChar](repeating: 0, count: Int(-n))
                n = llama_token_to_piece(vocab, tok, &buf, Int32(buf.count), 0, false)
            }
            pending += buf.prefix(Int(max(0, n))).map { UInt8(bitPattern: $0) }
            let text = Self.takeCompleteUTF8(&pending)
            if !text.isEmpty { onEvent(.text(text)) }
            generated += 1
            LocalEngineHooks.pausePoint()
            var t = tok
            if llama_decode(ctx, llama_batch_get_one(&t, 1)) != 0 { break }
            cached.append(tok)
        }
        if !pending.isEmpty { onEvent(.text(String(decoding: pending, as: UTF8.self))) }
        let secs = Date().timeIntervalSince(start)
        onEvent(.stats(promptTokens: tokens.count, generatedTokens: generated,
                       tokensPerSecond: secs > 0 ? Double(generated) / secs : 0))
    }

    /// Takes the bytes that form whole UTF-8 characters, leaving a split character's start.
    static func takeCompleteUTF8(_ bytes: inout [UInt8]) -> String {
        var cut = bytes.count
        var i = bytes.count - 1
        var back = 0
        while i >= 0, back < 4 {
            let b = bytes[i]
            if b & 0xC0 == 0x80 { i -= 1; back += 1; continue }
            let need = b >= 0xF0 ? 4 : b >= 0xE0 ? 3 : b >= 0xC0 ? 2 : 1
            if bytes.count - i < need { cut = i }
            break
        }
        let s = String(decoding: bytes[..<cut], as: UTF8.self)
        bytes.removeFirst(cut)
        return s
    }
}
