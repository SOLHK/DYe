#ifndef DKTikTokSpring_h
#define DKTikTokSpring_h

#include <math.h>

// Native TikTok iOS 26 liquid-glass tab bar interaction & 2-channel spring physics (pure C11).
//
// Design principles:
//   1. Two coupled analytical 2nd-order damped oscillators:
//      - Macro progress channel p (0 = MAX expanded, 1 = MIN compact, slight organic overshoot).
//      - Tactile / boundary deformation channel deform ([-1, +1], always settles to 0):
//          deform > 0: upward scroll squish / pre-tension (tauter height, slight width bloom).
//          deform < 0: downward pull swell / cushion (soft horizontal swell, gentle cushion).
//   2. Multi-stage liquid glass morph choreography (anisotropic & phase-staggered):
//      - Expanding (1 -> 0): mid-transition horizontal droplet bloom while height fills smoothly.
//      - Collapsing (0 -> 1): subtle vertical lead cinch while width draws in with surface tension.
//      - Velocity-coupled viscoelastic squish (dp/dt) preserving visual volume feel.
//      - Captions dissolve early on collapse (p: 0 -> 0.46) and emerge late on expand (p: 0.54 -> 0),
//        preventing text from crowding or colliding with the shrinking glass rim.
//      - Icons stay strictly 1:1 aspect ratio at every timestamp t (exact counter-scale per sample)
//        with center-out slot phase stagger (up to 16ms) and mass-inertia vertical follow.
//      - Separate '+' camera circle (4+1 layout) trails magnetically by ~14ms with strict 1:1 scale.
//   3. Zero-dead-zone tactile pre-tension & same-direction scroll pulse:
//      - Pre-commit window (0.4pt..5.5pt): subtle live glass response before committing full morph.
//      - Commit (>= 5.5pt or flick projection >= 5.5pt): seamless C1 handoff to 120Hz RenderServer
//        CAKeyframeAnimation sampled from the exact analytical trajectory.
//      - Mid-gesture reversal (>= 7.5pt from extremeY): zero-debt C1 velocity-continuous retargeting.
//      - Same-direction scroll while already at rest endpoint (swiping up when compact, pulling down
//        when expanded): rubber-banded live squish/swell and crisp spring-back pulse on release.

static const double kDKTikTokSpringOmega0 = 18.4;
static const double kDKTikTokSpringZeta = 0.73;
static const double kDKTikTokDeformOmega0 = 20.4;
static const double kDKTikTokDeformZeta = 0.67;
static const double kDKTikTokCompactScaleX = 0.81;
static const double kDKTikTokCompactScaleY = 0.83;
static const double kDKTikTokCompactIconScale = 0.90;
static const double kDKTikTokPreTensionStart = 0.4;
static const double kDKTikTokTriggerDistance = 5.5;
static const double kDKTikTokReversalDistance = 7.5;
static const double kDKTikTokFlickProjection = 0.045;
static const double kDKTikTokVerticalRatio = 1.15;
static const double kDKTikTokSlotStaggerMaxSec = 0.016;
static const double kDKTikTokCameraLagSec = 0.014;

// Stepless continuous liquid-glass TikTok tracking constants (calibrated to Video 3 & liquidglass.onemorethink.dev):
static const double kDKTikTokContinuousStrokePts = 100.0;
static const double kDKTikTokContinuousCompactScaleY = 0.81;
static const double kDKTikTokContinuousSettleResponse = 0.32;
static const double kDKTikTokContinuousSettleDamping = 0.86;
static const double kDKTikTokContinuousDeformResponse = 0.20;
static const double kDKTikTokContinuousDeformDamping = 0.78;
static const double kDKTikTokContinuousFlexResponse = 0.19;
static const double kDKTikTokContinuousFlexDamping = 0.72;
static const double kDKTikTokContinuousProjectionSec = 0.11;

typedef struct {
    double x0;               // Progress at t0 (0 = MAX expanded, 1 = MIN compact; may overshoot)
    double v0;               // Progress velocity (units/sec) at t0
    double goal;             // Discrete target endpoint (0.0 or 1.0)
    double deform0;          // Tactile / boundary deform at t0 ([-1, +1]; settles to 0.0)
    double deformV0;         // Deform velocity (units/sec) at t0
    double deformOmega0;     // Deform natural frequency (rad/s)
    double deformZeta;       // Deform damping ratio
    double t0;               // Start timestamp (CACurrentMediaTime seconds)
    double omega0;           // Progress natural angular frequency (rad/s)
    double zeta;             // Progress damping ratio
    double settlingDuration; // Conservative CA settling duration (seconds)
    int compact;             // Logical compact state (0 = MAX, 1 = MIN)
    int expanding;           // 1 when last macro direction is MIN -> MAX, 0 when MAX -> MIN
    int animating;           // 1 while either progress or deform spring is actively in flight
} DKTikTokSpringState;

typedef struct {
    int needsAnimation;      // 1 if a RenderServer animation should be submitted
    double fromProgress;     // Exact starting progress evaluated at retarget timestamp
    double toProgress;       // Target progress (0.0 or 1.0)
    double fromDeform;       // Exact starting deform evaluated at retarget timestamp
    double mass;             // CASpringAnimation.mass (1.0)
    double stiffness;        // CASpringAnimation.stiffness (omega0^2)
    double damping;          // CASpringAnimation.damping (2 * zeta * omega0)
    double initialVelocity;  // CASpringAnimation.initialVelocity (units of remaining span / sec)
    double duration;         // Total trajectory duration (>= settlingDuration)
    double omega0;
    double zeta;
    int expanding;           // 1 if expanding (1 -> 0), 0 if collapsing (0 -> 1)
    int deformOnly;          // 1 if this is a same-direction boundary pulse (progress stays at goal)
} DKTikTokSpringAnimPlan;

typedef struct {
    double scaleX;           // Capsule width scale relative to rest
    double scaleY;           // Capsule height scale relative to rest
    double liftY;            // Subtle vertical tactile offset (pt; 0 at rest)
    double capsuleWidth;     // Visual capsule width
    double capsuleHeight;    // Visual capsule height
    double capsuleCenterX;   // Capsule center X relative to rest group left edge
    double capsuleCenterY;   // Capsule center Y relative to rest capsule top edge
    double gap;              // Gap between capsule and separate camera/plus key (if any)
    double cameraScale;      // Separate camera/plus key uniform 1:1 scale
    double cameraDiameter;   // Separate camera/plus key diameter
    double cameraX;          // Separate camera/plus key center X
    double cameraY;          // Separate camera/plus key center Y
    double iconScale;        // Visual 1:1 icon scale (1.0 -> 0.90)
    double iconCounterX;     // Button sublayerTransform.m11 (exact 1:1 counter-scale)
    double iconCounterY;     // Button sublayerTransform.m22 (exact 1:1 counter-scale)
    double iconOffsetY;      // Button sublayerTransform.m42 (icon vertical center offset)
    double captionAlpha;     // Staggered label opacity (early dissolve / late emerge)
    double captionScale;     // Label scale relative to button sublayer (1.0 -> 0.78)
    double captionLocalY;    // Label Y translation relative to icon (20.0 -> 15.0)
    double badgeAlpha;       // Badge opacity (1.0 -> 0.0 when hideBadgeWhenCompact, else 1.0)
    double badgeScale;       // Badge bloom/tuck scale (1.0 -> 0.45 when hideBadgeWhenCompact, else 1.0)
    double badgeOffsetY;     // Badge vertical offset tracking iconOffsetY + subtle tuck
} DKTikTokNativePose;

typedef struct {
    int active;              // 1 while tracking a vertical gesture
    int targetCompact;       // Current committed target (0 = MAX, 1 = MIN)
    int triggered;           // 1 once at least one direction toggle fired during this gesture
    int verticalLocked;      // 1 once vertical intent is confirmed
    int inPreTension;        // 1 while showing sub-threshold pre-tension pose
    int inSameDirDeform;     // 1 while applying same-direction boundary squish/swell
    double anchorY;          // Initial Y reference for first trigger
    double extremeY;         // Most extreme Y reached in current direction (for mid-flight reversal)
    double lastY;            // Latest gesture Y
    double lastVelY;         // Latest gesture velocity Y (pt/s)
    double liveProgress;     // Current pre-tension progress (clamped around target endpoint)
    double liveDeform;       // Current tactile/boundary deform ([-1, +1])
} DKTikTokScrollTrigger;

typedef struct {
    int shouldTrigger;       // 1 when targetCompact just changed and macro spring should launch/retarget
    int targetCompact;       // 0 = MAX, 1 = MIN
    double speedPts;         // Gesture vertical speed magnitude (pt/s)
    int hasLivePose;         // 1 when finger-down pre-tension or same-direction deform should render now
    double liveProgress;     // Live progress for immediate visual pose
    double liveDeform;       // Live deform for immediate visual pose
    int shouldRebound;       // 1 on release when a pre-tension or same-direction pulse should spring back
    double reboundDeform;    // Deform value at rebound start
    double reboundVel;       // Deform velocity impulse (units/sec) at rebound start
} DKTikTokScrollTriggerResult;

