#pragma once
#include <math.h>

// Small buttons can swell; large list rows should not move their neighbours.
static inline double DKInteractionSwell(double width, double height, int listRow) {
    return listRow ? 0.012 : fmin(0.13, 9.0 / fmax(1, fmax(width, height)));
}

static inline int DKInteractionShouldCancel(double width, double height, double dx, double dy, int inList) {
    if (inList && fabs(dy) > 7 && fabs(dy) > fabs(dx)) return 1;
    return fabs(dx) > fmax(32, width * 0.55) || fabs(dy) > fmax(32, height * 0.55);
}

// Liquid Glass UI Button pull, in UIKit points. Large controls resist
// movement until the finger leaves their edge. The host owns hit testing.
static inline double DKInteractionPull(double size, double delta, double outside) {
    double limit = size <= 72 ? 4 + 0.15 * size : fmin(10, 3 + 0.04 * size);
    double travel = size <= 72 ? delta : outside;
    return limit * travel / (limit / 0.55 + fabs(travel));
}

static inline double DKInteractionStretch(double size, double extent, double pull) {
    return 1 + fmin(size <= 72 ? 0.20 : 0.12, 0.5 * fabs(pull) / fmax(extent, 1));
}
