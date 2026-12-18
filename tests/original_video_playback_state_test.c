#include <assert.h>
#include <stdio.h>
#include "../src/Shared/DKAwemeMedia.h"
#include "../src/Features/VideoQuality/DKVideoQualityPlaybackState.h"

static DKPlaybackResolutionState pending(double now) {
    DKPlaybackResolutionState state = {1, 1, 1, 0, 0, now, 10};
    return state;
}

int main(void) {
    assert(DKAwemeIsAlbum(68, 0)); // images may load after the music model
    assert(DKAwemeIsAlbum(68, 6));
    assert(DKAwemeIsAlbum(0, 6));
    assert(!DKAwemeIsAlbum(0, 0));
    assert(!DKAwemeIsAlbum(51, 0));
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

    DKPlaybackDASHFloor dash = {{3840LL * 2160, 20000000, 1, 1, 60, 0, 0, 1, 0}, 2160};
    DKPlaybackDASHFloor mp4 = {{1920LL * 1080, 24000000, 0, 1, 30, 0, 0, 0, 0}, 1080};
    assert(DKPlaybackDASHNeedsNative(dash, mp4)); // 4K/60 DASH cannot become 1080/30 MP4.
    mp4.metric.area = 3840LL * 2160; mp4.shortSideFloor = 2160;
    assert(DKPlaybackDASHNeedsNative(dash, mp4)); // Resolution alone cannot replace 60 fps with 30.
    mp4.metric.fps = 60;
    assert(!DKPlaybackDASHNeedsNative(dash, mp4)); // A verified complete 4K/60 stream can replace it.
    mp4.metric.isDashOnly = 1;
    assert(DKPlaybackDASHNeedsNative(dash, mp4)); // A DASH gear cannot masquerade as the complete replacement.
    mp4.metric.isDashOnly = 0;
    mp4.metric.bitrate = dash.metric.bitrate - 1;
    assert(DKPlaybackDASHNeedsNative(dash, mp4));
    mp4.metric.bitrate = dash.metric.bitrate * 99 / 100;
    assert(DKPlaybackDASHNeedsNative(dash, mp4));
    mp4.metric.bitrate = dash.metric.bitrate;
    assert(!DKPlaybackDASHNeedsNative(dash, mp4));
    mp4.metric.bitrate = 12000000;
    assert(DKPlaybackDASHNeedsNative(dash, mp4)); // Equal-resolution bitrate regression.
    mp4.metric.bitrate = 24000000;
    dash.metric.isHDR = 1;
    assert(DKPlaybackDASHNeedsNative(dash, mp4));
    mp4.metric.isHDR = 1;
    assert(!DKPlaybackDASHNeedsNative(dash, mp4));

    // Raw-only DASH declares only a 4K gear-name lower bound: do not fabricate full
    // dimensions, but that lower bound still conclusively rejects a measured 1080 stream.
    dash.metric.area = 2160LL * 2160; dash.metric.hasValidURL = 0; dash.metric.isHDR = 0;
    mp4.metric.area = 1920LL * 1080; mp4.shortSideFloor = 1080; mp4.metric.isHDR = 0;
    assert(DKPlaybackDASHNeedsNative(dash, mp4));
    dash.metric.area = 1440LL * 1440; dash.shortSideFloor = 1440;
    assert(DKPlaybackDASHNeedsNative(dash, mp4)); // Same area as 1080 portrait is still a 1440 short-side floor.
    dash.metric.fps = 0;
    assert(DKPlaybackDASHNeedsNative(dash, mp4)); // Missing evidence cannot authorize suppressing native DASH.
    dash.metric.isDashOnly = 0;
    assert(!DKPlaybackDASHNeedsNative(dash, mp4)); // This guard affects DASH floors only.

    puts("PASS playback lifecycle and DASH floor: policy/cache/backoff, 4K/60/HDR/bitrate, raw gear-name bounds");
    return 0;
}
