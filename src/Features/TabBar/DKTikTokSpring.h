#ifndef DKTikTokSpring_h
#define DKTikTokSpring_h

#include <math.h>

// Native TikTok iOS 26 liquid-glass tab bar interaction & GPU spring physics (pure C11).
//
// Calibrated frame-by-frame against reference Video 2 (2.MP4, 880x1920 @ 59.90 fps):
//   1. Pure discrete-target 2nd-order GPU spring (CASpringAnimation on RenderServer):
//      - Fitted against Seg4 (F304..F328) with RMSE = 0.00271:
//        omega0 = 18.4 rad/s (stiffness = 338.56), zeta = 0.73 (damping = 26.864).
//      - Single organic overshoot ~3.47% peaking at ~234ms, settling smoothly by ~420ms.
//      - 100% symmetric between MAX -> MIN and MIN -> MAX.
//      - Zero main-thread CADisplayLink work during scroll/animation.
//   2. Pure linear-in-p geometry around a FIXED vertical center (liftY = 0, micro = 0):
//      - scaleX: 1.0 -> 0.81, scaleY: 1.0 -> 0.83, iconScale: 1.0 -> 0.90 (1:1 aspect ratio).
//      - iconOffsetY: -6.8 -> 0.0 (when labels shown), captionAlpha: 1.0 <-> 0.0,
//        captionScale: 1.0 <-> 0.80, captionLocalY: 20.0 <-> 16.0.
//   3. Responsive micro-drag trigger while finger is down (zero-debt extremeY tracking):
//      - Initial trigger: 5.0pt micro-lift UP or micro-pull DOWN launches full smooth spring
//        immediately (even during slow drags or pauses while finger stays down).
//      - Mid-gesture reversal: 8.0pt from extremeY retargets the spring seamlessly with
//        exact analytical (pNow, vNow) C1 velocity continuity (negative CA initialVelocity
//        on reversal), producing silky rapid back-and-forth wiggles with zero release kink.

static const double kDKTikTokSpringOmega0 = 18.4;
static const double kDKTikTokSpringZeta = 0.73;
static const double kDKTikTokCompactScaleX = 0.81;
static const double kDKTikTokCompactScaleY = 0.83;
static const double kDKTikTokCompactIconScale = 0.90;
static const double kDKTikTokTriggerDistance = 5.0;
static const double kDKTikTokReversalDistance = 8.0;
static const double kDKTikTokFlickProjection = 0.045;
static const double kDKTikTokVerticalRatio = 1.15;

typedef struct {
    double x0;               // Progress at t0 (0 = MAX expanded, 1 = MIN compact; may slightly overshoot)
    double v0;               // Progress velocity (units/sec) at t0
    double goal;             // Discrete target endpoint (0.0 or 1.0)
    double t0;               // Start timestamp (CACurrentMediaTime seconds)
    double omega0;           // Natural angular frequency (rad/s)
    double zeta;             // Damping ratio
    double settlingDuration; // Conservative CA settling duration (seconds)
    int compact;             // Logical compact state (0 = MAX, 1 = MIN)
    int animating;           // 1 while spring is actively in flight
} DKTikTokSpringState;

typedef struct {
    int needsAnimation;      // 1 if a RenderServer CASpringAnimation should be submitted
    double fromProgress;     // Exact starting progress evaluated at retarget timestamp
    double toProgress;       // Target progress (0.0 or 1.0)
    double mass;             // CASpringAnimation.mass (1.0)
    double stiffness;        // CASpringAnimation.stiffness (omega0^2)
    double damping;          // CASpringAnimation.damping (2 * zeta * omega0)
    double initialVelocity;  // CASpringAnimation.initialVelocity (units of remaining span / sec)
    double duration;         // CASpringAnimation.duration (>= settlingDuration)
    double omega0;
    double zeta;
} DKTikTokSpringAnimPlan;

