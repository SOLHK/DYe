#ifndef DKDockMotion_h
#define DKDockMotion_h

#include <math.h>

// p=0 is the open capsule, p=1 the compact Dock. Distances are UIKit points,
// velocities/accelerations use seconds, and x runs from left (0) to right (1).
typedef enum {
    DKDockRest, DKDockContact, DKDockTracking, DKDockReversing,
    DKDockCoasting, DKDockRebounding, DKDockSettling
} DKDockPhase;

typedef struct {
    double progress, velocity, acceleration;
    double shellY, shellVelocity, shellAcceleration;
    double strain, leftStrain, centerStrain, rightStrain;
    double iconLagY, pillLagY, highlightX, highlight, originX, directionBlend;
    double fingerY, fingerVelocity, fingerAcceleration;
    DKDockPhase phase;
    int settled;
} DKDockFrame;

typedef struct { double x, v, a; } DKDockAxis;

typedef struct {
    DKDockFrame frame;
    DKDockAxis progress, shell, icon, pill;
    double macroGoal, grabProgress, grabShell, grabStrain, grip;
    double rawY, pullY, directionAnchor, sampleTime, fingerVelocity, fingerAcceleration;
    double previousSampleInterval, sampleInterval, sampleStart, sampleElapsed, previousTargetDelta;
    double releaseSpeed, coastVelocity, releaseStrain, visualTime, lastInputTime;
    int siriai, held, direction, bridgingJump;
} DKDockMotion;

static inline double DKDockLimit(double value, double low, double high) {
    return fmax(low, fmin(value, high));
}

// Display timestamps identify actual refreshes. A predicted target timestamp
// may move backwards when ProMotion changes cadence, so only use its interval
// for the first refresh after waking the link.
static inline double DKDockFrameDelta(double *previous, double timestamp, double target) {
    double fallback = target - timestamp;
    if (!isfinite(fallback) || fallback < 1.0 / 240.0 || fallback > 1.0 / 24.0)
        fallback = 1.0 / 120.0;
    if (!isfinite(timestamp) || timestamp <= *previous) return fallback;
    double dt = *previous > 0.0 ? timestamp - *previous : fallback;
    *previous = timestamp;
    return fmin(dt, 0.25);
}

// Compare against the last pose actually submitted to CA. Accumulated small
// movements eventually cross the threshold; a velocity-only decay does not
// repaint every layer or trigger UIKit layout.
static inline int DKDockVisibleFrameChanged(DKDockFrame old, DKDockFrame next) {
    return fabs(next.progress - old.progress) > 0.00006
        || fabs(next.shellY - old.shellY) > 0.012
        || fabs(next.strain - old.strain) > 0.0015
        || fabs(next.leftStrain - old.leftStrain) > 0.002
        || fabs(next.centerStrain - old.centerStrain) > 0.002
        || fabs(next.rightStrain - old.rightStrain) > 0.002
        || fabs(next.iconLagY - old.iconLagY) > 0.012
        || fabs(next.pillLagY - old.pillLagY) > 0.012
        || fabs(next.highlight - old.highlight) > 0.0015
        || fabs(next.directionBlend - old.directionBlend) > 0.0004
        || ((fmax(old.highlight, next.highlight) > 0.002)
            && (fabs(next.highlightX - old.highlightX) > 0.0003
                || fabs(next.originX - old.originX) > 0.0003));
}

// Saturation limits inertial load, then velocity and displacement are integrated
// from the same acceleration. A substep of at most 1/240 s resolves the stiffest
// contact spring. A release changes its driving force without rewriting x or v.
static inline void DKDockAdvanceAxis(DKDockAxis *axis, double goal, double w, double damping,
                                     double maxV, double maxA, double drivingV, double dt) {
    double acceleration = w * w * (goal - axis->x) + 2.0 * damping * w * (drivingV - axis->v);
    double desiredV = DKDockLimit(axis->v + dt * acceleration, -maxV, maxV);
    double nextV = axis->v + DKDockLimit(desiredV - axis->v, -maxA * dt, maxA * dt);
    axis->a = (nextV - axis->v) / dt;
    axis->x += 0.5 * dt * (axis->v + nextV);
    axis->v = nextV;
}

static inline double DKDockBlend(double from, double to, double dt, double tau) {
    return from + (to - from) * (-expm1(-dt / tau));
}

