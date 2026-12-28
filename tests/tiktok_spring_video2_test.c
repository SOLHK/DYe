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

    // Velocity-adaptive frequency curve (13.8..18.4..22.4 when adaptive, fixed 18.4 when disabled)
    double wSlow = DKTikTokSpringResolveOmega(0.0, 1);
    double wMid = DKTikTokSpringResolveOmega(480.0, 1);
    double wFast = DKTikTokSpringResolveOmega(2400.0, 1);
    expect_near(wSlow, 13.8, 1e-9, "Slow velocity-adaptive omega0 = 13.8 rad/s");
    expect_near(wMid, 18.4, 1e-9, "Mid velocity-adaptive omega0 = 18.4 rad/s");
    expect_near(wFast, 22.4, 1e-9, "Fast velocity-adaptive omega0 = 22.4 rad/s");
    expect_near(DKTikTokSpringResolveOmega(0.0, 0), 18.4, 1e-9, "Adaptive disabled slow omega0 = 18.4 rad/s");
    expect_near(DKTikTokSpringResolveOmega(2400.0, 0), 18.4, 1e-9, "Adaptive disabled fast omega0 = 18.4 rad/s");

    // Settled state check
    expect_cond(DKTikTokSpringIsAnimating(&sDown, 10.0 + 0.10) == 1, "Spring active at 100ms");
    expect_cond(DKTikTokSpringIsAnimating(&sDown, 10.0 + pDown.duration + 0.02) == 0,
                "Spring settled after CA duration");
}

static void test_video2_seg4_empirical_fit(void) {
    // Measured (1 - p) from reference expand trajectory (dt = 1/59.8967s, t_off = 0.004s)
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
    int launched = DKTikTokSpringRetarget(&sp, 0, 5.0, 480.0, 1, 1, &plan);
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
    expect_cond(rmse < 0.005, "Seg4 expand trajectory RMSE < 0.005");
    expect_cond(maxErr < 0.012, "Seg4 expand trajectory max single-frame error < 0.012");

    // Verify pure rest-launch channel matches the empirical curve tightly (RMSE < 0.005).
    DKTikTokSpringState pure;
    DKTikTokSpringReset(&pure, 1);
    pure.x0 = 1.0; pure.v0 = 0.0; pure.goal = 0.0; pure.t0 = 5.0;
    pure.omega0 = 18.4; pure.zeta = 0.73; pure.settlingDuration = 0.6; pure.animating = 1;
    double pureSqErr = 0.0;
    for (size_t i = 0; i < n; i++) {
        double p = 0.0;
        DKTikTokSpringEval(&pure, 5.0 + tOff + (double)i * dt, &p, NULL);
        double err = fabs((1.0 - p) - kSeg4Measured[i]);
        pureSqErr += err * err;
    }
    expect_cond(sqrt(pureSqErr / (double)n) < 0.005, "Core spring channel RMSE < 0.005");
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
            // When mid-flight velocity is low (< 1.5), fast swipe boost may add controlled momentum.
            if (fabs(prevV) >= 1.5) {
                expect_near(curV, prevV, 1e-6, "High-speed wiggle maintains exact C1 velocity continuity");
            }
        }
        expect_cond(plan.fromProgress >= -0.10 && plan.fromProgress <= 1.10,
                    "Wiggle start progress remains bounded");
        target = 1 - target;
        t += 0.083;
    }

    // Near-endpoint retarget uses safeSpan = 0.02 guard without NaN or extreme spike
    DKTikTokSpringReset(&sp, 1);
    DKTikTokSpringRetarget(&sp, 0, 40.0, 0.0, 0, 1, &plan);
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
}

