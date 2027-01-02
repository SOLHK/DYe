#pragma once
#include <math.h>

typedef struct { double x, y; } DKPose;

// In portrait an upright phone has almost no first-order change in gravity.y.
// Project onto the tangent of the resting pitch, using z as well as y.
static inline double DKPosePitch(double y0, double z0, double y, double z) {
    double length = hypot(y0, z0);
    return length > 0.1 ? (z0 * y - y0 * z) / length : y0 - y;
}

static inline DKPose DKPoseTarget(double x, double y, double sensitivity) {
    double length = hypot(x, y);
    DKPose result = {0, 0};
    if (!isfinite(length) || length <= 0.008) return result;
    double factor = fmin(1.0, (length - 0.008) * sensitivity) / length;
    result.x = x * factor;
    result.y = y * factor;
    return result;
}

static inline DKPose DKPoseDock(DKPose position) {
    double gain = fmin(1.4, 1.0 / fmax(0.01, hypot(position.x, position.y)));
    DKPose dock = {position.x * gain, position.y * gain};
    return dock;
}

static inline DKPose DKPoseStep(DKPose from, DKPose target, double dt, double response) {
    double gain = 1 - exp(-fmin(0.05, fmax(0, dt)) * response);
    if (hypot(from.x - target.x, from.y - target.y) < 0.002) return target;
    DKPose next = {from.x + (target.x - from.x) * gain, from.y + (target.y - from.y) * gain};
    return next;
}