// A held capsule advances by the live target displacement. The small residual
// damps sampling noise (<4% of a step at 120Hz), rather than allowing a free
// spring to chase the finger. Braking distance near the outer rails bounds
// exceptional input discontinuities without clipping velocity on reversal.
static inline void DKDockTrackProgress(DKDockMotion *m, double dt) {
    DKDockAxis *p = &m->progress;
    double target = m->macroGoal;
    m->sampleElapsed += dt;
    if (m->sampleInterval > 1.25 * dt && m->sampleElapsed < m->sampleInterval) {
        // A 60Hz pan driving a 120Hz screen otherwise consumes almost its
        // entire displacement on one tick and stands still on the next.
        // Spread a corroborated, same-direction sample over the available
        // refreshes. Never extrapolate beyond the finger or delay a reversal.
        double remaining = 1.0 - m->sampleElapsed / m->sampleInterval;
        target -= DKDockLimit((target - m->sampleStart) * remaining, -0.012, 0.012);
    }
    double gap = target - p->x;
    double aMax = m->siriai ? 1750.0 : 2000.0;
    double vMax = m->siriai ? 38.0 : 42.0;
    if (m->bridgingJump) {
        // The 42pt host pan can first be delivered at its endpoint. In that
        // case there were no intervening touch samples to transport. Traverse
        // that one missing segment on the existing display driver.
        dt = fmin(dt, 1.0 / 30.0);
        aMax = m->siriai ? 205.0 : 240.0;
        vMax = m->siriai ? 9.5 : 11.0;
        double stoppingSpeed = 2.0 * fabs(gap) / (dt + sqrt(dt * dt + 2.0 * fabs(gap) / aMax));
        vMax = fmin(vMax, stoppingSpeed);
    }
    double distance = fmax(0.0, gap >= 0.0 ? 1.10 - p->x : p->x + 0.11);
    double brakeV = 2.0 * distance / (dt + sqrt(dt * dt + 2.0 * distance / aMax));
    double limit = fmin(vMax, brakeV);
    double wanted = gap * (-expm1(-dt / (m->siriai ? 0.0024 : 0.0019))) / dt;
    wanted = DKDockLimit(wanted, -limit, limit);
    double previous = p->v;
    p->v += DKDockLimit(wanted - p->v, -aMax * dt, aMax * dt);
    p->a = (p->v - previous) / dt;
    p->x += p->v * dt;
    if (fabs(target - p->x) < 0.012 && fabs(p->v) < 2.5) m->bridgingJump = 0;
}

static inline void DKDockMotionReset(DKDockMotion *m, int siriai, double progress) {
    DKDockMotion zero = {0};
    *m = zero;
    double p = isfinite(progress) ? DKDockLimit(progress, 0.0, 1.0) : 0.0;
    m->siriai = !!siriai;
    m->progress.x = m->frame.progress = m->macroGoal = p;
    m->grip = m->frame.originX = m->frame.highlightX = 0.5;
    m->frame.directionBlend = p >= 0.5 ? 0.0 : 1.0;
    m->frame.phase = DKDockRest;
    m->frame.settled = 1;
}

static inline void DKDockMotionBegin(DKDockMotion *m, double presentedProgress,
                                     double presentedShellY, double gripX01) {
    int wasAtRest = m->frame.phase == DKDockRest;
    if (isfinite(presentedProgress))
        m->progress.x = DKDockLimit(presentedProgress, -0.11, 1.11);
    if (isfinite(presentedShellY)) {
        double shift = DKDockLimit(presentedShellY, -7.5, 5.5) - m->shell.x;
        m->shell.x += shift;
        m->icon.x += shift;
        m->pill.x += shift;
    }
    m->frame.progress = m->macroGoal = m->grabProgress = m->progress.x;
    m->frame.shellY = m->grabShell = m->shell.x;
    m->grabStrain = m->frame.strain;
    m->grip = isfinite(gripX01) ? DKDockLimit(gripX01, 0.0, 1.0) : 0.5;
    if (wasAtRest) {
        m->frame.originX = m->frame.highlightX = m->grip;
        // The two choreography curves share their endpoints. Preselect the
        // natural departure direction while their outlines are still equal.
        if (m->progress.x == 0.0 || m->progress.x == 1.0)
            m->frame.directionBlend = m->progress.x;
    }
    m->held = 1;
    m->rawY = m->pullY = m->fingerVelocity = m->fingerAcceleration = m->sampleTime = 0.0;
    m->directionAnchor = 0.0;
    m->bridgingJump = 0;
    m->previousSampleInterval = m->sampleInterval = m->previousTargetDelta = 0.0;
    m->sampleElapsed = 0.0;
    m->lastInputTime = m->visualTime;
    m->coastVelocity = 0.0;
    m->direction = 0;
    m->frame.phase = DKDockContact;
    m->frame.settled = 0;
}

