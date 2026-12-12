#pragma once
#include <math.h>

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
