//
//  DKCommentEmojiScrubMath.h
//  DYKiller
//
//  Pure geometry, hysteresis, and Dock-wave kinematics for quick-emoji
//  horizontal scrub-to-select and pull-up-to-cancel interaction.
//

#ifndef DKCommentEmojiScrubMath_h
#define DKCommentEmojiScrubMath_h

#include <math.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdlib.h>

#ifdef __cplusplus
extern "C" {
#endif

static inline double DKCommentEmojiScrubClamp(double v, double lo, double hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

/// Resolves the active emoji slot index for a finger X coordinate in bar space.
/// Uses midpoint deadband hysteresis (`hysteresisRatio` of neighbor spacing) so
/// resting on a boundary does not flicker between two icons.
static inline int DKCommentEmojiScrubNearestIndex(const double *centersX,
                                                  int count,
                                                  double touchX,
                                                  int currentIndex,
                                                  double hysteresisRatio) {
    if (!centersX || count <= 0) return -1;
    if (count == 1) return 0;

    int best = 0;
    double bestDist = fabs(touchX - centersX[0]);
    for (int i = 1; i < count; i++) {
        double d = fabs(touchX - centersX[i]);
        if (d < bestDist) {
            bestDist = d;
            best = i;
        }
    }

    if (currentIndex >= 0 && currentIndex < count && best != currentIndex) {
        double curX = centersX[currentIndex];
        double nextX = centersX[best];
        double mid = 0.5 * (curX + nextX);
        double deadband = fabs(nextX - curX) * DKCommentEmojiScrubClamp(hysteresisRatio, 0.0, 0.40);
        if (nextX > curX) {
            if (touchX < mid + deadband) return currentIndex;
        } else if (nextX < curX) {
            if (touchX > mid - deadband) return currentIndex;
        }
    }
    return best;
}

/// Pull-up (and far pull-down) cancel state machine with hysteresis.
/// - Enters cancel when finger pulls >= 22pt above top edge of bar (`touchY <= -22`)
///   or drags far below onto the keyboard (`touchY >= barHeight + 42`).
/// - Exits cancel (re-arms selection) when finger returns within `[-10, barHeight + 28]`.
static inline bool DKCommentEmojiScrubCancelUpdate(double touchY,
                                                   double barHeight,
                                                   bool wasCancelled) {
    double h = (barHeight > 16.0) ? barHeight : 44.0;
    const double kEnterUpY = -22.0;
    const double kExitUpY = -10.0;
    const double kEnterDownY = h + 42.0;
    const double kExitDownY = h + 28.0;

    if (!wasCancelled) {
        return (touchY <= kEnterUpY) || (touchY >= kEnterDownY);
    }
    if (touchY >= kExitUpY && touchY <= kExitDownY) {
        return false;
    }
    return true;
}

/// Continuous [0, 1] progress as finger pulls upward from near the top edge (+4pt)
/// to the cancel trigger (-22pt). Drives progressive pre-cancel visual cues.
static inline double DKCommentEmojiScrubPullUpProgress(double touchY) {
    if (touchY >= 4.0) return 0.0;
    if (touchY <= -22.0) return 1.0;
    return DKCommentEmojiScrubClamp((4.0 - touchY) / 26.0, 0.0, 1.0);
}

/// Asymptotic rubber-band upward displacement (<= 0) for the floating loupe
/// while pulling above the top edge of the emoji bar.
static inline double DKCommentEmojiScrubPullUpRubberOffset(double touchY) {
    if (touchY >= 0.0) return 0.0;
    double pull = -touchY;
    return -34.0 * pull / (pull + 48.0);
}

/// Computes Dock-wave scale, vertical lift, and alpha for an emoji item in the row.
static inline void DKCommentEmojiScrubWavePose(int itemIndex,
                                               int activeIndex,
                                               bool cancelled,
                                               double pullUpProgress,
                                               double *outScale,
                                               double *outLiftY,
                                               double *outAlpha) {
    double scale = 1.0;
    double liftY = 0.0;
    double alpha = 1.0;

    if (cancelled) {
        scale = 1.0;
        liftY = 0.0;
        alpha = 0.52;
    } else if (activeIndex >= 0) {
        double p = DKCommentEmojiScrubClamp(pullUpProgress, 0.0, 1.0);
        double damp = 1.0 - 0.55 * p;
        int d = abs(itemIndex - activeIndex);
        if (d == 0) {
            scale = 1.0 + 0.28 * damp;
            liftY = -5.5 * damp;
            alpha = 1.0;
        } else if (d == 1) {
            scale = 1.0 + 0.11 * damp;
            liftY = -2.0 * damp;
            alpha = 0.94;
        } else if (d == 2) {
            scale = 1.0 + 0.03 * damp;
            liftY = -0.5 * damp;
            alpha = 0.88;
        } else {
            scale = 0.95;
            liftY = 0.0;
            alpha = 0.80;
        }
    }

    if (outScale) *outScale = scale;
    if (outLiftY) *outLiftY = liftY;
    if (outAlpha) *outAlpha = alpha;
}

/// Velocity-coupled inertial tilt (radians) and sliding Liquid Glass pill stretch.
static inline void DKCommentEmojiScrubVelocityKinematics(double velocityX,
                                                         double *outTiltRadians,
                                                         double *outPillStretchX) {
    double v = DKCommentEmojiScrubClamp(velocityX, -1400.0, 1400.0);
    if (outTiltRadians) *outTiltRadians = (v / 1400.0) * 0.16;
    if (outPillStretchX) *outPillStretchX = 1.0 + (fabs(v) / 1400.0) * 0.24;
}

#ifdef __cplusplus
}
#endif

#endif /* DKCommentEmojiScrubMath_h */
