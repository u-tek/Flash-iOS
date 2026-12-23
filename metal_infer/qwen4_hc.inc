// ============================================================================
// Qwen4 support: hyper-connections (hc) + per-layer n-gram embedding (PLE)
//
// Included by infer.m (unity build) after the Metal context and weight-file
// helpers and before the layer forward pass. Active when config.json has
// hc_count > 1 (converted with tools/qwen4/convert_qwen4.py).
//
// Qwen4 replaces the pre-norm residual with hc = 4 parallel residual streams
// H = [hc * D]. There are no input/post-attention layernorms and no final
// norm; each block reads a learned mix of the streams and writes back a
// learned injection:
//
//   boundary(H):  Hn  = group_rms(H) * w            (w = 1 + norm, folded)
//                 di  = W_down_inj . Hn             ([lowrank | hc], 1/hc folded)
//                 low = silu(di[:lr]);  inj = 2*sigmoid(di[lr:])
//                 x   = mean_s sigmoid(W_up . low)_s * Hn_s
//   after block:  H_s += inj_s * y
//
// The final hc_head mixer is the same without the injection, and feeds
// lm_head. At layer ple_layer, before the attention boundary, the n-gram
// embedding adds  gv + silu(dilated_conv(group_rms(gv)))  to H, where gv is
// a gated projection of 16 hashed rows read from ngram/head_XX.bin on SSD.
//
// GPU data flow (no extra command buffers per layer):
//   CMD1: [PLE] + attn boundary -> buf_input, then the usual projections
//   CMD2: o_proj -> buf_output; inject(attn); mlp boundary -> buf_input;
//         routing + shared expert read buf_input as before
//   CMD3: experts; moe_combine_residual with h_mid = 0 -> buf_moe_hidden;
//         inject(mlp)
// ============================================================================

#define HC_MAX_NGRAM_HEADS 32
#define HC_MAX_NGRAM 8

typedef struct {
    void *norm;     // F32 [hc*D]
    void *down_inj; // Q8_0 [lr + hc, hc*D]
    void *up;       // Q8_0 [hc*D, lr]
} HCBoundaryWeights;

typedef struct {
    int enabled;
    int ready;
    int hc, lr, D, N;          // streams, lowrank, hidden, hc*hidden
    float eps;

    // n-gram / PLE config
    int ple_layer;             // 0-based, -1 if none
    int ngram_size, heads_per_ngram, n_heads, dim, row_bytes, group_size;
    int eos;
    long long mult[HC_MAX_NGRAM];
    long long vocab[HC_MAX_NGRAM_HEADS];
    char files[HC_MAX_NGRAM_HEADS][256];
    int fds[HC_MAX_NGRAM_HEADS];
    int conv_k, conv_dil, hist_len, hist_head;
    char model_path[1024];

    // per-sequence state
    int prev[HC_MAX_NGRAM];    // prev[0] = most recent token
    int n_prev;
    int pending_token;         // set by hc_begin_token() before layer 0
    int warned_no_token;

    // weights
    HCBoundaryWeights attn[MAX_LAYERS], mlp[MAX_LAYERS];
    void *head_norm, *head_down, *head_up;
    void *ple_key_w, *ple_val_w, *ple_nk, *ple_nq, *ple_nc, *ple_conv_w;

    // pipelines
    id<MTLComputePipelineState> p_norm, p_act, p_mix, p_inject, p_ple_gate, p_ple_conv;

    // buffers
    id<MTLBuffer> H, Hn, di_attn, di_mlp, di_head, mix, zero, head_out;
    id<MTLBuffer> ple_emb, ple_key, ple_query, ple_value, ple_gv, ple_gvn, ple_hist;
} HCState;

static HCState g_hc = { .ple_layer = -1, .pending_token = -1 };

static int hc_enabled(void) { return g_hc.enabled; }
static void qsa_release(void);  // qwen4_qsa.inc
static void q4b_release(void);  // qwen4_batch.inc