static void test_liquid_pose_geometry_and_stagger(void) {
    const double restW = 292.0;
    const double restH = 62.0;
    const double compactW = restW * kDKTikTokCompactScaleX;
    const double camD = 56.0;
    const double gap = 12.0;

    DKTikTokNativePose p0 = DKTikTokSolveNativePose(0.0, restW, restH, compactW, camD, gap, 1, 1);
    DKTikTokNativePose p1 = DKTikTokSolveNativePose(1.0, restW, restH, compactW, camD, gap, 1, 1);
    DKTikTokNativePose pNoHide = DKTikTokSolveNativePose(1.0, restW, restH, compactW, camD, gap, 1, 0);

    // Exact rest endpoints
    expect_near(p0.scaleX, 1.0, 1e-9, "Rest scaleX = 1.0");
    expect_near(p0.scaleY, 1.0, 1e-9, "Rest scaleY = 1.0");
    expect_near(p0.liftY, 0.0, 1e-9, "Rest liftY = 0.0");
    expect_near(p1.scaleX, kDKTikTokCompactScaleX, 1e-9, "Compact scaleX = 0.81");
    expect_near(p1.scaleY, kDKTikTokCompactScaleY, 1e-9, "Compact scaleY = 0.83");
    expect_near(p1.liftY, 0.0, 1e-9, "Compact liftY = 0.0");
    expect_near(p0.iconScale, 1.0, 1e-9, "Rest iconScale = 1.0");
    expect_near(p1.iconScale, kDKTikTokCompactIconScale, 1e-9, "Compact iconScale = 0.90");
    expect_near(p0.captionAlpha, 1.0, 1e-9, "Rest captionAlpha = 1.0");
    expect_near(p1.captionAlpha, 0.0, 1e-9, "Compact captionAlpha = 0.0");
    expect_near(p0.badgeAlpha, 1.0, 1e-9, "Rest badgeAlpha = 1.0");
    expect_near(p1.badgeAlpha, 0.0, 1e-9, "Compact badgeAlpha = 0.0 when hideBadgeWhenCompact=1");
    expect_near(pNoHide.badgeAlpha, 1.0, 1e-9, "Compact badgeAlpha = 1.0 when hideBadgeWhenCompact=0");

    // Anisotropic liquid droplet bloom on expand vs vertical cinch on collapse
    DKTikTokNativePose midExpand = DKTikTokSolveLiquidPose(0.5, 0.0, 0.0, 1, restW, restH, compactW, camD, gap, 1, 1);
    DKTikTokNativePose midCollapse = DKTikTokSolveLiquidPose(0.5, 0.0, 0.0, 0, restW, restH, compactW, camD, gap, 1, 1);
    expect_cond(midExpand.scaleX > midCollapse.scaleX + 0.015,
                "Expand mid-transition exhibits horizontal droplet bloom");
    expect_cond(midCollapse.scaleY < midExpand.scaleY - 0.008,
                "Collapse mid-transition exhibits vertical lead cinch");

    // Early dissolve on collapse vs late emerge on expand
    expect_near(midCollapse.captionAlpha, 0.0, 1e-9, "Collapse caption already dissolved by p=0.5");
    DKTikTokNativePose earlyExpand = DKTikTokSolveLiquidPose(0.4, 0.0, 0.0, 1, restW, restH, compactW, camD, gap, 1, 1);
    expect_cond(earlyExpand.captionAlpha > 0.05 && earlyExpand.captionAlpha < 0.35,
                "Expand caption emerges cleanly on the late tail");

    // Exact 1:1 icon aspect ratio under velocity & tactile deform
    for (int d = -10; d <= 10; d += 5) {
        double def = (double)d * 0.1;
        for (int v = -8; v <= 8; v += 4) {
            DKTikTokNativePose pose = DKTikTokSolveLiquidPose(0.42, (double)v, def, v < 0 ? 1 : 0,
                                                              restW, restH, compactW, camD, gap, 1, 1);
            double iconVisX = pose.scaleX * pose.iconCounterX;
            double iconVisY = pose.scaleY * pose.iconCounterY;
            expect_near(iconVisX, iconVisY, 1e-6, "Icon remains strictly 1:1 across velocity and deform");
            double restMid = (restW + gap + camD) * 0.5;
            double curLeft = pose.capsuleCenterX - pose.capsuleWidth * 0.5;
            double curRight = pose.cameraX + pose.cameraDiameter * 0.5;
            expect_near(0.5 * (curLeft + curRight), restMid, 1e-9,
                        "Capsule + camera group stays horizontally centered");
        }
    }

    // Center-out slot phase ripple & exact 1:1 counter-scale against host capsule
    DKTikTokSpringState sp;
    DKTikTokSpringAnimPlan plan;
    DKTikTokSpringReset(&sp, 0);
    DKTikTokSpringRetarget(&sp, 1, 0.0, 480.0, 1, 1, &plan);
    double pHost = 0.0, vHost = 0.0;
    DKTikTokSpringEvalAtDelta(&sp, 0.05, &pHost, &vHost);
    DKTikTokNativePose host = DKTikTokSolveLiquidPose(pHost, vHost, 0.0, 0, restW, restH, compactW, camD, gap, 1, 1);
    DKTikTokNativePose centerSlot = DKTikTokSolveSlotPose(&sp, 0.05, 0.0, &host, 1, 1);
    DKTikTokNativePose outerSlot = DKTikTokSolveSlotPose(&sp, 0.05, 1.0, &host, 1, 1);
    expect_cond(centerSlot.iconScale < outerSlot.iconScale,
                "Center slot leads outer slot during collapse");
    expect_near(host.scaleX * outerSlot.iconCounterX, host.scaleY * outerSlot.iconCounterY, 1e-6,
                "Outer staggered slot stays strictly 1:1 against deformed capsule");
}

