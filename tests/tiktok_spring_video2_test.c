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
    expect_near(pDown.omega0, 18.7, 1e-9, "Default omega0 matches Video 2 (18.7 rad/s)");
    expect_near(pDown.zeta, 0.73, 1e-9, "Default zeta matches Video 2 (0.73)");
    expect_near(pDown.stiffness, 18.7 * 18.7, 1e-6, "CASpringAnimation stiffness = omega0^2");
    expect_near(pDown.damping, 2.0 * 0.73 * 18.7, 1e-6, "CASpringAnimation damping = 2*zeta*omega0");
    expect_near(pDown.initialVelocity, 0.0, 1e-9, "Rest start has zero initial velocity");
    expect_near(pDown.duration, pUp.duration, 1e-9, "Symmetric Max->Min and Min->Max durations");

    double maxOvershoot = 0.0;
    double peakTime = 0.0;
    for (int i = 0; i <= 500; i++) {
        double dt = (double)i * 0.001;
        double xd = 0.0, vd = 0.0, xu = 0.0, vu = 0.0;
        DKTikTokSpringEval(&sDown, 10.0 + dt, &xd, &vd);
        DKTikTokSpringEval(&sUp, 10.0 + dt, &xu, &vu);

        // Exact symmetry between Max->Min and Min->Max
        expect_near(1.0 - xd, xu, 1e-9, "Max->Min and Min->Max positions are exactly symmetric");
        expect_near(vd, -vu, 1e-9, "Max->Min and Min->Max velocities are exactly opposite");

        if (xd > 1.0 && (xd - 1.0) > maxOvershoot) {
            maxOvershoot = xd - 1.0;
            peakTime = dt;
        }
    }

    // Video 2 empirical target: ~3.4% overshoot peaking around ~235ms
    expect_cond(maxOvershoot >= 0.028 && maxOvershoot <= 0.042,
                "Video 2 organic single overshoot stays in [2.8%, 4.2%]");
    expect_cond(peakTime >= 0.215 && peakTime <= 0.260,
                "Video 2 overshoot peaks near ~235ms");

    // Verify closed-form analytical eval matches RK4 ODE integration
    double probeTimes[] = {0.03, 0.08, 0.15, 0.235, 0.34};
    for (size_t i = 0; i < sizeof(probeTimes) / sizeof(probeTimes[0]); i++) {
        double dt = probeTimes[i];
        double xa = 0.0, va = 0.0, xr = 0.0, vr = 0.0;
        DKTikTokSpringEval(&sDown, 10.0 + dt, &xa, &va);
        rk4_spring(0.0, 0.0, 1.0, 18.7, 0.73, dt, &xr, &vr);
        expect_near(xa, xr, 1e-4, "Analytical spring position matches RK4 ODE");
        expect_near(va, vr, 5e-4, "Analytical spring velocity matches RK4 ODE");
    }

    // Settles cleanly within conservative settling window
    expect_cond(DKTikTokSpringIsAnimating(&sDown, 10.20) == 1, "Still animating at 200ms");
    expect_cond(DKTikTokSpringIsAnimating(&sDown, 10.0 + pDown.duration + 0.001) == 0,
                "Settled once settlingDuration elapses");
    double xEnd = 0.0, vEnd = 0.0;
    DKTikTokSpringEval(&sDown, 10.65, &xEnd, &vEnd);
    expect_near(xEnd, 1.0, 1e-6, "Position settles cleanly at 1.0");
    expect_near(vEnd, 0.0, 1e-6, "Velocity settles cleanly at 0.0");

    // Velocity-adaptive omega check
    double wOff = DKTikTokSpringResolveOmega(1600.0, 0);
    double wSlow = DKTikTokSpringResolveOmega(50.0, 1);
    double wMid = DKTikTokSpringResolveOmega(500.0, 1);
    double wFast = DKTikTokSpringResolveOmega(1800.0, 1);
    expect_near(wOff, 18.7, 1e-9, "Disabled velocityAdaptive keeps exact 18.7");
    expect_cond(wSlow < wMid && wMid < wFast, "Velocity-adaptive omega increases monotonically with swipe speed");
    expect_cond(wSlow >= 18.7 * 0.779 && wFast <= 18.7 * 1.241, "Velocity-adaptive omega stays in [0.78, 1.24]x");
}

