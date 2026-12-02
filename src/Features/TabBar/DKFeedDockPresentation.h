#ifndef DKFeedDockPresentation_h
#define DKFeedDockPresentation_h

#include <math.h>

static inline int DKFeedDockControlAcceptsTouch(double alpha, double actualSpan) {
    return isfinite(alpha) && isfinite(actualSpan) && alpha >= 0.05 && actualSpan >= 6.0;
}

// 带迟滞的控件可交互判定：进入需清晰可见且达到可读尺寸（alpha >= 0.24 且 span >= 22pt），
// 退出在缩成不可辨识小点前提前让出触摸（alpha < 0.16 或 span < 18pt），防止反向轻拖时在临界点抖动。
static inline int DKFeedDockControlAcceptsTouchWithHysteresis(double alpha, double actualSpan,
                                                              int previouslyInteractive) {
    if (!isfinite(alpha) || !isfinite(actualSpan)) return 0;
    if (previouslyInteractive) {
        return alpha >= 0.16 && actualSpan >= 18.0;
    }
    return alpha >= 0.24 && actualSpan >= 22.0;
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
