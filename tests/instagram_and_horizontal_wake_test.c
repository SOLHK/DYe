#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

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
    // 1. Velocity-projected micro flick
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

    // 3. Native horizontal scroll container cancels touch after 10pt drag -> still commits expand
    DKFeedHorizontalWakeReset(&st);
    DKFeedHorizontalWakeStep(&st, -6.0, 0.8, -220.0, 0.0, 0, 0);
    DKFeedHorizontalWakeDecision dCancelTakeover = DKFeedHorizontalWakeStep(&st, -10.5, 1.2, -260.0, 0.0, 1, 1);
    CHECK(dCancelTakeover.action == DKHorizontalWakeActionCommit);
    CHECK(dCancelTakeover.releaseSpeed >= 260.0);
}

static void test_jitter_cancel_and_vertical_disqualification(void) {
    DKFeedHorizontalWakeState st;
    DKFeedHorizontalWakeReset(&st);
    CHECK(DKFeedHorizontalWakeStep(&st, 1.8, 0.5, 25.0, 0.0, 0, 0).action == DKHorizontalWakeActionNone);
    CHECK(DKFeedHorizontalWakeStep(&st, 1.8, 0.5, 10.0, 0.0, 1, 0).action == DKHorizontalWakeActionNone);

    DKFeedHorizontalWakeReset(&st);
    CHECK(DKFeedHorizontalWakeStep(&st, 4.5, 0.2, 20.0, 0.0, 0, 0).action == DKHorizontalWakeActionUpdate);
    CHECK(DKFeedHorizontalWakeStep(&st, 4.5, 0.2, 20.0, 0.0, 1, 0).action == DKHorizontalWakeActionCancel);

    for (int sign = -1; sign <= 1; sign += 2) {
        DKFeedHorizontalWakeReset(&st);
        DKFeedHorizontalWakeDecision dv = DKFeedHorizontalWakeStep(&st, 2.0, sign * 8.0, 20.0, 0.0, 0, 0);
        CHECK(dv.action == DKHorizontalWakeActionDisqualified);
        CHECK(st.disqualified == 1);
        DKFeedHorizontalWakeDecision dLater = DKFeedHorizontalWakeStep(&st, 30.0, sign * 10.0, 300.0, 0.0, 1, 0);
        CHECK(dLater.action == DKHorizontalWakeActionDisqualified);
    }

    DKFeedHorizontalWakeReset(&st);
    CHECK(DKFeedHorizontalWakeStep(&st, 6.0, 0.5, 100.0, 0.0, 0, 0).action == DKHorizontalWakeActionUpdate);
    DKFeedHorizontalWakeDecision dScroll = DKFeedHorizontalWakeStep(&st, 8.0, 1.5, 100.0, 4.0, 0, 0);
    CHECK(dScroll.action == DKHorizontalWakeActionCancel);
    CHECK(st.disqualified == 1);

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
    CHECK(fabs(p1.translationY - (-18.0)) < 1e-9);
    CHECK(fabs(p1.scale - 0.97) < 1e-9);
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

    DKInsTopBarPose rm = DKInsTopBarComputePose(0.5, 1);
    CHECK(fabs(rm.translationY) < 1e-9);
    CHECK(fabs(rm.scale - 1.0) < 1e-9);
    CHECK(rm.alpha > 0.0 && rm.alpha < 1.0);
}