// Drop GPU objects and file descriptors, and zero the state.
static void hc_release(void) {
    qsa_release();
    q4b_release();
    for (int i = 0; i < HC_MAX_NGRAM_HEADS; i++) {
        if (g_hc.ready && g_hc.fds[i] > 0) close(g_hc.fds[i]);
    }
    g_hc.p_norm = g_hc.p_act = g_hc.p_mix = g_hc.p_inject = g_hc.p_ple_gate = g_hc.p_ple_conv = nil;
    g_hc.H = g_hc.Hn = g_hc.di_attn = g_hc.di_mlp = g_hc.di_head = g_hc.mix = g_hc.zero = g_hc.head_out = nil;
    g_hc.ple_emb = g_hc.ple_key = g_hc.ple_query = g_hc.ple_value = g_hc.ple_gv = g_hc.ple_gvn = g_hc.ple_hist = nil;
    memset((void *)&g_hc, 0, sizeof(g_hc));  // all object pointers are nil at this point
    g_hc.ple_layer = -1;
    g_hc.pending_token = -1;
}

// Called from load_config_from_config_json().
static void hc_parse_config(NSDictionary *root, NSDictionary *cfg, const char *model_path) {
    // Reset in case a different model was loaded before (iOS app reloads)
    hc_release();
    g_hc.ple_layer = -1;
    g_hc.pending_token = -1;

    int hc = cfg[@"hc_count"] ? [cfg[@"hc_count"] intValue] : 0;
    if (hc <= 1) return;
    g_hc.enabled = 1;
    g_hc.hc = hc;
    g_hc.lr = [cfg[@"hc_lowrank"] intValue];
    snprintf(g_hc.model_path, sizeof(g_hc.model_path), "%s", model_path);

    NSDictionary *fm = root[@"flashmoe"];
    NSDictionary *ng = [fm isKindOfClass:[NSDictionary class]] ? fm[@"ngram"] : nil;
    if (![ng isKindOfClass:[NSDictionary class]]) {
        fprintf(stderr, "[qwen4] no flashmoe.ngram section: n-gram embedding disabled\n");
        return;
    }
    g_hc.ple_layer = [ng[@"ple_layer"] intValue];
    g_hc.ngram_size = [ng[@"ngram_size"] intValue];
    g_hc.heads_per_ngram = [ng[@"heads_per_ngram"] intValue];
    g_hc.eos = [ng[@"eos_token_id"] intValue];
    g_hc.dim = [ng[@"dim"] intValue];
    g_hc.row_bytes = [ng[@"row_bytes"] intValue];
    g_hc.group_size = [ng[@"group_size"] intValue];
    g_hc.conv_k = [ng[@"conv_kernel"] intValue];
    g_hc.conv_dil = [ng[@"conv_dilation"] intValue];
    g_hc.hist_len = (g_hc.conv_k - 1) * g_hc.conv_dil;
    NSArray *mult = ng[@"layer_multipliers"];
    NSArray *vocab = ng[@"head_vocab_sizes"];
    NSArray *files = ng[@"files"];
    g_hc.n_heads = (int)[vocab count];
    if (g_hc.ngram_size > HC_MAX_NGRAM || (int)[mult count] < g_hc.ngram_size ||
        g_hc.n_heads > HC_MAX_NGRAM_HEADS || (int)[files count] != g_hc.n_heads ||
        g_hc.n_heads != (g_hc.ngram_size - 1) * g_hc.heads_per_ngram ||
        g_hc.hist_len <= 0 || g_hc.dim % 8 || g_hc.group_size <= 0) {
        fprintf(stderr, "[qwen4] unsupported ngram config: n-gram embedding disabled\n");
        g_hc.ple_layer = -1;
        return;
    }
    for (int i = 0; i < g_hc.ngram_size; i++) g_hc.mult[i] = [mult[i] longLongValue];
    for (int h = 0; h < g_hc.n_heads; h++) {
        g_hc.vocab[h] = [vocab[h] longLongValue];
        snprintf(g_hc.files[h], sizeof(g_hc.files[h]), "%s", [files[h] UTF8String]);
    }
}

