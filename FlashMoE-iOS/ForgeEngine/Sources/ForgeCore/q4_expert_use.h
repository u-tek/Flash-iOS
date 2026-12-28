// How often each expert was used for the words of a reply. This app's, not ANEMLL's: the
// engine calls it in two places, marked "expert use".
//
// A step works out several words at once and keeps the first few, so a step's choices are put
// aside until it's known how many. Off while a prompt is read, and for whoever doesn't ask:
// then it costs one comparison a layer. On, it copies 40 lists of at most 96 numbers and
// counts up to 3,840 of them a step, some microseconds of the hundred milliseconds one takes.
// Plain C++; tested by tools/tests/q4_expert_use_test.cpp.
#pragma once
#include <cstdint>
#include <cstring>

struct Q4ExpertUse {
    static constexpr int LAYERS = 40, EXPERTS = 256, PICKS = 8, ROWS = 12;

    bool on = false;
    uint32_t words = 0;
    uint32_t count[LAYERS * EXPERTS] = {};
    int32_t picks[LAYERS][ROWS * PICKS];
    int rows[LAYERS] = {};

    void start() {
        words = 0;
        memset(count, 0, sizeof(count));
        memset(rows, 0, sizeof(rows));
        on = true;
    }
    void stop() { on = false; }

    // A layer chose its experts: PICKS for each of the t words of this step.
    void note(int layer, const int32_t *ids, int t) {
        if (!on || layer < 0 || layer >= LAYERS) return;
        rows[layer] = t > 0 && t <= ROWS ? t : 0;
        memcpy(picks[layer], ids, (size_t)rows[layer] * PICKS * sizeof(int32_t));
    }

    // The first `keep` words of the step stay.
    void commit(int keep) {
        if (!on) return;
        int most = 0;
        for (int l = 0; l < LAYERS; l++) {
            const int n = keep < rows[l] ? keep : rows[l];
            for (int i = 0; i < n * PICKS; i++) {
                const int32_t e = picks[l][i];
                if (e >= 0 && e < EXPERTS) count[l * EXPERTS + e]++;
            }
            if (n > most) most = n;
            rows[l] = 0;
        }
        words += (uint32_t)most;
    }

    // Copies the counts, layer after layer. The words they're of, or 0 when there's no room for them.
    int copy(uint32_t *out, int room) const {
        if (!out || room < LAYERS * EXPERTS) return 0;
        memcpy(out, count, sizeof(count));
        return (int)words;
    }
};
