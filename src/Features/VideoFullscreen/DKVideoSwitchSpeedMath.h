#pragma once
#include <math.h>

// Custom vertical video page-switch transition kinematics:
// - Range: 0 centiseconds (0.00s instant switch) .. 300 centiseconds (3.00s ultra-slow transition),
//   adjustable in 1-centisecond (0.01s) increments; default when enabled = 45 (0.45s).
// - C2-continuous velocity-matched quintic Hermite curve on normalized time u in [0, 1]:
//     p(u)  = s0*u + (10 - 6*s0)*u^3 + (-15 + 8*s0)*u^4 + (6 - 3*s0)*u^5
//     p'(u) = (1 - u)^2 * [ s0*(1 + 2*u) + 15*(2 - s0)*u^2 ]
//   Because (1 - u)^2 >= 0 and the bracket is strictly >= 0 on u in [0, 1] for all s0 in [0.0, 2.45],
//   p(u) is guaranteed strictly monotonic (ZERO overshoot / bounce), matches finger release velocity at u = 0,
//   and lands with both zero velocity p'(1) = 0 and zero acceleration p''(1) = 0 at u = 1.

#define DK_VIDEO_SWITCH_MIN_CS      0L
#define DK_VIDEO_SWITCH_MAX_CS      300L
#define DK_VIDEO_SWITCH_DEFAULT_CS  45L

static inline long DKVideoSwitchClampCentiseconds(long cs) {
    if (cs < DK_VIDEO_SWITCH_MIN_CS) return DK_VIDEO_SWITCH_MIN_CS;
    if (cs > DK_VIDEO_SWITCH_MAX_CS) return DK_VIDEO_SWITCH_MAX_CS;
    return cs;
}

static inline double DKVideoSwitchSecondsFromCentiseconds(long cs) {
    return (double)DKVideoSwitchClampCentiseconds(cs) * 0.01;
}

static inline long DKVideoSwitchCentisecondsFromSeconds(double seconds) {
    if (!isfinite(seconds) || seconds <= 0.0) return 0L;
    if (seconds >= 3.0) return 300L;
    long rounded = (long)llround(seconds * 100.0);
    return DKVideoSwitchClampCentiseconds(rounded);
}

// Start from the row at touch-down, even if the released viewport already straddles two rows.
static inline long DKVideoSwitchReleaseRow(long origin, long count, double travel,
                                            double proposedTravel, double velocity, double rowHeight) {
    long step = 0;
    if (fabs(velocity) > 260.0) step = velocity > 0.0 ? 1 : -1;
    else if (fabs(travel) >= rowHeight * 0.24) step = travel > 0.0 ? 1 : -1;
    else if (fabs(proposedTravel) >= rowHeight * 0.5) step = proposedTravel > 0.0 ? 1 : -1;
    long row = origin + step;
    return row < 0 ? 0 : (row >= count ? count - 1 : row);
}

static inline double DKVideoSwitchEffectiveDuration(double configuredSeconds,
                                                    double remainingDistance,
                                                    double pageHeight) {
    (void)pageHeight;
    if (!isfinite(configuredSeconds) || configuredSeconds <= 0.0001) return 0.0;
    if (!isfinite(remainingDistance) || fabs(remainingDistance) <= 0.5) return 0.0;
    return fmin(3.0, fmax(0.01, configuredSeconds));
}

// The configured time is for a full page. A release already partway
// through the page only animates the distance the finger has left.
static inline double DKVideoSwitchReleaseDuration(double configuredSeconds,
                                                  double remainingDistance,
                                                  double pageHeight) {
    double duration = DKVideoSwitchEffectiveDuration(configuredSeconds, remainingDistance, pageHeight);
    if (duration == 0.0 || !isfinite(pageHeight) || pageHeight <= 0.0) return duration;
    double fraction = fmin(1.0, fabs(remainingDistance) / pageHeight);
    return fmin(duration, fmax(0.01, duration * fraction));
}

static inline double DKVideoSwitchInitialNormalizedSlope(double offsetVelPtsPerSec,
                                                         double deltaY,
                                                         double effectiveDuration,
                                                         int isGestureRelease) {
    if (!isGestureRelease) {
        // Programmatic scroll (e.g. auto-play next video): pure symmetric C2 quintic S-curve (p'(0) = 0, p'(1) = 0).
        return 0.0;
    }
    if (!isfinite(deltaY) || fabs(deltaY) <= 0.5 || !isfinite(effectiveDuration) || effectiveDuration <= 0.0001) {
        return 1.0;
    }
    double alignedVel = (deltaY > 0.0) ? offsetVelPtsPerSec : -offsetVelPtsPerSec;
    if (!isfinite(alignedVel) || alignedVel < 0.0) alignedVel = 0.0;

    // On slow custom durations (0.6s..3.0s), cap initial normalized slope gently so a fast thumb flick
    // smoothly decelerates across the full transition curve instead of front-loading 85% in the first 0.2s.
    double maxSlope = 1.45 + 0.95 / (1.0 + (effectiveDuration / 0.55) * (effectiveDuration / 0.55));
    double minSlope = (effectiveDuration >= 0.45) ? 0.62 : 0.85;
    double rawSlope = (alignedVel * effectiveDuration) / fabs(deltaY);
    if (rawSlope < minSlope) return minSlope;
    if (rawSlope > maxSlope) return maxSlope;
    return rawSlope;
}

static inline double DKVideoSwitchInterpolateProgress(double normalizedTimeU, double initialSlopeS0) {
    if (!isfinite(normalizedTimeU) || normalizedTimeU <= 0.0) return 0.0;
    if (normalizedTimeU >= 1.0) return 1.0;
    double u = normalizedTimeU;
    double s0 = isfinite(initialSlopeS0) ? initialSlopeS0 : 1.0;
    if (s0 < 0.0) s0 = 0.0;
    if (s0 > 2.45) s0 = 2.45;
    double u2 = u * u;
    double u3 = u2 * u;
    double u4 = u3 * u;
    double u5 = u4 * u;
    double p = s0 * u + (10.0 - 6.0 * s0) * u3 + (-15.0 + 8.0 * s0) * u4 + (6.0 - 3.0 * s0) * u5;
    if (p <= 0.0) return 0.0;
    if (p >= 1.0) return 1.0;
    return p;
}

// Subtle depth-focus breathing scale (1.000 -> 1.0 - maxDrop -> 1.000) accompanying slow custom transitions
// so multi-hundred-millisecond / multi-second transitions feel fluid and dimensional rather than rigid flat pans.
static inline double DKVideoSwitchTransitionMediaScale(double cellDeltaFromViewportTop,
                                                       double pageHeight,
                                                       double configuredSeconds) {
    if (!isfinite(cellDeltaFromViewportTop) || !isfinite(pageHeight) || pageHeight <= 100.0) return 1.0;
    if (!isfinite(configuredSeconds) || configuredSeconds <= 0.02) return 1.0;
    double frac = fabs(cellDeltaFromViewportTop) / pageHeight;
    if (frac <= 0.001 || frac >= 0.999) return 1.0;
    // Scale drop gently increases up to 3.6% on slower transitions (>= 0.45s) for silky visual continuity.
    double durBlend = configuredSeconds / (configuredSeconds + 0.30);
    double maxDrop = 0.016 + 0.022 * durBlend;
    // Smooth sine arch peaking at mid-transition (frac = 0.5) and vanishing cleanly to 0 at both endpoints (0 & 1).
    double arch = sin(3.14159265358979323846 * frac);
    return 1.0 - maxDrop * arch;
}