typedef struct {
    double scaleX;           // Capsule width scale relative to rest (1.0 -> compactSx)
    double scaleY;           // Capsule height scale relative to rest (1.0 -> 0.83)
    double capsuleWidth;     // Visual capsule width
    double capsuleHeight;    // Visual capsule height
    double capsuleCenterX;   // Capsule center X relative to rest group left edge
    double capsuleCenterY;   // Capsule center Y relative to rest capsule top edge (FIXED restH * 0.5)
    double gap;              // Gap between capsule and separate camera/plus key (if any)
    double cameraScale;      // Separate camera/plus key uniform scale (1.0 -> 0.83)
    double cameraDiameter;   // Separate camera/plus key diameter
    double cameraX;          // Separate camera/plus key center X
    double cameraY;          // Separate camera/plus key center Y
    double iconScale;        // Visual 1:1 icon scale (1.0 -> 0.90)
    double iconCounterX;     // Button sublayerTransform.m11 (linear in p for exact CA interpolation)
    double iconCounterY;     // Button sublayerTransform.m22 (linear in p for exact CA interpolation)
    double iconOffsetY;      // Button sublayerTransform.m42 (icon vertical center offset)
    double captionAlpha;     // Label opacity (1.0 -> 0.0, linear in p matching Video 2)
    double captionScale;     // Label scale relative to button sublayer (1.0 -> 0.80)
    double captionLocalY;    // Label Y translation relative to icon (20.0 -> 16.0, zero icon overlap)
    double badgeAlpha;       // Badge opacity (1.0 -> 0.0 when hideBadgeWhenCompact, else 1.0)
} DKTikTokNativePose;

typedef struct {
    int active;              // 1 while tracking a vertical gesture
    int targetCompact;       // Current committed target (0 = MAX, 1 = MIN)
    int triggered;           // 1 once at least one direction toggle fired during this gesture
    int verticalLocked;      // 1 once vertical intent is confirmed
    double anchorY;          // Initial Y reference for first trigger
    double extremeY;         // Most extreme Y reached in current direction (for mid-flight reversal)
    double lastY;            // Latest gesture Y
} DKTikTokScrollTrigger;

typedef struct {
    int shouldTrigger;       // 1 when targetCompact just changed and spring should launch/retarget
    int targetCompact;       // 0 = MAX, 1 = MIN
    double speedPts;         // Gesture vertical speed magnitude (pt/s)
} DKTikTokScrollTriggerResult;

static inline double DKTikTokClamp(double v, double lo, double hi) {
    if (!isfinite(v)) return lo;
    return v < lo ? lo : (v > hi ? hi : v);
}

