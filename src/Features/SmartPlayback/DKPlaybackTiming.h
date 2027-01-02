#pragma once
#include <stdbool.h>
#include <math.h>

// All inputs are seconds. A seek, a stopped clock or a change of slope starts a new window.
typedef struct {
    double wall, media, lastWall, lastMedia, slope;
    unsigned count;
} DKRateWindow;

static inline double DKRateSample(DKRateWindow *w, double wall, double media, bool stable) {
    if (!stable || !isfinite(wall) || !isfinite(media) || media < 0) {
        w->count = 0;
        return NAN;
    }
    double dt = wall - w->lastWall, dp = media - w->lastMedia;
    if (w->count && dt >= 0 && dt < 0.065) return NAN;
    if (!w->count || dt <= 0 || dt > 0.75 || dp <= 0 || dp > 12.0 * dt + 0.08 ||
        (w->count >= 3 && fabs(dp - w->slope * dt) > fmax(0.09, w->slope * dt * 0.38))) {
        w->wall = w->lastWall = wall;
        w->media = w->lastMedia = media;
        w->count = 1;
        return NAN;
    }
    w->lastWall = wall;
    w->lastMedia = media;
    w->count++;
    w->slope = (media - w->media) / (wall - w->wall);
    return w->count >= 4 && wall - w->wall >= 0.60 ? w->slope : NAN;
}

static inline bool DKRateMatches(double measured, double requested) {
    return isfinite(measured) && requested > 0 && fabs(measured - requested) < 0.005;
}

// Near the requested rate, give the clock time to average out a frame of
// timestamp jitter. This is a reason to wait, never a reason to report success.
static inline bool DKRateNeedsMoreTime(double measured, double requested, double reported, double elapsed) {
    if (DKRateMatches(measured, requested)) return false;
    if (fabs(measured - requested) * elapsed < 0.05 && !DKRateMatches(measured, reported))
        return elapsed < 2.4;
    return elapsed < 1.1 && !(reported > 0 && fabs(measured - reported) <= reported * 0.05);
}

// Only a matching real-speed signal and clock can establish a proportional error.
// Never amplify a stall, an unaccepted write or a hard limit such as 10x -> 1.7x.
static inline double DKRateEngineInput(double requested, double configured, double real, double measured) {
    if (!DKRateMatches(configured, requested) || DKRateMatches(real, requested) ||
        !(real >= requested / 1.2 && real <= requested * 1.2) ||
        !(fabs(measured - real) <= fmin(real * 0.05, fabs(real - requested) * 0.35)) || DKRateMatches(measured, requested) ||
        (measured - requested) * (real - requested) <= 0) return requested;
    return requested * requested / real;
}

typedef struct {
    double a, b, issuedAt, interval, previousWall;
    bool pending, starting;
} DKSegmentClock;

typedef enum { DKSegmentWait, DKSegmentJump, DKSegmentLanded, DKSegmentTooShort, DKSegmentFailed } DKSegmentStep;

static inline bool DKSegmentValid(double a, double b, double duration) {
    return isfinite(a) && isfinite(b) && isfinite(duration) && a >= 0 && a < b && b <= duration;
}

// A completion callback alone is not proof of landing. Rearm only inside [A,B).
static inline DKSegmentStep DKSegmentAdvance(DKSegmentClock *c, double wall, double position, double rate, bool playing) {
    if (!playing || !isfinite(position) || position < 0 || !isfinite(rate) || rate <= 0) {
        c->previousWall = 0;
        return DKSegmentWait;
    }
    if (c->pending) {
        if (position >= c->a - 0.05 && position < c->b && position <= c->a + fmax(0.25, rate * (wall - c->issuedAt + 0.06))) {
            c->starting = c->pending = false;
            c->previousWall = wall;
            return DKSegmentLanded;
        }
        return wall - c->issuedAt > 2.5 ? DKSegmentFailed : DKSegmentWait;
    }
    double delta = wall - c->previousWall;
    if (c->previousWall > 0 && delta > 0.006 && delta < 0.25)
        c->interval = c->interval > 0 ? 0.8 * c->interval + 0.2 * delta : delta;
    c->previousWall = wall;
    if (c->b - c->a < rate * fmax(0.18, 2.2 * c->interval)) return DKSegmentTooShort;
    if (c->starting || position >= c->b || position < c->a - 0.05) {
        c->pending = true;
        c->issuedAt = wall;
        return DKSegmentJump;
    }
    return DKSegmentWait;
}

// The foreground policy is armed only by didEnterBackground, including duplicate scene/app events.
typedef struct { bool armed, returning, backgroundAudio; } DKReturnGuard;
static inline void DKReturnArm(DKReturnGuard *guard, bool backgroundAudio) {
    guard->armed = true;
    guard->returning = false;
    guard->backgroundAudio = backgroundAudio;
}
static inline bool DKReturnBlocks(DKReturnGuard guard, bool sameSession, bool inBackground) {
    return guard.armed && sameSession && (guard.returning || !inBackground || !guard.backgroundAudio);
}
static inline void DKReturnRelease(DKReturnGuard *guard) {
    guard->armed = guard->returning = guard->backgroundAudio = false;
}
