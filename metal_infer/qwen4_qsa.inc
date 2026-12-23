// ============================================================================
// Qwen4 sparse attention (QSA)
//
// Included by infer.m after qwen4_hc.inc. A full-attention layer looks at every earlier
// token only while the text is short. Past `budget` tokens (2048) a small indexer picks
// which ones each new token attends to:
//
//   q[4], k    = W . x                     q normed and rotated; one k per token
//   group key  = rotate(norm(mean of k over 4 tokens), position of the first of them)
//   score(g)   = sum over the 4 q of max(0, q . group key)
//
// The tokens of the best budget/4 complete groups are attended to, plus those of the
// group still being filled. Its weights sit in qsa_indexer.bin (tools/qwen4/q4format.py).
// A model without that file attends to everything, as before.
//
// W . x runs in CMD1 beside the q/k/v projections; the choice is made on the CPU, and the
// attention kernels get the chosen positions as a list.
// ============================================================================

#include "qsa_select.h"

typedef struct {
    int ready;
    int n_heads, dim, budget, group;
    id<MTLBuffer> weights;                   // the file's data part
    NSUInteger proj[MAX_LAYERS];             // Q8_0 [(n_heads + 1) * dim, hidden], offset in weights
    const float *q_norm[MAX_LAYERS], *k_norm[MAX_LAYERS];
    id<MTLBuffer> qk;                        // W . x of the layer being run
    id<MTLBuffer> sel;                       // positions this token attends to ...
    int n_sel;                               // ... and how many; 0 = all of them
    float *score, *tmp, *per_head;
    id<MTLComputePipelineState> p_scores, p_values;
} QSAState;

static QSAState g_qsa;

static void qsa_release(void) {
    g_qsa.weights = g_qsa.qk = g_qsa.sel = nil;
    g_qsa.p_scores = g_qsa.p_values = nil;
    free(g_qsa.score); free(g_qsa.tmp); free(g_qsa.per_head);
    memset((void *)&g_qsa, 0, sizeof(g_qsa));
}