static void test_instagram_scroll_nav_direction_all_cases(void) {
    DKInsScrollNavState st;

    // 1. Initial enter: visible by default
    DKInsScrollNavReset(&st, 0);
    CHECK(st.hidden == 0);

    // 2. Micro vertical jitter (< threshold) never toggles
    DKInsScrollNavBeginDrag(&st, 956.0);
    CHECK(DKInsScrollNavStep(&st, 962.0, -90.0, 1, 1.00).event == DKInsScrollNavEventNone);
    CHECK(DKInsScrollNavStep(&st, 970.0, -90.0, 1, 1.02).event == DKInsScrollNavEventNone);
    CHECK(DKInsScrollNavStep(&st, 960.0, 80.0, 1, 1.04).event == DKInsScrollNavEventNone);
    CHECK(st.hidden == 0);

    // 3. Finger up -> contentOffset increases >= 26pt -> hides top nav
    DKInsScrollNavBeginDrag(&st, 956.0);
    CHECK(DKInsScrollNavStep(&st, 972.0, -200.0, 1, 2.00).event == DKInsScrollNavEventNone);
    DKInsScrollNavDecision hideDec = DKInsScrollNavStep(&st, 986.0, -240.0, 1, 2.02);
    CHECK(hideDec.event == DKInsScrollNavEventHide);
    CHECK(hideDec.targetHidden == 1);
    CHECK(st.hidden == 1);
    double slowHideOmega = hideDec.springOmega;

    // 4. Deceleration bounce after hide never flickers back to visible
    DKInsScrollNavEndDrag(&st);
    CHECK(DKInsScrollNavStep(&st, 980.0, 0.0, 0, 2.05).event == DKInsScrollNavEventNone);
    CHECK(DKInsScrollNavStep(&st, 974.0, 0.0, 0, 2.08).event == DKInsScrollNavEventNone);
    CHECK(st.hidden == 1);

    // 5. Stop scrolling preserves hidden state (no spontaneous show)
    CHECK(DKInsScrollNavStep(&st, 974.0, 0.0, 0, 5.00).event == DKInsScrollNavEventNone);
    CHECK(st.hidden == 1);

    // 6. Finger down -> contentOffset decreases >= 20pt -> reveals top nav
    DKInsScrollNavBeginDrag(&st, 1912.0);
    CHECK(DKInsScrollNavStep(&st, 1900.0, 180.0, 1, 6.00).event == DKInsScrollNavEventNone);
    DKInsScrollNavDecision showDec = DKInsScrollNavStep(&st, 1890.0, 220.0, 1, 6.02);
    CHECK(showDec.event == DKInsScrollNavEventShow);
    CHECK(showDec.targetHidden == 0);
    CHECK(st.hidden == 0);

    // 7. Fast upward flick hides faster (higher springOmega) with smaller displacement (>= 10pt)
    DKInsScrollNavBeginDrag(&st, 1912.0);
    DKInsScrollNavDecision fastHide = DKInsScrollNavStep(&st, 1925.0, -980.0, 1, 7.00);
    CHECK(fastHide.event == DKInsScrollNavEventHide);
    CHECK(fastHide.springOmega > slowHideOmega + 2.0);

    // 8. Fast downward flick reveals faster (higher springOmega) with smaller displacement (>= 10pt)
    DKInsScrollNavBeginDrag(&st, 2868.0);
    DKInsScrollNavDecision fastShow = DKInsScrollNavStep(&st, 2855.0, 1020.0, 1, 8.00);
    CHECK(fastShow.event == DKInsScrollNavEventShow);
    CHECK(fastShow.springOmega > showDec.springOmega + 2.0);

    // 9. Top boundary (contentOffset.y <= 8pt) ALWAYS forces top nav visible
    DKInsScrollNavReset(&st, 1);
    DKInsScrollNavDecision topForce = DKInsScrollNavStep(&st, 4.0, 0.0, 0, 9.00);
    CHECK(topForce.event == DKInsScrollNavEventShow);
    CHECK(st.hidden == 0);
    // At top boundary, dragging downward (overscroll bounce) never hides
    CHECK(DKInsScrollNavStep(&st, -24.0, 260.0, 1, 9.05).event == DKInsScrollNavEventNone);
    CHECK(st.hidden == 0);

    // 10. Rapid consecutive next-video swipes never flicker
    DKInsScrollNavReset(&st, 0);
    double y = 0.0;
    double t = 10.0;
    int hideCount = 0;
    int showCount = 0;
    for (int video = 0; video < 5; video++) {
        DKInsScrollNavBeginDrag(&st, y);
        for (int step = 0; step < 4; step++) {
            y += 239.0;
            t += 0.02;
            DKInsScrollNavDecision d = DKInsScrollNavStep(&st, y, -900.0, 1, t);
            if (d.event == DKInsScrollNavEventHide) hideCount++;
            if (d.event == DKInsScrollNavEventShow) showCount++;
        }
        DKInsScrollNavEndDrag(&st);
        // Simulate slight paging snap overshoot bounce
        t += 0.02;
        DKInsScrollNavDecision bounce = DKInsScrollNavStep(&st, y - 6.0, 0.0, 0, t);
        if (bounce.event == DKInsScrollNavEventShow) showCount++;
    }
    CHECK(hideCount == 1);
    CHECK(showCount == 0);
    CHECK(st.hidden == 1);
}

