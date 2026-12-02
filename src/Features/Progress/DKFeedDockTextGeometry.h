#ifndef DKFeedDockTextGeometry_h
#define DKFeedDockTextGeometry_h

#include <math.h>

typedef struct {
    double minX, minY, maxX, maxY;
} DKFeedDockTextRect;

static inline int DKFeedDockTextRectValid(DKFeedDockTextRect rect) {
    return isfinite(rect.minX) && isfinite(rect.minY)
        && isfinite(rect.maxX) && isfinite(rect.maxY)
        && rect.minX < rect.maxX && rect.minY < rect.maxY;
}

// Rows with disjoint horizontal drawing areas can share the same height.
static inline double DKFeedDockTextClearance(DKFeedDockTextRect upper, DKFeedDockTextRect lower, double gap) {
    if (!DKFeedDockTextRectValid(upper) || !DKFeedDockTextRectValid(lower)
        || !isfinite(gap) || gap < 0 || upper.maxX <= lower.minX || lower.maxX <= upper.minX) return 0;
    return fmax(0, upper.maxY - lower.minY + gap);
}

#endif
