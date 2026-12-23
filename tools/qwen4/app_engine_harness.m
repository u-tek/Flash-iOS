// app_engine_harness.m — drive the iOS app's engine API (FlashMoEEngine.m) on a Mac.
//
// The CLI test (qwen4-engine-test, job "engine") checks the shared layer code. This
// harness goes through the same entry points the app calls: flashmoe_load, generate,
// generate_continuation, reset, unload/reload, with greedy sampling. Every token that
// enters the model is logged by the engine (FLASH_MOE_TRACE_TOKENS) and every sampled
// token by this harness ("S <id>"), so tools/qwen4/app_check.py can replay the whole
// session through the numpy reference and check each sampled token.
//
//   clang -O2 -fobjc-arc -DACCELERATE_NEW_LAPACK -I metal_infer -I FlashMoE-iOS/FlashMoEEngine \
//     FlashMoE-iOS/FlashMoEEngine/FlashMoEEngine.m tools/qwen4/app_engine_harness.m \
//     -framework Metal -framework Foundation -framework Accelerate -lcompression -o metal_infer/app_harness
//   (cd metal_infer && ./app_harness MODEL_DIR TRACE_FILE [BROKEN_MODEL_DIR [LAYER_FILE]])
//   LAYER_FILE: an expert file of MODEL_DIR that may be cut short and mended again.
//   The binary must sit next to shaders.metal: runtime shader compiles look for its
//   #include "gguf_iq_shared.h" in the executable's directory.
//
// Exit status 0 = all in-process checks passed (the replay check is separate).

#import <Foundation/Foundation.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include "FlashMoEEngine.h"

#define MAXG 256

typedef struct {
    int ids[MAXG];
    int n;
} Gen;

static FILE *g_trace;
static int g_fail;

#define CHECK(cond, ...) do { \
    if (cond) { printf("ok   " __VA_ARGS__); printf("\n"); } \
    else { printf("FAIL " __VA_ARGS__); printf("\n"); g_fail = 1; } \
} while (0)

static FlashMoEContext *g_score_ctx;
static int g_scored, g_score_bad;

static void check_score(FlashMoEContext *ctx) {
    float p = 0, q = 0, sum = 0, before = 2;
    int n = flashmoe_token_score(ctx, &p);
    g_scored++;
    sum = p;
    int ok = n == 5 && p > 0 && p <= 1.0001f;
    for (int i = 0; i < n; i++) {
        if (!flashmoe_rival(ctx, i, &q)) ok = 0;
        if (q > p + 1e-5f || q > before + 1e-6f) ok = 0;   // sorted, none above the one written
        before = q; sum += q;
    }
    if (!ok || sum > 1.001f) g_score_bad++;
}

// Reading ahead: the token worked out at the end is not part of the session.
static int on_read(const char *text, int id, int n, double tps, void *ud) {
    (void)text; (void)id; (void)n; (void)tps; (void)ud;
    return 0;
}

static int on_token(const char *text, int id, int n, double tps, void *ud) {
    (void)text; (void)n; (void)tps;
    if (id < 0) return 0;  // prefill progress report
    if (g_score_ctx) check_score(g_score_ctx);
    Gen *g = (Gen *)ud;
    if (g->n < MAXG) g->ids[g->n++] = id;
    fprintf(g_trace, "S %d\n", id);
    fflush(g_trace);
    return 0;
}

// Stops the engine at the first sign of progress on the prompt.
static FlashMoEContext *g_stop_ctx;
static int g_progress;
static int on_token_stop(const char *text, int id, int n, double tps, void *ud) {
    if (id < 0) { g_progress++; flashmoe_cancel(g_stop_ctx); return 0; }
    return on_token(text, id, n, tps, ud);
}