static void test_midflight_reversals_c1_continuity(void) {
    DKTikTokSpringState s;
    DKTikTokSpringAnimPlan plan;
    DKTikTokSpringReset(&s, 0);

    // Launch Max->Min at t = 1.0
    expect_cond(DKTikTokSpringRetarget(&s, 1, 1.0, 0.0, 0, 1, &plan) == 1, "Initial launch succeeds");

    // Redundant trigger toward same in-flight goal is ignored (no animation restart stutter)
    expect_cond(DKTikTokSpringRetarget(&s, 1, 1.06, 0.0, 0, 1, &plan) == 0 && plan.needsAnimation == 0,
                "Same-direction retarget during active flight does not restart spring");

    // Reversal mid-flight at t = 1.10s preserves exact C1 position & velocity
    double pBefore = 0.0, vBefore = 0.0;
    DKTikTokSpringEval(&s, 1.10, &pBefore, &vBefore);
    expect_cond(pBefore > 0.25 && pBefore < 0.85 && vBefore > 2.0, "Mid-flight before reversal is in motion");

    expect_cond(DKTikTokSpringRetarget(&s, 0, 1.10, 0.0, 0, 1, &plan) == 1, "Mid-flight reversal succeeds");
    double pAfter = 0.0, vAfter = 0.0;
    DKTikTokSpringEval(&s, 1.10, &pAfter, &vAfter);
    expect_near(pAfter, pBefore, 1e-9, "Reversal preserves exact position (C0 continuous)");
    expect_near(vAfter, vBefore, 1e-9, "Reversal preserves exact velocity (C1 continuous)");
    expect_near(plan.fromProgress, pBefore, 1e-9, "Plan fromProgress matches live position");
    // Because velocity is still moving toward 1 while goal is now 0, initialVelocity in CA units (v0 / (goal - from)) is negative!
    expect_cond(plan.initialVelocity < -1.0,
                "CA initialVelocity carries opposing momentum seamlessly on mid-air reversal");

    // Verify analytical spring matches RK4 after reversal
    double xA = 0.0, vA = 0.0, xR = 0.0, vR = 0.0;
    DKTikTokSpringEval(&s, 1.10 + 0.09, &xA, &vA);
    rk4_spring(pBefore, vBefore, 0.0, 18.7, 0.73, 0.09, &xR, &vR);
    expect_near(xA, xR, 1e-4, "Post-reversal spring trajectory matches RK4 ODE");
    expect_near(vA, vR, 5e-4, "Post-reversal spring velocity matches RK4 ODE");

    // Rapid 12-reversal wiggle stress test (Video 2 F126..F175 rapid direction flips)
    double t = 2.0;
    int goal = 1;
    for (int i = 0; i < 12; i++) {
        int launched = DKTikTokSpringRetarget(&s, goal, t, 600.0, 0, 1, &plan);
        expect_cond(launched == 1, "Each rapid alternating wiggle launches cleanly");
        expect_cond(isfinite(plan.fromProgress) && plan.fromProgress >= -0.10 && plan.fromProgress <= 1.10,
                    "Rapid wiggle fromProgress stays bounded");
        expect_cond(isfinite(plan.initialVelocity) && fabs(plan.initialVelocity) <= 24.0,
                    "Rapid wiggle CA initialVelocity stays bounded");
        expect_cond(isfinite(plan.duration) && plan.duration >= 0.46 && plan.duration <= 0.92,
                    "Rapid wiggle settling duration stays bounded");
        t += 0.065;
        goal = !goal;
    }
    double finalGoal = (double)(!goal);
    double xf = 0.0, vf = 0.0;
    DKTikTokSpringEval(&s, t + 1.0, &xf, &vf);
    expect_near(xf, finalGoal, 1e-6, "Settles cleanly to final target after rapid wiggles");
    expect_near(vf, 0.0, 1e-6, "Zero residual velocity after rapid wiggles settle");

    // Near-endpoint reversal with non-zero velocity (must not blow up initialVelocity)
    DKTikTokSpringReset(&s, 0);
    s.x0 = 0.996;
    s.v0 = 3.5;
    s.goal = 1.0;
    s.t0 = 5.0;
    s.animating = 1;
    s.compact = 1;
    s.settlingDuration = 0.5;
    int nearOk = DKTikTokSpringRetarget(&s, 1, 5.0, 0.0, 0, 1, &plan);
    expect_cond(nearOk == 0, "Already heading to 1 does not needlessly retarget");
    s.compact = 0; // force retarget at near-endpoint
    s.goal = 0.0;
    s.x0 = 0.004;
    s.v0 = -4.0;
    nearOk = DKTikTokSpringRetarget(&s, 0, 5.0, 0.0, 0, 1, &plan);
    // Same compact & goal with animating=1 keeps flight; force different compact to hit <0.015 span guard
    s.compact = 1;
    s.goal = 1.0;
    s.x0 = 0.004;
    s.v0 = -4.0;
    nearOk = DKTikTokSpringRetarget(&s, 0, 5.0, 0.0, 0, 1, &plan);
    expect_cond(nearOk == 1 && isfinite(plan.initialVelocity) && fabs(plan.initialVelocity) <= 20.0,
                "Near-endpoint retarget guards span and keeps initialVelocity finite and bounded");
}