static void test_instagram_pan_nav_gesture_reliability(void) {
    DKInsPanNavState pan;

    // 1. Paged quick downward flick (small 9pt drag before lift, high speed): ALWAYS reveals!
    DKInsPanNavReset(&pan);
    CHECK(DKInsPanNavStep(&pan, 1, 1.5, 9.0, 420.0, 1912.0, 0).event == DKInsScrollNavEventShow);

    // 2. Paged quick upward flick (small -10pt drag before lift, high speed): ALWAYS hides!
    DKInsPanNavReset(&pan);
    CHECK(DKInsPanNavStep(&pan, 0, -2.0, -10.0, -480.0, 956.0, 0).event == DKInsScrollNavEventHide);

    // 3. Ended velocity projection rescues short flick when velocity drops to 0 on Ended frame!
    DKInsPanNavReset(&pan);
    CHECK(DKInsPanNavStep(&pan, 1, 0.5, 6.0, 260.0, 1912.0, 0).event == DKInsScrollNavEventNone);
    DKInsScrollNavDecision dEndShow = DKInsPanNavStep(&pan, 1, 0.5, 6.5, 0.0, 1912.0, 1);
    CHECK(dEndShow.event == DKInsScrollNavEventShow && dEndShow.targetHidden == 0);

    // 4. Natural diagonal upward thumb swipe NEVER accidentally reveals top bar when hidden!
    DKInsPanNavReset(&pan);
    CHECK(DKInsPanNavStep(&pan, 1, 14.0, -18.0, -320.0, 956.0, 0).event == DKInsScrollNavEventNone);
    CHECK(DKInsPanNavStep(&pan, 1, 18.0, -36.0, -400.0, 956.0, 1).event == DKInsScrollNavEventNone);

    // 5. Same-gesture mid-drag reversal: swipe up hides, pulling back down >= 22pt reveals smoothly!
    DKInsPanNavReset(&pan);
    CHECK(DKInsPanNavStep(&pan, 0, 0.0, -28.0, -280.0, 956.0, 0).event == DKInsScrollNavEventHide);
    CHECK(DKInsPanNavStep(&pan, 1, 0.0, -40.0, -180.0, 956.0, 0).event == DKInsScrollNavEventNone);
    CHECK(DKInsPanNavStep(&pan, 1, 0.0, -15.0, 240.0, 956.0, 0).event == DKInsScrollNavEventShow);

    // 6. Pure horizontal swipe is ignored by vertical pan nav.
    DKInsPanNavReset(&pan);
    CHECK(DKInsPanNavStep(&pan, 1, 40.0, 14.0, 180.0, 956.0, 1).event == DKInsScrollNavEventNone);
}

static void test_instagram_count_formatting(void) {
    char buf[40];

    DKInsFormatCountC(0, buf, sizeof(buf));
    CHECK(strcmp(buf, "") == 0);

    DKInsFormatCountC(196, buf, sizeof(buf));
    CHECK(strcmp(buf, "196") == 0);

    DKInsFormatCountC(999, buf, sizeof(buf));
    CHECK(strcmp(buf, "999") == 0);

    DKInsFormatCountC(1000, buf, sizeof(buf));
    CHECK(strcmp(buf, "1,000") == 0);

    DKInsFormatCountC(2555, buf, sizeof(buf));
    CHECK(strcmp(buf, "2,555") == 0);

    DKInsFormatCountC(6869, buf, sizeof(buf));
    CHECK(strcmp(buf, "6,869") == 0);

    DKInsFormatCountC(10000, buf, sizeof(buf));
    CHECK(strcmp(buf, "1\xE4\xB8\x87") == 0);

    DKInsFormatCountC(12000, buf, sizeof(buf));
    CHECK(strcmp(buf, "1.2\xE4\xB8\x87") == 0);

    DKInsFormatCountC(70000, buf, sizeof(buf));
    CHECK(strcmp(buf, "7\xE4\xB8\x87") == 0);

    DKInsFormatCountC(187000, buf, sizeof(buf));
    CHECK(strcmp(buf, "18.7\xE4\xB8\x87") == 0);

    DKInsFormatCountC(120000000LL, buf, sizeof(buf));
    CHECK(strcmp(buf, "1.2\xE4\xBA\xBF") == 0);
}

