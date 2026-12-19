#include <math.h>
#include <stdio.h>
#include <stdlib.h>

#include "../src/Features/Interaction/DKGeminiTransitionMath.h"

static int gFailures = 0;
static int gChecks = 0;

static void check_true(int cond, const char *msg) {
    gChecks++;
    if (!cond) {
        fprintf(stderr, "FAIL: %s\n", msg);
        gFailures++;
    }
}

static void check_near(double actual, double expected, double eps, const char *msg) {
    gChecks++;
    if (fabs(actual - expected) > eps) {
        fprintf(stderr, "FAIL: %s (got %.6f, expected %.6f, eps %.6f)\n", msg, actual, expected, eps);
        gFailures++;
    }
}

static void test_spatial_pose_endpoints_and_monotonicity(void) {
    const double W = 440.0;

    // Rest on Message List (u = 0): full-bleed 1.0x list, zero scrim, chat off-screen at +W.
    check_near(DKGeminiChatTranslationX(0.0, W), 440.0, 1e-6, "chat starts at +W when u=0");
    check_near(DKGeminiListScale(0.0), 1.0, 1e-6, "list scale is 1.0 at u=0");
    check_near(DKGeminiListTranslationX(0.0, W), 0.0, 1e-6, "list tx is 0 at u=0");
    check_near(DKGeminiListCornerRadius(0.0), 46.0, 1e-6, "list corner radius matches bezel at u=0");
    check_near(DKGeminiListScrimAlpha(0.0), 0.0, 1e-6, "list scrim alpha is 0 at u=0");

    // Rest inside Chat (u = 1): chat at 0, list recessed to 0.945x & -19.8pt with 38pt corners & 0.22 scrim.
    check_near(DKGeminiChatTranslationX(1.0, W), 0.0, 1e-6, "chat lands at 0 when u=1");
    check_near(DKGeminiListScale(1.0), 0.945, 1e-6, "list recedes to 0.945x at u=1");
    check_near(DKGeminiListTranslationX(1.0, W), -19.8, 1e-6, "list parallax shift is -19.8pt on 440pt width");
    check_near(DKGeminiListCornerRadius(1.0), 38.0, 1e-6, "list corner radius settles to 38pt at u=1");
    check_near(DKGeminiListScrimAlpha(1.0), 0.22, 1e-6, "list scrim alpha reaches 0.22 at u=1");

    // Mid-transition monotonic checks across 0..1.
    double prevChatX = DKGeminiChatTranslationX(0.0, W);
    double prevScale = DKGeminiListScale(0.0);
    double prevListX = DKGeminiListTranslationX(0.0, W);
    double prevScrim = DKGeminiListScrimAlpha(0.0);
    for (int i = 1; i <= 100; i++) {
        double u = (double)i / 100.0;
        double cx = DKGeminiChatTranslationX(u, W);
        double ls = DKGeminiListScale(u);
        double lx = DKGeminiListTranslationX(u, W);
        double sc = DKGeminiListScrimAlpha(u);
        check_true(cx < prevChatX, "chat tx decreases monotonically as u grows");
        check_true(ls < prevScale, "list scale decreases monotonically as u grows");
        check_true(lx < prevListX, "list tx moves leftward monotonically as u grows");
        check_true(sc > prevScrim, "scrim alpha increases monotonically as u grows");
        prevChatX = cx;
        prevScale = ls;
        prevListX = lx;
        prevScrim = sc;
    }
}

static void test_critically_damped_spring_matches_gemini_60fps_curve(void) {
    // Verify zero overshoot (zeta = 1.0) and fast-launch fluid trajectory matching 1.mp4 60fps reference.
    check_near(DK_GEMINI_SPRING_ZETA, 1.0, 1e-9, "critically damped zeta == 1.0");
    double prev = 0.0;
    for (int f = 1; f <= 30; f++) {
        double t = (double)f / 60.0;
        double u = DKGeminiCriticallyDampedProgress(t, DK_GEMINI_TAP_INIT_VEL);
        check_true(u >= prev - 1e-9 && u <= 1.0, "spring progress never overshoots 1.0 or reverses");
        prev = u;
    }
    // At t = 5 frames (~83.3ms), progress should already be past 50% (fast launch).
    double u83ms = DKGeminiCriticallyDampedProgress(5.0 / 60.0, DK_GEMINI_TAP_INIT_VEL);
    check_true(u83ms > 0.50 && u83ms < 0.65, "fast launch crosses ~55% by 83ms");
    // By t = 0.38s (duration), progress has settled > 99.5%.
    double u380ms = DKGeminiCriticallyDampedProgress(DK_GEMINI_TRANSITION_DUR, DK_GEMINI_TAP_INIT_VEL);
    check_true(u380ms > 0.995, "spring settles cleanly by 380ms");
}

