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
    DKPose rest = DKPoseTarget(0.003, -0.002, 4);
    assert(rest.x == 0 && rest.y == 0);
    DKPose goal = DKPoseTarget(0.8, 0.6, 4);
    assert(fabs(hypot(goal.x, goal.y) - 1) < 1e-8);
    for (int hz = 60; hz <= 120; hz += 30) {
        DKPose p = rest;
        for (int i = 0; i < hz; i++) {
            DKPose next = DKPoseStep(p, goal, 1.0 / hz, 10);
            assert(next.x >= p.x && next.x <= goal.x && next.y >= p.y && next.y <= goal.y);
            p = next;
        }
        assert(p.x == goal.x && p.y == goal.y);
        for (int i = 0; i < hz; i++) p = DKPoseStep(p, rest, 1.0 / hz, 10);
        assert(p.x == 0 && p.y == 0);
    }
    puts("PASS playback timing, segment, foreground and posture math");
    return 0;
}
