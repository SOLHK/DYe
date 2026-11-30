#include <assert.h>
#include <stdio.h>
#include "../src/Features/VideoQuality/DKVideoQualityPlaybackState.h"

static DKPlaybackResolutionState pending(double now) {
    DKPlaybackResolutionState state = {1, 1, 1, 0, 0, now, 10};
    return state;
}

int main(void) {
    // NWPathMonitor starts unknown. A finished Wi-Fi denial must immediately reopen
    // when the first path update authorizes original-quality networking.
    DKPlaybackResolutionState state = {1, 0, 0, 1, 0, 100, 10};
    assert(DKPlaybackResolutionCanReuse(state, 0, 0, 100));
    assert(!DKPlaybackResolutionCanReuse(state, 1, 0, 100.01));
    assert(!DKPlaybackResolutionCanReuse(state, 1, 0, 100000));

    // Repeated getters coalesce while the same policy/request is active. A policy
    // change still invalidates the consumer immediately instead of waiting for completion.
    state = pending(101);
    for (unsigned int index = 0; index < 1000; index++) {
        assert(DKPlaybackResolutionCanReuse(state, 1, 0, 101 + index * .001));
    }
    assert(!DKPlaybackResolutionCanReuse(state, 0, 0, 101.5));

    // Successful resolution is reusable only as long as the signed-stream cache is live.
    state.inFlight = 0;
    state.finished = 1;
    state.approved = 1;
    state.finishedAt = 102;
    assert(DKPlaybackResolutionCanReuse(state, 1, 1, 103));
    assert(!DKPlaybackResolutionCanReuse(state, 1, 0, 103)); // Explicit cache invalidation.
    assert(!DKPlaybackResolutionCanReuse(state, 1, 0, 193)); // Normal 90-second expiry.

    // Negative resolution has a finite backoff, including a rejected stream.
    state.approved = 0;
    state.finishedAt = 200;
    state.retryDelay = 10;
    assert(DKPlaybackResolutionCanReuse(state, 1, 0, 209.999));
    assert(!DKPlaybackResolutionCanReuse(state, 1, 0, 210));
    assert(!DKPlaybackResolutionCanReuse(state, 1, 0, 500));

    // A 30-second prefetch lease timing out must neither spin hot getters nor become
    // a permanent failure. Retry after a short three-second backoff.
    state.finishedAt = 300;
    state.retryDelay = 3;
    for (unsigned int index = 0; index < 1000; index++) {
        assert(DKPlaybackResolutionCanReuse(state, 1, 0, 300 + index * .002));
    }
    assert(!DKPlaybackResolutionCanReuse(state, 1, 0, 303));
    assert(!DKPlaybackResolutionCanReuse(state, 0, 0, 300.1));

    // Share/identity replacement creates an uninitialized state. Invalid timestamps
    // and a backward clock cannot freeze a model behind an infinite retry deadline.
    state.initialized = 0;
    assert(!DKPlaybackResolutionCanReuse(state, 1, 0, 301));
    state.initialized = 1;
    assert(!DKPlaybackResolutionCanReuse(state, 1, 0, 299));
    assert(!DKPlaybackResolutionCanReuse(state, 1, 0, NAN));
    state.finishedAt = NAN;
    assert(!DKPlaybackResolutionCanReuse(state, 1, 0, 301));
    state.finishedAt = 300;
    state.retryDelay = INFINITY;
    assert(!DKPlaybackResolutionCanReuse(state, 1, 0, 301));
    state.retryDelay = 0;
    assert(!DKPlaybackResolutionCanReuse(state, 1, 0, 300));

    puts("PASS playback lifecycle: Wi-Fi warmup, policy transition, in-flight deduplication, cache expiry, finite failure/lease backoff");
    return 0;
}