static void test_interactive_pan_arbitration_and_velocity_handoff(void) {
    const double W = 440.0;

    // 1. Vertical message list scroll must NOT trigger pop.
    check_true(DKGeminiPanShouldBegin(30.0, 220.0, 200.0, W) == 0, "vertical scroll rejected");
    check_true(DKGeminiPanShouldBegin(40.0, -180.0, 180.0, W) == 0, "upward scroll rejected");

    // 2. Leftward swipe (Douyin IM bubble swipe-to-quote-reply) must NOT trigger pop.
    check_true(DKGeminiPanShouldBegin(-320.0, 10.0, 220.0, W) == 0, "leftward quote-reply swipe rejected");
    check_true(DKGeminiPanShouldBegin(-50.0, 0.0, 12.0, W) == 0, "leftward edge swipe rejected");

    // 3. Clean rightward swipe from left edge OR chat body MUST trigger interactive pop.
    check_true(DKGeminiPanShouldBegin(180.0, 40.0, 16.0, W) == 1, "left-edge rightward swipe accepted");
    check_true(DKGeminiPanShouldBegin(260.0, 60.0, 210.0, W) == 1, "full-page horizontal rightward swipe accepted");

    // 4. Completion & cancellation decisions.
    check_true(DKGeminiPanShouldCompletePop(0.45, 20.0, W) == 1, "dragging past 30% completes pop");
    check_true(DKGeminiPanShouldCompletePop(0.08, 620.0, W) == 1, "quick rightward flick completes pop");
    check_true(DKGeminiPanShouldCompletePop(0.52, -420.0, W) == 0, "leftward flick back cancels pop");
    check_true(DKGeminiPanShouldCompletePop(0.12, 0.0, W) == 0, "short release below threshold cancels pop");

    // 5. Release velocity handoff continuity.
    double vFinish = DKGeminiPanReleaseInitialVelocity(0.50, 880.0, W, 1);
    // Remaining distance = 0.50 * 440 = 220pt -> 880 / 220 = 4.0/s.
    check_near(vFinish, 4.0, 1e-6, "finish release velocity matches vx / remainingPts");
    double vCancel = DKGeminiPanReleaseInitialVelocity(0.25, -550.0, W, 0);
    // Remaining cancel distance = 0.25 * 440 = 110pt -> 550 / 110 = 5.0/s.
    check_near(vCancel, 5.0, 1e-6, "cancel release velocity matches -vx / traveledPts");

    // 6. Zero-jump 1:1 finger tracking, mid-flight catch/stop, and dynamic velocity spring stepping.
    check_near(DKGeminiDragCoverage(1.0, 0.0, W), 1.0, 1e-9, "zero threshold jump on gesture start");
    check_near(DKGeminiDragCoverage(1.0, 110.0, W), 0.75, 1e-6, "1:1 rightward drag from chat");
    check_near(DKGeminiDragCoverage(0.42, -88.0, W), 0.62, 1e-6, "mid-flight catch at u=0.42 then drag left +0.20");
    check_near(DKGeminiVelocityUFromPanVelocityX(880.0, W), -2.0, 1e-6, "pixel velocity preserved in du/dt");
    check_true(DKGeminiShouldFinishToChat(0.85, 0.0, W) == 1, "gentle release near chat returns to chat");
    check_true(DKGeminiShouldFinishToChat(0.40, 0.0, W) == 0, "gentle release past halfway finishes to list");
    check_true(DKGeminiShouldFinishToChat(0.35, -400.0, W) == 1, "leftward flick mid-pop reverses back into chat");

    // Fast flick settles significantly faster than gentle zero-velocity release, with zero overshoot.
    double uFast = 0.50, vFast = -4.5;
    int framesFast = 0;
    while (framesFast < 240 && !DKGeminiStepCriticallyDampedSpring(&uFast, &vFast, 0.0, DK_GEMINI_SPRING_OMEGA, 1.0 / 120.0)) {
        check_true(uFast >= 0.0 && uFast <= 0.500001, "fast flick spring monotonic without overshoot");
        framesFast++;
    }
    double uSlow = 0.50, vSlow = 0.0;
    int framesSlow = 0;
    while (framesSlow < 240 && !DKGeminiStepCriticallyDampedSpring(&uSlow, &vSlow, 0.0, DK_GEMINI_SPRING_OMEGA, 1.0 / 120.0)) {
        check_true(uSlow >= 0.0 && uSlow <= 0.500001, "gentle release spring monotonic without overshoot");
        framesSlow++;
    }
    check_true(framesFast > 0 && framesFast < framesSlow, "fast release settles faster than slow release");
    check_near(uFast, 0.0, 1e-9, "fast spring snaps cleanly to exact target 0.0");
    check_near(uSlow, 0.0, 1e-9, "slow spring snaps cleanly to exact target 0.0");
}

int main(void) {
    test_spatial_pose_endpoints_and_monotonicity();
    test_critically_damped_spring_matches_gemini_60fps_curve();
    test_interactive_pan_arbitration_and_velocity_handoff();
    if (gFailures > 0) {
        fprintf(stderr, "gemini_message_transition_test FAILED (%d/%d failed)\n", gFailures, gChecks);
        return 1;
    }
    printf("gemini_message_transition_test PASSED (%d checks)\n", gChecks);
    return 0;
}
