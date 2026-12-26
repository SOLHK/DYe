#pragma once
#include <math.h>

// Unified exact Hermite cubic Bezier curve:
//   P0=(0,0), P1=(1/3, s0/3), P2=(2/3, 1), P3=(1,1)
// Because x(s) === s identically, CAMediaTimingFunction(1/3, s0/3, 2/3, 1) on the
// CoreAnimation Render Server matches p(u) = u * (s0 + u * ((3 - 2*s0) + u * (s0 - 2)))
// to machine precision. Strictly monotonic with zero overshoot for all s0 in [0, 3],
// p'(0) = s0, p'(1) = 0; pure deceleration for s0 >= 1.5, smooth catch-up for slow
// lifts (s0 < 1.5), and symmetric smoothstep S-curve (s0 = 0) for programmatic switches.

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

// A canceled drag returning to the same row should settle briskly and smoothly
// without a jarring 30ms snap or an overly sluggish multi-second drift.
static inline double DKVideoSwitchCancelReturnDuration(double configuredSeconds,
                                                       double remainingDistance,
                                                       double pageHeight) {
    double rel = DKVideoSwitchReleaseDuration(configuredSeconds, remainingDistance, pageHeight);
    if (rel <= 0.0001) return 0.0;
    double floorSec = fmin(configuredSeconds, 0.14);
    double ceilSec = fmin(fmax(configuredSeconds, 0.14), 0.24);
    if (rel < floorSec) return floorSec;
    if (rel > ceilSec) return ceilSec;
    return rel;
}

static inline double DKVideoSwitchInitialNormalizedSlope(double offsetVelPtsPerSec,
                                                         double deltaY,
                                                         double effectiveDuration,
                                                         int isGestureRelease) {
    if (!isGestureRelease) {
        // Programmatic scroll (e.g. auto-play next video): symmetric smoothstep S-curve (p'(0) = 0, p'(1) = 0).
        return 0.0;
    }
    if (!isfinite(deltaY) || fabs(deltaY) <= 0.5 || !isfinite(effectiveDuration) || effectiveDuration <= 0.0001) {
        return 1.50;
    }
    double alignedVel = (deltaY > 0.0) ? offsetVelPtsPerSec : -offsetVelPtsPerSec;
    if (!isfinite(alignedVel) || alignedVel < 0.0) alignedVel = 0.0;

    // Unified pure-deceleration slope band across all durations (0.01s..3.00s) and flick speeds:
    // keeps s0 strictly in [1.70, 2.00] (always > 1.50 so p''(u) < 0 everywhere: zero mid-air
    // acceleration on gentle lifts, zero brake-wall / slow-tail crawl on brisk flicks, and a
    // consistent silky-smooth glide rate across consecutive up/down video switches).
    double rawSlope = alignedVel * effectiveDuration / fabs(deltaY);
    double baseSlope = 1.85;
    double s0 = baseSlope + 0.15 * tanh((rawSlope - baseSlope) / 0.90);
    if (s0 < 1.70) return 1.70;
    if (s0 > 2.00) return 2.00;
    return s0;
}

// Exact CAMediaTimingFunction control points matching DKVideoSwitchInterpolateProgress identically.
static inline void DKVideoSwitchBezierControlPoints(double initialSlope,
                                                    int programmatic,
                                                    float *c1x, float *c1y,
                                                    float *c2x, float *c2y) {
    double s0 = programmatic ? 0.0 : (isfinite(initialSlope) ? fmin(3.0, fmax(0.0, initialSlope)) : 1.5);
    if (c1x) *c1x = (float)(1.0 / 3.0);
    if (c1y) *c1y = (float)(s0 / 3.0);
    if (c2x) *c2x = (float)(2.0 / 3.0);
    if (c2y) *c2y = 1.0f;
}

// Fallback CADisplayLink clock advance (used only for rare multi-page jumps or when CA animation is unavailable):
// follows presentation clock across 60/80/120Hz cadence and single VRR transitions, while gently amortizing
// >=3-frame main-thread stalls instead of snapping multiple frames at once.
static inline double DKVideoSwitchAdvanceElapsed(double elapsed, double previousWall, double wall,
                                                  double frameStep, double duration) {
    if (wall <= previousWall) return elapsed;
    double dt = wall - previousWall;
    if (wall >= duration && dt >= 0.25) return duration;
    double step = (isfinite(frameStep) && frameStep > 0.002 && frameStep <= 0.05) ? frameStep : (1.0 / 120.0);
    double directWindow = step * 2.05;
    double maxAdvance;
    if (dt <= directWindow && (previousWall - elapsed) <= step * 0.25) {
        maxAdvance = wall - elapsed;
    } else {
        double backlog = fmax(0.0, wall - elapsed - step * 1.60);
        maxAdvance = step * 1.60 + backlog * 0.20;
    }
    return fmin(duration, fmin(wall, elapsed + maxAdvance));
}

static inline double DKVideoSwitchInterpolateProgress(double u, double initialSlope, int programmatic) {
    if (!isfinite(u) || u <= 0.0) return 0.0;
    if (u >= 1.0) return 1.0;
    double s0 = programmatic ? 0.0 : (isfinite(initialSlope) ? fmin(3.0, fmax(0.0, initialSlope)) : 1.5);
    return u * (s0 + u * ((3.0 - 2.0 * s0) + u * (s0 - 2.0)));
}

// Keep the actual release clock through host preloading and late first callbacks.
// Advance at least half a refresh interval if the first deadline is imminent.
static inline double DKVideoSwitchFirstWall(double wall, double frameStep) {
    return fmax(0.5 * frameStep, wall);
}

// Avoid sending several identical pixel positions while waiting to notify the player.
static inline int DKVideoSwitchAtDestination(double remaining, double scale) {
    return fabs(remaining) * fmax(1.0, scale) <= 0.5;
}