static void test_dock_motion_horizontal_expand_integration(void) {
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

static void test_round2_paging_nav_and_adaptive_speed(void) {
    // 1. Slight vertical pull-up / pull-down on current video NEVER reveals hidden top bar
    DKInsFeedPagingNavState pnav;
    DKInsFeedPagingNavBegin(&pnav, 956.0, 956.0); // on Video 1
    // Slight pull-down 24pt..140pt (slow tug, snaps back to Video 1) -> must stay hidden!
    CHECK(DKInsFeedPagingNavStep(&pnav, 1, 0.0, 24.0, 120.0, 932.0, 0).event == DKInsScrollNavEventNone);
    CHECK(DKInsFeedPagingNavStep(&pnav, 1, 0.0, 95.0, 180.0, 861.0, 0).event == DKInsScrollNavEventNone);
    CHECK(DKInsFeedPagingNavStep(&pnav, 1, 0.0, 95.0, 80.0, 861.0, 1).event == DKInsScrollNavEventNone);
    // Slight pull-up -35pt on current video -> must stay hidden!
    DKInsFeedPagingNavBegin(&pnav, 956.0, 956.0);
    CHECK(DKInsFeedPagingNavStep(&pnav, 1, 0.0, -35.0, -140.0, 991.0, 1).event == DKInsScrollNavEventNone);
    // Actual downward swipe back to previous video (Video 1 -> Video 0) -> reveals!
    DKInsFeedPagingNavBegin(&pnav, 956.0, 956.0);
    CHECK(DKInsFeedPagingNavStep(&pnav, 1, 0.0, 62.0, 680.0, 894.0, 1).event == DKInsScrollNavEventShow);

    // 2. SiriAI hidden short line NEVER flashes back on consecutive upward video swipes
    CHECK(DKSiriaiShouldPreserveHiddenLine(1, 1, 1, DKSiriaiHiddenProgress) == 1);
    CHECK(DKSiriaiDragShouldWakeHiddenLine(0.985) == 0);
    CHECK(DKSiriaiDragShouldWakeHiddenLine(0.85) == 1);
    double mat = DKSiriaiHiddenProgress;
    for (int i = 0; i < 60; i++) {
        mat = DKSiriaiMaterialStepScaled(mat, 0.992, 0.994, 0.995, 1, 0, 1.0 / 120.0, 1.0);
        CHECK(fabs(mat - DKSiriaiHiddenProgress) < 1e-6);
    }

    // 3. Velocity-adaptive animation speed (TikTok & SiriAI): fast swipe settles significantly faster than slow drag
    for (int siriai = 0; siriai <= 1; siriai++) {
        DKDockMotion slowM, fastM;
        DKDockMotionReset(&slowM, siriai, 1.0);
        DKDockMotionSetVelocityAdaptive(&slowM, 1);
        DKDockMotionBegin(&slowM, 1.0, 0.0, 0.5);
        DKDockMotionInput(&slowM, 0.88, 9.0, 95.0, 0.5, 1.00);
        DKDockMotionInput(&slowM, 0.84, 12.0, 95.0, 0.5, 1.03);
        DKDockMotionRelease(&slowM, 0.0, 95.0, 0);

        DKDockMotionReset(&fastM, siriai, 1.0);
        DKDockMotionSetVelocityAdaptive(&fastM, 1);
        DKDockMotionBegin(&fastM, 1.0, 0.0, 0.5);
        DKDockMotionInput(&fastM, 0.72, 24.0, 1350.0, 0.5, 1.00);
        DKDockMotionInput(&fastM, 0.50, 48.0, 1450.0, 0.5, 1.016);
        DKDockMotionRelease(&fastM, 0.0, 1450.0, 0);

        int slowFramesTo80 = 0, fastFramesTo80 = 0;
        for (int f = 1; f <= 240; f++) {
            DKDockFrame sf = DKDockMotionStepTimed(&slowM, 1.0 / 120.0, 1.03 + f / 120.0);
            if (slowFramesTo80 == 0 && sf.progress <= 0.20) slowFramesTo80 = f;
            DKDockFrame ff = DKDockMotionStepTimed(&fastM, 1.0 / 120.0, 1.016 + f / 120.0);
            if (fastFramesTo80 == 0 && ff.progress <= 0.20) fastFramesTo80 = f;
        }
        CHECK(fastFramesTo80 > 0 && slowFramesTo80 > 0);
        CHECK(fastFramesTo80 * 2 < slowFramesTo80);
    }
}

static void test_instagram_topbar_restricted_horizontal_swipe(void) {
    // 1. Two visible buttons [Reels(0), 好友(1)]:
    // Reels never selects Friends on left drag, flick or release.
    CHECK(DKInsTopBarSwipeTargetIndex(0, 2, -64.0, 4.0, -320.0, 1) == -1);
    CHECK(DKInsTopBarSwipeTargetIndex(0, 2, -28.0, 3.0, -520.0, 1) == -1);
    CHECK(DKInsTopBarSwipeTargetIndex(0, 2, -120.0, 0.0, -900.0, 0) == -1);
    // On Reels (0): swipe right (dx > 0) stays blocked at left edge (-1, never slides out 热点/侧栏)
    CHECK(DKInsTopBarSwipeTargetIndex(0, 2, 72.0, 2.0, 620.0, 1) == -1);
    CHECK(DKInsTopBarSwipeTargetIndex(0, 2, 120.0, 0.0, 900.0, 0) == -1);

    // On 好友 (1): swipe right (dx > 0) switches back to Reels (0)
    CHECK(DKInsTopBarSwipeTargetIndex(1, 2, 62.0, -5.0, 280.0, 1) == 0);
    CHECK(DKInsTopBarSwipeTargetIndex(1, 2, 26.0, 2.0, 480.0, 1) == 0);
    // On Friends, profile transitions are handled separately from tab switching.
    CHECK(DKInsTopBarSwipeTargetIndex(1, 2, -80.0, 2.0, -640.0, 1) == -1);
    CHECK(DKInsTopBarSwipeTargetIndex(1, 2, -130.0, 0.0, -900.0, 0) == -1);

    // 2. Micro horizontal wake (<= 19pt) must NOT trigger tab switch
    CHECK(DKInsTopBarSwipeTargetIndex(0, 2, -14.0, 1.0, -480.0, 1) == -1);
    CHECK(DKInsTopBarSwipeTargetIndex(1, 2, 18.0, 1.0, 500.0, 1) == -1);

    // 3. Reversed drag velocity cancels switch cleanly
    CHECK(DKInsTopBarSwipeTargetIndex(0, 2, -52.0, 3.0, 260.0, 1) == -1);

    // 4. Vertical / diagonal feed scroll must NOT trigger tab switch
    CHECK(DKInsTopBarSwipeTargetIndex(0, 2, -45.0, -44.0, -400.0, 1) == -1);
    CHECK(DKInsTopBarSwipeTargetIndex(0, 2, -70.0, 50.0, -600.0, 1) == -1);

    // 5. Dynamic N-button extensibility:
    // Single button (tabCount == 1): horizontal switch disabled in both directions
    CHECK(DKInsTopBarSwipeTargetIndex(0, 1, -72.0, 0.0, -500.0, 1) == -1);
    CHECK(DKInsTopBarSwipeTargetIndex(0, 1, 72.0, 0.0, 500.0, 1) == -1);
    // Three buttons (tabCount == 3): middle button (1) can go both left (0) and right (2)
    CHECK(DKInsTopBarSwipeTargetIndex(1, 3, -60.0, 0.0, -400.0, 1) == 2);
    CHECK(DKInsTopBarSwipeTargetIndex(1, 3, 60.0, 0.0, 400.0, 1) == 0);
    // Rightmost of 3 (2) cannot swipe further right
    CHECK(DKInsTopBarSwipeTargetIndex(2, 3, -60.0, 0.0, -400.0, 1) == -1);
    CHECK(DKInsTopBarSwipeTargetIndex(2, 3, 60.0, 0.0, 400.0, 1) == 1);
}

int main(void) {
    CHECK(!DKInsUseAuthorSwipe(0, -62, 2));
    CHECK(DKInsUseAuthorSwipe(1, -62, 2));
    CHECK(!DKInsUseAuthorSwipe(1, 62, 2));
    CHECK(!DKInsUseAuthorSwipe(1, -5, 42));
    // 41.6 capture: native 88pt bubble at x=176, Friends ends at x=277.
    CHECK(DKInsDailyBubbleLeft(440, 277, 88) == 287);
    CHECK(DKInsDailyBubbleLeft(440, 278, 88) == 288);
    CHECK(DKInsDailyBubbleLeft(375, 246, 88) == 256);
    CHECK(DKInsDailyBubbleLeft(320, 218, 88) < 0);
    test_micro_horizontal_drag_both_directions();
    test_full_horizontal_drag_monotonic_target();
    test_fast_micro_flick_and_cancelled_takeover();
    test_jitter_cancel_and_vertical_disqualification();
    test_instagram_topbar_pose_curve();
    test_instagram_scroll_nav_direction_all_cases();
    test_instagram_pan_nav_gesture_reliability();
    test_instagram_count_formatting();
    test_dock_motion_horizontal_expand_integration();
    test_round2_paging_nav_and_adaptive_speed();
    test_instagram_topbar_restricted_horizontal_swipe();
    printf("PASS instagram_and_horizontal_wake_test (%u checks)\n", gChecks);
    return 0;
}