static inline double DKTikTokSmoothstep(double edge0, double edge1, double x) {
    if (!isfinite(x) || edge0 == edge1) return 0.0;
    double t = DKTikTokClamp((x - edge0) / (edge1 - edge0), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

static inline void DKTikTokSpringReset(DKTikTokSpringState *s, int compact) {
    if (!s) return;
    double p = compact ? 1.0 : 0.0;
    s->x0 = p;
    s->v0 = 0.0;
    s->goal = p;
    s->t0 = 0.0;
    s->omega0 = kDKTikTokSpringOmega0;
    s->zeta = kDKTikTokSpringZeta;
    s->settlingDuration = 0.0;
    s->compact = compact ? 1 : 0;
    s->animating = 0;
}

static inline double DKTikTokSpringResolveOmega(double swipeSpeedPts, int velocityAdaptive) {
    if (!velocityAdaptive || !isfinite(swipeSpeedPts)) return kDKTikTokSpringOmega0;
    double spd = fabs(swipeSpeedPts);
    double slowS = DKTikTokSmoothstep(80.0, 440.0, spd);
    double fastS = DKTikTokSmoothstep(520.0, 1620.0, spd);
    double scale = 0.82 + 0.18 * slowS + 0.18 * fastS;
    return kDKTikTokSpringOmega0 * DKTikTokClamp(scale, 0.82, 1.18);
}

// Analytical closed-form 2nd-order spring step for one scalar channel:
//   x'' + 2*zeta*omega0*x' + omega0^2*(x - goal) = 0
static inline void DKTikTokSpringEvalChannel(double x0, double v0, double goal,
                                             double omega0, double zeta, double dt,
                                             double *posOut, double *velOut) {
    double err = x0 - goal;
    double alpha = zeta * omega0;
    double decay = exp(-alpha * dt);
    double newErr, newVel;
    if (zeta < 0.9999) {
        double wd = omega0 * sqrt(fmax(1e-9, 1.0 - zeta * zeta));
        double c = cos(wd * dt);
        double sn = sin(wd * dt);
        double A = err;
        double B = (v0 + alpha * err) / wd;
        newErr = decay * (A * c + B * sn);
        newVel = decay * ((B * wd - A * alpha) * c - (A * wd + B * alpha) * sn);
    } else {
        double c2 = v0 + omega0 * err;
        newErr = (err + c2 * dt) * decay;
        newVel = (v0 - omega0 * c2 * dt) * decay;
    }
    if (!isfinite(newErr) || !isfinite(newVel)
        || (fabs(newErr) <= 0.0004 && fabs(newVel) <= 0.006)) {
        if (posOut) *posOut = goal;
        if (velOut) *velOut = 0.0;
        return;
    }
    if (posOut) *posOut = goal + newErr;
    if (velOut) *velOut = newVel;
}

static inline void DKTikTokSpringEval(const DKTikTokSpringState *s, double now,
                                      double *posOut, double *velOut) {
    if (!s) {
        if (posOut) *posOut = 0.0;
        if (velOut) *velOut = 0.0;
        return;
    }
    if (!s->animating || !isfinite(now) || !isfinite(s->t0)) {
        if (posOut) *posOut = s->goal;
        if (velOut) *velOut = 0.0;
        return;
    }
    double dt = now - s->t0;
    if (dt <= 0.0) {
        if (posOut) *posOut = s->x0;
        if (velOut) *velOut = s->v0;
        return;
    }
    if (dt >= 2.0) {
        if (posOut) *posOut = s->goal;
        if (velOut) *velOut = 0.0;
        return;
    }

    double omega0 = (isfinite(s->omega0) && s->omega0 > 1.0) ? s->omega0 : kDKTikTokSpringOmega0;
    double zeta = isfinite(s->zeta) ? DKTikTokClamp(s->zeta, 0.35, 1.0) : kDKTikTokSpringZeta;
    DKTikTokSpringEvalChannel(s->x0, isfinite(s->v0) ? s->v0 : 0.0, s->goal,
                              omega0, zeta, dt, posOut, velOut);
}

static inline int DKTikTokSpringIsAnimating(const DKTikTokSpringState *s, double now) {
    if (!s || !s->animating) return 0;
    if (!isfinite(now) || !isfinite(s->t0)) return 0;
    double dt = now - s->t0;
    if (dt < 0.0) return 1;
    if (s->settlingDuration > 0.0 && dt >= s->settlingDuration) return 0;
    double p = 0.0, v = 0.0;
    DKTikTokSpringEval(s, now, &p, &v);
    return (fabs(p - s->goal) > 0.0005 || fabs(v) > 0.008) ? 1 : 0;
}

static inline double DKTikTokSpringComputeDuration(double omega0, double zeta,
                                                   double err0, double v0) {
    double alpha = fmax(1.0, zeta * omega0);
    double wd = omega0 * sqrt(fmax(1e-4, 1.0 - zeta * zeta));
    double amp = hypot(err0, (v0 + alpha * err0) / wd);
    double raw = (amp > 0.0005) ? (log(amp / 0.00045) / alpha) : 0.42;
    return DKTikTokClamp(raw + 0.06, 0.46, 0.92);
}

// Retarget the spring to `compact` at timestamp `now`, preserving exact continuous position
// and velocity on mid-flight reversals (Video 2 F343..F380 rapid wiggles).
static inline int DKTikTokSpringRetarget(DKTikTokSpringState *s, int compact, double now,
                                         double swipeSpeedPts, int velocityAdaptive,
                                         int animated, DKTikTokSpringAnimPlan *planOut) {
    DKTikTokSpringAnimPlan plan = {0};
    int wantCompact = compact ? 1 : 0;
    double newGoal = wantCompact ? 1.0 : 0.0;

    if (!s) {
        if (planOut) *planOut = plan;
        return 0;
    }

    double pNow = s->goal, vNow = 0.0;
    DKTikTokSpringEval(s, now, &pNow, &vNow);

    if (animated && s->animating && s->compact == wantCompact
        && fabs(s->goal - newGoal) < 1e-6 && DKTikTokSpringIsAnimating(s, now)) {
        if (planOut) *planOut = plan;
        return 0;
    }

    double omega0 = DKTikTokSpringResolveOmega(swipeSpeedPts, velocityAdaptive);
    double zeta = kDKTikTokSpringZeta;

    if (!animated || (fabs(pNow - newGoal) <= 0.0005 && fabs(vNow) <= 0.015)) {
        DKTikTokSpringReset(s, wantCompact);
        s->omega0 = omega0;
        s->zeta = zeta;
        plan.needsAnimation = 0;
        plan.fromProgress = newGoal;
        plan.toProgress = newGoal;
        plan.mass = 1.0;
        plan.stiffness = omega0 * omega0;
        plan.damping = 2.0 * zeta * omega0;
        plan.omega0 = omega0;
        plan.zeta = zeta;
        if (planOut) *planOut = plan;
        return 0;
    }

    pNow = DKTikTokClamp(pNow, -0.10, 1.10);
    vNow = DKTikTokClamp(vNow, -16.0, 16.0);

    double delta = newGoal - pNow;
    double initVel = 0.0;
    if (fabs(delta) >= 0.02) {
        initVel = DKTikTokClamp(vNow / delta, -18.0, 18.0);
    } else {
        double safeSpan = (vNow != 0.0) ? copysign(0.02, -vNow) : (wantCompact ? 0.02 : -0.02);
        pNow = newGoal - safeSpan;
        initVel = DKTikTokClamp(vNow / safeSpan, -14.0, 14.0);
    }

    double duration = DKTikTokSpringComputeDuration(omega0, zeta, pNow - newGoal, vNow);

    s->x0 = pNow;
    s->v0 = vNow;
    s->goal = newGoal;
    s->t0 = isfinite(now) ? now : 0.0;
    s->omega0 = omega0;
    s->zeta = zeta;
    s->settlingDuration = duration;
    s->compact = wantCompact;
    s->animating = 1;

    plan.needsAnimation = 1;
    plan.fromProgress = pNow;
    plan.toProgress = newGoal;
    plan.mass = 1.0;
    plan.stiffness = omega0 * omega0;
    plan.damping = 2.0 * zeta * omega0;
    plan.initialVelocity = initVel;
    plan.duration = duration;
    plan.omega0 = omega0;
    plan.zeta = zeta;
    if (planOut) *planOut = plan;
    return 1;
}

// Pure linear-in-p pose solver matching Video 2 (2.MP4) exact rest & flight geometry.
// Strictly fixed vertical center (capsuleCenterY = restCapsuleHeight * 0.5, zero liftY).
static inline DKTikTokNativePose DKTikTokSolveNativePose(double progress,
                                                         double restCapsuleWidth,
                                                         double restCapsuleHeight,
                                                         double compactCapsuleWidth,
                                                         double cameraDiameter,
                                                         double restGap,
                                                         int showLabels,
                                                         int hideBadgeWhenCompact) {
    DKTikTokNativePose pose = {0};
    if (!isfinite(restCapsuleWidth) || restCapsuleWidth <= 0.0
        || !isfinite(restCapsuleHeight) || restCapsuleHeight <= 0.0) {
        pose.scaleX = pose.scaleY = pose.iconScale = pose.iconCounterX = pose.iconCounterY = 1.0;
        pose.captionScale = pose.captionAlpha = pose.badgeAlpha = pose.cameraScale = 1.0;
        return pose;
    }
    double p = isfinite(progress) ? DKTikTokClamp(progress, -0.10, 1.10) : 0.0;
    double p01 = DKTikTokClamp(p, 0.0, 1.0);

    int hasCamera = isfinite(cameraDiameter) && cameraDiameter > 0.0;
    double cam = hasCamera ? cameraDiameter : 0.0;
    double gap0 = (hasCamera && isfinite(restGap) && restGap > 0.0) ? restGap : 0.0;
    double compactW = (isfinite(compactCapsuleWidth) && compactCapsuleWidth > 0.0)
        ? fmin(restCapsuleWidth, compactCapsuleWidth)
        : (restCapsuleWidth * kDKTikTokCompactScaleX);
    double compactSx = DKTikTokClamp(compactW / restCapsuleWidth, 0.40, 1.0);
    double compactSy = kDKTikTokCompactScaleY;

    // Linear-in-p capsule scaling around fixed vertical center (cy = restCapsuleHeight * 0.5).
    double sx = 1.0 + (compactSx - 1.0) * p;
    double sy = 1.0 + (compactSy - 1.0) * p;

    pose.scaleX = DKTikTokClamp(sx, 0.35, 1.15);
    pose.scaleY = DKTikTokClamp(sy, 0.55, 1.15);
    pose.capsuleWidth = restCapsuleWidth * pose.scaleX;
    pose.capsuleHeight = restCapsuleHeight * pose.scaleY;

    double camScale = pose.scaleY;
    double curGap = hasCamera ? (gap0 * (1.0 + (0.82 - 1.0) * p)) : 0.0;
    if (hasCamera && curGap < gap0 * 0.55) curGap = gap0 * 0.55;
    double curCamD = hasCamera ? (cam * camScale) : 0.0;

    double restGroupW = restCapsuleWidth + gap0 + cam;
    double curGroupW = pose.capsuleWidth + curGap + curCamD;
    double groupLeft = (restGroupW - curGroupW) * 0.5;

    pose.gap = curGap;
    pose.cameraScale = hasCamera ? camScale : 1.0;
    pose.cameraDiameter = curCamD;
    pose.capsuleCenterX = groupLeft + pose.capsuleWidth * 0.5;
    pose.capsuleCenterY = restCapsuleHeight * 0.5;
    pose.cameraX = hasCamera ? (groupLeft + pose.capsuleWidth + curGap + curCamD * 0.5) : 0.0;
    pose.cameraY = pose.capsuleCenterY;

    // Crisp 1:1 icons scaling 1.0 -> 0.90; linear counter-scales keep CA interpolation phase-locked.
    double endCounterX = kDKTikTokCompactIconScale / compactSx;
    double endCounterY = kDKTikTokCompactIconScale / compactSy;
    pose.iconScale = 1.0 + (kDKTikTokCompactIconScale - 1.0) * p;
    pose.iconCounterX = 1.0 + (endCounterX - 1.0) * p;
    pose.iconCounterY = 1.0 + (endCounterY - 1.0) * p;

    pose.iconOffsetY = showLabels ? (-6.8 * (1.0 - p)) : 0.0;
    pose.captionAlpha = DKTikTokClamp(1.0 - p01, 0.0, 1.0);
    pose.captionScale = 1.0 + (0.80 - 1.0) * p;
    pose.captionLocalY = 20.0 + (16.0 - 20.0) * p;
    pose.badgeAlpha = hideBadgeWhenCompact ? DKTikTokClamp(1.0 - p01, 0.0, 1.0) : 1.0;
    return pose;
}

// --- Responsive Micro-Drag & Zero-Debt Reversal Trigger (Video 2 Behavior) ---

static inline void DKTikTokScrollTriggerBegin(DKTikTokScrollTrigger *tr, int currentCompact, double startY) {
    if (!tr) return;
    double y0 = isfinite(startY) ? startY : 0.0;
    tr->active = 1;
    tr->targetCompact = currentCompact ? 1 : 0;
    tr->triggered = 0;
    tr->verticalLocked = 0;
    tr->anchorY = y0;
    tr->extremeY = y0;
    tr->lastY = y0;
}

static inline void DKTikTokScrollTriggerReset(DKTikTokScrollTrigger *tr) {
    if (!tr) return;
    tr->active = 0;
    tr->targetCompact = 0;
    tr->triggered = 0;
    tr->verticalLocked = 0;
    tr->anchorY = 0.0;
    tr->extremeY = 0.0;
    tr->lastY = 0.0;
}

static inline DKTikTokScrollTriggerResult DKTikTokScrollTriggerStep(DKTikTokScrollTrigger *tr,
                                                                    double dx, double y,
                                                                    double velY, double scrollDeltaY,
                                                                    int ended) {
    DKTikTokScrollTriggerResult res = {0, tr ? tr->targetCompact : 0, 0.0};
    if (!tr || !tr->active || !isfinite(y)) return res;
    if (!isfinite(dx)) dx = 0.0;
    if (!isfinite(velY)) velY = 0.0;
    if (!isfinite(scrollDeltaY)) scrollDeltaY = 0.0;

    double effY = y;
    if (fabs(effY - tr->anchorY) < 1.5 && fabs(scrollDeltaY) >= 1.5) {
        effY = tr->anchorY - scrollDeltaY;
    }

    int tableScrolled = fabs(scrollDeltaY) >= 1.5;
    if (!tr->verticalLocked) {
        double relY = fabs(effY - tr->anchorY);
        if (!tableScrolled && fabs(dx) > 1.5 && relY <= kDKTikTokVerticalRatio * fabs(dx)) {
            if (ended) tr->active = 0;
            return res;
        }
        if (tableScrolled || (relY >= 1.5 && relY > kDKTikTokVerticalRatio * fabs(dx))) {
            tr->verticalLocked = 1;
        }
    }

    tr->lastY = effY;
    double threshold = tr->triggered ? kDKTikTokReversalDistance : kDKTikTokTriggerDistance;

    if (tr->targetCompact == 0) {
        if (effY > tr->extremeY) {
            tr->extremeY = effY;
        } else if (tr->extremeY - effY >= threshold) {
            tr->targetCompact = 1;
            tr->triggered = 1;
            tr->extremeY = effY;
            res.shouldTrigger = 1;
            res.targetCompact = 1;
            res.speedPts = fabs(velY);
        }
    } else {
        if (effY < tr->extremeY) {
            tr->extremeY = effY;
        } else if (effY - tr->extremeY >= threshold) {
            tr->targetCompact = 0;
            tr->triggered = 1;
            tr->extremeY = effY;
            res.shouldTrigger = 1;
            res.targetCompact = 0;
            res.speedPts = fabs(velY);
        }
    }

    if (ended) {
        if (!res.shouldTrigger) {
            if (!tr->triggered) {
                double projUp = (tr->extremeY - effY) + fmax(0.0, -velY) * kDKTikTokFlickProjection;
                double projDown = (effY - tr->extremeY) + fmax(0.0, velY) * kDKTikTokFlickProjection;
                if (tr->targetCompact == 0 && projUp >= kDKTikTokTriggerDistance) {
                    tr->targetCompact = 1;
                    tr->triggered = 1;
                    res.shouldTrigger = 1;
                    res.targetCompact = 1;
                    res.speedPts = fabs(velY);
                } else if (tr->targetCompact == 1 && projDown >= kDKTikTokTriggerDistance) {
                    tr->targetCompact = 0;
                    tr->triggered = 1;
                    res.shouldTrigger = 1;
                    res.targetCompact = 0;
                    res.speedPts = fabs(velY);
                }
            } else {
                if (tr->targetCompact == 1 && velY >= 460.0 && (effY - tr->extremeY) >= 2.0) {
                    tr->targetCompact = 0;
                    res.shouldTrigger = 1;
                    res.targetCompact = 0;
                    res.speedPts = fabs(velY);
                } else if (tr->targetCompact == 0 && velY <= -460.0 && (tr->extremeY - effY) >= 2.0) {
                    tr->targetCompact = 1;
                    res.shouldTrigger = 1;
                    res.targetCompact = 1;
                    res.speedPts = fabs(velY);
                }
            }
        }
        tr->active = 0;
    }

    return res;
}

#endif /* DKTikTokSpring_h */