static void *hc_tensor(WeightFile *wf, const char *name, int *missing) {
    TensorInfo *t = find_tensor(wf->manifest, name);
    if (!t) {
        fprintf(stderr, "[qwen4] ERROR: tensor '%s' not found\n", name);
        (*missing)++;
        return NULL;
    }
    return (char *)wf->data + t->offset;
}

// Resolve weights, open n-gram files, build pipelines and buffers. Returns 0 on success.
static int hc_init(WeightFile *wf) {
    if (!g_hc.enabled) return 0;
    if (g_hc.ready) return 0;
    if (!g_metal || !g_metal->wf_buf || !g_metal->library || !g_metal->matvec_q8_0) {
        fprintf(stderr, "[qwen4] ERROR: Qwen4 needs the Metal GPU path\n");
        return -1;
    }
    g_hc.D = HIDDEN_DIM;
    g_hc.N = g_hc.hc * g_hc.D;
    g_hc.eps = RMS_NORM_EPS;
    if (g_hc.N > 8192 || g_hc.lr > 8192 || (g_hc.N % 32) || (g_hc.lr % 32)) {
        fprintf(stderr, "[qwen4] ERROR: hc*hidden=%d / lowrank=%d unsupported by the Q8_0 kernel\n", g_hc.N, g_hc.lr);
        return -1;
    }

    int missing = 0;
    char name[256];
    for (int i = 0; i < NUM_LAYERS; i++) {
        snprintf(name, sizeof(name), "model.layers.%d.attn_hc.norm", i);     g_hc.attn[i].norm = hc_tensor(wf, name, &missing);
        snprintf(name, sizeof(name), "model.layers.%d.attn_hc.down_inj", i); g_hc.attn[i].down_inj = hc_tensor(wf, name, &missing);
        snprintf(name, sizeof(name), "model.layers.%d.attn_hc.up", i);       g_hc.attn[i].up = hc_tensor(wf, name, &missing);
        snprintf(name, sizeof(name), "model.layers.%d.mlp_hc.norm", i);      g_hc.mlp[i].norm = hc_tensor(wf, name, &missing);
        snprintf(name, sizeof(name), "model.layers.%d.mlp_hc.down_inj", i);  g_hc.mlp[i].down_inj = hc_tensor(wf, name, &missing);
        snprintf(name, sizeof(name), "model.layers.%d.mlp_hc.up", i);        g_hc.mlp[i].up = hc_tensor(wf, name, &missing);
    }
    g_hc.head_norm = hc_tensor(wf, "model.hc_head.norm", &missing);
    g_hc.head_down = hc_tensor(wf, "model.hc_head.down", &missing);
    g_hc.head_up = hc_tensor(wf, "model.hc_head.up", &missing);

    if (g_hc.ple_layer >= 0) {
        int L = g_hc.ple_layer;
        snprintf(name, sizeof(name), "model.layers.%d.ple.key_proj", L);   g_hc.ple_key_w = hc_tensor(wf, name, &missing);
        snprintf(name, sizeof(name), "model.layers.%d.ple.value_proj", L); g_hc.ple_val_w = hc_tensor(wf, name, &missing);
        snprintf(name, sizeof(name), "model.layers.%d.ple.norm_key", L);   g_hc.ple_nk = hc_tensor(wf, name, &missing);
        snprintf(name, sizeof(name), "model.layers.%d.ple.norm_query", L); g_hc.ple_nq = hc_tensor(wf, name, &missing);
        snprintf(name, sizeof(name), "model.layers.%d.ple.norm_conv", L);  g_hc.ple_nc = hc_tensor(wf, name, &missing);
        snprintf(name, sizeof(name), "model.layers.%d.ple.conv1d", L);     g_hc.ple_conv_w = hc_tensor(wf, name, &missing);
        for (int h = 0; h < g_hc.n_heads; h++) {
            char path[1400];
            snprintf(path, sizeof(path), "%s/%s", g_hc.model_path, g_hc.files[h]);
            g_hc.fds[h] = open(path, O_RDONLY);
            if (g_hc.fds[h] < 0) {
                fprintf(stderr, "[qwen4] ERROR: cannot open %s: %s\n", path, strerror(errno));
                missing++;
            }
        }
    }
    if (missing) {
        fprintf(stderr, "[qwen4] ERROR: %d Qwen4 tensors/files missing\n", missing);
        return -1;
    }

    id<MTLDevice> dev = g_metal->device;
    id<MTLComputePipelineState> (^pipe)(NSString *) = ^id<MTLComputePipelineState>(NSString *fn_name) {
        NSError *e = nil;
        id<MTLFunction> fn = [g_metal->library newFunctionWithName:fn_name];
        if (!fn) { fprintf(stderr, "[qwen4] ERROR: shader %s missing\n", [fn_name UTF8String]); return nil; }
        id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:fn error:&e];
        if (!p) fprintf(stderr, "[qwen4] ERROR: pipeline %s: %s\n", [fn_name UTF8String], [[e localizedDescription] UTF8String]);
        return p;
    };
    g_hc.p_norm = pipe(@"hc_group_rms_norm");
    g_hc.p_act = pipe(@"hc_act");
    g_hc.p_mix = pipe(@"hc_mix");
    g_hc.p_inject = pipe(@"hc_inject");
    g_hc.p_ple_gate = pipe(@"ple_gate");
    g_hc.p_ple_conv = pipe(@"ple_conv");
    if (!g_hc.p_norm || !g_hc.p_act || !g_hc.p_mix || !g_hc.p_inject || !g_hc.p_ple_gate || !g_hc.p_ple_conv)
        return -1;

    MTLResourceOptions opt = MTLResourceStorageModeShared;
    size_t N = (size_t)g_hc.N, D = (size_t)g_hc.D, lr = (size_t)g_hc.lr;
    g_hc.H        = [dev newBufferWithLength:N * sizeof(float) options:opt];
    g_hc.Hn       = [dev newBufferWithLength:N * sizeof(float) options:opt];
    g_hc.mix      = [dev newBufferWithLength:N * sizeof(float) options:opt];
    g_hc.di_attn  = [dev newBufferWithLength:(lr + g_hc.hc) * sizeof(float) options:opt];
    g_hc.di_mlp   = [dev newBufferWithLength:(lr + g_hc.hc) * sizeof(float) options:opt];
    g_hc.di_head  = [dev newBufferWithLength:lr * sizeof(float) options:opt];
    g_hc.zero     = [dev newBufferWithLength:D * sizeof(float) options:opt];
    g_hc.head_out = [dev newBufferWithLength:D * sizeof(float) options:opt];
    memset([g_hc.zero contents], 0, D * sizeof(float));
    if (g_hc.ple_layer >= 0) {
        size_t E = (size_t)g_hc.n_heads * g_hc.dim;
        g_hc.ple_emb   = [dev newBufferWithLength:E * sizeof(float) options:opt];
        g_hc.ple_key   = [dev newBufferWithLength:N * sizeof(float) options:opt];
        g_hc.ple_query = [dev newBufferWithLength:N * sizeof(float) options:opt];
        g_hc.ple_value = [dev newBufferWithLength:D * sizeof(float) options:opt];
        g_hc.ple_gv    = [dev newBufferWithLength:N * sizeof(float) options:opt];
        g_hc.ple_gvn   = [dev newBufferWithLength:N * sizeof(float) options:opt];
        g_hc.ple_hist  = [dev newBufferWithLength:(size_t)g_hc.hist_len * N * sizeof(float) options:opt];
        memset([g_hc.ple_hist contents], 0, (size_t)g_hc.hist_len * N * sizeof(float));
    }
    g_hc.ready = 1;
    printf("[qwen4] hyper-connections: hc=%d lowrank=%d, n-gram PLE at layer %d (%d heads)\n",
           g_hc.hc, g_hc.lr, g_hc.ple_layer, g_hc.n_heads);
    return 0;
}

