#include <math.h>
#include <stdio.h>
#include <stdlib.h>

#include "../src/Features/TabBar/DKTikTokSpring.h"

static int g_checks = 0;

static void expect_cond(int cond, const char *msg) {
    g_checks++;
    if (!cond) {
        fprintf(stderr, "FAIL: %s\n", msg);
        exit(1);
    }
}

static void expect_near(double a, double b, double tol, const char *msg) {
    g_checks++;
    if (!isfinite(a) || !isfinite(b) || fabs(a - b) > tol) {
        fprintf(stderr, "FAIL: %s (got %.6f, expected %.6f, tol %.6f)\n", msg, a, b, tol);
        exit(1);
    }
}

// 4th-order Runge-Kutta reference integrator for x'' + 2*zeta*omega0*x' + omega0^2*(x - goal) = 0
static void rk4_spring(double x0, double v0, double goal, double omega0, double zeta,
                       double duration, double *xOut, double *vOut) {
    const int steps = 4000;
    double h = duration / (double)steps;
    double x = x0, v = v0;
    double k = omega0 * omega0;
    double c = 2.0 * zeta * omega0;
    for (int i = 0; i < steps; i++) {
        double k1x = v;
        double k1v = -c * v - k * (x - goal);
        double k2x = v + 0.5 * h * k1v;
        double k2v = -c * (v + 0.5 * h * k1v) - k * ((x + 0.5 * h * k1x) - goal);
        double k3x = v + 0.5 * h * k2v;
        double k3v = -c * (v + 0.5 * h * k2v) - k * ((x + 0.5 * h * k2x) - goal);
        double k4x = v + h * k3v;
        double k4v = -c * (v + h * k3v) - k * ((x + h * k3x) - goal);
        x += (h / 6.0) * (k1x + 2.0 * k2x + 2.0 * k3x + k4x);
        v += (h / 6.0) * (k1v + 2.0 * k2v + 2.0 * k3v + k4v);
    }
    *xOut = x;
    *vOut = v;
}

