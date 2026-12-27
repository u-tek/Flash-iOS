// ============================================================================
// Qwen4: reading a prompt many tokens at once
//
// Included by infer.m after fused_layer_forward. That function runs one token through all
// layers; q4b_read runs a batch of tokens through layer 1, then layer 2, and so on. A layer
// only needs what earlier tokens left behind in that same layer, so the result is the same,
// but each weight is fetched once for the whole batch, and so is each expert: on a phone
// most of the time goes into reading experts from storage, and 512 tokens need about 230 of
// a layer's 256 experts instead of 512 x 8.
//
// Per layer:
//   1. in runs of 64 tokens: [n-gram embedding], mixer, attention, mixer, expert scores and
//      the shared expert, all on the GPU. Linear attention goes through the tokens in order
//      inside the kernel. Full attention stops once for the CPU, which norms and rotates the
//      queries and keys, adds to the caches and picks the positions (qwen4_qsa.inc)
//   2. the CPU picks each token's experts and lists the tokens of each expert
//   3. in waves of 8: read the experts that aren't in memory (expert_ram.inc), run each on all its
//      tokens, add the weighted results per token. The next wave is read while the GPU runs this one
//
// It leaves behind exactly what the one-at-a-time loop does: convolution and delta-net state,
// key/value caches, sparse-attention keys, n-gram history.
//
// For tests: FLASH_MOE_PROMPT_BATCH=<tokens> (0 = off), FLASH_MOE_PROMPT_RUN=<tokens per run>,
// FLASH_MOE_PROMPT_UNTIL=<position after which tokens go one at a time>.
// ============================================================================

#include <limits.h>
#if TARGET_OS_IOS
#include <os/proc.h>
#endif

typedef struct {
    uint32_t rows, cols, groups, in_stride, out_stride, first, tiles, gather;
} Q4BMat;                                    // shaders.metal has the same three
typedef struct {
    uint32_t n, dim, hc, lr, total, conv_dim, key_heads, value_heads;
    float eps, inv_scale;
} Q4BDims;
typedef struct { uint32_t heads, heads_per_kv, kv_dim, sel_stride; float scale; } Q4BAttn;

enum { Q4B_MAT4, Q4B_GATE_UP, Q4B_MAT8, Q4B_KINDS };

enum {
    Q4B_NORM, Q4B_ACT, Q4B_MIX, Q4B_INJECT, Q4B_PLE_GATE, Q4B_CONV, Q4B_CONV_SAVE, Q4B_QK_NORM,
    Q4B_DECAY, Q4B_DELTA, Q4B_SCALE, Q4B_ATTENTION, Q4B_ADD, Q4B_PIPES
};

// Where everything is in the one buffer, in bytes.
typedef struct {
    size_t H, X, di, Y, gate, emb;            // for the whole batch
    size_t act, out, tok, weight, items, spans;  // experts: results, and who picked what
    size_t di_a, xa, yo;                      // for one run: the attention block's
    size_t hn, mix;                           // ... and these share one place, a step at a time
    size_t key, query, value;
    size_t qkv, conv, z, dn, gated, alpha, beta, decay, bgate;
    size_t qp, k, v, qk, q, qgate, aout, sel, span;
    size_t sact, seg;
    size_t size;
} Q4BPlan;

typedef struct { int expert[MAX_K], n, p0, p1; } Q4BWave;

static struct {
    int ready, off;                           // pipelines are there; this model can't
    id<MTLComputePipelineState> mul[Q4B_KINDS][4], pipe[Q4B_PIPES];
    int size, run;                            // tokens the buffer is made for
    Q4BPlan p;
    id<MTLBuffer> mem;
    int *pick, *first, *seen;                 // [size * K] experts; [experts + 1]; [size]
    float *pick_w;
    Q4BWave *waves;
    InferPreadTask tasks[2][MAX_K];           // of the wave the GPU runs and the one being read:
    int task_of[2][MAX_K], reads[2];          // which of its experts each read is for, and how many
    id<MTLBuffer> from[2][MAX_K];             // where its experts are
    char error[256];
    double t_storage, t_gpu;                  // of the current batch, ms spent waiting
    size_t bytes;
    int blocks, kept;                         // experts read, and those that were in memory
} g_q4b;

// Buffers only: called when a prompt has been read.
static void q4b_free(void) {
    g_q4b.mem = nil;
    free(g_q4b.pick); free(g_q4b.first); free(g_q4b.seen); free(g_q4b.pick_w); free(g_q4b.waves);
    g_q4b.pick = g_q4b.first = g_q4b.seen = NULL;
    g_q4b.pick_w = NULL;
    g_q4b.waves = NULL;
    g_q4b.size = 0;
}

static void q4b_release(void) {
    q4b_free();
    for (int i = 0; i < Q4B_KINDS; i++) for (int j = 0; j < 4; j++) g_q4b.mul[i][j] = nil;
    for (int i = 0; i < Q4B_PIPES; i++) g_q4b.pipe[i] = nil;
    g_q4b.ready = g_q4b.off = 0;
}

static int q4b_env(const char *name, int otherwise) {
    const char *s = getenv(name);
    return s && *s ? atoi(s) : otherwise;
}

// Only the plain case is handled here: 4-bit weights, experts straight from their files.
static int q4b_supported(int K) {
    if (g_use_2bit || g_use_q3_experts || g_use_tiered || g_use_lz4 || g_malloc_cache || g_expert_cache ||
        g_pred_enabled || g_routing_log || linear_attn_bypass || !gpu_linear_attn_enabled) return 0;
    if (K < 1 || K > MAX_K || HEAD_DIM != 256 || LINEAR_KEY_DIM != 128 || LINEAR_VALUE_DIM != 128 ||
        CONV_KERNEL_SIZE != 4 || GROUP_SIZE != 64 || (g_hc.lr + g_hc.hc) % 4) return 0;
    if (!g_metal->gated_rms_norm || !g_metal->delta_net_step || !g_metal->attn_scores_pipe ||
        !g_metal->buf_multi_expert_data[0] || !g_metal->buf_multi_expert_data_B[0]) return 0;
    for (int l = 0; l < NUM_LAYERS; l++) {
        const LayerWeightCache *c = &layer_cache[l];
        if (layer_expert_quant_kind(l) != EXPERT_QUANT_4BIT) return 0;
        if (!c->gate_w || !c->sg_w || !c->su_w || !c->sd_w || !c->seg_w || c->sg_kind || c->su_kind || c->sd_kind ||
            c->sg_source || c->su_source || c->sd_source) return 0;
        if ((l + 1) % FULL_ATTN_INTERVAL == 0) {
            if (!c->q_w || !c->k_w || !c->v_w || !c->o_w || !c->q_norm_w || !c->k_norm_w || c->q_kind || c->k_kind ||
                c->v_kind || c->o_kind || c->q_source || c->k_source || c->v_source || c->o_source) return 0;
        } else {
            if (!c->qkv_w || !c->z_w || !c->a_w || !c->b_w || !c->out_proj_w || !c->conv1d_w || !c->A_log || !c->dt_bias ||
                !c->gated_norm_w || c->qkv_kind || c->z_kind || c->out_proj_kind || c->qkv_source || c->z_source ||
                c->out_proj_source) return 0;
        }
    }
    return 1;
}

