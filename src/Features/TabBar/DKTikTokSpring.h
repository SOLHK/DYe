#ifndef DKTikTokSpring_h
#define DKTikTokSpring_h

#include <math.h>

// Native TikTok iOS 26 liquid-glass tab bar interaction & spring physics (pure C11).
// Calibrated frame-by-frame against real TikTok iOS 26 (60fps reference capture):
//   - Pure symmetric 2nd-order underdamped spring: omega0 = 18.7 rad/s (response ~0.336s),
//     zeta = 0.73 (~3.4% single organic overshoot at ~235ms, settles by ~420ms), identical both ways.
//   - Discrete scroll-direction trigger (~10pt vertical travel or reversal) with velocity-preserving
//     mid-flight retargeting so finger wiggles reverse seamlessly in mid-air without stutter.
//   - Symmetric capsule shrink around a FIXED vertical center (verticalDrop = 0):
//     scaleX: 1.0 -> 0.81, scaleY: 1.0 -> 0.83, iconScale: 1.0 -> 0.90 (1:1 aspect ratio),
//     smooth linear icon vertical centering and full-span label opacity fade (1.0 <-> 0.0).
//   - Designed for direct GPU RenderServer execution via CASpringAnimation (zero CADisplayLink
//     per-frame main-thread work, immune to feed cell dequeue / video decode main-thread stalls).

static const double kDKTikTokSpringOmega0 = 18.7;
static const double kDKTikTokSpringZeta = 0.73;
static const double kDKTikTokCompactScaleX = 0.81;
static const double kDKTikTokCompactScaleY = 0.83;
static const double kDKTikTokCompactIconScale = 0.90;
static const double kDKTikTokTriggerDistance = 10.0;
static const double kDKTikTokReversalDistance = 10.0;
static const double kDKTikTokFlickProjection = 0.045;
static const double kDKTikTokVerticalRatio = 1.2;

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
    double initialVelocity;  // CASpringAnimation.initialVelocity (units of remaining distance / sec)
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
    double capsuleCenterY;   // Capsule center Y relative to rest capsule top edge (FIXED restH * 0.5!)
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
    double slowT = DKTikTokClamp((spd - 80.0) / 360.0, 0.0, 1.0);
    double slowS = slowT * slowT * (3.0 - 2.0 * slowT);
    double fastT = DKTikTokClamp((spd - 520.0) / 1100.0, 0.0, 1.0);
    double fastS = fastT * fastT * (3.0 - 2.0 * fastT);
    double scale = 0.78 + 0.22 * slowS + 0.24 * fastS;
    return kDKTikTokSpringOmega0 * DKTikTokClamp(scale, 0.78, 1.24);
}

