/*
 * FlashMoEEngine.m — iOS wrapper for the Flash-MoE inference engine
 *
 * Unity build: includes infer.m directly (with CHAT_MODE to suppress main()).
 * Provides the C API defined in FlashMoEEngine.h for Swift/SwiftUI integration.
 *
 * Single-instance design: iOS memory constraints mean only one model at a time.
 * The FlashMoEContext struct holds all state, wrapping infer.m's static globals.
 */

#define CHAT_MODE 1  // suppress main() in infer.m

#import <Foundation/Foundation.h>

// Route the engine's NSLog output to stderr. On a device NSLog only reaches the
// unified log, which the user cannot read without a Mac; stderr is captured by
// the Diagnostics screen (FMDiagnostics.c) into a file that survives jetsam kills.
static void FMEngineLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void FMEngineLog(NSString *format, ...) {
    va_list ap;
    va_start(ap, format);
    NSString *s = [[NSString alloc] initWithFormat:format arguments:ap];
    va_end(ap);
    fprintf(stderr, "%s\n", [s UTF8String]);
}
#define NSLog FMEngineLog

// Unity build — include the entire inference engine
// This gives us access to all static functions and globals
#include "../../metal_infer/infer.m"

#include "FlashMoEEngine.h"
#include "utf8_stream.h"
#include <stdatomic.h>
#include <os/proc.h>

// ============================================================================
// FlashMoEContext — wraps engine state for the public C API
// ============================================================================

#define FLASHMOE_RIVALS 5
static void mark_free(void);

struct FlashMoEContext {
    // Lifecycle state
    int loaded;                    // 1 if a model is loaded
    atomic_int cancelled;          // 1 if generation should stop

    // Model resources (owned)
    WeightFile *wf;
    Vocabulary *vocab;
    int *layer_fds;                // [num_layers] file descriptors for expert layers
    int *layer_fds_cold_local;     // [num_layers] cold file descriptors
    void **layer_mmaps;            // [num_layers] mmap'd expert data
    size_t *layer_mmap_sizes;      // [num_layers] mmap sizes
    void **layer_states;           // [num_layers] linear attention state
    KVCache **kv_caches;           // [num_layers] KV caches for full attention
    float *hidden;                 // [hidden_dim] working buffer
    float *logits;                 // [vocab_size] logits buffer

    // How sure the last token was (flashmoe_set_scores)
    int score_on;
    float score_p;                 // probability of the token written, before temperature
    int rival_count;
    int rival_ids[FLASHMOE_RIVALS];
    float rival_p[FLASHMOE_RIVALS];
    uint16_t *final_norm_w;        // pointer into wf (not owned)
    int K;                         // num experts per token

    // Conversation state (for KV cache reuse)
    int current_pos;               // sequence position for RoPE (persists across turns)
    int turn_count;                // 0 = fresh session, >0 = has history
    int last_token;                // last sampled token of the previous turn: shown to the
                                   // user but never fed through the model (-1 = none)
    Utf8Stream utf8;               // holds back half a UTF-8 character between tokens
    uint64_t prefix_key;           // identifies model files + expert variant for the prompt cache

    // Generation stats
    double tokens_per_second;
    int tokens_generated;
    double total_time_ms;
    double ttft_ms;

    // Error state
    char last_error[512];
};

static uint64_t prefix_model_key(const char *model_path, const FlashMoEConfig *config);
static int s_turn_im;   // prompt cache: token id of <|im_start|> (-2 = look up again)

// ============================================================================
// Shader loading for iOS — find shaders.metal in the app bundle
// ============================================================================

// Override the shader search path for iOS: look in the app bundle first
static NSString *flashmoe_find_shader_source(void) {
    NSError *error = nil;
    NSString *src = nil;

    // 1. Try app bundle (iOS deployment)
    NSString *bundlePath = [[NSBundle mainBundle] pathForResource:@"shaders" ofType:@"metal"];
    if (bundlePath) {
        src = [NSString stringWithContentsOfFile:bundlePath encoding:NSUTF8StringEncoding error:&error];
        if (src) return src;
    }

    // 2. Try relative paths (macOS development / testing)
    NSArray *paths = @[@"shaders.metal", @"metal_infer/shaders.metal"];
    for (NSString *p in paths) {
        src = [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:&error];
        if (src) return src;
    }

    return nil;
}

// ============================================================================
// tokenize_continuation_turn — local copy for iOS
// (The original is inside #ifndef CHAT_MODE in infer.m, excluded by our #define)
// ============================================================================

static int g_flashmoe_reasoning_off = 0;

void flashmoe_set_reasoning_off(int off) { g_flashmoe_reasoning_off = off ? 1 : 0; }

// The previous turn's last sampled token (normally <|im_end|>) was shown but never fed
// through the model, so the cached state ends inside the assistant reply. Feed that
// token (if it was content) and <|im_end|> first, then the new user turn: the history
// then reads exactly like the chat template's "...reply<|im_end|>\n<|im_start|>user\n...".
// Whether the prompt's last few tokens open a think block that is still open.
static int flashmoe_prompt_ends_in_think(const PromptTokens *pt) {
    for (int i = pt->count - 1; i >= 0 && i >= pt->count - 3; i--) {
        if ((int)pt->ids[i] == THINK_END_TOKEN) return 0;
        if ((int)pt->ids[i] == THINK_START_TOKEN) return 1;
    }
    return 0;
}

static PromptTokens *flashmoe_tokenize_continuation_turn(const char *user_content, int last_token, int raw) {
    const char *prefix = "<|im_end|>\n<|im_start|>user\n";
    const char *suffix = "<|im_end|>\n<|im_start|>assistant\n";
    if (raw) {
        // the caller wrote the whole continuation (closing marker, turns, generation prompt)
        prefix = "";
        suffix = "";
    } else if (g_cfg.hc_count > 1) {
        // Qwen4 chat encoding: the generation prompt always opens a think block
        suffix = g_flashmoe_reasoning_off ? "<|im_end|>\n<|im_start|>assistant\n<think></think>"
                                          : "<|im_end|>\n<|im_start|>assistant\n<think>";
    }

    size_t prompt_len = strlen(prefix) + strlen(user_content) + strlen(suffix) + 1;
    char *prompt = malloc(prompt_len);
    if (!prompt) return NULL;
    snprintf(prompt, prompt_len, "%s%s%s", prefix, user_content, suffix);
    PromptTokens *pt = encode_prompt_text_to_tokens(prompt);
    free(prompt);
    if (pt && last_token >= 0 && last_token != EOS_TOKEN_1 && last_token != EOS_TOKEN_2) {
        uint32_t *ids = malloc((size_t)(pt->count + 1) * sizeof(uint32_t));
        if (!ids) { free(pt->ids); free(pt); return NULL; }
        ids[0] = (uint32_t)last_token;
        memcpy(ids + 1, pt->ids, (size_t)pt->count * sizeof(uint32_t));
        free(pt->ids);
        pt->ids = ids;
        pt->count += 1;
    }
    return pt;
}

// ============================================================================
// Sampling. Qwen warns that greedy decoding repeats itself; its recommended
// settings are temperature 0.7, top-k 20, top-p 0.8 (0.6 / 20 / 0.95 when
// thinking). Override with FLASH_MOE_TEMP / _TOP_K / _TOP_P; TEMP=0 is greedy.
// ============================================================================

static float flashmoe_env_float(const char *name, float fallback) {
    const char *e = getenv(name);
    return (e && *e) ? (float)atof(e) : fallback;
}

#define FLASHMOE_RECENT 256
static int g_lively = 0;
static int g_recent[FLASHMOE_RECENT], g_recent_count = 0;
static uint16_t *g_held = NULL; static int g_held_n = 0;   // how often each token is among them

void flashmoe_set_lively(int on) {
    if (on && !g_lively) { g_recent_count = 0; if (g_held) memset(g_held, 0, (size_t)g_held_n * sizeof(uint16_t)); }
    g_lively = on;
}

static int flashmoe_wrote(int token) {
    if (!g_lively || !g_held || token < 0 || token >= g_held_n) return token;
    int *slot = &g_recent[g_recent_count % FLASHMOE_RECENT];
    if (g_recent_count >= FLASHMOE_RECENT && g_held[*slot] > 0) g_held[*slot]--;
    *slot = token; g_held[token]++; g_recent_count++;
    return token;
}

static int flashmoe_sample(const float *logits, int n) {
    static float temp = -1, top_p = 0; static int top_k = 0;
    if (temp < 0) {
        temp = flashmoe_env_float("FLASH_MOE_TEMP", 0.7f);
        top_k = (int)flashmoe_env_float("FLASH_MOE_TOP_K", 20);
        top_p = flashmoe_env_float("FLASH_MOE_TOP_P", 0.8f);
        if (top_k < 1) top_k = 1;
        if (top_k > 256) top_k = 256;
    }
    if (temp <= 0) return cpu_argmax(logits, n);

    float use_temp = temp, use_p = top_p; int use_k = top_k;
    if (g_lively) {
        use_temp = 0.8f; use_p = 0.92f; use_k = 40;
        if (g_held_n != n) { free(g_held); g_held = calloc((size_t)n, sizeof(uint16_t)); g_held_n = g_held ? n : 0; g_recent_count = 0; }
    }
    const uint16_t *held = g_lively ? g_held : NULL;

    // The top_k largest logits, kept sorted (descending) by insertion.
    int idx[256]; float val[256]; int m = 0;
    for (int i = 0; i < n; i++) {
        float v = logits[i];
        if (m == use_k && v <= val[m - 1]) continue;
        if (held && held[i]) { v = v > 0 ? v / 1.05f : v * 1.05f; if (m == use_k && v <= val[m - 1]) continue; }
        int j = (m < use_k) ? m++ : m - 1;
        while (j > 0 && val[j - 1] < v) { val[j] = val[j - 1]; idx[j] = idx[j - 1]; j--; }
        val[j] = v; idx[j] = i;
    }
    // Softmax over them at the temperature, then keep the smallest set whose
    // probability reaches top_p.
    if (g_lively) for (int j = 1; j < m; j++) if (val[j] - val[0] < -2.9957f) { m = j; break; }   // min-p 0.05
    float prob[256], total = 0;
    for (int j = 0; j < m; j++) { prob[j] = expf((val[j] - val[0]) / use_temp); total += prob[j]; }
    float cum = 0; int keep = m;
    for (int j = 0; j < m; j++) {
        prob[j] /= total; cum += prob[j];
        if (cum >= use_p) { keep = j + 1; break; }
    }
    float r = (float)arc4random_uniform(1u << 24) / (float)(1u << 24) * cum;
    for (int j = 0; j < keep; j++) { r -= prob[j]; if (r <= 0) return flashmoe_wrote(idx[j]); }
    return flashmoe_wrote(idx[keep - 1]);
}

