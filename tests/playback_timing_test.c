#include "../src/Features/SmartPlayback/DKPlaybackTiming.h"
#include "../src/Features/GlassMotion/DKGlassMotionMath.h"
#include <assert.h>
#include <stdio.h>

static void clock_window(double rate, int seconds, double media) {
    DKRateWindow w = {0};
    double measured = NAN;
    for (int i = 0; i <= seconds * 10; ++i)
        measured = DKRateSample(&w, 20 + i * 0.1, 7 + rate * i * 0.1, true);
    assert(DKRateMatches(measured, rate));
    assert(fabs(w.lastMedia - w.media - media) < 0.0001);
    if (rate == 2) assert(!DKRateMatches(measured, 3) && !DKRateMatches(measured, 10));
    assert(isnan(DKRateSample(&w, w.lastWall + 0.1, w.lastMedia, true))); // buffering
    assert(isnan(DKRateSample(&w, w.lastWall + 0.1, w.lastMedia + 18, true))); // seek
    assert(isnan(DKRateSample(&w, w.lastWall + 0.1, 0, true))); // wrap
    assert(isnan(DKRateSample(&w, w.lastWall + 0.1, 1, false))); // drag or page change
    assert(!w.count);
    printf("synthetic %.2fx: %ds -> %.2fs\n", rate, seconds, media);
}

