// Qwen4 sparse attention: choosing the groups of tokens a query attends to.
// Plain C, tested on its own by tools/tests/qsa_select_test.c.
#ifndef QSA_SELECT_H
#define QSA_SELECT_H
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

// The k-th largest of v[0..n), 1 <= k <= n. Reorders v. Equal values (many groups score
// exactly 0) are split off together, so they can't make it slow.
static float qsa_kth_largest(float *v, int n, int k) {
    int lo = 0, hi = n;                      // the answer is in v[lo..hi)
    for (;;) {
        float a = v[lo], b = v[lo + (hi - lo) / 2], c = v[hi - 1];
        float p = a > b ? (b > c ? b : (a > c ? c : a)) : (a > c ? a : (b > c ? c : b));
        int i = lo, gt = lo, lt = hi;        // [lo,gt) > p, [gt,i) == p, [lt,hi) < p
        while (i < lt) {
            float x = v[i];
            if (x > p) { v[i++] = v[gt]; v[gt++] = x; }
            else if (x < p) { v[i] = v[--lt]; v[lt] = x; }
            else i++;
        }
        if (k <= gt) hi = gt;
        else if (k <= lt) return p;
        else lo = lt;
    }
}

// The positions attended to, ascending: the tokens of the `budget / group` best groups (the
// earlier one where scores are equal), then those of the unfinished group. n = tokens so far;
// score has one value per complete group; tmp has room for as many. Returns how many.
static int qsa_pick(const float *score, float *tmp, int n, int group, int budget, uint32_t *out) {
    int groups = n / group, k = budget / group, m = 0;
    memcpy(tmp, score, (size_t)groups * sizeof(float));
    float cut = qsa_kth_largest(tmp, groups, k);
    int equal = k;                           // places left for groups that score exactly `cut`
    for (int g = 0; g < groups; g++) equal -= score[g] > cut;
    for (int g = 0; g < groups; g++) {
        if (!(score[g] > cut) && !(score[g] == cut && equal-- > 0)) continue;
        for (int j = 0; j < group; j++) out[m++] = (uint32_t)(g * group + j);
    }
    for (int p = groups * group; p < n; p++) out[m++] = (uint32_t)p;
    return m;
}
#endif