// How likely the token written was, and the likeliest others at that place. Plain
// softmax over the whole vocabulary: no temperature, top-k or top-p.
static void flashmoe_score(FlashMoEContext *ctx, int token) {
    ctx->score_p = -1; ctx->rival_count = 0;
    if (!ctx->score_on || token < 0 || token >= VOCAB_SIZE) return;
    const float *l = ctx->logits;
    const int want = FLASHMOE_RIVALS + 1;          // one of them is usually the token itself
    float val[FLASHMOE_RIVALS + 1]; int idx[FLASHMOE_RIVALS + 1]; int m = 0;
    for (int i = 0; i < VOCAB_SIZE; i++) {
        float v = l[i];
        if (m == want && v <= val[m - 1]) continue;
        int j = (m < want) ? m++ : m - 1;
        while (j > 0 && val[j - 1] < v) { val[j] = val[j - 1]; idx[j] = idx[j - 1]; j--; }
        val[j] = v; idx[j] = i;
    }
    double total = 0;
    for (int i = 0; i < VOCAB_SIZE; i++) {
        float d = l[i] - val[0];
        if (d > -20) total += expf(d);             // the rest can't add up to anything
    }
    if (!(total > 0)) return;
    ctx->score_p = (float)(expf(l[token] - val[0]) / total);
    for (int j = 0; j < m && ctx->rival_count < FLASHMOE_RIVALS; j++) {
        if (idx[j] == token) continue;
        ctx->rival_ids[ctx->rival_count] = idx[j];
        ctx->rival_p[ctx->rival_count++] = (float)(expf(val[j] - val[0]) / total);
    }
}

void flashmoe_set_scores(FlashMoEContext *ctx, int on) { if (ctx) ctx->score_on = on; }

int flashmoe_token_score(FlashMoEContext *ctx, float *probability) {
    if (!ctx || ctx->score_p < 0) return -1;
    if (probability) *probability = ctx->score_p;
    return ctx->rival_count;
}

const char *flashmoe_rival(FlashMoEContext *ctx, int i, float *probability) {
    if (!ctx || i < 0 || i >= ctx->rival_count) return NULL;
    if (probability) *probability = ctx->rival_p[i];
    return decode_token(ctx->vocab, ctx->rival_ids[i]);
}

// ============================================================================
// Public API Implementation
// ============================================================================

FlashMoEContext *flashmoe_create(void) {
    FlashMoEContext *ctx = calloc(1, sizeof(FlashMoEContext));
    if (!ctx) return NULL;
    ctx->loaded = 0;
    ctx->last_token = -1;
    atomic_store(&ctx->cancelled, 0);
    ctx->last_error[0] = '\0';
    return ctx;
}

int flashmoe_load(FlashMoEContext *ctx, const FlashMoEConfig *config) {
    if (!ctx || !config || !config->model_path) {
        if (ctx) snprintf(ctx->last_error, sizeof(ctx->last_error), "Invalid arguments");
        return -1;
    }

    // Unload any previously loaded model
    if (ctx->loaded) {
        flashmoe_unload(ctx);
    }

    @autoreleasepool {
        const char *model_path = config->model_path;

        // ---- Load model configuration ----
        config_init_defaults();

        // Set model path for tokenizer lookup. Keep our own copy: the caller's string
        // (a Swift withCString buffer) is gone once flashmoe_load returns.
        static char s_model_path[1024];
        strlcpy(s_model_path, model_path, sizeof(s_model_path));
        g_model_path_for_tokenizer = s_model_path;

        // Build manifest path for config loading
        char manifest_path_buf[1024];
        snprintf(manifest_path_buf, sizeof(manifest_path_buf), "%s/model_weights.json", model_path);

        load_config_from_config_json(model_path);
        if (access(manifest_path_buf, R_OK) == 0) {
            load_config_from_manifest(manifest_path_buf);
        }

        // Note: MAX_SEQ_LEN is a compile-time constant in infer.m.
        // KV caches are allocated at MAX_SEQ_LEN. On iOS, context is
        // effectively limited by available memory and max_tokens passed
        // to flashmoe_generate(). No runtime capping needed here.
        // Suppress debug output for iOS
        g_stream_mode = 1;

        if (config->think_budget > 0) {
            g_think_budget = config->think_budget;
        }

        // Set quantization mode
        g_use_tiered = config->use_tiered;
        g_use_2bit = config->use_2bit;

        // Set cache I/O split (fanout mode): >1 = split expert preads into N chunks
        if (config->cache_io_split > 1) {
            g_cache_io_split = config->cache_io_split;
        } else {
            g_cache_io_split = 1;  // disabled by default
        }

        // KV cache sizing — allocate only what we need
        {
            int default_ctx = 8192;
#if TARGET_OS_IOS
            if (![[NSProcessInfo processInfo] isMacCatalystApp]) {
                default_ctx = 2048;  // iPhone: conserve memory
            }
#endif
            int ctx_limit = (config->max_context > 0) ? config->max_context : default_ctx;
            if (ctx_limit > MAX_SEQ_LEN) ctx_limit = MAX_SEQ_LEN;
            g_kv_seq_len = ctx_limit;
            size_t kv_per_cache = (size_t)ctx_limit * g_cfg.num_kv_heads * g_cfg.head_dim * sizeof(float);
            NSLog(@"[FlashMoE] KV cache: %d positions (%.1f MB per cache x %d layers)",
                  ctx_limit, kv_per_cache / 1e6, g_cfg.num_full_attn_layers);
        }

        // K = experts per token from config (capped to MAX_K)
        ctx->K = g_cfg.num_experts_per_tok;
        if (ctx->K > MAX_K) ctx->K = MAX_K;

        // ---- Build file paths ----
        char weights_path[1024], manifest_path[1024], vocab_path[1024];

        // On iOS, weight files are in the model directory
        snprintf(weights_path, sizeof(weights_path), "%s/model_weights.bin", model_path);
        snprintf(manifest_path, sizeof(manifest_path), "%s/model_weights.json", model_path);

        // Vocab/tokenizer: try model dir first, then app bundle
        snprintf(vocab_path, sizeof(vocab_path), "%s/vocab.bin", model_path);
        if (access(vocab_path, R_OK) != 0) {
            // Try app bundle
            NSString *bundleVocab = [[NSBundle mainBundle] pathForResource:@"vocab" ofType:@"bin"];
            if (bundleVocab) {
                strlcpy(vocab_path, [bundleVocab UTF8String], sizeof(vocab_path));
            }
        }

        // ---- Initialize Metal ----
        g_metal = metal_setup();
        if (!g_metal) {
            snprintf(ctx->last_error, sizeof(ctx->last_error), "Metal initialization failed");
            return -1;
        }

        // ---- Initialize I/O thread pool ----
        io_pool_init();

        // ---- Load weights ----
        ctx->wf = open_weights(weights_path, manifest_path);
        if (!ctx->wf) {
            snprintf(ctx->last_error, sizeof(ctx->last_error), "Failed to load weights from %s", weights_path);
            return -1;
        }

        // Wrap weight file for Metal GPU access
        metal_set_weights(g_metal, ctx->wf->data, ctx->wf->size);

        // ---- Load vocabulary ----
        ctx->vocab = load_vocab(vocab_path);
        if (!ctx->vocab) {
            snprintf(ctx->last_error, sizeof(ctx->last_error), "Failed to load vocabulary from %s", vocab_path);
            return -1;
        }

        // ---- Initialize tokenizer ----
        init_tokenizer();

        // ---- Auto-detect/load tiered manifest ----
        if (!g_use_2bit && !g_use_tiered) {
            char probe[1024];
            snprintf(probe, sizeof(probe), "%s/packed_experts_tiered/tiered_manifest.json", model_path);
            if (access(probe, F_OK) == 0) {
                if (load_tiered_manifest(model_path)) {
                    g_use_tiered = 1;
                }
            }
        }
        if (g_use_tiered && !g_tiered_manifest) {
            if (!load_tiered_manifest(model_path)) {
                snprintf(ctx->last_error, sizeof(ctx->last_error),
                         "Tiered mode requested but no manifest found");
                return -1;
            }
        }

        // ---- Open packed expert files ----
        ctx->layer_fds = calloc(g_cfg.num_layers, sizeof(int));
        ctx->layer_fds_cold_local = calloc(g_cfg.num_layers, sizeof(int));
        ctx->layer_mmaps = calloc(g_cfg.num_layers, sizeof(void *));
        ctx->layer_mmap_sizes = calloc(g_cfg.num_layers, sizeof(size_t));

        memset(g_expert_seen, 0, sizeof(g_expert_seen));
        // Initialize per-layer quant arrays to match the global mode
        // (CLI main() does this during fd open; iOS must do it explicitly)
        memset(g_layer_is_2bit, 0, sizeof(g_layer_is_2bit));
        memset(g_layer_is_q3_hybrid, 0, sizeof(g_layer_is_q3_hybrid));
        memset(g_layer_is_q3_outlier, 0, sizeof(g_layer_is_q3_outlier));

        for (int i = 0; i < g_cfg.num_layers; i++) {
            char path[1024];
            snprintf(path, sizeof(path), "%s/%s/layer_%02d.bin", model_path,
                     g_use_tiered ? "packed_experts_tiered" :
                     g_use_2bit ? "packed_experts_2bit" : "packed_experts", i);
            ctx->layer_fds[i] = open(path, O_RDONLY);
            // Set per-layer quant flag so fused_layer_forward uses correct expert size
            if (ctx->layer_fds[i] >= 0) {
                if (g_use_2bit) g_layer_is_2bit[i] = 1;
            }
            ctx->layer_fds_cold_local[i] = -1;
            ctx->layer_mmaps[i] = MAP_FAILED;
            ctx->layer_mmap_sizes[i] = 0;
            if (ctx->layer_fds[i] >= 0) {
                fcntl(ctx->layer_fds[i], F_RDAHEAD, 0);
                struct stat st;
                if (fstat(ctx->layer_fds[i], &st) == 0 && st.st_size > 0) {
                    ctx->layer_mmap_sizes[i] = st.st_size;
                    // Skip mmap on real iOS devices — 60 × 1.9 GB = 112 GB
                    // of mmap'd expert data causes jetsam kills.
                    // macOS (including "Designed for iPad") has plenty of address space.
                    int is_real_ios = 0;
#if TARGET_OS_IOS
                    // Runtime check: ProcessInfo.processInfo.isMacCatalystApp is false
                    // on real iOS devices but true on Mac running iPad app
                    is_real_ios = ![[NSProcessInfo processInfo] isMacCatalystApp];
#endif
                    if (!is_real_ios) {
                        ctx->layer_mmaps[i] = mmap(NULL, st.st_size, PROT_READ, MAP_PRIVATE,
                                                    ctx->layer_fds[i], 0);
                        if (ctx->layer_mmaps[i] == MAP_FAILED) {
                            ctx->layer_mmaps[i] = MAP_FAILED;
                        }
                    }
                }
            }
        }

        // Log expert I/O mode
        {
            int mmap_count = 0;
            for (int i = 0; i < g_cfg.num_layers; i++) {
                if (ctx->layer_mmaps[i] != MAP_FAILED) mmap_count++;
            }
            NSLog(@"[experts] %d/%d layers opened, %d mmap'd, %d pread-only",
                  g_cfg.num_layers, g_cfg.num_layers, mmap_count, g_cfg.num_layers - mmap_count);
        }

        // Wire up global cold fds
        g_layer_fds_cold = ctx->layer_fds_cold_local;

        // ---- Deferred expert state ----
        // g_deferred.h_mid is now a static array [MAX_HIDDEN_DIM] — no allocation needed
        memset(g_deferred.h_mid, 0, sizeof(g_deferred.h_mid));

        // ---- Allocate per-layer state ----
        ctx->layer_states = calloc(g_cfg.num_layers, sizeof(void *));
        ctx->kv_caches = calloc(g_cfg.num_layers, sizeof(KVCache *));

        for (int i = 0; i < g_cfg.num_layers; i++) {
            if (((i + 1) % FULL_ATTN_INTERVAL == 0)) {
                ctx->kv_caches[i] = kv_cache_new();
                if (!ctx->kv_caches[i] || !ctx->kv_caches[i]->k_cache || !ctx->kv_caches[i]->v_cache) {
                    snprintf(ctx->last_error, sizeof(ctx->last_error),
                             "KV cache alloc failed at layer %d (seq=%d, need %.0f MB per cache). "
                             "Try reducing max context or free device memory.",
                             i, g_kv_seq_len,
                             (double)g_kv_seq_len * NUM_KV_HEADS * HEAD_DIM * sizeof(float) / 1e6);
                    NSLog(@"[FlashMoE] %s", ctx->last_error);
                    return -1;
                }
            } else {
                ctx->layer_states[i] = linear_attn_state_new();
            }
        }

        // ---- Allocate working buffers ----
        ctx->hidden = calloc(HIDDEN_DIM, sizeof(float));
        ctx->logits = calloc(VOCAB_SIZE, sizeof(float));
        ctx->final_norm_w = get_tensor_ptr(ctx->wf, "model.norm.weight");

        // ---- Build layer cache (precomputes weight pointers) ----
        build_layer_cache(ctx->wf);

        // Qwen4: hyper-connection weights, n-gram files and GPU buffers are set up
        // with the layer cache. Without them every token would be garbage.
        if (hc_enabled() && !g_hc.ready) {
            snprintf(ctx->last_error, sizeof(ctx->last_error),
                     "Qwen4 setup failed (missing hc tensors or ngram/head_XX.bin files?)");
            NSLog(@"[FlashMoE] %s", ctx->last_error);
            hc_release();
            return -1;
        }

        ctx->loaded = 1;
        ctx->current_pos = 0;
        ctx->turn_count = 0;
        ctx->last_token = -1;
        ctx->prefix_key = prefix_model_key(model_path, config);
        s_turn_im = -2;   // the turn tokens belong to this model's tokenizer
        if (config->verbose) {
            NSLog(@"[FlashMoE] Model loaded: %d layers, %d experts (K=%d), hidden=%d",
                  g_cfg.num_layers, g_cfg.num_experts, ctx->K, HIDDEN_DIM);
        }

        return 0;
    }
}