static int q4b_init(int K) {
    if (g_q4b.ready) return 1;
    if (g_q4b.off) return 0;
    g_q4b.off = 1;
    if (!q4b_supported(K)) {
        fprintf(stderr, "[qwen4] prompts are read one token at a time: these settings have no batched path\n");
        return 0;
    }
    id<MTLComputePipelineState> (^make)(NSString *) = ^id<MTLComputePipelineState>(NSString *name) {
        NSError *err = nil;
        id<MTLFunction> fn = [g_metal->library newFunctionWithName:name];
        id<MTLComputePipelineState> p = fn ? [g_metal->device newComputePipelineStateWithFunction:fn error:&err] : nil;
        if (!p || p.threadExecutionWidth != 32 || p.maxTotalThreadsPerThreadgroup < 32) {
            fprintf(stderr, "[qwen4] prompts are read one token at a time: no kernel %s\n", [name UTF8String]);
            return nil;
        }
        return p;
    };
    NSArray *kinds = @[ @"q4b_mat4", @"q4b_gate_up", @"q4b_mat8" ];
    for (int i = 0; i < Q4B_KINDS; i++) {
        for (int j = 0; j < 4; j++) {
            g_q4b.mul[i][j] = make([NSString stringWithFormat:@"%@_%d", kinds[i], 8 >> j]);
            if (!g_q4b.mul[i][j]) return 0;
        }
    }
    NSArray *names = @[ @"q4b_norm", @"q4b_act", @"q4b_mix", @"q4b_inject", @"q4b_ple_gate", @"q4b_conv", @"q4b_conv_save",
                        @"q4b_qk_norm", @"q4b_decay", @"q4b_delta_net", @"q4b_scale", @"q4b_attention", @"q4b_add_experts" ];
    for (int i = 0; i < Q4B_PIPES; i++) {
        g_q4b.pipe[i] = make(names[i]);
        if (!g_q4b.pipe[i]) return 0;
    }
    io_pool_init();
    g_q4b.off = 0;
    g_q4b.ready = 1;
    return 1;
}

// ---- memory ------------------------------------------------------------------

static size_t q4b_take(size_t *top, size_t count) {  // floats, or anything of 4 bytes
    size_t at = *top;
    *top = (at + count * 4 + 255) & ~(size_t)255;
    return at;
}

static Q4BPlan q4b_plan(int size, int run, int K) {
    Q4BPlan p;
    size_t top = 0, B = (size_t)size, R = (size_t)run, N = g_hc.N, D = g_hc.D, di = g_hc.lr + g_hc.hc;
    p.H = q4b_take(&top, B * N);
    p.X = q4b_take(&top, B * D);
    p.di = q4b_take(&top, B * di);
    p.Y = q4b_take(&top, B * D);
    p.gate = q4b_take(&top, B * NUM_EXPERTS);
    p.emb = q4b_take(&top, B * g_hc.n_heads * g_hc.dim);
    p.act = q4b_take(&top, 2 * B * MOE_INTERMEDIATE);  // a wave holds up to 2 picks per token
    p.out = q4b_take(&top, 2 * B * D);
    p.tok = q4b_take(&top, B * K);
    p.weight = q4b_take(&top, B * K);
    p.items = q4b_take(&top, B * K);
    p.spans = q4b_take(&top, B * K * 4);
    p.di_a = q4b_take(&top, R * di);
    p.xa = q4b_take(&top, R * D);
    p.yo = q4b_take(&top, R * D);

    size_t from = top, end = top;
    p.hn = q4b_take(&top, R * N);
    p.mix = q4b_take(&top, R * N);
    end = MAX(end, top); top = from;
    p.key = q4b_take(&top, R * N);
    p.query = q4b_take(&top, R * N);
    p.value = q4b_take(&top, R * D);
    end = MAX(end, top); top = from;
    p.qkv = q4b_take(&top, R * LINEAR_CONV_DIM);
    p.conv = q4b_take(&top, R * LINEAR_CONV_DIM);
    p.z = q4b_take(&top, R * LINEAR_TOTAL_VALUE);
    p.dn = q4b_take(&top, R * LINEAR_TOTAL_VALUE);
    p.gated = q4b_take(&top, R * LINEAR_TOTAL_VALUE);
    p.alpha = q4b_take(&top, R * LINEAR_NUM_V_HEADS);
    p.beta = q4b_take(&top, R * LINEAR_NUM_V_HEADS);
    p.decay = q4b_take(&top, R * LINEAR_NUM_V_HEADS);
    p.bgate = q4b_take(&top, R * LINEAR_NUM_V_HEADS);
    end = MAX(end, top); top = from;
    size_t Q = NUM_ATTN_HEADS * HEAD_DIM, kvd = NUM_KV_HEADS * HEAD_DIM;
    p.qp = q4b_take(&top, R * 2 * Q);
    p.k = q4b_take(&top, R * kvd);
    p.v = q4b_take(&top, R * kvd);
    p.qk = q4b_take(&top, R * (g_qsa.n_heads + 1) * g_qsa.dim);
    p.q = q4b_take(&top, R * Q);
    p.qgate = q4b_take(&top, R * Q);
    p.aout = q4b_take(&top, R * Q);
    p.sel = q4b_take(&top, R * (g_qsa.budget + g_qsa.group));
    p.span = q4b_take(&top, R * 2);
    end = MAX(end, top); top = from;
    p.sact = q4b_take(&top, R * SHARED_INTERMEDIATE);
    p.seg = q4b_take(&top, R);
    p.size = MAX(end, top);
    return p;
}

