#pragma once
#include <math.h>

typedef struct { double x, y; } DKPose;

static inline DKPose DKPoseTarget(double x, double y, double sensitivity) {
    double length = hypot(x, y);
    DKPose result = {0, 0};
    if (!isfinite(length) || length <= 0.012) return result;
    double factor = fmin(1.0, (length - 0.012) * sensitivity) / length;
    result.x = x * factor;
    result.y = y * factor;
    return result;
}

static inline DKPose DKPoseStep(DKPose from, DKPose target, double dt, double response) {
    double gain = 1 - exp(-fmin(0.05, fmax(0, dt)) * response);
    if (hypot(from.x - target.x, from.y - target.y) < 0.002) return target;
    DKPose next = {from.x + (target.x - from.x) * gain, from.y + (target.y - from.y) * gain};
    return next;
}