// Native Apple animation engine ownership (strict mutual exclusion per control):
//   - LiveGesture: active UIPanGestureRecognizer pre-tension / boundary deform
//   - NativeSpring: UIViewPropertyAnimator (UISpringTimingParameters) + CASpringAnimation (layer-only)
//   - DisplayLink: SiriAI / dual-axis CADisplayLink driver (never active alongside NativeSpring)
typedef enum {
    DKTabBarMotionEngineNone = 0,
    DKTabBarMotionEngineLiveGesture = 1,
    DKTabBarMotionEngineNativeSpring = 2,
    DKTabBarMotionEngineDisplayLink = 3
} DKTabBarMotionEngine;

static inline double DKTikTokClamp(double v, double lo, double hi) {
    if (!isfinite(v)) return lo;
    return v < lo ? lo : (v > hi ? hi : v);
}

// Computes a bounded unitless spring initialVelocity compatible with both
// UISpringTimingParameters.initialVelocity (CGVector) and CASpringAnimation.initialVelocity.
static inline double DKTikTokResolveSpringInitialVelocity(const DKTikTokSpringState *s,
                                                          double fallbackVel) {
    if (!s) return DKTikTokClamp(fallbackVel, -14.0, 14.0);
    double span = s->goal - s->x0;
    if (fabs(span) >= 0.02) {
        return DKTikTokClamp(s->v0 / span, -14.0, 14.0);
    }
    if (fabs(s->deform0) >= 0.01) {
        return DKTikTokClamp(-s->deformV0 / s->deform0, -10.0, 10.0);
    }
    return DKTikTokClamp(fallbackVel, -10.0, 10.0);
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
    s->deform0 = 0.0;
    s->deformV0 = 0.0;
    s->deformOmega0 = kDKTikTokDeformOmega0;
    s->deformZeta = kDKTikTokDeformZeta;
    s->t0 = 0.0;
    s->omega0 = kDKTikTokSpringOmega0;
    s->zeta = kDKTikTokSpringZeta;
    s->settlingDuration = 0.0;
    s->compact = compact ? 1 : 0;
    s->expanding = compact ? 0 : 1;
    s->animating = 0;
}

static inline void DKTikTokSpringResolveParams(double swipeSpeedPts, int velocityAdaptive,
                                               double *omegaOut, double *zetaOut) {
    if (!velocityAdaptive) {
        if (omegaOut) *omegaOut = kDKTikTokSpringOmega0;
        if (zetaOut) *zetaOut = kDKTikTokSpringZeta;
        return;
    }
    double spd = isfinite(swipeSpeedPts) ? fabs(swipeSpeedPts) : 0.0;
    double slowToMid = DKTikTokSmoothstep(100.0, 480.0, spd);
    double midToFast = DKTikTokSmoothstep(480.0, 1350.0, spd);

    double wSlow = 13.8;
    double wMid  = kDKTikTokSpringOmega0; // 18.4 rad/s
    double wFast = 22.4;
    double omega = wSlow + (wMid - wSlow) * slowToMid + (wFast - wMid) * midToFast;

    double zSlow = 0.78;
    double zMid  = kDKTikTokSpringZeta;   // 0.73
    double zFast = 0.70;
    double zeta  = zSlow + (zMid - zSlow) * slowToMid + (zFast - zMid) * midToFast;

    if (omegaOut) *omegaOut = DKTikTokClamp(omega, 12.5, 23.5);
    if (zetaOut) *zetaOut = DKTikTokClamp(zeta, 0.65, 0.90);
}

