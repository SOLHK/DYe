#pragma once
#include <math.h>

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

// The release velocity chooses the row, never the pace. Both the table and
// the presentation layer follow the same linear timeline, with no catch-up phase.
static inline double DKVideoSwitchLinearProgress(double elapsed, double duration) {
    if (duration <= 0.0 || elapsed >= duration) return 1.0;
    return fmax(0.0, elapsed / duration);
}

typedef enum {
    DKVideoSwitchWriteOffset,
    DKVideoSwitchWaitForDisplay,
    DKVideoSwitchFinish
} DKVideoSwitchFrameAction;

// targetTimestamp describes the upcoming frame. Only timestamp can retire it.
// Without a live layer animation the table must submit the end offset itself,
// even when the first delayed callback has already passed the deadline.
static inline DKVideoSwitchFrameAction DKVideoSwitchFrameAtTime(double presented, double target,
                                                               double submitted, double duration,
                                                               int layerCoversEnd) {
    if (duration <= 0.0) return DKVideoSwitchFinish;
    if (target < duration || (!layerCoversEnd && submitted < duration)) return DKVideoSwitchWriteOffset;
    double deadline = layerCoversEnd ? duration : submitted;
    return presented >= deadline ? DKVideoSwitchFinish : DKVideoSwitchWaitForDisplay;
}

// Avoid sending several identical pixel positions while waiting to notify the player.
static inline int DKVideoSwitchAtDestination(double remaining, double scale) {
    return fabs(remaining) * fmax(1.0, scale) <= 0.5;
}
