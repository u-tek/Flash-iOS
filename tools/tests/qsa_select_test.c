// cc -O1 -g -fsanitize=address,undefined -Wall -Wextra -Werror -I metal_infer tools/tests/qsa_select_test.c -o t && ./t
#include <stdio.h>
#include "qsa_select.h"

typedef struct { float s; int g; } Pair;
static int by_score(const void *a, const void *b) {
    const Pair *x = a, *y = b;
    if (x->s != y->s) return x->s < y->s ? 1 : -1;
    return x->g - y->g;
}

int main(void) {
    enum { MAXG = 9000 };
    static float score[MAXG], tmp[MAXG];
    static Pair pr[MAXG];
    static char want[MAXG];
    static uint32_t out[4 * MAXG + 4];
    int bad = 0, cases = 0;
    srand(3);
    for (int t = 0; t < 4000; t++) {
        int group = 1 + rand() % 6, k = 1 + rand() % (t % 50 ? 40 : 512);
        int groups = k + 1 + rand() % (t % 50 ? 200 : 8000), n = groups * group + rand() % group;
        int kind = rand() % 4;               // spread out, many zeros, few distinct values, sorted
        for (int g = 0; g < groups; g++) {
            float r = (float)rand() / (float)RAND_MAX;
            score[g] = kind == 0 ? r : kind == 1 ? (r < 0.7f ? 0 : r) : kind == 2 ? (float)(rand() % 3) : (float)g;
            pr[g] = (Pair){ score[g], g };
            want[g] = 0;
        }
        qsort(pr, (size_t)groups, sizeof(Pair), by_score);
        for (int i = 0; i < k; i++) want[pr[i].g] = 1;
        int m = qsa_pick(score, tmp, n, group, k * group + 0, out), i = 0, ok = m == k * group + n % group;
        for (int g = 0; g < groups && ok; g++)
            for (int j = 0; j < group && want[g]; j++) ok &= out[i++] == (uint32_t)(g * group + j);
        for (int p = groups * group; p < n && ok; p++) ok &= out[i++] == (uint32_t)p;
        cases++;
        if (!ok && bad++ < 5) printf("case %d: groups %d, k %d, group %d, kind %d\n", t, groups, k, group, kind);
    }
    printf("%d cases, %d wrong\n", cases, bad);
    return bad != 0;
}
