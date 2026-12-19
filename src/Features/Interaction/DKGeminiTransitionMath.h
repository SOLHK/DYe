#pragma once
#include <math.h>

// Gemini iOS conversation-list <-> chat-detail fluid transition kinematics.
// Calibrated directly from 60fps reference capture (440x956 logical points):
// - Critically-damped fast-launch spring: mass = 1.0, omega = 19.6 rad/s, zeta = 1.00 (zero overshoot), T = 0.38s.
// - Underlying message list depth recession at chat coverage u in [0, 1]:
//     scale(u)  = 1.0 - 0.055 * u          (1.000 -> 0.945, ~26.3pt symmetric top/bottom bezel inset)
//     tx(u, W)  = -clamp(0.045*W, 16, 24)*u (0 -> -19.8pt subtle depth parallax, keeping list titles readable)
//     radius(u) = 46.0 - 8.0 * u           (46pt behind hardware bezel at u=0 -> 38pt concentric card corners at u=1)
//     scrim(u)  = 0.22 * u                 (independent black scrim overlay alpha 0 -> 0.22; host alpha stays 1.0)
// - Foreground chat card at chat coverage u in [0, 1]:
//     tx(u, W)  = (1.0 - u) * W            (+W -> 0 on enter, 0 -> +W on exit; scale = 1.0, zero vertical jitter)

#define DK_GEMINI_SPRING_MASS       1.0
#define DK_GEMINI_SPRING_OMEGA      19.6
#define DK_GEMINI_SPRING_ZETA       1.00
#define DK_GEMINI_SPRING_STIFFNESS  (DK_GEMINI_SPRING_OMEGA * DK_GEMINI_SPRING_OMEGA)
#define DK_GEMINI_SPRING_DAMPING    (2.0 * DK_GEMINI_SPRING_ZETA * DK_GEMINI_SPRING_OMEGA)
#define DK_GEMINI_TRANSITION_DUR    0.38
#define DK_GEMINI_TAP_INIT_VEL      1.15
#define DK_GEMINI_BEZEL_RADIUS      46.0
#define DK_GEMINI_RECESSED_RADIUS   38.0
#define DK_GEMINI_LIST_SCALE_DROP   0.055
#define DK_GEMINI_SCRIM_MAX_ALPHA   0.22

static inline double DKGeminiClamp01(double value) {
    if (!isfinite(value) || value <= 0.0) return 0.0;
    if (value >= 1.0) return 1.0;
    return value;
}

static inline double DKGeminiChatTranslationX(double coverageU, double width) {
    if (!isfinite(width) || width <= 0.0) return 0.0;
    double u = DKGeminiClamp01(coverageU);
    return (1.0 - u) * width;
}

static inline double DKGeminiListScale(double coverageU) {
    double u = DKGeminiClamp01(coverageU);
    return 1.0 - DK_GEMINI_LIST_SCALE_DROP * u;
}

static inline double DKGeminiListMaxShiftX(double width) {
    if (!isfinite(width) || width <= 0.0) return 19.8;
    double raw = width * 0.045;
    if (raw < 16.0) return 16.0;
    if (raw > 24.0) return 24.0;
    return raw;
}

static inline double DKGeminiListTranslationX(double coverageU, double width) {
    double u = DKGeminiClamp01(coverageU);
    return -DKGeminiListMaxShiftX(width) * u;
}

static inline double DKGeminiListCornerRadius(double coverageU) {
    double u = DKGeminiClamp01(coverageU);
    return DK_GEMINI_BEZEL_RADIUS - (DK_GEMINI_BEZEL_RADIUS - DK_GEMINI_RECESSED_RADIUS) * u;
}

static inline double DKGeminiListScrimAlpha(double coverageU) {
    double u = DKGeminiClamp01(coverageU);
    return DK_GEMINI_SCRIM_MAX_ALPHA * u;
}

// Analytical critically-damped response u(t) in [0, 1] for unit step 0 -> 1 with normalized initial velocity v0.
// Used by unit tests and fallback validation: error e(t) = (1 + (omega - v0)*t) * exp(-omega*t), u(t) = 1 - e(t).
static inline double DKGeminiCriticallyDampedProgress(double t, double v0) {
    if (!isfinite(t) || t <= 0.0) return 0.0;
    double vel = isfinite(v0) ? fmax(0.0, fmin(18.0, v0)) : 0.0;
    double w = DK_GEMINI_SPRING_OMEGA;
    double err = (1.0 + (w - vel) * t) * exp(-w * t);
    return DKGeminiClamp01(1.0 - err);
}

// Interactive pop pan gesture arbitration:
// - Left edge (startX <= 34pt) accepts lower angle/speed threshold for effortless edge swipe.
// - Full-page horizontal right-swipe accepts clean horizontal rightward motion while strictly rejecting
//   vertical message scrolling (|vy| >= vx) and leftward swipe-to-quote-reply (vx <= 0).
static inline int DKGeminiPanShouldBegin(double vx, double vy, double startX, double width) {
    if (!isfinite(vx) || !isfinite(vy) || vx <= 0.0) return 0;
    int fromEdge = (isfinite(startX) && startX <= 34.0);
    if (!fromEdge && isfinite(width) && width > 80.0 && startX > width - 16.0) return 0;
    double minVx = fromEdge ? 12.0 : 36.0;
    double ratio = fromEdge ? 1.02 : 1.35;
    if (vx < minVx) {
        // Also allow slow deliberate drag before high velocity builds up when horizontal dominance is clear.
        return fabs(vy) < 18.0 && vx > (fromEdge ? 4.0 : 14.0);
    }
    return vx > fabs(vy) * ratio;
}

