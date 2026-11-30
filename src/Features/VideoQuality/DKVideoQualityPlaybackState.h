// Playback resolver lifecycle. This policy never changes an already published playback bundle.
#ifndef DKVideoQualityPlaybackState_h
#define DKVideoQualityPlaybackState_h

#include <math.h>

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

#endif