// Exact analytical closed-form solution of QuartzCore's CASpringAnimation ODE:
//   x'' + 2*zeta*omega0*x' + omega0^2*(x - goal) = 0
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
    double err = s->x0 - s->goal;
    double v0 = isfinite(s->v0) ? s->v0 : 0.0;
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
        if (posOut) *posOut = s->goal;
        if (velOut) *velOut = 0.0;
        return;
    }
    if (posOut) *posOut = s->goal + newErr;
    if (velOut) *velOut = newVel;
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
// and velocity on mid-flight reversals (e.g., Video 2 F19->F20, F126..F175).
// Returns 1 if an animated transition plan was produced, 0 if already settled at target.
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

    // Already animating toward the same goal with matching logical state: keep current flight untouched.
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

    // Clamp progress & velocity to safe physical envelope under extreme rapid wiggles.
    pNow = DKTikTokClamp(pNow, -0.10, 1.10);
    vNow = DKTikTokClamp(vNow, -16.0, 16.0);

    double delta = newGoal - pNow;
    double initVel = 0.0;
    if (fabs(delta) >= 0.015) {
        initVel = DKTikTokClamp(vNow / delta, -24.0, 24.0);
    } else {
        // Very close to goal with non-zero velocity: nudge starting point slightly so CA spring
        // has a non-degenerate span to carry velocity smoothly back to goal without blowup.
        double safeSpan = (vNow != 0.0) ? copysign(0.015, -vNow) : (wantCompact ? 0.015 : -0.015);
        pNow = newGoal - safeSpan;
        delta = safeSpan;
        initVel = DKTikTokClamp(vNow / delta, -20.0, 20.0);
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

// Exact linear-in-p pose solver matching Video 2 (2.MP4) geometry:
//   - Fixed vertical center (verticalDrop = 0): capsule shrinks symmetrically around its center.
//   - Linear in p across ALL channels so CASpringAnimation on RenderServer interpolates every
//     layer in 100% mathematical phase lock with zero drift on mid-flight reversals or overshoot.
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

    // Capsule scales linearly in p around fixed vertical center (cy = restCapsuleHeight * 0.5).
    double sx = 1.0 + (compactSx - 1.0) * p;
    double sy = 1.0 + (compactSy - 1.0) * p;
    pose.scaleX = DKTikTokClamp(sx, 0.35, 1.15);
    pose.scaleY = DKTikTokClamp(sy, 0.55, 1.15);
    pose.capsuleWidth = restCapsuleWidth * pose.scaleX;
    pose.capsuleHeight = restCapsuleHeight * pose.scaleY;

    // Separate camera/plus circle (when present in Glass mode) scales identically with sy
    // and stays symmetrically centered with the capsule group.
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
    pose.capsuleCenterY = restCapsuleHeight * 0.5; // Fixed vertical center (Video 2: cy = 1823.5px)
    pose.cameraX = hasCamera ? (groupLeft + pose.capsuleWidth + curGap + curCamD * 0.5) : 0.0;
    pose.cameraY = pose.capsuleCenterY;

    // Crisp 1:1 icons scaling 1.0 -> 0.90; counter-scales linear in p for exact CA spring match.
    double endCounterX = kDKTikTokCompactIconScale / compactSx;
    double endCounterY = kDKTikTokCompactIconScale / compactSy;
    pose.iconScale = 1.0 + (kDKTikTokCompactIconScale - 1.0) * p;
    pose.iconCounterX = 1.0 + (endCounterX - 1.0) * p;
    pose.iconCounterY = 1.0 + (endCounterY - 1.0) * p;
    // Icon vertical glide in button coordinates: -6.8pt at MAX (above label) -> 0.0pt at MIN (centered).
    // Linear in p so CASpringAnimation keeps icon and capsule 100% phase-locked.
    pose.iconOffsetY = showLabels ? (-6.8 * (1.0 - p)) : 0.0;

    // Label opacity fades smoothly across the full spring (1.0 <-> 0.0) matching Video 2 sheet1/sheet2.
    // Label sits at +20.0pt below icon at MAX (-6.8 + 20.0 = +13.2pt) -> +16.0pt at MIN (zero overlap).
    pose.captionAlpha = DKTikTokClamp(1.0 - p01, 0.0, 1.0);
    pose.captionScale = 1.0 + (0.80 - 1.0) * p;
    pose.captionLocalY = 20.0 + (16.0 - 20.0) * p;

    pose.badgeAlpha = hideBadgeWhenCompact ? DKTikTokClamp(1.0 - p01, 0.0, 1.0) : 1.0;
    return pose;
}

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

// Feed scroll / pan step for Video 2 discrete spring trigger with instant mid-flight reversal:
//   - y < 0 means finger dragging UP (content scrolls UP -> collapse to MIN, targetCompact = 1).
//   - y > 0 means finger dragging DOWN (content scrolls DOWN -> expand to MAX, targetCompact = 0).
//   - scrollDeltaY > 0 means table.contentOffset.y increased (same intent as y < 0).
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
        // Currently MAX: track downward extreme (most positive Y). Moving UP by >= threshold collapses to MIN.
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
        // Currently MIN: track upward extreme (most negative Y). Moving DOWN by >= threshold expands to MAX.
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
            // Fast short flick or last-millisecond flick before hitting 10pt displacement:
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
                // Only reverse at lift-off on an unmistakable high-speed reversal flick.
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