// Makes room for a batch of up to n tokens. Returns its size, 0 if there is none to be had.
static int q4b_room(int n, int wanted, int K) {
    int run = MAX(q4b_env("FLASH_MOE_PROMPT_RUN", 64), 1), most = wanted;
    if (wanted < 0 && g_q4b.size >= MIN(n, 1024)) return g_q4b.size;
    if (wanted < 0) {
        most = 512;
#if TARGET_OS_IOS
        size_t spare = (os_proc_available_memory() + (size_t)atomic_load(&g_ram_kept)) / 16;
        for (most = 1024; most >= 32 && q4b_plan(most, MIN(run, most), K).size > spare; most /= 2) ;
        if (most < 32) return g_q4b.size;
#endif
    }
    int size = MIN(most, (n + 31) & ~31);
    if (g_q4b.size >= size && g_q4b.run == MIN(run, g_q4b.size)) return wanted < 0 ? g_q4b.size : most;
    for (; size > 0; size /= 2) {
        q4b_free();
        g_q4b.run = MIN(run, size);
        g_q4b.p = q4b_plan(size, g_q4b.run, K);
        g_q4b.mem = [g_metal->device newBufferWithLength:g_q4b.p.size options:MTLResourceStorageModeShared];
        g_q4b.pick = malloc((size_t)size * K * sizeof(int));
        g_q4b.pick_w = malloc((size_t)size * K * sizeof(float));
        g_q4b.first = malloc((size_t)(NUM_EXPERTS + 1) * sizeof(int));
        g_q4b.seen = malloc((size_t)size * sizeof(int));
        g_q4b.waves = malloc((size_t)NUM_EXPERTS * sizeof(Q4BWave));
        if (g_q4b.mem && g_q4b.pick && g_q4b.pick_w && g_q4b.first && g_q4b.seen && g_q4b.waves) {
            g_q4b.size = size;
            fprintf(stderr, "[qwen4] room to read %d tokens at once: %.1f MB\n", size, g_q4b.p.size / 1e6);
            return size;
        }
    }
    q4b_free();
    g_q4b.off = 1;
    fprintf(stderr, "[qwen4] prompts are read one token at a time: no memory for more\n");
    return 0;
}

static void *q4b_at(size_t off) { return (char *)[g_q4b.mem contents] + off; }

// ---- encoders ----------------------------------------------------------------

static Q4BDims q4b_dims(int n) {
    return (Q4BDims){ (uint32_t)n, (uint32_t)g_hc.D, (uint32_t)g_hc.hc, (uint32_t)g_hc.lr, (uint32_t)(g_hc.lr + g_hc.hc),
                      (uint32_t)LINEAR_CONV_DIM, (uint32_t)LINEAR_NUM_K_HEADS, (uint32_t)LINEAR_NUM_V_HEADS,
                      g_hc.eps, 1.0f / sqrtf((float)LINEAR_KEY_DIM) };
}

static NSUInteger q4b_width(id<MTLComputePipelineState> p) {
    return MIN((NSUInteger)256, p.maxTotalThreadsPerThreadgroup) & ~(NSUInteger)31;
}

// As many threadgroups as `threads` threads take.
static void q4b_spread(id<MTLComputeCommandEncoder> e, id<MTLComputePipelineState> p, size_t threads) {
    NSUInteger w = q4b_width(p);
    [e dispatchThreadgroups:MTLSizeMake((threads + w - 1) / w, 1, 1) threadsPerThreadgroup:MTLSizeMake(w, 1, 1)];
}

static void q4b_groups(id<MTLComputeCommandEncoder> e, id<MTLComputePipelineState> p, size_t groups) {
    [e dispatchThreadgroups:MTLSizeMake(groups, 1, 1) threadsPerThreadgroup:MTLSizeMake(q4b_width(p), 1, 1)];
}

static id<MTLComputePipelineState> q4b_use(id<MTLComputeCommandEncoder> e, int pipe) {
    [e setComputePipelineState:g_q4b.pipe[pipe]];
    return g_q4b.pipe[pipe];
}

static void q4b_mem(id<MTLComputeCommandEncoder> e, size_t off, int index) {
    [e setBuffer:g_q4b.mem offset:off atIndex:(NSUInteger)index];
}

static void q4b_weights(id<MTLComputeCommandEncoder> e, const void *w, int index) {
    [e setBuffer:g_metal->wf_buf offset:hc_wf_off(w) atIndex:(NSUInteger)index];
}

// out[t] = W . x[t] for n tokens (Q4B_GATE_UP: SwiGLU of two of them), 8 tokens at a time and the
// rest by 4, 2 and 1. w: offsets of weights, scales and biases, for GATE_UP then those of up.
typedef struct {
    int kind;
    id<MTLBuffer> buf;
    NSUInteger w[6];
    uint32_t rows, cols;
    size_t x, out;
    uint32_t in_stride, out_stride;
    size_t tok;                              // where the list of tokens is, if listed
    int listed;
} Q4BMul;

static void q4b_mul(id<MTLComputeCommandEncoder> e, Q4BMul m, int n) {
    Q4BMat a = { m.rows, m.cols, m.cols / GROUP_SIZE, m.in_stride, m.out_stride, 0, 0, (uint32_t)m.listed };
    for (int j = 0; j < 4; j++) {
        uint32_t M = 8u >> j;
        a.tiles = ((uint32_t)n - a.first) / M;
        if (!a.tiles) continue;
        id<MTLComputePipelineState> p = g_q4b.mul[m.kind][j];
        [e setComputePipelineState:p];
        [e setBuffer:m.buf offset:m.w[0] atIndex:0];
        q4b_mem(e, m.x, 3);
        q4b_mem(e, m.out, 5);
        [e setBytes:&a length:sizeof(a) atIndex:6];
        if (m.kind != Q4B_MAT8) {
            [e setBuffer:m.buf offset:m.w[1] atIndex:1];
            [e setBuffer:m.buf offset:m.w[2] atIndex:2];
            q4b_mem(e, m.listed ? m.tok : 0, 4);
        }
        if (m.kind == Q4B_GATE_UP) for (int i = 3; i < 6; i++) [e setBuffer:m.buf offset:m.w[i] atIndex:(NSUInteger)(i + 4)];
        uint32_t rows = m.kind == Q4B_GATE_UP ? 2 : 4;
        q4b_spread(e, p, (size_t)a.tiles * ((m.rows + rows - 1) / rows) * 32);
        a.first += a.tiles * M;
    }
}

static void q4b_mat4(id<MTLComputeCommandEncoder> e, const void *w, const void *s, const void *b, int rows, int cols,
                     size_t x, size_t out, int n) {
    q4b_mul(e, (Q4BMul){ .kind = Q4B_MAT4, .buf = g_metal->wf_buf, .w = { hc_wf_off(w), hc_wf_off(s), hc_wf_off(b) },
                         .rows = (uint32_t)rows, .cols = (uint32_t)cols, .x = x, .out = out,
                         .in_stride = (uint32_t)cols, .out_stride = (uint32_t)rows }, n);
}

static void q4b_mat8(id<MTLComputeCommandEncoder> e, id<MTLBuffer> buf, NSUInteger w, int rows, int cols,
                     size_t x, int in_stride, size_t out, int n) {
    q4b_mul(e, (Q4BMul){ .kind = Q4B_MAT8, .buf = buf, .w = { w }, .rows = (uint32_t)rows, .cols = (uint32_t)cols,
                         .x = x, .out = out, .in_stride = (uint32_t)in_stride, .out_stride = (uint32_t)rows }, n);
}

static void q4b_enc_norm(id<MTLComputeCommandEncoder> e, size_t x, const void *w, size_t out, int n) {
    Q4BDims d = q4b_dims(n);
    id<MTLComputePipelineState> p = q4b_use(e, Q4B_NORM);
    q4b_mem(e, x, 0); q4b_weights(e, w, 1); q4b_mem(e, out, 2);
    [e setBytes:&d length:sizeof(d) atIndex:3];
    q4b_groups(e, p, (size_t)n * d.hc);
}

