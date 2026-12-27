#include <math.h>
#include <stdio.h>
#include <stdlib.h>

#include "../src/Features/VideoFullscreen/DKVideoSwitchSpeedMath.h"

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
    if (!isfinite(actual) || fabs(actual - expected) > eps) {
        fprintf(stderr, "FAIL: %s (got %.6f, expected %.6f, eps %.6f)\n", msg, actual, expected, eps);
        gFailures++;
    }
}

static void test_centisecond_range_and_001_resolution(void) {
    check_true(DKVideoSwitchClampCentiseconds(-15) == 0, "clamps below 0 to 0.00s");
    check_true(DKVideoSwitchClampCentiseconds(420) == 300, "clamps above 300 to 3.00s");
    check_near(DKVideoSwitchSecondsFromCentiseconds(0), 0.00, 1e-9, "0cs == 0.00s");
    check_near(DKVideoSwitchSecondsFromCentiseconds(1), 0.01, 1e-9, "1cs == 0.01s");
    check_near(DKVideoSwitchSecondsFromCentiseconds(137), 1.37, 1e-9, "137cs == 1.37s");
    check_near(DKVideoSwitchSecondsFromCentiseconds(300), 3.00, 1e-9, "300cs == 3.00s");

    for (long cs = 0; cs <= 300; cs++) {
        double sec = DKVideoSwitchSecondsFromCentiseconds(cs);
        long roundtrip = DKVideoSwitchCentisecondsFromSeconds(sec);
        check_true(roundtrip == cs, "exact 0.01s lossless roundtrip across all 301 steps 0.00..3.00");
    }

    // Zero duration must produce exact 0.0 effective duration (instant switch).
    check_near(DKVideoSwitchEffectiveDuration(0.0, 956.0, 956.0), 0.0, 1e-9, "0.00s yields instant 0s effective duration");
    // Full-page distance preserves exact configured duration up to 3.00s.
    check_near(DKVideoSwitchEffectiveDuration(3.0, 956.0, 956.0), 3.0, 1e-9, "3.00s full-page preserves 3.00s");
    check_near(DKVideoSwitchEffectiveDuration(0.01, 956.0, 956.0), 0.01, 1e-9, "0.01s full-page preserves 0.01s");
    check_near(DKVideoSwitchEffectiveDuration(3.0, 430.0, 956.0), 3.0, 1e-9, "base duration precedes remaining-distance adjustment");
    check_near(DKVideoSwitchReleaseDuration(3.0, 956.0, 956.0), 3.0, 1e-9, "full-page release preserves selected duration");
    check_near(DKVideoSwitchReleaseDuration(3.0, 478.0, 956.0), 1.50, 1e-9, "half-page release settles in half the selected time");
    check_near(DKVideoSwitchReleaseDuration(3.0, -47.8, 956.0), 0.15, 1e-9, "short reversed release has a short settle");
    check_near(DKVideoSwitchReleaseDuration(0.0, 478.0, 956.0), 0.0, 1e-9, "zero selection still snaps immediately");
    check_near(DKVideoSwitchReleaseDuration(0.01, 10.0, 956.0), 0.01, 1e-9, "nonzero selection retains one centisecond floor");
    check_near(DKVideoSwitchCancelReturnDuration(0.0, 80.0, 956.0), 0.0, 1e-9, "cancel return preserves 0.00s instant mode");
    check_near(DKVideoSwitchCancelReturnDuration(0.45, 80.0, 956.0), 0.14, 1e-9, "short cancel drag avoids jarring 38ms snap");
    check_near(DKVideoSwitchCancelReturnDuration(3.0, 200.0, 956.0), 0.24, 1e-9, "slow config caps cancel return at brisk 0.24s");
    check_near(DKVideoSwitchCancelReturnDuration(0.08, 80.0, 956.0), 0.08, 1e-9, "sub-0.14s config stays bounded by configured speed");
    check_true(DKVideoSwitchReleaseRow(2, 8, 520, 610, 0, 956) == 3, "mid-row proposal lands on next row");
    check_true(DKVideoSwitchReleaseRow(2, 8, 110, 110, -800, 956) == 1, "reversed flick follows release velocity");
    check_true(DKVideoSwitchReleaseRow(2, 8, 30, 30, 0, 956) == 2, "short drag settles back");
    check_true(DKVideoSwitchReleaseRow(7, 8, 80, 1200, 600, 956) == 7, "last page stays in range");
    check_true(DKVideoSwitchReleaseRow(0, 8, -20, -430, -600, 956) == 0, "first page stays in range");
}