static void test_scroll_trigger_pretension_and_rebound(void) {
    DKTikTokScrollTrigger tr;
    DKTikTokScrollTriggerResult r;

    // 1. Pre-tension between 0.4pt and 5.5pt before commit
    DKTikTokScrollTriggerBegin(&tr, 0, 100.0);
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 96.5, -40.0, 3.5, 0);
    expect_cond(r.shouldTrigger == 0 && r.hasLivePose == 1 && r.liveProgress > 0.0 && r.liveDeform > 0.0,
                "3.5pt micro-lift shows live pre-tension without premature trigger");
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 94.0, -40.0, 6.0, 0);
    expect_cond(r.shouldTrigger == 1 && r.targetCompact == 1,
                "6.0pt slow gentle micro-lift UP triggers compact immediately");
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 94.0, -20.0, 6.0, 1);
    expect_cond(r.shouldTrigger == 0 && r.shouldRebound == 0 && tr.active == 0,
                "Normal lift-off after trigger emits zero release kink");

    // 2. Slow gentle micro-pull DOWN (+6.0pt) triggers compact = 0
    DKTikTokScrollTriggerBegin(&tr, 1, 100.0);
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 106.0, 40.0, -6.0, 0);
    expect_cond(r.shouldTrigger == 1 && r.targetCompact == 0,
                "6.0pt slow gentle micro-pull DOWN triggers expand immediately");

    // 3. Same-direction upward video swipe while compact produces squish + rebound pulse on release
    DKTikTokScrollTriggerBegin(&tr, 1, 200.0);
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 175.0, -420.0, 25.0, 0);
    expect_cond(r.shouldTrigger == 0 && r.hasLivePose == 1 && r.liveDeform > 0.4,
                "Upward swipe while compact produces live liquid squish");
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 175.0, -420.0, 25.0, 1);
    expect_cond(r.shouldRebound == 1 && r.reboundDeform > 0.4 && r.reboundVel > 0.0,
                "Release of same-direction upward swipe triggers crisp spring-back pulse");

    DKTikTokSpringState pulseState;
    DKTikTokSpringAnimPlan pulsePlan;
    DKTikTokSpringReset(&pulseState, 1);
    int launched = DKTikTokSpringTriggerBoundaryPulse(&pulseState, 1, 1.0, r.reboundDeform, r.reboundVel, 10.0, &pulsePlan);
    expect_cond(launched == 1 && pulsePlan.deformOnly == 1, "Boundary pulse launches deform-only spring");
    double defEnd = 0.0;
    DKTikTokSpringEvalDeform(&pulseState, 10.0 + pulsePlan.duration + 0.02, &defEnd, NULL);
    expect_near(defEnd, 0.0, 1e-3, "Boundary pulse settles cleanly to zero deform");

    // 4. Over-pull 200pt UP then reverse +8.0pt DOWN immediately triggers with ZERO debt
    DKTikTokScrollTriggerBegin(&tr, 0, 500.0);
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 300.0, -900.0, 200.0, 0);
    expect_cond(r.shouldTrigger == 1 && r.targetCompact == 1, "Initial over-pull UP triggers compact");
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 306.0, 180.0, 194.0, 0);
    expect_cond(r.shouldTrigger == 0, "6pt pull-back below 7.5pt reversal threshold stays compact");
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 308.0, 220.0, 192.0, 0);
    expect_cond(r.shouldTrigger == 1 && r.targetCompact == 0,
                "8.0pt reversal after 200pt over-pull expands immediately (zero debt)");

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

    // 9. Unitless spring initial velocity helper for UIViewPropertyAnimator / UISpringTimingParameters / CASpringAnimation
    DKTikTokSpringState vs;
    DKTikTokSpringReset(&vs, 0);
    vs.x0 = 0.0; vs.goal = 1.0; vs.v0 = 4.0;
    expect_near(DKTikTokResolveSpringInitialVelocity(&vs, 0.0), 4.0, 1e-9,
                "Unitless initial velocity equals v0 / (goal - x0)");
    vs.x0 = 0.2; vs.goal = 0.2; vs.v0 = 5.0;
    expect_near(DKTikTokResolveSpringInitialVelocity(&vs, 1.5), 1.5, 1e-9,
                "Zero-span state falls back safely without NaN");
    vs.x0 = 0.0; vs.goal = 1.0; vs.v0 = 50.0;
    expect_near(DKTikTokResolveSpringInitialVelocity(&vs, 0.0), 14.0, 1e-9,
                "Extreme velocity clamps safely at +14.0");
    expect_cond(DKTabBarMotionEngineNone == 0 && DKTabBarMotionEngineNativeSpring != DKTabBarMotionEngineDisplayLink,
                "Motion engine ownership enum distinguishes all interaction modes");
}