// The streams at H to the block's input x; di keeps how strongly its output goes back in.
static void q4b_enc_mixer(id<MTLComputeCommandEncoder> e, const HCBoundaryWeights *w, size_t H, size_t di, size_t x, int n) {
    const Q4BPlan *p = &g_q4b.p;
    Q4BDims d = q4b_dims(n);
    q4b_enc_norm(e, H, w->norm, p->hn, n);
    q4b_mat8(e, g_metal->wf_buf, hc_wf_off(w->down_inj), (int)d.total, g_hc.N, p->hn, g_hc.N, di, n);
    id<MTLComputePipelineState> s = q4b_use(e, Q4B_ACT);
    q4b_mem(e, di, 0);
    [e setBytes:&d length:sizeof(d) atIndex:1];
    q4b_spread(e, s, (size_t)n * d.total);
    q4b_mat8(e, g_metal->wf_buf, hc_wf_off(w->up), g_hc.N, g_hc.lr, di, (int)d.total, p->mix, n);
    s = q4b_use(e, Q4B_MIX);
    q4b_mem(e, p->mix, 0); q4b_mem(e, p->hn, 1); q4b_mem(e, x, 2);
    [e setBytes:&d length:sizeof(d) atIndex:3];
    q4b_spread(e, s, (size_t)n * d.dim);
}

static void q4b_enc_inject(id<MTLComputeCommandEncoder> e, size_t H, size_t di, size_t y, int n) {
    Q4BDims d = q4b_dims(n);
    id<MTLComputePipelineState> p = q4b_use(e, Q4B_INJECT);
    q4b_mem(e, H, 0); q4b_mem(e, di, 1); q4b_mem(e, y, 2);
    [e setBytes:&d length:sizeof(d) atIndex:3];
    q4b_spread(e, p, (size_t)n * g_hc.N);
}

// hc_enc_ple. The gated values take the key's place, the normed ones the query's.
static void q4b_enc_ple(id<MTLComputeCommandEncoder> e, size_t H, size_t emb, int n) {
    const Q4BPlan *p = &g_q4b.p;
    Q4BDims d = q4b_dims(n);
    int E = g_hc.n_heads * g_hc.dim;
    q4b_mat8(e, g_metal->wf_buf, hc_wf_off(g_hc.ple_key_w), g_hc.N, E, emb, E, p->key, n);
    q4b_mat8(e, g_metal->wf_buf, hc_wf_off(g_hc.ple_val_w), g_hc.D, E, emb, E, p->value, n);
    q4b_enc_norm(e, p->key, g_hc.ple_nk, p->key, n);
    q4b_enc_norm(e, H, g_hc.ple_nq, p->query, n);
    id<MTLComputePipelineState> s = q4b_use(e, Q4B_PLE_GATE);
    q4b_mem(e, p->key, 0); q4b_mem(e, p->query, 1); q4b_mem(e, p->value, 2); q4b_mem(e, p->key, 3);
    [e setBytes:&d length:sizeof(d) atIndex:4];
    q4b_groups(e, s, (size_t)n * d.hc);
    q4b_enc_norm(e, p->key, g_hc.ple_nc, p->query, n);

    uint32_t N = (uint32_t)g_hc.N, K = (uint32_t)g_hc.conv_k, dil = (uint32_t)g_hc.conv_dil, hl = (uint32_t)g_hc.hist_len;
    size_t row = (size_t)N * sizeof(float);
    [e setComputePipelineState:g_hc.p_ple_conv];
    [e setBuffer:g_hc.ple_hist offset:0 atIndex:3];
    q4b_weights(e, g_hc.ple_conv_w, 4);
    [e setBytes:&N length:4 atIndex:5];
    [e setBytes:&K length:4 atIndex:6];
    [e setBytes:&dil length:4 atIndex:7];
    [e setBytes:&hl length:4 atIndex:8];
    for (int t = 0; t < n; t++) {            // in order: each step reads what the ones before it saved
        uint32_t head = (uint32_t)g_hc.hist_head;
        q4b_mem(e, H + t * row, 0); q4b_mem(e, p->key + t * row, 1); q4b_mem(e, p->query + t * row, 2);
        [e setBytes:&head length:4 atIndex:9];
        q4b_spread(e, g_hc.p_ple_conv, N);
        g_hc.hist_head = (g_hc.hist_head + 1) % g_hc.hist_len;
    }
}

static void q4b_enc_linear(id<MTLComputeCommandEncoder> e, int layer, int n) {
    const LayerWeightCache *c = &layer_cache[layer];
    const Q4BPlan *p = &g_q4b.p;
    Q4BDims d = q4b_dims(n);
    int at = layer - (layer + 1) / FULL_ATTN_INTERVAL, D = HIDDEN_DIM, VH = LINEAR_NUM_V_HEADS;
    q4b_mat4(e, c->qkv_w, c->qkv_s, c->qkv_b, LINEAR_CONV_DIM, D, p->xa, p->qkv, n);
    q4b_mat4(e, c->z_w, c->z_s, c->z_b, LINEAR_TOTAL_VALUE, D, p->xa, p->z, n);
    q4b_mat4(e, c->b_w, c->b_s, c->b_b, VH, D, p->xa, p->beta, n);
    q4b_mat4(e, c->a_w, c->a_s, c->a_b, VH, D, p->xa, p->alpha, n);

    id<MTLComputePipelineState> s = q4b_use(e, Q4B_CONV);
    [e setBuffer:g_metal->buf_conv_state[at] offset:0 atIndex:0];
    q4b_mem(e, p->qkv, 1); q4b_weights(e, c->conv1d_w, 2); q4b_mem(e, p->conv, 3);
    [e setBytes:&d length:sizeof(d) atIndex:4];
    q4b_spread(e, s, (size_t)n * d.conv_dim);
    s = q4b_use(e, Q4B_CONV_SAVE);
    [e setBuffer:g_metal->buf_conv_state[at] offset:0 atIndex:0];
    q4b_mem(e, p->qkv, 1);
    [e setBytes:&d length:sizeof(d) atIndex:2];
    q4b_spread(e, s, d.conv_dim);

    s = q4b_use(e, Q4B_QK_NORM);
    q4b_mem(e, p->conv, 0);
    [e setBytes:&d length:sizeof(d) atIndex:1];
    q4b_spread(e, s, (size_t)n * 2 * d.key_heads * 32);
    s = q4b_use(e, Q4B_DECAY);
    q4b_mem(e, p->alpha, 0); q4b_mem(e, p->beta, 1); q4b_weights(e, c->A_log, 2); q4b_weights(e, c->dt_bias, 3);
    q4b_mem(e, p->decay, 4); q4b_mem(e, p->bgate, 5);
    [e setBytes:&d length:sizeof(d) atIndex:6];
    q4b_spread(e, s, (size_t)n * d.value_heads);

    s = q4b_use(e, Q4B_DELTA);
    [e setBuffer:g_metal->buf_delta_state[at] offset:0 atIndex:0];
    q4b_mem(e, p->conv, 1); q4b_mem(e, p->decay, 2); q4b_mem(e, p->bgate, 3); q4b_mem(e, p->dn, 4);
    [e setBytes:&d length:sizeof(d) atIndex:5];
    q4b_spread(e, s, (size_t)d.value_heads * 128 * 32);

    uint32_t vd = LINEAR_VALUE_DIM;
    float eps = RMS_NORM_EPS;
    [e setComputePipelineState:g_metal->gated_rms_norm];
    q4b_mem(e, p->dn, 0); q4b_mem(e, p->z, 1); q4b_weights(e, c->gated_norm_w, 2); q4b_mem(e, p->gated, 3);
    [e setBytes:&vd length:4 atIndex:4];
    [e setBytes:&eps length:4 atIndex:5];
    [e dispatchThreadgroups:MTLSizeMake((NSUInteger)(n * VH), 1, 1) threadsPerThreadgroup:MTLSizeMake(vd, 1, 1)];
    q4b_mat4(e, c->out_proj_w, c->out_proj_s, c->out_proj_b, D, LINEAR_TOTAL_VALUE, p->gated, p->yo, n);
}