static void test_linear_pace(void) {
    const double page = 956.0;
    const double distances[] = { -956, -820, -478, 120, 478, 820, 956 };
    const double frameRates[] = { 60, 80, 120 };
    check_near(DKVideoSwitchLinearProgress(0, 0), 1, 0, "instant mode lands without a clock");
    check_near(DKVideoSwitchLinearProgress(-0.01, 0.3), 0, 0, "no travel before start");
    for (int cs = 1; cs <= 300; cs++) {
        double configured = DKVideoSwitchSecondsFromCentiseconds(cs);
        for (int quarter = 0; quarter <= 4; quarter++) {
            double t = quarter * 0.25;
            check_near(DKVideoSwitchLinearProgress(t * configured, configured), t, 1e-12,
                       "each quarter covers the same distance at every configured pace");
        }
    }
    for (size_t d = 0; d < sizeof(distances) / sizeof(distances[0]); d++) {
        double delta = distances[d];
        double duration = DKVideoSwitchReleaseDuration(0.45, delta, page);
        double speed = copysign(page / 0.45, delta);
        for (size_t h = 0; h < sizeof(frameRates) / sizeof(frameRates[0]); h++) {
            double last = 0.0;
            for (int i = 1; i <= (int)ceil(duration * frameRates[h]); i++) {
                double t = i / frameRates[h];
                double y = delta * DKVideoSwitchLinearProgress(t, duration);
                double dt = fmin(t, duration) - (i - 1) / frameRates[h];
                check_near(y - last, speed * dt, 1e-9, "first, middle and last intervals have the same rate");
                last = y;
            }
            check_near(last, delta, 1e-9, "both directions land exactly");
        }
    }
    double cancel = DKVideoSwitchCancelReturnDuration(0.45, 80, page);
    check_near(DKVideoSwitchLinearProgress(cancel * 0.25, cancel), 0.25, 1e-12,
               "same-row cancellation also travels linearly");
    for (int sign = -1; sign <= 1; sign += 2) {
        check_true(DKVideoSwitchAtDestination(sign * 0.15, 3), "subpixel tail settles now");
        check_true(!DKVideoSwitchAtDestination(sign * 0.2, 3), "visible movement is preserved");
        check_true(DKVideoSwitchAtDestination(sign * 0.2, 2), "screen scale determines cutoff");
    }
}

static void test_missed_callbacks_and_regrab(void) {
    const double duration = 0.45;
    const double frame = 1.0 / 120.0;
    // Late UI callbacks observed during 3.3.6 feed gestures, in seconds.
    const double gaps[] = { 1.0 / 60, 0.03871, 0.053, 0.095529, 0.10358, 0.179888 };
    for (size_t i = 0; i < sizeof(gaps) / sizeof(gaps[0]); ++i) {
        double t = 0.12 + gaps[i];
        double p = DKVideoSwitchLinearProgress(t, duration);
        check_near(p, t / duration, 1e-12, "delayed model sample matches the presentation clock");
        check_near(DKVideoSwitchLinearProgress(t, duration), p, 0, "duplicate deadline has no effect");
        for (int j = 1; j <= 8; ++j) {
            double next = DKVideoSwitchLinearProgress(t + j * frame, duration);
            check_near(next - p, frame / duration, 1e-12, "no accelerated repayment after a hitch");
            p = next;
        }
        double visible = 956 * DKVideoSwitchLinearProgress(t, duration);
        double reverseTime = DKVideoSwitchReleaseDuration(duration, -visible, 956);
        double newY = visible - visible * DKVideoSwitchLinearProgress(frame, reverseTime);
        check_near(visible - newY, 956 * frame / duration, 1e-9,
                   "a reverse glide starts at the visible offset with the same pace");
    }
    check_near(DKVideoSwitchLinearProgress(1.0, duration), 1.0, 0, "a missed deadline lands without a tail");
}

