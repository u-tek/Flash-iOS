// cc -O2 -Wall -Wextra -o /tmp/keep tools/tests/expert_keep_test.c -lm && /tmp/keep
#include <stdio.h>
#include "../../metal_infer/expert_keep.h"

static int failed;
#define CHECK(x) do { if (!(x)) { printf("FAILED line %d: %s\n", __LINE__, #x); failed = 1; } } while (0)

static void sane(const ExpertKeep *k) {
    for (int l = 0; l < k->layers; l++) {
        int n = 0;
        for (int p = 0; p < k->places; p++) {
            int e = k->owner[l * k->places + p];
            if (e < 0) continue;
            n++;
            CHECK(k->place_of[l * k->experts + e] == p);
        }
        CHECK(n == k->count[l]);
        for (int e = 0; e < k->experts; e++) {
            int p = k->place_of[l * k->experts + e];
            CHECK(p < 0 || k->owner[l * k->places + p] == e);
        }
    }
}

static uint64_t seed = 88172645463325252ull;
static double rnd(void) { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return (seed >> 11) * 0x1p-53; }

// 8 different experts; the lower the number after shifting, the likelier
static void pick(int *out, int layer, int topic) {
    for (int n = 0; n < 8; ) {
        int e = ((int)(256 * pow(rnd(), 2.5)) + layer * 37 + topic * 91) % 256, seen = 0;
        for (int i = 0; i < n; i++) seen |= out[i] == e;
        if (!seen) out[n++] = e;
    }
}

int main(void) {
    ExpertKeep k;
    CHECK(!keep_init(&k, 40, 256, 0));
    CHECK(keep_init(&k, 2, 16, 4));
    CHECK(keep_place(&k, 0, 3) == -1);          // no room yet
    k.room = 2;
    keep_used(&k, 0, 3, 1);
    int a = keep_place(&k, 0, 3);
    CHECK(a >= 0 && keep_find(&k, 0, 3) == a && keep_find(&k, 1, 3) == -1);
    keep_used(&k, 0, 4, 5);
    int b = keep_place(&k, 0, 4);
    CHECK(b >= 0 && b != a);
    keep_used(&k, 0, 5, 3);
    CHECK(keep_place(&k, 0, 5) == -1);          // both are of this fetch
    keep_next_fetch(&k);
    CHECK(keep_place(&k, 0, 5) == -1);          // and may still be in use
    keep_next_fetch(&k);
    CHECK(keep_place(&k, 0, 5) == a);           // the coldest goes
    CHECK(keep_find(&k, 0, 3) == -1 && keep_find(&k, 0, 4) == b);
    keep_next_fetch(&k); keep_next_fetch(&k);
    keep_used(&k, 0, 6, 1);
    CHECK(keep_place(&k, 0, 6) == -1);          // colder than what's there
    keep_tokens(&k, 128 * 3);
    keep_used(&k, 0, 6, 1);                     // uses of long ago count for little
    CHECK(keep_place(&k, 0, 6) >= 0);
    sane(&k);
    keep_drop(&k, 0, keep_find(&k, 0, 6));
    CHECK(keep_find(&k, 0, 6) == -1 && k.count[0] == 1);
    keep_tokens(&k, 200000);                    // far past what a double holds without starting over
    keep_used(&k, 0, 7, 1);
    CHECK(isfinite(k.step) && isfinite(k.heat[7]) && k.heat[7] > k.heat[4]);
    sane(&k);
    keep_free(&k);

    // a prompt of 4 x 512 tokens and 1000 words, then another subject
    CHECK(keep_init(&k, 40, 256, 42));
    k.room = 42;
    long found = 0, asked = 0, late = 0, late_asked = 0;
    for (int batch = 0; batch < 4; batch++) {
        for (int l = 0; l < 40; l++) {
            int uses[256] = {0}, e[8];
            for (int t = 0; t < 512; t++) { pick(e, l, 0); for (int i = 0; i < 8; i++) { uses[e[i]]++; keep_used(&k, l, e[i], pow(k.grow, t)); } }
            int n = 0;
            for (int x = 0; x < 256; x++) if (uses[x]) { if (n++ % 8 == 0) keep_next_fetch(&k); if (keep_find(&k, l, x) < 0) keep_place(&k, l, x); }
        }
        keep_tokens(&k, 512);
        sane(&k);
    }
    for (int t = 0; t < 1600; t++) {
        keep_tokens(&k, 1);
        for (int l = 0; l < 40; l++) {
            int e[8];
            pick(e, l, t >= 1000);
            keep_next_fetch(&k);
            for (int i = 0; i < 8; i++) keep_used(&k, l, e[i], 1);
            for (int i = 0; i < 8; i++) {
                int hit = keep_find(&k, l, e[i]) >= 0;
                if (!hit) keep_place(&k, l, e[i]);
                if (t < 1000) { asked++; found += hit; }
                if (t >= 1300) { late_asked++; late += hit; }
            }
        }
    }
    sane(&k);
    // the 42 likeliest of these made-up picks are about half of them
    double most = pow(42 / 256.0, 1 / 2.5);
    printf("in memory: %.0f%% of a text, %.0f%% after a change of subject (best possible about %.0f%%)\n",
           100.0 * found / asked, 100.0 * late / late_asked, 100 * most);
    CHECK((double)found / asked > most * 0.8 && (double)late / late_asked > most * 0.8);
    keep_free(&k);
    puts(failed ? "FAILED" : "ok");
    return failed;
}