static void q4b_enc_full_projections(id<MTLComputeCommandEncoder> e, int layer, int n) {
    const LayerWeightCache *c = &layer_cache[layer];
    const Q4BPlan *p = &g_q4b.p;
    int D = HIDDEN_DIM, kvd = NUM_KV_HEADS * HEAD_DIM;
    q4b_mat4(e, c->q_w, c->q_s, c->q_b, NUM_ATTN_HEADS * HEAD_DIM * 2, D, p->xa, p->qp, n);
    q4b_mat4(e, c->k_w, c->k_s, c->k_b, kvd, D, p->xa, p->k, n);
    q4b_mat4(e, c->v_w, c->v_s, c->v_b, kvd, D, p->xa, p->v, n);
    if (g_qsa.ready)
        q4b_mat8(e, g_qsa.weights, g_qsa.proj[layer], (g_qsa.n_heads + 1) * g_qsa.dim, D, p->xa, D, p->qk, n);
}

static void q4b_enc_attention(id<MTLComputeCommandEncoder> e, int layer, int n) {
    const LayerWeightCache *c = &layer_cache[layer];
    const Q4BPlan *p = &g_q4b.p;
    int at = (layer + 1) / FULL_ATTN_INTERVAL - 1;
    Q4BAttn a = { (uint32_t)NUM_ATTN_HEADS, (uint32_t)(NUM_ATTN_HEADS / NUM_KV_HEADS), (uint32_t)(NUM_KV_HEADS * HEAD_DIM),
                  (uint32_t)(g_qsa.budget + g_qsa.group), 1.0f / sqrtf((float)HEAD_DIM) };
    id<MTLComputePipelineState> s = q4b_use(e, Q4B_ATTENTION);
    q4b_mem(e, p->q, 0); q4b_mem(e, p->qgate, 1);
    [e setBuffer:g_metal->buf_kv_k[at] offset:0 atIndex:2];
    [e setBuffer:g_metal->buf_kv_v[at] offset:0 atIndex:3];
    q4b_mem(e, p->span, 4); q4b_mem(e, p->sel, 5); q4b_mem(e, p->aout, 6);
    [e setBytes:&a length:sizeof(a) atIndex:7];
    q4b_groups(e, s, (size_t)n * NUM_ATTN_HEADS);
    q4b_mat4(e, c->o_w, c->o_s, c->o_b, HIDDEN_DIM, NUM_ATTN_HEADS * HEAD_DIM, p->aout, p->yo, n);
}

// The expert scores of n tokens at X, and Y = sigmoid(gate) * shared expert.
static void q4b_enc_routing(id<MTLComputeCommandEncoder> e, int layer, size_t X, size_t gate, size_t Y, int n) {
    const LayerWeightCache *c = &layer_cache[layer];
    const Q4BPlan *p = &g_q4b.p;
    Q4BDims d = q4b_dims(n);
    int D = HIDDEN_DIM, S = SHARED_INTERMEDIATE;
    q4b_mat4(e, c->gate_w, c->gate_s, c->gate_b, NUM_EXPERTS, D, X, gate, n);
    q4b_mat4(e, c->seg_w, c->seg_s, c->seg_b, 1, D, X, p->seg, n);
    q4b_mul(e, (Q4BMul){ .kind = Q4B_GATE_UP, .buf = g_metal->wf_buf,
                         .w = { hc_wf_off(c->sg_w), hc_wf_off(c->sg_s), hc_wf_off(c->sg_b),
                                hc_wf_off(c->su_w), hc_wf_off(c->su_s), hc_wf_off(c->su_b) },
                         .rows = (uint32_t)S, .cols = (uint32_t)D, .x = X, .out = p->sact,
                         .in_stride = (uint32_t)D, .out_stride = (uint32_t)S }, n);
    q4b_mat4(e, c->sd_w, c->sd_s, c->sd_b, D, S, p->sact, Y, n);
    id<MTLComputePipelineState> s = q4b_use(e, Q4B_SCALE);
    q4b_mem(e, Y, 0); q4b_mem(e, p->seg, 1);
    [e setBytes:&d length:sizeof(d) atIndex:2];
    q4b_spread(e, s, (size_t)n * D);
}

// ---- what the CPU does ---------------------------------------------------------

static int q4b_done(id<MTLCommandBuffer> cmd, int layer) {
    double t = now_ms();
    [cmd waitUntilCompleted];
    g_q4b.t_gpu += now_ms() - t;
    if (cmd.status != MTLCommandBufferStatusError) return 1;
    snprintf(g_q4b.error, sizeof(g_q4b.error), "the GPU gave up in layer %d: %s", layer,
             [[cmd.error localizedDescription] UTF8String] ?: "no reason given");
    return 0;
}