static inline void DKDockMotionInput(DKDockMotion *m, double macroTarget, double translationY,
                                     double velocityY, double gripX01, double sampleTimestamp) {
    if (!m->held || !isfinite(macroTarget) || !isfinite(translationY)) return;
    if (m->sampleTime > 0.0 && isfinite(sampleTimestamp) && sampleTimestamp < m->sampleTime) return;
    double delta = translationY - m->rawY;
    double dt = m->sampleTime > 0.0 && isfinite(sampleTimestamp)
        ? DKDockLimit(sampleTimestamp - m->sampleTime, 0.001, 0.12) : 1.0 / 120.0;
    double speed = isfinite(velocityY) ? velocityY : delta / dt;
    speed = DKDockLimit(speed, -2500.0, 2500.0);
    double last = m->fingerVelocity;
    m->fingerVelocity = DKDockBlend(last, speed, dt, 0.024);
    m->fingerAcceleration = DKDockLimit((m->fingerVelocity - last) / dt, -18000.0, 18000.0);
    double target = DKDockLimit(macroTarget, -0.06, 1.05);
    double change = target - m->macroGoal;
    if ((fabs(change) > 0.60 || (m->sampleTime == 0.0 && fabs(change) > 0.45))
        && fabs(target - m->progress.x) > 0.45) {
        m->bridgingJump = 1;
    } else if (change * m->previousTargetDelta < 0.0) {
        m->bridgingJump = 0;
    }
    double interval = m->sampleTime > 0.0 ? sampleTimestamp - m->sampleTime : 0.0;
    m->sampleInterval = (interval >= 1.0 / 240.0 && interval <= 1.0 / 24.0
                         && fabs(interval - m->previousSampleInterval) < 0.25 * interval
                         && change * m->previousTargetDelta > 0.0)
        ? interval : 0.0;
    m->previousSampleInterval = interval;
    m->previousTargetDelta = change;
    m->sampleStart = m->progress.x;
    m->sampleElapsed = 0.0;
    if (isfinite(sampleTimestamp)) m->sampleTime = sampleTimestamp;
    m->lastInputTime = m->visualTime;
    m->macroGoal = target;
    m->pullY = DKDockLimit(m->pullY + delta, -48.0, 48.0);
    m->rawY = translationY;
    if (isfinite(gripX01)) m->grip = DKDockLimit(gripX01, 0.0, 1.0);
    // Direction needs a real finger delta; delivery of the same sample cannot
    // reverse the phase. Detect a reversal before the shell has to turn around.
    double signedTravel = translationY - m->directionAnchor;
    if ((!m->direction && fabs(signedTravel) >= 0.12)
        || (m->direction && m->direction * signedTravel <= -0.55)) {
        m->frame.phase = m->direction ? DKDockReversing : DKDockTracking;
        m->direction = signedTravel < 0.0 ? -1 : 1;
        m->directionAnchor = translationY;
    } else if (m->direction * signedTravel > 0.0) {
        m->directionAnchor = translationY;
    }
    m->frame.settled = 0;
}

static inline void DKDockMotionRelease(DKDockMotion *m, double endpoint, double velocityY, int cancelled) {
    m->held = 0;
    m->macroGoal = endpoint >= 0.5 ? 1.0 : 0.0;
    double speed = isfinite(velocityY) ? DKDockLimit(velocityY, -2500.0, 2500.0) : m->fingerVelocity;
    if (cancelled) speed *= 0.32;
    m->releaseSpeed = fabs(speed);
    // Feed a short, exponentially dissipating drive into the existing springs.
    // A quick lift after the micro/macro handoff must not manufacture new strain.
    m->coastVelocity = speed;
    m->releaseStrain = fmin(1.0, 3.0 * fabs(m->frame.strain));
    m->frame.phase = fabs(m->coastVelocity) >= 110.0 ? DKDockCoasting : DKDockRebounding;
    m->frame.settled = 0;
}

// A quadratic Bezier cross-section interpolates the left, center and right
// spring samples. Its slope is continuous across the selected pill and rim.
static inline double DKDockEdgeOffset(DKDockFrame frame, double x01, int bottom) {
    double x = DKDockLimit(x01, 0.0, 1.0), a = 1.0 - x;
    double local = a * a * frame.leftStrain + 2.0 * a * x * frame.centerStrain + x * x * frame.rightStrain;
    return local * (bottom ? 0.75 : -2.35);
}

static inline int DKDockAxisQuiet(DKDockAxis a, double goal, double positionEpsilon, double velocityEpsilon) {
    return fabs(a.x - goal) < positionEpsilon && fabs(a.v) < velocityEpsilon;
}

