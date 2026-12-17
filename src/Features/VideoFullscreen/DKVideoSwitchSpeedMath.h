#pragma once
#include <math.h>

// Custom vertical video page-switch transition kinematics:
// - Range: 0 centiseconds (0.00s instant switch) .. 300 centiseconds (3.00s ultra-slow transition),
//   adjustable in 1-centisecond (0.01s) increments; default when enabled = 45 (0.45s).
// - Gesture releases use a monotonic-decelerating cubic curve on normalized time u in [0, 1]
//   with initial normalized slope s0 in [1.50, 2.55]:
//     p(u)   = 1 - (1 - u)^2 * (1 + (2 - s0)*u)
//     p'(u)  = (1 - u) * [ s0 + 3*(2 - s0)*u ]
//     p''(u) = (6 - 4*s0) - 6*(2 - s0)*u <= 0 for all u in [0, 1] when s0 in [1.50, 3.00]
//   This guarantees ZERO mid-air acceleration after finger lift, ZERO overshoot, exact p'(1) = 0 rest,
//   and visibly uniform speed matching the user's configured duration across the whole transition.
// - Programmatic switches (s0 == 0) use the symmetric C2 quintic S-curve 10u^3 - 15u^4 + 6u^5.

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
        return 1.50;
    }
    double alignedVel = (deltaY > 0.0) ? offsetVelPtsPerSec : -offsetVelPtsPerSec;
    if (!isfinite(alignedVel) || alignedVel < 0.0) alignedVel = 0.0;

    // Keep s0 in [1.50, 2.55] so p''(u) <= 0 everywhere (never accelerates mid-air after release),
    // matching brisk finger-release velocity smoothly without sudden braking at lift-off while slower
    // durations gently settle near 1.50..1.65 so the slow glide stays evenly distributed across the viewport.
    double maxSlope = 1.50 + 1.05 / (1.0 + (effectiveDuration / 0.55) * (effectiveDuration / 0.55));
    double minSlope = 1.50;
    double rawSlope = (alignedVel * effectiveDuration) / fabs(deltaY);
    if (rawSlope < minSlope) return minSlope;
    if (rawSlope > maxSlope) return maxSlope;
    return rawSlope;
}

static inline double DKVideoSwitchInterpolateProgress(double normalizedTimeU, double initialSlopeS0) {
    if (!isfinite(normalizedTimeU) || normalizedTimeU <= 0.0) return 0.0;
    if (normalizedTimeU >= 1.0) return 1.0;
    double u = normalizedTimeU;
    double s0 = isfinite(initialSlopeS0) ? initialSlopeS0 : 1.50;
    if (s0 < 0.0) s0 = 0.0;
    if (s0 > 2.55) s0 = 2.55;
    double p = 0.0;
    if (s0 >= 1.50) {
        // Pure monotonic-decelerating cubic ease-out: p(0)=0, p(1)=1, p'(0)=s0, p'(1)=0, p''(u) <= 0 on [0,1].
        double om = 1.0 - u;
        p = 1.0 - om * om * (1.0 + (2.0 - s0) * u);
    } else {
        double u2 = u * u;
        double u3 = u2 * u;
        double u4 = u3 * u;
        double u5 = u4 * u;
        p = s0 * u + (10.0 - 6.0 * s0) * u3 + (-15.0 + 8.0 * s0) * u4 + (6.0 - 3.0 * s0) * u5;
    }
    if (p <= 0.0) return 0.0;
    if (p >= 1.0) return 1.0;
    return p;
}

// Continuous depth-focus breathing scale (1.000 -> 1.0 - maxDrop -> 1.000) strictly locked to
// live viewport scroll fraction during the transition, vanishing cleanly at both endpoints (0 & 1)
// so interactive depth plays IN-PHASE while sliding rather than popping in late after arrival.
static inline double DKVideoSwitchTransitionMediaScale(double cellDeltaFromViewportTop,
                                                       double pageHeight,
                                                       double configuredSeconds) {
    if (!isfinite(cellDeltaFromViewportTop) || !isfinite(pageHeight) || pageHeight <= 100.0) return 1.0;
    if (!isfinite(configuredSeconds) || configuredSeconds <= 0.02) return 1.0;
    double frac = fabs(cellDeltaFromViewportTop) / pageHeight;
    if (frac <= 0.001 || frac >= 0.999) return 1.0;
    // Scale drop reaches ~4.0% at 0.54s and ~4.5% on slow transitions (1.5s..3.0s) for clear, fluid depth.
    double durBlend = configuredSeconds / (configuredSeconds + 0.30);
    double maxDrop = 0.026 + 0.022 * durBlend;
    // C1-smooth sin^2(pi*frac) arch peaking at mid-transition (frac = 0.5) with zero value AND zero slope at 0 & 1.
    double s = sin(3.14159265358979323846 * frac);
    double arch = s * s;
    return 1.0 - maxDrop * arch;
}