// Start of a new sequence: clear the n-gram token history and the PLE conv history.
// Test hook: FLASH_MOE_TRACE_TOKENS=<file> logs every token that enters layer 0, one per
// line, and "R" at each sequence reset, so a reference can replay exactly what ran.
static void hc_trace(int token) {
    static FILE *f = NULL;
    static int checked = 0;
    if (!checked) {
        checked = 1;
        const char *p = getenv("FLASH_MOE_TRACE_TOKENS");
        if (p && *p) f = fopen(p, "a");  // append: a test harness may log into the same file
    }
    if (!f) return;
    // -1: the sequence starts over; -2: this place is remembered; -3: back to that place
    if (token < 0) fputs(token == -2 ? "M\n" : token == -3 ? "B\n" : "R\n", f); else fprintf(f, "%d\n", token);
    fflush(f);
}

static void hc_reset_sequence(void) {
    hc_trace(-1);
    g_hc.n_prev = 0;
    g_hc.hist_head = 0;
    g_hc.pending_token = -1;
    if (g_hc.ready && g_hc.ple_hist)
        memset([g_hc.ple_hist contents], 0, (size_t)g_hc.hist_len * g_hc.N * sizeof(float));
}

// Call sites announce the token id before running layer 0 (the n-gram hash needs it).
static void hc_begin_token(int token) {
    g_hc.pending_token = token;
}

