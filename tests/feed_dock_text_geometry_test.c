#include "../src/Features/Progress/DKFeedDockTextGeometry.h"
#include "../src/Features/Progress/DKProgressDockGeometry.h"
#include "../src/Features/TabBar/DKSiriaiDockMotion.h"

#include <stdio.h>
#include <stdlib.h>

static unsigned int checks;

static void expect(int condition, const char *message) {
    checks++;
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message);
        exit(EXIT_FAILURE);
    }
}

static int near(double actual, double expected) {
    return isfinite(actual) && fabs(actual - expected) < 1e-7;
}

static DKFeedDockTextRect shifted(DKFeedDockTextRect rect, double dy) {
    rect.minY += dy;
    rect.maxY += dy;
    return rect;
}

static void check_clearance(void) {
    DKFeedDockTextRect upper = {12.0, 765.0, 249.0, 820.0};
    DKFeedDockTextRect lower = {12.0, 810.0, 303.0, 829.0};
    expect(near(DKFeedDockTextClearance(upper, lower, 2.0), 12.0),
           "collection clears the last line of a tall description");
    expect(near(DKFeedDockTextClearance(shifted(upper, -12.0), lower, 2.0), 0.0),
           "sufficient native line spacing requires no additional movement");

    DKFeedDockTextRect trailing = {363.0, 810.0, 410.0, 829.0};
    DKFeedDockTextRect rightCount = {380.0, 797.0, 403.0, 816.0};
    expect(near(DKFeedDockTextClearance(rightCount, lower, 2.0), 0.0),
           "disjoint left and right columns never push one another");
    expect(near(DKFeedDockTextClearance(rightCount, trailing, 2.0), 8.0),
           "trailing next-episode text clears the overlapping right-side count");
    trailing.minX = 403.0;
    expect(near(DKFeedDockTextClearance(rightCount, trailing, 2.0), 0.0),
           "horizontal edges with zero shared width do not collide");

    DKFeedDockTextRect missing = {NAN, NAN, NAN, NAN};
    DKFeedDockTextRect empty = {15.0, 820.0, 15.0, 830.0};
    expect(near(DKFeedDockTextClearance(upper, missing, 2.0), 0.0), "missing lower row reserves no space");
    expect(near(DKFeedDockTextClearance(empty, lower, 2.0), 0.0), "empty upper row reserves no space");
    expect(near(DKFeedDockTextClearance(shifted(upper, -18.0), lower, 2.0), 0.0),
           "native gap larger than requested is preserved");
}

static double dock_top(int siriAI, double progress, double materialProgress) {
    if (siriAI) {
        DKSiriaiLiquidGeometry shape = DKSiriaiLiquidShape(324.0, 62.0, 0.0, 0.0, 83.0,
                                                            progress, materialProgress, 0.0, 0.0);
        return 873.0 + shape.centerY - shape.height * 0.5;
    }
    DKTikTokDockGeometry shape = DKTikTokDockShape(254.0, 62.0, 206.7, 62.0,
                                                  12.0, 1.0, progress, 0.0);
    return 873.0 + fmin(shape.capsuleCenterY - shape.capsuleHeight * 0.5,
                        shape.cameraY - shape.cameraDiameter * 0.5);
}

typedef struct {
    DKFeedDockTextRect left;
    DKFeedDockTextRect right;
    DKFeedDockTextRect collection;
    DKFeedDockTextRect nextEpisode;
} Fixture;

static Fixture fixture_at(Fixture native, int siriAI, double progress, double materialProgress) {
    double top = dock_top(siriAI, progress, materialProgress);
    double upperBottom = fmax(native.collection.maxY, native.nextEpisode.maxY);
    DKProgressDockGeometry spacing = DKProgressDockSolve(871.1, 4.0, top, upperBottom, 0.0, 0.0);
    expect(spacing.valid && near(top - spacing.progressBottom, DKProgressDockGap), "equal gap below the progress track");
    expect(near(spacing.progressTop - spacing.upperBottom, DKProgressDockGap), "equal gap above the progress track");
    double leftClearance = fmax(DKFeedDockTextClearance(native.left, native.collection, 2.0),
                                DKFeedDockTextClearance(native.left, native.nextEpisode, 2.0));
    double rightClearance = fmax(DKFeedDockTextClearance(native.right, native.collection, 2.0),
                                 DKFeedDockTextClearance(native.right, native.nextEpisode, 2.0));
    return (Fixture){
        shifted(native.left, -spacing.automaticRelatedLift - leftClearance),
        shifted(native.right, -spacing.automaticRelatedLift - rightClearance),
        shifted(native.collection, -spacing.automaticRelatedLift),
        shifted(native.nextEpisode, -spacing.automaticRelatedLift),
    };
}