void flashmoe_unload(FlashMoEContext *ctx) {
    if (!ctx || !ctx->loaded) return;
    mark_free();

    @autoreleasepool {
        // Wait for any in-flight GPU work
        if (g_deferred.active) {
            [g_deferred.cmd_experts waitUntilCompleted];
            g_deferred.active = 0;
            g_deferred.cmd_experts = nil;
        }

        // Reset async pread state
        g_async_pread.active = 0;

        // Shutdown I/O pool
        io_pool_shutdown();

        // Close expert files
        if (ctx->layer_fds) {
            for (int i = 0; i < g_cfg.num_layers; i++) {
                if (ctx->layer_mmaps && ctx->layer_mmaps[i] != MAP_FAILED)
                    munmap(ctx->layer_mmaps[i], ctx->layer_mmap_sizes[i]);
                if (ctx->layer_fds[i] >= 0)
                    close(ctx->layer_fds[i]);
                if (ctx->layer_fds_cold_local && ctx->layer_fds_cold_local[i] >= 0)
                    close(ctx->layer_fds_cold_local[i]);
            }
            free(ctx->layer_fds); ctx->layer_fds = NULL;
            free(ctx->layer_fds_cold_local); ctx->layer_fds_cold_local = NULL;
            free(ctx->layer_mmaps); ctx->layer_mmaps = NULL;
            free(ctx->layer_mmap_sizes); ctx->layer_mmap_sizes = NULL;
        }

        // Free per-layer state
        if (ctx->layer_states) {
            for (int i = 0; i < g_cfg.num_layers; i++) {
                if (ctx->kv_caches && ctx->kv_caches[i])
                    kv_cache_free(ctx->kv_caches[i]);
                if (ctx->layer_states[i])
                    linear_attn_state_free(ctx->layer_states[i]);
            }
            free(ctx->layer_states); ctx->layer_states = NULL;
            free(ctx->kv_caches); ctx->kv_caches = NULL;
        }

        // Free working buffers
        free(ctx->hidden); ctx->hidden = NULL;
        free(ctx->logits); ctx->logits = NULL;

        // Reset deferred state (h_mid is now a static array, no free needed)
        memset(g_deferred.h_mid, 0, sizeof(g_deferred.h_mid));

        // Free weight file (munmap + manifest)
        if (ctx->wf) {
            if (ctx->wf->data) munmap(ctx->wf->data, ctx->wf->size);
            if (ctx->wf->manifest) {
                free(ctx->wf->manifest->tensors);
                free(ctx->wf->manifest);
            }
            free(ctx->wf);
            ctx->wf = NULL;
        }
        ctx->final_norm_w = NULL;

        // Reset tensor hash table (points into freed manifest)
        memset(tensor_ht, 0, sizeof(tensor_ht));
        tensor_ht_built = 0;

        // Free vocabulary
        if (ctx->vocab) {
            free(ctx->vocab);
            ctx->vocab = NULL;
        }

        // Reset static tracking arrays (no longer dynamically allocated)
        memset(g_expert_freq, 0, sizeof(g_expert_freq));
        memset(g_expert_seen, 0, sizeof(g_expert_seen));
        memset(g_cache_seen, 0, sizeof(g_cache_seen));
        memset(g_cache_last_touch_token, 0, sizeof(g_cache_last_touch_token));
        memset(g_cache_last_evict_token, 0, sizeof(g_cache_last_evict_token));
        memset(g_pred_experts, 0, sizeof(g_pred_experts));
        memset(g_pred_count, 0, sizeof(g_pred_count));

        // Reset layer cache so it rebuilds on next load
        memset(layer_cache, 0, sizeof(layer_cache));
        layer_cache_built = 0;
        hc_release();  // Qwen4 GPU buffers + n-gram file descriptors

        // Free tiered manifest
        if (g_tiered_manifest) {
            free(g_tiered_manifest);
            g_tiered_manifest = NULL;
            g_use_tiered = 0;
        }

        // Reset KV cache limit
        g_kv_seq_len = MAX_SEQ_LEN;

        // Reset prediction state
        g_pred_enabled = 0;
        g_pred_generating = 0;
        g_pred_valid = 0;
        g_pred_hits = 0;
        g_pred_misses = 0;
        g_pred_layers = 0;

        // Reset global flags for clean reload
        g_freq_tracking = 0;
        g_cache_telemetry_enabled = 0;

        // Release Metal context
        // MetalCtx is calloc'd but holds ARC __strong id<> objects.
        // free() alone does NOT trigger ARC release — we must nil each
        // id<> member so ARC decrements refcounts before we free the struct.
        if (g_metal) {
            // Core objects
            g_metal->device = nil;
            g_metal->queue = nil;
            g_metal->library = nil;
            // Pipeline states
            g_metal->matvec_v3 = nil;
            g_metal->matvec_v5 = nil;
            g_metal->matvec_fast = nil;
            g_metal->matvec_2bit = nil;
            g_metal->matvec_iq3_xxs = nil;
            g_metal->matvec_iq4_xs = nil;
            g_metal->matvec_q5_k = nil;
            g_metal->matvec_q8_0 = nil;
            g_metal->matvec_q6_k = nil;
            // NAX
            g_metal->nax_library = nil;
            g_metal->nax_dequant = nil;
            g_metal->nax_f32_to_half = nil;
            g_metal->nax_gemm = nil;
            g_metal->nax_extract = nil;
            g_metal->nax_w_half = nil;
            g_metal->nax_x_half = nil;
            g_metal->nax_c_buf = nil;
            // Norm/activation pipelines
            g_metal->rms_norm_sum = nil;
            g_metal->rms_norm_apply = nil;
            g_metal->rms_norm_apply_bf16 = nil;
            g_metal->residual_add = nil;
            g_metal->swiglu = nil;
            // GPU attention pipelines
            g_metal->attn_scores_pipe = nil;
            g_metal->attn_softmax_pipe = nil;
            g_metal->attn_values_pipe = nil;
            g_metal->sigmoid_gate_pipe = nil;
            // MoE combine
            g_metal->moe_combine_residual = nil;
            // Delta-net pipelines
            g_metal->delta_net_step = nil;
            g_metal->conv1d_step = nil;
            g_metal->rms_norm_qk = nil;
            g_metal->compute_decay_beta = nil;
            g_metal->gated_rms_norm = nil;
            // Reusable buffers
            g_metal->buf_input = nil;
            g_metal->buf_output = nil;
            g_metal->wf_buf = nil;
            g_metal->gguf_qkv_buf = nil;
            g_metal->gguf_full_attn_buf = nil;
            g_metal->gguf_linear_buf = nil;
            g_metal->gguf_shared_buf = nil;
            g_metal->gguf_lm_head_buf = nil;
            for (int i = 0; i < MAX_BATCH_SLOTS; i++)
                g_metal->batch_out[i] = nil;
            // Legacy single-expert buffers
            g_metal->buf_expert_data = nil;
            g_metal->buf_expert_input = nil;
            g_metal->buf_expert_gate = nil;
            g_metal->buf_expert_up = nil;
            g_metal->buf_expert_act = nil;
            g_metal->buf_expert_out = nil;
            // Multi-expert buffers
            g_metal->buf_multi_expert_input = nil;
            for (int k = 0; k < MAX_K; k++) {
                g_metal->buf_multi_expert_data[k] = nil;
                g_metal->buf_multi_expert_data_B[k] = nil;
                g_metal->buf_multi_expert_gate[k] = nil;
                g_metal->buf_multi_expert_up[k] = nil;
                g_metal->buf_multi_expert_act[k] = nil;
                g_metal->buf_multi_expert_out[k] = nil;
            }
            // Shared expert buffers
            g_metal->buf_shared_gate = nil;
            g_metal->buf_shared_up = nil;
            g_metal->buf_shared_act = nil;
            g_metal->buf_shared_out = nil;
            // Fused o_proj+norm+routing buffers
            g_metal->buf_residual = nil;
            g_metal->buf_h_mid = nil;
            g_metal->buf_sum_sq = nil;
            // GPU attention buffers
            for (int i = 0; i < 16; i++) {
                g_metal->buf_kv_k[i] = nil;
                g_metal->buf_kv_v[i] = nil;
            }
            g_metal->buf_attn_q = nil;
            g_metal->buf_attn_scores = nil;
            g_metal->buf_attn_out = nil;
            g_metal->buf_attn_gate = nil;
            // CMD3 combine buffers
            g_metal->buf_moe_hidden = nil;
            g_metal->buf_combine_params = nil;
            g_metal->buf_cmd3_sum_sq = nil;
            // Shared event
            g_metal->pipeline_event = nil;
            // Delta-net GPU state buffers
            for (int i = 0; i < 48; i++) {
                g_metal->buf_delta_state[i] = nil;
                g_metal->buf_conv_state[i] = nil;
            }
            // Delta-net scratch buffers
            g_metal->buf_delta_q = nil;
            g_metal->buf_delta_k = nil;
            g_metal->buf_delta_v = nil;
            g_metal->buf_delta_g_decay = nil;
            g_metal->buf_delta_beta = nil;
            g_metal->buf_delta_output = nil;
            g_metal->buf_conv_input = nil;
            g_metal->buf_conv_output = nil;
            free(g_metal);
            g_metal = NULL;
        }

        ctx->loaded = 0;
    }
}