static void test_interactive_tracking_and_regrab(void) {
    const double intervals[] = {1.0/120, 1.0/80, 1.0/60, 0.054, 0.084};
    DKTikTokContinuousState st;
    for (int dir = -1; dir <= 1; dir += 2) {
        DKTikTokContinuousReset(&st, dir > 0);
        DKTikTokContinuousBeginDrag(&st, 500);
        double start = st.progress;
        for (int i = 1; i <= 10; i++) {
            DKTikTokContinuousUpdateDrag(&st, 0, 500 + dir * 7 * i, dir * 840);
            DKTikTokContinuousStep(&st, intervals[(i - 1) % 5]);
            expect_near(st.progress, start - dir * 0.07 * i, 1e-9, "tracking uses the latest displacement even after a hitch");
        }
        double before = st.progress;
        DKTikTokContinuousUpdateDrag(&st, 0, 500 + dir * 68, -dir * 240);
        DKTikTokContinuousStep(&st, 1.0/120);
        expect_near(st.progress - before, dir * 0.02, 1e-9, "first reverse frame follows a 2pt movement");
        for (int i = 0; i < 120; ++i) DKTikTokContinuousStep(&st, 1.0/120);
        expect_cond(!st.active && st.dragging, "stationary hold pauses without ending the gesture");
        DKTikTokContinuousUpdateDrag(&st, 0, 500 + dir * 80, dir * 900);
        expect_cond(st.active, "motion after a hold wakes the clock");
        before = st.progress;
        expect_cond(DKTikTokContinuousEndDrag(&st, dir * 900, 1, -1, 0) == (dir < 0),
                    "lift before next refresh commits the last stroke");
        expect_near(st.progress, before, 1e-9, "release starts at the last displayed pose");
        DKTikTokContinuousStep(&st, 1.0/120);
        before = st.progress;
        DKTikTokContinuousBeginDrag(&st, 400);
        DKTikTokContinuousUpdateDrag(&st, 0, 400 - dir * 3, -dir * 360);
        DKTikTokContinuousStep(&st, 1.0/120);
        expect_near(st.progress - before, dir * 0.03, 1e-9, "new gesture takes over the moving spring immediately");
        DKTikTokContinuousReset(&st, dir > 0);
        DKTikTokContinuousBeginDrag(&st, 500);
        DKTikTokContinuousUpdateDrag(&st, 0, 500 + dir * 70, dir * 650);
        DKTikTokContinuousStep(&st, 1.0/120);
        DKTikTokContinuousUpdateDrag(&st, 0, 500 + dir * 68, -dir * 650);
        expect_cond(DKTikTokContinuousEndDrag(&st, -dir * 650, 1, -1, 0) == (dir < 0),
                    "2pt lift jitter and a velocity spike do not reverse the release");
    }
    DKTikTokContinuousReset(&st, 1);
    DKTikTokContinuousBeginDrag(&st, 500);
    DKTikTokContinuousUpdateHorizontalWake(&st, 0.42);
    DKTikTokContinuousStep(&st, 1.0/120);
    expect_near(st.progress, 0.58, 1e-9, "horizontal wake tracks the supplied fraction");
    DKTikTokContinuousEndDrag(&st, 0, 0, 1, 1);
    expect_cond(st.compact && !st.dragging, "cancel preserves the forced endpoint");
    DKTikTokContinuousReset(&st, 0);
    DKTikTokContinuousBeginDrag(&st, 500);
    DKTikTokContinuousUpdateDrag(&st, 0, 401, -2500);
    for (int i = 0; i < 14; i++) DKTikTokContinuousStep(&st, 1.0/120);
    expect_near(st.progress, .99, 1e-9, "last percent is on screen before release");
    DKTikTokContinuousEndDrag(&st, -2500, 1, -1, 0);
    expect_cond(st.velocity > 0 && st.velocity < 0.25, "last percent of a flick carries only a short settle");
}

