#ifndef DKTikTokSpring_h
#define DKTikTokSpring_h

#include <math.h>

// Native TikTok iOS 26 liquid-glass tab bar stepless interactive & GPU spring physics (pure C11).
//
// Design combining Video 2 (2.MP4) fast-swipe responsiveness with full stepless modulation:
//   1. While finger is down (held):
//      - Zero-deadzone stepless continuous modulation across [0.0, 1.0] ("无极调节"):
//        slow drags track smoothly with 72pt stroke precision; fast swipes and rapid wiggles
//        (Video 2 F125..F200, F345..F490) smoothly tighten to a 46pt responsive stroke with
//        ~4ms filter lag and instant ~1.5pt reversal turnaround.
//      - Continuous tactile micro-lift ("微微提") and micro-pull ("微微拉") response from the
//        very first 0.5pt: gentle buoyant lift / cushion compression, rubber-band overtravel
//        past rest boundaries, and smooth handoff into fixed-center macro scaling.
//   2. Upon finger lift-off (release):
//      - Hands off exact live (progress, velocity, micro) directly to GPU RenderServer
//        CASpringAnimation (zero CADisplayLink main-thread stalls during feed cell dequeue).
//      - Multi-regime velocity-adaptive spring calibration (NOT one fast spring for everything):
//        * Micro-tug cancel-return: soft cushioned elastic return (omega0 ~13.0..15.0, zeta 0.84).
//        * Slow drag completion: velvety, unhurried settle (omega0 ~12.4, zeta 0.86).
//        * Medium drag completion: balanced fluid settle (omega0 ~15.8, zeta 0.79).
//        * Fast swipe / flick: Video 2 calibrated spring (omega0 18.7..21.0, zeta 0.73,
//          ~3.4% organic single overshoot, velocity-coupled momentum handoff).
//   3. Mid-flight catch:
//      - Touching down while a GPU spring is flying evaluates exact analytical (p, v, micro, microV)
//        at the touch timestamp and resumes stepless tracking with C1 continuity (zero jump).

static const double kDKTikTokSpringOmega0 = 18.7;
static const double kDKTikTokSpringZeta = 0.73;
static const double kDKTikTokCompactScaleX = 0.81;
static const double kDKTikTokCompactScaleY = 0.83;
static const double kDKTikTokCompactIconScale = 0.90;
static const double kDKTikTokTriggerDistance = 10.0;
static const double kDKTikTokReversalDistance = 10.0;
static const double kDKTikTokFlickProjection = 0.045;
static const double kDKTikTokVerticalRatio = 1.2;

static const double kDKTikTokSlowStrokePts = 72.0;
static const double kDKTikTokFastStrokePts = 46.0;
static const double kDKTikTokMicroOvertravelUp = 0.045;
static const double kDKTikTokMicroOvertravelDown = 0.055;

typedef struct {
    double x0;               // Progress at t0 (0 = MAX expanded, 1 = MIN compact; may slightly overshoot)
    double v0;               // Progress velocity (units/sec) at t0
    double goal;             // Discrete target endpoint (0.0 or 1.0)
    double micro0;           // Micro-lift (>0) / micro-pull (<0) state at t0
    double microV0;          // Micro velocity (units/sec) at t0
    double t0;               // Start timestamp (CACurrentMediaTime seconds)
    double omega0;           // Natural angular frequency (rad/s)
    double zeta;             // Damping ratio
    double settlingDuration; // Conservative CA settling duration (seconds)
    int compact;             // Logical compact state (0 = MAX, 1 = MIN)
    int animating;           // 1 while spring is actively in flight
} DKTikTokSpringState;

typedef struct {
    int needsAnimation;      // 1 if a RenderServer CASpringAnimation should be submitted
    double fromProgress;     // Exact starting progress evaluated at handoff/retarget timestamp
    double toProgress;       // Target progress (0.0 or 1.0)
    double fromMicro;        // Exact starting micro-lift/pull channel (always settles to 0.0)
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
    double capsuleCenterY;   // Capsule center Y relative to rest capsule top edge (restH * 0.5 + liftY)
    double liftY;            // Micro vertical float (<0 upward lift, >0 downward cushion; 0 at rest)
    double gap;              // Gap between capsule and separate camera/plus key (if any)
    double cameraScale;      // Separate camera/plus key uniform scale
    double cameraDiameter;   // Separate camera/plus key diameter
    double cameraX;          // Separate camera/plus key center X
    double cameraY;          // Separate camera/plus key center Y
    double iconScale;        // Visual 1:1 icon scale (1.0 -> 0.90)
    double iconCounterX;     // Button sublayerTransform.m11
    double iconCounterY;     // Button sublayerTransform.m22
    double iconOffsetY;      // Button sublayerTransform.m42 (icon vertical center offset)
    double captionAlpha;     // Label opacity (1.0 -> 0.0, linear in p matching Video 2)
    double captionScale;     // Label scale relative to button sublayer (1.0 -> 0.80)
    double captionLocalY;    // Label Y translation relative to icon (20.0 -> 16.0, zero icon overlap)
    double badgeAlpha;       // Badge opacity (1.0 -> 0.0 when hideBadgeWhenCompact, else 1.0)
} DKTikTokNativePose;

