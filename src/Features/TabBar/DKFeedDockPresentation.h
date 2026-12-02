#ifndef DKFeedDockPresentation_h
#define DKFeedDockPresentation_h

#include <math.h>

static inline int DKFeedDockControlAcceptsTouch(double alpha, double actualSpan) {
    return isfinite(alpha) && isfinite(actualSpan) && alpha >= 0.05 && actualSpan >= 6.0;
}

typedef struct {
    double fillWhite;
    double fillAlpha;
    double rimAlpha;
} DKFeedDockLinePalette;

static inline DKFeedDockLinePalette DKFeedDockLinePaletteForPage(int light, double sheen) {
    double amount = isfinite(sheen) ? fmin(1.0, fmax(0.0, sheen)) : 0.0;
    DKFeedDockLinePalette palette = light
        ? (DKFeedDockLinePalette){0.06, 0.74, 0.14 + 0.14 * amount}
        : (DKFeedDockLinePalette){1.0, 0.82, 0.20 + 0.20 * amount};
    return palette;
}

#endif
