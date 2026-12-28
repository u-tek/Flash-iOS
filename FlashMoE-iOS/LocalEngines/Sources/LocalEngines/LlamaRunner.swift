/*
 * LlamaRunner.swift — runs a GGUF file with llama.cpp (Metal). One model at a
 * time. The KV cache is kept between replies: a follow-up only processes the
 * tokens that differ from what the cache already holds. Models with running state
 * (Qwen3.5, LFM3...) can't drop the end of what they read; they go on from a copy of that
 * state, made where the last message ended.
 *
 * Chats are formatted with the GGUF's own Jinja chat template, the same way the MLX
 * engine does it. Where that can't be rendered: llama_chat_apply_template (llama.cpp's
 * built-in list of formats, picked from the template), then ChatML.
 *
 * Tools: the template is rendered with the tools, and calls are read back with MLX's parsers for
 * the dialect that template teaches (Qwen XML, JSON, Gemma...). Special tokens are left
 * out of a reply, except the ones a call is written with (MiniCPM5's "<function").
 *
 * Photos: when the download has a vision file (mmproj), llama.cpp's mtmd reads
 * them. A chat with photos is processed chunk by chunk (text, photo, text...);
 * chunks the KV cache already holds are kept, so a photo is encoded once per chat.
 *
 * Mood: a direction is added to the middle layers while an answer is written (LlamaMoods.swift).
 * With none, no call is made for it and the graph is the one it always was.
 *
 * Speed: the next tokens are guessed, by a helper file (GuessAhead.swift) or from the chat
 * itself (RepeatedWords.swift), and checked several at a time. Every reply starts with a few
 * tokens without guesses: when they turn out no faster on this device, they stop.
 */

import Foundation
import llama
import MLXLMCommon
#if os(iOS)
import os
#endif