static void test_continuous_stepless_direction_and_captions(void) {
    DKTikTokContinuousState st;
    DKTikTokContinuousReset(&st, 0);

    // 1. Stepless continuous upward drag shrinks monotonically across intermediate positions.
    DKTikTokContinuousBeginDrag(&st, 400.0);
    double prevTarget = 0.0;
    for (int step = 1; step <= 8; step++) {
        double y = 400.0 - (double)step * 10.0; // drag UP 10pt per step
        DKTikTokContinuousUpdateDrag(&st, 0.0, y, -200.0);
        expect_cond(st.targetProgress > prevTarget + 0.05,
                    "Continuous upward drag strictly increases targetProgress");
        prevTarget = st.targetProgress;
    }
    expect_cond(st.targetProgress > 0.75 && st.targetProgress < 0.86,
                "80pt upward drag sits at intermediate stepless target ~0.80");

    // 2. Stepless continuous captions, badge choreography, and capsule dimensions vary smoothly (NOT 2 discrete steps).
    const double restW = 292.0, restH = 62.0, compactW = restW * kDKTikTokCompactScaleX;
    double prevSX = 2.0, prevSY = 2.0, prevCapA = 2.0, prevCapS = 2.0;
    double prevBadgeA = 2.0, prevBadgeS = 2.0;
    double samplePs[] = {0.0, 0.15, 0.30, 0.45, 0.60, 0.75, 0.90, 1.0};
    for (size_t i = 0; i < sizeof(samplePs) / sizeof(samplePs[0]); i++) {
        DKTikTokNativePose pose = DKTikTokSolveContinuousPose(
            samplePs[i], 0.0, 0.0, 0.0, restW, restH, compactW, 56.0, 12.0, 1, 1);
        expect_cond(pose.scaleX < prevSX, "Capsule scaleX shrinks strictly monotonically");
        expect_cond(pose.scaleY < prevSY, "Capsule scaleY shrinks strictly monotonically");
        if (samplePs[i] <= 0.85) {
            expect_cond(pose.captionAlpha < prevCapA, "Caption alpha fades strictly monotonically");
            expect_cond(pose.captionScale < prevCapS, "Caption scale shrinks strictly monotonically");
            expect_cond(pose.badgeAlpha < prevBadgeA, "Badge alpha fades strictly monotonically without pop-in");
            expect_cond(pose.badgeScale < prevBadgeS, "Badge scale shrinks smoothly in lockstep with captions");
        }
        expect_near(pose.scaleX * pose.iconCounterX, pose.scaleY * pose.iconCounterY, 1e-6,
                    "Continuous pose preserves exact 1:1 icon aspect ratio");
        prevSX = pose.scaleX;
        prevSY = pose.scaleY;
        prevCapA = pose.captionAlpha;
        prevCapS = pose.captionScale;
        prevBadgeA = pose.badgeAlpha;
        prevBadgeS = pose.badgeScale;
    }
    DKTikTokNativePose b0 = DKTikTokSolveContinuousPose(0.0, 0.0, 0.0, 0.0, restW, restH, compactW, 56.0, 12.0, 1, 1);
    DKTikTokNativePose bKeep = DKTikTokSolveContinuousPose(1.0, 0.0, 0.0, 0.0, restW, restH, compactW, 56.0, 12.0, 1, 0);
    expect_near(b0.badgeScale, 1.0, 1e-9, "Expanded badge starts at full scale 1.0");
    expect_near(b0.badgeOffsetY, b0.iconOffsetY, 1e-9, "Expanded badge tracks icon vertical offset exactly");
    expect_near(bKeep.badgeScale, 1.0, 1e-9, "Visible compact badge stays full scale 1.0 when hideBadgeWhenCompact=0");
    expect_near(bKeep.badgeOffsetY, bKeep.iconOffsetY, 1e-9, "Visible compact badge tracks icon vertical offset");
    DKTikTokNativePose midPose = DKTikTokSolveContinuousPose(0.45, 0.0, 0.0, 0.0, restW, restH, compactW, 56.0, 12.0, 1, 1);
    expect_cond(midPose.captionAlpha > 0.30 && midPose.captionAlpha < 0.55,
                "Caption stays steplessly visible at midpoint p=0.45");
    expect_cond(midPose.captionScale > 0.75 && midPose.captionScale < 0.90,
                "Caption scales steplessly at midpoint p=0.45");
    expect_cond(midPose.badgeAlpha > 0.30 && midPose.badgeAlpha < 0.55,
                "Badge fades steplessly at midpoint p=0.45");
    expect_cond(midPose.badgeScale > 0.65 && midPose.badgeScale < 0.85,
                "Badge scales steplessly at midpoint p=0.45");

    // 3. Over-pull 250pt UP then reverse DOWN 6pt immediately expands with ZERO reversal debt.
    DKTikTokContinuousReset(&st, 0);
    DKTikTokContinuousBeginDrag(&st, 500.0);
    DKTikTokContinuousUpdateDrag(&st, 0.0, 250.0, -900.0);
    expect_near(st.targetProgress, 1.0, 1e-9, "Over-pull UP clamps targetProgress at 1.0");
    expect_cond(st.targetDeform > 0.1, "Over-pull UP feeds positive rubber-band squish");
    DKTikTokContinuousUpdateDrag(&st, 0.0, 256.0, 120.0);
    expect_cond(st.targetProgress < 0.96, "Immediate 6pt downward reversal lowers targetProgress with zero debt");

    // 4. Rapid alternating up/down drag with spring steps NEVER inverts direction.
    DKTikTokContinuousReset(&st, 0);
    DKTikTokContinuousBeginDrag(&st, 400.0);
    for (int f = 0; f < 10; f++) {
        DKTikTokContinuousUpdateDrag(&st, 0.0, 400.0 - (double)(f + 1) * 12.0, -720.0);
        DKTikTokContinuousStep(&st, 1.0 / 60.0);
    }
    double pPeak = st.progress;
    expect_cond(pPeak > 0.50, "Upward drag shrinks live progress");
    // Reverse downward: live progress must turn around and decrease promptly.
    for (int f = 0; f < 10; f++) {
        DKTikTokContinuousUpdateDrag(&st, 0.0, 280.0 + (double)(f + 1) * 12.0, 720.0);
        DKTikTokContinuousStep(&st, 1.0 / 60.0);
    }
    expect_cond(st.progress < pPeak - 0.30, "Downward reversal expands live progress without inversion");

    // 5. Release with opposing thumb-lift jitter NEVER launches backwards.
    DKTikTokContinuousReset(&st, 0);
    DKTikTokContinuousBeginDrag(&st, 400.0);
    DKTikTokContinuousUpdateDrag(&st, 0.0, 310.0, -400.0); // 0.90 compact
    for (int f = 0; f < 6; f++) DKTikTokContinuousStep(&st, 1.0 / 60.0);
    double pAtRelease = st.progress;
    int committed = DKTikTokContinuousEndDrag(&st, 700.0, 0, -1, 0); // strong downward thumb lift-off glitch
    expect_cond(committed == 1, "Release at 0.90 with opposing lift-off spike still commits compact");
    expect_cond(st.velocity >= 0.0, "Release velocity never kicks backward opposite to goal");
    for (int f = 0; f < 120; f++) {
        DKTikTokContinuousStep(&st, 1.0 / 60.0);
        expect_cond(st.progress >= pAtRelease - 0.01, "Settle trajectory never moves away from committed compact goal");
    }
    expect_cond(st.active == 0 && fabs(st.progress - 1.0) < 1e-4, "Continuous spring settles cleanly and pauses");

    // 5b. Reverse direction (pull DOWN 85pt from compact) with strong upward thumb lift-off spike NEVER shrinks back.
    DKTikTokContinuousReset(&st, 1);
    DKTikTokContinuousBeginDrag(&st, 200.0);
    for (int f = 1; f <= 5; f++) {
        DKTikTokContinuousUpdateDrag(&st, 0.0, 200.0 + (double)f * 17.0, 500.0);
        DKTikTokContinuousStep(&st, 1.0 / 60.0);
    }
    int committedDown = DKTikTokContinuousEndDrag(&st, -700.0, 0, -1, 0); // strong upward lift-off glitch
    expect_cond(committedDown == 0, "Downward drag with opposing upward lift-off spike still commits expand");
    expect_cond(st.velocity <= 0.0, "Expand release velocity never kicks backward toward compact");

    // 5c. Immediate new downward drag catching an in-flight upward settle damps residual upward velocity cleanly.
    DKTikTokContinuousReset(&st, 0);
    st.progress = 0.65;
    st.velocity = 4.5;
    DKTikTokContinuousBeginDrag(&st, 300.0);
    expect_cond(fabs(st.velocity) < 1.0, "New drag begin damps stale previous-swipe velocity");
    DKTikTokContinuousUpdateDrag(&st, 0.0, 318.0, 360.0);
    DKTikTokContinuousStep(&st, 1.0 / 60.0);
    expect_cond(st.progress < 0.65, "Immediate downward drag reverses promptly without shrinking first");

    // 6. Direction-faithful rubber-band liftY sign (pull UP -> negative Y; pull DOWN -> positive Y).
    DKTikTokNativePose upSquish = DKTikTokSolveContinuousPose(1.0, 0.0, 0.5, 0.0, restW, restH, compactW, 0.0, 0.0, 1, 0);
    DKTikTokNativePose downSwell = DKTikTokSolveContinuousPose(0.0, 0.0, -0.5, 0.0, restW, restH, compactW, 0.0, 0.0, 1, 0);
    expect_cond(upSquish.liftY < -0.3, "Upward boundary squish lifts upward (negative UIKit Y)");
    expect_cond(downSwell.liftY > 0.3, "Downward boundary swell cushions downward (positive UIKit Y)");

    // 7. Fast flick from early drag progress glides smoothly via damped spring without single-frame jump or ODE kink.
    DKTikTokContinuousReset(&st, 0);
    DKTikTokContinuousBeginDrag(&st, 600.0);
    DKTikTokContinuousUpdateDrag(&st, 0.0, 568.0, -1600.0);
    DKTikTokContinuousStep(&st, 1.0 / 120.0);
    expect_cond(DKTikTokContinuousEndDrag(&st, -1600.0, 1, -1, 0) == 1,
                "Fast upward flick from 32% progress commits to compact");
    double prevFastP = st.progress;
    int glideFrames = 0;
    for (int f = 0; f < 90 && st.active; f++) {
        DKTikTokContinuousStep(&st, 1.0 / 120.0);
        expect_cond(fabs(st.progress - prevFastP) < 0.12,
                    "120Hz spring glide has no abrupt single-frame jump");
        prevFastP = st.progress;
        glideFrames++;
    }
    expect_cond(glideFrames >= 12 && glideFrames <= 60 && !st.active && fabs(st.progress - 1.0) < 1e-6,
                "Fast flick settles silkily and pauses clock before stalling late playback frames");

    // 8. Already-compact consecutive video swipes eliminate 350ms post-release oscillation tail & cap deform smoothly.
    DKTikTokContinuousReset(&st, 1);
    DKTikTokContinuousBeginDrag(&st, 600.0);
    for (int f = 1; f <= 8; f++) {
        DKTikTokContinuousUpdateDrag(&st, 0.0, 600.0 - (double)f * 28.0, -1400.0);
        DKTikTokContinuousStep(&st, 1.0 / 120.0);
    }
    expect_cond(st.targetDeform > 0.05 && st.targetDeform <= 0.241,
                "Already-compact consecutive swipe applies restrained asymptotic micro-squish without hard wall");
    expect_cond(DKTikTokContinuousEndDrag(&st, -1400.0, 1, -1, 0) == 1,
                "Consecutive upward swipe stays compact");
    expect_near(st.deformVel, 0.0, 0.6,
                "Already-compact release injects zero outward post-release bounce impulse");
    int compactTailFrames = 0;
    while (st.active && compactTailFrames < 90) {
        DKTikTokContinuousStep(&st, 1.0 / 120.0);
        compactTailFrames++;
    }
    expect_cond(!st.active && compactTailFrames <= 24,
                "Already-compact micro-squish relaxes briskly (<200ms) without colliding with video decode");

    // 9. Uneven touch-vs-VSync delivery (touch on odd 120Hz frames, idle on even 120Hz frames) keeps flex smooth.
    DKTikTokContinuousReset(&st, 0);
    DKTikTokContinuousBeginDrag(&st, 500.0);
    double maxFlexJump = 0.0;
    double prevFlex = 0.0;
    for (int f = 1; f <= 16; f++) {
        if (f % 2 == 1) {
            DKTikTokContinuousUpdateDrag(&st, 0.0, 500.0 - (double)((f + 1) / 2) * 8.0, -480.0);
        }
        DKTikTokContinuousStep(&st, 1.0 / 120.0);
        double jump = fabs(st.flex - prevFlex);
        if (f > 2 && jump > maxFlexJump) maxFlexJump = jump;
        prevFlex = st.flex;
    }
    expect_cond(maxFlexJump < 0.06, "EMA velocity smoothing eliminates 60/120Hz touch-cadence flex shimmer");
}