void flashmoe_destroy(FlashMoEContext *ctx) {
    if (!ctx) return;
    flashmoe_unload(ctx);
    free(ctx);
}

// ============================================================================
// Prompt prefix cache
//
// The engine reads a prompt one token at a time, at about the cost of writing
// one, so the system turns at the start of every chat (instructions and tool
// definitions: thousands of tokens) cost minutes on a phone. At each turn start
// in the prompt header (every <|im_start|> up to the first user turn) the engine
// saves its state to a file named after the model and the tokens before that
// point. A later prompt that starts with the same tokens restores the longest
// saved point and reads only what follows.
//
// Saved: KV rows of the full-attention layers (CPU, and copied to the GPU mirror
// on restore) with Qwen4's sparse-attention keys, the GatedDeltaNet recurrent and conv state of the linear layers,
// and Qwen4's n-gram token history and PLE conv history.
// FLASH_MOE_NO_PREFIX_CACHE=1 turns it off.
// ============================================================================

#define PREFIX_MAGIC   0x43504d46u   // "FMPC"
#define PREFIX_VERSION 2u
#define PREFIX_MAX_FILES 4
#define PREFIX_MAX_POINTS 4

typedef struct {
    uint32_t magic, version;
    uint64_t key;
    int32_t len, num_layers, kv_dim, num_linear;
    int32_t ssm_floats, conv_floats, gpu_delta, gpu_conv_floats;
    int32_t hc_ready, hc_n_prev, hc_hist_head, hc_hist_floats;
    int32_t hc_prev[HC_MAX_NGRAM];
    int32_t qsa_dim, qsa_group;   // 0: attention looks at every token
} PrefixHeader;

static uint64_t prefix_hash(uint64_t h, const void *data, size_t n) {
    const uint8_t *p = data;
    for (size_t i = 0; i < n; i++) { h ^= p[i]; h *= 0x100000001b3ull; }
    return h;
}

static uint64_t prefix_model_key(const char *model_path, const FlashMoEConfig *config) {
    uint64_t h = 0xcbf29ce484222325ull;
    h = prefix_hash(h, model_path, strlen(model_path));
    char path[1200];
    snprintf(path, sizeof(path), "%s/model_weights.bin", model_path);
    struct stat st;
    if (stat(path, &st) == 0) {
        int64_t v[2] = { (int64_t)st.st_size, (int64_t)st.st_mtime };
        h = prefix_hash(h, v, sizeof(v));
    }
    int32_t f[8] = { config->use_tiered, config->use_2bit, g_cfg.num_layers, HIDDEN_DIM,
                     NUM_KV_HEADS, HEAD_DIM, g_cfg.num_linear_layers, (int32_t)PREFIX_VERSION };
    return prefix_hash(h, f, sizeof(f));
}

static int prefix_cache_enabled(void) {
    const char *e = getenv("FLASH_MOE_NO_PREFIX_CACHE");
    return !(e && *e && *e != '0');
}

