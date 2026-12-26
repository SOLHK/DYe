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

// When a fast consecutive swipe catches an in-flight transition mid-screen (viewport straddling
// rowTop and rowTop + 1), resolve strictly between those two visible rows using actual finger
// displacement from touchDownY so we never skip over rowTop + 1 to rowTop + 2 (> 1 page jump
// that stalls 3 cells) and never snap backward against the drag direction.
static inline long DKVideoSwitchResolveStraddlingRow(long rowTop, long count,
                                                     double topRowMinY, double rowHeight,
                                                     double touchDownY, double releaseY,
                                                     double velocity) {
    if (count <= 0) return 0;
    if (rowTop < 0) rowTop = 0;
    if (rowTop >= count - 1) return count - 1;
    long rowBottom = rowTop + 1;
    double dragDelta = releaseY - touchDownY;
    double midY = topRowMinY + rowHeight * 0.5;
    long chosen = rowTop;
    if (velocity > 260.0) {
        chosen = rowBottom;
    } else if (velocity < -260.0) {
        chosen = rowTop;
    } else if (isfinite(rowHeight) && rowHeight > 0.0 && dragDelta >= rowHeight * 0.12) {
        chosen = rowBottom;
    } else if (isfinite(rowHeight) && rowHeight > 0.0 && dragDelta <= -rowHeight * 0.12) {
        chosen = rowTop;
    } else {
        chosen = (releaseY >= midY) ? rowBottom : rowTop;
    }
    return chosen < 0 ? 0 : (chosen >= count ? count - 1 : chosen);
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

// Exact RenderServer-synchronized Hermite cubic Bezier ease-out curve:
//   P0=(0, 0), P1=(1/3, s0/3), P2=(2/3, 1), P3=(1, 1)
// Because x(u) === u identically, CAMediaTimingFunction(1/3, s0/3, 2/3, 1) on the CoreAnimation
// RenderServer matches p(u) = u * (s0 + u * ((3 - 2*s0) + u * (s0 - 2))) on CADisplayLink to
// machine precision, with p'(0) = s0, p'(1) = 0 (zero-jolt cushioned landing at destination),
// and strictly monotonic deceleration (p''(u) < 0 across [0, 1], zero mid-way speedup and zero
// flat dead-tail) for all gesture slopes s0 in [1.80, 2.35].
#define DK_VIDEO_SWITCH_BASE_SLOPE          1.80
#define DK_VIDEO_SWITCH_MAX_SLOPE           2.35
#define DK_VIDEO_SWITCH_PROGRAMMATIC_SLOPE  0.45

static inline double DKVideoSwitchLinearProgress(double elapsed, double duration) {
    if (duration <= 0.0 || elapsed >= duration) return 1.0;
    return fmax(0.0, elapsed / duration);
}

static inline double DKVideoSwitchResolveInitialSlope(double offsetVelPtsPerSec,
                                                      double deltaY,
                                                      double effectiveDuration,
                                                      int isProgrammatic) {
    if (isProgrammatic) return DK_VIDEO_SWITCH_PROGRAMMATIC_SLOPE;
    if (!isfinite(deltaY) || fabs(deltaY) <= 0.5
        || !isfinite(effectiveDuration) || effectiveDuration <= 0.0001) {
        return DK_VIDEO_SWITCH_BASE_SLOPE;
    }
    double alignedVel = (deltaY > 0.0) ? offsetVelPtsPerSec : -offsetVelPtsPerSec;
    if (!isfinite(alignedVel) || alignedVel <= 0.0) return DK_VIDEO_SWITCH_BASE_SLOPE;
    double normSlope = (alignedVel * effectiveDuration) / fabs(deltaY);
    if (normSlope <= DK_VIDEO_SWITCH_BASE_SLOPE) return DK_VIDEO_SWITCH_BASE_SLOPE;
    return fmin(DK_VIDEO_SWITCH_MAX_SLOPE, normSlope);
}

static inline void DKVideoSwitchBezierControlPoints(double initialSlope,
                                                    float *c1x, float *c1y,
                                                    float *c2x, float *c2y) {
    double s0 = isfinite(initialSlope) ? fmin(2.60, fmax(0.0, initialSlope)) : DK_VIDEO_SWITCH_BASE_SLOPE;
    if (c1x) *c1x = (float)(1.0 / 3.0);
    if (c1y) *c1y = (float)(s0 / 3.0);
    if (c2x) *c2x = (float)(2.0 / 3.0);
    if (c2y) *c2y = 1.0f;
}

static inline double DKVideoSwitchSmoothProgress(double elapsed, double duration, double initialSlope) {
    if (duration <= 0.0 || elapsed >= duration) return 1.0;
    if (!isfinite(elapsed) || elapsed <= 0.0) return 0.0;
    double u = elapsed / duration;
    double s0 = isfinite(initialSlope) ? fmin(2.60, fmax(0.0, initialSlope)) : DK_VIDEO_SWITCH_BASE_SLOPE;
    return u * (s0 + u * ((3.0 - 2.0 * s0) + u * (s0 - 2.0)));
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

// Once CoreAnimation RenderServer owns the 120Hz bounds.origin.y interpolation with both cells
// mounted in window, avoid firing synchronous main-thread UITableView layout + KVO scrollViewDidScroll
// on every 8.33ms frame (especially during the cushioned landing tail). Sync model contentOffset
// only at sparse ~14% page milestones, across the 50% row midpoint, and at terminal progress >= 1.0.
static inline int DKVideoSwitchShouldSyncModelOffset(double currentOffsetY,
                                                     double nextOffsetY,
                                                     double startY,
                                                     double destY,
                                                     double pageHeight,
                                                     double progress,
                                                     int hasLiveLayerAnim,
                                                     double scale) {
    if (!isfinite(nextOffsetY) || !isfinite(currentOffsetY)) return 0;
    if (!hasLiveLayerAnim || progress >= 1.0) {
        return !DKVideoSwitchAtDestination(nextOffsetY - currentOffsetY, scale);
    }
    double midY = 0.5 * (startY + destY);
    int crossedMid = ((currentOffsetY < midY && nextOffsetY >= midY)
                      || (currentOffsetY > midY && nextOffsetY <= midY));
    if (crossedMid) return 1;
    double stepThreshold = (isfinite(pageHeight) && pageHeight > 100.0)
        ? fmax(64.0, pageHeight * 0.14) : 96.0;
    return fabs(nextOffsetY - currentOffsetY) >= stepThreshold ? 1 : 0;
}