static void test_last_frame_handoff(void) {
    const double duration = 0.293;
    const double rates[] = { 60, 80, 120 };
    for (size_t i = 0; i < sizeof(rates) / sizeof(rates[0]); ++i) {
        const double frame = 1.0 / rates[i];
        const double before = duration - 0.5 * frame;
        const double next = before + frame;
        check_true(DKVideoSwitchFrameAtTime(before, next, before, duration, 1) == DKVideoSwitchWaitForDisplay,
                   "the predicted landing does not remove an active layer or notify the player");
        check_true(DKVideoSwitchFrameAtTime(next, next + frame, before, duration, 1) == DKVideoSwitchFinish,
                   "a presented layer landing completes on the first eligible callback");
        check_true(DKVideoSwitchFrameAtTime(before, next, before, duration, 0) == DKVideoSwitchWriteOffset,
                   "missing layer submits the final real offset before settlement");
        check_true(DKVideoSwitchFrameAtTime(before, next, next, duration, 0) == DKVideoSwitchWaitForDisplay,
                   "repeated tick cannot finish early or submit the same endpoint twice");
        check_true(DKVideoSwitchFrameAtTime(next, next + frame, next, duration, 0) == DKVideoSwitchFinish,
                   "table-only landing completes after its terminal frame");
    }
    const double delayed = duration + 0.065;
    check_true(DKVideoSwitchFrameAtTime(delayed, delayed + 0.008, 0.25, duration, 1) == DKVideoSwitchFinish,
               "a compositor that finished during a hitch needs no extra delay");
    check_true(DKVideoSwitchFrameAtTime(delayed, delayed + 0.008, 0.25, duration, 0) == DKVideoSwitchWriteOffset,
               "an interrupted layer cannot skip the fallback offset on a late tick");
    check_true(DKVideoSwitchFrameAtTime(delayed + 0.004, delayed + 0.012, delayed + 0.008, duration, 0)
               == DKVideoSwitchWaitForDisplay, "a refresh-rate change cannot retire an unpresented table write");
    check_true(DKVideoSwitchFrameAtTime(0, 0.008, 0, 0, 0) == DKVideoSwitchFinish,
               "instant mode has no additional display wait");
}