static NSString *prefix_dir(void) {
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    if (!caches) return nil;
    NSString *dir = [caches stringByAppendingPathComponent:@"FlashMoEPrefix"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

static NSString *prefix_path(FlashMoEContext *ctx, const uint32_t *ids, int len) {
    NSString *dir = prefix_dir();
    if (!dir) return nil;
    uint64_t h = prefix_hash(ctx->prefix_key, ids, (size_t)len * sizeof(uint32_t));
    return [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%016llx-%d.fmpc", (unsigned long long)h, len]];
}

// Token ids of "<|im_start|>" and of the role "user" after it (a small vocabulary may
// spell "user" with several tokens).
static int s_turn_im = -2, s_turn_user[8], s_turn_user_n = 0;   // per tokenizer: reset on load
static void prefix_turn_tokens(void) {
    if (s_turn_im != -2) return;
    s_turn_im = -1;
    PromptTokens *t = encode_prompt_text_to_tokens("<|im_start|>user");
    if (t && t->count >= 2 && t->count <= 9) {
        s_turn_im = (int)t->ids[0];
        s_turn_user_n = t->count - 1;
        for (int i = 1; i < t->count; i++) s_turn_user[i - 1] = (int)t->ids[i];
    }
    if (t) { free(t->ids); free(t); }
}

// Turn starts in the prompt header: every <|im_start|> after position 0, up to and
// including the first user turn. Returns how many (ascending), all < count - 1.
static int prefix_points(const PromptTokens *pt, int *out, int max) {
    prefix_turn_tokens();
    if (s_turn_im < 0 || pt->count < 3) return 0;
    int n = 0;
    for (int i = 1; i < pt->count - 1 && n < max; i++) {
        if ((int)pt->ids[i] != s_turn_im) continue;
        out[n++] = i;
        int user = i + s_turn_user_n < pt->count;
        for (int k = 0; user && k < s_turn_user_n; k++) user = (int)pt->ids[i + 1 + k] == s_turn_user[k];
        if (user) break;
    }
    return n;
}

static void prefix_header_fill(FlashMoEContext *ctx, PrefixHeader *h, int len) {
    memset(h, 0, sizeof(*h));
    h->magic = PREFIX_MAGIC; h->version = PREFIX_VERSION; h->key = ctx->prefix_key;
    h->len = len; h->num_layers = g_cfg.num_layers;
    h->kv_dim = NUM_KV_HEADS * HEAD_DIM; h->num_linear = g_cfg.num_linear_layers;
    h->ssm_floats = LINEAR_NUM_V_HEADS * LINEAR_VALUE_DIM * LINEAR_KEY_DIM;
    h->conv_floats = (CONV_KERNEL_SIZE - 1) * LINEAR_CONV_DIM;
    h->gpu_delta = (g_metal && g_metal->delta_net_step) ? 1 : 0;
    h->gpu_conv_floats = 3 * 12288;
    h->hc_ready = g_hc.ready ? 1 : 0;
    if (g_hc.ready) {
        h->hc_n_prev = g_hc.n_prev; h->hc_hist_head = g_hc.hist_head;
        for (int i = 0; i < HC_MAX_NGRAM; i++) h->hc_prev[i] = g_hc.prev[i];
        h->hc_hist_floats = g_hc.ple_hist ? g_hc.hist_len * g_hc.N : 0;
    }
    if (g_qsa.ready) { h->qsa_dim = g_qsa.dim; h->qsa_group = g_qsa.group; }
}

// The same walk saves (out = 1) and restores (out = 0) the state.
static int prefix_io(FlashMoEContext *ctx, FILE *f, const PrefixHeader *h, int out) {
    #define PIO(ptr, n) do { size_t _n = (size_t)(n); \
        if (_n && (out ? fwrite((ptr), 1, _n, f) : fread((ptr), 1, _n, f)) != _n) return -1; } while (0)
    size_t kv_bytes = (size_t)h->len * h->kv_dim * sizeof(float);
    for (int i = 0; i < g_cfg.num_layers; i++) {
        KVCache *kv = ctx->kv_caches[i];
        if (!kv) continue;
        PIO(kv->k_cache, kv_bytes);
        PIO(kv->v_cache, kv_bytes);
        if (h->qsa_dim) {
            if (!qsa_cache(kv)) return -1;
            PIO(kv->idx_k, qsa_keys_bytes(h->len));
            PIO(kv->idx_tail, (size_t)h->qsa_dim * sizeof(float));
        }
    }
    int li = 0;
    for (int i = 0; i < g_cfg.num_layers; i++) {
        if ((i + 1) % FULL_ATTN_INTERVAL == 0) continue;
        LinearAttnState *la = (LinearAttnState *)ctx->layer_states[i];
        if (la) {
            PIO(la->conv_state, (size_t)h->conv_floats * sizeof(float));
            if (!h->gpu_delta) PIO(la->ssm_state, (size_t)h->ssm_floats * sizeof(float));
        }
        if (h->gpu_delta && li < g_cfg.num_linear_layers) {
            if (g_metal->buf_delta_state[li])
                PIO([g_metal->buf_delta_state[li] contents], (size_t)h->ssm_floats * sizeof(float));
            if (g_metal->buf_conv_state[li])
                PIO([g_metal->buf_conv_state[li] contents], (size_t)h->gpu_conv_floats * sizeof(float));
        }
        li++;
    }
    if (h->hc_ready && h->hc_hist_floats > 0 && g_hc.ple_hist)
        PIO([g_hc.ple_hist contents], (size_t)h->hc_hist_floats * sizeof(float));
    #undef PIO
    return 0;
}

static void prefix_prune(NSString *dir) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSURL *> *files = [fm contentsOfDirectoryAtURL:[NSURL fileURLWithPath:dir]
                               includingPropertiesForKeys:@[NSURLContentModificationDateKey] options:0 error:nil];
    NSMutableArray<NSURL *> *mine = [NSMutableArray array];
    for (NSURL *u in files) if ([u.pathExtension isEqualToString:@"fmpc"]) [mine addObject:u];
    if (mine.count <= PREFIX_MAX_FILES) return;
    [mine sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
        NSDate *da = nil, *db = nil;
        [a getResourceValue:&da forKey:NSURLContentModificationDateKey error:nil];
        [b getResourceValue:&db forKey:NSURLContentModificationDateKey error:nil];
        return [(db ?: [NSDate distantPast]) compare:(da ?: [NSDate distantPast])];   // newest first
    }];
    for (NSUInteger i = PREFIX_MAX_FILES; i < mine.count; i++) [fm removeItemAtURL:mine[i] error:nil];
}

static void prefix_save(FlashMoEContext *ctx, const uint32_t *ids, int len) {
    @autoreleasepool {
        NSString *path = prefix_path(ctx, ids, len);
        if (!path || [[NSFileManager defaultManager] fileExistsAtPath:path]) return;
        double t = now_ms();
        NSString *tmp = [path stringByAppendingString:@".tmp"];
        FILE *f = fopen(tmp.fileSystemRepresentation, "wb");
        if (!f) return;
        setvbuf(f, NULL, _IOFBF, 1 << 20);
        PrefixHeader h;
        prefix_header_fill(ctx, &h, len);
        int ok = fwrite(&h, sizeof(h), 1, f) == 1 && prefix_io(ctx, f, &h, 1) == 0;
        ok = (fclose(f) == 0) && ok;
        if (!ok || rename(tmp.fileSystemRepresentation, path.fileSystemRepresentation) != 0) {
            unlink(tmp.fileSystemRepresentation);
            NSLog(@"[prefix] could not save %d tokens", len);
            return;
        }
        NSLog(@"[prefix] saved %d tokens in %.0f ms", len, now_ms() - t);
        prefix_prune([path stringByDeletingLastPathComponent]);
    }
}

// Restores the saved state for ids[0..len). Returns 0 on success; on failure the
// caller clears the state (a half-read file leaves it inconsistent).
static int prefix_restore(FlashMoEContext *ctx, const uint32_t *ids, int len) {
    @autoreleasepool {
        NSString *path = prefix_path(ctx, ids, len);
        if (!path) return -1;
        FILE *f = fopen(path.fileSystemRepresentation, "rb");
        if (!f) return -1;
        double t = now_ms();
        setvbuf(f, NULL, _IOFBF, 1 << 20);
        PrefixHeader want, got;
        prefix_header_fill(ctx, &want, len);
        int ok = fread(&got, sizeof(got), 1, f) == 1
              && got.magic == want.magic && got.version == want.version && got.key == want.key
              && got.len == want.len && got.num_layers == want.num_layers && got.kv_dim == want.kv_dim
              && got.num_linear == want.num_linear && got.ssm_floats == want.ssm_floats
              && got.conv_floats == want.conv_floats && got.gpu_delta == want.gpu_delta
              && got.gpu_conv_floats == want.gpu_conv_floats && got.hc_ready == want.hc_ready
              && (!got.hc_ready || got.hc_hist_floats == want.hc_hist_floats)
              && got.qsa_dim == want.qsa_dim && got.qsa_group == want.qsa_group
              && len < g_kv_seq_len;
        if (ok) ok = prefix_io(ctx, f, &got, 0) == 0;
        fclose(f);
        if (!ok) { unlink(path.fileSystemRepresentation); return -1; }

        size_t kv_dim = (size_t)got.kv_dim;
        for (int i = 0; i < g_cfg.num_layers; i++) {
            KVCache *kv = ctx->kv_caches[i];
            if (!kv) continue;
            kv->len = len;
            int fa_idx = (i + 1) / FULL_ATTN_INTERVAL - 1;
            if (g_metal && g_metal->attn_scores_pipe && fa_idx >= 0 && fa_idx < g_cfg.num_full_attn_layers) {
                int rows = len < g_metal->gpu_kv_seq ? len : g_metal->gpu_kv_seq;
                memcpy([g_metal->buf_kv_k[fa_idx] contents], kv->k_cache, (size_t)rows * kv_dim * sizeof(float));
                memcpy([g_metal->buf_kv_v[fa_idx] contents], kv->v_cache, (size_t)rows * kv_dim * sizeof(float));
            }
        }
        if (got.hc_ready) {
            hc_trace(-1);                                   // test hook: the replay sees the restored tokens
            for (int i = 0; i < len; i++) hc_trace((int)ids[i]);
            g_hc.n_prev = got.hc_n_prev;
            g_hc.hist_head = got.hc_hist_head;
            for (int i = 0; i < HC_MAX_NGRAM; i++) g_hc.prev[i] = got.hc_prev[i];
            g_hc.pending_token = -1;
        }
        utimes(path.fileSystemRepresentation, NULL);       // recently used: kept by prune
        NSLog(@"[prefix] restored %d tokens in %.0f ms", len, now_ms() - t);
        return 0;
    }
}

// ---- Going back ----
// The linear attention layers fold every token into one state, so reading ahead (a message
// that's still being typed) can't be undone by forgetting tokens. The state is copied
// first instead. The KV caches are by position and only need their length set back (the
// sparse-attention keys too: the group that was unfinished is worked out again).
static struct { char *buf; size_t size; PrefixHeader h; int pos, turns, last; } s_mark;

static void mark_free(void) { free(s_mark.buf); memset(&s_mark, 0, sizeof(s_mark)); }

int flashmoe_mark(FlashMoEContext *ctx) {
    if (!ctx || !ctx->loaded) return -1;
    mark_free();
    if (g_deferred.active) complete_deferred_experts();
    PrefixHeader h;
    prefix_header_fill(ctx, &h, 0);            // length 0: everything but the KV caches
    FILE *f = open_memstream(&s_mark.buf, &s_mark.size);
    if (!f) return -1;
    int ok = prefix_io(ctx, f, &h, 1) == 0;
    ok = (fclose(f) == 0) && ok;
    if (!ok) { mark_free(); return -1; }
    s_mark.h = h;
    s_mark.pos = ctx->current_pos; s_mark.turns = ctx->turn_count; s_mark.last = ctx->last_token;
    hc_trace(-2);
    return 0;
}

int flashmoe_rewind(FlashMoEContext *ctx) {
    if (!ctx || !ctx->loaded || !s_mark.buf) return -1;
    FILE *f = fmemopen(s_mark.buf, s_mark.size, "rb");
    if (!f) return -1;
    int ok = prefix_io(ctx, f, &s_mark.h, 0) == 0;
    fclose(f);
    if (!ok) { mark_free(); flashmoe_reset(ctx); return -1; }
    for (int i = 0; i < g_cfg.num_layers; i++)
        if (ctx->kv_caches[i]) ctx->kv_caches[i]->len = s_mark.pos;
    if (s_mark.h.hc_ready) {
        g_hc.n_prev = s_mark.h.hc_n_prev;
        g_hc.hist_head = s_mark.h.hc_hist_head;
        for (int i = 0; i < HC_MAX_NGRAM; i++) g_hc.prev[i] = s_mark.h.hc_prev[i];
        g_hc.pending_token = -1;
    }
    ctx->current_pos = s_mark.pos; ctx->turn_count = s_mark.turns; ctx->last_token = s_mark.last;
    mark_free();
    hc_trace(-3);
    return 0;
}