public actor LlamaRunner {
    public static let shared = LlamaRunner()
    /// A second, small model that reads web pages for the chosen one; let go after each question.
    public static let reader = LlamaRunner()

    private var model: OpaquePointer?
    private var ctx: OpaquePointer?
    private var vocab: OpaquePointer?
    private var path: String?
    private var template: String?
    private var nCtx = 4096
    /// The context asked for when it was loaded (nCtx is what there was memory for).
    private var wantedCtx = 0
    /// What of the file's own settings was changed when it was loaded.
    private var settings: [String: Int] = [:]
    /// The special tokens this model writes tool calls with; found on first use.
    private var callMarks: Set<llama_token>?
    /// Tokens written as something else; found on first use.
    private var calledOtherwise: [llama_token: [UInt8]]?
    /// Tokens the KV cache holds, in order (chats without photos).
    private var cached: [llama_token] = []
    /// The vision encoder, when the download has an mmproj file.
    private var mtmd: OpaquePointer?
    private var visionPath: String?
    /// The small model that guesses the next tokens, when the download has one.
    private var ahead: GuessAhead?
    private var helperPath: String?
    /// The helper asked for couldn't be used: not tried again until another model is loaded.
    private var helperRefused = false
    /// Seconds a token took without the helper (the last few), and with it (lately).
    private var plainPace: [Double] = []
    private var guessPace: (seconds: Double, tokens: Double, passes: Int) = (0, 0, 0)
    /// The most tokens guessed from the chat itself when there's no helper; 0: this model can't.
    private var repeats = 0
    private static let mostRepeats = 8
    /// Copies of the running state, in the order of their places.
    private var marks: [Mark] = []
    private struct Mark {
        var place: ReadPlace
        var position: Int
        var state: [UInt8]
    }
    /// What the KV cache holds for a chat with photos: one key and width per chunk.
    private var cachedChunks: [(key: String, nPos: Int32)] = []

    /// What this model read at the start of earlier chats, on disk.
    private var starts: SavedStarts?

    /// A mood is being added to what's decoded (LlamaMoods.swift).
    private var isSteered = false
    /// From where on the cache was written in a mood, and which one. In any other it's read
    /// again from there: without a mood, nothing of one is left.
    private var moodFrom: (position: Int, id: String)?
    /// For finding this model's moods; only while that's being done.
    private var moods: LlamaMoods?

    private static let backend: Void = {
        let note: @convention(c) (ggml_log_level, UnsafePointer<CChar>?, UnsafeMutableRawPointer?) -> Void = { level, text, _ in
            guard let text else { return }
            if level == GGML_LOG_LEVEL_INFO, strstr(text, "has tensor") != nil || strstr(text, "GPU name") != nil {   // the GPU's matrix cores
                LocalEngineHooks.log("llama.cpp: " + String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            guard level == GGML_LOG_LEVEL_ERROR || level == GGML_LOG_LEVEL_WARN, LlamaRunner.complaints < 60,
                  strstr(text, "BOS token") == nil else { return }   // tokenize() drops the second one
            LlamaRunner.complaints += 1
            LocalEngineHooks.log("llama.cpp: " + String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        llama_log_set(note, nil)
        mtmd_helper_log_set(note, nil)
        llama_backend_init()
    }()

    /// llama.cpp's warnings and errors logged since the last load (some models have thousands).
    nonisolated(unsafe) private static var complaints = 0

    public var loadedPath: String? { path }
    /// Whether the loaded model reads photos.
    public var readsImages: Bool { mtmd != nil }

    /// `vision`: the mmproj GGUF next to the model, if the download has one.
    /// `helper`: a DFlash2 GGUF made for this model; without room for it, the model runs alone.
    /// `settings`: numbers to use instead of the file's own ("dory2.num_loops": 2).
    public func load(_ path: String, contextTokens: Int = 4096, vision: String? = nil, helper: String? = nil,
                     settings: [String: Int] = [:]) throws {
        if self.path == path, ctx != nil, visionPath == vision, wantedCtx == contextTokens, self.settings == settings,
           helperPath == helper || helperRefused { return }
        unload()
        _ = Self.backend
        Self.complaints = 0
        let began = Date()
        let bytes = ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0
        LocalEngineHooks.log("GGUF load \((path as NSString).lastPathComponent), \(bytes >> 20) MB, context \(contextTokens)\(vision == nil ? "" : ", with vision")\(Self.words(settings))")
        var mp = llama_model_default_params()
        mp.n_gpu_layers = 999
        mp.progress_callback = { share, _ in LocalEngineHooks.loading(Double(share)); return true }
        let changes = settings.map(Self.change) + [llama_model_kv_override()]   // the empty one ends the list
        let opened = changes.withUnsafeBufferPointer { list in
            mp.kv_overrides = settings.isEmpty ? nil : list.baseAddress
            return llama_model_load_from_file(path, mp)
        }
        guard let m = opened else {
            LocalEngineHooks.log("GGUF load failed")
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
        var guesser: GuessAhead?
        if let helper {
            guesser = Self.hasRoom(for: helper) ? GuessAhead(path: helper) : nil
            if guesser == nil { LocalEngineHooks.log("GGUF goes without its helper model") }
        }
        cp.n_rs_seq = UInt32(max(guesser?.most ?? 0, Self.mostRepeats))   // wrong guesses are taken back
        // the most rows of scores one pass gives; for a whole batch of them, 500 MB would be set aside
        cp.n_outputs_max = cp.n_rs_seq + 1
        LocalEngineHooks.log("GGUF weights open, making the context")
        var made = llama_init_from_model(m, cp)
        while made == nil, guesser != nil || cp.n_ctx > 4096 {
            LocalEngineHooks.log("GGUF no memory for a context of \(cp.n_ctx)")
            if guesser != nil {   // without the helper, then
                guesser = nil
                cp.n_rs_seq = UInt32(Self.mostRepeats)
                cp.n_outputs_max = cp.n_rs_seq + 1
            } else {   // half of it, then
                cp.n_ctx = max(4096, cp.n_ctx / 2)
            }
            made = llama_init_from_model(m, cp)
        }
        guard let c = made else {
            llama_model_free(m)
            throw LocalEngineError("Not enough memory for this model's \(cp.n_ctx)-token context.")
        }
        model = m
        wantedCtx = contextTokens
        self.settings = settings
        ctx = c
        vocab = llama_model_get_vocab(m)
        self.path = path
        nCtx = Int(llama_n_ctx(c))
        template = llama_model_chat_template(m, nil).map { String(cString: $0) }
        cached = []
        cachedChunks = []
        marks = []
        // how far back a model can go is part of what's saved
        starts = SavedStarts(file: path, engine: "b13361-\(llama_n_rs_seq(c))\(Self.words(settings))", ending: "start")
        repeats = canTakeBack ? Self.mostRepeats : min(Self.mostRepeats, Int(llama_n_rs_seq(c)))
        if let guesser, guesser.start(with: c) {
            ahead = guesser
            LocalEngineHooks.log("GGUF helper model on, up to \(guesser.most) guesses")
        } else if guesser != nil {
            LocalEngineHooks.log("GGUF helper model doesn't fit this model")
        }
        helperPath = helper
        helperRefused = helper != nil && ahead == nil
        plainPace = []
        guessPace = (0, 0, 0)
        if let vision {
            var vp = mtmd_context_params_default()
            vp.use_gpu = true
            vp.n_threads = threads
            vp.print_timings = false
            vp.warmup = false
            guard let v = mtmd_init_from_file(vision, m, vp) else {
                unload()
                throw LocalEngineError("llama.cpp couldn't open this model's vision file (mmproj).")
            }
            mtmd = v
            visionPath = vision
        }
        LocalEngineHooks.log("GGUF loaded in \(seconds(since: began)) s, context \(nCtx), \(threads) threads")
    }

    public func unload() {
        if model != nil { LocalEngineHooks.log("GGUF unload") }
        moods = nil   // a context of this model, too
        moodFrom = nil
        isSteered = false
        if let mtmd { mtmd_free(mtmd) }
        ahead?.stop()   // it reads the context: gone before that is
        ahead = nil
        helperPath = nil
        helperRefused = false
        if let ctx { llama_free(ctx) }
        if let model { llama_model_free(model) }
        ctx = nil; model = nil; vocab = nil; path = nil; template = nil; cached = []; callMarks = nil; calledOtherwise = nil
        settings = [:]
        mtmd = nil; visionPath = nil; cachedChunks = []; marks = []; starts = nil
    }

    /// ", dory2.num_loops 2"
    private static func words(_ settings: [String: Int]) -> String {
        settings.sorted { $0.key < $1.key }.map { ", \($0.key) \($0.value)" }.joined()
    }

    private static func change(_ setting: (key: String, value: Int)) -> llama_model_kv_override {
        var o = llama_model_kv_override()
        o.tag = LLAMA_KV_OVERRIDE_TYPE_INT
        withUnsafeMutableBytes(of: &o.key) { room in
            room.copyBytes(from: setting.key.utf8.prefix(room.count - 1))
        }
        o.val_i64 = Int64(setting.value)
        return o
    }

    /// Whether the helper fits beside the model just opened, with enough left to write with.
    private static func hasRoom(for helper: String) -> Bool {
        #if os(iOS)
        let bytes = ((try? FileManager.default.attributesOfItem(atPath: helper))?[.size] as? NSNumber)?.intValue ?? 0
        return bytes > 0 && memoryLeft() > bytes * 3 / 2 + 900 << 20
        #else
        return true
        #endif
    }

    // MARK: Prompt

    /// The chat in the model's format, ending where the assistant's reply starts.
    /// `marker`: put in front of a message once per photo it carries.
    func format(_ messages: [LocalMessage], marker: String? = nil, thinking: Bool = false) -> String {
        if InklingChat.speaks(template) { return InklingChat.prompt(messages, thinking: thinking, marker: marker) }
        let flat = messages.map { m -> (String, String) in
            let photos = marker.map { String(repeating: $0, count: m.images.count) + (m.images.isEmpty ? "" : "\n") } ?? ""
            switch m.role {
            case "tool": return ("user", "Result of \(m.toolName ?? "the tool"):\n\(m.content)")
            case "system", "assistant", "user": return (m.role, photos + m.content)
            default: return ("user", photos + m.content)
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

    /// Whether this model can drop the end of what it has read and go on from there. Models
    /// with recurrent layers can't, so reading a half-typed message early gains nothing.
    public var canTakeBack: Bool {
        guard let model else { return false }
        return !llama_model_is_recurrent(model) && !llama_model_is_hybrid(model)
    }

    /// Past this many tokens read, there's no new start to look for.
    private static let longestStart = 12_000

    /// Drops everything read from `position` on. Returns where reading has to go on: there,
    /// or at the last mark before it, or at the start.
    private func goBack(to position: Int, ctx: OpaquePointer) -> Int {
        let mem = llama_get_memory(ctx)
        if llama_memory_seq_rm(mem, 0, llama_pos(position), -1) { return position }
        while let m = marks.last {
            if m.position <= position,
               llama_state_seq_set_data_ext(ctx, m.state, m.state.count, 0, UInt32(LLAMA_STATE_SEQ_FLAGS_PARTIAL_ONLY)) > 0,
               llama_memory_seq_rm(mem, 0, llama_pos(m.position), -1) { return m.position }
            marks.removeLast()
        }
        llama_memory_clear(mem, true)
        return 0
    }

    /// Copies the running state as it is now, with everything up to `position` read.
    /// The copies of places that come after this one go: they are from earlier turns.
    private func mark(_ position: Int, _ place: ReadPlace, ctx: OpaquePointer) {
        let flags = UInt32(LLAMA_STATE_SEQ_FLAGS_PARTIAL_ONLY)
        let size = llama_state_seq_get_size_ext(ctx, 0, flags)
        marks.removeAll { !$0.place.stays(after: place) }
        if marks.last?.position == position { return }
        guard size > 0, size < 200 << 20, memoryLeft() > size + 400 << 20 else { return }
        let state = [UInt8](unsafeUninitializedCapacity: size) { buf, n in
            n = llama_state_seq_get_data_ext(ctx, buf.baseAddress, size, 0, flags)
        }
        if state.count == size { marks.append(Mark(place: place, position: position, state: state)) }
    }

    /// The chat as the model reads it. `tools`: whether it's told about them (some templates can't).
    private func prompt(_ messages: [LocalMessage], tools: [[String: any Sendable]]?, marker: String?,
                        thinking: Bool) -> (text: String, tools: Bool) {
        if InklingChat.speaks(template) {
            if let tools, !tools.isEmpty {
                return (InklingChat.prompt(messages, tools: tools, thinking: thinking, marker: marker), true)
            }
            return (format(messages, marker: marker, thinking: thinking), false)
        }
        if let tools, !tools.isEmpty, let r = render(messages, tools: tools, marker: marker, thinking: thinking) { return (r, true) }
        if let r = render(messages, tools: [], marker: marker, thinking: thinking) { return (r, false) }
        // an empty think block is how these templates say "don't think"
        let closed = !thinking && template?.contains("enable_thinking") == true && template?.contains("<think>") == true
        return (format(messages, marker: marker, thinking: thinking) + (closed ? "<think>\n\n</think>\n\n" : ""), false)
    }

    /// How much of `tokens` every chat with these instructions and tools starts with.
    private func commonStart(_ messages: [LocalMessage], tools: [[String: any Sendable]]?, thinking: Bool, of tokens: [llama_token]) -> Int {
        let head = Array(messages.prefix { $0.role == "system" })
        guard !head.isEmpty || tools?.isEmpty == false else { return 0 }
        func same(_ a: [llama_token], _ b: [llama_token]) -> Int { zip(a, b).prefix { $0 == $1 }.count }
        let two = ["a", "1"].map { tokenize(prompt(head + [LocalMessage(role: "user", content: $0)], tools: tools, marker: nil, thinking: thinking).text) }
        return min(same(two[0], two[1]), same(two[0], tokens))
    }

    /// The prompt with a think block it opened closed again: the answer comes next.
    private static func pastThinking(_ prompt: String) -> String {
        prompt.hasSuffix("<think>\n") ? prompt + "\n</think>\n\n" : prompt.hasSuffix("<think>") ? prompt + "</think>" : prompt
    }

    /// With `maxTokens` 0 it only reads: what it can keep for when the last message is finished.
    public func generate(_ messages: [LocalMessage], tools: [[String: any Sendable]]? = nil, options: LocalOptions,
                         onEvent: @escaping @Sendable (LocalEvent) -> Void) throws {
        guard let ctx, let vocab else { throw LocalEngineError("No GGUF model is loaded.") }
        let photos = mtmd != nil && messages.contains(where: { !$0.images.isEmpty })
        let marker = photos ? String(cString: mtmd_default_marker()) : nil
        var calls: ToolCallProcessor?
        let inkling = InklingChat.speaks(template)
        var (text, told) = prompt(messages, tools: tools, marker: marker, thinking: options.thinking)
        if !options.goesOn.isEmpty {
            text = Self.pastThinking(text) + options.goesOn
        }
        if told, !inkling {
            let fmt = template.flatMap { t in
                Self.sameCalls.contains { t.contains($0.key) } ? .xmlFunction : ToolCallFormat.inferred(fromChatTemplate: t)
            } ?? .json
            calls = ToolCallProcessor(format: fmt, tools: tools)
        }
        let out = Output(calls: calls, inkling: inkling ? InklingChat.Reader(onEvent: onEvent) : nil, onEvent: onEvent)
        // the template opened the think block itself: say so, or the thinking reads as the answer
        let opened = text.hasSuffix("<think>\n") || text.hasSuffix("<think>")
        if opened { onEvent(.text("<think>\n")) }
        var part = options.steering.map { _ in SteeredPart(opened: opened) }
        defer { steer(nil, from: 0, ctx: ctx) }
        if photos, let mtmd {
            if options.maxTokens == 0 { return }
            try generateWithPhotos(text, files: messages.flatMap(\.images), mtmd: mtmd, ctx: ctx, vocab: vocab,
                                   options: options, part: part, out: out)
            return
        }
        cachedChunks = []
        let tokens = tokenize(text)
        guard !tokens.isEmpty else { throw LocalEngineError("The prompt came out empty.") }
        if tokens.count >= nCtx - 16 { throw LocalEngineError.full(nCtx) }

        // Models with recurrent layers go on from marks only: the end of the start every chat
        // shares, and the ends of messages. A prompt for a message still being typed stops
        // where that message begins.
        let marked = !canTakeBack
        let ends = marked ? tokens.indices.filter { llama_vocab_is_eog(vocab, tokens[$0]) }.map { $0 + 1 } : []
        let settled = ends.last ?? 0
        let onlyReads = options.maxTokens == 0
        let until = onlyReads && marked ? ends.dropLast().last ?? 0 : tokens.count
        if until == 0 { return }

        // keep the part of the KV cache that matches this prompt
        var common = 0
        while common < cached.count, common < until, cached[common] == tokens[common] { common += 1 }
        if let moodFrom, moodFrom.id != options.steering?.id { common = min(common, moodFrom.position) }
        if common == until, onlyReads { return }
        if common == tokens.count { common -= 1 }   // the last prompt token must be decoded for logits
        let mem = llama_get_memory(ctx)
        if cached.isEmpty { marks = [] }
        common = goBack(to: common, ctx: ctx)
        if let m = moodFrom, common <= m.position { moodFrom = nil }
        ahead?.forget(from: common)
        if let starts, let s = starts.best(for: tokens), s.tokens.count > common, s.tokens.count <= until {
            llama_memory_clear(mem, true)
            ahead?.forget(from: 0)
            marks = []
            moodFrom = nil
            let began = Date()
            var got = [llama_token](repeating: 0, count: s.tokens.count), n = 0
            let well = llama_state_seq_load_file(ctx, s.file.path, 0, &got, got.count, &n) > 0 && got == s.tokens
            self.starts?.opened(s, well: well)
            common = well ? s.tokens.count : 0
            if common == 0 { llama_memory_clear(mem, true) } else if marked { mark(common, .start, ctx: ctx) }
            LocalEngineHooks.log("GGUF start of the chat \(common == 0 ? "couldn't be opened" : "opened in \(seconds(since: began)) s")")
        }
        cached = Array(tokens.prefix(common))
        LocalEngineHooks.log("GGUF prompt \(until) tokens, \(common) read before, room for \(nCtx)")

        // a new start: read up to its end first, to keep it
        let shared = common < Self.longestStart ? commonStart(messages, tools: tools, thinking: options.thinking, of: tokens) : 0
        let stops = [(shared, ReadPlace.start), (onlyReads ? until : settled, messages.last?.role == "user" ? .message : .tool)]
            .filter { $0.0 > common && $0.0 <= until && ($0.1 != .start || $0.0 >= SavedStarts.shortest) && (marked || $0.1 == .start) }
        // a mood begins with the last token of the prompt: the reply's first word comes from it
        let turn = part?.isOn == true && !onlyReads ? tokens.count - 1 : until
        var prompt = tokens
        var i = common
        while i < until {
            if Task.isCancelled {
                cached = Array(tokens.prefix(i))   // read so far: the next message may start the same
                throw CancellationError()
            }
            LocalEngineHooks.pausePoint()
            if i == turn, !steer(options.steering, from: i, ctx: ctx) { part = nil }
            let n = min(512, (stops.first { $0.0 > i }?.0 ?? until) - i, i < turn ? turn - i : .max)
            let rc = prompt.withUnsafeMutableBufferPointer { bp in
                llama_decode(ctx, llama_batch_get_one(bp.baseAddress! + i, Int32(n)))
            }
            if rc != 0 {
                llama_memory_clear(mem, true)
                cached = []
                LocalEngineHooks.log("GGUF error \(rc) at prompt token \(i)")
                throw LocalEngineError("llama.cpp couldn't process the prompt (error \(rc)).")
            }
            ahead?.read(n, at: i)
            i += n
            for s in stops where s.0 == i {
                if marked { mark(i, s.1, ctx: ctx) }
                if s.1 == .start {
                    let read = Array(tokens.prefix(i))
                    starts?.keep(read, bytes: llama_state_seq_get_size(ctx, 0)) { llama_state_seq_save_file(ctx, $0.path, 0, read, read.count) > 0 }
                }
            }
        }
        if onlyReads {
            cached = Array(tokens.prefix(until))
            return
        }
        cached = tokens
        LocalEngineHooks.log("GGUF prompt read")

        var next = NextToken(picking(options))
        var batch = llama_batch_init(Int32(max(ahead?.most ?? 0, repeats) + 1), 0, 1)
        defer { llama_batch_free(batch) }

        var pending: [UInt8] = []
        var generated = 0
        var said = repeats > 0 ? RepeatedWords(tokens) : nil
        if ahead == nil { guessPace = (0, 0, 0) }   // how well it goes depends on the reply
        var passes = 0, guessed = 0
        var taken = 4.0   // guesses taken a pass, lately
        var isGuessing = LocalEngineHooks.guesses != false
        var scores: [LocalTokenScore] = []
        let start = Date()
        var pace = WritingPace()

        /// Writes out the token just picked.
        func write(_ tok: llama_token) {
            next.wrote(Int(tok))
            said?.add(tok)
            part?.wrote(Self.piece(tok, vocab: vocab, special: true))
            if options.scores, out.inkling == nil || (out.isAnswering && !isControl(tok, vocab)),
               let s = score(tok, next: &next, vocab: vocab) { scores.append(s) }
            emit(tok, vocab: vocab, pending: &pending, out: out)
            generated += 1
            if let p = pace.progress(generated) { onEvent(p) }
        }

        var tok: llama_token = 0
        tok = pick(&next, row: -1, ctx: ctx, vocab: vocab)
        while generated < options.maxTokens, cached.count < nCtx - 1, !Task.isCancelled {
            if llama_vocab_is_eog(vocab, tok) { break }
            write(tok)
            LocalEngineHooks.pausePoint()

            // the token, and what may come after it, in one pass
            let at = cached.count
            let room = min(options.maxTokens - generated, nCtx - 2 - at, Int(taken * 2) + 3)
            let passStart = DispatchTime.now().uptimeNanoseconds
            let guesses: [llama_token] = passes < Self.plainPasses || !isGuessing ? []
                : ahead?.guess(after: tok, at: at, most: room, temperature: 0).map(\.token) ?? said?.guess(most: min(repeats, room)) ?? []
            batch.n_tokens = Int32(1 + guesses.count)
            for i in 0...guesses.count {
                batch.token[i] = i == 0 ? tok : guesses[i - 1]
                batch.pos[i] = llama_pos(at + i)
                batch.n_seq_id[i] = 1
                batch.seq_id[i]![0] = 0
                batch.logits[i] = 1
            }
            if let on = part?.isOn, on != isSteered, !steer(on ? options.steering : nil, from: at, ctx: ctx) { part = nil }
            let rc = llama_decode(ctx, batch)
            if rc != 0 { LocalEngineHooks.log("GGUF error \(rc) after \(generated) tokens"); break }
            cached.append(tok)
            passes += 1
            guessed += guesses.count

            // the model's own choice after each token: as long as the guess was the same, go on
            var right = 0
            while true {
                tok = pick(&next, row: Int32(right), ctx: ctx, vocab: vocab)
                guard right < guesses.count, tok == guesses[right], !llama_vocab_is_eog(vocab, tok),
                      generated < options.maxTokens else { break }
                write(tok)
                cached.append(tok)
                right += 1
            }
            let modelDone = DispatchTime.now().uptimeNanoseconds
            if right < guesses.count {   // the wrong ones were read too: take them back
                let from = goBack(to: cached.count, ctx: ctx)
                if from < cached.count {   // read again what went with them, and guess no more
                    LocalEngineHooks.log("GGUF couldn't take back a guess after \(generated) tokens")
                    ahead?.stop()
                    ahead = nil
                    (said, repeats) = (nil, 0)
                    guard read(cached, from: from, ctx: ctx) else {
                        llama_memory_clear(mem, true)
                        cached = []
                        break
                    }
                }
            }
            ahead?.read(1 + right, at: at)
            if guesses.isEmpty {
                if passes > 1 { plainPace = plainPace.suffix(8) + [Double(modelDone - passStart) / 1e9] }   // the first one warms up
            } else {
                taken += (Double(right) - taken) / 8
                if keepsGuessing(Double(DispatchTime.now().uptimeNanoseconds - passStart) / 1e9, tokens: right + 1) == false {
                    if ahead != nil, isSteered {   // it was made for the model as it is: back for the next reply
                        isGuessing = false
                        guessPace = (0, 0, 0)
                    } else if let ahead {
                        ahead.stop()
                        self.ahead = nil
                        helperRefused = true
                        guessPace = (0, 0, 0)
                    } else {
                        said = nil   // for this reply
                    }
                }
            }
        }
        if !pending.isEmpty { out.text(String(decoding: pending, as: UTF8.self)) }
        out.finish()
        if options.scores { onEvent(.scores(scores)) }
        let secs = Date().timeIntervalSince(start)
        let perPass = guessed == 0 ? "" : String(format: ", %.1f a pass (%d guessed)", Double(generated) / Double(passes), guessed)
        LocalEngineHooks.log("GGUF wrote \(generated) tokens in \(String(format: "%.1f", secs)) s\(perPass)\(Task.isCancelled ? ", stopped" : "")")
        onEvent(.stats(promptTokens: tokens.count, generatedTokens: generated,
                       tokensPerSecond: secs > 0 ? Double(generated) / secs : 0))
    }

    /// Reads `tokens` from `from` on again. False when it fails.
    private func read(_ tokens: [llama_token], from: Int, ctx: OpaquePointer) -> Bool {
        var tokens = tokens
        for i in stride(from: from, to: tokens.count, by: 512) {
            LocalEngineHooks.pausePoint()
            let ok = tokens.withUnsafeMutableBufferPointer {
                llama_decode(ctx, llama_batch_get_one($0.baseAddress! + i, Int32(min(512, $0.count - i)))) == 0
            }
            if !ok { return false }
        }
        return true
    }

    /// Adds a mood to what's decoded from `position` on; nil: no more. False when it can't be added.
    @discardableResult
    private func steer(_ mood: LocalSteering?, from position: Int, ctx: OpaquePointer) -> Bool {
        guard let mood else {
            if isSteered { LocalSteering.stop(ctx) }
            isSteered = false
            return true
        }
        isSteered = mood.add(to: ctx)
        if isSteered, moodFrom == nil { moodFrom = (position, mood.id) }
        if !isSteered { LocalEngineHooks.log("GGUF couldn't add the mood") }
        return isSteered
    }

    /// Passes without guesses at the start of every reply, to time the model alone.
    private static let plainPasses = 4

    /// Counts one pass with guesses. False once they've been no faster than the model alone.
    private func keepsGuessing(_ seconds: Double, tokens: Int) -> Bool {
        guessPace = (guessPace.seconds * 0.98 + seconds, guessPace.tokens * 0.98 + Double(tokens), guessPace.passes + 1)
        guard guessPace.passes % (self.ahead == nil ? 16 : 40) == 0, plainPace.count >= 3 else { return true }
        let alone = plainPace.sorted()[plainPace.count / 2]
        let ahead = guessPace.seconds / guessPace.tokens
        let faster = ahead < alone
        if guessPace.passes == (self.ahead == nil ? 16 : 40) || !faster {
            LocalEngineHooks.log(String(format: "GGUF %@: %.1f ms a token with it, %.1f without%@",
                                        self.ahead == nil ? "guessing from the chat" : "helper", ahead * 1000, alone * 1000,
                                        faster ? "" : LocalEngineHooks.guesses == true ? ", kept for the test" : ", let go"))
        }
        return faster || LocalEngineHooks.guesses == true
    }

    /// The next token, from row `row` of the last pass (-1: its last).
    private func pick(_ next: inout NextToken, row: Int32, ctx: OpaquePointer, vocab: OpaquePointer) -> llama_token {
        guard let scores = llama_get_logits_ith(ctx, row) else { return llama_vocab_eos(vocab) }
        return llama_token(next.pick(UnsafeBufferPointer(start: scores, count: Int(llama_vocab_n_tokens(vocab)))))
    }

    /// How sure the model was of the token just picked.
    private func score(_ tok: llama_token, next: inout NextToken, vocab: OpaquePointer) -> LocalTokenScore? {
        guard let r = next.odds(Int(tok), rivals: LocalTokenScore.rivalCount) else { return nil }
        // special tokens as text, so the end of the thinking can be found
        func text(_ t: llama_token) -> String { String(decoding: Self.piece(t, vocab: vocab, special: true), as: UTF8.self) }
        return LocalTokenScore(text: text(tok), probability: r.probability,
                               rivals: r.rivals.map { (text(llama_token($0.id)), $0.probability) })
    }

    private static func piece(_ tok: llama_token, vocab: OpaquePointer, special: Bool) -> [UInt8] {
        var buf = [CChar](repeating: 0, count: 64)
        var n = llama_token_to_piece(vocab, tok, &buf, Int32(buf.count), 0, special)
        if n < 0 {
            buf = [CChar](repeating: 0, count: Int(-n))
            n = llama_token_to_piece(vocab, tok, &buf, Int32(buf.count), 0, special)
        }
        let bytes = buf.prefix(Int(max(0, n))).map { UInt8(bitPattern: $0) }
        // indentation: a run of spaces is one token, which some files write as it is stored
        if n >= 3, n % 3 == 0, bytes.starts(with: space), llama_vocab_get_attr(vocab, tok).rawValue & LLAMA_TOKEN_ATTR_USER_DEFINED.rawValue != 0,
           stride(from: 0, to: bytes.count, by: 3).allSatisfy({ bytes[$0..<($0 + 3)].elementsEqual(space) }) {
            return [UInt8](repeating: 0x20, count: bytes.count / 3)
        }
        return bytes
    }
    /// "▁", how a tokenizer stores a space.
    private static let space: [UInt8] = [0xE2, 0x96, 0x81]

    /// Tool calls that read like Qwen's but for what's around them: ZAYA's.
    private static let sameCalls = ["<zyphra_tool_call>": "<tool_call>", "</zyphra_tool_call>": "</tool_call>"]

    /// Tokens of this model's tool calls, and what the reader of the calls knows them as.
    private func otherwise(_ vocab: OpaquePointer) -> [llama_token: [UInt8]] {
        if let calledOtherwise { return calledOtherwise }
        var found: [llama_token: [UInt8]] = [:]
        for (theirs, ours) in Self.sameCalls where template?.contains(theirs) == true {
            let t = tokenize(theirs).filter { $0 != llama_vocab_bos(vocab) }
            if t.count == 1 { found[t[0]] = Array(ours.utf8) }
        }
        calledOtherwise = found
        return found
    }

    private func marks(_ vocab: OpaquePointer) -> Set<llama_token> {
        if let callMarks { return callMarks }
        let words = ["tool", "TOOL", "function", "param", "arg", "ARG", "CALL_ID", "escape", "|\"|"]
        var found: Set<llama_token> = []
        for t in 0..<llama_vocab_n_tokens(vocab)
        where llama_vocab_get_attr(vocab, t).rawValue & LLAMA_TOKEN_ATTR_CONTROL.rawValue != 0 {
            let text = Self.tokenText(vocab, t)
            if words.contains(where: { text.contains($0) }), !text.contains("response") { found.insert(t) }
        }
        callMarks = found
        return found
    }

    private func isControl(_ t: llama_token, _ vocab: OpaquePointer) -> Bool {
        llama_vocab_get_attr(vocab, t).rawValue & LLAMA_TOKEN_ATTR_CONTROL.rawValue != 0
    }

    private func emit(_ tok: llama_token, vocab: OpaquePointer, pending: inout [UInt8], out: Output) {
        if let reader = out.inkling, isControl(tok, vocab) {
            if !pending.isEmpty { reader.write(String(decoding: pending, as: UTF8.self)); pending = [] }
            reader.mark(Self.tokenText(vocab, tok))
            return
        }
        if out.calls != nil, let name = otherwise(vocab)[tok] {
            pending += name
        } else {
            pending += Self.piece(tok, vocab: vocab, special: out.calls != nil && marks(vocab).contains(tok))
        }
        let text = Self.takeCompleteUTF8(&pending)
        if !text.isEmpty { out.text(text) }
    }

    /// The reply's text, with tool calls taken out of it when the chat has tools.
    final class Output {
        let calls: ToolCallProcessor?
        let inkling: InklingChat.Reader?
        let onEvent: @Sendable (LocalEvent) -> Void
        init(calls: ToolCallProcessor?, inkling: InklingChat.Reader? = nil, onEvent: @escaping @Sendable (LocalEvent) -> Void) {
            self.calls = calls; self.inkling = inkling; self.onEvent = onEvent
        }
        /// False while the model writes something that isn't the answer (Inkling only).
        var isAnswering: Bool { inkling?.isAnswering ?? true }
        func text(_ s: String) {
            if let inkling { inkling.write(s); return }
            guard let calls else { onEvent(.text(s)); return }
            if let shown = calls.processChunk(s), !shown.isEmpty { onEvent(.text(shown)) } else { onEvent(.held(s)) }
        }
        func finish() {
            inkling?.finish()
            guard let calls else { return }
            if let rest = calls.processEOS(returnBufferedText: true), !rest.isEmpty { onEvent(.text(rest)) }
            for c in calls.toolCalls {
                let json = (try? JSONEncoder().encode(c.function.arguments)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
                onEvent(.toolCall(LocalToolCall(id: c.id, name: c.function.name, argumentsJSON: json)))
            }
        }
    }

    // MARK: Tools

    /// The chat through the GGUF's own Jinja template, with the tools if there are any. Nil
    /// when the template is missing or can't be rendered here (the chat then goes without tools).
    func render(_ messages: [LocalMessage], tools: [[String: any Sendable]], marker: String?, thinking: Bool) -> String? {
        guard let template, let vocab else { return nil }
        do {
            let msgs = messages.map { m -> [String: any Sendable] in
                let photos = marker.map { String(repeating: $0, count: m.images.count) + (m.images.isEmpty ? "" : "\n") } ?? ""
                var d: [String: any Sendable] = ["role": m.role, "content": photos + m.content]
                if !m.toolCalls.isEmpty {
                    d["tool_calls"] = m.toolCalls.map { c -> [String: any Sendable] in
                        ["type": "function", "id": c.id ?? "",
                         "function": ["name": c.name, "arguments": Self.jsonObject(c.argumentsJSON)] as [String: any Sendable]]
                    }
                }
                if m.role == "tool" {
                    d["tool_call_id"] = m.toolCallId ?? ""
                    d["name"] = m.toolName ?? ""
                }
                return d
            }
            let s = try ChatTemplate.render(template, messages: msgs, tools: tools, thinking: thinking,
                                            bos: Self.tokenText(vocab, llama_vocab_bos(vocab)),
                                            eos: Self.tokenText(vocab, llama_vocab_eos(vocab)))
            return s.isEmpty ? nil : s
        } catch {
            LocalEngineHooks.log("GGUF chat template not usable here: \(error)")
            return nil
        }
    }

    static func tokenText(_ vocab: OpaquePointer, _ tok: llama_token) -> String {
        guard tok >= 0, let p = llama_vocab_get_text(vocab, tok) else { return "" }
        return String(cString: p)
    }

    /// A tool call's JSON arguments as a dictionary (templates iterate over them).
    static func jsonObject(_ json: String) -> [String: any Sendable] {
        guard let o = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return [:] }
        return o.mapValues(sendable)
    }

    static func sendable(_ v: Any) -> any Sendable {
        switch v {
        case let s as String: return s
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
            return n.doubleValue.rounded() == n.doubleValue && abs(n.doubleValue) < 1e15 ? n.intValue : n.doubleValue
        case let a as [Any]: return a.map(sendable)
        case let d as [String: Any]: return d.mapValues(sendable)
        default: return Optional<String>.none as any Sendable
        }
    }

    /// How the next token is picked: as asked, or the way the model's maker recommends
    /// (kept in the GGUF; 0.7 and 0.95 when it says nothing).
    private func picking(_ options: LocalOptions) -> NextToken.Settings {
        if options.lively {
            typealias L = LocalOptions.Lively
            return NextToken.Settings(temperature: L.temperature, topP: L.topP, topK: L.topK, minP: L.minP, penalty: L.penalty, penaltyLast: L.last)
        }
        var p = NextToken.Settings(temperature: options.temperature ?? 0.7, topP: options.topP ?? 0.95)
        guard options.temperature == nil else { return p }
        if ["temp", "top_p", "top_k", "min_p"].allSatisfy({ recommended($0) == nil }) {   // its makers say nothing: llama.cpp's own
            p.topK = 40
            p.minP = 0.05
        }
        if let t = recommended("temp") { p.temperature = t }
        if options.topP == nil, let v = recommended("top_p") { p.topP = v }
        if let r = recommended("penalty_repeat"), r > 0, r != 1 {
            p.penalty = r
            let last = Int(recommended("penalty_last_n") ?? 64)
            p.penaltyLast = last < 0 ? .max : last
        }
        if let k = recommended("top_k"), k > 0 { p.topK = Int(k) }
        if let m = recommended("min_p"), m > 0 { p.minP = m }
        return p
    }

    /// One of the model's own sampling settings.
    private func recommended(_ name: String) -> Float? {
        guard let model else { return nil }
        var buf = [CChar](repeating: 0, count: 64)
        guard llama_model_meta_val_str(model, "general.sampling.\(name)", &buf, buf.count) >= 0 else { return nil }
        return Float(String(cString: buf)).flatMap { $0.isFinite ? $0 : nil }
    }

    // MARK: Photos

    /// A chat with photos: the prompt is cut into text and photo chunks by mtmd; the
    /// chunks the KV cache already holds (same text, same photo file) are kept.
    private func generateWithPhotos(_ text: String, files: [URL], mtmd: OpaquePointer, ctx: OpaquePointer,
                                    vocab: OpaquePointer, options: LocalOptions, part mood: SteeredPart?, out: Output) throws {
        cached = []
        ahead?.forget(from: 0)   // it guesses for text alone
        LocalEngineHooks.log("GGUF prompt with \(files.count) photos")

        // the photos, in prompt order
        var bitmaps: [OpaquePointer?] = []
        defer { bitmaps.forEach { if let b = $0 { mtmd_bitmap_free(b) } } }
        var keys: [String] = []
        for url in files {
            let w = mtmd_helper_bitmap_init_from_file(mtmd, url.path, false, mtmd_helper_init_opt_default())
            if let v = w.video_ctx { mtmd_helper_video_free(v) }
            guard let b = w.bitmap else { throw LocalEngineError("Couldn't read the photo \(url.lastPathComponent).") }
            bitmaps.append(b)
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
            keys.append("photo:\(url.path):\(size)")
        }

        // the template may already start with BOS; don't add a second one
        let bos = llama_vocab_bos(vocab)
        let bosText = bos >= 0 ? llama_vocab_get_text(vocab, bos).map { String(cString: $0) } ?? "" : ""
        let addSpecial = bosText.isEmpty || !text.hasPrefix(bosText)
        guard let chunks = mtmd_input_chunks_init() else { throw LocalEngineError("Out of memory.") }
        defer { mtmd_input_chunks_free(chunks) }
        let rc: Int32 = text.withCString { cstr in
            var input = mtmd_input_text(text: cstr, text_len: strlen(cstr), add_special: addSpecial, parse_special: true)
            return bitmaps.withUnsafeBufferPointer { bp in
                mtmd_tokenize(mtmd, chunks, &input, bp.baseAddress, bp.count)
            }
        }
        if rc != 0 { throw LocalEngineError("llama.cpp couldn't prepare the photos (error \(rc)).") }

        // one key per chunk: its tokens, or which photo it is
        let count = mtmd_input_chunks_size(chunks)
        var items: [(key: String, nPos: Int32, chunk: OpaquePointer)] = []
        var photo = 0
        var promptTokens = 0
        for i in 0..<count {
            guard let c = mtmd_input_chunks_get(chunks, i) else { continue }
            let key: String
            if mtmd_input_chunk_get_type(c) == MTMD_INPUT_CHUNK_TYPE_TEXT {
                var n = 0
                let toks = mtmd_input_chunk_get_tokens_text(c, &n)
                key = "text:" + (0..<n).map { String(toks![$0]) }.joined(separator: ",")
            } else {
                key = photo < keys.count ? keys[photo] : "photo:\(photo)"
                photo += 1
            }
            promptTokens += mtmd_input_chunk_get_n_tokens(c)
            items.append((key: key, nPos: mtmd_input_chunk_get_n_pos(c), chunk: c))
        }
        guard !items.isEmpty else { throw LocalEngineError("The prompt came out empty.") }
        let totalPos = items.reduce(Int32(0)) { $0 + $1.nPos }
        if Int(totalPos) >= nCtx - 16 {
            throw LocalEngineError("This chat is longer than the model’s \(nCtx / 1024)K context window. Pick a bigger one in Settings, or start a new chat.")
        }

        // keep the chunks the cache holds; the last chunk is always processed (for logits)
        var common = 0
        while common < cachedChunks.count, common < items.count - 1, cachedChunks[common].key == items[common].key { common += 1 }
        var nPast = items.prefix(common).reduce(Int32(0)) { $0 + $1.nPos }
        let mem = llama_get_memory(ctx)
        if cachedChunks.isEmpty { marks = [] }
        let back = goBack(to: Int(nPast), ctx: ctx)
        while common > 0, Int(nPast) > back {
            common -= 1
            nPast -= items[common].nPos
        }
        if Int(nPast) != back {   // between two chunks' starts: read it all
            llama_memory_clear(mem, true)
            common = 0
            nPast = 0
        }
        cachedChunks = items.prefix(common).map { (key: $0.key, nPos: $0.nPos) }

        for i in common..<items.count {
            try Task.checkCancellation()
            LocalEngineHooks.pausePoint()
            var newPast: llama_pos = nPast   // the helper adds to it
            let r = mtmd_helper_eval_chunk_single(mtmd, ctx, items[i].chunk, nPast, 0, 512, i == items.count - 1, &newPast)
            if r != 0 {
                llama_memory_clear(mem, true)
                cachedChunks = []
                throw LocalEngineError("llama.cpp couldn't process the \(items[i].key.hasPrefix("photo") ? "photo" : "prompt") (error \(r)).")
            }
            nPast = newPast
            cachedChunks.append((key: items[i].key, nPos: items[i].nPos))
            if i == items.count - 2, !canTakeBack { mark(Int(nPast), .message, ctx: ctx) }
        }

        var part = mood
        var next = NextToken(picking(options))
        var batch = llama_batch_init(1, 0, 1)
        defer { llama_batch_free(batch) }
        var pending: [UInt8] = []
        var generated = 0
        var scores: [LocalTokenScore] = []
        let start = Date()
        var pace = WritingPace()
        while generated < options.maxTokens, Int(nPast) < nCtx - 1, !Task.isCancelled {
            let tok = pick(&next, row: -1, ctx: ctx, vocab: vocab)
            if llama_vocab_is_eog(vocab, tok) { break }
            next.wrote(Int(tok))
            if options.scores, out.inkling == nil || (out.isAnswering && !isControl(tok, vocab)), let s = score(tok, next: &next, vocab: vocab) { scores.append(s) }
            emit(tok, vocab: vocab, pending: &pending, out: out)
            part?.wrote(Self.piece(tok, vocab: vocab, special: true))
            generated += 1
            if let p = pace.progress(generated) { out.onEvent(p) }
            LocalEngineHooks.pausePoint()
            batch.n_tokens = 1
            batch.token[0] = tok
            batch.pos[0] = nPast
            batch.n_seq_id[0] = 1
            batch.seq_id[0]![0] = 0
            batch.logits[0] = 1
            // the reply is read again for the next one: no need to know where the mood began
            if let on = part?.isOn, on != isSteered, !steer(on ? options.steering : nil, from: 0, ctx: ctx) { part = nil }
            let rc = llama_decode(ctx, batch)
            if rc != 0 {
                if generated == 1 { throw LocalEngineError("llama.cpp couldn't continue after the photo (error \(rc)).") }
                break
            }
            nPast += 1
        }
        // the reply isn't one of the prompt's chunks: the next prompt's last chunk replaces it
        if !pending.isEmpty { out.text(String(decoding: pending, as: UTF8.self)) }
        out.finish()
        if options.scores { out.onEvent(.scores(scores)) }
        let secs = Date().timeIntervalSince(start)
        out.onEvent(.stats(promptTokens: promptTokens, generatedTokens: generated,
                       tokensPerSecond: secs > 0 ? Double(generated) / secs : 0))
    }

    // MARK: Moods

    public var inside: Inside? {
        guard let model else { return nil }
        var buf = [CChar](repeating: 0, count: 64)
        guard llama_model_meta_val_str(model, "general.architecture", &buf, buf.count) >= 0 else { return nil }
        return Inside(architecture: String(cString: buf), layers: Int(llama_model_n_layer(model)), width: Int(llama_model_n_embd(model)))
    }

    /// What `layers` of the loaded model pass on while it reads `answer` as its own reply to
    /// `question`: a row per layer, each the average over the answer. Only for models in
    /// HubKit's MoodVectors.engines. `endMoods()` when all is done.
    public func moodRows(_ answer: String, to question: String, layers: ClosedRange<Int>) throws -> [Float] {
        let start = answerStart(question)
        return try finder().rows(tokenize(start + answer), from: tokenize(start).count, layers: layers)
    }

    /// A short reply with a mood added, and how likely its words are to the model without it.
    public func moodReply(to question: String, steering: LocalSteering?, maxTokens: Int) throws -> (text: String, likelihoods: [Double]) {
        guard let vocab else { throw LocalEngineError("No GGUF model is loaded.") }
        let r = try finder().reply(to: tokenize(answerStart(question)), steering: steering, most: maxTokens,
                                   settings: picking(LocalOptions()))
        return (String(decoding: r.tokens.flatMap { Self.piece($0, vocab: vocab, special: false) }, as: UTF8.self), r.likelihoods)
    }

    public func endMoods() { moods = nil }

    private func answerStart(_ question: String) -> String {
        Self.pastThinking(prompt([LocalMessage(role: "user", content: question)], tools: nil, marker: nil, thinking: false).text)
    }

    private func finder() throws -> LlamaMoods {
        if let moods { return moods }
        guard let model, let vocab, let ctx else { throw LocalEngineError("No GGUF model is loaded.") }
        guard let m = LlamaMoods(model: model, vocab: vocab, threads: llama_n_threads(ctx)) else {
            throw LocalEngineError("Not enough memory to find this model’s moods.")
        }
        moods = m
        return m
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