static void test_sampled_drag_and_release(void) {
    const double frame = 1.0 / 120.0;
    DKTikTokContinuousState st;
    for (int direction = -1; direction <= 1; direction += 2) {
        for (int speed = 2; speed <= 14; speed += 12) {
            DKTikTokContinuousReset(&st, direction > 0);
            DKTikTokContinuousBeginDrag(&st, 500);
            for (int i = 1; i <= 5; i++) {
                double step = direction * speed;
                double p0 = st.progress;
                DKTikTokContinuousSampleDrag(&st, 0, 500 + step * i, step * 60, 100 + i * frame * 2);
                DKTikTokContinuousStep(&st, frame);
                if (i > 1) expect_near(st.progress, p0 - step / 200, 1e-9, "intervening 120 Hz frame");
                DKTikTokContinuousStep(&st, frame);
                expect_near(st.progress, st.targetProgress, 1e-9, "second frame reaches touch without prediction");
            }
            double p = st.progress;
            DKTikTokContinuousSampleDrag(&st, 0, st.lastWindowY - direction * 3, -direction * 180, 100 + frame * 12);
            DKTikTokContinuousStep(&st, frame);
            expect_near(st.progress, p + direction * .03, 1e-9, "reversal consumes the full displacement immediately");
            DKTikTokContinuousSampleDrag(&st, 0, st.lastWindowY - direction * 2, -direction * 240, 100 + frame * 13);
            DKTikTokContinuousStep(&st, frame);
            expect_near(st.progress, st.targetProgress, 1e-9, "native 120 Hz does not wait");
            DKTikTokContinuousEndDrag(&st, direction * speed * 60, 1, -1, 0);
            DKTikTokContinuousState reference = st;
            st.releaseTime = 123;
            for (int i = 0; i < 15; ++i) DKTikTokContinuousStep(&reference, frame);
            DKTikTokContinuousDisplayStep(&st, frame, 123 + frame * 15);
            expect_near(st.progress, reference.progress, 1e-8, "125 ms delayed callback matches release timeline");
            expect_near(st.deform, reference.deform, 1e-8, "elastic motion catches up on the same refresh");
            double sampled = st.progress;
            DKTikTokContinuousBeginDrag(&st, 510);
            expect_cond(!st.releaseTime && fabs(st.startProgress - DKTikTokClamp(sampled, 0, 1)) < 1e-8,
                        "regrab continues at current release position");
        }
    }
    for (int i = 0; i <= 20; ++i) {
        DKTikTokNativePose p = DKTikTokSolveContinuousPose(i / 20., 0, 0, 0, 324, 62, 262, 62, 12, 1, 0);
        double cameraLeft = 21 + p.cameraX - p.cameraDiameter / 2;
        double barRight = 21 + p.capsuleCenterX + p.capsuleWidth / 2;
        expect_near(cameraLeft - barRight, p.gap, 1e-8, "separate camera stays right of the capsule");
        expect_near(p.capsuleCenterY, p.cameraY, 1e-8, "camera tracks the same center line");
        if (!i) expect_near(cameraLeft, 357, 1e-8, "440pt page camera origin after remount");
    }
}