typedef struct {
    int active;              // 1 while tracking an interactive gesture
    int verticalLocked;      // 1 once directional intent is confirmed
    int caughtMotion;        // 1 if gesture caught an in-flight GPU spring mid-air
    int startedCompact;      // Logical compact state at touch-down (0 or 1)
    double anchorProgress;   // Progress at touch-down (clamped [0, 1])
    double startY;           // Initial gesture Y
    double lastY;            // Previous gesture Y
    double lastTime;         // Previous sample timestamp (seconds)
    double totalTravel;      // Cumulative |dy| traveled in this gesture (pt)
    double signedTravel;     // Net displacement (effY - startY)
    double extremeUpY;       // Most negative Y reached (finger up)
    double extremeDownY;     // Most positive Y reached (finger down)
    double fingerVelY;       // Filtered vertical finger velocity (pt/s; <0 up, >0 down)
    double recentSpeed;      // Fast-attack, short-decay speed envelope (pt/s)
    double peakSpeed;        // Peak speed observed during gesture (pt/s)
    double rawProgress;      // Unfiltered continuous progress inside [0, 1]
    double overUpPts;        // Over-pull distance (pt) past compact=1 boundary
    double overDownPts;      // Over-pull distance (pt) past expanded=0 boundary
    double microPullPts;     // Signed micro pull in [-36, +36] pt (>0 lift up, <0 pull down)
    double visualProgress;   // Live displayed stepless progress (may slightly overtravel)
    double visualVelocity;   // Live displayed progress velocity (units/sec)
    double visualMicro;      // Live displayed micro-lift/pull channel [-0.90, +1.00]
    double visualMicroVel;   // Live displayed micro velocity (units/sec)
    int lastDir;             // -1 = finger up (toward compact), +1 = finger down (toward expand), 0 = none
    int reversed;            // 1 if gesture reversed direction mid-drag
} DKTikTokInteractiveDrag;

typedef struct {
    int shouldUpdate;        // 1 if live visual pose should be pushed to GPU layers
    double progress;         // Live stepless progress (including boundary rubber-band)
    double micro;            // Live micro-lift (>0) / micro-pull (<0) deformation
    double hudProgress;      // Calm HUD progress (holds steady during tiny micro-tugs)
    double speedPts;         // Current gesture speed magnitude (pt/s)
} DKTikTokInteractiveSample;

typedef struct {
    int targetCompact;       // Committed logical compact state (0 = MAX, 1 = MIN)
    int cancelReturn;        // 1 if returning to starting state after micro-tug / cancelled drag
    DKTikTokSpringAnimPlan plan;
} DKTikTokInteractiveRelease;

// Legacy discrete trigger retained for API/test compatibility.
typedef struct {
    int active;
    int targetCompact;
    int triggered;
    int verticalLocked;
    double anchorY;
    double extremeY;
    double lastY;
} DKTikTokScrollTrigger;