void flashmoe_clear_prefix_cache(void) {
    @autoreleasepool {
        NSString *dir = prefix_dir();
        if (dir) [[NSFileManager defaultManager] removeItemAtPath:dir error:nil];
    }
}

// ============================================================================
// Generation — the core inference loop adapted for callback-based streaming
// ============================================================================

// The prompt's tokens [from, until), the first of them at position *pos, through the model without
// looking at what comes out: many at once where the engine can (Qwen4), else one by one. The state
// is saved for the prompt cache at `points`. Returns 1 when all are read, 0 when it was cancelled
// and -1 when it failed (last_error says why); after both the next turn starts from nothing.
static int flashmoe_read_prompt(FlashMoEContext *ctx, const PromptTokens *pt, int from, int until, int *pos,
                                const int *points, int npoints, FlashMoETokenCallback callback, void *user_data) {
    double started = now_ms();
    int next = 0, result = 1;
    while (next < npoints && points[next] <= from) next++;
    void (^report)(int) = ^(int done) {
        if (!callback) return;
        double ms = now_ms() - started, tps = ms > 0 ? (done - from) * 1000.0 / ms : 0;
        ctx->tokens_per_second = tps;
        ctx->tokens_generated = -done;  // negative = prefill in progress
        char status[64];
        snprintf(status, sizeof(status), "[prefill %d/%d]", done, pt->count - 1);
        callback(status, -1, -done, tps, user_data);
    };
    for (int at = from; at < until; ) {
        if (atomic_load(&ctx->cancelled)) { result = 0; break; }
        int run = (next < npoints && points[next] < until ? points[next] : until) - at;
        int took = q4b_read(ctx->wf, pt->ids + at, run, *pos, ctx->kv_caches, ctx->layer_fds, ctx->K, ^int(int layers) {
            int done = at + (int)((long long)MIN(run, g_q4b.size) * layers / NUM_LAYERS);
            if (layers < NUM_LAYERS && done > at) report(done);
            return atomic_load(&ctx->cancelled) && layers < NUM_LAYERS;
        });
        if (took < 0) { result = took == -2 ? 0 : -1; break; }
        if (took == 0) {
            embed_lookup(ctx->wf, pt->ids[at], ctx->hidden);
            hc_begin_token(pt->ids[at]);  // Qwen4 n-gram hash (no-op for other models)
            for (int layer = 0; layer < g_cfg.num_layers; layer++) {
                int is_full = ((layer + 1) % FULL_ATTN_INTERVAL == 0);
                fused_layer_forward(ctx->wf, layer, ctx->hidden,
                                    is_full ? ctx->kv_caches[layer] : NULL,
                                    is_full ? NULL : ctx->layer_states[layer],
                                    *pos,
                                    ctx->layer_mmaps[layer] != MAP_FAILED ? ctx->layer_mmaps[layer] : NULL,
                                    ctx->K, ctx->layer_fds[layer]);
            }
            discard_deferred_experts();
            took = 1;
        }
        at += took;
        *pos += took;
        if (next < npoints && at == points[next]) prefix_save(ctx, pt->ids, points[next++]);
        report(at);
    }
    q4b_free();
    if (result <= 0) {
        ctx->turn_count = 0;   // state holds a partial prompt: start fresh next time
        ctx->last_token = -1;
        ctx->tokens_generated = 0;
    }
    if (result < 0) {
        snprintf(ctx->last_error, sizeof(ctx->last_error), "Reading the prompt failed: %s", g_q4b.error);
    }
    return result;
}

int flashmoe_generate(
    FlashMoEContext *ctx,
    const char *prompt,
    int max_tokens,
    FlashMoETokenCallback callback,
    void *user_data
) {
    if (!ctx || !ctx->loaded || !prompt) {
        if (ctx) snprintf(ctx->last_error, sizeof(ctx->last_error), "Engine not loaded or invalid arguments");
        return -1;
    }

    @autoreleasepool {
        atomic_store(&ctx->cancelled, 0);
        utf8_stream_reset(&ctx->utf8);
        ctx->tokens_generated = 0;
        ctx->tokens_per_second = 0;

        double t0 = now_ms();

        // ---- Tokenize prompt ----
        PromptTokens *pt = encode_prompt_text_to_tokens(prompt);
        if (!pt) {
            snprintf(ctx->last_error, sizeof(ctx->last_error), "Failed to tokenize prompt");
            return -1;
        }
        // The KV cache holds g_kv_seq_len positions: refuse prompts that do not fit
        // and stop generation at the end of the window (writes past it are dropped).
        if (pt->count + 16 > g_kv_seq_len) {
            snprintf(ctx->last_error, sizeof(ctx->last_error),
                     "Prompt is %d tokens; the context window holds %d", pt->count, g_kv_seq_len);
            free(pt->ids); free(pt);
            return -3;
        }
        if (pt->count + max_tokens > g_kv_seq_len) max_tokens = g_kv_seq_len - pt->count;

        int K = ctx->K;

        // ---- Reset state for new generation ----
        reset_delta_net_state();
        // Reset KV caches
        for (int i = 0; i < g_cfg.num_layers; i++) {
            if (ctx->kv_caches[i]) {
                ctx->kv_caches[i]->len = 0;
            }
        }

        int pos = 0;

        // ---- Prompt prefix cache: restore the longest saved header point ----
        int points[PREFIX_MAX_POINTS];
        int npoints = prefix_cache_enabled() ? prefix_points(pt, points, PREFIX_MAX_POINTS) : 0;
        int start = 0;
        for (int c = npoints - 1; c >= 0 && start == 0; c--) {
            if (prefix_restore(ctx, pt->ids, points[c]) == 0) {
                start = points[c];
            } else {
                // a failed read may have left partial state: clear it again
                reset_delta_net_state();
                for (int i = 0; i < g_cfg.num_layers; i++)
                    if (ctx->kv_caches[i]) ctx->kv_caches[i]->len = 0;
            }
        }
        pos = start;
        if (start > 0 && callback) {
            char status[64];
            snprintf(status, sizeof(status), "[prefill %d/%d]", start, pt->count - 1);
            callback(status, -1, -start, 0, user_data);
        }

        // ---- Prefill intermediate tokens (discard expert output) ----
        if (pt->count - 1 > start) {
            double prefill_start = now_ms();
            int read = flashmoe_read_prompt(ctx, pt, start, pt->count - 1, &pos, points, npoints, callback, user_data);
            if (read <= 0) {
                free(pt->ids); free(pt);
                return read < 0 ? -1 : ctx->tokens_generated;
            }
            double prefill_total = now_ms() - prefill_start;
            read = pt->count - 1 - start;
            NSLog(@"[prefill] %d tokens in %.0f ms (%.1f tok/s), %d restored from the prompt cache",
                  read, prefill_total,
                  prefill_total > 0 ? read * 1000.0 / prefill_total : 0, start);
        }

        // ---- Last prefill token (need full hidden state) ----
        {
            embed_lookup(ctx->wf, pt->ids[pt->count - 1], ctx->hidden);
            hc_begin_token(pt->ids[pt->count - 1]);  // Qwen4 n-gram hash (no-op for other models)
            for (int layer = 0; layer < g_cfg.num_layers; layer++) {
                int is_full = ((layer + 1) % FULL_ATTN_INTERVAL == 0);
                fused_layer_forward(ctx->wf, layer, ctx->hidden,
                                    is_full ? ctx->kv_caches[layer] : NULL,
                                    is_full ? NULL : ctx->layer_states[layer],
                                    pos,
                                    ctx->layer_mmaps[layer] != MAP_FAILED ? ctx->layer_mmaps[layer] : NULL,
                                    K, ctx->layer_fds[layer]);
            }
            complete_deferred_experts();
            pos++;
        }

        // ---- Final norm + LM head + sample first token ----
        if (ctx->final_norm_w) {
            float *normed = malloc(HIDDEN_DIM * sizeof(float));
            cpu_rms_norm(ctx->hidden, ctx->final_norm_w, normed, HIDDEN_DIM, RMS_NORM_EPS);
            memcpy(ctx->hidden, normed, HIDDEN_DIM * sizeof(float));
            free(normed);
        }

        lm_head_forward(ctx->wf, ctx->hidden, ctx->logits);
        int next_token = flashmoe_sample(ctx->logits, VOCAB_SIZE);
        flashmoe_score(ctx, next_token);

        ctx->ttft_ms = now_ms() - t0;
        ctx->tokens_generated = 1;

        // ---- Invoke callback for first token ----
        const char *token_text = decode_token(ctx->vocab, next_token);
        NSLog(@"[gen] token %d: id=%d text=\"%s\"", ctx->tokens_generated, next_token,
              token_text ? token_text : "(null)");
        if (callback) {
            double gen_time = now_ms() - t0 - ctx->ttft_ms;
            double tps = gen_time > 0 ? 1000.0 / gen_time : 0;
            int stop = callback(utf8_stream_push(&ctx->utf8, token_text), next_token, ctx->tokens_generated, tps, user_data);
            if (stop) {
                free(pt->ids); free(pt);
                ctx->current_pos = pos;
                ctx->turn_count++;
                ctx->last_token = next_token;
                ctx->total_time_ms = now_ms() - t0;
                return ctx->tokens_generated;
            }
        }

        // Prompts that end with an open think block ("<think>" for Qwen4, "<think>\n"
        // for Qwen3.5): generation starts inside it.
        int in_think = (next_token == THINK_START_TOKEN ||
                        (flashmoe_prompt_ends_in_think(pt) && next_token != THINK_END_TOKEN)) ? 1 : 0;
        int think_tokens = 0;

        // ---- Auto-regressive generation loop ----
        double gen_start = now_ms();

        for (int gen = 1; gen < max_tokens; gen++) {
            // Check cancellation
            if (atomic_load(&ctx->cancelled)) break;

            // Check EOS
            if (next_token == EOS_TOKEN_1 || next_token == EOS_TOKEN_2) {
                NSLog(@"[gen] EOS token %d at position %d — stopping", next_token, ctx->tokens_generated);
                break;
            }

            // Think budget enforcement
            if (next_token == THINK_START_TOKEN) in_think = 1;
            if (next_token == THINK_END_TOKEN) in_think = 0;
            if (in_think) think_tokens++;

            // Embed + forward pass
            embed_lookup(ctx->wf, next_token, ctx->hidden);

            hc_begin_token(next_token);  // Qwen4 n-gram hash (no-op for other models)
            for (int layer = 0; layer < g_cfg.num_layers; layer++) {
                int is_full = ((layer + 1) % FULL_ATTN_INTERVAL == 0);
                fused_layer_forward(ctx->wf, layer, ctx->hidden,
                                    is_full ? ctx->kv_caches[layer] : NULL,
                                    is_full ? NULL : ctx->layer_states[layer],
                                    pos,
                                    ctx->layer_mmaps[layer] != MAP_FAILED ? ctx->layer_mmaps[layer] : NULL,
                                    K, ctx->layer_fds[layer]);
            }
            complete_deferred_experts();
            pos++;

            // Final norm + LM head
            if (ctx->final_norm_w) {
                float *normed = malloc(HIDDEN_DIM * sizeof(float));
                cpu_rms_norm(ctx->hidden, ctx->final_norm_w, normed, HIDDEN_DIM, RMS_NORM_EPS);
                memcpy(ctx->hidden, normed, HIDDEN_DIM * sizeof(float));
                free(normed);
            }

            lm_head_forward(ctx->wf, ctx->hidden, ctx->logits);
            next_token = flashmoe_sample(ctx->logits, VOCAB_SIZE);
            flashmoe_score(ctx, next_token);

            // Think budget: force end thinking
            if (in_think && g_think_budget > 0 && think_tokens >= g_think_budget) {
                next_token = THINK_END_TOKEN;
                in_think = 0;
            }

            ctx->tokens_generated++;

            // Compute tok/s
            double elapsed_gen = now_ms() - gen_start;
            ctx->tokens_per_second = elapsed_gen > 0 ? (ctx->tokens_generated - 1) * 1000.0 / elapsed_gen : 0;

            // Invoke callback
            token_text = decode_token(ctx->vocab, next_token);
            NSLog(@"[gen] token %d: id=%d text=\"%s\" (%.1f tok/s)",
                  ctx->tokens_generated, next_token,
                  token_text ? token_text : "(null)",
                  ctx->tokens_per_second);
            if (callback) {
                int stop = callback(utf8_stream_push(&ctx->utf8, token_text), next_token, ctx->tokens_generated,
                                    ctx->tokens_per_second, user_data);
                if (stop) break;
            }
        }

        ctx->total_time_ms = now_ms() - t0;
        double gen_elapsed = now_ms() - gen_start;
        if (ctx->tokens_generated > 1 && gen_elapsed > 0) {
            ctx->tokens_per_second = (ctx->tokens_generated - 1) * 1000.0 / gen_elapsed;
        }

        // Persist state for KV cache reuse in next turn
        ctx->current_pos = pos;
        ctx->turn_count++;
        ctx->last_token = next_token;

        free(pt->ids);
        free(pt);

        return ctx->tokens_generated;
    }
}