// Queries and keys normed and rotated, keys and values into the caches, and the positions each
// token attends to. The same steps as in fused_layer_forward, for tokens pos ..< pos + n.
static void q4b_full_cpu(KVCache *kv, int layer, int pos, int n) {
    const Q4BPlan *p = &g_q4b.p;
    const LayerWeightCache *c = &layer_cache[layer];
    int Q = NUM_ATTN_HEADS * HEAD_DIM, kvd = NUM_KV_HEADS * HEAD_DIM, base = kv->len, at = (layer + 1) / FULL_ATTN_INTERVAL - 1;
    float *qp = q4b_at(p->qp), *q = q4b_at(p->q), *gate = q4b_at(p->qgate), *k = q4b_at(p->k), *v = q4b_at(p->v);
    float *gpu_k = (float *)[g_metal->buf_kv_k[at] contents], *gpu_v = (float *)[g_metal->buf_kv_v[at] contents];
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    dispatch_apply((size_t)n, queue, ^(size_t t) {
        float *qt = q + t * Q, *kt = k + t * kvd;
        for (int h = 0; h < NUM_ATTN_HEADS; h++) {
            const float *from = qp + t * 2 * Q + h * 2 * HEAD_DIM;
            memcpy(qt + h * HEAD_DIM, from, HEAD_DIM * sizeof(float));
            memcpy(gate + t * Q + h * HEAD_DIM, from + HEAD_DIM, HEAD_DIM * sizeof(float));
        }
        for (int h = 0; h < NUM_ATTN_HEADS + NUM_KV_HEADS; h++) {
            int isq = h < NUM_ATTN_HEADS;
            float *x = isq ? qt + h * HEAD_DIM : kt + (h - NUM_ATTN_HEADS) * HEAD_DIM, sum = 0;
            const uint16_t *w = isq ? c->q_norm_w : c->k_norm_w;
            for (int i = 0; i < HEAD_DIM; i++) sum += x[i] * x[i];
            float inv = 1.0f / sqrtf(sum / HEAD_DIM + RMS_NORM_EPS);
            for (int i = 0; i < HEAD_DIM; i++) x[i] = x[i] * inv * bf16_to_f32(w[i]);
        }
        apply_rotary_emb(qt, kt, pos + (int)t, NUM_ATTN_HEADS, NUM_KV_HEADS, HEAD_DIM, ROTARY_DIM);
        size_t to = (size_t)(base + (int)t) * kvd, bytes = (size_t)kvd * sizeof(float);
        memcpy(kv->k_cache + to, kt, bytes);
        memcpy(kv->v_cache + to, v + t * kvd, bytes);
        memcpy(gpu_k + to, kt, bytes);
        memcpy(gpu_v + to, v + t * kvd, bytes);
    });

    uint32_t *span = q4b_at(p->span), *sel = q4b_at(p->sel);
    for (int t = 0; t < n; t++) { span[2 * t] = (uint32_t)(base + t + 1); span[2 * t + 1] = 0; }
    kv->len = base + n;
    if (!g_qsa.ready) return;
    int qk_dim = (g_qsa.n_heads + 1) * g_qsa.dim, stride = g_qsa.budget + g_qsa.group;
    float *qk = q4b_at(p->qk);
    for (int t = 0; t < n; t++) qsa_take_key(kv, layer, pos + t, base + t + 1, qk + t * qk_dim + g_qsa.n_heads * g_qsa.dim);
    if (kv->len / g_qsa.group <= g_qsa.budget / g_qsa.group) return;
    // A token's choice only looks at the keys before it, so they can be made side by side.
    enum { HANDS = 4 };
    size_t groups = (size_t)kv->len / g_qsa.group + 1;
    float *room = malloc(HANDS * groups * (g_qsa.n_heads + 2) * sizeof(float));
    int hands = room ? HANDS : 1;
    dispatch_apply((size_t)hands, queue, ^(size_t w) {
        float *r = room ? room + w * groups * (g_qsa.n_heads + 2) : NULL;
        QSARoom own = room ? (QSARoom){ r, r + groups, r + 2 * groups } : (QSARoom){ g_qsa.score, g_qsa.tmp, g_qsa.per_head };
        for (int t = (int)w; t < n; t += hands) {
            int m = qsa_choose(kv, layer, pos + t, base + t + 1, qk + t * qk_dim, own, sel + (size_t)t * stride);
            if (m) { span[2 * t] = (uint32_t)m; span[2 * t + 1] = 1; }
        }
    });
    free(room);
}

// Every token's experts and weights, then per expert the tokens that picked it, in waves of up to
// 8 experts and 2 * size picks. Returns how many waves.
static int q4b_route(int layer, int n, int K) {
    const Q4BPlan *p = &g_q4b.p;
    float *scores = q4b_at(p->gate), *weight = q4b_at(p->weight);
    uint32_t *tok = q4b_at(p->tok);
    int E = NUM_EXPERTS, *first = g_q4b.first;
    memset(first, 0, (size_t)(E + 1) * sizeof(int));
    double use = 1;                           // later tokens count for more
    for (int t = 0; t < n; t++) {
        float *s = scores + (size_t)t * E, *w = g_q4b.pick_w + t * K;
        int *e = g_q4b.pick + t * K;
        cpu_softmax(s, E);
        cpu_topk(s, E, K, e, w);
        cpu_normalize_weights(w, K);
        for (int k = 0; k < K; k++) {
            first[e[k] + 1]++;
            if (g_freq_tracking) g_expert_freq[layer][e[k]]++;
            if (g_ram.on) keep_used(&g_ram.keep, layer, e[k], use);
        }
        use *= g_ram.keep.grow;
    }
    if (g_freq_tracking && layer == 0) g_freq_total_tokens += n;
    int waves = 0;
    for (int e = 0; e < E; e++) {
        int count = first[e + 1];
        first[e + 1] += first[e];
        if (!count) continue;
        Q4BWave *w = &g_q4b.waves[waves];
        if (!waves || w[-1].n == MAX_K || first[e + 1] - w[-1].p0 > 2 * g_q4b.size) {
            *w = (Q4BWave){ .n = 0, .p0 = first[e] };
            waves++;
        } else {
            w--;
        }
        w->expert[w->n++] = e;
        w->p1 = first[e + 1];
    }
    // first[e] is where e's picks start; it moves along while they are filled in, and back after
    for (int t = 0; t < n; t++) {
        for (int k = 0; k < K; k++) {
            int at = first[g_q4b.pick[t * K + k]]++;
            tok[at] = (uint32_t)t;
            weight[at] = g_q4b.pick_w[t * K + k];
        }
    }
    for (int e = E; e > 0; e--) first[e] = first[e - 1];
    first[0] = 0;
    return waves;
}

static int q4b_start_read(int layer, const Q4BWave *w, int set, int fd) {
    size_t size = layer_expert_size(layer);
    int reads = 0;
    if (g_ram.on) keep_next_fetch(&g_ram.keep);
    for (int i = 0; i < w->n; i++) {
        id<MTLBuffer> to = set ? g_metal->buf_multi_expert_data_B[i] : g_metal->buf_multi_expert_data[i];
        int read = 1, from = expert_pick_fd(layer, w->expert[i], fd);
        if (g_ram.on) to = expert_ram_get(layer, w->expert[i], to, &read, &from);
        g_q4b.from[set][i] = to;
        if (!read) continue;
        g_q4b.task_of[set][reads] = i;
        g_q4b.tasks[set][reads++] = (InferPreadTask){ .fd = from, .dst = [to contents], .size = size,
                                                      .offset = (off_t)w->expert[i] * (off_t)size, .result = -1 };
    }
    g_q4b.reads[set] = reads;
    g_q4b.bytes += size * (size_t)reads;
    g_q4b.blocks += reads;
    g_q4b.kept += w->n - reads;
    return io_pool_start(g_q4b.tasks[set], reads);
}