typedef struct {
    int shouldTrigger;
    int targetCompact;
    double speedPts;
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
    s->micro0 = 0.0;
    s->microV0 = 0.0;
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
    double scale = 0.78 + 0.22 * slowS + 0.24 * fastS;
    return kDKTikTokSpringOmega0 * DKTikTokClamp(scale, 0.78, 1.24);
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

static inline void DKTikTokSpringEvalFull(const DKTikTokSpringState *s, double now,
                                          double *posOut, double *velOut,
                                          double *microOut, double *microVelOut) {
    if (!s) {
        if (posOut) *posOut = 0.0;
        if (velOut) *velOut = 0.0;
        if (microOut) *microOut = 0.0;
        if (microVelOut) *microVelOut = 0.0;
        return;
    }
    if (!s->animating || !isfinite(now) || !isfinite(s->t0)) {
        if (posOut) *posOut = s->goal;
        if (velOut) *velOut = 0.0;
        if (microOut) *microOut = 0.0;
        if (microVelOut) *microVelOut = 0.0;
        return;
    }
    double dt = now - s->t0;
    if (dt <= 0.0) {
        if (posOut) *posOut = s->x0;
        if (velOut) *velOut = s->v0;
        if (microOut) *microOut = s->micro0;
        if (microVelOut) *microVelOut = s->microV0;
        return;
    }
    if (dt >= 2.0) {
        if (posOut) *posOut = s->goal;
        if (velOut) *velOut = 0.0;
        if (microOut) *microOut = 0.0;
        if (microVelOut) *microVelOut = 0.0;
        return;
    }

    double omega0 = (isfinite(s->omega0) && s->omega0 > 1.0) ? s->omega0 : kDKTikTokSpringOmega0;
    double zeta = isfinite(s->zeta) ? DKTikTokClamp(s->zeta, 0.35, 1.0) : kDKTikTokSpringZeta;
    DKTikTokSpringEvalChannel(s->x0, isfinite(s->v0) ? s->v0 : 0.0, s->goal,
                              omega0, zeta, dt, posOut, velOut);
    if (microOut || microVelOut) {
        if (fabs(s->micro0) <= 1e-6 && fabs(s->microV0) <= 1e-6) {
            if (microOut) *microOut = 0.0;
            if (microVelOut) *microVelOut = 0.0;
        } else {
            DKTikTokSpringEvalChannel(s->micro0, isfinite(s->microV0) ? s->microV0 : 0.0, 0.0,
                                      omega0, zeta, dt, microOut, microVelOut);
        }
    }
}

static inline void DKTikTokSpringEval(const DKTikTokSpringState *s, double now,
                                      double *posOut, double *velOut) {
    DKTikTokSpringEvalFull(s, now, posOut, velOut, NULL, NULL);
}

static inline int DKTikTokSpringIsAnimating(const DKTikTokSpringState *s, double now) {
    if (!s || !s->animating) return 0;
    if (!isfinite(now) || !isfinite(s->t0)) return 0;
    double dt = now - s->t0;
    if (dt < 0.0) return 1;
    if (s->settlingDuration > 0.0 && dt >= s->settlingDuration) return 0;
    double p = 0.0, v = 0.0, m = 0.0, mv = 0.0;
    DKTikTokSpringEvalFull(s, now, &p, &v, &m, &mv);
    return (fabs(p - s->goal) > 0.0005 || fabs(v) > 0.008
            || fabs(m) > 0.002 || fabs(mv) > 0.015) ? 1 : 0;
}

static inline double DKTikTokSpringComputeDuration(double omega0, double zeta,
                                                   double err0, double v0) {
    double alpha = fmax(1.0, zeta * omega0);
    double wd = omega0 * sqrt(fmax(1e-4, 1.0 - zeta * zeta));
    double amp = hypot(err0, (v0 + alpha * err0) / wd);
    double raw = (amp > 0.0005) ? (log(amp / 0.00045) / alpha) : 0.42;
    return DKTikTokClamp(raw + 0.06, 0.46, 0.96);
}

// Retarget the spring to `compact` at timestamp `now`, preserving exact continuous position
// and velocity on mid-flight reversals (e.g., Video 2 F19->F20, F126..F175).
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

    double pNow = s->goal, vNow = 0.0, mNow = 0.0, mvNow = 0.0;
    DKTikTokSpringEvalFull(s, now, &pNow, &vNow, &mNow, &mvNow);

    if (animated && s->animating && s->compact == wantCompact
        && fabs(s->goal - newGoal) < 1e-6 && DKTikTokSpringIsAnimating(s, now)) {
        if (planOut) *planOut = plan;
        return 0;
    }

    double omega0 = DKTikTokSpringResolveOmega(swipeSpeedPts, velocityAdaptive);
    double zeta = kDKTikTokSpringZeta;

    if (!animated || (fabs(pNow - newGoal) <= 0.0005 && fabs(vNow) <= 0.015
                      && fabs(mNow) <= 0.002 && fabs(mvNow) <= 0.015)) {
        DKTikTokSpringReset(s, wantCompact);
        s->omega0 = omega0;
        s->zeta = zeta;
        plan.needsAnimation = 0;
        plan.fromProgress = newGoal;
        plan.toProgress = newGoal;
        plan.fromMicro = 0.0;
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
    mNow = DKTikTokClamp(mNow, -1.0, 1.0);
    mvNow = DKTikTokClamp(mvNow, -10.0, 10.0);

    double delta = newGoal - pNow;
    double initVel = 0.0;
    if (fabs(delta) >= 0.015) {
        initVel = DKTikTokClamp(vNow / delta, -24.0, 24.0);
    } else if (fabs(mNow) >= 0.015) {
        initVel = DKTikTokClamp(mvNow / (-mNow), -16.0, 16.0);
    } else {
        double safeSpan = (vNow != 0.0) ? copysign(0.015, -vNow) : (wantCompact ? 0.015 : -0.015);
        pNow = newGoal - safeSpan;
        delta = safeSpan;
        initVel = DKTikTokClamp(vNow / delta, -20.0, 20.0);
    }

    double durP = DKTikTokSpringComputeDuration(omega0, zeta, pNow - newGoal, vNow);
    double durM = (fabs(mNow) > 0.002 || fabs(mvNow) > 0.015)
        ? DKTikTokSpringComputeDuration(omega0, zeta, mNow, mvNow) : 0.0;
    double duration = fmax(durP, durM);

    s->x0 = pNow;
    s->v0 = vNow;
    s->goal = newGoal;
    s->micro0 = mNow;
    s->microV0 = mvNow;
    s->t0 = isfinite(now) ? now : 0.0;
    s->omega0 = omega0;
    s->zeta = zeta;
    s->settlingDuration = duration;
    s->compact = wantCompact;
    s->animating = 1;

    plan.needsAnimation = 1;
    plan.fromProgress = pNow;
    plan.toProgress = newGoal;
    plan.fromMicro = mNow;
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

// Continuous pose solver supporting BOTH pure Video 2 linear-in-p spring poses (micro == 0)
// AND live stepless micro-lift (>0) / micro-pull (<0) elastic deformation.
static inline DKTikTokNativePose DKTikTokSolveInteractivePose(double progress,
                                                              double micro,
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
    double m = isfinite(micro) ? DKTikTokClamp(micro, -1.0, 1.0) : 0.0;

    int hasCamera = isfinite(cameraDiameter) && cameraDiameter > 0.0;
    double cam = hasCamera ? cameraDiameter : 0.0;
    double gap0 = (hasCamera && isfinite(restGap) && restGap > 0.0) ? restGap : 0.0;
    double compactW = (isfinite(compactCapsuleWidth) && compactCapsuleWidth > 0.0)
        ? fmin(restCapsuleWidth, compactCapsuleWidth)
        : (restCapsuleWidth * kDKTikTokCompactScaleX);
    double compactSx = DKTikTokClamp(compactW / restCapsuleWidth, 0.40, 1.0);
    double compactSy = kDKTikTokCompactScaleY;

    // Base linear-in-p capsule scaling around fixed vertical center (cy = restCapsuleHeight * 0.5).
    double sx = 1.0 + (compactSx - 1.0) * p;
    double sy = 1.0 + (compactSy - 1.0) * p;

    // Asymmetric C1 micro-lift (>0: buoyant upward float + gentle vertical stretch / horizontal draw-in)
    // and micro-pull (<0: soft downward cushion + gentle vertical compression / horizontal bloom).
    double liftY = 0.0;
    double iconFollowY = 0.0;
    if (fabs(m) > 1e-5) {
        double m2 = m * m;
        double microSx = DKTikTokClamp(1.0 - 0.017 * m + 0.003 * m2, 0.96, 1.035);
        double microSy = DKTikTokClamp(1.0 + 0.029 * m - 0.004 * m2, 0.95, 1.040);
        sx *= microSx;
        sy *= microSy;
        liftY = DKTikTokClamp(-3.15 * m - 0.55 * m2, -4.0, 3.2);
        iconFollowY = DKTikTokClamp(-0.85 * m * (1.0 - 0.35 * p01), -1.0, 0.9);
    }

    pose.scaleX = DKTikTokClamp(sx, 0.35, 1.15);
    pose.scaleY = DKTikTokClamp(sy, 0.55, 1.15);
    pose.capsuleWidth = restCapsuleWidth * pose.scaleX;
    pose.capsuleHeight = restCapsuleHeight * pose.scaleY;
    pose.liftY = liftY;

    double camScale = pose.scaleY;
    double curGap = hasCamera ? (gap0 * (1.0 + (0.82 - 1.0) * p) * (1.0 - 0.015 * m)) : 0.0;
    if (hasCamera && curGap < gap0 * 0.55) curGap = gap0 * 0.55;
    double curCamD = hasCamera ? (cam * camScale) : 0.0;

    double restGroupW = restCapsuleWidth + gap0 + cam;
    double curGroupW = pose.capsuleWidth + curGap + curCamD;
    double groupLeft = (restGroupW - curGroupW) * 0.5;

    pose.gap = curGap;
    pose.cameraScale = hasCamera ? camScale : 1.0;
    pose.cameraDiameter = curCamD;
    pose.capsuleCenterX = groupLeft + pose.capsuleWidth * 0.5;
    pose.capsuleCenterY = restCapsuleHeight * 0.5 + liftY;
    pose.cameraX = hasCamera ? (groupLeft + pose.capsuleWidth + curGap + curCamD * 0.5) : 0.0;
    pose.cameraY = pose.capsuleCenterY;

    // Crisp 1:1 icons scaling 1.0 -> 0.90; counter-scales keep exact 1:1 aspect ratio.
    double endCounterX = kDKTikTokCompactIconScale / compactSx;
    double endCounterY = kDKTikTokCompactIconScale / compactSy;
    pose.iconScale = (1.0 + (kDKTikTokCompactIconScale - 1.0) * p) * (1.0 + 0.010 * m);
    if (fabs(m) <= 1e-5) {
        pose.iconCounterX = 1.0 + (endCounterX - 1.0) * p;
        pose.iconCounterY = 1.0 + (endCounterY - 1.0) * p;
    } else {
        pose.iconCounterX = pose.iconScale / fmax(0.35, pose.scaleX);
        pose.iconCounterY = pose.iconScale / fmax(0.55, pose.scaleY);
    }

    pose.iconOffsetY = (showLabels ? (-6.8 * (1.0 - p)) : 0.0) + iconFollowY;
    pose.captionAlpha = DKTikTokClamp(1.0 - p01, 0.0, 1.0);
    pose.captionScale = 1.0 + (0.80 - 1.0) * p;
    pose.captionLocalY = 20.0 + (16.0 - 20.0) * p;
    pose.badgeAlpha = hideBadgeWhenCompact ? DKTikTokClamp(1.0 - p01, 0.0, 1.0) : 1.0;
    return pose;
}

// Pure linear-in-p pose solver (micro == 0) matching Video 2 (2.MP4) exact rest & flight geometry.
static inline DKTikTokNativePose DKTikTokSolveNativePose(double progress,
                                                         double restCapsuleWidth,
                                                         double restCapsuleHeight,
                                                         double compactCapsuleWidth,
                                                         double cameraDiameter,
                                                         double restGap,
                                                         int showLabels,
                                                         int hideBadgeWhenCompact) {
    return DKTikTokSolveInteractivePose(progress, 0.0,
                                        restCapsuleWidth, restCapsuleHeight,
                                        compactCapsuleWidth, cameraDiameter, restGap,
                                        showLabels, hideBadgeWhenCompact);
}

// --- Stepless Interactive Tracking + Multi-Regime GPU Release ---

static inline double DKTikTokMicroCurve(double pullPts) {
    if (!isfinite(pullPts) || pullPts == 0.0) return 0.0;
    if (pullPts > 0.0) {
        double s = pullPts / 22.0;
        return tanh(0.90 * s + 0.14 * s * tanh(s));
    }
    double d = (-pullPts) / 20.0;
    const double kDown = (0.90 / 22.0) * 20.0 / 0.86;
    return -0.86 * tanh(kDown * d + 0.10 * d * tanh(d));
}

static inline void DKTikTokInteractiveReset(DKTikTokInteractiveDrag *d) {
    if (!d) return;
    DKTikTokInteractiveDrag zero = {0};
    *d = zero;
}

// Begin stepless interactive tracking, catching any in-flight GPU spring mid-air with C1 continuity.
static inline void DKTikTokInteractiveBegin(DKTikTokInteractiveDrag *d,
                                            DKTikTokSpringState *spring,
                                            double now,
                                            double startY) {
    if (!d) return;
    DKTikTokInteractiveReset(d);
    double y0 = isfinite(startY) ? startY : 0.0;
    double pNow = 0.0, vNow = 0.0, mNow = 0.0, mvNow = 0.0;
    int startedCompact = 0;
    int caught = 0;
    if (spring) {
        startedCompact = spring->compact ? 1 : 0;
        if (spring->animating && DKTikTokSpringIsAnimating(spring, now)) {
            DKTikTokSpringEvalFull(spring, now, &pNow, &vNow, &mNow, &mvNow);
            caught = 1;
        } else {
            pNow = spring->goal;
        }
        // Freeze analytical spring state at the caught pose; GPU layer animations are removed by caller.
        spring->x0 = pNow;
        spring->v0 = vNow;
        spring->micro0 = mNow;
        spring->microV0 = mvNow;
        spring->t0 = isfinite(now) ? now : 0.0;
        spring->animating = 0;
    }

    double clampedP = DKTikTokClamp(pNow, 0.0, 1.0);
    d->active = 1;
    d->verticalLocked = 0;
    d->caughtMotion = caught;
    d->startedCompact = startedCompact;
    d->anchorProgress = clampedP;
    d->startY = y0;
    d->lastY = y0;
    d->lastTime = isfinite(now) ? now : 0.0;
    d->extremeUpY = y0;
    d->extremeDownY = y0;
    d->rawProgress = clampedP;
    d->visualProgress = DKTikTokClamp(pNow, -0.08, 1.08);
    d->visualVelocity = DKTikTokClamp(vNow, -14.0, 14.0);
    d->visualMicro = DKTikTokClamp(mNow, -0.95, 1.0);
    d->visualMicroVel = DKTikTokClamp(mvNow, -8.0, 8.0);
}

// Feed a live finger sample during stepless vertical dragging ("无极调节 + 微提/微拉 + 慢滑 + 快滑跟手").
//   - y < startY means finger moving UP (toward compact = 1.0, micro > 0 buoyant lift).
//   - y > startY means finger moving DOWN (toward expanded = 0.0, micro < 0 cushion pull).
static inline DKTikTokInteractiveSample DKTikTokInteractiveStep(DKTikTokInteractiveDrag *d,
                                                                double dx, double y,
                                                                double velY, double scrollDeltaY,
                                                                double timestamp) {
    DKTikTokInteractiveSample out = {0, 0.0, 0.0, 0.0, 0.0};
    if (!d || !d->active || !isfinite(y)) return out;
    if (!isfinite(dx)) dx = 0.0;
    if (!isfinite(velY)) velY = 0.0;
    if (!isfinite(scrollDeltaY)) scrollDeltaY = 0.0;

    double effY = y;
    if (fabs(effY - d->startY) < 0.8 && fabs(scrollDeltaY) >= 1.5) {
        effY = d->startY - scrollDeltaY;
    }

    double relY = effY - d->startY;
    int tableScrolled = fabs(scrollDeltaY) >= 1.5;
    if (!d->verticalLocked) {
        if (!tableScrolled && fabs(dx) > 1.5 && fabs(relY) <= kDKTikTokVerticalRatio * fabs(dx)) {
            return out;
        }
        if (tableScrolled || fabs(relY) >= 0.35) {
            d->verticalLocked = 1;
        } else {
            return out;
        }
    }

    double dt = 1.0 / 120.0;
    if (isfinite(timestamp) && d->lastTime > 0.0 && timestamp > d->lastTime + 1e-5) {
        dt = DKTikTokClamp(timestamp - d->lastTime, 1.0 / 240.0, 0.08);
        d->lastTime = timestamp;
    } else if (isfinite(timestamp) && d->lastTime <= 0.0) {
        d->lastTime = timestamp;
    }

    double stepY = effY - d->lastY;
    d->lastY = effY;
    d->signedTravel = relY;
    d->totalTravel += fabs(stepY);
    if (effY < d->extremeUpY) d->extremeUpY = effY;
    if (effY > d->extremeDownY) d->extremeDownY = effY;

    // Track true instantaneous vertical velocity cleanly across touch-contact -> UIPan handoff.
    double instVel = (fabs(stepY) > 1e-4 && dt >= 1.0 / 240.0)
        ? DKTikTokClamp(stepY / dt, -2800.0, 2800.0)
        : DKTikTokClamp(velY, -2800.0, 2800.0);
    if (fabs(velY) > 15.0 && (velY * instVel > 0.0 || fabs(stepY) <= 1e-4)) {
        instVel = 0.65 * instVel + 0.35 * DKTikTokClamp(velY, -2800.0, 2800.0);
    }
    double velAlpha = 1.0 - exp(-dt / 0.010);
    d->fingerVelY += (instVel - d->fingerVelY) * velAlpha;
    double absSpeed = fabs(d->fingerVelY);
    if (absSpeed > d->peakSpeed) d->peakSpeed = absSpeed;
    if (absSpeed > d->recentSpeed) {
        d->recentSpeed = absSpeed;
    } else {
        d->recentSpeed *= exp(-dt / 0.055);
    }

    // Track reversal cleanly (~1.5pt threshold so rapid Video 2 wiggles flip within 1 frame).
    if (fabs(stepY) >= 0.15) {
        int dir = stepY < 0.0 ? -1 : 1;
        if (d->lastDir == 0) {
            d->lastDir = dir;
        } else if (dir != d->lastDir) {
            double revDist = (dir > 0) ? (effY - d->extremeUpY) : (d->extremeDownY - effY);
            if (revDist >= 1.5) {
                d->lastDir = dir;
                d->reversed = 1;
                if (dir > 0) d->extremeDownY = effY;
                else d->extremeUpY = effY;
            }
        }
    }

    // Speed-adaptive stepless stroke:
    //   - Slow drag (<260 pt/s): 72pt precise stepless control ("慢滑无极调节").
    //   - Fast swipe / wiggle (>=950 pt/s): tightens smoothly to 46pt ("视频2 快滑跟手").
    double fastMix = DKTikTokSmoothstep(240.0, 920.0, fmax(absSpeed, d->recentSpeed * 0.80));
    double effStroke = kDKTikTokSlowStrokePts + (kDKTikTokFastStrokePts - kDKTikTokSlowStrokePts) * fastMix;

    // Incremental stepless progress with zero-debt boundary rubber-band overtravel.
    double dp = (-stepY) / effStroke;
    if (dp > 0.0) {
        // Finger moving UP (toward compact = 1.0): unwind any downward boundary pull first.
        if (d->overDownPts > 0.0) {
            double unwind = fmin(d->overDownPts, -stepY);
            d->overDownPts -= unwind;
            double remUp = (-stepY) - unwind;
            dp = remUp / effStroke;
        }
        double nextRaw = d->rawProgress + dp;
        if (nextRaw > 1.0) {
            double excessPts = (nextRaw - 1.0) * effStroke;
            d->rawProgress = 1.0;
            d->overUpPts = DKTikTokClamp(d->overUpPts + excessPts, 0.0, 90.0);
        } else {
            d->rawProgress = DKTikTokClamp(nextRaw, 0.0, 1.0);
        }
    } else if (dp < 0.0) {
        // Finger moving DOWN (toward expanded = 0.0): unwind any upward boundary pull first.
        if (d->overUpPts > 0.0) {
            double unwind = fmin(d->overUpPts, stepY);
            d->overUpPts -= unwind;
            double remDown = stepY - unwind;
            dp = (-remDown) / effStroke;
        }
        double nextRaw = d->rawProgress + dp;
        if (nextRaw < 0.0) {
            double excessPts = (-nextRaw) * effStroke;
            d->rawProgress = 0.0;
            d->overDownPts = DKTikTokClamp(d->overDownPts + excessPts, 0.0, 90.0);
        } else {
            d->rawProgress = DKTikTokClamp(nextRaw, 0.0, 1.0);
        }
    }

    double targetProgress = d->rawProgress;
    if (d->overUpPts > 0.0) {
        targetProgress = 1.0 + kDKTikTokMicroOvertravelUp * tanh(d->overUpPts / 26.0);
    } else if (d->overDownPts > 0.0) {
        targetProgress = -kDKTikTokMicroOvertravelDown * tanh(d->overDownPts / 26.0);
    }

    // Continuous micro-lift (>0) / micro-pull (<0) elastic response:
    //   - 100% tactile during small pulls (0..12pt) and boundary over-pulls ("微微提 / 微微拉").
    //   - Smoothly hands off during full macro transition so fast swipes stay centered & crisp.
    if (d->overUpPts > 0.0) {
        d->microPullPts = DKTikTokClamp(d->overUpPts, 0.0, 36.0);
    } else if (d->overDownPts > 0.0) {
        d->microPullPts = DKTikTokClamp(-d->overDownPts, -36.0, 0.0);
    } else {
        double pullStep = -stepY;
        if (pullStep * d->microPullPts < 0.0) pullStep *= 2.2;
        d->microPullPts = DKTikTokClamp(d->microPullPts + pullStep, -36.0, 36.0);
    }
    double rawMicro = DKTikTokMicroCurve(d->microPullPts);
    double macroTravel = fabs(d->rawProgress - d->anchorProgress);
    double overEnergy = DKTikTokSmoothstep(0.0, 12.0, fmax(d->overUpPts, d->overDownPts));
    double restWindow = 1.0 - DKTikTokSmoothstep(0.08, 0.42, macroTravel);
    double slowGlide = 0.16 * (1.0 - fastMix) * (1.0 - DKTikTokSmoothstep(0.55, 0.92, macroTravel));
    double microWeight = fmax(overEnergy, fmax(restWindow, slowGlide));
    // Compact rest uses slightly calmer micro amplitude (0.78x) so small pill feels refined.
    double endScale = (d->rawProgress > 0.65) ? 0.78 : 1.0;
    double targetMicro = rawMicro * microWeight * endScale;

    // Ultra-low-latency velocity-adaptive tracking filter (silky on slow drag, ~4ms glued on fast swipe).
    double tauP = 0.011 + (0.004 - 0.011) * fastMix;
    double tauM = 0.016 + (0.008 - 0.016) * fastMix;
    double alphaP = 1.0 - exp(-dt / tauP);
    double alphaM = 1.0 - exp(-dt / tauM);

    double prevP = d->visualProgress;
    double prevM = d->visualMicro;
    d->visualProgress += (targetProgress - d->visualProgress) * alphaP;
    d->visualMicro += (targetMicro - d->visualMicro) * alphaM;
    double instVP = DKTikTokClamp((d->visualProgress - prevP) / dt, -14.0, 14.0);
    double instVM = DKTikTokClamp((d->visualMicro - prevM) / dt, -10.0, 10.0);
    d->visualVelocity += (instVP - d->visualVelocity) * (1.0 - exp(-dt / 0.012));
    d->visualMicroVel += (instVM - d->visualMicroVel) * (1.0 - exp(-dt / 0.016));

    // Calm HUD progress: holds steady during pure micro-tugs (<12% travel), then glides smoothly.
    double p01 = DKTikTokClamp(d->visualProgress, 0.0, 1.0);
    double hudP = p01;
    if (!d->caughtMotion && (d->anchorProgress <= 0.001 || d->anchorProgress >= 0.999)) {
        double distFromAnchor = fabs(p01 - d->anchorProgress);
        if (distFromAnchor <= 0.14) {
            hudP = d->anchorProgress;
        } else {
            double blend = DKTikTokSmoothstep(0.14, 0.36, distFromAnchor);
            hudP = d->anchorProgress + (p01 - d->anchorProgress) * blend;
        }
    }

    out.shouldUpdate = 1;
    out.progress = d->visualProgress;
    out.micro = d->visualMicro;
    out.hudProgress = DKTikTokClamp(hudP, 0.0, 1.0);
    out.speedPts = absSpeed;
    return out;
}

// Feed a live horizontal wake stroke (when compact=1, horizontal drag smoothly expands 1.0 -> 0.0).
static inline DKTikTokInteractiveSample DKTikTokInteractiveHorizontalStep(DKTikTokInteractiveDrag *d,
                                                                          double expandFraction,
                                                                          double strokePts,
                                                                          double speedPts,
                                                                          double timestamp) {
    DKTikTokInteractiveSample out = {0, 0.0, 0.0, 0.0, 0.0};
    if (!d || !d->active || !isfinite(expandFraction)) return out;
    double frac = DKTikTokClamp(expandFraction, 0.0, 1.0);
    double dt = 1.0 / 120.0;
    if (isfinite(timestamp) && d->lastTime > 0.0 && timestamp > d->lastTime + 1e-5) {
        dt = DKTikTokClamp(timestamp - d->lastTime, 1.0 / 240.0, 0.08);
        d->lastTime = timestamp;
    } else if (isfinite(timestamp) && d->lastTime <= 0.0) {
        d->lastTime = timestamp;
    }
    double spd = isfinite(speedPts) ? fabs(speedPts) : 0.0;
    d->fingerVelY = spd; // positive = toward expanded (0.0)
    if (spd > d->peakSpeed) d->peakSpeed = spd;
    d->recentSpeed = fmax(spd, d->recentSpeed * exp(-dt / 0.055));
    d->totalTravel = fmax(d->totalTravel, isfinite(strokePts) ? fabs(strokePts) : 0.0);
    d->verticalLocked = 1;

    double targetP = d->anchorProgress * (1.0 - frac);
    double targetMicro = 0.22 * sin(3.14159265358979323846 * frac);
    double prevP = d->visualProgress;
    double prevM = d->visualMicro;
    double alpha = 1.0 - exp(-dt / 0.010);
    d->rawProgress = targetP;
    d->visualProgress += (targetP - d->visualProgress) * alpha;
    d->visualMicro += (targetMicro - d->visualMicro) * alpha;
    d->visualVelocity = DKTikTokClamp((d->visualProgress - prevP) / dt, -12.0, 12.0);
    d->visualMicroVel = DKTikTokClamp((d->visualMicro - prevM) / dt, -8.0, 8.0);

    out.shouldUpdate = 1;
    out.progress = d->visualProgress;
    out.micro = d->visualMicro;
    out.hudProgress = DKTikTokClamp(d->visualProgress, 0.0, 1.0);
    out.speedPts = spd;
    return out;
}

// Resolve multi-regime GPU spring parameters for release (slow != medium != fast != micro-cancel).
static inline void DKTikTokResolveReleaseSpring(double effSpeedPts,
                                                int cancelReturn,
                                                double span,
                                                int velocityAdaptive,
                                                double *omegaOut,
                                                double *zetaOut) {
    double spd = isfinite(effSpeedPts) ? fabs(effSpeedPts) : 0.0;
    if (cancelReturn && span < 0.26) {
        // Micro-lift / micro-pull cancel return: soft, cushioned elastic settle back to rest.
        double t = DKTikTokSmoothstep(60.0, 500.0, spd);
        double w = 13.0 + 2.2 * t;
        double z = 0.85 - 0.03 * t;
        if (velocityAdaptive) w *= 0.96 + 0.10 * t;
        if (omegaOut) *omegaOut = DKTikTokClamp(w, 11.5, 16.5);
        if (zetaOut) *zetaOut = DKTikTokClamp(z, 0.80, 0.88);
        return;
    }

    // Continuous velocity spectrum from slow stepless release -> medium -> Video 2 fast flick:
    //   - Slow (<= 100 pt/s): omega0 ~ 12.4 rad/s, zeta ~ 0.86 (velvety slow-motion completion)
    //   - Medium (~420 pt/s): omega0 ~ 15.8 rad/s, zeta ~ 0.79 (smooth organic transition)
    //   - Fast (>= 1150 pt/s): omega0 ~ 18.7..20.8 rad/s, zeta ~ 0.73 (Video 2 crisp bounce!)
    double slowToMid = DKTikTokSmoothstep(90.0, 460.0, spd);
    double midToFast = DKTikTokSmoothstep(460.0, 1250.0, spd);

    double wSlow = velocityAdaptive ? 10.8 : 12.4;
    double wMid  = 15.8;
    double wFast = velocityAdaptive ? 21.8 : 20.2;
    double w = wSlow + (wMid - wSlow) * slowToMid + (wFast - wMid) * midToFast;

    double zSlow = 0.86;
    double zMid  = 0.79;
    double zFast = kDKTikTokSpringZeta; // 0.73 (Video 2 calibrated single organic overshoot)
    double z = zSlow + (zMid - zSlow) * slowToMid + (zFast - zMid) * midToFast;

    if (omegaOut) *omegaOut = DKTikTokClamp(w, 10.5, 22.5);
    if (zetaOut) *zetaOut = DKTikTokClamp(z, 0.71, 0.88);
}

// End interactive tracking and build the exact GPU RenderServer CASpringAnimation handoff plan.
// If `forcedCompact >= 0` (0 or 1), overrides the target endpoint (e.g. horizontal wake commit/cancel).
static inline DKTikTokInteractiveRelease DKTikTokInteractiveEnd(DKTikTokInteractiveDrag *d,
                                                                DKTikTokSpringState *spring,
                                                                double now,
                                                                double releaseVelY,
                                                                int forcedCompact,
                                                                int forcedCancel,
                                                                int velocityAdaptive,
                                                                int animated) {
    DKTikTokInteractiveRelease rel = {0};
    if (!d) return rel;

    double idleDt = (isfinite(now) && d->lastTime > 0.0 && now > d->lastTime)
        ? DKTikTokClamp(now - d->lastTime, 0.0, 0.5) : 0.0;
    double holdDecay = (idleDt > 0.015) ? exp(-idleDt / 0.040) : 1.0;
    double recentDecay = (idleDt > 0.015) ? exp(-idleDt / 0.055) : 1.0;
    double decayedFingerVel = d->fingerVelY * holdDecay;
    double decayedRecentSpeed = d->recentSpeed * recentDecay;
    double decayedVisualVel = d->visualVelocity * holdDecay;
    double decayedMicroVel = d->visualMicroVel * holdDecay;

    double velY = isfinite(releaseVelY) ? DKTikTokClamp(releaseVelY, -2800.0, 2800.0) : decayedFingerVel;
    if (fabs(velY) < 1.0 && idleDt < 0.040 && fabs(decayedFingerVel) > 1.0) velY = decayedFingerVel;

    double pNow = DKTikTokClamp(d->visualProgress, -0.10, 1.10);
    double mNow = DKTikTokClamp(d->visualMicro, -1.0, 1.0);
    double p01 = DKTikTokClamp(pNow, 0.0, 1.0);

    int targetCompact = d->startedCompact;
    int cancelReturn = 0;

    if (forcedCompact == 0 || forcedCompact == 1) {
        targetCompact = forcedCompact;
        cancelReturn = forcedCancel ? 1 : 0;
    } else if (!d->verticalLocked && !d->caughtMotion) {
        targetCompact = d->startedCompact;
        cancelReturn = 1;
    } else {
        // Project progress using finger release velocity so crisp flicks commit effortlessly,
        // while gentle micro-lifts / micro-pulls return softly to their resting state.
        double projected = p01 + (-velY) * 0.00072;
        int wantUpFlick = (velY <= -260.0 && (d->extremeDownY - d->lastY) >= 4.0);
        int wantDownFlick = (velY >= 260.0 && (d->lastY - d->extremeUpY) >= 4.0);

        if (d->startedCompact == 0) {
            if (wantUpFlick) {
                targetCompact = 1;
            } else if (wantDownFlick) {
                targetCompact = 0;
                cancelReturn = 1;
            } else if (p01 >= 0.28 || projected >= 0.34) {
                targetCompact = 1;
            } else {
                targetCompact = 0;
                cancelReturn = 1;
            }
        } else {
            if (wantDownFlick) {
                targetCompact = 0;
            } else if (wantUpFlick) {
                targetCompact = 1;
                cancelReturn = 1;
            } else if (p01 <= 0.72 || projected <= 0.66) {
                targetCompact = 0;
            } else {
                targetCompact = 1;
                cancelReturn = 1;
            }
        }
        // If caught mid-air and released gently near midpoint, follow midpoint side naturally.
        if (d->caughtMotion && !wantUpFlick && !wantDownFlick && fabs(velY) < 160.0) {
            targetCompact = (projected >= 0.50) ? 1 : 0;
            cancelReturn = (targetCompact == d->startedCompact) ? 1 : 0;
        }
    }

    double toGoal = targetCompact ? 1.0 : 0.0;
    double span = fabs(toGoal - pNow);
    double effSpeed = fmax(fabs(velY), decayedRecentSpeed * 0.78);
    if (cancelReturn) effSpeed = fmin(effSpeed, 420.0);

    double omega0 = kDKTikTokSpringOmega0;
    double zeta = kDKTikTokSpringZeta;
    DKTikTokResolveReleaseSpring(effSpeed, cancelReturn, span, velocityAdaptive, &omega0, &zeta);

    // Combine live tracked progress velocity with finger release momentum (C1 continuous handoff).
    double fastMix = DKTikTokSmoothstep(240.0, 920.0, effSpeed);
    double effStroke = kDKTikTokSlowStrokePts + (kDKTikTokFastStrokePts - kDKTikTokSlowStrokePts) * fastMix;
    double fingerProgVel = DKTikTokClamp((-velY) / effStroke, -12.0, 12.0);
    double v0 = decayedVisualVel;
    if (!cancelReturn && fabs(toGoal - pNow) > 0.04) {
        double toward = (toGoal > pNow) ? 1.0 : -1.0;
        if (fingerProgVel * toward > v0 * toward) {
            v0 = 0.45 * v0 + 0.55 * fingerProgVel;
        }
    } else if (cancelReturn) {
        v0 *= 0.35;
    }
    v0 = DKTikTokClamp(v0, -14.0, 14.0);
    double mv0 = DKTikTokClamp(cancelReturn ? (decayedMicroVel * 0.30) : (decayedMicroVel * 0.50), -8.0, 8.0);

    int needAnim = animated && (fabs(pNow - toGoal) > 0.0008 || fabs(v0) > 0.02
                                || fabs(mNow) > 0.004 || fabs(mv0) > 0.02);

    DKTikTokSpringAnimPlan plan = {0};
    plan.fromProgress = pNow;
    plan.toProgress = toGoal;
    plan.fromMicro = mNow;
    plan.mass = 1.0;
    plan.stiffness = omega0 * omega0;
    plan.damping = 2.0 * zeta * omega0;
    plan.omega0 = omega0;
    plan.zeta = zeta;

    if (!needAnim) {
        plan.needsAnimation = 0;
        plan.fromProgress = toGoal;
        plan.fromMicro = 0.0;
        if (spring) {
            DKTikTokSpringReset(spring, targetCompact);
            spring->omega0 = omega0;
            spring->zeta = zeta;
        }
    } else {
        double delta = toGoal - pNow;
        double initVel = 0.0;
        double velCap = cancelReturn ? 6.0 : 12.0;
        if (fabs(delta) >= 0.06) {
            initVel = DKTikTokClamp(v0 / delta, -velCap, velCap);
        } else if (fabs(delta) >= 0.015 && fabs(mNow) < 0.06) {
            double denom = copysign(fmax(fabs(delta), 0.08), delta);
            initVel = DKTikTokClamp(v0 / denom, -velCap, velCap);
        } else if (fabs(mNow) >= 0.02) {
            double denom = copysign(fmax(fabs(mNow), 0.12), -mNow);
            initVel = DKTikTokClamp(mv0 / denom, -6.0, 6.0);
        }
        double durP = DKTikTokSpringComputeDuration(omega0, zeta, pNow - toGoal, v0);
        double durM = (fabs(mNow) > 0.004 || fabs(mv0) > 0.02)
            ? DKTikTokSpringComputeDuration(omega0, zeta, mNow, mv0) : 0.0;
        double duration = fmax(durP, durM);

        plan.needsAnimation = 1;
        plan.initialVelocity = initVel;
        plan.duration = duration;

        if (spring) {
            spring->x0 = pNow;
            spring->v0 = v0;
            spring->goal = toGoal;
            spring->micro0 = mNow;
            spring->microV0 = mv0;
            spring->t0 = isfinite(now) ? now : 0.0;
            spring->omega0 = omega0;
            spring->zeta = zeta;
            spring->settlingDuration = duration;
            spring->compact = targetCompact ? 1 : 0;
            spring->animating = 1;
        }
    }

    d->active = 0;
    rel.targetCompact = targetCompact;
    rel.cancelReturn = cancelReturn;
    rel.plan = plan;
    return rel;
}

// --- Legacy Discrete Trigger (Backward Compatibility) ---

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
    if (fabs(effY - tr->anchorY) < 1.5 && fabs(scrollDeltaY) >= 2.0) {
        effY = tr->anchorY - scrollDeltaY;
    }

    int tableScrolled = fabs(scrollDeltaY) >= 2.0;
    if (!tr->verticalLocked) {
        double relY = fabs(effY - tr->anchorY);
        if (!tableScrolled && fabs(dx) > 2.0 && relY <= kDKTikTokVerticalRatio * fabs(dx)) {
            if (ended) tr->active = 0;
            return res;
        }
        if (tableScrolled || relY >= 2.0) {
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
                if (tr->targetCompact == 1 && velY >= 520.0 && (effY - tr->extremeY) >= 2.0) {
                    tr->targetCompact = 0;
                    res.shouldTrigger = 1;
                    res.targetCompact = 0;
                    res.speedPts = fabs(velY);
                } else if (tr->targetCompact == 0 && velY <= -520.0 && (tr->extremeY - effY) >= 2.0) {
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
