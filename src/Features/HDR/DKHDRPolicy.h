#pragma once
#include <math.h>

typedef enum {
    DKHDRActions,
    DKHDRCounts,
    DKHDRInfo,
    DKHDRFollow,
    DKHDRProgress,
    DKHDRTop,
    DKHDRDockIcons,
    DKHDRDockText,
    DKHDRCount
} DKHDRRole;

static inline int DKHDRSampleBufferActive(int ready, int rendering, int requiresFlush) {
    return ready && rendering && !requiresFlush;
}

static inline int DKHDRSampleBufferUsable(int statusNotFailed, int requiresFlush) {
    return statusNotFailed && !requiresFlush;
}

// IEC 61966-2-1 sRGB -> linear light transfer function (pure C11, for Extended Linear sRGB CGColor math).
static inline double DKHDRLinearFromSRGB(double c) {
    if (!isfinite(c) || c <= 0.0) return 0.0;
    if (c >= 1.0) return 1.0;
    return (c <= 0.04045) ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4);
}

// The current HDR video, its active output, and the display must agree.
static inline double DKHDRAutoExposure(int enabled, int visible, int playingHDR, int renderingEDR, double headroom) {
    if (!enabled || !visible || !playingHDR || !renderingEDR || !isfinite(headroom) || headroom <= 1.0) return 1.0;
    return fmin(1.8, 1.0 + 0.65 * (headroom - 1.0));
}

// On iOS 26 AVSampleBufferDisplayLayer / Metal HDR playback, screen.currentEDRHeadroom often stays
// at 1.0 until UIKit/CA layers actually request CADynamicRangeHigh + linearExposure > 1.0.
// Using potentialEDRHeadroom to safely bootstrap (ONLY when playingHDR && renderingEDR are confirmed)
// breaks the chicken-and-egg deadlock while keeping SDR videos and SDR displays strictly at 1.0.
static inline double DKHDRAutoExposureWithPotential(int enabled, int visible, int playingHDR, int renderingEDR,
                                                    double currentHeadroom, double potentialHeadroom) {
    if (!enabled || !visible || !playingHDR || !renderingEDR) return 1.0;
    double cur = (isfinite(currentHeadroom) && currentHeadroom > 1.0) ? currentHeadroom : 1.0;
    double pot = (isfinite(potentialHeadroom) && potentialHeadroom > 1.0) ? potentialHeadroom : 1.0;
    double cap = fmax(cur, pot);
    if (cap <= 1.05) return 1.0;
    // Bootstrap floor scales gently with potentialEDRHeadroom (capped at 1.65),
    // while active currentEDRHeadroom scales adaptively up to 2.4 without ever dipping during EDR ramp-up.
    double bootstrap = fmin(1.65, 1.0 + 0.35 * (pot - 1.0));
    double adaptive = 1.0 + 0.70 * (cur - 1.0);
    double target = fmax(bootstrap, adaptive);
    return fmin(fmin(2.4, cap), target);
}

static inline int DKHDREnabledForRole(unsigned mask, DKHDRRole role) {
    return (unsigned)role < DKHDRCount && (mask & (1u << role)) != 0;
}