static void test_video2_spring_calibration_and_symmetry(void) {
    DKTikTokSpringState sDown, sUp;
    DKTikTokSpringAnimPlan pDown, pUp;
    DKTikTokSpringReset(&sDown, 0);
    DKTikTokSpringReset(&sUp, 1);

    int okDown = DKTikTokSpringRetarget(&sDown, 1, 10.0, 0.0, 0, 1, &pDown);
    int okUp = DKTikTokSpringRetarget(&sUp, 0, 10.0, 0.0, 0, 1, &pUp);
    expect_cond(okDown == 1 && pDown.needsAnimation == 1, "Max->Min launches spring animation");
    expect_cond(okUp == 1 && pUp.needsAnimation == 1, "Min->Max launches spring animation");
    expect_near(pDown.omega0, 18.4, 1e-9, "Default omega0 matches Video 2 (18.4 rad/s)");
    expect_near(pDown.zeta, 0.73, 1e-9, "Default zeta matches Video 2 (0.73)");
    expect_near(pDown.stiffness, 18.4 * 18.4, 1e-6, "CASpringAnimation stiffness = omega0^2");
    expect_near(pDown.damping, 2.0 * 0.73 * 18.4, 1e-6, "CASpringAnimation damping = 2*zeta*omega0");
    expect_near(pDown.initialVelocity, 0.0, 1e-9, "Rest start has zero initial velocity");
    expect_near(pDown.duration, pUp.duration, 1e-9, "Symmetric Max->Min and Min->Max durations");

    double maxOvershoot = 0.0;
    double peakTime = 0.0;
    for (int i = 0; i <= 500; i++) {
        double dt = (double)i * 0.001;
        double xd = 0.0, vd = 0.0, xu = 0.0, vu = 0.0;
        DKTikTokSpringEval(&sDown, 10.0 + dt, &xd, &vd);
        DKTikTokSpringEval(&sUp, 10.0 + dt, &xu, &vu);

        expect_near(1.0 - xd, xu, 1e-9, "Max->Min and Min->Max positions are exactly symmetric");
        expect_near(vd, -vu, 1e-9, "Max->Min and Min->Max velocities are exactly opposite");

        if (xd > 1.0 && (xd - 1.0) > maxOvershoot) {
            maxOvershoot = xd - 1.0;
            peakTime = dt;
        }
    }

    expect_cond(maxOvershoot >= 0.028 && maxOvershoot <= 0.042,
                "Video 2 organic single overshoot stays in [2.8%, 4.2%]");
    expect_cond(peakTime >= 0.215 && peakTime <= 0.260,
                "Video 2 overshoot peaks near ~234ms");

    double probeTimes[] = {0.03, 0.08, 0.15, 0.234, 0.34};
    for (size_t i = 0; i < sizeof(probeTimes) / sizeof(probeTimes[0]); i++) {
        double dt = probeTimes[i];
        double xa = 0.0, va = 0.0, xr = 0.0, vr = 0.0;
        DKTikTokSpringEval(&sDown, 10.0 + dt, &xa, &va);
        rk4_spring(0.0, 0.0, 1.0, 18.4, 0.73, dt, &xr, &vr);
        expect_near(xa, xr, 1e-4, "Analytical spring position matches RK4 ODE");
        expect_near(va, vr, 5e-4, "Analytical spring velocity matches RK4 ODE");
    }

    // Velocity-adaptive frequency stays strictly in [0.82, 1.18] * omega0
    double wSlow = DKTikTokSpringResolveOmega(0.0, 1);
    double wMid = DKTikTokSpringResolveOmega(480.0, 1);
    double wFast = DKTikTokSpringResolveOmega(2400.0, 1);
    expect_near(wSlow, 18.4 * 0.82, 1e-9, "Slow velocity-adaptive omega0 = 0.82x");
    expect_near(wMid, 18.4 * 1.00, 1e-9, "Mid velocity-adaptive omega0 = 1.00x");
    expect_near(wFast, 18.4 * 1.18, 1e-9, "Fast velocity-adaptive omega0 = 1.18x");
    expect_near(DKTikTokSpringResolveOmega(2400.0, 0), 18.4, 1e-9, "Adaptive disabled stays fixed");

    // Settled state check
    expect_cond(DKTikTokSpringIsAnimating(&sDown, 10.0 + 0.10) == 1, "Spring active at 100ms");
    expect_cond(DKTikTokSpringIsAnimating(&sDown, 10.0 + pDown.duration + 0.02) == 0,
                "Spring settled after CA duration");
}

static void test_video2_seg4_empirical_fit(void) {
    // Measured (1 - p) from 2.MP4 Seg4 (F304..F328, dt = 1/59.8967s, t_off = 0.004s)
    static const double kSeg4Measured[] = {
        0.0116, 0.0621, 0.1680, 0.2973, 0.4377,
        0.5675, 0.6830, 0.7784, 0.8583, 0.9210,
        0.9678, 1.0011, 1.0175, 1.0317, 1.0346,
        1.0333, 1.0336, 1.0278, 1.0250, 1.0185,
        1.0140, 1.0103, 1.0044, 1.0005, 0.9995
    };
    const size_t n = sizeof(kSeg4Measured) / sizeof(kSeg4Measured[0]);
    const double dt = 1.0 / 59.8967;
    const double tOff = 0.004;

    DKTikTokSpringState sp;
    DKTikTokSpringAnimPlan plan;
    DKTikTokSpringReset(&sp, 1);
    int launched = DKTikTokSpringRetarget(&sp, 0, 5.0, 0.0, 0, 1, &plan);
    expect_cond(launched == 1, "Seg4 expand spring launches");

    double sqErr = 0.0;
    double maxErr = 0.0;
    for (size_t i = 0; i < n; i++) {
        double p = 0.0, v = 0.0;
        double t = 5.0 + tOff + (double)i * dt;
        DKTikTokSpringEval(&sp, t, &p, &v);
        double expandProgress = 1.0 - p;
        double err = fabs(expandProgress - kSeg4Measured[i]);
        sqErr += err * err;
        if (err > maxErr) maxErr = err;
    }
    double rmse = sqrt(sqErr / (double)n);
    expect_cond(rmse < 0.005, "Seg4 Video 2 frame-by-frame RMSE < 0.005");
    expect_cond(maxErr < 0.012, "Seg4 Video 2 max single-frame error < 0.012");
}