static void test_video2_native_pose_geometry(void) {
    const double restW = 368.0;
    const double restH = 56.0;
    const double compactW = restW * kDKTikTokCompactScaleX;

    // 1. Endpoints (INS / capsule-only mode, labels ON, hideBadgeWhenCompact ON)
    DKTikTokNativePose p0 = DKTikTokSolveNativePose(0.0, restW, restH, compactW, 0.0, 0.0, 1, 1);
    DKTikTokNativePose p1 = DKTikTokSolveNativePose(1.0, restW, restH, compactW, 0.0, 0.0, 1, 1);

    expect_near(p0.scaleX, 1.0, 1e-9, "MAX scaleX = 1.0");
    expect_near(p0.scaleY, 1.0, 1e-9, "MAX scaleY = 1.0");
    expect_near(p0.iconScale, 1.0, 1e-9, "MAX iconScale = 1.0");
    expect_near(p0.iconCounterX, 1.0, 1e-9, "MAX iconCounterX = 1.0");
    expect_near(p0.iconCounterY, 1.0, 1e-9, "MAX iconCounterY = 1.0");
    expect_near(p0.iconOffsetY, -6.8, 1e-9, "MAX iconOffsetY = -6.8pt when labels shown");
    expect_near(p0.captionAlpha, 1.0, 1e-9, "MAX captionAlpha = 1.0");
    expect_near(p0.captionScale, 1.0, 1e-9, "MAX captionScale = 1.0");
    expect_near(p0.captionLocalY, 20.0, 1e-9, "MAX captionLocalY = 20.0pt");
    expect_near(p0.badgeAlpha, 1.0, 1e-9, "MAX badgeAlpha = 1.0");

    expect_near(p1.scaleX, 0.81, 1e-9, "MIN scaleX = 0.81 (Video 2)");
    expect_near(p1.scaleY, 0.83, 1e-9, "MIN scaleY = 0.83 (Video 2)");
    expect_near(p1.iconScale, 0.90, 1e-9, "MIN iconScale = 0.90 (Video 2)");
    expect_near(p1.scaleX * p1.iconCounterX, 0.90, 1e-9, "MIN rendered icon width scale = 0.90");
    expect_near(p1.scaleY * p1.iconCounterY, 0.90, 1e-9, "MIN rendered icon height scale = 0.90");
    expect_near(p1.iconOffsetY, 0.0, 1e-9, "MIN iconOffsetY = 0.0pt (vertically centered)");
    expect_near(p1.captionAlpha, 0.0, 1e-9, "MIN captionAlpha = 0.0");
    expect_near(p1.captionScale, 0.80, 1e-9, "MIN captionScale = 0.80");
    expect_near(p1.captionLocalY, 16.0, 1e-9, "MIN captionLocalY = 16.0pt");
    expect_near(p1.badgeAlpha, 0.0, 1e-9, "MIN badgeAlpha = 0.0 when hideBadgeWhenCompact=1");

    // 2. Fixed vertical center, exact linearity in p, crisp 1:1 icon aspect ratio, zero overlap
    for (int i = -8; i <= 108; i++) {
        double p = (double)i / 100.0;
        DKTikTokNativePose pm = DKTikTokSolveNativePose(p, restW, restH, compactW, 0.0, 0.0, 1, 0);
        expect_near(pm.capsuleCenterY, restH * 0.5, 1e-9,
                    "Capsule vertical center stays strictly fixed (verticalDrop = 0)");
        expect_near(pm.capsuleCenterX, restW * 0.5, 1e-9,
                    "Capsule horizontal center stays strictly centered");
        expect_near(pm.badgeAlpha, 1.0, 1e-9,
                    "Badge stays opaque when hideBadgeWhenCompact=0");

        if (p >= 0.0 && p <= 1.0) {
            // Exact linearity guarantees RenderServer CASpringAnimation keeps all layers phase-locked
            expect_near(pm.scaleX, p0.scaleX + (p1.scaleX - p0.scaleX) * p, 1e-9, "scaleX linear in p");
            expect_near(pm.scaleY, p0.scaleY + (p1.scaleY - p0.scaleY) * p, 1e-9, "scaleY linear in p");
            expect_near(pm.iconCounterX, p0.iconCounterX + (p1.iconCounterX - p0.iconCounterX) * p, 1e-9,
                        "iconCounterX linear in p");
            expect_near(pm.iconCounterY, p0.iconCounterY + (p1.iconCounterY - p0.iconCounterY) * p, 1e-9,
                        "iconCounterY linear in p");
            expect_near(pm.iconOffsetY, p0.iconOffsetY + (p1.iconOffsetY - p0.iconOffsetY) * p, 1e-9,
                        "iconOffsetY linear in p");
            expect_near(pm.captionAlpha, 1.0 - p, 1e-9, "captionAlpha linear across [0, 1]");
            expect_near(pm.captionScale, p0.captionScale + (p1.captionScale - p0.captionScale) * p, 1e-9,
                        "captionScale linear in p");
            expect_near(pm.captionLocalY, p0.captionLocalY + (p1.captionLocalY - p0.captionLocalY) * p, 1e-9,
                        "captionLocalY linear in p");

            // Rendered icon aspect ratio stays virtually 1:1 (within 0.3%) across the whole transition
            double effIx = pm.scaleX * pm.iconCounterX;
            double effIy = pm.scaleY * pm.iconCounterY;
            double aspect = effIx / effIy;
            expect_cond(aspect >= 0.995 && aspect <= 1.005,
                        "Rendered icon aspect ratio stays within 0.5% of 1:1 throughout flight");

            // Icon (half-height ~11pt) and caption (half-height ~5pt) never overlap while visible
            if (pm.captionAlpha > 0.05) {
                double captionTopRelativeToIconCenter = pm.captionLocalY - 5.0 * pm.captionScale;
                expect_cond(captionTopRelativeToIconCenter > 11.0,
                            "Caption stays clear below icon with zero overlap");
            }
        }
    }

    // 3. Icon-only mode (showLabels = 0): zero vertical icon shift
    DKTikTokNativePose noLbl0 = DKTikTokSolveNativePose(0.0, restW, restH, compactW, 0.0, 0.0, 0, 0);
    DKTikTokNativePose noLbl1 = DKTikTokSolveNativePose(1.0, restW, restH, compactW, 0.0, 0.0, 0, 0);
    expect_near(noLbl0.iconOffsetY, 0.0, 1e-9, "No-label MAX iconOffsetY = 0");
    expect_near(noLbl1.iconOffsetY, 0.0, 1e-9, "No-label MIN iconOffsetY = 0");

    // 4. Native Glass mode with separate camera/plus key (symmetric group centering)
    const double glassCapW = 292.0;
    const double camD = 56.0;
    const double gap = 12.0;
    const double restGroupW = glassCapW + gap + camD;
    for (int i = 0; i <= 10; i++) {
        double p = (double)i * 0.1;
        DKTikTokNativePose gp = DKTikTokSolveNativePose(p, glassCapW, restH,
                                                        glassCapW * kDKTikTokCompactScaleX,
                                                        camD, gap, 1, 0);
        double leftMargin = gp.capsuleCenterX - gp.capsuleWidth * 0.5;
        double rightMargin = restGroupW - (gp.cameraX + gp.cameraDiameter * 0.5);
        expect_near(leftMargin, rightMargin, 1e-9,
                    "Capsule + camera group stays symmetrically centered across transition");
        expect_near(gp.cameraY, gp.capsuleCenterY, 1e-9, "Camera key shares fixed vertical center");
        expect_near(gp.cameraScale, gp.scaleY, 1e-9, "Camera key scales identically with capsule height");
    }
}

