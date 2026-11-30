// Playback resolver lifecycle. This policy never changes an already published playback bundle.
#ifndef DKVideoQualityPlaybackState_h
#define DKVideoQualityPlaybackState_h

#include <math.h>
#include "DKVideoQualityLogic.h"

typedef struct {
    int initialized;
    int policyAllowed;
    int inFlight;
    int finished;
    int approved;
    double finishedAt;
    double retryDelay;
} DKPlaybackResolutionState;

// Reuse only evidence still valid under the CURRENT network/share policy. A denied policy
// can remain idle indefinitely; successful results need a live service cache; failures have
// a finite backoff. Network monitor warmup and a backwards wall clock must not latch failure.
static inline int DKPlaybackResolutionCanReuse(DKPlaybackResolutionState state,
                                                int currentPolicyAllowed,
                                                int verifiedCacheValid,
                                                double now) {
    if (!state.initialized || state.policyAllowed != currentPolicyAllowed) return 0;
    if (!currentPolicyAllowed) return 1;
    if (state.inFlight) return 1;
    if (state.approved) return verifiedCacheValid ? 1 : 0;
    if (!state.finished || !isfinite(now) || !isfinite(state.finishedAt) ||
        !isfinite(state.retryDelay) || state.retryDelay <= 0 || now < state.finishedAt) return 0;
    return now - state.finishedAt < state.retryDelay;
}

// A native DASH entry can obtain its audio/manifest elsewhere in the native pipeline.
// It remains a quality floor even when its per-gear address is video-only or absent.
typedef struct {
    DKVideoGearMetric metric;
    long long shortSideFloor; // actual short side, or only the declared gear-name lower bound
} DKPlaybackDASHFloor;

// True means a complete replacement is NOT proven to preserve this native DASH floor.
// Container preference must never turn 4K/60/HDR into a lower MP4 selection. No codec
// efficiency multiplier is invented; equal-resolution bitrate loss is protected too.
static inline int DKPlaybackDASHNeedsNative(DKPlaybackDASHFloor dash,
                                             DKPlaybackDASHFloor complete) {
    if (!dash.metric.isDashOnly) return 0;
    if (!complete.metric.hasValidURL || complete.metric.isDashOnly) return 1;
    if (dash.metric.area <= 0 || complete.metric.area <= 0 || dash.metric.fps <= 0 ||
        complete.metric.fps <= 0 || dash.metric.bitrate <= 0 || complete.metric.bitrate <= 0) return 1;
    if (dash.shortSideFloor > 0 &&
        (complete.shortSideFloor <= 0 || complete.shortSideFloor < dash.shortSideFloor)) return 1;
    if (complete.metric.area < dash.metric.area) return 1;
    // Integer native model fields may round 59.94/60; a real 60 -> 50/30 drop is rejected.
    if (complete.metric.fps + 1 < dash.metric.fps) return 1;
    if (dash.metric.isHDR && !complete.metric.isHDR) return 1;
    int sameResolution = dash.metric.area == complete.metric.area ||
        (dash.shortSideFloor > 0 && dash.shortSideFloor == complete.shortSideFloor);
    if (sameResolution && (double)complete.metric.bitrate < (double)dash.metric.bitrate * 0.98) return 1;
    return 0;
}

#endif
