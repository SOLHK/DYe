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
typedef struct { double time, target, pull; } DKDockTargetSample;

typedef struct {
    DKDockFrame frame;
    DKDockAxis progress, shell, icon, pill;
    double macroGoal, grabProgress, grabShell, grabStrain, grip;
    double rawY, pullY, directionAnchor, sampleTime, fingerVelocity, fingerAcceleration;
    double directionTarget, directionReverseTravel, targetVelocity, continuousConfidence;
    DKDockTargetSample samples[5];
    int sampleCount, targetDirection, directionDriveSign;
    double inputPeriod, sampleElapsed, lastSampledTarget, lastShellGoal;
    double releaseSpeed, coastVelocity, releaseStrain, visualTime, lastInputTime, lastTurnTime;
    int siriai, held, direction;
} DKDockMotion;

static inline double DKDockLimit(double value, double low, double high) {
    return fmax(low, fmin(value, high));
}

// Direction choreography shares exact endpoints (p=0 and p=1). Outside interior
// progress or active endpoint overtravel, directionBlend has zero visual effect.
static inline double DKDockDirectionBlendVisibleWeight(double progress) {
    if (!isfinite(progress)) return 0.0;
    double p01 = DKDockLimit(progress, 0.0, 1.0);
    double interior = 4.0 * p01 * (1.0 - p01);
    double overtravel = fabs(progress - p01);
    return fmin(1.0, interior + 6.0 * overtravel);
}

// The top navigation follows the published pose with a small excursion. Both
// expanded and compact rest positions coincide with the host's original frame.
static inline double DKDockTopBarTranslation(double progress, double shellY) {
    double p = DKDockLimit(progress, 0.0, 1.0);
    return 6.0 * p * (1.0 - p) + 0.8 * tanh(shellY / 4.0);
}

// Display timestamps identify actual refreshes. A predicted target timestamp
// may move backwards on a cadence switch. Use its interval to bound the work
// on the first frame after a stall; the latest finger position remains the target.
static inline double DKDockFrameDelta(double *previous, double timestamp, double target) {
    double fallback = target - timestamp;
    if (!isfinite(fallback) || fallback < 1.0 / 240.0 || fallback > 1.0 / 24.0)
        fallback = 1.0 / 120.0;
    if (!isfinite(timestamp) || timestamp <= *previous) return fallback;
    double dt = *previous > 0.0 ? timestamp - *previous : fallback;
    *previous = timestamp;
    return fmin(dt, fmax(1.0 / 30.0, 2.0 * fallback));
}

// Compare against the last pose actually submitted to CA. Accumulated small
// movements eventually cross the threshold; a velocity-only decay or an
// endpoint-invisible directionBlend change does not repaint every layer.
static inline int DKDockVisibleFrameChanged(DKDockFrame old, DKDockFrame next) {
    double dirWeight = fmax(DKDockDirectionBlendVisibleWeight(old.progress),
                            DKDockDirectionBlendVisibleWeight(next.progress));
    double rimPeak = fmax(old.highlight, next.highlight);
    double strainPeak = fmax(fabs(old.strain), fabs(next.strain));
    return fabs(next.progress - old.progress) > 0.00008
        || fabs(next.shellY - old.shellY) > 0.015
        || fabs(next.strain - old.strain) > 0.003
        || fabs(next.leftStrain - old.leftStrain) > 0.0035
        || fabs(next.centerStrain - old.centerStrain) > 0.0035
        || fabs(next.rightStrain - old.rightStrain) > 0.0035
        || fabs(next.iconLagY - old.iconLagY) > 0.015
        || fabs(next.pillLagY - old.pillLagY) > 0.015
        || fabs(next.highlight - old.highlight) > 0.003
        || (dirWeight > 1e-4 && fabs(next.directionBlend - old.directionBlend) * dirWeight > 0.0005)
        || ((rimPeak > 0.004 || strainPeak > 0.005)
            && (fabs(next.highlightX - old.highlightX) > 0.0005
                || fabs(next.originX - old.originX) > 0.0005));
}