static void test_endpoint_handoffs(void) {
    // Expand and collapse from both ends, including the short drags from
    // the recording. Compare every refresh through the spring handoff.
    const double travel[] = {31.6667, 38, 33, 26.6667, 27, 25.3333, 31.6667};
    for (int hz = 60; hz <= 120; hz += 60) {
        const double dt = 1.0 / hz;
        for (int start = 0; start <= 1; ++start) {
            double dir = start ? 1 : -1;
            DKTikTokContinuousState st;
            DKTikTokContinuousReset(&st, start);
            for (int i = start ? 3 : 0; i < (start ? 7 : 3); ++i) {
                DKTikTokContinuousBeginDrag(&st, 500);
                for (int f = 1; f <= hz / 6; ++f) {
                    DKTikTokContinuousSampleDrag(&st, 0, 500 + dir * travel[i] * f * 6 / hz,
                                                dir * 180, 1 + dt * f);
                    DKTikTokContinuousStep(&st, dt);
                }
                double shown = st.progress;
                DKTikTokNativePose before = DKTikTokSolveContinuousPose(shown, st.velocity, 0, st.flex,
                    324, 62, 262, 62, 12, 1, 1);
                expect_cond(DKTikTokContinuousEndDrag(&st, dir * 40, 1, -1, 0) == start, "short drag returns");
                DKTikTokNativePose after = DKTikTokSolveContinuousPose(st.progress, st.velocity, 0, st.flex,
                    324, 62, 262, 62, 12, 1, 1);
                expect_near(before.iconOffsetY, after.iconOffsetY, 1e-9, "no release velocity kick");
                expect_near(before.captionAlpha, after.captionAlpha, 1e-9, "no caption flash");
                for (int f = 0; st.active && f < hz; ++f) {
                    DKTikTokContinuousStep(&st, dt);
                    expect_cond(fabs(shown - st.progress) < 4 * dt, "short return stays continuous");
                    shown = st.progress;
                }
                expect_cond(!st.active && st.progress == start, "short drag settles");
            }
            DKTikTokContinuousBeginDrag(&st, 500);
            DKTikTokContinuousSampleDrag(&st, 0, 500 + dir * 100, dir * 2800, 1);
            DKTikTokContinuousDisplayStep(&st, dt, 1 + dt);
            expect_cond(fabs(st.progress - start) <= 9 * dt + 1e-8, "fast swipe cannot jump a whole stroke");
            double visible = st.progress;
            DKTikTokContinuousSampleDrag(&st, 0, 500 + dir * 95, -dir * 600, 1 + dt);
            DKTikTokContinuousStep(&st, dt);
            expect_near(st.progress, visible + dir * .05, 1e-8, "reverse from visible position");
            DKTikTokContinuousSampleDrag(&st, 0, 500 + dir * 200, dir * 2600, 1 + 2 * dt);
            visible = st.progress;
            expect_cond(DKTikTokContinuousEndDrag(&st, 0, 1, -1, 0) != start, "last sample chooses destination");
            expect_near(st.progress, visible, 1e-9, "unpresented last sample cannot jump the shell");
        }
    }
}