static void test_scroll_trigger_and_instant_reversals(void) {
    DKTikTokScrollTrigger tr;
    DKTikTokScrollTriggerResult r;

    // 1. Ignore micro-jitter (< 10pt) and horizontal swipes
    DKTikTokScrollTriggerBegin(&tr, 0, 0.0);
    r = DKTikTokScrollTriggerStep(&tr, 25.0, -12.0, -200.0, 0.0, 0);
    expect_cond(r.shouldTrigger == 0, "Horizontal swipe (|dx| > |dy|) is ignored");
    r = DKTikTokScrollTriggerStep(&tr, 0.0, -6.0, -40.0, 0.0, 0);
    expect_cond(r.shouldTrigger == 0, "Small 6pt vertical jitter does not trigger");
    r = DKTikTokScrollTriggerStep(&tr, 0.0, -6.0, -20.0, 0.0, 1);
    expect_cond(r.shouldTrigger == 0 && tr.active == 0, "Slow small lift-off does not trigger");

    // 2. Normal swipe UP -> collapse at 10pt, further drag doesn't retrigger, normal lift-off doesn't retrigger
    DKTikTokScrollTriggerBegin(&tr, 0, 0.0);
    r = DKTikTokScrollTriggerStep(&tr, 0.0, -10.5, -450.0, 10.5, 0);
    expect_cond(r.shouldTrigger == 1 && r.targetCompact == 1, "10.5pt upward drag triggers collapse");
    r = DKTikTokScrollTriggerStep(&tr, 0.0, -120.0, -800.0, 120.0, 0);
    expect_cond(r.shouldTrigger == 0 && tr.targetCompact == 1, "Continued upward drag does not retrigger");
    r = DKTikTokScrollTriggerStep(&tr, 0.0, -120.0, -300.0, 120.0, 1);
    expect_cond(r.shouldTrigger == 0 && tr.active == 0, "Normal lift-off emits zero extra trigger (no release kink)");

    // 3. 6 consecutive mid-air reversals without lifting finger (Video 2 wiggle responsiveness)
    DKTikTokScrollTriggerBegin(&tr, 0, 0.0);
    double ys[] = {-12.0, -1.0, -13.0, -2.0, -15.0, -4.0};
    int expected[] = {1, 0, 1, 0, 1, 0};
    for (int i = 0; i < 6; i++) {
        double vel = expected[i] ? -500.0 : 500.0;
        r = DKTikTokScrollTriggerStep(&tr, 0.0, ys[i], vel, -ys[i], 0);
        expect_cond(r.shouldTrigger == 1 && r.targetCompact == expected[i],
                    "Every >=10pt reversal from extreme immediately toggles targetCompact");
    }
    // High-speed lift-off reversal flick
    r = DKTikTokScrollTriggerStep(&tr, 0.0, -7.0, -650.0, 7.0, 1);
    expect_cond(r.shouldTrigger == 1 && r.targetCompact == 1 && tr.active == 0,
                "High-speed lift-off reversal flick toggles cleanly");

    // 4. Short fast flick commits on release before reaching 10pt displacement
    DKTikTokScrollTriggerBegin(&tr, 0, 0.0);
    r = DKTikTokScrollTriggerStep(&tr, 0.0, -4.0, -320.0, 4.0, 0);
    expect_cond(r.shouldTrigger == 0, "Pre-threshold 4pt move waits");
    r = DKTikTokScrollTriggerStep(&tr, 0.0, -5.0, -320.0, 5.0, 1);
    expect_cond(r.shouldTrigger == 1 && r.targetCompact == 1,
                "Fast short flick commits collapse on release via velocity projection");

    // 5. scrollDeltaY fallback when pan translation stays near 0
    DKTikTokScrollTriggerBegin(&tr, 0, 0.0);
    r = DKTikTokScrollTriggerStep(&tr, 0.0, 0.0, -300.0, 14.0, 0);
    expect_cond(r.shouldTrigger == 1 && r.targetCompact == 1,
                "scrollDeltaY fallback triggers collapse even when pan translation is clamped");

    DKTikTokScrollTriggerReset(&tr);
    expect_cond(tr.active == 0 && tr.triggered == 0, "Reset clears trigger state");
}

int main(void) {
    test_video2_spring_calibration_and_symmetry();
    test_midflight_reversals_c1_continuity();
    test_video2_native_pose_geometry();
    test_scroll_trigger_and_instant_reversals();
    printf("PASS tiktok_spring_video2_test (%d checks)\n", g_checks);
    return 0;
}