static inline double DKGeminiPanProgress(double dx, double width) {
    if (!isfinite(dx) || !isfinite(width) || width <= 1.0 || dx <= 0.0) return 0.0;
    double p = dx / width;
    return p >= 0.999 ? 0.999 : p;
}

static inline int DKGeminiPanShouldCompletePop(double progress, double vx, double width) {
    double p = DKGeminiClamp01(progress);
    double v = isfinite(vx) ? vx : 0.0;
    double w = (isfinite(width) && width > 100.0) ? width : 440.0;
    if (v <= -260.0) return 0;
    if (v >= 420.0 && p >= (12.0 / w)) return 1;
    // Project 0.14s ahead with finger momentum for effortless short flicks.
    double projected = p + (v * 0.14) / w;
    return (p >= 0.30 || projected >= 0.42) ? 1 : 0;
}

// Normalized spring initial velocity (in fraction-per-second of remaining travel) handed to UISpringTimingParameters
// on finger release so the completion or cancellation spring preserves exact C1 velocity continuity.
static inline double DKGeminiPanReleaseInitialVelocity(double progress, double vx, double width, int completingPop) {
    if (!isfinite(vx) || !isfinite(width) || width <= 1.0) return 0.0;
    double p = DKGeminiClamp01(progress);
    double remainingFraction = completingPop ? (1.0 - p) : p;
    double remainingPts = fmax(24.0, remainingFraction * width);
    double alignedSpeed = completingPop ? vx : -vx;
    if (alignedSpeed <= 0.0) return 0.0;
    double vNorm = alignedSpeed / remainingPts;
    return vNorm > 18.0 ? 18.0 : vNorm;
}

// 1:1 zero-threshold-jump finger-locked chat coverage u in [0, 1] from any grab pose uAtGrab.
// Dragging right (dxSinceGrab > 0) slides chat rightward (reducing u toward 0.0 = Message List);
// dragging left (dxSinceGrab < 0) pulls chat leftward (increasing u toward 1.0 = Chat Detail).
static inline double DKGeminiDragCoverage(double uAtGrab, double dxSinceGrab, double width) {
    double base = DKGeminiClamp01(uAtGrab);
    if (!isfinite(dxSinceGrab) || !isfinite(width) || width <= 1.0) return base;
    return DKGeminiClamp01(base - dxSinceGrab / width);
}

// Converts horizontal finger velocity vx (pt/s, +rightward / -leftward) into coverage velocity du/dt (1/s),
// preserving exact pixel velocity d(chatTx)/dt = -width * (du/dt) = vx across finger release at any speed.
static inline double DKGeminiVelocityUFromPanVelocityX(double vx, double width) {
    if (!isfinite(vx) || !isfinite(width) || width <= 1.0) return 0.0;
    double vu = -vx / width;
    if (vu > 18.0) return 18.0;
    if (vu < -18.0) return -18.0;
    return vu;
}

// Unified release endpoint arbitration from any mid-flight or dragged pose u in [0, 1]:
// returns 1 to settle into Chat Detail (targetU = 1.0), or 0 to settle back to Message List (targetU = 0.0).
static inline int DKGeminiShouldFinishToChat(double coverageU, double vx, double width) {
    double popProgress = 1.0 - DKGeminiClamp01(coverageU);
    return DKGeminiPanShouldCompletePop(popProgress, vx, width) ? 0 : 1;
}

// Exact closed-form analytical step of the critically-damped oscillator x'' + 2*omega*x' + omega^2*x = 0
// (where x = u - targetU). Unconditionally stable across 60/80/120/240Hz variable dt, zero overshoot,
// and exact C1 continuity when released, caught, reversed, sped up, or slowed down mid-flight.
// Returns 1 when settled at targetU (snapping *ioU = targetU and *ioVelU = 0.0), 0 while still moving.
static inline int DKGeminiStepCriticallyDampedSpring(double *ioU,
                                                     double *ioVelU,
                                                     double targetU,
                                                     double omega,
                                                     double dt) {
    if (!ioU || !ioVelU) return 1;
    double goal = DKGeminiClamp01(targetU);
    double u0 = DKGeminiClamp01(*ioU);
    double v0 = isfinite(*ioVelU) ? *ioVelU : 0.0;
    double w = (isfinite(omega) && omega > 1.0) ? omega : DK_GEMINI_SPRING_OMEGA;
    if (!isfinite(dt) || dt <= 0.0) {
        *ioU = u0;
        return (fabs(u0 - goal) <= 0.00045 && fabs(v0) <= 0.020) ? 1 : 0;
    }
    double stepDt = dt > 0.050 ? 0.050 : (dt < 0.0004 ? 0.0004 : dt);
    double x0 = u0 - goal;
    double c2 = v0 + w * x0;
    double expTerm = exp(-w * stepDt);
    double xNext = (x0 + c2 * stepDt) * expTerm;
    double vNext = (v0 - w * c2 * stepDt) * expTerm;
    double uRaw = goal + xNext;
    double uNext = DKGeminiClamp01(uRaw);
    if ((uRaw <= 0.0 && vNext < 0.0) || (uRaw >= 1.0 && vNext > 0.0)) {
        vNext = 0.0;
    }
    if (fabs(uNext - goal) <= 0.00045 && fabs(vNext) <= 0.020) {
        *ioU = goal;
        *ioVelU = 0.0;
        return 1;
    }
    *ioU = uNext;
    *ioVelU = vNext;
    return 0;
}
