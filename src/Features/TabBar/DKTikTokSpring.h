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
//   - AppleNative: iOS 26 UITabBarController.tabBarMinimizeBehavior (zero custom drivers)
typedef enum {
    DKTabBarMotionEngineNone = 0,
    DKTabBarMotionEngineLiveGesture = 1,
    DKTabBarMotionEngineNativeSpring = 2,
    DKTabBarMotionEngineDisplayLink = 3,
    DKTabBarMotionEngineAppleNative = 4,
} DKTabBarMotionEngine;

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
        pose.captionScale = pose.captionAlpha = pose.badgeAlpha = pose.cameraScale = 1.0;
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
    pose.badgeAlpha = hideBadgeWhenCompact ? DKTikTokClamp(1.0 - DKTikTokSmoothstep(0.06, 0.52, p01), 0.0, 1.0) : 1.0;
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
    slotPose.badgeAlpha = hideBadgeWhenCompact ? DKTikTokClamp(1.0 - DKTikTokSmoothstep(0.06, 0.52, p01), 0.0, 1.0) : 1.0;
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

#endif /* DKTikTokSpring_h */