static void test_smooth_cushioned_landing_and_straddle(void) {
    // 1. Exact RenderServer Bezier equivalence (x(u) === u, p'(1) == 0, p''(u) < 0 across [0, 1]):
    const double slopes[] = {
        DK_VIDEO_SWITCH_BASE_SLOPE,
        2.05,
        DK_VIDEO_SWITCH_MAX_SLOPE
    };
    for (size_t s = 0; s < sizeof(slopes) / sizeof(slopes[0]); s++) {
        double s0 = slopes[s];
        float c1x = 0, c1y = 0, c2x = 0, c2y = 0;
        DKVideoSwitchBezierControlPoints(s0, &c1x, &c1y, &c2x, &c2y);
        check_near(c1x, 1.0 / 3.0, 1e-6, "Bezier c1x == 1/3 gives exact x(u) === u identity");
        check_near(c2x, 2.0 / 3.0, 1e-6, "Bezier c2x == 2/3 gives exact x(u) === u identity");
        check_near(c2y, 1.0, 1e-6, "Bezier c2y == 1 gives p'(1) == 0 zero-jolt landing");

        check_near(DKVideoSwitchSmoothProgress(0.0, 0.45, s0), 0.0, 1e-12, "starts at 0");
        check_near(DKVideoSwitchSmoothProgress(0.45, 0.45, s0), 1.0, 1e-12, "lands exactly at 1");

        double prevP = 0.0;
        double prevStep = 1e9;
        const int N = 120;
        for (int i = 1; i <= N; i++) {
            double u = (double)i / (double)N;
            double p = DKVideoSwitchSmoothProgress(u * 0.45, 0.45, s0);
            double oneMinus = 1.0 - u;
            double bezY = 3.0 * oneMinus * oneMinus * u * (s0 / 3.0)
                        + 3.0 * oneMinus * u * u * 1.0
                        + u * u * u;
            check_near(p, bezY, 1e-12, "CPU polynomial matches GPU RenderServer Bezier identically");
            double step = p - prevP;
            check_true(step > 0.0, "progress is strictly monotonic increasing");
            check_true(step <= prevStep + 1e-12, "gesture glide decelerates monotonically with zero mid-way speedup");
            prevP = p;
            prevStep = step;
        }
        // Final 120Hz frame step at u -> 1 is cushioned (< 1/6 of linear step), eliminating sudden wall-stop jolt:
        check_true(prevStep < (1.0 / (double)N) * 0.16, "final frame touches bottom softly with zero sudden stop");
    }

    // 2. Slope resolver bounds gentle releases and fast flicks cleanly:
    check_near(DKVideoSwitchResolveInitialSlope(200.0, 800.0, 0.40, 0),
               DK_VIDEO_SWITCH_BASE_SLOPE, 1e-9, "gentle release uses monotonic ease-out base slope");
    check_near(DKVideoSwitchResolveInitialSlope(4200.0, 800.0, 0.40, 0),
               2.10, 1e-9, "fast flick matches finger velocity into glide");
    check_near(DKVideoSwitchResolveInitialSlope(9000.0, 800.0, 0.40, 0),
               DK_VIDEO_SWITCH_MAX_SLOPE, 1e-9, "extreme flick clamps below flat-tail limit");
    check_near(DKVideoSwitchResolveInitialSlope(0.0, 956.0, 0.45, 1),
               DK_VIDEO_SWITCH_PROGRAMMATIC_SLOPE, 1e-9, "programmatic switch eases in gently from rest");

    // 3. Fast consecutive swipe catching an in-flight transition mid-screen (straddling row 0 & row 1 at y=500..650):
    check_true(DKVideoSwitchResolveStraddlingRow(0, 8, 0.0, 956.0, 500.0, 620.0, 1800.0) == 1,
               "fast swipe while straddling rows 0 & 1 completes into row 1 instead of skipping to row 2");
    check_true(DKVideoSwitchResolveStraddlingRow(0, 8, 0.0, 956.0, 500.0, 620.0, 180.0) == 1,
               "gentle upward drag while past midpoint lands forward on row 1 instead of snapping back to row 0");
    check_true(DKVideoSwitchResolveStraddlingRow(0, 8, 0.0, 956.0, 500.0, 420.0, -700.0) == 0,
               "downward reversal flick while straddling rows 0 & 1 returns cleanly to row 0");

    // 4. RenderServer-owned glide throttles redundant main-thread setContentOffset writes by >80%
    // while guaranteeing midpoint crossing and final landing sync (and 100% per-frame fallback when layer anim is absent):
    const double startY = 0.0, destY = 956.0, pageH = 956.0, dur = 0.45;
    double modelY = startY;
    int liveLayerWrites = 0;
    int sawMidpointSync = 0;
    for (int f = 1; f <= 54; f++) {
        double elapsed = (double)f / 120.0;
        double prog = DKVideoSwitchSmoothProgress(elapsed, dur, DK_VIDEO_SWITCH_BASE_SLOPE);
        double nextY = (prog >= 1.0) ? destY : (startY + (destY - startY) * prog);
        if (DKVideoSwitchShouldSyncModelOffset(modelY, nextY, startY, destY, pageH, prog, 1, 3.0)) {
            if (modelY < 478.0 && nextY >= 478.0) sawMidpointSync = 1;
            modelY = nextY;
            liveLayerWrites++;
        }
    }
    check_true(sawMidpointSync == 1, "RenderServer milestone sync always updates across 50% row midpoint");
    check_true(liveLayerWrites >= 5 && liveLayerWrites <= 14,
               "RenderServer glide cuts 54 synchronous main-thread layout frames down to <=14 clean milestones");
    check_near(modelY, destY, 0.5, "terminal milestone converges cleanly onto destination");

    double fallbackY = startY;
    int fallbackWrites = 0;
    for (int f = 1; f <= 54; f++) {
        double elapsed = (double)f / 120.0;
        double prog = DKVideoSwitchSmoothProgress(elapsed, dur, DK_VIDEO_SWITCH_BASE_SLOPE);
        double nextY = (prog >= 1.0) ? destY : (startY + (destY - startY) * prog);
        if (DKVideoSwitchShouldSyncModelOffset(fallbackY, nextY, startY, destY, pageH, prog, 0, 3.0)) {
            fallbackY = nextY;
            fallbackWrites++;
        }
    }
    check_true(fallbackWrites >= 45, "without RenderServer layer animation, CPU fallback steps smoothly at 120Hz");
}

int main(void) {
    test_centisecond_range_and_001_resolution();
    test_linear_pace();
    test_missed_callbacks_and_regrab();
    test_last_frame_handoff();
    test_smooth_cushioned_landing_and_straddle();
    if (gFailures > 0) {
        fprintf(stderr, "video_switch_speed_math_test FAILED (%d/%d failed)\n", gFailures, gChecks);
        return 1;
    }
    printf("video_switch_speed_math_test PASSED (%d checks)\n", gChecks);
    return 0;
}