static void test_mid_flight_retarget_c1_and_rapid_wiggles(void) {
    DKTikTokSpringState sp;
    DKTikTokSpringAnimPlan plan;
    DKTikTokSpringReset(&sp, 0);

    expect_cond(DKTikTokSpringRetarget(&sp, 1, 20.0, 0.0, 0, 1, &plan) == 1, "Launch Max->Min");
    // Mid-flight at 80ms, reverse to Min->Max
    double pBefore = 0.0, vBefore = 0.0;
    DKTikTokSpringEval(&sp, 20.08, &pBefore, &vBefore);
    expect_cond(pBefore > 0.25 && pBefore < 0.85 && vBefore > 2.0,
                "Mid-flight position and positive velocity verified");

    expect_cond(DKTikTokSpringRetarget(&sp, 0, 20.08, 0.0, 0, 1, &plan) == 1,
                "Mid-flight reversal launches new spring");
    expect_near(plan.fromProgress, pBefore, 1e-9, "Reversal preserves exact position");
    double pAfter = 0.0, vAfter = 0.0;
    DKTikTokSpringEval(&sp, 20.08, &pAfter, &vAfter);
    expect_near(pAfter, pBefore, 1e-9, "C0 position continuity across reversal");
    expect_near(vAfter, vBefore, 1e-9, "C1 velocity continuity across reversal");
    expect_cond(plan.initialVelocity < -2.0,
                "Reversing against positive velocity yields negative CA initialVelocity");

    // Duplicate same-goal retarget while flying is a no-op
    expect_cond(DKTikTokSpringRetarget(&sp, 0, 20.12, 0.0, 0, 1, &plan) == 0,
                "Same-goal retarget while animating is ignored");

    // 12 rapid 6Hz alternating wiggles stay smooth, C1 continuous, and bounded
    DKTikTokSpringReset(&sp, 0);
    double t = 30.0;
    int target = 1;
    for (int k = 0; k < 12; k++) {
        double prevP = 0.0, prevV = 0.0;
        if (k > 0) {
            DKTikTokSpringEval(&sp, t, &prevP, &prevV);
        }
        int ok = DKTikTokSpringRetarget(&sp, target, t, 850.0, 1, 1, &plan);
        expect_cond(ok == 1 && isfinite(plan.initialVelocity) && isfinite(plan.duration),
                    "Rapid wiggle retarget stays valid and finite");
        if (k > 0) {
            double curP = 0.0, curV = 0.0;
            DKTikTokSpringEval(&sp, t, &curP, &curV);
            expect_near(curP, prevP, 1e-6, "Wiggle maintains C0 position continuity");
            expect_near(curV, prevV, 1e-6, "Wiggle maintains C1 velocity continuity");
        }
        expect_cond(plan.fromProgress >= -0.10 && plan.fromProgress <= 1.10,
                    "Wiggle start progress remains bounded");
        target = 1 - target;
        t += 0.083;
    }

    // Near-endpoint retarget uses safeSpan = 0.02 guard without NaN or extreme spike
    DKTikTokSpringReset(&sp, 1);
    DKTikTokSpringRetarget(&sp, 0, 40.0, 0.0, 0, 1, &plan);
    // Advance until right near p = 0.0 with residual velocity
    double pNear = 0.0, vNear = 0.0;
    double tNear = 40.0;
    for (int i = 0; i < 400; i++) {
        double probeT = 40.0 + (double)i * 0.001;
        DKTikTokSpringEval(&sp, probeT, &pNear, &vNear);
        if (fabs(pNear - 0.0) < 0.015 && fabs(vNear) > 0.05) {
            tNear = probeT;
            break;
        }
    }
    expect_cond(tNear > 40.0, "Found near-endpoint timestamp with residual velocity");
    int nearOk = DKTikTokSpringRetarget(&sp, 0, tNear, 0.0, 0, 1, &plan);
    if (nearOk) {
        expect_cond(isfinite(plan.initialVelocity) && fabs(plan.initialVelocity) <= 14.0 + 1e-9,
                    "Near-endpoint retarget clamps initialVelocity safely within [-14, 14]");
        expect_near(fabs(plan.toProgress - plan.fromProgress), 0.02, 1e-6,
                    "Near-endpoint retarget applies safeSpan = 0.02");
    }
    // Also force an explicit near-endpoint opposite retarget right at p = 0.992
    sp.x0 = 0.992;
    sp.v0 = 0.4;
    sp.goal = 1.0;
    sp.t0 = 50.0;
    sp.omega0 = kDKTikTokSpringOmega0;
    sp.zeta = kDKTikTokSpringZeta;
    sp.settlingDuration = 0.5;
    sp.compact = 0;
    sp.animating = 1;
    expect_cond(DKTikTokSpringRetarget(&sp, 1, 50.0, 0.0, 0, 1, &plan) == 1,
                "Forced near-endpoint retarget launches with safeSpan guard");
    expect_near(fabs(plan.toProgress - plan.fromProgress), 0.02, 1e-6,
                "Forced near-endpoint uses exact 0.02 safeSpan");
    expect_cond(isfinite(plan.initialVelocity) && fabs(plan.initialVelocity) <= 14.0 + 1e-9,
                "Forced near-endpoint clamps initialVelocity within [-14, 14]");
}