// Called once Qwen4 itself is up. A missing or damaged file leaves attention dense.
static void qsa_init(void) {
    @autoreleasepool {
        qsa_release();
        NSString *path = [NSString stringWithFormat:@"%s/qsa_indexer.bin", g_hc.model_path];
        NSData *file = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
        if (!file) {
            printf("[qwen4] no qsa_indexer.bin: attention looks at every token\n");
            return;
        }
        uint64_t head = 0;
        if (file.length > 8) memcpy(&head, file.bytes, 8);
        NSDictionary *h = nil;
        if (head > 0 && head < file.length - 8)
            h = [NSJSONSerialization JSONObjectWithData:[file subdataWithRange:NSMakeRange(8, (NSUInteger)head)] options:0 error:nil];
        if (![h isKindOfClass:[NSDictionary class]] || ![h[@"format"] isEqual:@"qwen4-qsa-v1"]) {
            fprintf(stderr, "[qwen4] WARNING: qsa_indexer.bin can't be read; attention looks at every token\n");
            return;
        }
        QSAState s;
        memset((void *)&s, 0, sizeof(s));
        s.n_heads = [h[@"n_heads"] intValue]; s.dim = [h[@"head_dim"] intValue];
        s.budget = [h[@"budget"] intValue];   s.group = [h[@"group"] intValue];
        NSUInteger start = 8 + (NSUInteger)head, size = file.length - start;
        int rows = (s.n_heads + 1) * s.dim, bad = [h[@"hidden_size"] intValue] != HIDDEN_DIM;
        if (s.n_heads < 1 || s.dim < ROTARY_DIM || s.group < 1 || s.budget < s.group || s.budget % s.group || HIDDEN_DIM % 32) bad = 1;
        if (!bad) {
            s.weights = [g_metal->device newBufferWithBytes:(const char *)file.bytes + start length:size options:MTLResourceStorageModeShared];
            if (!s.weights) bad = 1;
        }
        for (int i = FULL_ATTN_INTERVAL - 1; i < NUM_LAYERS && !bad; i += FULL_ATTN_INTERVAL) {
            size_t want[3] = { (size_t)rows * (HIDDEN_DIM / 32) * 34, (size_t)s.dim * 4, (size_t)s.dim * 4 };
            NSArray *names = @[ @"qk_proj", @"q_norm", @"k_norm" ];
            NSUInteger at[3] = {0};
            for (int j = 0; j < 3 && !bad; j++) {
                NSDictionary *t = h[@"tensors"][[NSString stringWithFormat:@"model.layers.%d.self_attn.indexer.%@", i, names[j]]];
                at[j] = [t[@"offset"] unsignedIntegerValue];
                if (!t || [t[@"size"] unsignedIntegerValue] != want[j] || at[j] % 4 || at[j] + want[j] > size) bad = 1;
            }
            if (bad) break;
            const char *base = (const char *)[s.weights contents];
            s.proj[i] = at[0];
            s.q_norm[i] = (const float *)(base + at[1]);
            s.k_norm[i] = (const float *)(base + at[2]);
        }
        for (int j = 0; j < 2 && !bad; j++) {
            id<MTLFunction> fn = [g_metal->library newFunctionWithName:j ? @"attn_values_selected" : @"attn_scores_selected"];
            id<MTLComputePipelineState> p = fn ? [g_metal->device newComputePipelineStateWithFunction:fn error:nil] : nil;
            if (!p) bad = 1; else if (j) s.p_values = p; else s.p_scores = p;
        }
        if (bad) {
            fprintf(stderr, "[qwen4] WARNING: qsa_indexer.bin doesn't fit this model or is cut short; attention looks at every token\n");
            return;
        }
        size_t groups = (size_t)g_kv_seq_len / s.group + 1;
        s.qk  = [g_metal->device newBufferWithLength:(size_t)rows * sizeof(float) options:MTLResourceStorageModeShared];
        s.sel = [g_metal->device newBufferWithLength:(size_t)(s.budget + s.group) * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        s.score = malloc(groups * sizeof(float));
        s.tmp = malloc(groups * sizeof(float));
        s.per_head = malloc(groups * s.n_heads * sizeof(float));
        s.ready = s.qk && s.sel && s.score && s.tmp && s.per_head;
        g_qsa = s;
        if (!s.ready) { qsa_release(); return; }
        printf("[qwen4] sparse attention: the best %d tokens once a text is longer (%.1f MB)\n", s.budget, size / 1e6);
    }
}

// CMD1, after the boundary put the layer's input into buf_input.
static void qsa_enc_project(id<MTLCommandBuffer> cmd, int layer) {
    uint32_t out_dim = (uint32_t)((g_qsa.n_heads + 1) * g_qsa.dim), in_dim = HIDDEN_DIM;
    id<MTLComputeCommandEncoder> enc = [cmd computeCommandEncoder];
    [enc setComputePipelineState:g_metal->matvec_q8_0];
    [enc setBuffer:g_qsa.weights offset:g_qsa.proj[layer] atIndex:0];
    [enc setBuffer:g_metal->buf_input offset:0 atIndex:1];
    [enc setBuffer:g_qsa.qk offset:0 atIndex:2];
    [enc setBytes:&out_dim length:4 atIndex:3];
    [enc setBytes:&in_dim  length:4 atIndex:4];
    [enc dispatchThreadgroups:MTLSizeMake((out_dim + 7) / 8, 1, 1)
        threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    [enc endEncoding];
}

// Room for one key per group; made on first use, untouched pages cost nothing.
static int qsa_cache(KVCache *kv) {
    if (!kv->idx_k) kv->idx_k = calloc(((size_t)g_kv_seq_len / g_qsa.group + 1) * g_qsa.dim, sizeof(float));
    if (!kv->idx_tail) kv->idx_tail = calloc((size_t)g_qsa.dim, sizeof(float));
    return kv->idx_k && kv->idx_tail;
}

static size_t qsa_keys_bytes(int tokens) {
    return (size_t)(tokens / g_qsa.group) * g_qsa.dim * sizeof(float);
}

static void qsa_norm(float *x, const float *w, int dim) {
    float sum = 0;
    for (int i = 0; i < dim; i++) sum += x[i] * x[i];
    float inv = 1.0f / sqrtf(sum / dim + RMS_NORM_EPS);
    for (int i = 0; i < dim; i++) x[i] *= inv * w[i];
}

// Takes in the key of the token at pos, the len-th of the text: the one that completes a group
// gives the group its key.
static void qsa_take_key(KVCache *kv, int layer, int pos, int len, const float *k) {
    int dim = g_qsa.dim, group = g_qsa.group, at = (len - 1) % group;
    for (int i = 0; i < dim; i++) kv->idx_tail[i] = (at ? kv->idx_tail[i] : 0) + k[i];
    if (at < group - 1) return;
    float *key = kv->idx_k + (size_t)(len / group - 1) * dim;
    for (int i = 0; i < dim; i++) key[i] = kv->idx_tail[i] / group;
    qsa_norm(key, g_qsa.k_norm[layer], dim);
    apply_rotary_emb(key, NULL, pos - (group - 1), 1, 0, dim, ROTARY_DIM);
}

typedef struct { float *score, *tmp, *per_head; } QSARoom;  // for one choice at a time

// What that token attends to: how many positions, listed in sel, or 0 for all of them.
static int qsa_choose(const KVCache *kv, int layer, int pos, int len, float *q, QSARoom r, uint32_t *sel) {
    int dim = g_qsa.dim, nh = g_qsa.n_heads, group = g_qsa.group, groups = len / group;
    if (groups <= g_qsa.budget / group) return 0;
    for (int h = 0; h < nh; h++) qsa_norm(q + h * dim, g_qsa.q_norm[layer], dim);
    apply_rotary_emb(q, NULL, pos, nh, 0, dim, ROTARY_DIM);
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, groups, nh, dim, 1.0f,
                kv->idx_k, dim, q, dim, 0.0f, r.per_head, nh);
    for (int g = 0; g < groups; g++) {
        float s = 0;
        for (int h = 0; h < nh; h++) s += fmaxf(r.per_head[g * nh + h], 0.0f);
        r.score[g] = s;
    }
    return qsa_pick(r.score, r.tmp, len, group, g_qsa.budget, sel);
}

// After CMD1, with this token already counted in kv->len. Returns the chosen positions, or NULL
// for all of them.
static const uint32_t *qsa_select(KVCache *kv, int layer, int pos) {
    g_qsa.n_sel = 0;
    if (!g_qsa.ready || !qsa_cache(kv)) return NULL;
    float *q = (float *)[g_qsa.qk contents];
    uint32_t *sel = (uint32_t *)[g_qsa.sel contents];
    qsa_take_key(kv, layer, pos, kv->len, q + g_qsa.n_heads * g_qsa.dim);
    g_qsa.n_sel = qsa_choose(kv, layer, pos, kv->len, q, (QSARoom){ g_qsa.score, g_qsa.tmp, g_qsa.per_head }, sel);
    return g_qsa.n_sel ? sel : NULL;
}
