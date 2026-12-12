// Pure geometry shared by the feed hooks and the host-side regression tests.
#ifndef DKFeedImmersionGeometry_h
#define DKFeedImmersionGeometry_h

#include <math.h>

// UIScrollView delegate velocity is in points/ms. Project from the actual
// release position, without folding a host-snapped page back into the result.
static const double kDKFeedSteplessDecelerationRate = 0.999;

static inline double DKFeedFreeTargetY(double offset, double velocity,
                                      double minY, double maxY) {
    double travel = isfinite(velocity) && fabs(velocity) >= 0.012
        ? velocity * kDKFeedSteplessDecelerationRate / (1.0 - kDKFeedSteplessDecelerationRate)
        : 0.0;
    return fmax(minY, fmin(offset + travel, maxY));
}

// A glass bar only owns its bottom reservation. A substantially smaller feed
// is a native panel/layout transition, not the missing backdrop in 41.1.
static inline int DKFeedHasBottomBarGap(double height, double containerHeight,
                                       double barHeight) {
    double gap = containerHeight - height;
    return isfinite(height) && isfinite(containerHeight) && isfinite(barHeight)
        && height > 0.0 && barHeight > 0.0 && height >= containerHeight * 0.5
        && gap > 0.5 && gap <= barHeight + 0.5;
}

// Only full-page rows participate. Automatic dimensions, special cards and
// incomplete layouts keep the size returned by Douyin.
static inline double DKFeedImmersiveRowHeight(double nativeHeight,
                                             double originalHeight,
                                             double targetHeight) {
    if (!isfinite(nativeHeight) || !isfinite(originalHeight) || !isfinite(targetHeight)
        || nativeHeight <= 0.0 || originalHeight <= 0.0
        || targetHeight <= originalHeight + 0.5
        || (fabs(nativeHeight - originalHeight) > 0.5
            && fabs(nativeHeight - targetHeight) > 0.5)) return nativeHeight;
    return targetHeight;
}

// Preserve the same row and position inside it when a setting changes its
// height. Using the row's actual origin also supports preceding special rows.
static inline double DKFeedOffsetAfterResize(double offset,
                                             double oldRowOrigin,
                                             double oldRowHeight,
                                             double newRowOrigin,
                                             double newRowHeight) {
    if (!isfinite(offset) || !isfinite(oldRowOrigin) || !isfinite(oldRowHeight)
        || !isfinite(newRowOrigin) || !isfinite(newRowHeight)
        || oldRowHeight <= 0.0 || newRowHeight <= 0.0) return offset;
    return newRowOrigin + (offset - oldRowOrigin) / oldRowHeight * newRowHeight;
}

#endif
