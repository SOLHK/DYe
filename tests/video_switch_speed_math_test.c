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
    check_true(DKVideoSwitchReleaseRow(2, 8, 520, 610, 0, 956) == 3, "mid-row proposal lands on next row");
    check_true(DKVideoSwitchReleaseRow(2, 8, 110, 110, -800, 956) == 1, "reversed flick follows release velocity");
    check_true(DKVideoSwitchReleaseRow(2, 8, 30, 30, 0, 956) == 2, "short drag settles back");
    check_true(DKVideoSwitchReleaseRow(7, 8, 80, 1200, 600, 956) == 7, "last page stays in range");
    check_true(DKVideoSwitchReleaseRow(0, 8, -20, -430, -600, 956) == 0, "first page stays in range");
}

static void test_release_and_programmatic_curves(void) {
    const double durations[] = { 0.01, 0.18, 0.45, 0.54, 1.20, 2.50, 3.00 };
    const double releaseVels[] = { 0.0, 350.0, 1200.0, 2800.0, 6500.0 };

    for (size_t d = 0; d < sizeof(durations) / sizeof(durations[0]); d++) {
        double dur = durations[d];
        for (size_t v = 0; v < sizeof(releaseVels) / sizeof(releaseVels[0]); v++) {
            double s0 = DKVideoSwitchInitialNormalizedSlope(releaseVels[v], 820.0, dur, 1);
            check_near(DKVideoSwitchInterpolateProgress(0.0, s0, 0), 0.0, 1e-9, "starts at exact 0.0");
            check_near(DKVideoSwitchInterpolateProgress(1.0, s0, 0), 1.0, 1e-9, "lands at exact 1.0");

            double prev = 0.0;
            double prevStep = 1e9;
            for (int step = 1; step <= 200; step++) {
                double u = (double)step / 200.0;
                double p = DKVideoSwitchInterpolateProgress(u, s0, 0);
                double dp = p - prev;
                check_true(p >= prev - 1e-12 && p <= 1.0, "strictly monotonic ease-out curve without overshoot");
                check_true(dp <= prevStep + 1e-12, "strict ease-out deceleration from frame 1 with zero mid-air acceleration");
                prevStep = dp;
                prev = p;
            }

            // Verify smooth deceleration landing (tiny tail step near u=1, zero abrupt stop).
            double p99 = DKVideoSwitchInterpolateProgress(0.99, s0, 0);
            check_true(p99 > 0.996 && p99 < 1.0, "gentle deceleration into final rest");
        }
    }

    // Programmatic switches (isGestureRelease=0) stay symmetric S-curve with p(0.5) = 0.5.
    double progS0 = DKVideoSwitchInitialNormalizedSlope(0.0, 956.0, 0.54, 0);
    check_near(progS0, 0.0, 1e-9, "programmatic switch uses zero initial slope");
    check_near(DKVideoSwitchInterpolateProgress(0.50, progS0, 1), 0.50, 1e-9, "programmatic S-curve midpoint is 0.5");

    // On slow 2.50s transition, mid-time u=0.50 must still have substantial smooth travel remaining (not stalled).
    double slowS0 = DKVideoSwitchInitialNormalizedSlope(1400.0, 860.0, 2.50, 1);
    double midP = DKVideoSwitchInterpolateProgress(0.50, slowS0, 0);
    check_true(midP > 0.65 && midP < 0.85, "slow 2.50s transition glides smoothly across mid-flight without stalling");

    // Companion media depth scale vanishes cleanly at rest endpoints and arches gently mid-transition.
    check_near(DKVideoSwitchTransitionMediaScale(0.0, 956.0, 1.50), 1.0, 1e-9, "media scale 1.0 at viewport top");
    check_near(DKVideoSwitchTransitionMediaScale(956.0, 956.0, 1.50), 1.0, 1e-9, "media scale 1.0 at full page offset");
    check_near(DKVideoSwitchTransitionMediaScale(478.0, 956.0, 0.00), 1.0, 1e-9, "0.00s instant switch keeps scale 1.0");
    double midScale = DKVideoSwitchTransitionMediaScale(478.0, 956.0, 1.50);
    check_true(midScale > 0.950 && midScale < 0.970, "mid-transition depth scale provides clear fluid transition");
    double midScale054 = DKVideoSwitchTransitionMediaScale(478.0, 956.0, 0.54);
    check_true(midScale054 > 0.952 && midScale054 < 0.970, "0.54s mid-transition depth scale is clearly visible and smooth");
    double nearRest054 = DKVideoSwitchTransitionMediaScale(47.8, 956.0, 0.54);
    check_true(nearRest054 > 0.998 && nearRest054 < 1.0, "near-arrival scale settles smoothly with zero slope before landing");
}

static void test_bidirectional_release_timing(void) {
    const double page = 956.0;
    for (int direction = -1; direction <= 1; direction += 2) {
        const double delta = direction * page * 0.75;
        const double duration = DKVideoSwitchReleaseDuration(0.54, delta, page);
        double tNorm = duration / 0.75;
        double inv = 1.0 / (1.0 + tNorm * tNorm);
        double minSlope = 1.82 + 0.48 * inv;
        for (int speed = 0; speed <= 2400; speed += 600) {
            double slope = DKVideoSwitchInitialNormalizedSlope(speed * direction, delta, duration, 1);
            double startVelocity = DKVideoSwitchInterpolateProgress(1e-7, slope, 0) * delta / (duration * 1e-7);
            double expectedSpeed = fmax((double)speed, minSlope * fabs(delta) / duration);
            check_near(startVelocity, direction * expectedSpeed, 0.01, "release matches finger velocity or smooth ease-out launch floor");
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
                check_true(fabs(y - last) <= s * fabs(delta) / duration * frame * 2.5 + 1e-9,
                           "a late callback cannot jump an unbounded number of display frames at once");
                last = y;
                elapsed = next;
            }
            check_near(last, delta, 1e-9, "both directions reach the exact target");
            check_true(wall >= duration && wall < duration + frame, "isolated gap repaid by the selected finish time");
        }
    }
    // 1-2 missed VSyncs track wall time without 2:1 sawtooth judder (16.67ms VRR on 120Hz cadence).
    check_near(DKVideoSwitchAdvanceElapsed(0.0, 0.0, 1.0 / 60.0, 1.0 / 120.0, 0.54), 1.0 / 60.0, 1e-9,
               "60Hz VRR step follows presentation clock without half-step sawtooth");
    check_near(DKVideoSwitchAdvanceElapsed(0.0, 0.0, 0.03871, 1.0 / 120.0, 0.54), 2.25 / 120.0 + (0.03871 - 2.25 / 120.0) * 0.25, 1e-9,
               "severe >3-frame stall bounds per-tick catchup smoothly");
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
        check_true(next > y && next - y <= 3.5 * frame * 956 * 2.0 / duration,
                   "repeated gaps do not trigger a late snap or a stall");
        y = next;
    }
    check_near(y, 956, 1e-9, "repeatedly delayed glide reaches the exact destination");
    check_true(wall < 3.12, "repeated gaps cannot accumulate unbounded extra duration");
}

int main(void) {
    test_centisecond_range_and_001_resolution();
    test_release_and_programmatic_curves();
    test_bidirectional_release_timing();
    test_repeated_late_callbacks();
    if (gFailures > 0) {
        fprintf(stderr, "video_switch_speed_math_test FAILED (%d/%d failed)\n", gFailures, gChecks);
        return 1;
    }
    printf("video_switch_speed_math_test PASSED (%d checks)\n", gChecks);
    return 0;
}
