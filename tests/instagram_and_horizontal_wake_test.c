#include <math.h>
#include <stdio.h>
#include <stdlib.h>

#include "../src/Features/InstagramStyle/DKFeedHorizontalWake.h"
#include "../src/Features/TabBar/DKDockMotion.h"

static unsigned gChecks = 0;

#define CHECK(cond)                                                                      \
    do {                                                                                 \
        gChecks++;                                                                       \
        if (!(cond)) {                                                                   \
            fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);              \
            exit(1);                                                                     \
        }                                                                                \
    } while (0)

static void test_micro_horizontal_drag_both_directions(void) {
    for (int sign = -1; sign <= 1; sign += 2) {
        DKFeedHorizontalWakeState st;
        DKFeedHorizontalWakeReset(&st);

        // Under deadzone: no wake yet
        DKFeedHorizontalWakeDecision d0 = DKFeedHorizontalWakeStep(&st, sign * 2.0, 0.4, sign * 80.0, 0.0, 0, 0);
        CHECK(d0.action == DKHorizontalWakeActionNone);
        CHECK(st.active == 0);

        // Crosses deadzone (4.5pt): enters continuous Update
        DKFeedHorizontalWakeDecision d1 = DKFeedHorizontalWakeStep(&st, sign * 4.5, 0.6, sign * 120.0, 0.0, 0, 0);
        CHECK(d1.action == DKHorizontalWakeActionUpdate);
        CHECK(st.active == 1);
        CHECK(st.direction == sign);
        CHECK(d1.expandFraction > 0.0 && d1.expandFraction < 0.25);

        // Micro horizontal drag (9.5pt): smooth monotonic progress
        DKFeedHorizontalWakeDecision d2 = DKFeedHorizontalWakeStep(&st, sign * 9.5, 1.0, sign * 150.0, 0.0, 0, 0);
        CHECK(d2.action == DKHorizontalWakeActionUpdate);
        CHECK(d2.expandFraction > d1.expandFraction);
        CHECK(DKFeedHorizontalWakeTarget(1.0, d2.expandFraction) < DKFeedHorizontalWakeTarget(1.0, d1.expandFraction));

        // Release at 9.5pt: commits expand with positive speed
        DKFeedHorizontalWakeDecision dEnd = DKFeedHorizontalWakeStep(&st, sign * 9.5, 1.0, sign * 140.0, 0.0, 1, 0);
        CHECK(dEnd.action == DKHorizontalWakeActionCommit);
        CHECK(fabs(dEnd.expandFraction - 1.0) < 1e-9);
        CHECK(dEnd.releaseSpeed >= 180.0 && dEnd.releaseSpeed <= 920.0);
    }
}

static void test_full_horizontal_drag_monotonic_target(void) {
    DKFeedHorizontalWakeState st;
    DKFeedHorizontalWakeReset(&st);

    double prevFrac = -1.0;
    double prevTarget = 2.0;
    for (int i = 4; i <= 60; i += 2) {
        DKFeedHorizontalWakeDecision d = DKFeedHorizontalWakeStep(&st, (double)i, 1.5, 240.0, 0.0, 0, 0);
        CHECK(d.action == DKHorizontalWakeActionUpdate);
        CHECK(d.expandFraction >= prevFrac - 1e-9);
        double target = DKFeedHorizontalWakeTarget(1.0, d.expandFraction);
        CHECK(target <= prevTarget + 1e-9);
        CHECK(target >= 0.0 && target <= 1.0);
        prevFrac = d.expandFraction;
        prevTarget = target;
    }
    CHECK(fabs(prevFrac - 1.0) < 1e-9);
    CHECK(fabs(prevTarget - 0.0) < 1e-9);

    // Partial anchor (e.g. caught mid-collapse at 0.65)
    CHECK(fabs(DKFeedHorizontalWakeTarget(0.65, 0.0) - 0.65) < 1e-9);
    CHECK(fabs(DKFeedHorizontalWakeTarget(0.65, 0.5) - 0.325) < 1e-9);
    CHECK(fabs(DKFeedHorizontalWakeTarget(0.65, 1.0) - 0.0) < 1e-9);
}