static void test_native_pose_geometry(void) {
    const double restW = 292.0;
    const double restH = 62.0;
    const double compactW = restW * kDKTikTokCompactScaleX;
    const double camD = 56.0;
    const double gap = 12.0;

    DKTikTokNativePose p0 = DKTikTokSolveNativePose(0.0, restW, restH, compactW, camD, gap, 1, 1);
    DKTikTokNativePose pHalf = DKTikTokSolveNativePose(0.5, restW, restH, compactW, camD, gap, 1, 1);
    DKTikTokNativePose p1 = DKTikTokSolveNativePose(1.0, restW, restH, compactW, camD, gap, 1, 1);
    DKTikTokNativePose pNoHide = DKTikTokSolveNativePose(1.0, restW, restH, compactW, camD, gap, 1, 0);

    // Fixed vertical center (zero liftY) across overshoot range [-0.08, 1.08]
    for (int i = -8; i <= 108; i++) {
        double p = (double)i * 0.01;
        DKTikTokNativePose pose = DKTikTokSolveNativePose(p, restW, restH, compactW, camD, gap, 1, 1);
        expect_near(pose.capsuleCenterY, restH * 0.5, 1e-9,
                    "Capsule center Y stays strictly fixed (zero liftY)");
        expect_near(pose.cameraY, restH * 0.5, 1e-9,
                    "Camera key center Y stays strictly fixed");

        // Symmetric glass + camera centering around rest group midpoint
        double restMid = (restW + gap + camD) * 0.5;
        double curLeft = pose.capsuleCenterX - pose.capsuleWidth * 0.5;
        double curRight = pose.cameraX + pose.cameraDiameter * 0.5;
        expect_near(0.5 * (curLeft + curRight), restMid, 1e-9,
                    "Capsule + camera group stays horizontally centered");

        // Crisp 1:1 icon aspect ratio (scaleX * iconCounterX == scaleY * iconCounterY)
        if (p >= 0.0 && p <= 1.0) {
            double iconVisX = pose.scaleX * pose.iconCounterX;
            double iconVisY = pose.scaleY * pose.iconCounterY;
            expect_near(iconVisX, iconVisY, 0.005 * fmax(1.0, iconVisX),
                        "Icon stays 1:1 aspect ratio within 0.5% during linear CA interpolation");
            // Zero icon/caption overlap (caption baseline stays cleanly below icon)
            expect_cond(pose.captionLocalY >= 15.9, "Caption stays cleanly below icon");
        }
    }

    // Exact linear-in-p midpoint checks
    expect_near(pHalf.scaleX, 0.5 * (p0.scaleX + p1.scaleX), 1e-9, "scaleX is strictly linear in p");
    expect_near(pHalf.scaleY, 0.5 * (p0.scaleY + p1.scaleY), 1e-9, "scaleY is strictly linear in p");
    expect_near(pHalf.iconCounterX, 0.5 * (p0.iconCounterX + p1.iconCounterX), 1e-9,
                "iconCounterX is strictly linear in p");
    expect_near(pHalf.iconCounterY, 0.5 * (p0.iconCounterY + p1.iconCounterY), 1e-9,
                "iconCounterY is strictly linear in p");
    expect_near(pHalf.iconOffsetY, 0.5 * (p0.iconOffsetY + p1.iconOffsetY), 1e-9,
                "iconOffsetY is strictly linear in p");
    expect_near(pHalf.captionScale, 0.5 * (p0.captionScale + p1.captionScale), 1e-9,
                "captionScale is strictly linear in p");
    expect_near(pHalf.captionLocalY, 0.5 * (p0.captionLocalY + p1.captionLocalY), 1e-9,
                "captionLocalY is strictly linear in p");

    // Endpoints
    expect_near(p0.scaleX, 1.0, 1e-9, "Rest scaleX = 1.0");
    expect_near(p0.scaleY, 1.0, 1e-9, "Rest scaleY = 1.0");
    expect_near(p1.scaleX, kDKTikTokCompactScaleX, 1e-9, "Compact scaleX = 0.81");
    expect_near(p1.scaleY, kDKTikTokCompactScaleY, 1e-9, "Compact scaleY = 0.83");
    expect_near(p0.iconScale, 1.0, 1e-9, "Rest iconScale = 1.0");
    expect_near(p1.iconScale, kDKTikTokCompactIconScale, 1e-9, "Compact iconScale = 0.90");
    expect_near(p0.captionAlpha, 1.0, 1e-9, "Rest captionAlpha = 1.0");
    expect_near(p1.captionAlpha, 0.0, 1e-9, "Compact captionAlpha = 0.0");
    expect_near(p0.badgeAlpha, 1.0, 1e-9, "Rest badgeAlpha = 1.0");
    expect_near(p1.badgeAlpha, 0.0, 1e-9, "Compact badgeAlpha = 0.0 when hideBadgeWhenCompact=1");
    expect_near(pNoHide.badgeAlpha, 1.0, 1e-9, "Compact badgeAlpha = 1.0 when hideBadgeWhenCompact=0");
}