// Waits for the wave's experts. One that came short is read again here, piece by piece.
static int q4b_finish_read(int layer, const Q4BWave *w, int set, int generation) {
    double t0 = now_ms();
    io_pool_wait_generation(generation);
    int ok = 1;
    for (int r = 0; r < g_q4b.reads[set]; r++) {
        InferPreadTask *t = &g_q4b.tasks[set][r];
        int expert = w->expert[g_q4b.task_of[set][r]];
        size_t have = t->result > 0 ? (size_t)t->result : 0;
        while (have < t->size) {
            errno = 0;
            ssize_t got = pread(t->fd, (char *)t->dst + have, t->size - have, t->offset + (off_t)have);
            if (got < 0 && errno == EINTR) continue;
            if (got <= 0) {
                snprintf(g_q4b.error, sizeof(g_q4b.error), "expert %d of layer %d can't be read: %s", expert, layer,
                         errno ? strerror(errno) : "its file is cut short");
                expert_ram_lost(layer, expert);
                ok = 0;
                break;
            }
            have += (size_t)got;
        }
    }
    g_q4b.t_storage += now_ms() - t0;
    return ok;
}

// Runs a wave's experts on their tokens and adds the weighted results to Y. The last wave also
// puts Y back into the streams.
static id<MTLCommandBuffer> q4b_run_wave(const Q4BWave *w, int set, int n, int *spans_used, int last) {
    const Q4BPlan *p = &g_q4b.p;
    ExpertLayout at = expert_layout_for_kind(EXPERT_QUANT_4BIT);
    int D = HIDDEN_DIM, S = MOE_INTERMEDIATE, *first = g_q4b.first, picks = w->p1 - w->p0;

    // the wave's picks token by token
    const uint32_t *tok = (const uint32_t *)q4b_at(p->tok) + w->p0;
    uint32_t *items = (uint32_t *)q4b_at(p->items) + w->p0, *spans = (uint32_t *)q4b_at(p->spans) + *spans_used * 4;
    int *seen = g_q4b.seen, count = 0;
    memset(seen, 0, (size_t)n * sizeof(int));
    for (int i = 0; i < picks; i++) seen[tok[i]]++;
    for (int t = 0, next = 0; t < n; t++) {
        if (!seen[t]) continue;
        uint32_t *s = spans + 4 * count++;
        s[0] = (uint32_t)t; s[1] = (uint32_t)next; s[2] = (uint32_t)seen[t]; s[3] = 0;
        next += seen[t];
        seen[t] = (int)s[1];
    }
    for (int i = 0; i < picks; i++) items[seen[tok[i]]++] = (uint32_t)i;

    id<MTLCommandBuffer> cmd = [g_metal->queue commandBuffer];
    id<MTLComputeCommandEncoder> e = [cmd computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent];
    for (int step = 0; step < 2; step++) {
        for (int i = 0; i < w->n; i++) {
            int x = w->expert[i], from = first[x] - w->p0;
            Q4BMul m = { .buf = g_q4b.from[set][i] };
            size_t act = p->act + (size_t)from * S * 4;
            if (step == 0) {
                m.kind = Q4B_GATE_UP;
                m.w[0] = at.gate_w_off; m.w[1] = at.gate_s_off; m.w[2] = at.gate_b_off;
                m.w[3] = at.up_w_off;   m.w[4] = at.up_s_off;   m.w[5] = at.up_b_off;
                m.rows = m.out_stride = (uint32_t)S; m.cols = m.in_stride = (uint32_t)D;
                m.x = p->X; m.out = act;
                m.listed = 1; m.tok = p->tok + (size_t)first[x] * 4;
            } else {
                m.kind = Q4B_MAT4;
                m.w[0] = at.down_w_off; m.w[1] = at.down_s_off; m.w[2] = at.down_b_off;
                m.rows = m.out_stride = (uint32_t)D; m.cols = m.in_stride = (uint32_t)S;
                m.x = act; m.out = p->out + (size_t)from * D * 4;
            }
            q4b_mul(e, m, first[x + 1] - first[x]);
        }
        [e memoryBarrierWithScope:MTLBarrierScopeBuffers];
    }
    Q4BDims d = q4b_dims(count);
    id<MTLComputePipelineState> s = q4b_use(e, Q4B_ADD);
    q4b_mem(e, p->out, 0); q4b_mem(e, p->weight + (size_t)w->p0 * 4, 1); q4b_mem(e, p->items + (size_t)w->p0 * 4, 2);
    q4b_mem(e, p->spans + (size_t)*spans_used * 16, 3); q4b_mem(e, p->Y, 4);
    [e setBytes:&d length:sizeof(d) atIndex:5];
    q4b_spread(e, s, (size_t)count * D);
    *spans_used += count;
    if (last) {
        [e memoryBarrierWithScope:MTLBarrierScopeBuffers];
        q4b_enc_inject(e, p->H, p->di, p->Y, n);
    }
    [e endEncoding];
    [cmd commit];
    return cmd;
}

// ---- one layer, one batch --------------------------------------------------------

static int q4b_layer(int layer, int n, int pos, KVCache *kv, int fd, int K) {
    const Q4BPlan *p = &g_q4b.p;
    size_t N = (size_t)g_hc.N * 4, D = (size_t)g_hc.D * 4, di = (size_t)(g_hc.lr + g_hc.hc) * 4;
    expert_ram_settle();
    @autoreleasepool {
        id<MTLCommandBuffer> cmd = nil;
        for (int from = 0; from < n; from += g_q4b.run) {
            int m = MIN(g_q4b.run, n - from);
            size_t H = p->H + from * N, X = p->X + from * D;
            id<MTLCommandBuffer> before = cmd;
            cmd = [g_metal->queue commandBuffer];
            id<MTLComputeCommandEncoder> e = [cmd computeCommandEncoder];
            if (layer == g_hc.ple_layer) q4b_enc_ple(e, H, p->emb + (size_t)from * g_hc.n_heads * g_hc.dim * 4, m);
            q4b_enc_mixer(e, &g_hc.attn[layer], H, p->di_a, p->xa, m);
            if (kv) {
                q4b_enc_full_projections(e, layer, m);
                [e endEncoding];
                [cmd commit];
                if (!q4b_done(cmd, layer) || (before && !q4b_done(before, layer))) return -1;
                q4b_full_cpu(kv, layer, pos + from, m);
                before = nil;
                cmd = [g_metal->queue commandBuffer];
                e = [cmd computeCommandEncoder];
                q4b_enc_attention(e, layer, m);
            } else {
                q4b_enc_linear(e, layer, m);
            }
            q4b_enc_inject(e, H, p->di_a, p->yo, m);
            q4b_enc_mixer(e, &g_hc.mlp[layer], H, p->di + from * di, X, m);
            q4b_enc_routing(e, layer, X, p->gate + (size_t)from * NUM_EXPERTS * 4, p->Y + from * D, m);
            [e endEncoding];
            [cmd commit];
            if (before && !q4b_done(before, layer)) { [cmd waitUntilCompleted]; return -1; }
        }
        if (!q4b_done(cmd, layer)) return -1;

        int waves = q4b_route(layer, n, K), spans = 0, reading = q4b_start_read(layer, &g_q4b.waves[0], 0, fd), ok = 1;
        id<MTLCommandBuffer> running = nil;
        for (int w = 0; w < waves && ok; w++) {
            ok = q4b_finish_read(layer, &g_q4b.waves[w], w & 1, reading);
            if (!ok) break;
            cmd = q4b_run_wave(&g_q4b.waves[w], w & 1, n, &spans, w == waves - 1);
            if (running) ok = q4b_done(running, layer);  // its experts make room for the next ones
            running = cmd;
            if (ok && w + 1 < waves) reading = q4b_start_read(layer, &g_q4b.waves[w + 1], (w + 1) & 1, fd);
        }
        if (running && !q4b_done(running, layer)) ok = 0;
        for (int set = 0; set < 2; set++) for (int i = 0; i < MAX_K; i++) g_q4b.from[set][i] = nil;
        return ok ? 0 : -1;
    }
}