static void test_fast_micro_flick_and_cancelled_takeover(void) {
    // 1. Velocity-projected micro flick (5.5pt + 180pt/s * 0.045 = 13.6pt >= 7.5pt)
    DKFeedHorizontalWakeState st;
    DKFeedHorizontalWakeReset(&st);
    DKFeedHorizontalWakeDecision d1 = DKFeedHorizontalWakeStep(&st, -5.5, 0.5, -180.0, 0.0, 0, 0);
    CHECK(d1.action == DKHorizontalWakeActionUpdate);
    DKFeedHorizontalWakeDecision d2 = DKFeedHorizontalWakeStep(&st, -5.5, 0.5, -180.0, 0.0, 1, 0);
    CHECK(d2.action == DKHorizontalWakeActionCommit);

    // 2. Single-step rapid flick directly arriving on Ended
    DKFeedHorizontalWakeReset(&st);
    DKFeedHorizontalWakeDecision dQuick = DKFeedHorizontalWakeStep(&st, 8.5, 1.0, 320.0, 0.0, 1, 0);
    CHECK(dQuick.action == DKHorizontalWakeActionCommit);
    CHECK(dQuick.releaseSpeed >= 180.0);

    // 3. Native horizontal scroll container cancels touch after 10pt drag -> still commits expand!
    DKFeedHorizontalWakeReset(&st);
    DKFeedHorizontalWakeStep(&st, -6.0, 0.8, -220.0, 0.0, 0, 0);
    DKFeedHorizontalWakeDecision dCancelTakeover = DKFeedHorizontalWakeStep(&st, -10.5, 1.2, -260.0, 0.0, 1, 1);
    CHECK(dCancelTakeover.action == DKHorizontalWakeActionCommit);
    CHECK(dCancelTakeover.releaseSpeed >= 260.0);
}

static void test_jitter_cancel_and_vertical_disqualification(void) {
    // 1. Tap jitter (< 3pt) stays None on move and end
    DKFeedHorizontalWakeState st;
    DKFeedHorizontalWakeReset(&st);
    CHECK(DKFeedHorizontalWakeStep(&st, 1.8, 0.5, 25.0, 0.0, 0, 0).action == DKHorizontalWakeActionNone);
    CHECK(DKFeedHorizontalWakeStep(&st, 1.8, 0.5, 10.0, 0.0, 1, 0).action == DKHorizontalWakeActionNone);

    // 2. Slow tiny nudge (4.5pt, vel 20pt/s -> projected 5.4pt < 7.5pt) cancels back cleanly
    DKFeedHorizontalWakeReset(&st);
    CHECK(DKFeedHorizontalWakeStep(&st, 4.5, 0.2, 20.0, 0.0, 0, 0).action == DKHorizontalWakeActionUpdate);
    CHECK(DKFeedHorizontalWakeStep(&st, 4.5, 0.2, 20.0, 0.0, 1, 0).action == DKHorizontalWakeActionCancel);

    // 3. Vertical swipe up/down disqualifies permanently
    for (int sign = -1; sign <= 1; sign += 2) {
        DKFeedHorizontalWakeReset(&st);
        DKFeedHorizontalWakeDecision dv = DKFeedHorizontalWakeStep(&st, 2.0, sign * 8.0, 20.0, 0.0, 0, 0);
        CHECK(dv.action == DKHorizontalWakeActionDisqualified);
        CHECK(st.disqualified == 1);
        // Subsequent large horizontal drift in same touch remains disqualified
        DKFeedHorizontalWakeDecision dLater = DKFeedHorizontalWakeStep(&st, 30.0, sign * 10.0, 300.0, 0.0, 1, 0);
        CHECK(dLater.action == DKHorizontalWakeActionDisqualified);
    }

    // 4. Active vertical table scroll disqualifies even if already active (cancels safely)
    DKFeedHorizontalWakeReset(&st);
    CHECK(DKFeedHorizontalWakeStep(&st, 6.0, 0.5, 100.0, 0.0, 0, 0).action == DKHorizontalWakeActionUpdate);
    DKFeedHorizontalWakeDecision dScroll = DKFeedHorizontalWakeStep(&st, 8.0, 1.5, 100.0, 4.0, 0, 0);
    CHECK(dScroll.action == DKHorizontalWakeActionCancel);
    CHECK(st.disqualified == 1);

    // 5. NaN/Inf input safety
    DKFeedHorizontalWakeReset(&st);
    CHECK(DKFeedHorizontalWakeStep(&st, NAN, 0.0, 0.0, 0.0, 0, 0).action == DKHorizontalWakeActionNone);
    CHECK(DKFeedHorizontalWakeStep(&st, NAN, 0.0, 0.0, 0.0, 1, 0).action == DKHorizontalWakeActionCancel);
}

