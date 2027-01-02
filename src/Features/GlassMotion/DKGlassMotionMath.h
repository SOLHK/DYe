#pragma once
#include <math.h>

typedef struct { double x, y; } DKPose;

// Orthogonal axes tangent to the resting gravity vector. With an angled grip,
// pitching the device should not also move the glass sideways.
static inline DKPose DKPoseTilt(double x0, double y0, double z0, double x, double y, double z) {
    double length = hypot(y0, z0);
    if (length < 0.1) {
        DKPose side = {copysign(1, x0) * (z - z0), y0 - y};
        return side;
    }
    DKPose tilt = {length * x - x0 * (y0 * y + z0 * z) / length, (z0 * y - y0 * z) / length};
    return tilt;
}

static inline DKPose DKPoseTarget(double x, double y, double sensitivity) {
    double length = hypot(x, y);
    DKPose result = {0, 0};
    if (!isfinite(length) || length <= 0.015) return result;
    double factor = tanh((length - 0.015) * sensitivity) / length;
    result.x = x * factor;
    result.y = y * factor;
    return result;
}

static inline DKPose DKPoseDock(DKPose position) {
    double gain = 1 + 0.16 * (1 - hypot(position.x, position.y));
    DKPose dock = {position.x * gain, position.y * gain};
    return dock;
}

// Exact critically damped response to each sensor sample, independent of display Hz.
static inline DKPose DKPoseStep(DKPose from, DKPose *lead, DKPose target, double dt, double response) {
    double t = 2 * response * fmin(0.05, fmax(0, dt));
    double decay = exp(-t);
    DKPose next = {target.x + (from.x - target.x + (lead->x - target.x) * t) * decay,
                   target.y + (from.y - target.y + (lead->y - target.y) * t) * decay};
    lead->x = target.x + (lead->x - target.x) * decay;
    lead->y = target.y + (lead->y - target.y) * decay;
    if (hypot(next.x - target.x, next.y - target.y) < 0.001 &&
        hypot(lead->x - target.x, lead->y - target.y) < 0.001) {
        *lead = target;
        return target;
    }
    return next;
}
