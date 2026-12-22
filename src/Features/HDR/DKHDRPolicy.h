#pragma once
#include <math.h>

typedef enum {
    DKHDRActions, DKHDRCounts, DKHDRInfo, DKHDRFollow, DKHDRProgress, DKHDRTop, DKHDRCount
} DKHDRRole;

static inline int DKHDRSampleBufferActive(int ready, int rendering, int requiresFlush) {
    return ready && rendering && !requiresFlush;
}

// The current HDR video, its active output, and the display must agree.
static inline double DKHDRAutoExposure(int enabled, int visible, int playingHDR, int renderingEDR, double headroom) {
    if (!enabled || !visible || !playingHDR || !renderingEDR || !isfinite(headroom) || headroom <= 1.0) return 1.0;
    return fmin(1.8, 1.0 + 0.65 * (headroom - 1.0));
}

static inline int DKHDREnabledForRole(unsigned mask, DKHDRRole role) {
    return (unsigned)role < DKHDRCount && (mask & (1u << role)) != 0;
}