// ============================================================================
// Continuation generation — reuses KV cache from previous turns
// ============================================================================

static int flashmoe_generate_continuation_impl(
    FlashMoEContext *ctx,
    const char *user_content,
    int raw,
    int max_tokens,
    FlashMoETokenCallback callback,
    void *user_data
);

int flashmoe_generate_continuation(
    FlashMoEContext *ctx,
    const char *user_content,
    int max_tokens,
    FlashMoETokenCallback callback,
    void *user_data
) {
    return flashmoe_generate_continuation_impl(ctx, user_content, 0, max_tokens, callback, user_data);
}

int flashmoe_generate_continuation_raw(
    FlashMoEContext *ctx,
    const char *text,
    int max_tokens,
    FlashMoETokenCallback callback,
    void *user_data
) {
    return flashmoe_generate_continuation_impl(ctx, text, 1, max_tokens, callback, user_data);
}

static int flashmoe_generate_continuation_impl(
    FlashMoEContext *ctx,
    const char *user_content,
    int raw,
    int max_tokens,
    FlashMoETokenCallback callback,
    void *user_data
) {
    if (!ctx || !ctx->loaded || !user_content) {
        if (ctx) snprintf(ctx->last_error, sizeof(ctx->last_error), "Engine not loaded or invalid arguments");
        return -1;
    }
    if (ctx->turn_count == 0) {
        snprintf(ctx->last_error, sizeof(ctx->last_error), "No previous turn — use flashmoe_generate first");
        return -1;
    }

    @autoreleasepool {
        atomic_store(&ctx->cancelled, 0);
        utf8_stream_reset(&ctx->utf8);
        ctx->tokens_generated = 0;
        ctx->tokens_per_second = 0;

        double t0 = now_ms();

        // Tokenize only the new turn (with continuation markers)
        PromptTokens *pt = flashmoe_tokenize_continuation_turn(user_content, ctx->last_token, raw);
        if (!pt) {
            snprintf(ctx->last_error, sizeof(ctx->last_error), "Failed to tokenize continuation turn");
            return -1;
        }
        if (pt->count == 0) {  // no new words, and the last reply had come to its end
            free(pt->ids); free(pt);
            snprintf(ctx->last_error, sizeof(ctx->last_error), "Nothing to go on from");
            return -1;
        }

        int K = ctx->K;
        int pos = ctx->current_pos;  // Resume from where we left off

        // Check we have room in the KV cache
        if (pos + pt->count + 64 > g_kv_seq_len) {
            NSLog(@"[FlashMoE] Context full (%d + %d + 64 > %d), resetting to fresh generation",
                  pos, pt->count, g_kv_seq_len);
            free(pt->ids); free(pt);
            // Fall back to full generation with chat template
            // Caller should handle this by using flashmoe_generate instead
            snprintf(ctx->last_error, sizeof(ctx->last_error), "Context window full, reset required");
            return -2;  // Signal to caller: context full, need reset
        }

        if (pos + pt->count + max_tokens > g_kv_seq_len) max_tokens = g_kv_seq_len - pos - pt->count;

        // NOTE: No reset_delta_net_state() — reuse KV caches and linear attention state

        // ---- Prefill continuation tokens ----
        if (pt->count > 1) {
            int read = flashmoe_read_prompt(ctx, pt, 0, pt->count - 1, &pos, NULL, 0, callback, user_data);
            if (read <= 0) {
                free(pt->ids); free(pt);
                return read < 0 ? -1 : ctx->tokens_generated;
            }
        }

        // Last prefill token
        {
            embed_lookup(ctx->wf, pt->ids[pt->count - 1], ctx->hidden);
            hc_begin_token(pt->ids[pt->count - 1]);  // Qwen4 n-gram hash (no-op for other models)
            for (int layer = 0; layer < g_cfg.num_layers; layer++) {
                int is_full = ((layer + 1) % FULL_ATTN_INTERVAL == 0);
                fused_layer_forward(ctx->wf, layer, ctx->hidden,
                                    is_full ? ctx->kv_caches[layer] : NULL,
                                    is_full ? NULL : ctx->layer_states[layer],
                                    pos,
                                    ctx->layer_mmaps[layer] != MAP_FAILED ? ctx->layer_mmaps[layer] : NULL,
                                    K, ctx->layer_fds[layer]);
            }
            complete_deferred_experts();
            pos++;
        }

        // ---- Final norm + LM head + sample first token ----
        if (ctx->final_norm_w) {
            float *normed = malloc(HIDDEN_DIM * sizeof(float));
            cpu_rms_norm(ctx->hidden, ctx->final_norm_w, normed, HIDDEN_DIM, RMS_NORM_EPS);
            memcpy(ctx->hidden, normed, HIDDEN_DIM * sizeof(float));
            free(normed);
        }

        lm_head_forward(ctx->wf, ctx->hidden, ctx->logits);
        int next_token = flashmoe_sample(ctx->logits, VOCAB_SIZE);
        flashmoe_score(ctx, next_token);

        ctx->ttft_ms = now_ms() - t0;
        ctx->tokens_generated = 1;

        const char *token_text = decode_token(ctx->vocab, next_token);
        if (callback) {
            double gen_time = now_ms() - t0 - ctx->ttft_ms;
            double tps = gen_time > 0 ? 1000.0 / gen_time : 0;
            int stop = callback(utf8_stream_push(&ctx->utf8, token_text), next_token, ctx->tokens_generated, tps, user_data);
            if (stop) {
                free(pt->ids); free(pt);
                ctx->current_pos = pos;
                ctx->turn_count++;
                ctx->last_token = next_token;
                ctx->total_time_ms = now_ms() - t0;
                return ctx->tokens_generated;
            }
        }

        // Prompts that end with an open think block ("<think>" for Qwen4, "<think>\n"
        // for Qwen3.5): generation starts inside it.
        int in_think = (next_token == THINK_START_TOKEN ||
                        (flashmoe_prompt_ends_in_think(pt) && next_token != THINK_END_TOKEN)) ? 1 : 0;
        int think_tokens = 0;

        // ---- Auto-regressive generation loop ----
        double gen_start = now_ms();

        for (int gen = 1; gen < max_tokens; gen++) {
            if (atomic_load(&ctx->cancelled)) break;

            if (next_token == EOS_TOKEN_1 || next_token == EOS_TOKEN_2) break;

            if (next_token == THINK_START_TOKEN) in_think = 1;
            if (next_token == THINK_END_TOKEN) in_think = 0;
            if (in_think) think_tokens++;

            embed_lookup(ctx->wf, next_token, ctx->hidden);

            hc_begin_token(next_token);  // Qwen4 n-gram hash (no-op for other models)
            for (int layer = 0; layer < g_cfg.num_layers; layer++) {
                int is_full = ((layer + 1) % FULL_ATTN_INTERVAL == 0);
                fused_layer_forward(ctx->wf, layer, ctx->hidden,
                                    is_full ? ctx->kv_caches[layer] : NULL,
                                    is_full ? NULL : ctx->layer_states[layer],
                                    pos,
                                    ctx->layer_mmaps[layer] != MAP_FAILED ? ctx->layer_mmaps[layer] : NULL,
                                    K, ctx->layer_fds[layer]);
            }
            complete_deferred_experts();
            pos++;

            if (ctx->final_norm_w) {
                float *normed = malloc(HIDDEN_DIM * sizeof(float));
                cpu_rms_norm(ctx->hidden, ctx->final_norm_w, normed, HIDDEN_DIM, RMS_NORM_EPS);
                memcpy(ctx->hidden, normed, HIDDEN_DIM * sizeof(float));
                free(normed);
            }

            lm_head_forward(ctx->wf, ctx->hidden, ctx->logits);
            next_token = flashmoe_sample(ctx->logits, VOCAB_SIZE);
            flashmoe_score(ctx, next_token);

            if (in_think && g_think_budget > 0 && think_tokens >= g_think_budget) {
                next_token = THINK_END_TOKEN;
                in_think = 0;
            }

            ctx->tokens_generated++;
            double elapsed_gen = now_ms() - gen_start;
            ctx->tokens_per_second = elapsed_gen > 0 ? (ctx->tokens_generated - 1) * 1000.0 / elapsed_gen : 0;

            token_text = decode_token(ctx->vocab, next_token);
            if (callback) {
                int stop = callback(utf8_stream_push(&ctx->utf8, token_text), next_token, ctx->tokens_generated,
                                    ctx->tokens_per_second, user_data);
                if (stop) break;
            }
        }

        ctx->total_time_ms = now_ms() - t0;
        double gen_elapsed = now_ms() - gen_start;
        if (ctx->tokens_generated > 1 && gen_elapsed > 0) {
            ctx->tokens_per_second = (ctx->tokens_generated - 1) * 1000.0 / gen_elapsed;
        }

        ctx->current_pos = pos;
        ctx->turn_count++;
        ctx->last_token = next_token;

        free(pt->ids);
        free(pt);

        return ctx->tokens_generated;
    }
}