static void test_scroll_trigger_and_zero_debt_reversals(void) {
    DKTikTokScrollTrigger tr;
    DKTikTokScrollTriggerResult r;

    // 1. Slow gentle micro-lift UP (-5.5pt at -40pt/s while finger stays down) triggers compact = 1
    DKTikTokScrollTriggerBegin(&tr, 0, 100.0);
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 96.5, -40.0, 3.5, 0);
    expect_cond(r.shouldTrigger == 0, "3.5pt micro-lift does not prematurely trigger");
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 94.5, -40.0, 5.5, 0);
    expect_cond(r.shouldTrigger == 1 && r.targetCompact == 1,
                "5.5pt slow gentle micro-lift UP triggers compact immediately");
    // Normal lift-off after already triggering emits zero release kink
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 94.5, -20.0, 5.5, 1);
    expect_cond(r.shouldTrigger == 0 && tr.active == 0,
                "Normal lift-off after trigger emits zero release kink");

    // 2. Slow gentle micro-pull DOWN (+5.5pt at +40pt/s while finger stays down) triggers compact = 0
    DKTikTokScrollTriggerBegin(&tr, 1, 100.0);
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 105.5, 40.0, -5.5, 0);
    expect_cond(r.shouldTrigger == 1 && r.targetCompact == 0,
                "5.5pt slow gentle micro-pull DOWN triggers expand immediately");

    // 3. Over-pull 200pt UP then reverse +8.5pt DOWN immediately triggers with ZERO debt
    DKTikTokScrollTriggerBegin(&tr, 0, 500.0);
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 300.0, -900.0, 200.0, 0);
    expect_cond(r.shouldTrigger == 1 && r.targetCompact == 1, "Initial over-pull UP triggers compact");
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 306.0, 180.0, 194.0, 0);
    expect_cond(r.shouldTrigger == 0, "6pt pull-back below 8pt reversal threshold stays compact");
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 308.5, 220.0, 191.5, 0);
    expect_cond(r.shouldTrigger == 1 && r.targetCompact == 0,
                "8.5pt reversal after 200pt over-pull expands immediately (zero debt)");

    // 4. Small slow tap jitter (3.5pt) does NOT trigger on move or release
    DKTikTokScrollTriggerBegin(&tr, 0, 200.0);
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 196.5, -10.0, 0.0, 0);
    expect_cond(r.shouldTrigger == 0, "3.5pt slow jitter ignored during drag");
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 196.5, -10.0, 0.0, 1);
    expect_cond(r.shouldTrigger == 0 && tr.targetCompact == 0, "3.5pt slow jitter ignored on release");

    // 5. Horizontal swipe rejected by kDKTikTokVerticalRatio = 1.15
    DKTikTokScrollTriggerBegin(&tr, 0, 100.0);
    r = DKTikTokScrollTriggerStep(&tr, 40.0, 90.0, -50.0, 0.0, 0);
    expect_cond(r.shouldTrigger == 0 && tr.verticalLocked == 0,
                "Horizontal swipe rejected by vertical ratio gate");

    // 6. Short fast flick commits via 0.045s velocity projection on release
    DKTikTokScrollTriggerBegin(&tr, 0, 100.0);
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 97.5, -200.0, 0.0, 0);
    expect_cond(r.shouldTrigger == 0, "2.5pt move waits for threshold or flick projection");
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 97.5, -200.0, 0.0, 1);
    expect_cond(r.shouldTrigger == 1 && r.targetCompact == 1,
                "Short fast flick (-2.5pt, -200pt/s) commits on release via 0.045s projection");

    // 7. Lift-off reversal flick (velY >= 460pt/s with >= 2pt reversal) toggles cleanly
    DKTikTokScrollTriggerBegin(&tr, 0, 300.0);
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 260.0, -600.0, 40.0, 0);
    expect_cond(r.shouldTrigger == 1 && r.targetCompact == 1, "Initial flick triggers compact");
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 262.5, 520.0, 37.5, 1);
    expect_cond(r.shouldTrigger == 1 && r.targetCompact == 0,
                "Lift-off reversal flick (520pt/s, +2.5pt) toggles back to expand");

    // 8. scrollDeltaY fallback triggers even when y stays near anchorY
    DKTikTokScrollTriggerBegin(&tr, 0, 100.0);
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 100.0, -120.0, 8.0, 0);
    expect_cond(r.shouldTrigger == 1 && r.targetCompact == 1,
                "scrollDeltaY fallback triggers compact when y stays near anchorY");
}

int main(void) {
    test_video2_spring_calibration_and_symmetry();
    test_video2_seg4_empirical_fit();
    test_mid_flight_retarget_c1_and_rapid_wiggles();
    test_native_pose_geometry();
    test_scroll_trigger_and_zero_debt_reversals();
    printf("PASS: tiktok_spring_video2_test (%d checks)\n", g_checks);
    return 0;
}
