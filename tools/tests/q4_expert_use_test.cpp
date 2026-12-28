// g++ -std=gnu++17 -O2 -Wall -Wextra -o /tmp/use tools/tests/q4_expert_use_test.cpp && /tmp/use
// The counts the Fast engine keeps of its experts: only words that are kept, only while asked.
#include "../../FlashMoE-iOS/ForgeEngine/Sources/ForgeCore/q4_expert_use.h"
#include <cassert>
#include <cstdio>
#include <vector>

static Q4ExpertUse use;

// One step of t words: word i of layer l picks the experts i*8 + l ... +7.
static void step(int t) {
    std::vector<int32_t> ids((size_t)t * Q4ExpertUse::PICKS);
    for (int l = 0; l <= Q4ExpertUse::LAYERS; l++) {   // the last is the guesser's, which isn't counted
        for (int i = 0; i < t * Q4ExpertUse::PICKS; i++) ids[i] = (i + l) % Q4ExpertUse::EXPERTS;
        use.note(l, ids.data(), t);
    }
}

int main() {
    const int all = Q4ExpertUse::LAYERS * Q4ExpertUse::EXPERTS;
    std::vector<uint32_t> out(all, 7);

    // not asked: nothing
    step(4); use.commit(4);
    assert(use.copy(out.data(), all) == 0);
    for (uint32_t n : out) assert(n == 0);

    // six worked out, two kept
    use.start();
    step(6); use.commit(2);
    assert(use.copy(out.data(), all) == 2);
    for (int l = 0; l < Q4ExpertUse::LAYERS; l++) {
        uint32_t sum = 0;
        for (int e = 0; e < Q4ExpertUse::EXPERTS; e++) {
            const uint32_t n = out[l * Q4ExpertUse::EXPERTS + e];
            assert(n == (e >= l && e < l + 16 ? 1u : 0u));
            sum += n;
        }
        assert(sum == 16);
    }

    // a step counts once, more than there are can't be kept, and a longer batch is no step
    use.commit(3);
    step(1); use.commit(5);
    step(13); use.commit(13);
    step(12); use.commit(12);
    assert(use.copy(out.data(), all) == 15);

    // done again before it was kept: the last time counts
    step(3); step(2); use.commit(3);
    assert(use.copy(out.data(), all) == 17);

    // numbers that are no experts
    int32_t odd[8] = {-1, 256, 1 << 30, 5, 5, 5, 5, 5};
    use.start();
    use.note(0, odd, 1); use.commit(1);
    assert(use.copy(out.data(), all) == 1 && out[5] == 5);

    // stopped: what was counted stays
    use.stop();
    step(4); use.commit(4);
    assert(use.copy(out.data(), all) == 1);
    assert(use.copy(out.data(), all - 1) == 0 && use.copy(nullptr, all) == 0);
    puts("ok");
}
