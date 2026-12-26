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
    if (fabs(actual - expected) > eps) {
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
    check_near(DKVideoSwitchEffectiveDuration(3.0, 430.0, 956.0), 3.0, 1e-9, "partial release uses selected duration");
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

static void test_release_and_programmatic_curves(void) {
    const double durations[] = { 0.01, 0.15, 0.30, 0.45, 0.50, 0.54, 1.00, 1.20, 2.50, 3.00 };
    const double releaseVels[] = { 0.0, 350.0, 1200.0, 2400.0, 4000.0, 6500.0 };

    for (size_t d = 0; d < sizeof(durations) / sizeof(durations[0]); d++) {
        double dur = durations[d];
        for (size_t v = 0; v < sizeof(releaseVels) / sizeof(releaseVels[0]); v++) {
            double s0 = DKVideoSwitchInitialNormalizedSlope(releaseVels[v], 820.0, dur, 1);
            check_near(s0 * 820.0 / dur, fmin(releaseVels[v], 2.5 * 820.0 / dur), 1e-7,
                       "initial velocity matches the release up to the monotone glide limit");
            check_near(DKVideoSwitchInterpolateProgress(0.0, s0, 0), 0.0, 1e-9, "starts at exact 0.0");
            check_near(DKVideoSwitchInterpolateProgress(1.0, s0, 0), 1.0, 1e-9, "lands at exact 1.0");

            float c1x = 0.0f, c1y = 0.0f, c2x = 0.0f, c2y = 0.0f;
            DKVideoSwitchBezierControlPoints(s0, 0, &c1x, &c1y, &c2x, &c2y);
            check_true(c1x >= 0.0f && c1x <= 1.0f && c1y >= 0.0f && c1y <= 1.0f
                       && c2x >= 0.0f && c2x <= 1.0f && c2y >= 0.0f && c2y <= 1.0f,
                       "CAMediaTimingFunction control points stay strictly inside [0, 1]");

            double prev = 0.0;
            double prevStep = 1e9;
            for (int step = 1; step <= 200; step++) {
                double u = (double)step / 200.0;
                double om = 1.0 - u;
                double p = DKVideoSwitchInterpolateProgress(u, s0, 0);
                double dp = p - prev;
                check_true(p > prev && p <= 1.0 + 1e-12, "strictly monotonic Hermite cubic without overshoot");
                if (s0 >= 1.5 || u >= 0.51)
                    check_true(dp <= prevStep + 1e-12, "fast flicks decelerate throughout, gentle lifts slow down by midpoint");
                // Verify exact identity with CoreAnimation cubic Bezier control points.
                double bx = 3.0 * om * om * u * (double)c1x + 3.0 * om * u * u * (double)c2x + u * u * u;
                double by = 3.0 * om * om * u * (double)c1y + 3.0 * om * u * u * (double)c2y + u * u * u;
                check_near(bx, u, 1e-6, "Hermite Bezier x(s) === s identically");
                check_near(by, p, 1e-6, "Hermite Bezier y(s) matches analytic progress identically");
                prevStep = dp;
                prev = p;
            }

            // Verify exact zero landing velocity (smooth deceleration into final rest).
            double p99 = DKVideoSwitchInterpolateProgress(0.99, s0, 0);
            check_true(p99 > 0.996 && p99 < 1.0, "gentle deceleration into final rest");
            double endSlope = (1.0 - DKVideoSwitchInterpolateProgress(1.0 - 1e-6, s0, 0)) / 1e-6;
            check_near(endSlope, 0.0, 1e-4, "landing velocity is exact zero");
        }
    }

    // Gentle lifts no longer launch at the same speed as a fast flick.
    double sSlow = DKVideoSwitchInitialNormalizedSlope(200.0, 820.0, 0.50, 1);
    double sMid = DKVideoSwitchInitialNormalizedSlope(1200.0, 820.0, 0.50, 1);
    double sFast = DKVideoSwitchInitialNormalizedSlope(4500.0, 820.0, 0.50, 1);
    check_true(sSlow > 0 && sSlow < sMid && sMid < sFast && sFast <= 2.50,
               "the release speed distinguishes light, medium and fast flicks");
    double held = DKVideoSwitchInitialNormalizedSlope(0, 820, 0.45, 1);
    check_near(held, 0.0, 1e-9, "hold then release starts from rest");
    check_near(DKVideoSwitchInitialNormalizedSlope(-800, 820, 0.45, 1), 0.0, 1e-9,
               "return to the same row does not inject the opposite flick velocity");
    check_true(820 * DKVideoSwitchInterpolateProgress(1.0 / (120 * 0.45), held, 0) < 1.0,
               "a stationary lift cannot jump tens of points on its first frame");

    // Verify continuity across every 0.01s duration step (0.05s..3.00s).
    double prevMid = DKVideoSwitchInterpolateProgress(0.5, DKVideoSwitchInitialNormalizedSlope(1500.0, 820.0, 0.05, 1), 0);
    for (int cs = 6; cs <= 300; cs++) {
        double dur = (double)cs * 0.01;
        double s = DKVideoSwitchInitialNormalizedSlope(1500.0, 820.0, dur, 1);
        double mid = DKVideoSwitchInterpolateProgress(0.5, s, 0);
        check_true(fabs(mid - prevMid) < 0.02, "no duration discontinuity across 0.05s..3.00s");
        prevMid = mid;
    }

    // Programmatic switches (isGestureRelease=0) stay symmetric smoothstep S-curve with exact Bezier parity.
    double progS0 = DKVideoSwitchInitialNormalizedSlope(0.0, 956.0, 0.54, 0);
    check_near(progS0, 0.0, 1e-9, "programmatic switch uses zero initial slope");
    check_near(DKVideoSwitchInterpolateProgress(0.50, progS0, 1), 0.50, 1e-9, "programmatic S-curve midpoint is 0.5");
    check_near(DKVideoSwitchInterpolateProgress(0.25, progS0, 1) + DKVideoSwitchInterpolateProgress(0.75, progS0, 1),
               1.0, 1e-9, "programmatic S-curve is strictly symmetric");
    float pc1x = 0.0f, pc1y = 0.0f, pc2x = 0.0f, pc2y = 0.0f;
    DKVideoSwitchBezierControlPoints(progS0, 1, &pc1x, &pc1y, &pc2x, &pc2y);
    check_near(pc1y, 0.0, 1e-6, "programmatic Bezier starts from zero slope");
    check_near(pc2y, 1.0, 1e-6, "programmatic Bezier lands at zero slope");

    // On slow 2.50s and 3.00s transitions, mid-time u=0.50 must still have substantial smooth travel remaining.
    double slowS0 = DKVideoSwitchInitialNormalizedSlope(1400.0, 860.0, 2.50, 1);
    double midP = DKVideoSwitchInterpolateProgress(0.50, slowS0, 0);
    check_true(midP > 0.65 && midP < 0.85, "slow 2.50s transition glides smoothly across mid-flight without stalling");
    double slow300 = DKVideoSwitchInitialNormalizedSlope(1400.0, 860.0, 3.00, 1);
    double midP300 = DKVideoSwitchInterpolateProgress(0.50, slow300, 0);
    check_true(midP300 > 0.65 && midP300 < 0.85, "slow 3.00s transition glides smoothly across mid-flight without stalling");

}

static void test_release_deadlines(void) {
    const double frame = 1.0 / 120.0;
    double delayed = DKVideoSwitchFirstWall(1.8 * frame, frame);
    check_near(DKVideoSwitchAdvanceElapsed(0, 0, delayed, frame, 0.45), 1.8 * frame, 1e-9,
               "preload cost within 2-frame VRR window is not discarded at first presentation");
    double stalled = DKVideoSwitchFirstWall(2.8 * frame, frame);
    check_near(DKVideoSwitchAdvanceElapsed(0, 0, stalled, frame, 0.45), 1.84 * frame, 1e-9,
               "larger >2-frame preload stall is smoothly amortized instead of jumping");
    check_near(DKVideoSwitchFirstWall(0, frame), 0.5 * frame, 1e-9, "imminent deadline starts moving");
    double late = DKVideoSwitchAdvanceElapsed(0.05, 0.05, 0.05 + 0.084, frame, 0.45);
    check_true(late > 0.05 + frame && late <= 0.05 + frame * 2.25,
               "84ms feed hitch does not produce an unbounded catch-up step");
    check_near(DKVideoSwitchAdvanceElapsed(0.039, 0.04, 0.04 + frame, frame, 0.45),
               0.04 + frame, 1e-9, "repay a subframe remainder on the next frame");
    for (int sign = -1; sign <= 1; sign += 2) {
        check_true(DKVideoSwitchAtDestination(sign * 0.15, 3), "subpixel tail settles now");
        check_true(!DKVideoSwitchAtDestination(sign * 0.2, 3), "visible movement is preserved");
        check_true(DKVideoSwitchAtDestination(sign * 0.2, 2), "screen scale determines cutoff");
    }
}

static void test_bidirectional_release_timing(void) {
    const double page = 956.0;
    for (int direction = -1; direction <= 1; direction += 2) {
        const double delta = direction * page * 0.75;
        const double duration = DKVideoSwitchReleaseDuration(0.54, delta, page);
        for (int speed = 0; speed <= 2400; speed += 600) {
            double slope = DKVideoSwitchInitialNormalizedSlope(speed * direction, delta, duration, 1);
            double startVelocity = DKVideoSwitchInterpolateProgress(1e-7, slope, 0) * delta / (duration * 1e-7);
            check_near(startVelocity, direction * speed, 0.05, "both directions inherit the actual release velocity");
            check_true(slope >= 0.0 && slope <= 2.50, "bidirectional release slope stays monotone");
        }
        double s = DKVideoSwitchInitialNormalizedSlope(2400 * direction, delta, duration, 1);
        for (int hz = 60; hz <= 120; hz += 60) {
            double frame = 1.0 / hz;
            double wall = 0, elapsed = 0, last = 0;
            for (int i = 0; i < hz && elapsed < duration; ++i) {
                double previousWall = wall;
                wall += i == 5 ? 0.03871 : frame;
                double next = DKVideoSwitchAdvanceElapsed(elapsed, previousWall, wall, frame, duration);
                if (i < 5) check_near(next, wall, 1e-10, "normal presentation cadence tracks wall time");
                double y = delta * DKVideoSwitchInterpolateProgress(next / duration, s, 0);
                check_true((y - last) * direction > 0, "no stalls or reverse steps during recovery");
                double peakSlope = fmax(s, 1.5);
                check_true(fabs(y - last) <= peakSlope * fabs(delta) / duration * frame * 2.5 + 1e-9,
                           "a late callback cannot jump an unbounded number of display frames at once");
                last = y;
                elapsed = next;
            }
            check_near(last, delta, 1e-9, "both directions reach the exact target");
            check_true(wall >= duration && wall < duration + frame, "isolated gap repaid by the selected finish time");
        }
    }
    // Single 60Hz VRR step on 120Hz cadence tracks presentation clock without 2:1 sawtooth judder.
    check_near(DKVideoSwitchAdvanceElapsed(0.0, 0.0, 1.0 / 60.0, 1.0 / 120.0, 0.54), 1.0 / 60.0, 1e-9,
               "60Hz VRR step follows presentation clock without half-step sawtooth");
    check_near(DKVideoSwitchAdvanceElapsed(0.0, 0.0, 0.03871, 1.0 / 120.0, 0.54), 1.60 / 120.0 + (0.03871 - 1.60 / 120.0) * 0.20, 1e-9,
               "severe >=3-frame stall bounds per-tick catchup smoothly");
    check_near(DKVideoSwitchAdvanceElapsed(0.05, 0.08, 0.08, 1.0 / 120.0, 0.54), 0.05, 1e-9,
               "duplicate presentation time does not advance");
    check_near(DKVideoSwitchAdvanceElapsed(0.05, 0.05, 1.0, 1.0 / 120.0, 0.54), 0.54, 1e-9,
               "suspension beyond the animation does not replay old frames");
}

static void test_repeated_late_callbacks(void) {
    double elapsed = 0.0, wall = 0.0, y = 0.0;
    const double frame = 1.0 / 120, duration = 3.0;
    for (int i = 1; i <= 360 && elapsed < duration; ++i) {
        double previousWall = wall;
        wall += i % 5 == 0 ? 0.03871 : frame;
        elapsed = DKVideoSwitchAdvanceElapsed(elapsed, previousWall, wall, frame, duration);
        double next = 956 * DKVideoSwitchInterpolateProgress(elapsed / duration, 2.0, 0);
        check_true(next > y && next - y <= 2.6 * frame * 956 * 2.0 / duration,
                   "repeated gaps do not trigger a late snap or a stall");
        y = next;
    }
    check_near(y, 956, 1e-9, "repeatedly delayed glide reaches the exact destination");
    check_true(wall < 3.12, "repeated gaps cannot accumulate unbounded extra duration");
}

int main(void) {
    test_centisecond_range_and_001_resolution();
    test_release_and_programmatic_curves();
    test_release_deadlines();
    test_bidirectional_release_timing();
    test_repeated_late_callbacks();
    if (gFailures > 0) {
        fprintf(stderr, "video_switch_speed_math_test FAILED (%d/%d failed)\n", gFailures, gChecks);
        return 1;
    }
    printf("video_switch_speed_math_test PASSED (%d checks)\n", gChecks);
    return 0;
}