// Alternating pulls across a page edge in the 3.4.6 trace. The display
// callback caps elapsed time at 1/30 s before passing it to the Dock.
static void test_drag_across_delayed_frames(void) {
    const double gaps[] = {0.051758, 0.048340, 0.060400, 0.052247, 0.064582};
    for (int hz = 60; hz <= 120; hz += 60) {
        const double dt = 1.0 / hz;
        for (int start = 0; start <= 1; ++start) {
            int dir = start ? 1 : -1;
            DKTikTokContinuousState s;
            DKTikTokContinuousReset(&s, start);
            s.progress = 0.5;
            DKTikTokContinuousBeginDrag(&s, 500);
            double t = 1.0;
            for (int i = 0; i < 5; ++i) {
                DKTikTokContinuousSampleDrag(&s, 0, s.lastWindowY + dir * 3, dir * 360, t);
                DKTikTokContinuousDisplayStep(&s, dt, t);
                double visible = s.progress;
                t += gaps[i];
                DKTikTokContinuousSampleDrag(&s, 0, s.lastWindowY + dir * 36, dir * 700, t);
                DKTikTokContinuousDisplayStep(&s, fmin(gaps[i], 1.0 / 30), t);
                expect_near(s.progress, visible - dir * 9 * dt, 1e-8,
                            "late drag advances by one display interval");
                visible = s.progress;
                t += dt;
                DKTikTokContinuousSampleDrag(&s, 0, s.lastWindowY - dir * 2, -dir * 180, t);
                if (i % 2) {
                    t += dt * 0.5;
                    DKTikTokContinuousSampleDrag(&s, 0, s.lastWindowY - dir * 2, -dir * 180, t);
                }
                DKTikTokContinuousDisplayStep(&s, dt, t);
                expect_near(s.progress, visible + dir * (i % 2 ? .04 : .02), 1e-8,
                            "small reversal cancels unshown travel on first displayed frame");
                dir = -dir;
                t += dt;
            }
        }
    }
}

int main(void) {
    test_drag_across_delayed_frames();
    test_endpoint_handoffs();
    test_sampled_drag_and_release();
    test_video2_spring_calibration_and_symmetry();
    test_video2_seg4_empirical_fit();
    test_mid_flight_retarget_c1_and_rapid_wiggles();
    test_liquid_pose_geometry_and_stagger();
    test_scroll_trigger_pretension_and_rebound();
    test_continuous_stepless_direction_and_captions();
    test_interactive_tracking_and_regrab();
    printf("PASS: tiktok_spring_video2_test (%d checks)\n", g_checks);
    return 0;
}