static double seconds(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

static void print_gen(const char *label, const Gen *g) {
    printf("%-14s", label);
    for (int i = 0; i < g->n; i++) printf(" %d", g->ids[i]);
    printf("\n");
}

static int same(const Gen *a, const Gen *b) {
    return a->n == b->n && memcmp(a->ids, b->ids, (size_t)a->n * sizeof(int)) == 0;
}

static int load(FlashMoEContext *ctx, const char *model) {
    FlashMoEConfig cfg;
    memset(&cfg, 0, sizeof(cfg));
    char *copy = strdup(model);  // freed below: the engine must not keep the caller's string
    cfg.model_path = copy;
    cfg.verbose = 1;
    int rc = flashmoe_load(ctx, &cfg);
    memset(copy, 'x', strlen(copy));
    free(copy);
    return rc;
}

// Saved prompt-header states (FlashMoEEngine's prompt prefix cache).
static int prefix_files(void) {
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    NSString *dir = [caches stringByAppendingPathComponent:@"FlashMoEPrefix"];
    int n = 0;
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil])
        if ([f.pathExtension isEqualToString:@"fmpc"]) n++;
    return n;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 3) {
            fprintf(stderr, "usage: %s MODEL_DIR TRACE_FILE [BROKEN_MODEL_DIR]\n", argv[0]);
            return 2;
        }
        const char *model = argv[1], *trace = argv[2];
        setenv("FLASH_MOE_TEMP", "0", 1);  // greedy, so the reference can predict every token
        setenv("FLASH_MOE_TRACE_TOKENS", trace, 1);
        FILE *t = fopen(trace, "w");
        if (t) fclose(t);
        g_trace = fopen(trace, "a");
        if (!g_trace) { perror(trace); return 2; }

        const char *prompt =
            "<|im_start|>system\nReasoning effort is set to low.<|im_end|>\n"
            "<|im_start|>user\nHello there<|im_end|>\n"
            "<|im_start|>assistant\n<think>";
        const int n1 = 12, n2 = 8, n3 = 6;

        CHECK(flashmoe_validate_model(model) == 0, "validate: complete model accepted");
        if (argc > 3)
            CHECK(flashmoe_validate_model(argv[3]) != 0, "validate: model with a missing n-gram file rejected");

        flashmoe_clear_prefix_cache();   // start without saved prompt states
        FlashMoEContext *ctx = flashmoe_create();
        CHECK(load(ctx, model) == 0, "load: %s", flashmoe_last_error(ctx));

        FlashMoEStats st;
        memset(&st, 0, sizeof(st));
        flashmoe_get_stats(ctx, &st);
        CHECK(st.prompt_style == 1, "stats: prompt_style %d (Qwen4 = 1), vocab %d, layers %d",
              st.prompt_style, st.vocab_size, st.num_layers);

        // 1. fresh conversation
        Gen a = {0};
        int r = flashmoe_generate(ctx, prompt, n1, on_token, &a);
        print_gen("turn 1", &a);
        CHECK(r == n1 && a.n == n1, "generate: %d tokens (want %d)", a.n, n1);
        CHECK(flashmoe_turn_count(ctx) == 1, "turn count after turn 1: %d", flashmoe_turn_count(ctx));
        CHECK(prefix_files() == 1, "prompt cache: %d saved state(s) after turn 1 (want 1: the system turn)", prefix_files());

        // 2. follow-up that reuses the cached state
        Gen b = {0};
        r = flashmoe_generate_continuation(ctx, "Tell me more.", n2, on_token, &b);
        print_gen("turn 2", &b);
        CHECK(r == n2 && b.n == n2, "continuation: %d tokens (want %d), rc %d", b.n, n2, r);

        // 3. follow-up with reasoning off (prompt ends <think></think>)
        flashmoe_set_reasoning_off(1);
        Gen c = {0};
        r = flashmoe_generate_continuation(ctx, "Short answer?", n3, on_token, &c);
        flashmoe_set_reasoning_off(0);
        print_gen("turn 3", &c);
        CHECK(r == n3 && c.n == n3, "continuation, reasoning off: %d tokens (want %d)", c.n, n3);

        // 4. reset, same prompt: must repeat turn 1 exactly
        flashmoe_reset(ctx);
        Gen d = {0};
        flashmoe_generate(ctx, prompt, n1, on_token, &d);
        print_gen("after reset", &d);
        CHECK(same(&a, &d), "reset: same tokens as turn 1 (system turn restored from the prompt cache)");

        // 4b. turn 2 again, written out in full (the raw continuation the hub's tool
        // loop uses): must repeat turn 2 exactly
        Gen b2 = {0};
        r = flashmoe_generate_continuation_raw(ctx,
                "<|im_end|>\n<|im_start|>user\nTell me more.<|im_end|>\n<|im_start|>assistant\n<think>",
                n2, on_token, &b2);
        print_gen("raw turn 2", &b2);
        CHECK(r == n2 && same(&b, &b2), "raw continuation: same tokens as turn 2 (rc %d)", r);

        // 4c. a message read while it's typed, in pieces: must repeat turns 1 and 2 exactly
        flashmoe_reset(ctx);
        Gen junk = {0}, a3 = {0}, b3 = {0};
        const char *head = "<|im_start|>system\nReasoning effort is set to low.<|im_end|>\n<|im_start|>user\nHello";
        r = flashmoe_read(ctx, head, 1, on_read, &junk);
        CHECK(r >= 0, "read ahead: start of the prompt (rc %d)", r);
        r = flashmoe_generate_continuation_raw(ctx, " there<|im_end|>\n<|im_start|>assistant\n<think>", n1, on_token, &a3);
        print_gen("typed turn 1", &a3);
        CHECK(same(&a, &a3), "read ahead: same tokens as turn 1 (rc %d)", r);
        // ... then something typed and deleted again before turn 2
        CHECK(flashmoe_mark(ctx) == 0, "mark");
        r = flashmoe_read(ctx, "<|im_end|>\n<|im_start|>user\nNever mind", 0, on_read, &junk);
        CHECK(r >= 0 && flashmoe_rewind(ctx) == 0, "rewind (rc %d)", r);
        r = flashmoe_read(ctx, "<|im_end|>\n<|im_start|>user\nTell me", 0, on_read, &junk);
        r = flashmoe_generate_continuation_raw(ctx, " more.<|im_end|>\n<|im_start|>assistant\n<think>", n2, on_token, &b3);
        print_gen("typed turn 2", &b3);
        CHECK(same(&b, &b3), "read ahead after a rewind: same tokens as turn 2 (rc %d)", r);

        // 4d. certainty: greedy, so nothing was likelier than the token written
        flashmoe_set_scores(ctx, 1);
        Gen sc = {0};
        g_score_ctx = ctx;
        flashmoe_reset(ctx);
        flashmoe_generate(ctx, prompt, n1, on_token, &sc);
        g_score_ctx = NULL;
        flashmoe_set_scores(ctx, 0);
        CHECK(same(&a, &sc) && g_scored == n1 && g_score_bad == 0, "certainty: %d tokens scored, %d wrong", g_scored, g_score_bad);

        // 4e. stopped while it reads the prompt: nothing written, and the next turn starts clean
        flashmoe_clear_prefix_cache();
        flashmoe_reset(ctx);
        Gen none = {0}, f = {0};
        g_stop_ctx = ctx;
        r = flashmoe_generate(ctx, prompt, n1, on_token_stop, &none);
        CHECK(r == 0 && none.n == 0 && g_progress > 0 && flashmoe_turn_count(ctx) == 0,
              "stopped while reading: rc %d, %d tokens, %d progress reports, %d turns", r, none.n, g_progress, flashmoe_turn_count(ctx));
        flashmoe_generate(ctx, prompt, n1, on_token, &f);
        print_gen("after stop", &f);
        CHECK(same(&a, &f), "after stopping: same tokens as turn 1");

        // 4f. an expert file cut short under the engine: an error, not made-up text
        const char *batch = getenv("FLASH_MOE_PROMPT_BATCH");
        if (argc > 4 && !(batch && atoi(batch) == 0)) {
            NSString *path = @(argv[4]);
            NSData *whole = [[NSData alloc] initWithContentsOfFile:path];   // a copy, not a mapping
            CHECK(whole.length > 0 && truncate(argv[4], (off_t)(whole.length / 2)) == 0, "cut %s in half", argv[4]);
            flashmoe_clear_prefix_cache();
            flashmoe_reset(ctx);
            Gen cut = {0};
            r = flashmoe_generate(ctx, prompt, n1, on_token, &cut);
            CHECK(r == -1 && cut.n == 0 && strstr(flashmoe_last_error(ctx), "expert"), "half an expert file: rc %d, %d tokens, \"%s\"",
                  r, cut.n, flashmoe_last_error(ctx));
            FILE *mend = fopen(argv[4], "r+b");   // in place: the engine has the file open
            CHECK(mend && fwrite(whole.bytes, 1, whole.length, mend) == whole.length && fclose(mend) == 0, "mended");
            Gen m = {0};
            flashmoe_generate(ctx, prompt, n1, on_token, &m);
            print_gen("after mending", &m);
            CHECK(same(&a, &m), "after mending: same tokens as turn 1");
        }

        // 4g. a long prompt, for its speed
        {
            NSMutableString *text = [NSMutableString stringWithString:@"<|im_start|>user\n"];
            for (int i = 0; i < 60; i++) [text appendString:@"The quick brown fox. "];
            [text appendString:@"<|im_end|>\n<|im_start|>assistant\n<think>"];
            Gen l = {0};
            double t0 = seconds();
            r = flashmoe_generate(ctx, text.UTF8String, 1, on_token, &l);
            print_gen("long prompt", &l);
            CHECK(r == 1 && l.n == 1, "long prompt: %.2f s", seconds() - t0);
        }

        // 5. unload + load (frees and rebuilds all Qwen4 GPU state), same prompt again
        flashmoe_unload(ctx);
        CHECK(load(ctx, model) == 0, "reload: %s", flashmoe_last_error(ctx));
        Gen e = {0};
        flashmoe_generate(ctx, prompt, n1, on_token, &e);
        print_gen("after reload", &e);
        CHECK(same(&a, &e), "reload: same tokens as turn 1 (prompt cache read back after reload)");
        flashmoe_unload(ctx);

        // 6. a model directory with an n-gram file missing must fail to load cleanly
        if (argc > 3) {
            int rc = load(ctx, argv[3]);
            const char *err = flashmoe_last_error(ctx);
            CHECK(rc != 0 && err && strstr(err, "Qwen4"), "missing n-gram file: load rc %d, error \"%s\"",
                  rc, err ? err : "");
            if (rc == 0) flashmoe_unload(ctx);
        }

        flashmoe_destroy(ctx);
        fclose(g_trace);
        printf(g_fail ? "HARNESS FAIL\n" : "HARNESS PASS\n");
        return g_fail;
    }
}