static void test_instagram_topbar_pose_curve(void) {
    DKInsTopBarPose p0 = DKInsTopBarComputePose(0.0, 0);
    CHECK(fabs(p0.alpha - 1.0) < 1e-9);
    CHECK(fabs(p0.translationY - 0.0) < 1e-9);
    CHECK(fabs(p0.scale - 1.0) < 1e-9);
    CHECK(p0.interactive == 1);

    DKInsTopBarPose p1 = DKInsTopBarComputePose(1.0, 0);
    CHECK(fabs(p1.alpha - 0.0) < 1e-9);
    CHECK(fabs(p1.translationY - (-10.5)) < 1e-9);
    CHECK(fabs(p1.scale - 0.975) < 1e-9);
    CHECK(p1.interactive == 0);

    DKInsTopBarPose prev = p0;
    int seenNonInteractive = 0;
    for (int i = 1; i <= 200; i++) {
        double p = (double)i / 200.0;
        DKInsTopBarPose cur = DKInsTopBarComputePose(p, 0);
        CHECK(cur.alpha <= prev.alpha + 1e-9);
        CHECK(cur.translationY <= prev.translationY + 1e-9);
        CHECK(cur.scale <= prev.scale + 1e-9);
        CHECK(cur.alpha >= 0.0 && cur.alpha <= 1.0);
        if (!cur.interactive) seenNonInteractive = 1;
        if (seenNonInteractive) CHECK(cur.interactive == 0);
        prev = cur;
    }
    CHECK(seenNonInteractive == 1);

    // Reduce motion: fades alpha only, zero vertical slide & zero scale
    DKInsTopBarPose rm = DKInsTopBarComputePose(0.5, 1);
    CHECK(fabs(rm.translationY) < 1e-9);
    CHECK(fabs(rm.scale - 1.0) < 1e-9);
    CHECK(rm.alpha > 0.0 && rm.alpha < 1.0);
}

static void test_dock_motion_horizontal_expand_integration(void) {
    // Verify both TikTok (siriai=0) and SiriAI (siriai=1) minimized docks smoothly expand to 0.0 on micro horizontal drag.
    for (int siriai = 0; siriai <= 1; siriai++) {
        DKDockMotion m;
        DKDockMotionReset(&m, siriai, 1.0);
        DKDockMotionBegin(&m, 1.0, 0.0, 0.5);

        DKFeedHorizontalWakeState wst;
        DKFeedHorizontalWakeReset(&wst);

        double ts = 10.0;
        double dxSamples[4] = { 4.5, 7.5, 10.5, 13.0 };
        for (int i = 0; i < 4; i++) {
            ts += 1.0 / 120.0;
            DKFeedHorizontalWakeDecision d = DKFeedHorizontalWakeStep(&wst, dxSamples[i], 0.5, 220.0, 0.0, 0, 0);
            CHECK(d.action == DKHorizontalWakeActionUpdate);
            double target = DKFeedHorizontalWakeTarget(1.0, d.expandFraction);
            DKDockMotionInput(&m, target, d.horizontalStroke * 1.15, d.releaseSpeed, 0.5 + dxSamples[i] / 360.0, ts);
            DKDockFrame f = DKDockMotionStepTimed(&m, 1.0 / 120.0, ts);
            CHECK(isfinite(f.progress) && isfinite(f.shellY));
        }

        DKFeedHorizontalWakeDecision dCommit = DKFeedHorizontalWakeStep(&wst, 13.0, 0.5, 220.0, 0.0, 1, 0);
        CHECK(dCommit.action == DKHorizontalWakeActionCommit);
        DKDockMotionRelease(&m, 0.0, dCommit.releaseSpeed, 0);

        for (int step = 0; step < 300 && !m.frame.settled; step++) {
            ts += 1.0 / 120.0;
            DKDockFrame f = DKDockMotionStepTimed(&m, 1.0 / 120.0, ts);
            CHECK(isfinite(f.progress) && f.progress >= -0.09 && f.progress <= 1.09);
        }
        CHECK(m.frame.settled == 1);
        CHECK(fabs(m.frame.progress - 0.0) < 1e-4);
    }
}

int main(void) {
    test_micro_horizontal_drag_both_directions();
    test_full_horizontal_drag_monotonic_target();
    test_fast_micro_flick_and_cancelled_takeover();
    test_jitter_cancel_and_vertical_disqualification();
    test_instagram_topbar_pose_curve();
    test_dock_motion_horizontal_expand_integration();
    printf("PASS instagram_and_horizontal_wake_test (%u checks)\n", gChecks);
    return 0;
}