int flashmoe_read(FlashMoEContext *ctx, const char *text, int fresh, FlashMoETokenCallback callback, void *user_data) {
    // works out one token and throws it away: the model never reads that one
    int r = fresh ? flashmoe_generate(ctx, text, 1, callback, user_data)
                  : flashmoe_generate_continuation_impl(ctx, text, 1, 1, callback, user_data);
    if (r >= 0 && ctx->turn_count > 0) ctx->last_token = -1;
    return r;
}

void flashmoe_cancel(FlashMoEContext *ctx) {
    if (!ctx) return;
    atomic_store(&ctx->cancelled, 1);
}

void flashmoe_reset(FlashMoEContext *ctx) {
    if (!ctx || !ctx->loaded) return;
    mark_free();

    @autoreleasepool {
        // Wait for any in-flight GPU work
        if (g_deferred.active) {
            [g_deferred.cmd_experts waitUntilCompleted];
            g_deferred.active = 0;
            g_deferred.cmd_experts = nil;
        }

        // Reset delta-net state
        reset_delta_net_state();

        // Reset KV caches
        for (int i = 0; i < g_cfg.num_layers; i++) {
            if (ctx->kv_caches[i]) {
                ctx->kv_caches[i]->len = 0;
            }
        }

        // Reset conversation position
        ctx->current_pos = 0;
        ctx->turn_count = 0;
        ctx->last_token = -1;

        // Reset stats
        ctx->tokens_generated = 0;
        ctx->tokens_per_second = 0;
        ctx->total_time_ms = 0;
        ctx->ttft_ms = 0;
    }
}

void flashmoe_get_stats(FlashMoEContext *ctx, FlashMoEStats *stats) {
    if (!ctx || !stats) return;

    memset(stats, 0, sizeof(FlashMoEStats));

    if (ctx->loaded) {
        snprintf(stats->model_name, sizeof(stats->model_name), "%s",
                 g_model_path_for_tokenizer ? g_model_path_for_tokenizer : "unknown");
        stats->num_layers = g_cfg.num_layers;
        stats->num_linear_layers = g_cfg.num_linear_layers;
        stats->num_full_attn_layers = g_cfg.num_full_attn_layers;
        stats->num_experts = g_cfg.num_experts;
        stats->active_experts_k = ctx->K;
        stats->hidden_dim = HIDDEN_DIM;
        stats->vocab_size = VOCAB_SIZE;
        stats->num_attn_heads = g_cfg.num_attn_heads;
        stats->num_kv_heads = g_cfg.num_kv_heads;
        stats->head_dim = g_cfg.head_dim;
        stats->moe_intermediate = g_cfg.moe_intermediate;
        stats->is_smoke_test = (g_cfg.num_experts < 512) ? 1 : 0;
        stats->prompt_style = (g_cfg.hc_count > 1) ? 1 : 0;

        // Determine expert quantization bits
        if (g_use_2bit)          stats->expert_quant_bits = 2;
        else if (g_use_q3_experts) stats->expert_quant_bits = 3;
        else                      stats->expert_quant_bits = 4;

        // Dense weights are MLX 4-bit (group_size=64) with BF16 scales+biases
        // Effective bits/param: 4 (weight) + 16/64 (scale) + 16/64 (bias) = 4.5 bits/param
        stats->dense_quant_bits = 4;
        stats->dense_avg_bits = 4.5f;

        stats->weight_file_bytes = ctx->wf ? ctx->wf->size : 0;
        stats->expert_size_each = (size_t)active_expert_size();

        // Compute total expert file bytes
        size_t total_expert = 0;
        for (int i = 0; i < g_cfg.num_layers; i++) {
            total_expert += ctx->layer_mmap_sizes[i];
        }
        stats->expert_file_bytes = total_expert;

        // Approximate Metal buffer bytes
        stats->metal_buffer_bytes = (size_t)g_cfg.expert_size_computed * MAX_K * 2 +  // expert data (double-buffered)
                                    (size_t)HIDDEN_DIM * sizeof(float) * 20 +  // various working buffers
                                    (size_t)VOCAB_SIZE * sizeof(float);          // logits
    }

    stats->tokens_per_second = ctx->tokens_per_second;
    stats->tokens_generated = ctx->tokens_generated;
    stats->total_time_ms = ctx->total_time_ms;
    stats->ttft_ms = ctx->ttft_ms;
}

int flashmoe_validate_model(const char *model_path) {
    if (!model_path) return -1;

    // Check config.json
    char path[1024];
    snprintf(path, sizeof(path), "%s/config.json", model_path);
    if (access(path, R_OK) != 0) return -1;

    // Check model_weights.bin
    snprintf(path, sizeof(path), "%s/model_weights.bin", model_path);
    if (access(path, R_OK) != 0) return -1;

    // Check model_weights.json
    snprintf(path, sizeof(path), "%s/model_weights.json", model_path);
    if (access(path, R_OK) != 0) return -1;

    // Check for at least one expert layer file
    snprintf(path, sizeof(path), "%s/packed_experts/layer_00.bin", model_path);
    int has_4bit = (access(path, R_OK) == 0);

    snprintf(path, sizeof(path), "%s/packed_experts_tiered/layer_00.bin", model_path);
    int has_tiered = (access(path, R_OK) == 0);

    snprintf(path, sizeof(path), "%s/packed_experts_2bit/layer_00.bin", model_path);
    int has_2bit = (access(path, R_OK) == 0);

    if (!has_4bit && !has_tiered && !has_2bit) return -1;

    // A download in progress already has layer_00: require every expert layer, and for
    // Qwen4 every n-gram file, so a half-downloaded model is not offered for loading.
    @autoreleasepool {
        snprintf(path, sizeof(path), "%s/config.json", model_path);
        NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:path]];
        NSDictionary *root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (![root isKindOfClass:[NSDictionary class]]) return -1;
        NSDictionary *tc = [root[@"text_config"] isKindOfClass:[NSDictionary class]] ? root[@"text_config"] : root;
        int layers = [tc[@"num_hidden_layers"] intValue];
        const char *dir = has_4bit ? "packed_experts" : has_tiered ? "packed_experts_tiered" : "packed_experts_2bit";
        for (int i = 1; i < layers; i++) {
            snprintf(path, sizeof(path), "%s/%s/layer_%02d.bin", model_path, dir, i);
            if (access(path, R_OK) != 0) return -1;
        }
        NSDictionary *fm = [root[@"flashmoe"] isKindOfClass:[NSDictionary class]] ? root[@"flashmoe"] : nil;
        NSDictionary *ng = [fm[@"ngram"] isKindOfClass:[NSDictionary class]] ? fm[@"ngram"] : nil;
        NSArray *files = [ng[@"files"] isKindOfClass:[NSArray class]] ? ng[@"files"] : nil;
        for (id f in files) {
            if (![f isKindOfClass:[NSString class]]) return -1;
            snprintf(path, sizeof(path), "%s/%s", model_path, [(NSString *)f UTF8String]);
            if (access(path, R_OK) != 0) return -1;
        }
    }

    return 0;
}

int flashmoe_turn_count(FlashMoEContext *ctx) {
    if (!ctx) return 0;
    return ctx->turn_count;
}

const char *flashmoe_last_error(FlashMoEContext *ctx) {
    if (!ctx) return "NULL context";
    return ctx->last_error;
}

