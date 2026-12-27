// ============================================================================
// Experts kept in memory
//
// Included by infer.m before fused_layer_forward. Each word needs 8 of a layer's 256 experts, and
// getting them from storage is most of the time it takes on a phone. The most used ones
// (expert_keep.h) stay in memory instead, in blocks the GPU reads directly. The others go through
// the same few scratch blocks as before.
//
// How much: what the app may still use, less EXPERT_RAM_SPARE, at most EXPERT_RAM_MOST. It's looked
// at again before every word, so it shrinks when something else needs the memory, and when the app
// asks (expert_ram_limit: a memory warning, the app in the background).
//
// A block that stays is read past the system's file cache, which would only hold it twice.
//
// FLASH_MOE_EXPERT_RAM_MB=<MB> sets the size, 0 turns it off. Macs keep nothing without it: their
// file cache has room for the whole model.
// ============================================================================

#include <stdatomic.h>
#include "expert_keep.h"
#if TARGET_OS_IOS
#include <os/proc.h>
#endif

#define EXPERT_RAM_MOST  ((size_t)2000 << 20)   // with more, iOS runs short and takes it back
#define EXPERT_RAM_SPARE ((size_t)1250 << 20)

static struct {
    int on;
    ExpertKeep keep;
    size_t size;                          // of one expert
    size_t most;
    int set;                              // `most` was asked for by hand: don't look at what's free
    id<MTLBuffer> __strong *block;        // [layers * places], nil: not made yet
    const int *cold_fds;                  // the experts' files, read past the file cache; -1: not open
    long wanted, found;                   // since expert_ram_count
    double waited;                        // ms, for storage
} g_ram;

static _Atomic int64_t g_ram_limit = -1;  // bytes; -1: as much as fits
static _Atomic int64_t g_ram_kept = 0;

static void expert_ram_free(void) {
    if (g_ram.block) {
        for (int i = 0; i < g_ram.keep.layers * g_ram.keep.places; i++) g_ram.block[i] = nil;
        free(g_ram.block);
    }
    keep_free(&g_ram.keep);
    g_ram.block = NULL;
    g_ram.cold_fds = NULL;
    g_ram.on = 0;
    atomic_store(&g_ram_kept, 0);
}

// cold_fds must stay there until expert_ram_free.
static void expert_ram_init(const int *cold_fds) {
    expert_ram_free();
    if (g_use_2bit || g_use_q3_experts || g_use_tiered || g_use_lz4) return;  // blocks of one size only
    const char *mb = getenv("FLASH_MOE_EXPERT_RAM_MB");
    g_ram.set = mb && *mb;
    g_ram.most = g_ram.set ? (size_t)MAX(atol(mb), 0) << 20 : EXPERT_RAM_MOST;
#if !TARGET_OS_IOS
    if (!g_ram.set) return;
#endif
    g_ram.size = active_expert_size();
    if (!g_ram.size || !g_metal) return;
    int places = (int)MIN(g_ram.most / g_ram.size / (size_t)NUM_LAYERS, (size_t)NUM_EXPERTS);
    if (places < 4 || !keep_init(&g_ram.keep, NUM_LAYERS, NUM_EXPERTS, places)) return;
    g_ram.block = (id<MTLBuffer> __strong *)calloc((size_t)NUM_LAYERS * places, sizeof(id<MTLBuffer>));
    if (!g_ram.block) { keep_free(&g_ram.keep); return; }
    g_ram.cold_fds = cold_fds;
    g_ram.on = 1;
    atomic_store(&g_ram_limit, -1);
}

// Decides how much may be kept from here on, and gives back what's over. Only between words:
// the GPU must be done with every expert.
static void expert_ram_settle(void) {
    if (!g_ram.on) return;
    ExpertKeep *k = &g_ram.keep;
    size_t row = g_ram.size * (size_t)k->layers, most = g_ram.most;
    int64_t limit = atomic_load(&g_ram_limit);
    int tight = 0;
#if TARGET_OS_IOS
    if (!g_ram.set) {
        size_t spare = os_proc_available_memory(), kept = (size_t)atomic_load(&g_ram_kept);
        most = MIN(most, spare + kept > EXPERT_RAM_SPARE ? spare + kept - EXPERT_RAM_SPARE : 0);
        tight = spare < EXPERT_RAM_SPARE / 2;
    }
#endif
    int room = (int)MIN(most / row, (size_t)k->places);
    // what's free goes up and down a little all the time: that's no reason to give blocks back
    if (room < k->room ? !tight : room == k->room + 1) room = k->room;
    if (limit >= 0) room = (int)MIN((size_t)room, (size_t)limit / row);
    if (room < 4) room = 0;
    if (room == k->room) return;
    int less = room < k->room;
    k->room = room;
    if (!less) return;
    keep_next_fetch(k);
    keep_next_fetch(k);                   // nothing is in use
    int64_t given = 0;
    for (int l = 0; l < k->layers; l++) {
        while (k->count[l] > room) {
            int p = keep_coldest(k, l);
            if (p < 0) break;
            keep_drop(k, l, p);
        }
        for (int p = 0; p < k->places; p++) {
            size_t at = (size_t)l * k->places + p;
            if (k->owner[at] >= 0 || !g_ram.block[at]) continue;
            g_ram.block[at] = nil;
            given += (int64_t)g_ram.size;
        }
    }
    int64_t now = atomic_fetch_sub(&g_ram_kept, given) - given;
    fprintf(stderr, "[experts] gave back %.1f GB, %.1f GB stay in memory\n", given / 1e9, now / 1e9);
}

