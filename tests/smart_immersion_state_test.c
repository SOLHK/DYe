#include <assert.h>
#include <stdio.h>
#include "../src/Features/SmartClean/DKImmersionState.h"

int main(void) {
    assert(DKImmersionPageIsSelected(true, false, true, true, false));   // selected before isDisplaying
    assert(!DKImmersionPageIsSelected(true, false, true, false, true)); // recycled neighbor still displaying
    assert(!DKImmersionPageIsSelected(true, false, true, false, false));
    assert(!DKImmersionPageIsSelected(false, false, true, true, true));
    assert(!DKImmersionPageIsSelected(true, true, true, true, true));
    assert(DKImmersionPageIsSelected(true, false, false, false, true)); // detail owner without a root table
    DKImmersionState state = {0};
    assert(state.phase == DKCleanNative);
    DKImmersionRequest(&state, DKCleanLightweight);
    assert(state.phase == DKCleanLightweight && !state.pending);
    DKImmersionRequest(&state, DKCleanTransitioning);
    assert(state.phase == DKCleanTransitioning && !state.pending);

    DKImmersionRequest(&state, DKCleanImmersive);
    uint64_t first = state.generation;
    assert(state.pending && state.phase == DKCleanTemporarilyRevealed);
    DKImmersionRequest(&state, DKCleanImmersive);
    assert(first == state.generation);
    assert(DKImmersionFinishIdle(&state, first));
    assert(state.phase == DKCleanImmersive && !state.pending);
    assert(!DKImmersionFinishIdle(&state, first));

    // Release, retouch, long press / pause, resume and repeated taps.
    for (unsigned tap = 0; tap < 100; ++tap) {
        DKImmersionRequest(&state, DKCleanTemporarilyRevealed);
        assert(!state.pending && state.phase == DKCleanTemporarilyRevealed);
        DKImmersionRequest(&state, DKCleanImmersive);
        uint64_t interrupted = state.generation;
        DKImmersionRequest(&state, DKCleanTemporarilyRevealed);
        assert(!DKImmersionFinishIdle(&state, interrupted));
        DKImmersionRequest(&state, DKCleanImmersive);
        assert(!DKImmersionFinishIdle(&state, interrupted));
        assert(DKImmersionFinishIdle(&state, state.generation));
    }

    // Up/down reuse and leaving or changing modes while a timer is pending.
    const DKCleanPhase interruptions[] = {DKCleanTransitioning, DKCleanTransitioning,
        DKCleanNative, DKCleanLightweight, DKCleanCustom, DKCleanTransitioning};
    for (unsigned i = 0; i < sizeof interruptions / sizeof *interruptions; ++i) {
        DKImmersionRequest(&state, DKCleanTemporarilyRevealed);
        DKImmersionRequest(&state, DKCleanImmersive);
        uint64_t oldWork = state.generation;
        DKImmersionRequest(&state, interruptions[i]);
        assert(!state.pending && state.phase == interruptions[i]);
        assert(!DKImmersionFinishIdle(&state, oldWork));
        DKImmersionRequest(&state, DKCleanImmersive);
        assert(!DKImmersionFinishIdle(&state, oldWork));
        assert(DKImmersionFinishIdle(&state, state.generation));
    }
    puts("Immersion state, repeated taps and stale deadline checks passed");
    return 0;
}