// The n-gram rows of n tokens, and the token history after them. Nothing else has been touched
// yet, so if a row can't be read the caller can still go the slow way.
static int q4b_load_ngrams(const uint32_t *ids, int n) {
    if (g_hc.ple_layer < 0) return 1;
    int heads = g_hc.n_heads, rb = g_hc.row_bytes, prev[HC_MAX_NGRAM], n_prev = g_hc.n_prev, ok = 1;
    memcpy(prev, g_hc.prev, sizeof(prev));
    size_t rows = (size_t)n * heads;
    uint8_t *buf = malloc(rows * rb);
    InferPreadTask *tasks = calloc(rows, sizeof(InferPreadTask));
    if (buf && tasks) {
        long long at[HC_MAX_NGRAM_HEADS];
        for (int t = 0; t < n; t++) {
            hc_ngram_hash(prev, n_prev, (int)ids[t], at);
            hc_ngram_push(prev, &n_prev, (int)ids[t]);
            for (int h = 0; h < heads; h++) {
                size_t i = (size_t)t * heads + h;
                tasks[i] = (InferPreadTask){ .fd = g_hc.fds[h], .dst = buf + i * rb, .offset = (off_t)at[h] * rb, .size = (size_t)rb };
            }
        }
        io_pool_dispatch(tasks, (int)rows);
        for (size_t i = 0; i < rows; i++) ok &= tasks[i].result == rb;
    } else {
        ok = 0;
    }
    if (ok) {
        float *emb = q4b_at(g_q4b.p.emb);
        for (size_t i = 0; i < rows; i++) hc_ngram_unpack(buf + i * rb, emb + i * g_hc.dim);
        memcpy(g_hc.prev, prev, sizeof(prev));
        g_hc.n_prev = n_prev;
        for (int t = 0; t < n; t++) hc_trace((int)ids[t]);
    } else {
        fprintf(stderr, "[qwen4] WARNING: n-gram rows can't be read for %d tokens at once\n", n);
    }
    free(buf);
    free(tasks);
    return ok;
}

// Reads as many of the n tokens at ids as fit in one batch, the first of them at position pos.
// Returns how many: 0 if the caller must take the next token one at a time (nothing has changed).
// -1: failed halfway, g_q4b.error says why; -2: `tick` stopped it. Both leave a state that belongs
// to no text, so the sequence has to start over. tick(layers done) runs after each layer.
static int q4b_read(WeightFile *wf, const uint32_t *ids, int n, int pos, KVCache **kvs, const int *fds, int K,
                    int (^tick)(int layers)) {
    int wanted = q4b_env("FLASH_MOE_PROMPT_BATCH", -1), least = wanted > 0 ? 1 : 2;
    n = MIN(n, q4b_env("FLASH_MOE_PROMPT_UNTIL", INT_MAX) - pos);
    if (!hc_enabled() || wanted == 0 || n < least || g_q4b.off) return 0;
    init_layer_scratch();
    if (!layer_cache_built) build_layer_cache(wf);
    if (!g_hc.ready || !g_metal || !q4b_init(K)) return 0;
    n = MIN(n, MIN(g_metal->gpu_kv_seq, g_kv_seq_len) - 1 - pos);
    if (n < least) return 0;
    for (int l = FULL_ATTN_INTERVAL - 1; l < NUM_LAYERS; l += FULL_ATTN_INTERVAL) {
        KVCache *kv = kvs[l];
        if (!kv || !kv->k_cache || !kv->v_cache || kv->len != pos || (g_qsa.ready && !qsa_cache(kv))) return 0;
    }
    n = MIN(n, q4b_room(n, wanted, K));
    if (n < 1) return 0;
    discard_deferred_experts();

    double start = now_ms();
    g_q4b.t_storage = g_q4b.t_gpu = 0;
    g_q4b.bytes = 0;
    g_q4b.blocks = g_q4b.kept = 0;
    g_q4b.error[0] = 0;
    if (!q4b_load_ngrams(ids, n)) return 0;
    double rows_ms = now_ms() - start;
    float *H = q4b_at(g_q4b.p.H);
    for (int t = 0; t < n; t++) {
        float *h = H + (size_t)t * g_hc.N;
        embed_lookup(wf, (int)ids[t], h);
        for (int s = 1; s < g_hc.hc; s++) memcpy(h + (size_t)s * g_hc.D, h, (size_t)g_hc.D * sizeof(float));
    }
    for (int l = 0; l < NUM_LAYERS; l++) {
        if (q4b_layer(l, n, pos, (l + 1) % FULL_ATTN_INTERVAL == 0 ? kvs[l] : NULL, fds[l], K) < 0) {
            fprintf(stderr, "[qwen4] ERROR: reading %d tokens at once failed: %s\n", n, g_q4b.error);
            return -1;
        }
        if (tick && tick(l + 1)) return -2;
    }
    if (g_ram.on) keep_tokens(&g_ram.keep, n);
    double ms = now_ms() - start;
    fprintf(stderr, "[qwen4] read %d tokens at once in %.0f ms (%.1f tok/s): %.0f MB of experts, %d blocks for %d picks, %d more in memory; "
            "waited %.0f ms for storage, %.0f ms for the GPU, %.0f ms for n-gram rows\n",
            n, ms, n * 1000.0 / ms, g_q4b.bytes / 1e6, g_q4b.blocks, n * K * NUM_LAYERS, g_q4b.kept, g_q4b.t_storage, g_q4b.t_gpu, rows_ms);
    return n;
}

// Token t of the batch just read becomes the one lm_head_forward looks at.
static void q4b_show(int t) {
    memcpy([g_hc.H contents], (char *)q4b_at(g_q4b.p.H) + (size_t)t * g_hc.N * 4, (size_t)g_hc.N * 4);
}