// Where to find an expert: *read says whether it still has to be read into the block returned, from
// *fd. `scratch` is for one that doesn't stay. Call keep_next_fetch before each group of them.
static id<MTLBuffer> expert_ram_get(int layer, int expert, id<MTLBuffer> scratch, int *read, int *fd) {
    *read = 1;
    g_ram.wanted++;
    ExpertKeep *k = &g_ram.keep;
    int p = keep_find(k, layer, expert);
    if (p >= 0) {
        *read = 0;
        g_ram.found++;
        return g_ram.block[(size_t)layer * k->places + p];
    }
    p = keep_place(k, layer, expert);
    if (p < 0) return scratch;
    size_t at = (size_t)layer * k->places + p;
    if (!g_ram.block[at]) {
        g_ram.block[at] = [g_metal->device newBufferWithLength:g_ram.size options:MTLResourceStorageModeShared];
        if (!g_ram.block[at]) {
            keep_drop(k, layer, p);
            k->room = k->count[layer];    // that's all there is
            return scratch;
        }
        atomic_fetch_add(&g_ram_kept, (int64_t)g_ram.size);
    }
    if (g_ram.cold_fds && g_ram.cold_fds[layer] >= 0) *fd = g_ram.cold_fds[layer];
    return g_ram.block[at];
}

// An expert couldn't be read: its block holds nothing of use.
static void expert_ram_lost(int layer, int expert) {
    if (!g_ram.on) return;
    int p = g_ram.keep.place_of[(size_t)layer * g_ram.keep.experts + expert];
    if (p >= 0) keep_drop(&g_ram.keep, layer, p);
}

// ---- the experts of one word in one layer ----

static struct { InferPreadTask tasks[MAX_K]; int k[MAX_K], n, generation, active; } g_ram_read;

static void expert_ram_start(int layer, const int *experts, int n, int fd, id<MTLBuffer> __strong *bufs) {
    ExpertKeep *k = &g_ram.keep;
    if (layer == 0) {                     // the word before is done
        expert_ram_settle();
        keep_tokens(k, 1);
    }
    keep_next_fetch(k);
    for (int i = 0; i < n; i++) keep_used(k, layer, experts[i], 1);
    int reads = 0;
    for (int i = 0; i < n; i++) {
        int read, from = fd;
        bufs[i] = expert_ram_get(layer, experts[i], g_metal->buf_multi_expert_data[i], &read, &from);
        if (!read) continue;
        g_ram_read.k[reads] = i;
        g_ram_read.tasks[reads++] = (InferPreadTask){ .fd = from, .dst = [bufs[i] contents], .size = g_ram.size,
                                                      .offset = (off_t)experts[i] * (off_t)g_ram.size, .result = -1 };
    }
    g_ram_read.n = reads;
    g_ram_read.generation = io_pool_start(g_ram_read.tasks, reads);
    g_ram_read.active = 1;
}

static void expert_ram_wait(int layer, const int *experts, int n, int *valid) {
    double t0 = now_ms();
    io_pool_wait_generation(g_ram_read.generation);
    g_ram.waited += now_ms() - t0;
    g_ram_read.active = 0;
    for (int i = 0; i < n; i++) valid[i] = 1;
    for (int r = 0; r < g_ram_read.n; r++) {
        InferPreadTask *t = &g_ram_read.tasks[r];
        int i = g_ram_read.k[r];
        if (t->result == (ssize_t)t->size) continue;
        t->result = pread(t->fd, t->dst, t->size, t->offset);
        if (t->result == (ssize_t)t->size) continue;
        fprintf(stderr, "WARNING: expert %d of layer %d: read %zd of %zu bytes; skipped\n", experts[i], layer, t->result, t->size);
        valid[i] = 0;
        expert_ram_lost(layer, experts[i]);
    }
}

// Starts counting for expert_ram_report: the experts found, and where a word's time goes.
static void expert_ram_count(void) {
    g_ram.wanted = g_ram.found = 0; g_ram.waited = 0;
    memset(&g_timing, 0, sizeof(g_timing));
    g_timing_enabled = 1;
}

static void expert_ram_report(int words) {
    g_timing_enabled = 0;
    if (words < 1 || !g_timing.count) return;
    fprintf(stderr, "[speed] ms a word: %.0f in the layers; %.0f waiting for the GPU (%.0f of work on it), %.0f preparing its work, %.0f getting experts\n",
            g_timing.total / words, (g_timing.cmd1_wait + g_timing.cmd2_wait) / words, g_timing.gpu / words,
            (g_timing.cmd1_submit + g_timing.cmd2_encode + g_timing.cmd3_encode + g_timing.cpu_attn + g_timing.deferred_cpu + g_timing.routing_cpu) / words,
            g_timing.expert_io / words);
    if (!g_ram.on || !g_ram.wanted) return;
    fprintf(stderr, "[experts] %d words: %.0f%% of the experts were in memory (%.1f GB kept); %.0f ms a word waiting for storage\n",
            words, 100.0 * g_ram.found / g_ram.wanted, atomic_load(&g_ram_kept) / 1e9, g_ram.waited / words);
}
