// Which experts stay in memory between words: the ones a layer has used most lately.
// Plain C, no memory of the experts themselves; tested by tools/tests/expert_keep_test.c.
//
// Every layer has the same number of places, because words go through the layers in turn: with
// one shared list, reading a prompt would throw out layer 1's experts to keep layer 40's. An
// expert's heat is how often it was used, where a use counts half after KEEP_HALF tokens. A new
// one only takes a place from one with less heat, so a rare expert never pushes out a common one.
#ifndef EXPERT_KEEP_H
#define EXPERT_KEEP_H
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define KEEP_HALF 128.0

typedef struct {
    int layers, experts;
    int places, room;     // places a layer has, and how many of them may be filled now
    double step, grow;    // what a use counts now, and how much more the next token's do
    double *heat;         // [layers * experts]
    int *place_of;        // [layers * experts], -1: not kept
    int *owner;           // [layers * places] expert, -1: empty
    uint32_t *used_in;    // [layers * places] the fetch that used it last
    int *count;           // [layers] filled places
    uint32_t fetch;
} ExpertKeep;

static void keep_free(ExpertKeep *k) {
    free(k->heat); free(k->place_of); free(k->owner); free(k->used_in); free(k->count);
    memset(k, 0, sizeof(*k));
}

static int keep_init(ExpertKeep *k, int layers, int experts, int places) {
    memset(k, 0, sizeof(*k));
    if (layers < 1 || experts < 1 || places < 1) return 0;
    size_t all = (size_t)layers * experts, slots = (size_t)layers * places;
    k->layers = layers; k->experts = experts; k->places = places;
    k->step = 1; k->grow = exp2(1 / KEEP_HALF);
    k->fetch = 2;         // so that 0 is never one of the last two
    k->heat = calloc(all, sizeof(double));
    k->place_of = malloc(all * sizeof(int));
    k->owner = malloc(slots * sizeof(int));
    k->used_in = calloc(slots, sizeof(uint32_t));
    k->count = calloc((size_t)layers, sizeof(int));
    if (!k->heat || !k->place_of || !k->owner || !k->used_in || !k->count) { keep_free(k); return 0; }
    memset(k->place_of, 0xff, all * sizeof(int));
    memset(k->owner, 0xff, slots * sizeof(int));
    return 1;
}

// n tokens have gone by.
static void keep_tokens(ExpertKeep *k, int n) {
    k->step *= pow(k->grow, n);
    if (k->step < 1e100) return;
    for (size_t i = 0; i < (size_t)k->layers * k->experts; i++) k->heat[i] /= k->step;
    k->step = 1;
}

static void keep_used(ExpertKeep *k, int layer, int expert, double times) {
    k->heat[(size_t)layer * k->experts + expert] += k->step * times;
}

// A new group of experts is wanted. Those of this group and of the one before stay where they
// are: the GPU may still be reading them.
static void keep_next_fetch(ExpertKeep *k) { k->fetch++; }

static int keep_find(ExpertKeep *k, int layer, int expert) {
    int p = k->place_of[(size_t)layer * k->experts + expert];
    if (p >= 0) k->used_in[(size_t)layer * k->places + p] = k->fetch;
    return p;
}

// The filled place with the least heat that isn't in use, or -1.
static int keep_coldest(const ExpertKeep *k, int layer) {
    const int *owner = k->owner + (size_t)layer * k->places;
    const uint32_t *used_in = k->used_in + (size_t)layer * k->places;
    const double *heat = k->heat + (size_t)layer * k->experts;
    int best = -1;
    for (int p = 0; p < k->places; p++) {
        if (owner[p] < 0 || k->fetch - used_in[p] < 2) continue;
        if (best < 0 || heat[owner[p]] < heat[owner[best]]) best = p;
    }
    return best;
}

static void keep_drop(ExpertKeep *k, int layer, int place) {
    int *owner = &k->owner[(size_t)layer * k->places + place];
    if (*owner < 0) return;
    k->place_of[(size_t)layer * k->experts + *owner] = -1;
    *owner = -1;
    k->count[layer]--;
}

// A place for an expert that isn't kept yet, which is now its own; -1: not worth one.
static int keep_place(ExpertKeep *k, int layer, int expert) {
    int *owner = k->owner + (size_t)layer * k->places, p = -1;
    if (k->room < 1) return -1;
    if (k->count[layer] < k->room) {
        for (p = 0; p < k->places && owner[p] >= 0; p++) ;
        if (p == k->places) return -1;
    } else {
        const double *heat = k->heat + (size_t)layer * k->experts;
        p = keep_coldest(k, layer);
        if (p < 0 || heat[owner[p]] >= heat[expert]) return -1;
        keep_drop(k, layer, p);
    }
    owner[p] = expert;
    k->used_in[(size_t)layer * k->places + p] = k->fetch;
    k->place_of[(size_t)layer * k->experts + expert] = p;
    k->count[layer]++;
    return p;
}
#endif
