#pragma once
#include <math.h>

// Gesture releases start at the measured finger velocity. A cubic with
// slope in [0, 3] never overshoots and lands at zero velocity. Slow lifts
// ease into motion, fast flicks (slope >= 1.5) decelerate throughout.
// Programmatic switches use a symmetric quintic from rest.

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
        return 2.15;
    }
    double alignedVel = (deltaY > 0.0) ? offsetVelPtsPerSec : -offsetVelPtsPerSec;
    if (!isfinite(alignedVel) || alignedVel < 0.0) alignedVel = 0.0;

    // Monotonic ease-out floor guarantees immediate launch speed on release with zero mid-air re-acceleration,
    // while matching fast-flick finger velocity within a smooth C2 landing envelope.
    double tNorm = effectiveDuration / 0.75;
    double inv = 1.0 / (1.0 + tNorm * tNorm);
    double minSlope = 1.82 + 0.48 * inv;
    double maxSlope = 1.98 + 1.52 * inv;
    double rawSlope = alignedVel * effectiveDuration / fabs(deltaY);
    if (rawSlope < minSlope) return minSlope;
    if (rawSlope > maxSlope) return maxSlope;
    return rawSlope;
}

// Follow the presentation clock directly across 60/80/120Hz cadence and 1-2 missed VSyncs so VRR transitions
// never create 2:1 sawtooth velocity judder, while smoothly amortizing >3-frame main-thread stalls.
static inline double DKVideoSwitchAdvanceElapsed(double elapsed, double previousWall, double wall,
                                                  double frameStep, double duration) {
    if (wall <= previousWall) return elapsed;
    double dt = wall - previousWall;
    if (wall >= duration && dt >= 0.25) return duration;
    double step = (isfinite(frameStep) && frameStep > 0.002 && frameStep <= 0.05) ? frameStep : (1.0 / 120.0);
    double directWindow = step * 3.05;
    if (dt <= directWindow && (previousWall - elapsed) <= step * 0.25) return fmin(duration, wall);
    double backlog = fmax(0.0, wall - elapsed - step * 2.25);
    double maxAdvance = step * 2.25 + backlog * 0.25;
    return fmin(duration, fmin(wall, elapsed + maxAdvance));
}

static inline double DKVideoSwitchInterpolateProgress(double u, double initialSlope, int programmatic) {
    if (!isfinite(u) || u <= 0.0) return 0.0;
    if (u >= 1.0) return 1.0;
    if (programmatic) return u * u * u * (10.0 + u * (-15.0 + 6.0 * u));
    double s0 = isfinite(initialSlope) ? fmin(4.20, fmax(1.65, initialSlope)) : 2.15;
    return 1.0 - pow(1.0 - u, s0);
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