// ---- encoders --------------------------------------------------------------

static NSUInteger hc_wf_off(const void *p) {
    return (NSUInteger)((const char *)p - (const char *)[g_metal->wf_buf contents]);
}

static void hc_enc_q8(id<MTLCommandBuffer> cmd, const void *W, id<MTLBuffer> in, id<MTLBuffer> out,
                      uint32_t out_dim, uint32_t in_dim) {
    id<MTLComputeCommandEncoder> enc = [cmd computeCommandEncoder];
    [enc setComputePipelineState:g_metal->matvec_q8_0];
    [enc setBuffer:g_metal->wf_buf offset:hc_wf_off(W) atIndex:0];
    [enc setBuffer:in  offset:0 atIndex:1];
    [enc setBuffer:out offset:0 atIndex:2];
    [enc setBytes:&out_dim length:4 atIndex:3];
    [enc setBytes:&in_dim  length:4 atIndex:4];
    [enc dispatchThreadgroups:MTLSizeMake((out_dim + 7) / 8, 1, 1)
        threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    [enc endEncoding];
}

static void hc_enc_norm(id<MTLCommandBuffer> cmd, id<MTLBuffer> x, const void *w, id<MTLBuffer> out,
                        uint32_t dim, uint32_t groups) {
    id<MTLComputeCommandEncoder> enc = [cmd computeCommandEncoder];
    float eps = g_hc.eps;
    [enc setComputePipelineState:g_hc.p_norm];
    [enc setBuffer:x offset:0 atIndex:0];
    [enc setBuffer:g_metal->wf_buf offset:hc_wf_off(w) atIndex:1];
    [enc setBuffer:out offset:0 atIndex:2];
    [enc setBytes:&dim length:4 atIndex:3];
    [enc setBytes:&eps length:4 atIndex:4];
    [enc dispatchThreadgroups:MTLSizeMake(groups, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    [enc endEncoding];
}

static void hc_enc_1d(id<MTLCommandBuffer> cmd, id<MTLComputePipelineState> p, uint32_t n,
                      void (^bind)(id<MTLComputeCommandEncoder>)) {
    id<MTLComputeCommandEncoder> enc = [cmd computeCommandEncoder];
    [enc setComputePipelineState:p];
    bind(enc);
    [enc dispatchThreadgroups:MTLSizeMake((n + 255) / 256, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    [enc endEncoding];
}

// Hn = group_rms(H)*w; di = down(_inj).Hn; act; mix = up.low; out = mean_s sigmoid(mix)*Hn
static void hc_enc_mixer(id<MTLCommandBuffer> cmd, const void *norm, const void *down, const void *up,
                         id<MTLBuffer> di, uint32_t n_inj, id<MTLBuffer> out) {
    uint32_t N = g_hc.N, D = g_hc.D, lr = g_hc.lr, hc = g_hc.hc;
    uint32_t total = lr + n_inj;
    hc_enc_norm(cmd, g_hc.H, norm, g_hc.Hn, D, hc);
    hc_enc_q8(cmd, down, g_hc.Hn, di, total, N);
    hc_enc_1d(cmd, g_hc.p_act, total, ^(id<MTLComputeCommandEncoder> e) {
        [e setBuffer:di offset:0 atIndex:0];
        [e setBytes:&lr length:4 atIndex:1];
        [e setBytes:&total length:4 atIndex:2];
    });
    hc_enc_q8(cmd, up, di, g_hc.mix, N, lr);
    hc_enc_1d(cmd, g_hc.p_mix, D, ^(id<MTLComputeCommandEncoder> e) {
        [e setBuffer:g_hc.mix offset:0 atIndex:0];
        [e setBuffer:g_hc.Hn offset:0 atIndex:1];
        [e setBuffer:out offset:0 atIndex:2];
        [e setBytes:&D length:4 atIndex:3];
        [e setBytes:&hc length:4 atIndex:4];
    });
}

// H_s += inj_s * y   (which: 0 = attention, 1 = MLP)
static void hc_enc_inject(id<MTLCommandBuffer> cmd, int which, id<MTLBuffer> y) {
    uint32_t N = g_hc.N, D = g_hc.D, off = g_hc.lr;
    id<MTLBuffer> di = which ? g_hc.di_mlp : g_hc.di_attn;
    hc_enc_1d(cmd, g_hc.p_inject, N, ^(id<MTLComputeCommandEncoder> e) {
        [e setBuffer:g_hc.H offset:0 atIndex:0];
        [e setBuffer:di offset:0 atIndex:1];
        [e setBuffer:y offset:0 atIndex:2];
        [e setBytes:&D length:4 atIndex:3];
        [e setBytes:&N length:4 atIndex:4];
        [e setBytes:&off length:4 atIndex:5];
    });
}

static void hc_enc_ple(id<MTLCommandBuffer> cmd) {
    uint32_t N = g_hc.N, D = g_hc.D, hc = g_hc.hc;
    uint32_t E = (uint32_t)(g_hc.n_heads * g_hc.dim);
    hc_enc_q8(cmd, g_hc.ple_key_w, g_hc.ple_emb, g_hc.ple_key, N, E);
    hc_enc_q8(cmd, g_hc.ple_val_w, g_hc.ple_emb, g_hc.ple_value, D, E);
    hc_enc_norm(cmd, g_hc.ple_key, g_hc.ple_nk, g_hc.ple_key, D, hc);
    hc_enc_norm(cmd, g_hc.H, g_hc.ple_nq, g_hc.ple_query, D, hc);
    {
        id<MTLComputeCommandEncoder> enc = [cmd computeCommandEncoder];
        [enc setComputePipelineState:g_hc.p_ple_gate];
        [enc setBuffer:g_hc.ple_key   offset:0 atIndex:0];
        [enc setBuffer:g_hc.ple_query offset:0 atIndex:1];
        [enc setBuffer:g_hc.ple_value offset:0 atIndex:2];
        [enc setBuffer:g_hc.ple_gv    offset:0 atIndex:3];
        [enc setBytes:&D length:4 atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake(hc, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [enc endEncoding];
    }
    hc_enc_norm(cmd, g_hc.ple_gv, g_hc.ple_nc, g_hc.ple_gvn, D, hc);
    uint32_t K = g_hc.conv_k, dil = g_hc.conv_dil, hl = g_hc.hist_len, head = g_hc.hist_head;
    hc_enc_1d(cmd, g_hc.p_ple_conv, N, ^(id<MTLComputeCommandEncoder> e) {
        [e setBuffer:g_hc.H offset:0 atIndex:0];
        [e setBuffer:g_hc.ple_gv offset:0 atIndex:1];
        [e setBuffer:g_hc.ple_gvn offset:0 atIndex:2];
        [e setBuffer:g_hc.ple_hist offset:0 atIndex:3];
        [e setBuffer:g_metal->wf_buf offset:hc_wf_off(g_hc.ple_conv_w) atIndex:4];
        [e setBytes:&N length:4 atIndex:5];
        [e setBytes:&K length:4 atIndex:6];
        [e setBytes:&dil length:4 atIndex:7];
        [e setBytes:&hl length:4 atIndex:8];
        [e setBytes:&head length:4 atIndex:9];
    });
    g_hc.hist_head = (g_hc.hist_head + 1) % g_hc.hist_len;
}

// ---- per-token / per-layer hooks ---------------------------------------------

static inline float hc_bf16(uint16_t v) { uint32_t b = (uint32_t)v << 16; float f; memcpy(&f, &b, 4); return f; }

// Hash a token with its predecessors: which row of each n-gram file it needs.
static void hc_ngram_hash(const int *prev, int n_prev, int tok, long long *rows) {
    int n = g_hc.ngram_size, eos = g_hc.eos;
    long long ctx[HC_MAX_NGRAM];
    ctx[0] = tok;
    int cut = 0;
    for (int s = 1; s < n; s++) {
        int t = (n_prev >= s) ? prev[s - 1] : -1;
        if (t < 0 || t == eos) cut = 1;
        ctx[s] = cut ? eos : t;
    }
    for (int g = 2; g <= n; g++) {
        unsigned long long mixed = 0;
        for (int j = 0; j < g; j++) mixed ^= (unsigned long long)ctx[j] * (unsigned long long)g_hc.mult[j];
        for (int k = 0; k < g_hc.heads_per_ngram; k++) {
            int h = (g - 2) * g_hc.heads_per_ngram + k;
            rows[h] = (long long)(mixed % (unsigned long long)g_hc.vocab[h]);
        }
    }
}

// One row (4-bit, row_bytes) to dim floats.
static void hc_ngram_unpack(const uint8_t *buf, float *out) {
    int dim = g_hc.dim, gs = g_hc.group_size;
    const uint32_t *w = (const uint32_t *)buf;
    const uint16_t *sc = (const uint16_t *)(buf + dim / 2);
    const uint16_t *bi = sc + dim / gs;
    for (int i = 0; i < dim; i++) {
        uint32_t q = (w[i >> 3] >> ((i & 7) * 4)) & 0xF;
        out[i] = (float)q * hc_bf16(sc[i / gs]) + hc_bf16(bi[i / gs]);
    }
}

// Put a token into the history (prev[0] = most recent).
static void hc_ngram_push(int *prev, int *n_prev, int tok) {
    for (int i = HC_MAX_NGRAM - 1; i > 0; i--) prev[i] = prev[i - 1];
    prev[0] = tok;
    if (*n_prev < HC_MAX_NGRAM) (*n_prev)++;
}

// Read the current token's 16 embedding rows from the n-gram files into ple_emb.
static void hc_load_ngram_rows(int tok) {
    long long rows_arr[HC_MAX_NGRAM_HEADS];
    long long *rows = rows_arr;  // blocks cannot capture C arrays
    hc_ngram_hash(g_hc.prev, g_hc.n_prev, tok, rows);

    int dim = g_hc.dim, rb = g_hc.row_bytes;
    float *emb = (float *)[g_hc.ple_emb contents];
    __block int errors = 0;
    dispatch_apply((size_t)g_hc.n_heads, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t h) {
        uint8_t buf[512];
        ssize_t got = pread(g_hc.fds[h], buf, (size_t)rb, (off_t)rows[h] * rb);
        float *out = emb + h * dim;
        if (got != rb || rb > (int)sizeof(buf)) {
            memset(out, 0, (size_t)dim * sizeof(float));
            __sync_fetch_and_add(&errors, 1);
            return;
        }
        hc_ngram_unpack(buf, out);
    });
    if (errors) fprintf(stderr, "[qwen4] WARNING: %d n-gram row reads failed\n", errors);

    hc_ngram_push(g_hc.prev, &g_hc.n_prev, tok);
}

// Layer 0, before CMD1: tile the embedding into the hc streams and fetch the
// n-gram rows. The GPU is idle here (previous token completed or discarded).
static void hc_token_start(const float *embedding) {
    float *H = (float *)[g_hc.H contents];
    for (int s = 0; s < g_hc.hc; s++) memcpy(H + (size_t)s * g_hc.D, embedding, (size_t)g_hc.D * sizeof(float));
    int tok = g_hc.pending_token;
    g_hc.pending_token = -1;
    if (g_hc.ple_layer < 0) return;
    if (tok < 0) {
        if (!g_hc.warned_no_token) {
            fprintf(stderr, "[qwen4] ERROR: token id not set before layer 0 (hc_begin_token); using EOS\n");
            g_hc.warned_no_token = 1;
        }
        tok = g_hc.eos;
    }
    hc_trace(tok);
    hc_load_ngram_rows(tok);
}

// CMD1 prologue: [PLE], then the attention boundary -> buf_input.
static void hc_enc_layer_begin(id<MTLCommandBuffer> cmd, int layer) {
    if (layer == g_hc.ple_layer) hc_enc_ple(cmd);
    hc_enc_mixer(cmd, g_hc.attn[layer].norm, g_hc.attn[layer].down_inj, g_hc.attn[layer].up,
                 g_hc.di_attn, g_hc.hc, g_metal->buf_input);
}

// CMD2 middle: inject the attention output (buf_output), then the MLP boundary -> buf_input.
static void hc_enc_after_attn(id<MTLCommandBuffer> cmd, int layer) {
    hc_enc_inject(cmd, 0, g_metal->buf_output);
    hc_enc_mixer(cmd, g_hc.mlp[layer].norm, g_hc.mlp[layer].down_inj, g_hc.mlp[layer].up,
                 g_hc.di_mlp, g_hc.hc, g_metal->buf_input);
}

// After all layers (CMD3 of the last layer completed): final hc_head mixer -> out[D].
static void hc_final_hidden(float *out) {
    id<MTLCommandBuffer> cmd = [g_metal->queue commandBuffer];
    hc_enc_mixer(cmd, g_hc.head_norm, g_hc.head_down, g_hc.head_up, g_hc.di_head, 0, g_hc.head_out);
    [cmd commit];
    [cmd waitUntilCompleted];
    memcpy(out, [g_hc.head_out contents], (size_t)g_hc.D * sizeof(float));
}

// Serve mode caches the system prompt and restores it per request: keep the
// n-gram token history and PLE conv history in step with the KV/delta state.
static struct {
    int valid, n_prev, hist_head;
    int prev[HC_MAX_NGRAM];
    float *hist;
} g_hc_snap;

static void hc_snapshot_save(void) {
    if (!g_hc.ready) return;
    g_hc_snap.valid = 1;
    g_hc_snap.n_prev = g_hc.n_prev;
    g_hc_snap.hist_head = g_hc.hist_head;
    memcpy(g_hc_snap.prev, g_hc.prev, sizeof(g_hc.prev));
    if (g_hc.ple_hist) {
        size_t sz = (size_t)g_hc.hist_len * g_hc.N * sizeof(float);
        if (!g_hc_snap.hist) g_hc_snap.hist = malloc(sz);
        memcpy(g_hc_snap.hist, [g_hc.ple_hist contents], sz);
    }
}

static void hc_snapshot_restore(void) {
    if (!g_hc.ready) return;
    if (!g_hc_snap.valid) { hc_reset_sequence(); return; }
    g_hc.n_prev = g_hc_snap.n_prev;
    g_hc.hist_head = g_hc_snap.hist_head;
    memcpy(g_hc.prev, g_hc_snap.prev, sizeof(g_hc.prev));
    if (g_hc.ple_hist && g_hc_snap.hist)
        memcpy([g_hc.ple_hist contents], g_hc_snap.hist, (size_t)g_hc.hist_len * g_hc.N * sizeof(float));
}
