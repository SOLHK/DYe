#include <assert.h>
#include <math.h>
#include <stdio.h>

#include "../src/Features/Comment/DKCommentEmojiScrubMath.h"

static void test_nearest_index_and_hysteresis(void) {
    const double centers[8] = {25.0, 75.0, 125.0, 175.0, 225.0, 275.0, 325.0, 375.0};

    assert(DKCommentEmojiScrubNearestIndex(centers, 8, 20.0, -1, 0.10) == 0);
    assert(DKCommentEmojiScrubNearestIndex(centers, 8, 172.0, -1, 0.10) == 3);
    assert(DKCommentEmojiScrubNearestIndex(centers, 8, 999.0, -1, 0.10) == 7);

    // Midpoint between slot 1 (75) and slot 2 (125) is 100; deadband = 50 * 0.10 = 5.
    // Staying at 103 must hold slot 1 (no jitter), crossing 106 switches to slot 2.
    assert(DKCommentEmojiScrubNearestIndex(centers, 8, 103.0, 1, 0.10) == 1);
    assert(DKCommentEmojiScrubNearestIndex(centers, 8, 106.0, 1, 0.10) == 2);

    // Sliding back left from slot 2: 97 holds slot 2, 94 switches back to slot 1.
    assert(DKCommentEmojiScrubNearestIndex(centers, 8, 97.0, 2, 0.10) == 2);
    assert(DKCommentEmojiScrubNearestIndex(centers, 8, 94.0, 2, 0.10) == 1);

    // Fast jump across multiple icons switches immediately.
    assert(DKCommentEmojiScrubNearestIndex(centers, 8, 320.0, 1, 0.10) == 6);
}

static void test_pull_up_cancel_hysteresis(void) {
    // Inside bar -> active
    assert(!DKCommentEmojiScrubCancelUpdate(20.0, 44.0, false));
    // Slightly above top edge (-15) -> not cancelled yet
    assert(!DKCommentEmojiScrubCancelUpdate(-15.0, 44.0, false));
    // Crosses -22 -> enters cancel
    assert(DKCommentEmojiScrubCancelUpdate(-22.0, 44.0, false));
    assert(DKCommentEmojiScrubCancelUpdate(-40.0, 44.0, false));

    // Hysteresis while cancelled: returning to -15 stays cancelled, returning to -9 re-arms
    assert(DKCommentEmojiScrubCancelUpdate(-15.0, 44.0, true));
    assert(!DKCommentEmojiScrubCancelUpdate(-9.0, 44.0, true));

    // Far drag down onto keyboard also cancels and re-arms with hysteresis
    assert(!DKCommentEmojiScrubCancelUpdate(80.0, 44.0, false));
    assert(DKCommentEmojiScrubCancelUpdate(88.0, 44.0, false));
    assert(DKCommentEmojiScrubCancelUpdate(76.0, 44.0, true));
    assert(!DKCommentEmojiScrubCancelUpdate(70.0, 44.0, true));
}

static void test_pull_up_progress_and_rubber(void) {
    assert(fabs(DKCommentEmojiScrubPullUpProgress(12.0) - 0.0) < 1e-6);
    assert(fabs(DKCommentEmojiScrubPullUpProgress(4.0) - 0.0) < 1e-6);
    assert(DKCommentEmojiScrubPullUpProgress(-9.0) > 0.45 && DKCommentEmojiScrubPullUpProgress(-9.0) < 0.55);
    assert(fabs(DKCommentEmojiScrubPullUpProgress(-22.0) - 1.0) < 1e-6);
    assert(fabs(DKCommentEmojiScrubPullUpProgress(-80.0) - 1.0) < 1e-6);

    assert(fabs(DKCommentEmojiScrubPullUpRubberOffset(10.0) - 0.0) < 1e-6);
    double r1 = DKCommentEmojiScrubPullUpRubberOffset(-24.0);
    double r2 = DKCommentEmojiScrubPullUpRubberOffset(-120.0);
    assert(r1 < 0.0 && r2 < r1 && r2 > -34.0);
}

static void test_dock_wave_and_velocity(void) {
    double s0, y0, a0, s1, y1, a1, s3, y3, a3;
    DKCommentEmojiScrubWavePose(3, 3, false, 0.0, &s0, &y0, &a0);
    DKCommentEmojiScrubWavePose(4, 3, false, 0.0, &s1, &y1, &a1);
    DKCommentEmojiScrubWavePose(7, 3, false, 0.0, &s3, &y3, &a3);

    assert(s0 > s1 && s1 > 1.0 && s3 < 1.0);
    assert(y0 < y1 && y1 < 0.0 && fabs(y3) < 1e-6);
    assert(a0 > a1 && a1 > a3);

    // Cancelled state relaxes all icons and dims row uniformly
    double sc, yc, ac;
    DKCommentEmojiScrubWavePose(3, 3, true, 1.0, &sc, &yc, &ac);
    assert(fabs(sc - 1.0) < 1e-6 && fabs(yc) < 1e-6 && ac < 0.6);

    // Velocity kinematics
    double tiltL = 0.0, stretchL = 1.0, tiltR = 0.0, stretchR = 1.0;
    DKCommentEmojiScrubVelocityKinematics(-700.0, &tiltL, &stretchL);
    DKCommentEmojiScrubVelocityKinematics(1400.0, &tiltR, &stretchR);
    assert(tiltL < 0.0 && tiltR > 0.0 && fabs(tiltR - 0.16) < 1e-6);
    assert(stretchL > 1.0 && stretchR > stretchL && fabs(stretchR - 1.24) < 1e-6);
}

int main(void) {
    test_nearest_index_and_hysteresis();
    test_pull_up_cancel_hysteresis();
    test_pull_up_progress_and_rubber();
    test_dock_wave_and_velocity();
    printf("comment_emoji_scrub_math_test: ALL PASSED\n");
    return 0;
}