int main(void) {
    clock_window(0.25, 4, 1);
    clock_window(1.35, 2, 2.7);
    clock_window(2, 2, 4);
    clock_window(3, 5, 15);
    clock_window(5, 2, 10);
    clock_window(10, 2, 20);
    assert(!DKRateMatches(9.99, 10) && !DKRateMatches(10.01, 10));
    assert(!DKRateMatches(1.34, 1.35) && !DKRateMatches(1.36, 1.35));
    assert(DKRateNeedsMoreTime(9.98, 10, 10, 0.7));
    assert(!DKRateNeedsMoreTime(9.98, 10, 10, 2.5));
    // 3.5.1 on Aweme 417015. Neither an accepted write nor the capped
    // timeline justifies increasing the engine input or announcing 10x.
    const double capped[] = {1.464 / 0.897370, 2.042 / 1.199975, 2.077 / 1.188622};
    for (unsigned i = 0; i < sizeof(capped)/sizeof(capped[0]); i++) {
        assert(!DKRateMatches(capped[i], 10));
        assert(DKRateEngineInput(10, 10, 1.70, capped[i]) == 10);
        assert(!DKRateNeedsMoreTime(capped[i], 10, 10, 1.18));
    }
    // Three 3x requests on 41.7 reported 2.55x, with this range of clock samples.
    const double slopes[] = {2.494, 2.424, 2.530};
    for (unsigned i = 0; i < sizeof(slopes)/sizeof(slopes[0]); i++) {
        double input = DKRateEngineInput(3, 3, 2.55, slopes[i]);
        assert(fabs(input * 0.85 - 3) < 1e-6);
        assert(!DKRateMatches(slopes[i], 3));
    }
    assert(DKRateEngineInput(3, 3, 3, 2.57) == 3);
    assert(DKRateEngineInput(3, 3, 2.55, 1.85) == 3);
    assert(DKRateEngineInput(3, 2, 2, 2) == 3);
    assert(DKRateEngineInput(10, 10, 1.70, 1.715) == 10);
    for (int hundredths = 25; hundredths <= 1000; hundredths++) {
        double target = hundredths / 100.0;
        for (int percent = 85; percent <= 115; percent += 15) {
            double factor = percent / 100.0;
            double real = target * factor;
            double input = DKRateEngineInput(target, target, real, real);
            assert(DKRateMatches(input * factor, target));
        }
    }
    assert(DKRateEngineInput(10, 10, 8.50, 10.01) == 10);
    assert(DKRateEngineInput(1.35, 1.35, 1.46, 1.29) == 1.35);
    assert(DKRateEngineInput(3, 3, NAN, 2.55) == 3);
    assert(DKRateEngineInput(3, 3, 2.8, 2.9) == 3);
    assert(DKSegmentValid(0, 60, 60) && !DKSegmentValid(1, 1, 2) && !DKSegmentValid(0, 60.1, 60));
    for (int speed = 1; speed <= 10; ++speed) {
        DKSegmentClock c = {.a = 10, .b = 20};
        assert(DKSegmentAdvance(&c, 1, 19.95, speed, true) == DKSegmentWait);
        assert(DKSegmentAdvance(&c, 1.04, 20, speed, false) == DKSegmentWait);
        assert(DKSegmentAdvance(&c, 1.08, 20, speed, true) == DKSegmentJump);
        for (int k = 1; k < 15; ++k)
            assert(DKSegmentAdvance(&c, 1.08 + k / 30.0, 20.1, speed, true) == DKSegmentWait);
        assert(DKSegmentAdvance(&c, 1.6, 10.02, speed, true) == DKSegmentLanded);
        assert(DKSegmentAdvance(&c, 2.7, 20.1, speed, true) == DKSegmentJump);
        assert(DKSegmentAdvance(&c, 5.3, 20.1, speed, true) == DKSegmentFailed);
    }
    DKSegmentClock tiny = {.a = 0, .b = 0.3};
    assert(DKSegmentAdvance(&tiny, 1, 0, 10, true) == DKSegmentTooShort);
    DKSegmentClock start = {.a = 2, .b = 4, .starting = true};
    assert(DKSegmentAdvance(&start, 1, 3, 1, true) == DKSegmentJump);
    assert(DKSegmentAdvance(&start, 1.03, 3.01, 1, true) == DKSegmentWait);
    for (int i = 0; i < 4; i++) {
        double t = 1.1 + i * 2.1;
        assert(DKSegmentAdvance(&start, t, 2.01, 1, true) == DKSegmentLanded);
        assert(!start.starting && !start.pending);
        assert(DKSegmentAdvance(&start, t + 1, 3.01, 1, true) == DKSegmentWait);
        assert(DKSegmentAdvance(&start, t + 2, 4, 1, true) == DKSegmentJump);
    }
    DKReturnGuard guard = {0};
    assert(!DKReturnBlocks(guard, true, false));
    for (int pass = 0; pass < 5; ++pass) {
        DKReturnArm(&guard, pass % 2 != 0);
        assert(DKReturnBlocks(guard, true, true) == (pass % 2 == 0));
        guard.returning = true;
        assert(DKReturnBlocks(guard, true, false));
        assert(!DKReturnBlocks(guard, false, false));
        DKReturnRelease(&guard);
        assert(!DKReturnBlocks(guard, true, false));
    }
    DKPose rest = DKPoseTarget(0.011, -0.008, 10);
    assert(rest.x == 0 && rest.y == 0);
    const double tilt = 8 * acos(-1.0) / 180;
    double forward = DKPoseTilt(0, -1, 0, 0, -cos(tilt), sin(tilt)).y;
    double back = DKPoseTilt(0, -1, 0, 0, -cos(tilt), -sin(tilt)).y;
    assert(forward == -back && forward > 0.13);
    DKPose pitched = DKPoseTilt(.6, -.8, 0, .6*cos(tilt), -.8*cos(tilt), sin(tilt));
    assert(fabs(pitched.x) < 1e-8 && fabs(pitched.y - forward) < 1e-8);
    DKPose flat = DKPoseTilt(0, 0, -1, sin(tilt), 0, -cos(tilt));
    assert(flat.x == forward && flat.y == 0);
    DKPose normal = DKPoseTarget(0, forward, 90.0/20.0);
    DKPose dock = DKPoseDock(normal);
    assert(dock.y > normal.y && dock.y * 7 > 3 && dock.y * 7 < 5);
    DKPose larger = DKPoseDock(DKPoseTarget(0, sin(tilt * 2), 4.5));
    assert(larger.y > dock.y && larger.y < 1);
    assert(DKPoseDock(rest).x == 0 && DKPoseDock(rest).y == 0);
    printf("8 deg pitch, defaults: HUD %.2f pt, Dock %.2f pt\n", normal.y * 7, dock.y * 7);
    DKPose goal = DKPoseTarget(0.8, 0.6, 4);
    assert(hypot(goal.x, goal.y) > .99 && hypot(goal.x, goal.y) <= 1);
    assert(hypot(DKPoseDock(goal).x, DKPoseDock(goal).y) <= 1);
    for (int hz = 60; hz <= 120; hz += 30) {
        DKPose p = rest, lead = rest;
        for (int i = 0; i < hz; i++) {
            DKPose next = DKPoseStep(p, &lead, goal, 1.0 / hz, 10);
            assert(next.x >= p.x && next.x <= goal.x && next.y >= p.y && next.y <= goal.y);
            p = next;
            if (i + 1 == hz / 10) assert(fabs(p.x - goal.x * (1 - 3 * exp(-2))) < 1e-8);
        }
        assert(p.x == goal.x && p.y == goal.y);
        DKPose reverse = {-goal.x, -goal.y};
        for (int i = 0; i < hz / 10; i++) p = DKPoseStep(p, &lead, reverse, 1.0 / hz, 10);
        assert(p.x < 0 && p.y < 0 && p.x >= reverse.x && p.y >= reverse.y);
        lead = p; // touch freezes the current position and discards incoming velocity
        for (int i = 0; i < hz; i++) p = DKPoseStep(p, &lead, rest, 1.0 / hz, 10);
        assert(p.x == 0 && p.y == 0);
    }
    puts("PASS playback timing, segment, foreground and posture math");
    return 0;
}