static inline DKDockFrame DKDockMotionStep(DKDockMotion *m, double realDt) {
    DKDockFrame *f = &m->frame;
    if (!isfinite(realDt) || realDt <= 0.0 || f->settled) return *f;
    // After suspension the owner resets its clock. Even if it cannot, do no
    // more than 60 physics substeps on a foreground callback.
    double elapsed = fmin(realDt, 0.25);
    int steps = (int)ceil(elapsed * 240.0 - 1e-10);
    if (steps < 1) steps = 1;
    double h = elapsed / steps;
    int siri = m->siriai;
    double speedMix = fmin(m->releaseSpeed / 1150.0, 1.0);
    double macroW = (siri ? 11.0 : 13.1) + 2.0 * speedMix;
    double macroZ = (siri ? 0.94 : 0.92) - 0.035 * speedMix;
    if (m->held) DKDockTrackProgress(m, elapsed);

    double moved = fabs(m->macroGoal - m->grabProgress);
    double u = DKDockLimit((moved - 0.045) / 0.34, 0.0, 1.0);
    double handoff = 1.0 - u * u * (3.0 - 2.0 * u);
    double load = tanh(-m->pullY / (siri ? 30.0 : 23.0));
    double heldStrain = m->held ? (m->grabStrain + load) * handoff : 0.0;
    double strainGoal = heldStrain;
    double rateWeight = handoff * fmin(1.0, fabs(load) * 4.0);
    double elasticY = -(siri ? 2.4 : 3.6) * load - (siri ? 0.40 : 0.85) * load * load;
    double shellGoal = m->held ? DKDockLimit((m->grabShell + elasticY) * handoff, -5.3, 3.5) : 0.0;
    double directionGoal = m->held
        ? (m->direction ? (m->direction > 0 ? 1.0 : 0.0) : f->directionBlend)
        : (m->macroGoal == 0.0 ? 1.0 : 0.0);
    double iconGoal = 0.0, pillGoal = 0.0;
    for (int step = 0; step < steps; ++step) {
        m->visualTime += h;
        // Decaying stale input never drives a stationary finger indefinitely.
        double age = m->visualTime - m->lastInputTime;
        if (!m->held || age > 0.042) {
            m->fingerVelocity *= exp(-h / 0.038);
            m->fingerAcceleration *= exp(-h / 0.022);
        }
        double coast = m->coastVelocity;
        m->coastVelocity *= exp(-h / (siri ? 0.042 : 0.032));
        double gap = m->macroGoal - m->progress.x;
        double drive = (!m->held && gap * coast < 0.0)
            ? DKDockLimit(-coast / 1150.0, -0.85, 0.85) * fmin(1.0, fabs(gap) * 4.0) : 0.0;
        if (!m->held) {
            double v = m->progress.v;
            double room = v > 0.0 ? 1.035 - m->progress.x : m->progress.x + 0.045;
            double braking = v * v / (2.0 * fmax(0.0003, room));
            double normalLimit = siri ? 77.0 : 105.0;
            if (braking > normalLimit) {
                // A mid-stroke flick may release at the finger's full speed.
                // Spend the remaining travel braking before the endpoint rail.
                double limit = fmin(siri ? 1750.0 : 2000.0, braking);
                double duration = fmin(h, fabs(v) / limit);
                double next = v - copysign(limit * duration, v);
                m->progress.x += 0.5 * (v + next) * duration;
                m->progress.a = (next - v) / h;
                m->progress.v = next;
            } else {
                DKDockAdvanceAxis(&m->progress, m->macroGoal, macroW, macroZ,
                                  siri ? 4.4 : 6.0, normalLimit, drive, h);
            }
        }
        DKDockAdvanceAxis(&m->shell, shellGoal, m->held ? (siri ? 37.0 : 46.0) : (siri ? 14.0 : 17.0),
                          m->held ? 0.98 : 0.88, siri ? 56.0 : 76.0, siri ? 1500.0 : 2100.0,
                          m->held ? 0.0 : DKDockLimit(coast * m->releaseStrain * 0.017, -14.0, 14.0), h);

        f->originX = DKDockBlend(f->originX, m->grip, h, siri ? 0.065 : 0.043);
        double dynamicStrain = m->held ? -rateWeight * ((siri ? 0.075 : 0.105) * tanh(m->fingerVelocity / 650.0)
                                          + (siri ? 0.02 : 0.035) * tanh(m->fingerAcceleration / 8000.0)) : 0.0;
        strainGoal = DKDockLimit(heldStrain + dynamicStrain, -1.0, 1.0);
        f->strain = DKDockBlend(f->strain, strainGoal, h, m->held ? (siri ? 0.028 : 0.018) : (siri ? 0.096 : 0.078));
        // The nearest edge is loaded first; force reaching the far side is
        // weaker and delayed. Mirrored grips have exactly mirrored responses.
        double *samples[] = { &f->leftStrain, &f->centerStrain, &f->rightStrain };
        for (int i = 0; i < 3; ++i) {
            double distance = fabs(0.5 * i - f->originX);
            double weight = 0.16 + 0.84 * exp(-distance * distance / (siri ? 0.22 : 0.16));
            double tau = (siri ? 0.024 : 0.014) + distance * (siri ? 0.072 : 0.052);
            *samples[i] = DKDockBlend(*samples[i], f->strain * weight, h, tau);
        }
        iconGoal = m->shell.x - (siri ? 0.10 : 0.18) * f->strain;
        pillGoal = m->shell.x + (siri ? 0.10 : 0.15) * f->strain;
        DKDockAdvanceAxis(&m->icon, iconGoal, siri ? 33.0 : 40.0, 0.97, 85.0, 2400.0, 0.0, h);
        DKDockAdvanceAxis(&m->pill, pillGoal, siri ? 28.0 : 34.0, 0.93, 85.0, 2400.0, 0.0, h);
        f->highlightX = DKDockBlend(f->highlightX, f->originX, h, siri ? 0.050 : 0.031);
        f->directionBlend = DKDockBlend(f->directionBlend, directionGoal, h, siri ? 0.083 : 0.063);
    }
    f->progress = m->progress.x;
    f->velocity = m->progress.v;
    f->acceleration = m->progress.a;
    f->shellY = m->shell.x;
    f->shellVelocity = m->shell.v;
    f->shellAcceleration = m->shell.a;
    f->fingerY = m->rawY;
    f->fingerVelocity = m->fingerVelocity;
    f->fingerAcceleration = m->fingerAcceleration;
    f->iconLagY = 1.4 * tanh((m->icon.x - m->shell.x) / 1.4);
    f->pillLagY = 1.7 * tanh((m->pill.x - m->shell.x) / 1.7);
    f->highlight = DKDockLimit(0.78 * fabs(f->strain) + 0.15 * fabs(f->shellVelocity) / 45.0
                               + 0.07 * fabs(f->velocity) / 3.5, 0.0, 1.0);

    if (m->held && f->phase == DKDockReversing) {
        int macroLeads = handoff < 0.4 || fabs(m->macroGoal - f->progress) > 0.025;
        int turned = macroLeads ? m->direction * f->velocity < -0.015
                                : m->direction * f->shellVelocity > 0.02;
        if (turned) f->phase = DKDockTracking;
    }
    if (!m->held) {
        if (f->phase == DKDockCoasting && fabs(m->coastVelocity) < 75.0) f->phase = DKDockRebounding;
        if (f->phase == DKDockRebounding && fabs(f->progress - m->macroGoal) < 0.035
            && fabs(f->velocity) < 0.28 && fabs(f->shellY) < 0.42) f->phase = DKDockSettling;
    }
    if (DKDockAxisQuiet(m->progress, m->macroGoal, 0.00016, 0.003)
        && DKDockAxisQuiet(m->shell, shellGoal, 0.003, 0.045)
        && DKDockAxisQuiet(m->icon, iconGoal, 0.003, 0.045)
        && DKDockAxisQuiet(m->pill, pillGoal, 0.003, 0.045)
        && fabs(f->strain - strainGoal) < 0.0004
        && fabs(f->originX - m->grip) < 0.0004 && fabs(f->highlightX - m->grip) < 0.0004
        && fabs(f->directionBlend - directionGoal) < 0.0004
        && fabs(m->coastVelocity) < 0.08 && fabs(m->fingerVelocity) < 0.08) {
        // Edge waves are independent. Do not stop the display link while a far
        // side still approaches its equilibrium.
        double *samples[] = { &f->leftStrain, &f->centerStrain, &f->rightStrain };
        int quiet = 1;
        for (int i = 0; i < 3; ++i) {
            double distance = 0.5 * i - m->grip;
            double final = strainGoal * (0.16 + 0.84 * exp(-distance * distance / (siri ? 0.22 : 0.16)));
            if (fabs(*samples[i] - final) > 0.0005) quiet = 0;
        }
        if (quiet) {
            f->settled = 1;
            if (m->held && f->phase == DKDockReversing) f->phase = DKDockTracking;
            if (!m->held) {
                double p = m->macroGoal;
                DKDockMotionReset(m, siri, p);
                m->frame.directionBlend = directionGoal;
            }
        }
    }
    return m->frame;
}

#endif