static inline double DKTikTokSpringResolveOmega(double swipeSpeedPts, int velocityAdaptive) {
    double omega = kDKTikTokSpringOmega0;
    DKTikTokSpringResolveParams(swipeSpeedPts, velocityAdaptive, &omega, NULL);
    return omega;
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

static inline void DKTikTokSpringEvalDeformAtDelta(const DKTikTokSpringState *s, double dt,
                                                   double *deformOut, double *deformVelOut) {
    if (!s || !s->animating || !isfinite(dt)) {
        if (deformOut) *deformOut = 0.0;
        if (deformVelOut) *deformVelOut = 0.0;
        return;
    }
    if (dt <= 0.0) {
        if (deformOut) *deformOut = isfinite(s->deform0) ? s->deform0 : 0.0;
        if (deformVelOut) *deformVelOut = isfinite(s->deformV0) ? s->deformV0 : 0.0;
        return;
    }
    if (dt >= 2.0) {
        if (deformOut) *deformOut = 0.0;
        if (deformVelOut) *deformVelOut = 0.0;
        return;
    }
    double d0 = isfinite(s->deform0) ? s->deform0 : 0.0;
    double dv0 = isfinite(s->deformV0) ? s->deformV0 : 0.0;
    if (fabs(d0) <= 1e-5 && fabs(dv0) <= 1e-5) {
        if (deformOut) *deformOut = 0.0;
        if (deformVelOut) *deformVelOut = 0.0;
        return;
    }
    double omega = (isfinite(s->deformOmega0) && s->deformOmega0 > 1.0)
        ? s->deformOmega0 : kDKTikTokDeformOmega0;
    double zeta = isfinite(s->deformZeta)
        ? DKTikTokClamp(s->deformZeta, 0.35, 1.0) : kDKTikTokDeformZeta;
    DKTikTokSpringEvalChannel(d0, dv0, 0.0, omega, zeta, dt, deformOut, deformVelOut);
}

static inline void DKTikTokSpringEvalAtDelta(const DKTikTokSpringState *s, double dt,
                                             double *posOut, double *velOut) {
    if (!s) {
        if (posOut) *posOut = 0.0;
        if (velOut) *velOut = 0.0;
        return;
    }
    if (!s->animating || !isfinite(dt)) {
        if (posOut) *posOut = s->goal;
        if (velOut) *velOut = 0.0;
        return;
    }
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

static inline void DKTikTokSpringEval(const DKTikTokSpringState *s, double now,
                                      double *posOut, double *velOut) {
    if (!s || !s->animating || !isfinite(now) || !isfinite(s->t0)) {
        if (posOut) *posOut = s ? s->goal : 0.0;
        if (velOut) *velOut = 0.0;
        return;
    }
    DKTikTokSpringEvalAtDelta(s, now - s->t0, posOut, velOut);
}

static inline void DKTikTokSpringEvalDeform(const DKTikTokSpringState *s, double now,
                                            double *deformOut, double *deformVelOut) {
    if (!s || !s->animating || !isfinite(now) || !isfinite(s->t0)) {
        if (deformOut) *deformOut = 0.0;
        if (deformVelOut) *deformVelOut = 0.0;
        return;
    }
    DKTikTokSpringEvalDeformAtDelta(s, now - s->t0, deformOut, deformVelOut);
}

// Evaluate staggered slot progress with center-out phase ripple (center leads outer slots by up to 16ms).
static inline void DKTikTokEvalSlotProgress(const DKTikTokSpringState *s, double dt,
                                            double normalizedCenterDist,
                                            double *slotPOut, double *slotVelOut) {
    double dist = isfinite(normalizedCenterDist) ? DKTikTokClamp(normalizedCenterDist, 0.0, 1.0) : 0.0;
    double lag = kDKTikTokSlotStaggerMaxSec * dist;
    double tEff = dt - lag;
    if (tEff < 0.0) tEff = 0.0;
    DKTikTokSpringEvalAtDelta(s, tEff, slotPOut, slotVelOut);
}

static inline int DKTikTokSpringIsAnimating(const DKTikTokSpringState *s, double now) {
    if (!s || !s->animating) return 0;
    if (!isfinite(now) || !isfinite(s->t0)) return 0;
    double dt = now - s->t0;
    if (dt < 0.0) return 1;
    if (s->settlingDuration > 0.0 && dt >= s->settlingDuration) return 0;
    double p = 0.0, v = 0.0, d = 0.0, dv = 0.0;
    DKTikTokSpringEvalAtDelta(s, dt, &p, &v);
    DKTikTokSpringEvalDeformAtDelta(s, dt, &d, &dv);
    return (fabs(p - s->goal) > 0.0005 || fabs(v) > 0.008
            || fabs(d) > 0.002 || fabs(dv) > 0.02) ? 1 : 0;
}

static inline double DKTikTokSpringComputeDuration(double omega0, double zeta,
                                                   double err0, double v0) {
    double alpha = fmax(1.0, zeta * omega0);
    double wd = omega0 * sqrt(fmax(1e-4, 1.0 - zeta * zeta));
    double amp = hypot(err0, (v0 + alpha * err0) / wd);
    double raw = (amp > 0.0005) ? (log(amp / 0.00045) / alpha) : 0.42;
    return DKTikTokClamp(raw + 0.06, 0.46, 0.92);
}

static inline double DKTikTokSpringComputeTotalDuration(double pOmega, double pZeta,
                                                        double pErr, double pV0,
                                                        double dOmega, double dZeta,
                                                        double dErr, double dV0) {
    double dp = DKTikTokSpringComputeDuration(pOmega, pZeta, pErr, pV0);
    double dd = 0.0;
    if (fabs(dErr) > 0.001 || fabs(dV0) > 0.01) {
        double alpha = fmax(1.0, dZeta * dOmega);
        double wd = dOmega * sqrt(fmax(1e-4, 1.0 - dZeta * dZeta));
        double amp = hypot(dErr, (dV0 + alpha * dErr) / wd);
        double raw = (amp > 0.001) ? (log(amp / 0.0008) / alpha) : 0.28;
        dd = DKTikTokClamp(raw + 0.05, 0.30, 0.72);
    }
    return DKTikTokClamp(fmax(dp, dd) + kDKTikTokSlotStaggerMaxSec, 0.34, 0.95);
}

// Launch/retarget the macro spring from an optional live pre-tension state `(fromP, fromDeform)`
// while preserving exact continuous velocity on mid-flight reversals.
static inline int DKTikTokSpringRetargetFromLive(DKTikTokSpringState *s, int compact, double now,
                                                 double swipeSpeedPts, int velocityAdaptive,
                                                 int animated,
                                                 int hasLiveStart, double liveP, double liveDeform,
                                                 DKTikTokSpringAnimPlan *planOut) {
    DKTikTokSpringAnimPlan plan = {0};
    int wantCompact = compact ? 1 : 0;
    double newGoal = wantCompact ? 1.0 : 0.0;

    if (!s) {
        if (planOut) *planOut = plan;
        return 0;
    }

    double pNow = s->goal, vNow = 0.0;
    double dNow = 0.0, dvNow = 0.0;
    if (hasLiveStart) {
        pNow = isfinite(liveP) ? DKTikTokClamp(liveP, -0.10, 1.10) : s->goal;
        dNow = isfinite(liveDeform) ? DKTikTokClamp(liveDeform, -1.0, 1.0) : 0.0;
        if (s->animating && isfinite(now) && isfinite(s->t0)) {
            DKTikTokSpringEval(s, now, NULL, &vNow);
            DKTikTokSpringEvalDeform(s, now, NULL, &dvNow);
        }
    } else {
        DKTikTokSpringEval(s, now, &pNow, &vNow);
        DKTikTokSpringEvalDeform(s, now, &dNow, &dvNow);
    }

    if (animated && !hasLiveStart && s->animating && s->compact == wantCompact
        && fabs(s->goal - newGoal) < 1e-6 && DKTikTokSpringIsAnimating(s, now)) {
        if (planOut) *planOut = plan;
        return 0;
    }

    double omega0 = kDKTikTokSpringOmega0;
    double zeta = kDKTikTokSpringZeta;
    DKTikTokSpringResolveParams(swipeSpeedPts, velocityAdaptive, &omega0, &zeta);
    int expanding = (wantCompact == 0) ? 1 : 0;

    if (!animated || (fabs(pNow - newGoal) <= 0.0005 && fabs(vNow) <= 0.015
                      && fabs(dNow) <= 0.002 && fabs(dvNow) <= 0.02)) {
        DKTikTokSpringReset(s, wantCompact);
        s->omega0 = omega0;
        s->zeta = zeta;
        s->expanding = expanding;
        plan.needsAnimation = 0;
        plan.fromProgress = newGoal;
        plan.toProgress = newGoal;
        plan.fromDeform = 0.0;
        plan.mass = 1.0;
        plan.stiffness = omega0 * omega0;
        plan.damping = 2.0 * zeta * omega0;
        plan.omega0 = omega0;
        plan.zeta = zeta;
        plan.expanding = expanding;
        if (planOut) *planOut = plan;
        return 0;
    }

    pNow = DKTikTokClamp(pNow, -0.10, 1.10);
    vNow = DKTikTokClamp(vNow, -16.0, 16.0);
    dNow = DKTikTokClamp(dNow, -1.0, 1.0);
    dvNow = DKTikTokClamp(dvNow, -14.0, 14.0);

    // Couple bounded finger swipe speed into launch velocity when starting near rest so fast flicks
    // respond briskly while preserving exact continuity on mid-flight reversals and canonical launches.
    double spd = isfinite(swipeSpeedPts) ? fabs(swipeSpeedPts) : 0.0;
    double dirSign = (newGoal >= pNow) ? 1.0 : -1.0;
    if (velocityAdaptive && fabs(vNow) < 1.5 && spd > 480.0) {
        double boost = DKTikTokClamp((spd - 480.0) / 520.0, 0.0, 2.2);
        vNow += dirSign * boost;
    }

    double delta = newGoal - pNow;
    double initVel = 0.0;
    if (fabs(delta) >= 0.02) {
        initVel = DKTikTokClamp(vNow / delta, -18.0, 18.0);
    } else {
        double safeSpan = (vNow != 0.0) ? copysign(0.02, -vNow) : (wantCompact ? 0.02 : -0.02);
        pNow = newGoal - safeSpan;
        initVel = DKTikTokClamp(vNow / safeSpan, -14.0, 14.0);
    }

    double duration = DKTikTokSpringComputeTotalDuration(
        omega0, zeta, pNow - newGoal, vNow,
        kDKTikTokDeformOmega0, kDKTikTokDeformZeta, dNow, dvNow);

    s->x0 = pNow;
    s->v0 = vNow;
    s->goal = newGoal;
    s->deform0 = dNow;
    s->deformV0 = dvNow;
    s->deformOmega0 = kDKTikTokDeformOmega0;
    s->deformZeta = kDKTikTokDeformZeta;
    s->t0 = isfinite(now) ? now : 0.0;
    s->omega0 = omega0;
    s->zeta = zeta;
    s->settlingDuration = duration;
    s->compact = wantCompact;
    s->expanding = expanding;
    s->animating = 1;

    plan.needsAnimation = 1;
    plan.fromProgress = pNow;
    plan.toProgress = newGoal;
    plan.fromDeform = dNow;
    plan.mass = 1.0;
    plan.stiffness = omega0 * omega0;
    plan.damping = 2.0 * zeta * omega0;
    plan.initialVelocity = initVel;
    plan.duration = duration;
    plan.omega0 = omega0;
    plan.zeta = zeta;
    plan.expanding = expanding;
    plan.deformOnly = 0;
    if (planOut) *planOut = plan;
    return 1;
}

static inline int DKTikTokSpringRetarget(DKTikTokSpringState *s, int compact, double now,
                                         double swipeSpeedPts, int velocityAdaptive,
                                         int animated, DKTikTokSpringAnimPlan *planOut) {
    return DKTikTokSpringRetargetFromLive(s, compact, now, swipeSpeedPts, velocityAdaptive,
                                          animated, 0, 0.0, 0.0, planOut);
}

// Launch a 120Hz RenderServer liquid rebound pulse when releasing a pre-tension drag or
// a same-direction scroll while already at rest endpoint (compact=1 up-swipe / compact=0 down-pull).
static inline int DKTikTokSpringTriggerBoundaryPulse(DKTikTokSpringState *s, int compact,
                                                     double fromProgress,
                                                     double deformNow, double deformVel,
                                                     double now,
                                                     DKTikTokSpringAnimPlan *planOut) {
    DKTikTokSpringAnimPlan plan = {0};
    if (!s) {
        if (planOut) *planOut = plan;
        return 0;
    }
    int wantCompact = compact ? 1 : 0;
    double goal = wantCompact ? 1.0 : 0.0;
    double p0 = isfinite(fromProgress) ? DKTikTokClamp(fromProgress, -0.08, 1.08) : goal;
    double d0 = isfinite(deformNow) ? DKTikTokClamp(deformNow, -1.0, 1.0) : 0.0;
    double dv0 = isfinite(deformVel) ? DKTikTokClamp(deformVel, -12.0, 12.0) : 0.0;
    if (fabs(p0 - goal) <= 0.0005 && fabs(d0) <= 0.004 && fabs(dv0) <= 0.05) {
        DKTikTokSpringReset(s, wantCompact);
        if (planOut) *planOut = plan;
        return 0;
    }

    double pOmega = kDKTikTokDeformOmega0;
    double pZeta = 0.78;
    double dOmega = kDKTikTokDeformOmega0;
    double dZeta = kDKTikTokDeformZeta;
    double duration = DKTikTokSpringComputeTotalDuration(
        pOmega, pZeta, p0 - goal, 0.0,
        dOmega, dZeta, d0, dv0);

    s->x0 = p0;
    s->v0 = 0.0;
    s->goal = goal;
    s->deform0 = d0;
    s->deformV0 = dv0;
    s->deformOmega0 = dOmega;
    s->deformZeta = dZeta;
    s->t0 = isfinite(now) ? now : 0.0;
    s->omega0 = pOmega;
    s->zeta = pZeta;
    s->settlingDuration = duration;
    s->compact = wantCompact;
    s->expanding = wantCompact ? 0 : 1;
    s->animating = 1;

    plan.needsAnimation = 1;
    plan.fromProgress = p0;
    plan.toProgress = goal;
    plan.fromDeform = d0;
    plan.mass = 1.0;
    plan.stiffness = dOmega * dOmega;
    plan.damping = 2.0 * dZeta * dOmega;
    plan.initialVelocity = 0.0;
    plan.duration = duration;
    plan.omega0 = dOmega;
    plan.zeta = dZeta;
    plan.expanding = s->expanding;
    plan.deformOnly = (fabs(p0 - goal) <= 0.002) ? 1 : 0;
    if (planOut) *planOut = plan;
    return 1;
}

// Multi-stage Liquid Glass pose solver:
//   - Anisotropic droplet bloom (expand) / vertical lead cinch (collapse)
//   - Velocity-coupled viscoelastic area-conserving squish
//   - Tactile / boundary deform (upward squish while compact, downward swell while expanded)
//   - Staggered non-overlapping captions (early dissolve on collapse, late emerge on expand)
//   - Exact 1:1 icon counter-scales against the final deformed capsule axes
static inline DKTikTokNativePose DKTikTokSolveLiquidPose(double progress,
                                                       double velocity,
                                                       double deform,
                                                       int expanding,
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
        pose.captionScale = pose.captionAlpha = pose.badgeAlpha = pose.badgeScale = pose.cameraScale = 1.0;
        return pose;
    }

    double p = isfinite(progress) ? DKTikTokClamp(progress, -0.10, 1.10) : 0.0;
    double p01 = DKTikTokClamp(p, 0.0, 1.0);
    double v = isfinite(velocity) ? DKTikTokClamp(velocity, -20.0, 20.0) : 0.0;
    double def = isfinite(deform) ? DKTikTokClamp(deform, -1.0, 1.0) : 0.0;

    int hasCamera = isfinite(cameraDiameter) && cameraDiameter > 0.0;
    double cam = hasCamera ? cameraDiameter : 0.0;
    double gap0 = (hasCamera && isfinite(restGap) && restGap > 0.0) ? restGap : 0.0;
    double compactW = (isfinite(compactCapsuleWidth) && compactCapsuleWidth > 0.0)
        ? fmin(restCapsuleWidth, compactCapsuleWidth)
        : (restCapsuleWidth * kDKTikTokCompactScaleX);
    double compactSx = DKTikTokClamp(compactW / restCapsuleWidth, 0.40, 1.0);
    double compactSy = kDKTikTokCompactScaleY;

    // Smooth direction weight dirW: 0 = collapsing, 1 = expanding (blends smoothly through velocity).
    double baseDir = expanding ? 1.0 : 0.0;
    double velBlend = DKTikTokSmoothstep(0.05, 1.5, fabs(v));
    double velDir = (v < 0.0) ? 1.0 : 0.0;
    double dirW = baseDir * (1.0 - velBlend) + velDir * velBlend;

    // Base rest-locked interpolation (exact endpoints at p=0 and p=1).
    double sx = 1.0 + (compactSx - 1.0) * p;
    double sy = 1.0 + (compactSy - 1.0) * p;

    // Anisotropic liquid droplet morph window (4*p*(1-p) == 0 at p=0 and p=1, 1.0 at p=0.5).
    double midWindow = 4.0 * p01 * (1.0 - p01);
    double expandBloomX = 1.0 + 0.028 * dirW * midWindow;
    double collapseCinchY = 1.0 - 0.014 * (1.0 - dirW) * midWindow;
    sx *= expandBloomX;
    sy *= collapseCinchY;

    // Velocity-coupled viscoelastic tension (exact 1.0 when velocity == 0).
    if (fabs(v) > 1e-4) {
        double vSquish = DKTikTokClamp(0.022 * tanh(v / 5.5), -0.024, 0.024);
        sx *= (1.0 + 0.55 * vSquish);
        sy *= (1.0 - 0.82 * vSquish);
    }

    // Tactile / boundary deformation channel (exact 1.0 / 0.0 when deform == 0).
    double liftY = 0.0;
    if (fabs(def) > 1e-5) {
        if (def > 0.0) {
            // Upward scroll squish while compact / upward pre-tension: tauter sleek pill.
            sx *= (1.0 + 0.024 * def);
            sy *= (1.0 - 0.042 * def);
            liftY = 1.35 * def;
        } else {
            // Downward pull swell while expanded / downward pre-tension: soft cushion.
            double down = -def;
            sx *= (1.0 + 0.032 * down);
            sy *= (1.0 - 0.024 * down);
            liftY = 1.55 * down;
        }
    }

    pose.scaleX = DKTikTokClamp(sx, 0.35, 1.18);
    pose.scaleY = DKTikTokClamp(sy, 0.55, 1.18);
    pose.liftY = DKTikTokClamp(liftY, -4.0, 4.0);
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
    pose.capsuleCenterY = restCapsuleHeight * 0.5 + pose.liftY;
    pose.cameraX = hasCamera ? (groupLeft + pose.capsuleWidth + curGap + curCamD * 0.5) : 0.0;
    pose.cameraY = pose.capsuleCenterY;

    // Exact 1:1 icon aspect ratio at every timestamp, countering all anisotropic capsule morphing.
    double iconScale = 1.0 + (kDKTikTokCompactIconScale - 1.0) * p;
    if (fabs(def) > 1e-5) {
        iconScale *= (1.0 - 0.016 * def);
    }
    pose.iconScale = DKTikTokClamp(iconScale, 0.72, 1.12);
    pose.iconCounterX = pose.iconScale / fmax(0.35, pose.scaleX);
    pose.iconCounterY = pose.iconScale / fmax(0.55, pose.scaleY);

    double inertiaFollow = DKTikTokClamp(-0.14 * v, -1.15, 1.15);
    double deformIconY = (fabs(def) > 1e-5) ? (0.45 * def) : 0.0;
    pose.iconOffsetY = (showLabels ? (-6.8 * (1.0 - p)) : 0.0) + inertiaFollow + deformIconY;

    // Staggered non-overlapping captions:
    //   - Collapsing: dissolve early over p in [0.00, 0.46].
    //   - Expanding:  emerge late over p in [0.54, 0.00].
    double collapseCapAlpha = 1.0 - DKTikTokSmoothstep(0.0, 0.46, p01);
    double expandCapAlpha = 1.0 - DKTikTokSmoothstep(0.0, 0.54, p01);
    pose.captionAlpha = DKTikTokClamp(collapseCapAlpha * (1.0 - dirW) + expandCapAlpha * dirW, 0.0, 1.0);
    pose.captionScale = DKTikTokClamp(1.0 + (0.78 - 1.0) * p, 0.70, 1.08);
    pose.captionLocalY = 20.0 + (15.0 - 20.0) * p;
    if (hideBadgeWhenCompact) {
        double badgeT = DKTikTokClamp(p01 / 0.85, 0.0, 1.0);
        pose.badgeAlpha = DKTikTokClamp(pow(1.0 - badgeT, 1.25), 0.0, 1.0);
        pose.badgeScale = DKTikTokClamp(1.0 + (0.45 - 1.0) * DKTikTokSmoothstep(0.0, 0.88, p01), 0.40, 1.06);
        pose.badgeOffsetY = pose.iconOffsetY + 3.5 * badgeT;
    } else {
        pose.badgeAlpha = 1.0;
        pose.badgeScale = 1.0;
        pose.badgeOffsetY = pose.iconOffsetY;
    }
    return pose;
}

// Per-slot pose solver applying center-out phase lag while keeping exact 1:1 counter-scales
// relative to the instantaneous host capsule `(hostPose.scaleX, hostPose.scaleY)`.
static inline DKTikTokNativePose DKTikTokSolveSlotPose(const DKTikTokSpringState *s,
                                                     double dt,
                                                     double normalizedCenterDist,
                                                     const DKTikTokNativePose *hostPose,
                                                     int showLabels,
                                                     int hideBadgeWhenCompact) {
    DKTikTokNativePose slotPose = hostPose ? *hostPose : (DKTikTokNativePose){0};
    if (!hostPose) return slotPose;
    double slotP = s ? s->goal : 0.0;
    double slotVel = 0.0;
    double deform = 0.0;
    if (s) {
        DKTikTokEvalSlotProgress(s, dt, normalizedCenterDist, &slotP, &slotVel);
        DKTikTokSpringEvalDeformAtDelta(s, dt, &deform, NULL);
    }
    double p = DKTikTokClamp(slotP, -0.10, 1.10);
    double p01 = DKTikTokClamp(p, 0.0, 1.0);
    double dirW = (s && s->expanding) ? 1.0 : 0.0;
    double velBlend = DKTikTokSmoothstep(0.05, 1.5, fabs(slotVel));
    dirW = dirW * (1.0 - velBlend) + ((slotVel < 0.0) ? 1.0 : 0.0) * velBlend;

    double iconScale = 1.0 + (kDKTikTokCompactIconScale - 1.0) * p;
    if (fabs(deform) > 1e-5) {
        iconScale *= (1.0 - 0.016 * deform);
    }
    slotPose.iconScale = DKTikTokClamp(iconScale, 0.72, 1.12);
    // Exact counter-scale against host capsule axes guarantees zero horizontal/vertical distortion.
    slotPose.iconCounterX = slotPose.iconScale / fmax(0.35, hostPose->scaleX);
    slotPose.iconCounterY = slotPose.iconScale / fmax(0.55, hostPose->scaleY);

    double inertiaFollow = DKTikTokClamp(-0.14 * slotVel, -1.15, 1.15);
    double deformIconY = (fabs(deform) > 1e-5) ? (0.45 * deform) : 0.0;
    slotPose.iconOffsetY = (showLabels ? (-6.8 * (1.0 - p)) : 0.0) + inertiaFollow + deformIconY;

    double collapseCapAlpha = 1.0 - DKTikTokSmoothstep(0.0, 0.46, p01);
    double expandCapAlpha = 1.0 - DKTikTokSmoothstep(0.0, 0.54, p01);
    slotPose.captionAlpha = DKTikTokClamp(collapseCapAlpha * (1.0 - dirW) + expandCapAlpha * dirW, 0.0, 1.0);
    slotPose.captionScale = DKTikTokClamp(1.0 + (0.78 - 1.0) * p, 0.70, 1.08);
    slotPose.captionLocalY = 20.0 + (15.0 - 20.0) * p;
    if (hideBadgeWhenCompact) {
        double badgeT = DKTikTokClamp(p01 / 0.85, 0.0, 1.0);
        slotPose.badgeAlpha = DKTikTokClamp(pow(1.0 - badgeT, 1.25), 0.0, 1.0);
        slotPose.badgeScale = DKTikTokClamp(1.0 + (0.45 - 1.0) * DKTikTokSmoothstep(0.0, 0.88, p01), 0.40, 1.06);
        slotPose.badgeOffsetY = slotPose.iconOffsetY + 3.5 * badgeT;
    } else {
        slotPose.badgeAlpha = 1.0;
        slotPose.badgeScale = 1.0;
        slotPose.badgeOffsetY = slotPose.iconOffsetY;
    }
    return slotPose;
}

// Convenience wrapper preserving exact compatibility with static/rest callers.
static inline DKTikTokNativePose DKTikTokSolveNativePose(double progress,
                                                         double restCapsuleWidth,
                                                         double restCapsuleHeight,
                                                         double compactCapsuleWidth,
                                                         double cameraDiameter,
                                                         double restGap,
                                                         int showLabels,
                                                         int hideBadgeWhenCompact) {
    return DKTikTokSolveLiquidPose(progress, 0.0, 0.0, 0,
                                   restCapsuleWidth, restCapsuleHeight,
                                   compactCapsuleWidth, cameraDiameter, restGap,
                                   showLabels, hideBadgeWhenCompact);
}

// --- Zero-Dead-Zone Pre-Tension, Same-Direction Squish & Zero-Debt Reversal Trigger ---

static inline void DKTikTokScrollTriggerBegin(DKTikTokScrollTrigger *tr, int currentCompact, double startY) {
    if (!tr) return;
    double y0 = isfinite(startY) ? startY : 0.0;
    tr->active = 1;
    tr->targetCompact = currentCompact ? 1 : 0;
    tr->triggered = 0;
    tr->verticalLocked = 0;
    tr->inPreTension = 0;
    tr->inSameDirDeform = 0;
    tr->anchorY = y0;
    tr->extremeY = y0;
    tr->lastY = y0;
    tr->lastVelY = 0.0;
    tr->liveProgress = currentCompact ? 1.0 : 0.0;
    tr->liveDeform = 0.0;
}

static inline void DKTikTokScrollTriggerReset(DKTikTokScrollTrigger *tr) {
    if (!tr) return;
    DKTikTokScrollTrigger zero = {0};
    *tr = zero;
}

static inline DKTikTokScrollTriggerResult DKTikTokScrollTriggerStep(DKTikTokScrollTrigger *tr,
                                                                    double dx, double y,
                                                                    double velY, double scrollDeltaY,
                                                                    int ended) {
    DKTikTokScrollTriggerResult res = {0, tr ? tr->targetCompact : 0, 0.0, 0, 0.0, 0.0, 0, 0.0, 0.0};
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
        if (tableScrolled || (relY >= kDKTikTokPreTensionStart && relY > kDKTikTokVerticalRatio * fabs(dx))) {
            tr->verticalLocked = 1;
        }
    }

    tr->lastY = effY;
    tr->lastVelY = velY;
    double threshold = tr->triggered ? kDKTikTokReversalDistance : kDKTikTokTriggerDistance;

    if (tr->targetCompact == 0) {
        if (effY > tr->extremeY) {
            tr->extremeY = effY;
        }
        double upPts = tr->extremeY - effY;
        double downPts = effY - tr->anchorY;

        if (upPts >= threshold) {
            tr->targetCompact = 1;
            tr->triggered = 1;
            tr->inPreTension = 0;
            tr->inSameDirDeform = 0;
            tr->extremeY = effY;
            res.shouldTrigger = 1;
            res.targetCompact = 1;
            res.speedPts = fabs(velY);
            res.liveProgress = tr->liveProgress;
            res.liveDeform = tr->liveDeform;
            tr->liveProgress = 1.0;
            tr->liveDeform = 0.0;
        } else if (!tr->triggered && upPts >= kDKTikTokPreTensionStart) {
            // Pre-tension toward compact (0 -> 0.06) with subtle taut squish.
            double frac = DKTikTokClamp(upPts / kDKTikTokTriggerDistance, 0.0, 1.0);
            tr->inPreTension = 1;
            tr->inSameDirDeform = 0;
            tr->liveProgress = 0.06 * frac;
            tr->liveDeform = 0.35 * tanh(upPts / 6.0);
            res.hasLivePose = 1;
            res.liveProgress = tr->liveProgress;
            res.liveDeform = tr->liveDeform;
        } else if (!tr->triggered && downPts >= kDKTikTokPreTensionStart) {
            // Same-direction downward pull while already expanded -> soft cushion swell.
            tr->inSameDirDeform = 1;
            tr->inPreTension = 0;
            tr->liveProgress = 0.0;
            tr->liveDeform = -tanh(downPts / 26.0);
            res.hasLivePose = 1;
            res.liveProgress = 0.0;
            res.liveDeform = tr->liveDeform;
        }
    } else {
        if (effY < tr->extremeY) {
            tr->extremeY = effY;
        }
        double downPts = effY - tr->extremeY;
        double upPts = tr->anchorY - effY;

        if (downPts >= threshold) {
            tr->targetCompact = 0;
            tr->triggered = 1;
            tr->inPreTension = 0;
            tr->inSameDirDeform = 0;
            tr->extremeY = effY;
            res.shouldTrigger = 1;
            res.targetCompact = 0;
            res.speedPts = fabs(velY);
            res.liveProgress = tr->liveProgress;
            res.liveDeform = tr->liveDeform;
            tr->liveProgress = 0.0;
            tr->liveDeform = 0.0;
        } else if (!tr->triggered && downPts >= kDKTikTokPreTensionStart) {
            // Pre-tension toward expanded (1 -> 0.94) with soft swell.
            double frac = DKTikTokClamp(downPts / kDKTikTokTriggerDistance, 0.0, 1.0);
            tr->inPreTension = 1;
            tr->inSameDirDeform = 0;
            tr->liveProgress = 1.0 - 0.06 * frac;
            tr->liveDeform = -0.35 * tanh(downPts / 6.0);
            res.hasLivePose = 1;
            res.liveProgress = tr->liveProgress;
            res.liveDeform = tr->liveDeform;
        } else if (!tr->triggered && upPts >= kDKTikTokPreTensionStart) {
            // Same-direction upward video swipe while already compact -> liquid squish pulse!
            tr->inSameDirDeform = 1;
            tr->inPreTension = 0;
            tr->liveProgress = 1.0;
            tr->liveDeform = tanh(upPts / 26.0);
            res.hasLivePose = 1;
            res.liveProgress = 1.0;
            res.liveDeform = tr->liveDeform;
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
                    res.hasLivePose = 0;
                    res.liveProgress = tr->liveProgress;
                    res.liveDeform = tr->liveDeform;
                } else if (tr->targetCompact == 1 && projDown >= kDKTikTokTriggerDistance) {
                    tr->targetCompact = 0;
                    tr->triggered = 1;
                    res.shouldTrigger = 1;
                    res.targetCompact = 0;
                    res.speedPts = fabs(velY);
                    res.hasLivePose = 0;
                    res.liveProgress = tr->liveProgress;
                    res.liveDeform = tr->liveDeform;
                } else if (tr->inPreTension || tr->inSameDirDeform) {
                    // Release a pre-tension drag or same-direction scroll pulse -> spring back!
                    double pulseVel = 0.0;
                    if (tr->inSameDirDeform) {
                        double sameDirSpeed = (tr->targetCompact == 1) ? fmax(0.0, -velY) : fmax(0.0, velY);
                        double impulse = DKTikTokClamp(sameDirSpeed / 650.0, 0.0, 4.5);
                        pulseVel = (tr->targetCompact == 1) ? impulse : -impulse;
                    }
                    res.hasLivePose = 0;
                    res.shouldRebound = 1;
                    res.liveProgress = tr->liveProgress;
                    res.reboundDeform = tr->liveDeform;
                    res.reboundVel = pulseVel;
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
        tr->inPreTension = 0;
        tr->inSameDirDeform = 0;
    }

    return res;
}

// --- Stepless Continuous Liquid-Glass Engine (Video 3 + liquidglass.onemorethink.dev) ---
//
// Core guarantees:
//   1. Strict direction faithfulness: upward window delta (dy < 0) ALWAYS shrinks/fades toward 1.0;
//      downward window delta (dy > 0) ALWAYS expands/reveals toward 0.0.
//   2. Zero reversal debt: targetProgress clamps to [0, 1]; boundary over-pull feeds a soft tanh
//      rubber-band deform channel that releases immediately on reversal.
//   3. Sample the finger position once per presentation frame. Only the elastic details
//      and the post-release settle use springs.
//   4. Stepless continuous pose for BOTH capsule dimensions AND tab captions across p in [0, 1],
//      with strict 1:1 icon aspect ratio at every frame.

typedef struct {
    double progress;         // Visual progress (0 = MAX expanded, 1 = MIN compact, slight organic spring overshoot)
    double velocity;         // Progress velocity (units/sec)
    double targetProgress;   // Continuous finger target clamped strictly to [0.0, 1.0]
    double deform;           // Live boundary rubber-band squish/swell [-0.85, +0.85]
    double deformVel;        // Deform velocity (units/sec)
    double targetDeform;     // Rubber-band boundary over-pull target
    double flex;             // Viscoelastic liquid breathing channel (inspired by liquidglass createFlex)
    double flexVel;          // Flex velocity
    double lastWindowY;      // Last finger Y in window coordinates (immune to table contentOffset jumps)
    double startWindowY;     // Initial finger Y in window coordinates
    double startProgress;    // Progress captured at drag begin
    double strokePts;        // Full 0 -> 1 drag travel distance (pt)
    double settleResponse;   // Release settle spring response (seconds)
    double settleDamping;    // Release settle spring damping ratio
    double lastVelY;         // Latest finger vertical velocity (pt/s)
    double recentDy;         // Decayed recent vertical travel (pt) guarding against thumb lift-off velocity inversion
    double lastSampleTime;   // Touch timestamp, independent of display-link cadence
    double sampleInterval;   // Only for a continuing vertical stroke
    double dragFrameInterval; // Last regular display interval, independent of touch delivery
    double pendingReverse;    // Short reversal awaiting presentation or lift-off
    double releaseTime;      // Current position on the compositor's release timeline
    double overDragAccum;    // Raw boundary over-pull accumulator (mapped asymptotically via tanh to targetDeform)
    int dragging;            // 1 while finger is actively driving continuous progress
    int verticalLocked;      // 1 once vertical drag intent is confirmed
    int horizontalWake;      // 1 when currently driven by horizontal wake
    int compact;             // Committed logical compact state (0 = MAX, 1 = MIN)
    int expanding;           // 1 when last movement/target heads toward 0.0
    int active;              // Needs another frame. A stationary drag keeps its anchor while paused.
} DKTikTokContinuousState;

// Soft asymptotic rubber-band past [lo, hi] (matching liquidglass.onemorethink.dev soft()).
static inline double DKTikTokSoftRubberBand(double x, double lo, double hi, double range) {
    if (!isfinite(x)) return lo;
    double r = (isfinite(range) && range > 1e-6) ? range : 0.085;
    if (x < lo) return lo - r * tanh((lo - x) / r);
    if (x > hi) return hi + r * tanh((x - hi) / r);
    return x;
}

// Closed-form exact damped spring step (matching liquidglass.onemorethink.dev stepSpring()).
static inline void DKTikTokStepScalarSpring(double *pos, double *vel, double target,
                                            double response, double damping, double dt) {
    if (!pos || !vel) return;
    double x = isfinite(*pos) ? *pos : target;
    double v = isfinite(*vel) ? *vel : 0.0;
    double g = isfinite(target) ? target : 0.0;
    if (!isfinite(dt) || dt <= 0.0) {
        *pos = x;
        *vel = v;
        return;
    }
    if (dt > 0.05) dt = 0.05;
    double resp = (isfinite(response) && response > 0.01) ? response : 0.36;
    double zeta = isfinite(damping) ? DKTikTokClamp(damping, 0.35, 1.50) : 0.80;
    double omega = (2.0 * 3.14159265358979323846) / resp;
    double err = x - g;
    double newErr = 0.0;
    double newVel = 0.0;

    if (zeta < 0.9999) {
        double alpha = zeta * omega;
        double wd = omega * sqrt(fmax(1e-9, 1.0 - zeta * zeta));
        double decay = exp(-alpha * dt);
        double c = cos(wd * dt);
        double sn = sin(wd * dt);
        double A = err;
        double B = (v + alpha * err) / wd;
        newErr = decay * (A * c + B * sn);
        newVel = decay * ((B * wd - A * alpha) * c - (A * wd + B * alpha) * sn);
    } else if (zeta <= 1.0001) {
        double decay = exp(-omega * dt);
        double B = v + omega * err;
        newErr = (err + B * dt) * decay;
        newVel = (v - omega * B * dt) * decay;
    } else {
        double root = sqrt(fmax(1e-9, zeta * zeta - 1.0));
        double r1 = -omega * (zeta - root);
        double r2 = -omega * (zeta + root);
        double c1 = (v - r2 * err) / (r1 - r2);
        double c2 = err - c1;
        double e1 = exp(r1 * dt);
        double e2 = exp(r2 * dt);
        newErr = c1 * e1 + c2 * e2;
        newVel = c1 * r1 * e1 + c2 * r2 * e2;
    }

    if (!isfinite(newErr) || !isfinite(newVel)) {
        *pos = g;
        *vel = 0.0;
        return;
    }
    *pos = g + newErr;
    *vel = newVel;
}

static inline void DKTikTokContinuousReset(DKTikTokContinuousState *st, int compact) {
    if (!st) return;
    double p = compact ? 1.0 : 0.0;
    DKTikTokContinuousState zero = {0};
    *st = zero;
    st->progress = p;
    st->targetProgress = p;
    st->startProgress = p;
    st->strokePts = kDKTikTokContinuousStrokePts;
    st->settleResponse = kDKTikTokContinuousSettleResponse;
    st->settleDamping = kDKTikTokContinuousSettleDamping;
    st->compact = compact ? 1 : 0;
    st->expanding = compact ? 0 : 1;
    st->active = 0;
}

static inline void DKTikTokContinuousBeginDrag(DKTikTokContinuousState *st, double windowY) {
    if (!st) return;
    if (!isfinite(st->strokePts) || st->strokePts < 40.0) {
        st->strokePts = kDKTikTokContinuousStrokePts;
    }
    double y0 = isfinite(windowY) ? windowY : 0.0;
    double curP = isfinite(st->progress) ? DKTikTokClamp(st->progress, 0.0, 1.0) : (st->compact ? 1.0 : 0.0);
    st->targetProgress = curP;
    st->startProgress = curP;
    st->startWindowY = y0;
    st->lastWindowY = y0;
    st->lastSampleTime = st->sampleInterval = st->releaseTime = 0.0;
    st->dragFrameInterval = st->pendingReverse = 0.0;
    st->lastVelY = 0.0;
    st->recentDy = 0.0;
    st->overDragAccum = 0.0;
    st->velocity = 0.0;
    st->targetDeform = 0.0;
    st->dragging = 1;
    st->verticalLocked = 0;
    st->horizontalWake = 0;
    st->active = 1;
}

// Incremental window-Y drag step: strictly direction-faithful, zero reversal debt.
// `dx` is cumulative horizontal offset from drag origin (used only for the initial horizontal gate);
// `windowY` is the finger's live Y coordinate in window space.
static inline void DKTikTokContinuousUpdateDrag(DKTikTokContinuousState *st,
                                                double dx, double windowY, double velY) {
    if (!st || !st->dragging || !isfinite(windowY)) return;
    if (!isfinite(dx)) dx = 0.0;
    if (!isfinite(velY)) velY = 0.0;
    double stroke = (isfinite(st->strokePts) && st->strokePts >= 40.0)
        ? st->strokePts : kDKTikTokContinuousStrokePts;

    double dy = windowY - st->lastWindowY;
    st->lastWindowY = windowY;
    st->lastVelY = velY;

    if (!st->verticalLocked) {
        double totDy = windowY - st->startWindowY;
        if (fabs(totDy) < 1.0) return;
        if (fabs(dx) > 3.0 && fabs(totDy) <= 0.90 * fabs(dx)) return;
        st->verticalLocked = 1;
        // Absorb the initial unlock travel cleanly from startWindowY so there is zero dead-zone step.
        dy = totDy;
    }

    dy = DKTikTokClamp(dy, -260.0, 260.0);
    if (fabs(dy) < 1e-6) return;
    // A short lift-off wobble still moves the pose, but should not erase the
    // direction evidence used below to reject an opposing velocity spike.
    if (dy * st->recentDy < 0.0 && fabs(dy) >= 4.0) st->recentDy = 0.0;
    st->recentDy = st->recentDy * 0.60 + dy;

    // UIKit Y increases downward:
    //   - finger moves UP   (dy < 0) => deltaP > 0 => shrink toward 1.0
    //   - finger moves DOWN (dy > 0) => deltaP < 0 => expand toward 0.0
    double deltaP = (-dy) / stroke;
    // A fast stroke may have queued more travel than the display has shown.
    // On reversal start at the visible pose instead of unwinding that travel.
    // Keep the previous destination for lift-off jitter until a frame actually
    // presents the reversal. A small turn while still dragging must not wait
    // for the release velocity filter to forget the previous stroke.
    if (st->pendingReverse * deltaP > 0.0)
        st->targetProgress = DKTikTokClamp(st->progress + st->pendingReverse, 0.0, 1.0);
    st->pendingReverse = 0.0;
    if (deltaP * (st->targetProgress - st->progress) < 0.0) {
        if (dy * st->recentDy > 0.0) st->targetProgress = st->progress;
        else st->pendingReverse = deltaP;
    }
    double rawNext = st->targetProgress + deltaP;

    if (rawNext > 1.0) {
        double excess = rawNext - 1.0;
        st->targetProgress = 1.0;
        if (st->overDragAccum < 0.0) st->overDragAccum = 0.0;
        st->overDragAccum = DKTikTokClamp(st->overDragAccum + excess * 0.85, 0.0, 2.4);
        // Already-compact consecutive video swipes use restrained asymptotic tension (zero hard-clamp wall).
        double cap = (st->startProgress >= 0.96) ? 0.24 : 0.56;
        st->targetDeform = cap * tanh(st->overDragAccum / cap);
    } else if (rawNext < 0.0) {
        double excess = rawNext;
        st->targetProgress = 0.0;
        if (st->overDragAccum > 0.0) st->overDragAccum = 0.0;
        st->overDragAccum = DKTikTokClamp(st->overDragAccum + excess * 0.85, -2.4, 0.0);
        double cap = (st->startProgress <= 0.04) ? 0.24 : 0.56;
        st->targetDeform = cap * tanh(st->overDragAccum / cap);
    } else {
        st->targetProgress = rawNext;
        st->overDragAccum *= 0.25;
        if (fabs(st->overDragAccum) < 0.005) st->overDragAccum = 0.0;
        if (st->targetDeform != 0.0) {
            st->targetDeform *= 0.35;
            if (fabs(st->targetDeform) < 0.01) st->targetDeform = 0.0;
        }
    }

    if (dy > 0.05) st->expanding = 1;
    else if (dy < -0.05) st->expanding = 0;

    if (st->progress != st->targetProgress || st->deform != st->targetDeform) st->active = 1;
}

// A 60 Hz touch stream on a 120 Hz display otherwise repeats every position
// twice. Only split a regular, same-direction sample. Never predict travel.
static inline void DKTikTokContinuousSampleDrag(DKTikTokContinuousState *st, double dx,
                                                double y, double velY, double timestamp) {
    double dy = y - st->lastWindowY;
    double interval = timestamp - st->lastSampleTime;
    st->sampleInterval = (st->verticalLocked && dy * st->recentDy > 0.0 &&
                          interval > 0.0 && interval <= 0.021) ? interval : 0.0;
    st->lastSampleTime = timestamp;
    DKTikTokContinuousUpdateDrag(st, dx, y, velY);
}

// Continuous stepless horizontal wake while compact (expandFraction in [0, 1] maps progress 1.0 -> 0.0).
static inline void DKTikTokContinuousUpdateHorizontalWake(DKTikTokContinuousState *st,
                                                          double expandFraction) {
    if (!st || !st->dragging) return;
    double frac = isfinite(expandFraction) ? DKTikTokClamp(expandFraction, 0.0, 1.0) : 0.0;
    st->horizontalWake = 1;
    st->sampleInterval = 0.0;
    st->verticalLocked = 1;
    st->targetProgress = DKTikTokClamp(1.0 - frac, 0.0, 1.0);
    st->targetDeform = 0.0;
    st->expanding = 1;
    st->active = 1;
}

static inline void DKTikTokContinuousResolveSettleParams(double swipeSpeedPts, int velocityAdaptive,
                                                         double *respOut, double *dampOut) {
    if (!velocityAdaptive) {
        if (respOut) *respOut = kDKTikTokContinuousSettleResponse;
        if (dampOut) *dampOut = kDKTikTokContinuousSettleDamping;
        return;
    }
    double spd = isfinite(swipeSpeedPts) ? fabs(swipeSpeedPts) : 0.0;
    double tSlow = DKTikTokSmoothstep(120.0, 560.0, spd);
    double tFast = DKTikTokSmoothstep(560.0, 1400.0, spd);
    double resp = 0.40 + (0.32 - 0.40) * tSlow + (0.25 - 0.32) * tFast;
    double damp = 0.88 + (0.86 - 0.88) * tSlow + (0.83 - 0.86) * tFast;
    if (respOut) *respOut = DKTikTokClamp(resp, 0.24, 0.44);
    if (dampOut) *dampOut = DKTikTokClamp(damp, 0.78, 0.92);
}

static inline int DKTikTokContinuousEndDrag(DKTikTokContinuousState *st, double velY,
                                            int velocityAdaptive,
                                            int forcedCompact, int forcedCancel) {
    if (!st) return 0;
    double stroke = (isfinite(st->strokePts) && st->strokePts >= 40.0)
        ? st->strokePts : kDKTikTokContinuousStrokePts;
    double vY = isfinite(velY) ? DKTikTokClamp(velY, -2800.0, 2800.0) : 0.0;
    double effVelY = vY;
    // Suppress thumb lift-off velocity spikes opposing actual recent finger travel.
    if (fabs(st->recentDy) >= 4.0 && effVelY * st->recentDy < 0.0) {
        effVelY = 0.0;
    }
    double prevTargetDeform = st->targetDeform;
    // The last touch determines the destination. The spring starts at the
    // last displayed pose, even when a flick ends between two refreshes.
    int wantCompact = st->compact;
    if (forcedCompact == 0 || forcedCompact == 1) {
        wantCompact = forcedCompact;
    } else if (forcedCancel) {
        wantCompact = (st->progress >= 0.5) ? 1 : 0;
    } else if (!st->verticalLocked && !st->horizontalWake && fabs(effVelY) < 220.0) {
        wantCompact = (st->startProgress >= 0.5) ? 1 : 0;
    } else {
        double projDelta = DKTikTokClamp((-effVelY * kDKTikTokContinuousProjectionSec) / stroke, -0.45, 0.45);
        double projected = st->targetProgress + projDelta;
        wantCompact = (projected >= 0.50) ? 1 : 0;
    }

    double goal = wantCompact ? 1.0 : 0.0;
    st->dragging = 0;
    st->verticalLocked = 0;
    st->horizontalWake = 0;
    st->recentDy = 0.0;
    st->overDragAccum = 0.0;
    st->compact = wantCompact;
    st->expanding = (wantCompact == 0) ? 1 : 0;
    st->targetProgress = goal;
    st->targetDeform = 0.0;

    DKTikTokContinuousResolveSettleParams(fabs(effVelY), velocityAdaptive,
                                          &st->settleResponse, &st->settleDamping);
    // Carry only velocity toward the goal. A near-complete flick must not launch
    // a full-speed spring through an endpoint just a fraction of a point away.
    double remain = goal - st->progress;
    double fingerRate = -effVelY / stroke;
    double limit = fmin(6.5, fabs(remain) * (6.283185307179586 * st->settleDamping) / st->settleResponse);
    st->velocity = fingerRate * remain > 0.0 ? DKTikTokClamp(fingerRate, -limit, limit) : 0.0;
    // Skip post-release outward deform impulse when the swipe started already at the target endpoint
    // (e.g. consecutive video swipes while already compact), cutting 350ms of redundant 120Hz layer churn
    // right during incoming video cell mount & decoder prepare.
    int startedAtSameEndpoint = (wantCompact && st->startProgress >= 0.96)
        || (!wantCompact && st->startProgress <= 0.04);
    if (startedAtSameEndpoint) {
        if (st->deform * st->deformVel > 0.0) st->deformVel = 0.0;
    } else if (fabs(remain) <= 0.008 && fabs(prevTargetDeform) > 0.04) {
        double sameDirSpeed = wantCompact ? fmax(0.0, -effVelY) : fmax(0.0, effVelY);
        double impulse = DKTikTokClamp(sameDirSpeed / 850.0, 0.0, 1.8);
        st->deformVel += wantCompact ? impulse : -impulse;
    }

    st->active = 1;
    return wantCompact;
}

static inline void DKTikTokContinuousTriggerCompact(DKTikTokContinuousState *st, int compact,
                                                    double swipeSpeedPts, int velocityAdaptive,
                                                    int animated) {
    if (!st) return;
    int wantCompact = compact ? 1 : 0;
    double goal = wantCompact ? 1.0 : 0.0;
    if (!animated) {
        DKTikTokContinuousReset(st, wantCompact);
        return;
    }
    st->dragging = 0;
    st->verticalLocked = 0;
    st->horizontalWake = 0;
    st->recentDy = 0.0;
    st->compact = wantCompact;
    st->expanding = (wantCompact == 0) ? 1 : 0;
    st->targetProgress = goal;
    st->targetDeform = 0.0;
    double remain = goal - st->progress;
    if (st->velocity * remain < 0.0) st->velocity = 0.0;
    DKTikTokContinuousResolveSettleParams(swipeSpeedPts, velocityAdaptive,
                                          &st->settleResponse, &st->settleDamping);
    st->active = 1;
}

// A zero return permits pausing the clock, including during a stationary hold.
static inline int DKTikTokContinuousStep(DKTikTokContinuousState *st, double dt) {
    if (!st || !st->active) return 0;
    if (!isfinite(dt) || dt <= 0.0) return st->active ? 1 : 0;
    if (dt > 0.05) dt = 0.05;

    if (st->dragging) {
        if (!st->horizontalWake) {
            // A missed refresh did not present intermediate positions. Use one
            // normal tick for both travel and flex instead of a catch-up jump.
            if (dt >= 1.0 / 120.0 - 0.001 && dt <= 1.0 / 60.0 + 0.001) st->dragFrameInterval = dt;
            else if (dt >= 0.025 && st->dragFrameInterval > 0.0) dt = st->dragFrameInterval;
            if (st->pendingReverse != 0.0) {
                st->targetProgress = DKTikTokClamp(st->progress + st->pendingReverse, 0.0, 1.0);
                st->pendingReverse = 0.0;
            }
        }
        double next = st->targetProgress;
        if (st->sampleInterval >= dt * 1.75 && st->sampleInterval <= dt * 2.25
            && (next - st->progress) * st->recentDy < 0.0 && next > 0.0 && next < 1.0) {
            next = (st->progress + next) * 0.5;
        }
        st->sampleInterval = 0.0;
        if (!st->horizontalWake) {
            // Cap only large, coalesced movements (7.5 pt per 120 Hz frame).
            // Do not replay a stalled frame as one full-width jump.
            double travel = 9.0 * fmin(dt, 1.0 / 60.0);
            next = DKTikTokClamp(next, st->progress - travel, st->progress + travel);
        }
        double rawVel = DKTikTokClamp((next - st->progress) / dt, -6.5, 6.5);
        double velAlpha = -expm1(-dt / 0.014);
        st->velocity += (rawVel - st->velocity) * velAlpha;
        if (fabs(rawVel) < 1e-5 && fabs(st->velocity) < 0.006) st->velocity = 0.0;
        st->progress = next;
    } else {
        // Keep the analytical spring ODE state continuous without per-frame tanh overwrite kinks;
        // soft rubber-band compression is applied smoothly at visual pose evaluation time.
        DKTikTokStepScalarSpring(&st->progress, &st->velocity, st->targetProgress,
                                 st->settleResponse, st->settleDamping, dt);
        st->progress = DKTikTokClamp(st->progress, -0.12, 1.12);
    }

    int macroAtEndpoint = (!st->dragging && fabs(st->progress - st->targetProgress) <= 0.002 && fabs(st->velocity) <= 0.02);
    double deformGoal = st->dragging ? st->targetDeform : 0.0;
    double deformResp = st->dragging ? 0.090 : (macroAtEndpoint ? 0.13 : kDKTikTokContinuousDeformResponse);
    double deformDamp = st->dragging ? 0.94 : (macroAtEndpoint ? 0.96 : kDKTikTokContinuousDeformDamping);
    DKTikTokStepScalarSpring(&st->deform, &st->deformVel, deformGoal, deformResp, deformDamp, dt);
    st->deform = DKTikTokClamp(st->deform, -0.85, 0.85);

    double flexTarget = DKTikTokClamp(st->velocity * 0.09, -0.45, 0.45);
    DKTikTokStepScalarSpring(&st->flex, &st->flexVel, flexTarget,
                             kDKTikTokContinuousFlexResponse, kDKTikTokContinuousFlexDamping, dt);
    st->flex = DKTikTokClamp(st->flex, -0.60, 0.60);

    if (fabs(st->progress - st->targetProgress) <= 0.0008
        && fabs(st->velocity) <= 0.008
        && fabs(st->deform - deformGoal) <= 0.0025
        && fabs(st->deformVel) <= 0.015
        && fabs(st->flex) <= 0.0025
        && fabs(st->flexVel) <= 0.015) {
        st->progress = st->targetProgress;
        st->velocity = 0.0;
        st->deform = deformGoal;
        st->deformVel = 0.0;
        st->flex = 0.0;
        st->flexVel = 0.0;
        st->active = 0;
        return 0;
    }
    st->active = 1;
    return 1;
}

// Follow the same release trajectory as Core Animation after delayed callbacks.
// Dragging continues to use the newest touch. Never integrate a stalled frame
// as one large elastic step or repeat a missed frame on the next tick.
static inline int DKTikTokContinuousDisplayStep(DKTikTokContinuousState *st, double dt, double targetTime) {
    if (st->releaseTime <= 0.0 || st->dragging) return DKTikTokContinuousStep(st, dt);
    double remaining = targetTime - st->releaseTime;
    if (!(remaining > 0.0)) return st->active;
    st->releaseTime = targetTime;
    if (remaining >= 1.0) {
        DKTikTokContinuousReset(st, st->compact);
        st->releaseTime = targetTime;
        return 0;
    }
    while (st->active && remaining > 1e-7) {
        double step = fmin(remaining, 1.0 / 120.0);
        DKTikTokContinuousStep(st, step);
        remaining -= step;
    }
    return st->active;
}

// Stepless continuous pose solver matching Video 3 (both capsule scaling AND captions modulate
// smoothly across p in [0, 1], with exact 1:1 icon aspect ratio and direction-faithful rubber-band).
static inline DKTikTokNativePose DKTikTokSolveContinuousPose(double progress,
                                                             double velocity,
                                                             double deform,
                                                             double flex,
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
        pose.captionScale = pose.captionAlpha = pose.badgeAlpha = pose.badgeScale = pose.cameraScale = 1.0;
        return pose;
    }

    double p = isfinite(progress) ? DKTikTokSoftRubberBand(progress, 0.0, 1.0, 0.055) : 0.0;
    double p01 = DKTikTokClamp(p, 0.0, 1.0);
    (void)velocity;
    double def = isfinite(deform) ? DKTikTokClamp(deform, -0.85, 0.85) : 0.0;
    double flx = isfinite(flex) ? DKTikTokClamp(flex, -0.60, 0.60) : 0.0;

    int hasCamera = isfinite(cameraDiameter) && cameraDiameter > 0.0;
    double cam = hasCamera ? cameraDiameter : 0.0;
    double gap0 = (hasCamera && isfinite(restGap) && restGap > 0.0) ? restGap : 0.0;
    double compactW = (isfinite(compactCapsuleWidth) && compactCapsuleWidth > 0.0)
        ? fmin(restCapsuleWidth, compactCapsuleWidth)
        : (restCapsuleWidth * kDKTikTokCompactScaleX);
    double compactSx = DKTikTokClamp(compactW / restCapsuleWidth, 0.40, 1.0);
    double compactSy = kDKTikTokContinuousCompactScaleY;

    // Stepless linear-continuous base dimensions (exact endpoints at p=0 and p=1).
    double sx = 1.0 + (compactSx - 1.0) * p;
    double sy = 1.0 + (compactSy - 1.0) * p;

    // Subtle volume-preserving liquid-glass viscoelastic flex (exact 1.0 at rest).
    if (fabs(flx) > 1e-4) {
        sx *= (1.0 - 0.022 * flx);
        sy *= (1.0 + 0.018 * flx);
    }

    // Direction-faithful boundary rubber-band:
    //   def > 0 (pulling UP while compact): tauter pill + subtle UP lift (negative Y in UIKit).
    //   def < 0 (pulling DOWN while expanded): gentle swell + subtle DOWN cushion (positive Y).
    double liftY = 0.0;
    if (fabs(def) > 1e-5) {
        if (def > 0.0) {
            sx *= (1.0 + 0.022 * def);
            sy *= (1.0 - 0.034 * def);
            liftY = -1.50 * def;
        } else {
            double down = -def;
            sx *= (1.0 + 0.026 * down);
            sy *= (1.0 - 0.020 * down);
            liftY = 1.70 * down;
        }
    }

    pose.scaleX = DKTikTokClamp(sx, 0.35, 1.16);
    pose.scaleY = DKTikTokClamp(sy, 0.55, 1.16);
    pose.liftY = DKTikTokClamp(liftY, -4.0, 4.0);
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
    pose.capsuleCenterY = restCapsuleHeight * 0.5 + pose.liftY;
    pose.cameraX = hasCamera ? (groupLeft + pose.capsuleWidth + curGap + curCamD * 0.5) : 0.0;
    pose.cameraY = pose.capsuleCenterY;

    // Exact 1:1 icon aspect ratio at every frame across all intermediate progress values.
    double iconScale = 1.0 + (kDKTikTokCompactIconScale - 1.0) * p;
    if (fabs(def) > 1e-5) {
        iconScale *= (1.0 - 0.012 * def);
    }
    pose.iconScale = DKTikTokClamp(iconScale, 0.72, 1.10);
    pose.iconCounterX = pose.iconScale / fmax(0.35, pose.scaleX);
    pose.iconCounterY = pose.iconScale / fmax(0.55, pose.scaleY);

    // Velocity changes discontinuously at release and re-grab. Keep the
    // baseline tied to the visible label progress through both handoffs.
    pose.iconOffsetY = showLabels ? -6.8 * (1.0 - p01) : 0.0;

    // Stepless continuous caption & badge modulation (Video 3):
    // Opacity, scale, and vertical tuck vary smoothly across p in [0.00, 0.90] with zero binary jump.
    double capT = DKTikTokClamp(p01 / 0.90, 0.0, 1.0);
    pose.captionAlpha = DKTikTokClamp(pow(1.0 - capT, 1.15), 0.0, 1.0);
    pose.captionScale = DKTikTokClamp(1.0 + (0.64 - 1.0) * capT, 0.60, 1.06);
    pose.captionLocalY = 20.0 + (13.2 - 20.0) * p01;
    if (hideBadgeWhenCompact) {
        double badgeT = DKTikTokClamp(p01 / 0.85, 0.0, 1.0);
        pose.badgeAlpha = DKTikTokClamp(pow(1.0 - badgeT, 1.25), 0.0, 1.0);
        pose.badgeScale = DKTikTokClamp(1.0 + (0.45 - 1.0) * DKTikTokSmoothstep(0.0, 0.88, p01), 0.40, 1.06);
        pose.badgeOffsetY = pose.iconOffsetY + 3.5 * badgeT;
    } else {
        pose.badgeAlpha = 1.0;
        pose.badgeScale = 1.0;
        pose.badgeOffsetY = pose.iconOffsetY;
    }
    return pose;
}

#endif /* DKTikTokSpring_h */