static void expect_steady_rows(Fixture native, Fixture rendered) {
    expect(near(rendered.left.maxY - rendered.left.minY, native.left.maxY - native.left.minY),
           "left text height is independent of Dock state");
    expect(near(rendered.right.maxY - rendered.right.minY, native.right.maxY - native.right.minY),
           "right text height is independent of Dock state");
    expect(near(rendered.collection.maxY - rendered.collection.minY,
                native.collection.maxY - native.collection.minY), "collection text height stays native");
    expect(near(DKFeedDockTextClearance(rendered.left, rendered.collection, 2.0), 0.0),
           "collection and left content remain separated");
    expect(near(DKFeedDockTextClearance(rendered.right, rendered.nextEpisode, 2.0), 0.0),
           "next-episode action and right content remain separated");
}

static void check_samples(void) {
    const Fixture fixtures[] = {
        {{12.0, 742.0, 185.0, 824.0}, {376.0, 642.0, 410.0, 824.0},
         {12.0, 807.0, 213.0, 828.0}, {367.0, 808.0, 406.0, 827.0}},
        {{12.0, 691.0, 337.0, 838.0}, {376.0, 590.0, 410.0, 820.0},
         {12.0, 804.0, 329.0, 833.0}, {367.0, 804.0, 406.0, 833.0}},
    };
    for (int siriAI = 0; siriAI <= 1; siriAI++) {
        const char *name = siriAI ? "SiriAI" : "TikTok";
        for (size_t i = 0; i < sizeof(fixtures) / sizeof(fixtures[0]); i++) {
            Fixture native = fixtures[i];
            Fixture zero = fixture_at(native, siriAI, 0.0, 1.0);
            Fixture previous = zero;
            for (int sample = 0; sample <= 400; sample++) {
                double progress = sample / 400.0;
                Fixture current = fixture_at(native, siriAI, progress, 1.0);
                expect_steady_rows(native, current);
                expect(near(current.left.minY - zero.left.minY, current.right.minY - zero.right.minY),
                       "the same Dock sample translates both columns equally");
                expect(fabs(current.left.minY - previous.left.minY) < 2.0,
                       "consecutive geometry samples are continuous");
                if (sample % 100 == 0) {
                    printf("%s fixture=%zu progress=%.2f dockTop=%.3f left=[%.3f,%.3f] "
                           "right=[%.3f,%.3f] collection=[%.3f,%.3f]\n", name, i, progress,
                           dock_top(siriAI, progress, 1.0), current.left.minY, current.left.maxY,
                           current.right.minY, current.right.maxY,
                           current.collection.minY, current.collection.maxY);
                }
                previous = current;
            }
            for (int repeat = 0; repeat < 100; repeat++) {
                Fixture repeated = fixture_at(native, siriAI, 1.0, 1.0);
                expect(near(repeated.left.minY, previous.left.minY)
                       && near(repeated.right.minY, previous.right.minY),
                       "layout at the same progress never accumulates offset");
            }
            if (siriAI) {
                Fixture line = fixture_at(native, 1, 1.0, DKSiriaiWhiteProgress);
                Fixture hidden = fixture_at(native, 1, 1.0, DKSiriaiHiddenProgress);
                expect_steady_rows(native, hidden);
                expect(near(line.left.minY, hidden.left.minY) && near(line.right.minY, hidden.right.minY)
                       && near(line.collection.minY, hidden.collection.minY), "short-line fade never moves text");
            }
        }
    }
}

int main(void) {
    check_clearance();
    check_samples();
    printf("PASS: %u feed Dock text geometry checks\n", checks);
    return EXIT_SUCCESS;
}
