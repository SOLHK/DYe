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
        return 1.50;
    }
    double alignedVel = (deltaY > 0.0) ? offsetVelPtsPerSec : -offsetVelPtsPerSec;
    if (!isfinite(alignedVel) || alignedVel < 0.0) alignedVel = 0.0;

    // A floor on the slope launches even a stationary release at 1.5 pages / duration.
    double maxSlope = 1.50 + 1.05 / (1.0 + (effectiveDuration / 0.55) * (effectiveDuration / 0.55));
    return fmin(maxSlope, alignedVel * effectiveDuration / fabs(deltaY));
}

// Follow the presentation clock at normal cadence. A missed frame gets at
// most 1/8 extra on the next tick. For sustained overload, distribute the
// backlog beyond four frames over subsequent ticks. Only an actual pause
// between callbacks can skip to the end, never accumulated recovery time.
static inline double DKVideoSwitchAdvanceElapsed(double elapsed, double previousWall, double wall,
                                                  double frameStep, double duration) {
    if (wall <= previousWall) return elapsed;
    if (wall >= duration && wall - previousWall >= 0.25) return duration;
    double backlog = fmax(0.0, previousWall - elapsed - 4.0 * frameStep);
    double advance = frameStep + (frameStep + backlog) / 8.0;
    return fmin(duration, fmin(wall, elapsed + advance));
}

static inline double DKVideoSwitchInterpolateProgress(double u, double initialSlope, int programmatic) {
    if (!isfinite(u) || u <= 0.0) return 0.0;
    if (u >= 1.0) return 1.0;
    if (programmatic) return u * u * u * (10.0 + u * (-15.0 + 6.0 * u));
    double s0 = isfinite(initialSlope) ? fmin(2.55, fmax(0.0, initialSlope)) : 0.0;
    double om = 1.0 - u;
    return 1.0 - om * om * (1.0 + (2.0 - s0) * u);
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
