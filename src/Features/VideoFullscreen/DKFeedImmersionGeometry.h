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

// A pan reports finger speed in points/s with the opposite sign. Only
// recover a multi-page flick when the callback speed has already been cut.
static inline double DKFeedReleaseVelocity(double velocity, double fingerY, double page) {
    double pan = -fingerY / 1000.0;
    if (!isfinite(pan) || !(page > 0) || fabs(pan) < 0.012
        || fabs(pan) * kDKFeedSteplessDecelerationRate / (1.0 - kDKFeedSteplessDecelerationRate) <= page)
        return velocity;
    if (!isfinite(velocity) || velocity == 0 || (velocity * pan > 0 && fabs(pan) > fabs(velocity)))
        return pan;
    return velocity;
}

// Keep the actual UIKit proposal captured before the host edits it. Rebuilding
// every landing from velocity discards momentum on successive swipes.
static inline double DKFeedReleaseTargetY(double offset, double velocity, double proposal,
                                         double page, double minY, double maxY) {
    double fallback = DKFeedFreeTargetY(offset, velocity, minY, maxY);
    if (!isfinite(proposal) || !isfinite(velocity) || fabs(velocity) < 0.012
        || (proposal - offset) * velocity <= 0.0) return fallback;
    // The host can cap a flick at the old viewport height, or at a
    // fractional boundary after an inset/row resize. Keep longer momentum.
    if (page > 0 && fabs(fallback - offset) > page
        && fabs(proposal - offset) < fabs(fallback - offset)) return fallback;
    if (page > 0 && fabs(proposal - offset) <= page + 0.5
        && fabs(remainder(proposal - minY, page)) < 0.5
        && fabs(proposal - fallback) > 0.5) return fallback;
    return fmax(minY, fmin(proposal, maxY));
}

// Only change a native release which snapped back to the actual starting row.
// A slow drag, reversal, horizontal swipe and an already advancing target belong to the host.
static inline int DKFeedStalledUpwardFlick(double page, double offset, double target, double dx, double dy,
                                          double fingerY, double velocityY) {
    if (!(page >= 200.0) || !isfinite(offset) || !isfinite(target)
        || !isfinite(dx) || !isfinite(dy) || !isfinite(fingerY) || !isfinite(velocityY)) return 0;
    double advance = offset - target;
    return dy < -fmax(24.0, page * 0.035) && -dy > fabs(dx) * 1.5
        && fingerY <= 0 && velocityY >= 0 && fmax(-fingerY, velocityY * 1000.0) >= 520.0
        && advance >= 0 && advance < 0.5 * page
        && ((advance <= 0.5 && -dy < 0.5 * page) || fabs(advance + dy) <= fmax(18.0, 0.04 * page));
}

// During startup the first cell can absorb some or all of the finger travel.
// Only a release back to the recorded first page qualifies. An advancing
// proposal, a horizontal gesture or a reversal always belongs to the host.
static inline int DKFeedFirstPageStalled(double page, double offset, double target, double dx, double dy,
                                         double fingerY, double velocityY) {
    if (!(page >= 200 && isfinite(page) && isfinite(offset) && fabs(target) <= 1)
        || offset < -1 || offset > page * 0.85 || !isfinite(dy) || !isfinite(dx)
        || !isfinite(fingerY) || !isfinite(velocityY) || fingerY > 0 || velocityY < 0) return 0;
    double distance = fmax(-dy, offset);
    if (dy > 0 || distance < fmax(24, 0.03 * page) || distance <= fabs(dx) * 1.5) return 0;
    return distance >= page * 0.16 || fmax(-fingerY, velocityY * 1000) >= 400;
}

// A smooth, symmetric pulse between full pages. Its slope is zero both at
// the resting page and when an offscreen cell joins/leaves the viewport.
static inline double DKFeedInteractionScale(double distance, double height) {
    if (!(height > 0) || !isfinite(distance) || fabs(distance) >= height) return 1;
    double t = fabs(distance) / height;
    double phase = 4 * t * (1 - t);
    return 1 - 0.065 * phase * phase;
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

// The search bar must account for the whole missing strip. Reject transient
// keyboard frames, landscape and the already expanded viewport.
static inline int DKSearchViewportCanExpand(double width, double height, double full,
                                            double barTop, double barHeight) {
    return width > 0 && width < height && barHeight > 0 && barHeight < 120
        && fabs(barTop - height) <= 0.5 && fabs(barTop + barHeight - full) <= 0.5
        && DKFeedHasBottomBarGap(height, full, barHeight);
}

// Search can arrive with an already expanded table. In both orders the
// stationary bar defines the interaction height, never the current player.
static inline double DKSearchNativePageHeight(double width, double height, double full,
                                              double barTop, double barHeight) {
    if (fabs(height - full) > 0.5 && fabs(height - barTop) > 0.5) return 0;
    return DKSearchViewportCanExpand(width, barTop, full, barTop, barHeight) ? barTop : 0;
}

// After a seek the host may lay the HUD children out against the player
// instead of the pinned interaction view (including stacks with chapter or
// bottom-anchor insets). Preserve their bottom insets without double-lifting.
static inline double DKFeedHUDOverflow(double bottom, double hud, double full) {
    double reserve = full - hud;
    if (!(hud > 200 && reserve >= 32 && reserve < 120 && bottom > hud + 1)) return 0;
    double threshold = fmax(hud + 10.0, full - 0.82 * reserve);
    return bottom >= threshold && bottom <= full + 2.0 ? reserve : 0;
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

// Map a detail scroll offset onto the actual UITableView row rects so page
// snapping, active-cell handoff and scroll progress never drift by the 83pt
// bottom-bar reservation cached before search viewport expansion.
static inline double DKDetailContinuousIndexForOffsetY(double offsetY,
                                                       int rowCount,
                                                       int hitRow,
                                                       double rowMinY,
                                                       double rowHeight,
                                                       double firstRowMinY,
                                                       double firstRowHeight,
                                                       double lastRowMinY,
                                                       double lastRowHeight,
                                                       int clampBounds) {
    if (!isfinite(offsetY) || rowCount <= 0) return 0.0;
    if (isfinite(firstRowMinY) && firstRowHeight > 0.5 && offsetY <= firstRowMinY) {
        if (clampBounds) return 0.0;
        return (offsetY - firstRowMinY) / firstRowHeight;
    }
    if (isfinite(lastRowMinY) && lastRowHeight > 0.5 && offsetY >= lastRowMinY + lastRowHeight) {
        if (clampBounds) return (double)(rowCount - 1);
        return (double)(rowCount - 1) + (offsetY - lastRowMinY) / lastRowHeight;
    }
    if (hitRow < 0 || hitRow >= rowCount || !isfinite(rowMinY) || !isfinite(rowHeight) || rowHeight <= 0.5) {
        return 0.0;
    }
    double frac = (offsetY - rowMinY) / rowHeight;
    if (frac < 0.0) frac = 0.0;
    if (frac > 1.0) frac = 1.0;
    double result = (double)hitRow + frac;
    if (clampBounds && result > (double)(rowCount - 1)) {
        result = (double)(rowCount - 1);
    }
    return result;
}

#endif