// Separate visible Dock-body motion from low-amplitude optical/internal tails.
// Layout maintenance (deferred text measurement, badges, native slider commit)
// only needs to wait while the finger is down or the Dock outline is moving.
static inline int DKDockMotionDefersLayout(const DKDockMotion *m) {
    if (!m || m->frame.settled) return 0;
    if (m->held) return 1;
    if (fabs(m->progress.x - m->macroGoal) > 0.004 || fabs(m->progress.v) > 0.04) return 1;
    if (fabs(m->shell.x) > 0.25 || fabs(m->shell.v) > 1.20) return 1;
    double dirWeight = DKDockDirectionBlendVisibleWeight(m->progress.x);
    double dirGoal = m->macroGoal == 0.0 ? 1.0 : 0.0;
    if (dirWeight > 0.02 && fabs(m->frame.directionBlend - dirGoal) * dirWeight > 0.005) return 1;
    return 0;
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

static inline DKDockTargetSample DKDockSampleAt(const DKDockMotion *m, double time) {
    DKDockTargetSample sampled = m->samples[0];
    for (int i = 1; i < m->sampleCount; ++i) {
        DKDockTargetSample a = m->samples[i - 1], b = m->samples[i];
        double fraction = DKDockLimit((time - a.time) / (b.time - a.time), 0.0, 1.0);
        sampled.target = a.target + fraction * (b.target - a.target);
        sampled.pull = a.pull + fraction * (b.pull - a.pull);
        if (time <= b.time) break;
    }
    return sampled;
}

// A held capsule advances by the live target displacement. Smooth continuous
// drags carry target-velocity awareness inside the braking envelope so fast
// swipes stay glued to the finger, while single-packet jumps and abnormal steps
// remain bounded by the base velocity/acceleration budget.
static inline void DKDockTrackProgress(DKDockMotion *m, double dt, double presentationTime) {
    DKDockAxis *p = &m->progress;
    double target = m->macroGoal;
    m->sampleElapsed += dt;
    if (m->sampleCount >= 3 && m->inputPeriod > 1.18 * dt) {
        // Evaluate the same measured trajectory at each presentation time.
        // Adjacent packets can be 8, 16 or 25ms apart within one steady pan.
        double now = isfinite(presentationTime) ? presentationTime : m->sampleTime + m->sampleElapsed;
        double measured = DKDockSampleAt(m, now - m->inputPeriod).target;
        target -= DKDockLimit(target - measured, -0.028, 0.028);
        if (m->targetDirection > 0) target = fmax(target, m->lastSampledTarget);
        if (m->targetDirection < 0) target = fmin(target, m->lastSampledTarget);
    }
    m->lastSampledTarget = target;
    double gap = target - p->x;
    dt = fmin(dt, 1.0 / 30.0);
    // Decay continuous feedforward quickly once new touch samples stop arriving
    // so a stationary hold brakes cleanly without overshooting.
    double staleWindow = fmax(0.026, 1.8 * m->inputPeriod);
    if (m->sampleElapsed > staleWindow) {
        m->targetVelocity *= exp(-dt / 0.014);
        m->continuousConfidence *= exp(-dt / 0.018);
    }
    double vFeed = (gap * m->targetVelocity > 0.0) ? (m->continuousConfidence * m->targetVelocity) : 0.0;
    double aMax = m->siriai ? 205.0 : 240.0;
    double vMax = m->siriai ? 6.3 : 10.25;
    double braking = m->siriai ? 280.0 : 340.0;
    if (m->continuousConfidence > 0.001) {
        double contCap = m->siriai ? 8.2 : 12.2;
        vMax = fmax(vMax, fmin(contCap, fabs(m->targetVelocity) + 1.8 * m->continuousConfidence));
        aMax += m->continuousConfidence * (m->siriai ? 280.0 : 320.0);
        braking += m->continuousConfidence * (m->siriai ? 300.0 : 340.0);
    }
    double turnAge = m->visualTime - m->lastTurnTime;
    if (turnAge < 0.050) {
        // Match a genuine reversal without increasing the cruise speed or
        // spending several frames travelling in the old direction.
        double energy = fmin(1.0, fabs(m->fingerAcceleration) / 2500.0);
        double gain = energy * (1.0 - turnAge / 0.050);
        aMax += 480.0 * gain;
        braking += 480.0 * gain;
    }
    if (gap * p->v < 0) aMax = braking;
    double distance = fabs(gap);
    double brakeRel = 2.0 * distance / (dt + sqrt(dt * dt + 2.0 * distance / braking));
    double limit = fmin(vMax, fabs(vFeed) + brakeRel);
    double wanted = gap * (-expm1(-dt / (m->siriai ? 0.0024 : 0.0019))) / dt;
    wanted = DKDockLimit(wanted, -limit, limit);
    double previous = p->v;
    p->v += DKDockLimit(wanted - p->v, -aMax * dt, aMax * dt);
    p->a = (p->v - previous) / dt;
    p->x += p->v * dt;
}

static inline void DKDockMotionReset(DKDockMotion *m, int siriai, double progress) {
    DKDockMotion zero = {0};
    *m = zero;
    double p = isfinite(progress) ? DKDockLimit(progress, 0.0, 1.0) : 0.0;
    m->siriai = !!siriai;
    m->progress.x = m->frame.progress = m->macroGoal = p;
    m->grip = m->frame.originX = m->frame.highlightX = 0.5;
    m->frame.directionBlend = p >= 0.5 ? 0.0 : 1.0;
    m->directionTarget = m->frame.directionBlend;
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
    m->lastShellGoal = m->shell.x;
    m->grabStrain = m->frame.strain;
    m->grip = isfinite(gripX01) ? DKDockLimit(gripX01, 0.0, 1.0) : 0.5;
    if (wasAtRest) {
        m->frame.originX = m->frame.highlightX = m->grip;
        // The two choreography curves share their endpoints. Preselect the
        // natural departure direction while their outlines are still equal.
        if (m->progress.x == 0.0 || m->progress.x == 1.0)
            m->frame.directionBlend = m->progress.x;
    }
    m->directionTarget = m->frame.directionBlend;
    m->directionReverseTravel = 0.0;
    m->directionDriveSign = 0;
    m->targetVelocity = 0.0;
    m->continuousConfidence = 0.0;
    m->held = 1;
    m->rawY = m->pullY = m->fingerVelocity = m->fingerAcceleration = m->sampleTime = 0.0;
    m->directionAnchor = 0.0;
    m->sampleCount = m->targetDirection = 0;
    m->sampleElapsed = m->inputPeriod = 0.0;
    m->lastSampledTarget = m->macroGoal;
    m->lastInputTime = m->visualTime;
    m->coastVelocity = 0.0;
    m->direction = 0;
    m->lastTurnTime = -1.0;
    m->frame.phase = DKDockContact;
    m->frame.settled = 0;
}

static inline void DKDockMotionInput(DKDockMotion *m, double macroTarget, double translationY,
                                     double velocityY, double gripX01, double sampleTimestamp) {
    if (!m->held || !isfinite(macroTarget) || !isfinite(translationY)) return;
    if (m->sampleTime > 0.0 && isfinite(sampleTimestamp) && sampleTimestamp < m->sampleTime) return;
    double delta = translationY - m->rawY;
    int hasInterval = m->sampleTime > 0.0 && isfinite(sampleTimestamp) && sampleTimestamp > m->sampleTime;
    double interval = hasInterval ? (sampleTimestamp - m->sampleTime) : 0.0;
    double dt = hasInterval ? DKDockLimit(interval, 0.001, 0.12) : 1.0 / 120.0;
    // Prefer real timestamped displacement rate once a second touch sample arrives
    // so UIKit pan-recognizer smoothing is not filtered a second time.
    double speed = (hasInterval && interval >= 0.001 && interval <= 0.12 && fabs(delta) > 1e-6)
        ? (delta / dt)
        : (isfinite(velocityY) ? velocityY : delta / dt);
    speed = DKDockLimit(speed, -2500.0, 2500.0);
    double last = m->fingerVelocity;
    m->fingerVelocity = DKDockBlend(last, speed, dt, 0.014);
    m->fingerAcceleration = DKDockLimit((m->fingerVelocity - last) / dt, -18000.0, 18000.0);
    double target = DKDockLimit(macroTarget, -0.06, 1.05);
    double change = target - m->macroGoal;
    int direction = change > 0.0 ? 1 : (change < 0.0 ? -1 : 0);
    int reversedDir = (direction && m->targetDirection && direction != m->targetDirection);
    if (interval > 1.0 / 20.0 || reversedDir) {
        m->sampleCount = 0;
        m->lastSampledTarget = m->progress.x;
        m->targetVelocity = 0.0;
        if (interval > 1.0 / 20.0) m->continuousConfidence = 0.0;
        else m->continuousConfidence *= 0.65;
    }
    if (hasInterval && interval >= 1.0 / 240.0 && interval <= 1.0 / 24.0) {
        double rawRate = change / interval;
        double maxStep = m->siriai ? 0.16 : 0.24;
        double maxRate = m->siriai ? 9.5 : 13.5;
        double slopeBound = (m->siriai ? 0.016 : 0.025) * fmax(fabs(delta), 0.5) + 0.015;
        int consistent = fabs(change) <= maxStep && fabs(rawRate) <= maxRate
            && fabs(change) <= slopeBound && (interval <= 1.0 / 42.0 || m->sampleCount >= 2);
        if (consistent) {
            if (m->continuousConfidence <= 0.001 || m->targetVelocity * rawRate < 0.0) {
                m->targetVelocity = rawRate;
            } else {
                m->targetVelocity = DKDockBlend(m->targetVelocity, rawRate, interval, 0.008);
            }
            m->continuousConfidence = DKDockBlend(m->continuousConfidence, 1.0, interval, 0.014);
        } else {
            m->targetVelocity = 0.0;
            m->continuousConfidence = 0.0;
        }
    } else if (!hasInterval || interval > 1.0 / 20.0) {
        m->targetVelocity = 0.0;
        m->continuousConfidence = 0.0;
    }
    if (direction) m->targetDirection = direction;
    m->pullY = DKDockLimit(m->pullY + delta, -48.0, 48.0);
    if (interval >= 1.0 / 240.0 && interval <= 1.0 / 24.0) {
        // Keep a short memory of the widest recent delivery interval. This
        // absorbs jitter without discarding valid samples at a cadence switch.
        m->inputPeriod = fmax(interval, m->inputPeriod * exp(-interval / 0.45));
    } else if (interval > 1.0 / 20.0) m->inputPeriod = 0.0;
    if (isfinite(sampleTimestamp) && sampleTimestamp > 0.0) {
        if (m->sampleCount && sampleTimestamp == m->samples[m->sampleCount - 1].time)
            --m->sampleCount;
        if (m->sampleCount == 5) {
            for (int i = 1; i < 5; ++i) m->samples[i - 1] = m->samples[i];
            --m->sampleCount;
        }
        m->samples[m->sampleCount++] = (DKDockTargetSample){sampleTimestamp, target, m->pullY};
    }
    m->sampleElapsed = 0.0;
    if (isfinite(sampleTimestamp)) m->sampleTime = sampleTimestamp;
    m->lastInputTime = m->visualTime;
    m->macroGoal = target;
    m->rawY = translationY;
    if (isfinite(gripX01)) m->grip = DKDockLimit(gripX01, 0.0, 1.0);
    // Advance held direction choreography strictly by real displacement consumed.
    // A small reverse (e.g. 3pt) nudges choreography proportionally instead of
    // launching a full autonomous 0->1 width expansion after the finger stops.
    if (fabs(delta) > 1e-6) {
        int driveSign = delta > 0.0 ? 1 : -1;
        if (driveSign != m->directionDriveSign) {
            m->directionDriveSign = driveSign;
            m->directionReverseTravel = 0.0;
        }
        double prevTravel = m->directionReverseTravel;
        m->directionReverseTravel += fabs(delta);
        double midTravel = 0.5 * (prevTravel + m->directionReverseTravel);
        double rampT = DKDockLimit((midTravel - 0.6) / 9.4, 0.0, 1.0);
        double ramp = 0.12 + 0.88 * rampT * rampT * (3.0 - 2.0 * rampT);
        double span = m->siriai ? 34.0 : 28.0;
        double step = (fabs(delta) / span) * ramp;
        double dirGoal = driveSign > 0 ? 1.0 : 0.0;
        double remaining = dirGoal - m->directionTarget;
        if (fabs(remaining) <= step) m->directionTarget = dirGoal;
        else m->directionTarget += copysign(step, remaining);
    }
    // Direction needs a real finger delta; delivery of the same sample cannot
    // reverse the phase. Detect a reversal before the shell has to turn around.
    double signedTravel = translationY - m->directionAnchor;
    if ((!m->direction && fabs(signedTravel) >= 0.12)
        || (m->direction && m->direction * signedTravel <= -0.55)) {
        if (m->direction) m->lastTurnTime = m->visualTime;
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

static inline DKDockFrame DKDockMotionStepTimed(DKDockMotion *m, double realDt, double presentationTime) {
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
    if (m->held) DKDockTrackProgress(m, elapsed, presentationTime);
    double displayTime = isfinite(presentationTime) ? presentationTime : m->sampleTime + m->sampleElapsed;

    double moved = fabs(m->macroGoal - m->grabProgress);
    double u = DKDockLimit((moved - (siri ? 0.045 : 0.030)) / (siri ? 0.34 : 0.48), 0.0, 1.0);
    double handoff = 1.0 - u * u * (3.0 - 2.0 * u);
    double shellGoal = 0.0, strainGoal = 0.0;
    double directionGoal = m->held
        ? m->directionTarget
        : (m->macroGoal == 0.0 ? 1.0 : 0.0);
    double directionTau = m->held
        ? (siri ? 0.020 : 0.016)
        : (siri ? 0.070 : 0.054);
    double iconGoal = 0.0, pillGoal = 0.0;
    for (int step = 0; step < steps; ++step) {
        m->visualTime += h;
        double load = 0.0, contactDrive = 0.0;
        if (m->held) {
            double pull = m->pullY;
            if (m->sampleCount >= 2 && m->inputPeriod > 0.0) {
                double time = displayTime - (steps - step - 1) * h - m->inputPeriod;
                pull -= DKDockLimit(pull - DKDockSampleAt(m, time).pull, -1.2, 1.2);
            }
            load = tanh(-pull / (siri ? 30.0 : 24.0));
            double compliance = 1.0 - load * load;
            // A compliant contact point moves before the whole capsule closes.
            double elastic = -(siri ? 2.4 : 2.95) * load - (siri ? 0.40 : 0.58) * load * load;
            elastic += (siri ? 0.86 : 0.80) * tanh(pull / 3.0) * compliance;
            shellGoal = DKDockLimit((m->grabShell + elastic) * handoff, -5.3, 3.5);
            // Damp relative to the moving contact point; a stationary finger
            // contributes zero drive. Evaluate on the integration clock.
            contactDrive = DKDockLimit(0.72 * handoff * compliance * (shellGoal - m->lastShellGoal) / h, -38.0, 38.0);
            m->lastShellGoal = shellGoal;
        }
        // Decaying stale input never drives a stationary finger indefinitely.
        double age = m->visualTime - m->lastInputTime;
        if (!m->held || age > 0.042) {
            m->fingerVelocity *= exp(-h / 0.038);
            m->fingerAcceleration *= exp(-h / 0.022);
        }
        double coast = m->coastVelocity;
        m->coastVelocity *= exp(-h / (siri ? 0.042 : 0.038));
        double gap = m->macroGoal - m->progress.x;
        double drive = (!m->held && gap * coast < 0.0)
            ? DKDockLimit(-coast / (siri ? 1150.0 : 920.0), -1.10, 1.10) * fmin(1.0, fabs(gap) * 4.0) : 0.0;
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
                // Preserve mid-stroke release velocity smoothly when already heading
                // toward the goal inside the braking envelope instead of clamping down.
                double releaseMaxV = siri ? 4.4 : 6.0;
                if (gap * v > 0.0 && fabs(v) > releaseMaxV) {
                    releaseMaxV = fmin(siri ? 7.8 : 10.5, fabs(v));
                }
                DKDockAdvanceAxis(&m->progress, m->macroGoal, macroW, macroZ,
                                  releaseMaxV, normalLimit, drive, h);
            }
        }
        DKDockAdvanceAxis(&m->shell, shellGoal, m->held ? (siri ? 37.0 : 46.0) : (siri ? 14.0 : 17.0),
                          m->held ? 0.98 : 0.88, siri ? 56.0 : 76.0, siri ? 1500.0 : 2100.0,
                          m->held ? contactDrive : DKDockLimit(coast * m->releaseStrain * 0.017, -14.0, 14.0), h);

        f->originX = DKDockBlend(f->originX, m->grip, h, siri ? 0.065 : 0.043);
        double heldStrain = m->held ? (m->grabStrain + load) * handoff : 0.0;
        double rateWeight = handoff * fmin(1.0, fabs(load) * 4.0);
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
        f->directionBlend = DKDockBlend(f->directionBlend, directionGoal, h, directionTau);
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
    int progressQuiet = DKDockAxisQuiet(m->progress, m->macroGoal,
                                        m->held ? 0.00016 : 0.00045,
                                        m->held ? 0.003 : 0.008);
    int shellQuiet = DKDockAxisQuiet(m->shell, shellGoal,
                                     m->held ? 0.003 : 0.008,
                                     m->held ? 0.045 : 0.085);
    int childrenQuiet = DKDockAxisQuiet(m->icon, iconGoal, m->held ? 0.003 : 0.008, m->held ? 0.045 : 0.085)
        && DKDockAxisQuiet(m->pill, pillGoal, m->held ? 0.003 : 0.008, m->held ? 0.045 : 0.085);
    double dirWeight = DKDockDirectionBlendVisibleWeight(f->progress);
    int directionQuiet = (!m->held && progressQuiet && dirWeight < 0.004)
        || fabs(f->directionBlend - directionGoal) < 0.0005;
    int opticsVisible = f->highlight > 0.004 || fabs(f->strain) > 0.004;
    int originQuiet = !opticsVisible
        || (fabs(f->originX - m->grip) < 0.0005 && fabs(f->highlightX - m->grip) < 0.0005);
    int strainQuiet = fabs(f->strain - strainGoal) < (m->held ? 0.0005 : 0.004);
    if (progressQuiet && shellQuiet && childrenQuiet && strainQuiet && directionQuiet && originQuiet
        && fabs(m->coastVelocity) < 0.15 && fabs(m->fingerVelocity) < 0.15) {
        // Edge waves are independent. Do not stop the display link while a far
        // side still approaches its equilibrium visibly.
        double *samples[] = { &f->leftStrain, &f->centerStrain, &f->rightStrain };
        double edgeEps = m->held ? 0.0006 : 0.0045;
        int quiet = 1;
        for (int i = 0; i < 3; ++i) {
            double distance = 0.5 * i - m->grip;
            double final = strainGoal * (0.16 + 0.84 * exp(-distance * distance / (siri ? 0.22 : 0.16)));
            if (fabs(*samples[i] - final) > edgeEps) quiet = 0;
        }
        if (quiet) {
            f->settled = 1;
            if (m->held && f->phase == DKDockReversing) f->phase = DKDockTracking;
            if (!m->held) {
                double p = m->macroGoal;
                DKDockMotionReset(m, siri, p);
                m->frame.directionBlend = directionGoal;
                m->directionTarget = directionGoal;
            }
        }
    }
    return m->frame;
}

static inline DKDockFrame DKDockMotionStep(DKDockMotion *m, double realDt) {
    return DKDockMotionStepTimed(m, realDt, NAN);
}

#endif
