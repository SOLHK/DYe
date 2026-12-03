#include <math.h>
#include <stdio.h>
#include <stdlib.h>

#include "../src/Features/Progress/DKProgressDockGeometry.h"
#include "../src/Features/TabBar/DKFeedDockPresentation.h"
#include "../src/Features/TabBar/DKDockMaterialGeometry.h"
#include "../src/Features/TabBar/DKSiriaiDockMotion.h"

static unsigned checks;

#define CHECK(condition) do { \
    checks++; \
    if (!(condition)) { \
        fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #condition); \
        exit(EXIT_FAILURE); \
    } \
} while (0)

typedef struct {
    const char *name;
    double width, capsuleWidth, capsuleHeight, camera, gap, scale, bottomLimit;
} DockFixture;

static const DockFixture fixtures[] = {
    {"small", 320, 222, 53, 42, 12, 0.86, 72},
    {"medium", 390, 254, 62, 62, 12, 1.00, 83},
    {"wide", 440, 304, 70, 80, 12, 1.13, 87},
    {"oversized camera", 430, 248, 49, 101, 12, 0.79, 103},
    {"no camera", 393, 280, 68, 0, 0, 1.10, 81},
};

static double group_width(DockFixture f) {
    return f.capsuleWidth + f.gap + f.camera;
}

static int equal(double lhs, double rhs) {
    return fabs(lhs - rhs) <= 1e-8;
}

static DKTikTokDockGeometry tiktok(DockFixture f, double progress, double tension) {
    return DKTikTokDockShape(f.capsuleWidth, f.capsuleHeight, f.capsuleWidth * 0.81,
                             f.camera, f.gap, f.scale, progress, tension);
}

static DKSiriaiLiquidGeometry siriai(DockFixture f, double progress, double material,
                                   double blend, double tension) {
    double clamped = fmax(0.0, fmin(1.0, progress));
    DKSiriaiLiquidGeometry shape = DKSiriaiLiquidShape(f.capsuleWidth, f.capsuleHeight, f.camera,
        f.gap, f.bottomLimit, clamped, material, blend, tension);
    DKSiriaiLiquidApplyRebound(&shape, progress - clamped, group_width(f), f.camera, f.bottomLimit);
    return shape;
}

static double progress_top(double dockTop) {
    // A video with no related column may still reserve space for its left and right text lanes.
    const double upper = fmax(819.25, 826.50);
    DKProgressDockGeometry withText = DKProgressDockSolve(861.2, 4.0, dockTop, upper, 0.0, 0.0);
    DKProgressDockGeometry trackOnly = DKProgressDockSolve(861.2, 4.0, dockTop, NAN, 0.0, 0.0);
    CHECK(withText.valid && withText.hasUpper);
    CHECK(trackOnly.valid && !trackOnly.hasUpper);
    CHECK(equal(dockTop - withText.progressBottom, DKProgressDockGap));
    CHECK(equal(withText.progressTop - withText.upperBottom, DKProgressDockGap));
    CHECK(equal(trackOnly.progressTop, withText.progressTop));
    return withText.progressTop;
}

static double check_tiktok_shape(DockFixture f, double progress, double tension) {
    DKTikTokDockGeometry s = tiktok(f, progress, tension);
    double left = s.capsuleCenterX - s.capsuleWidth * 0.5;
    double right = s.capsuleCenterX + s.capsuleWidth * 0.5;
    double top = s.capsuleCenterY - s.capsuleHeight * 0.5;
    CHECK(s.capsuleWidth > s.capsuleHeight && s.iconScale > 0.0 && s.captionScale > 0.0);
    CHECK(equal(s.cornerRadius, s.capsuleHeight * 0.5));
    if (f.camera > 0.0) {
        double radius = s.cameraDiameter * 0.5;
        CHECK(equal(s.cameraDiameter, f.camera * s.cameraScale));
        CHECK(s.cameraX - radius > right);
        CHECK(equal(s.cameraX - radius - right, s.gap));
        CHECK(equal(s.cameraY + radius, s.capsuleCenterY + s.capsuleHeight * 0.5));
        right = s.cameraX + radius;
        top = fmin(top, s.cameraY - radius);
    }
    CHECK(equal(left + right, group_width(f)));
    if (s.captionAlpha > 0.01) {
        double glyphY = s.iconScale * (s.iconOffsetY + 12.0);
        double captionTop = s.iconScale * (s.captionOffsetY - 6.0 * s.captionScale);
        double captionBaseline = (s.capsuleCenterY - f.capsuleHeight * 0.5) / f.scale
            + s.iconScale * (s.captionOffsetY + 3.5 * s.captionScale);
        CHECK(captionTop - glyphY > 0.4);
        CHECK(fabs(captionBaseline - 16.7) < 0.02);
    }
    if (progress >= 0.0 && progress <= 1.0) {
        double worldLeft = (f.width - group_width(f)) * 0.5 + left;
        double worldRight = (f.width - group_width(f)) * 0.5 + right;
        CHECK(worldLeft > 0.0 && worldRight < f.width);
    }
    return progress_top(873.0 + top);
}

static double check_siriai_shape(DockFixture f, double progress, double material,
                                 double blend, double tension) {
    DKSiriaiLiquidGeometry s = siriai(f, progress, material, blend, tension);
    double left = s.centerX - s.width * 0.5;
    double right = s.centerX + s.width * 0.5;
    double top = s.centerY - s.height * 0.5;
    CHECK(s.width > s.height && s.height > 0.0 && s.iconScale > 0.0 && s.captionScale > 0.0);
    CHECK(equal(s.cornerRadius, s.height * 0.5));
    CHECK(s.glassAlpha >= 0.0 && s.glassAlpha <= 1.0);
    CHECK(s.surfaceAlpha >= 0.0 && s.surfaceAlpha <= 1.0);
    CHECK(s.centerY + s.height * 0.5 <= f.bottomLimit + 1e-8);
    if (progress >= 0.0 && progress <= 1.0) {
        CHECK(equal(s.iconScale * s.captionOffsetY, 13.2));
        CHECK(s.iconScale * s.iconOffsetY >= -6.8 - 1e-9 && s.iconScale * s.iconOffsetY <= 1e-9);
        if (s.captionAlpha > 0.01) {
            double gap = s.iconScale * (s.captionOffsetY - 6.0 * s.captionScale - s.iconOffsetY - 12.0);
            CHECK(gap > 0.4);
        }
    }
    if (f.camera > 0.0) {
        double radius = f.camera * s.cameraScale * 0.5;
        CHECK(s.cameraX - radius >= right - 1e-8);
        CHECK(equal(s.cameraX - radius - right, s.gap));
        CHECK(s.cameraY + radius <= f.bottomLimit + 1e-8);
        CHECK(equal(s.cameraY + radius, s.centerY + s.height * 0.5));
        if (s.cameraAlpha < 0.05 || 2.0 * radius < 6.0) {
            CHECK(!DKFeedDockControlAcceptsTouch(s.cameraAlpha, 2.0 * radius));
        }
        right = s.cameraX + radius;
        top = fmin(top, s.cameraY - radius);
    }
    CHECK(equal(left + right, group_width(f)));
    return progress_top(873.0 + top);
}

typedef struct {
    double position, velocity, bias;
} MotionSample;

static MotionSample follow(MotionSample current, int siri, int following, double goal,
                          double speed, double dt) {
    DKFeedSpringConfig spring = siri ? DKSiriaiResolveSpringConfig(following, 0, speed, goal < current.position)
        : DKTikTokResolveSpringConfig(following, 0, speed);
    double beforeVelocity = current.velocity;
    current.position = DKFeedSpringStepConfigured(current.position, goal, &current.velocity, dt, spring);
    double meanVelocity = 0.5 * (current.velocity + beforeVelocity);
    current.bias = siri ? DKSiriaiTensionStep(current.bias, meanVelocity, dt)
        : DKTikTokStretchStep(current.bias, meanVelocity, dt);
    return current;
}

static void check_rapid_reverse_at_both_cadences(int siri) {
    const double goals[] = {0.68, 0.19, 0.79, 0.14, 1.0};
    const double speeds[] = {160, 1120, 1240, 980, 1150};
    MotionSample at60 = {0}, at120 = {0};
    unsigned settleCrossings = 0;
    for (size_t segment = 0; segment < sizeof(goals) / sizeof(goals[0]); segment++) {
        int following = segment < 4;
        if (!following) {
            if (siri) {
                DKSiriaiApplySwipeImpulse(at60.position, goals[segment], &at60.velocity, -speeds[segment]);
                DKSiriaiApplySwipeImpulse(at120.position, goals[segment], &at120.velocity, -speeds[segment]);
            } else {
                DKFeedApplySwipeImpulse(at60.position, goals[segment], &at60.velocity, -speeds[segment]);
                DKFeedApplySwipeImpulse(at120.position, goals[segment], &at120.velocity, -speeds[segment]);
            }
        }
        const int frames = following ? 9 : 90;
        for (int frame = 0; frame < frames; frame++) {
            MotionSample before = at60;
            at60 = follow(at60, siri, following, goals[segment], speeds[segment], 1.0 / 60.0);
            at120 = follow(at120, siri, following, goals[segment], speeds[segment], 1.0 / 120.0);
            at120 = follow(at120, siri, following, goals[segment], speeds[segment], 1.0 / 120.0);
            CHECK(fabs(at60.position - at120.position) < 0.035);
            CHECK(fabs(at60.bias - at120.bias) < 0.08);
            CHECK(fabs(at60.position - before.position) < 0.23);
            if (!following && (before.position - 1.0) * (at60.position - 1.0) < 0.0) settleCrossings++;
        }
    }
    CHECK(settleCrossings <= 1);
    CHECK(equal(at60.position, 1.0) && equal(at120.position, 1.0));
    CHECK(equal(at60.velocity, 0.0) && equal(at120.velocity, 0.0));
}

static void check_line_and_touch(void) {
    CHECK(!DKFeedDockControlAcceptsTouch(0, 62));
    CHECK(!DKFeedDockControlAcceptsTouch(0.049, 62));
    CHECK(!DKFeedDockControlAcceptsTouch(0.50, 5.99));
    CHECK(DKFeedDockControlAcceptsTouch(0.05, 6.0));
    CHECK(!DKFeedDockControlAcceptsTouch(NAN, 62) && !DKFeedDockControlAcceptsTouch(1.0, INFINITY));

    DKFeedDockLinePalette dark = DKFeedDockLinePaletteForPage(0, 0.5);
    DKFeedDockLinePalette light = DKFeedDockLinePaletteForPage(1, 0.5);
    CHECK(dark.fillWhite > 0.95 && dark.fillAlpha < 0.9 && dark.rimAlpha < 0.4);
    CHECK(light.fillWhite < 0.10 && light.fillAlpha > 0.6 && light.rimAlpha < 0.3);
    CHECK(equal(DKFeedDockLinePaletteForPage(1, NAN).rimAlpha, DKFeedDockLinePaletteForPage(1, 0).rimAlpha));
    CHECK(equal(DKFeedDockLinePaletteForPage(0, 5).rimAlpha, DKFeedDockLinePaletteForPage(0, 1).rimAlpha));

    double awake = DKSiriaiMaterialStep(1.28, 0.85, 0.83, 0.0, 0, 0, 1.0 / 120.0);
    CHECK(awake > DKSiriaiWhiteProgress && awake < 1.28);
    const double base = 0.82;
    CHECK(equal(DKSiriaiBreathOpacity(base, 2.2, 1, 0), base * 0.90));
    CHECK(equal(DKSiriaiBreathOpacity(base, 2.2, 0, 0), base));
    CHECK(equal(DKSiriaiBreathOpacity(base, 2.2, 1, 1), base));
    CHECK(DKSiriaiBreathEligible(1, 0, 0, 0, 0, 1.0, 0.0, 1.0, 1.0));
    CHECK(!DKSiriaiBreathEligible(1, 1, 0, 0, 0, 1.0, 0.0, 1.0, 1.0));
    CHECK(!DKSiriaiBreathEligible(1, 0, 1, 0, 0, 1.0, 0.0, 1.0, 1.0));
    CHECK(!DKSiriaiBreathEligible(1, 0, 0, 1, 0, 1.0, 0.0, 1.0, 1.0));
    CHECK(!DKSiriaiBreathEligible(1, 0, 0, 0, 1, 1.0, 0.0, 1.0, 1.0));
}

static void check_tiktok_endpoint_velocity(DockFixture f) {
    // The drag follows the same curve inside and outside its resting targets.
    // Check the incoming and outgoing first derivative of the physical shape.
    const double h = 1e-5;
    for (int end = 0; end <= 1; end++) {
        DKTikTokDockGeometry before = tiktok(f, end - h, 0.0);
        DKTikTokDockGeometry at = tiktok(f, end, 0.0);
        DKTikTokDockGeometry after = tiktok(f, end + h, 0.0);
        CHECK(fabs(before.capsuleWidth + after.capsuleWidth - 2.0 * at.capsuleWidth) / h < 0.10);
        CHECK(fabs(before.capsuleHeight + after.capsuleHeight - 2.0 * at.capsuleHeight) / h < 0.10);
        CHECK(fabs(before.cameraX + after.cameraX - 2.0 * at.cameraX) / h < 0.10);
        CHECK(fabs(before.gap + after.gap - 2.0 * at.gap) / h < 0.05);
    }
}

static void check_siriai_endpoint_velocity(DockFixture f) {
    // 8.3: Verify C1 first-derivative continuity across p=0 and p=1 for collapse (b=0), mid (b=0.5), expand (b=1),
    // cleanly distinguishing matched endpoint tangents from bottomLimit safety clamping.
    const double h = 1e-5;
    const double blends[] = {0.0, 0.5, 1.0};
    double groupHeight0 = fmax(f.capsuleHeight, f.camera);
    double thin = fmin(f.capsuleHeight, fmax(2.0, fmin(4.0, f.capsuleHeight * 0.037)));
    double endBottom = fmin(groupHeight0 * 1.14 + thin * 0.5, f.bottomLimit);
    int clampedAtEnd1 = (endBottom >= f.bottomLimit - 1e-6);

    for (size_t bi = 0; bi < sizeof(blends) / sizeof(blends[0]); bi++) {
        double b = blends[bi];
        for (int end = 0; end <= 1; end++) {
            DKSiriaiLiquidGeometry before = siriai(f, (double)end - h, 1.0, b, 0.0);
            DKSiriaiLiquidGeometry at = siriai(f, (double)end, 1.0, b, 0.0);
            DKSiriaiLiquidGeometry after = siriai(f, (double)end + h, 1.0, b, 0.0);
            CHECK(fabs(before.width + after.width - 2.0 * at.width) / h < 0.05);
            CHECK(fabs(before.height + after.height - 2.0 * at.height) / h < 0.05);
            CHECK(fabs(before.centerX + after.centerX - 2.0 * at.centerX) / h < 0.05);
            if (f.camera > 0.0) {
                CHECK(fabs(before.cameraScale + after.cameraScale - 2.0 * at.cameraScale) / h < 0.01);
                CHECK(fabs(before.cameraX + after.cameraX - 2.0 * at.cameraX) / h < 0.05);
            }
            if (!(end == 1 && clampedAtEnd1)) {
                CHECK(fabs(before.centerY + after.centerY - 2.0 * at.centerY) / h < 0.05);
            }
            CHECK(before.centerY + before.height * 0.5 <= f.bottomLimit + 1e-8);
            CHECK(after.centerY + after.height * 0.5 <= f.bottomLimit + 1e-8);
        }
    }

    // Real spring trajectory crossing both p=1 (collapse) and p=0 (expand): verify smooth step velocity across boundary.
    for (int expanding = 0; expanding <= 1; expanding++) {
        double x = expanding ? 1.0 : 0.0;
        double goal = expanding ? 0.0 : 1.0;
        double v = 0.0;
        double blend = expanding ? 1.0 : 0.0;
        DKSiriaiApplySwipeImpulse(x, goal, &v, expanding ? 1000.0 : -1000.0);
        DKFeedSpringConfig cfg = DKSiriaiResolveSpringConfig(0, 0, 1000.0, expanding);
        DKSiriaiLiquidGeometry prev = siriai(f, x, 1.0, blend, 0.0);
        int crossedBoundary = 0;
        for (int frame = 0; frame < 180; frame++) {
            double prevX = x;
            x = DKFeedSpringStepConfigured(x, goal, &v, 1.0 / 120.0, cfg);
            DKSiriaiLiquidGeometry cur = siriai(f, x, 1.0, blend, 0.0);
            if ((!expanding && prevX < 1.0 && x > 1.0) || (expanding && prevX > 0.0 && x < 0.0)) {
                crossedBoundary = 1;
                // Crossing the endpoint into overtravel must stay smooth without an abrupt width/height jump.
                CHECK(fabs(cur.width - prev.width) < 4.5);
                CHECK(fabs(cur.height - prev.height) < 2.5);
            }
            prev = cur;
        }
        CHECK(crossedBoundary == 1);
    }
}

static void check_breath_takeover_soft_pause_and_hysteresis(void) {
    // 8.1: SiriAI breath interruption continuous takeover (no upward jump, smooth return to 1.0, monotonic fade)
    double scaleAtTrough = DKSiriaiBreathTakeoverScale(0.84, 0.84 * 0.90);
    CHECK(fabs(scaleAtTrough - 0.90) < 1e-6);
    CHECK(fabs(DKSiriaiBreathTakeoverScale(0.0, 0.5) - 1.0) < 1e-9);
    CHECK(fabs(DKSiriaiBreathTakeoverScale(0.84, NAN) - 1.0) < 1e-9);
    double s = scaleAtTrough;
    for (int f = 0; f < 120; f++) {
        double next = DKSiriaiBreathTakeoverStep(s, 1.0 / 120.0);
        CHECK(next >= s - 1e-12 && next <= 1.0 + 1e-12);
        CHECK(next - s < 0.02);
        s = next;
    }
    CHECK(fabs(s - 1.0) < 1e-6);

    // 8.2: Gesture-idle soft pause predicate
    CHECK(DKFeedCanSoftPauseWhileFollowing(1, 1, 1, 1, 1, 0) == 1);
    CHECK(DKFeedCanSoftPauseWhileFollowing(0, 1, 1, 1, 1, 0) == 0);
    CHECK(DKFeedCanSoftPauseWhileFollowing(1, 0, 1, 1, 1, 0) == 0);
    CHECK(DKFeedCanSoftPauseWhileFollowing(1, 1, 0, 1, 1, 0) == 0);
    CHECK(DKFeedCanSoftPauseWhileFollowing(1, 1, 1, 0, 1, 0) == 0);
    CHECK(DKFeedCanSoftPauseWhileFollowing(1, 1, 1, 1, 0, 0) == 0);
    CHECK(DKFeedCanSoftPauseWhileFollowing(1, 1, 1, 1, 1, 1) == 0);

    // 8.5: Touch handoff hysteresis (no tiny-dot taps, no reverse-drag chatter across deadband)
    CHECK(!DKFeedDockControlAcceptsTouchWithHysteresis(0.08, 8.0, 1));   // exits well before unreadable dot
    CHECK(!DKFeedDockControlAcceptsTouchWithHysteresis(0.15, 24.0, 1));  // alpha below exit threshold
    CHECK(!DKFeedDockControlAcceptsTouchWithHysteresis(0.30, 17.5, 1));  // span below exit threshold
    CHECK(DKFeedDockControlAcceptsTouchWithHysteresis(0.18, 20.0, 1));   // stays interactive inside deadband
    CHECK(!DKFeedDockControlAcceptsTouchWithHysteresis(0.18, 20.0, 0));  // does NOT re-enter inside deadband
    CHECK(!DKFeedDockControlAcceptsTouchWithHysteresis(0.23, 25.0, 0));  // alpha below enter threshold
    CHECK(!DKFeedDockControlAcceptsTouchWithHysteresis(0.30, 21.0, 0));  // span below enter threshold
    CHECK(DKFeedDockControlAcceptsTouchWithHysteresis(0.24, 22.0, 0));   // clean re-entry
    CHECK(!DKFeedDockControlAcceptsTouchWithHysteresis(NAN, 30.0, 1));

    // 8.4: Variable frame rate + long-frame dt (1/30s) consistency for fast-swipe follow
    for (int siri = 0; siri <= 1; siri++) {
        DKFeedSpringConfig cfg = siri ? DKSiriaiResolveSpringConfig(1, 0, 1000.0, 0)
                                      : DKTikTokResolveSpringConfig(1, 0, 1000.0);
        double x30 = 0.0, v30 = 0.0, x120 = 0.0, v120 = 0.0;
        for (int step = 0; step < 15; step++) {
            double target = DKFeedContinuousDragTarget(0.0, -1, (step + 1) * 3.0);
            x30 = DKFeedSpringStepConfigured(x30, target, &v30, 1.0 / 30.0, cfg);
            for (int sub = 0; sub < 4; sub++) {
                x120 = DKFeedSpringStepConfigured(x120, target, &v120, 1.0 / 120.0, cfg);
            }
            CHECK(isfinite(x30) && isfinite(v30) && fabs(x30 - x120) < 0.06);
        }
    }
}

static void check_paths(DockFixture f) {
    check_tiktok_endpoint_velocity(f);
    check_siriai_endpoint_velocity(f);
    static const int steps = 1024;
    for (int direction = 0; direction <= 1; direction++) {
        double priorTikTok = 0.0;
        double priorSiri = 0.0;
        for (int i = 0; i <= steps; i++) {
            double travel = (double)i / steps;
            double progress = direction ? 1.0 - travel : travel;
            double tension = (direction ? -0.55 : 0.55) * sin(3.14159265358979323846 * travel);
            double material = 1.0 + (DKSiriaiWhiteProgress - 1.0) *
                (direction ? 1.0 - DKSiriaiSmoothstep(0.0, 0.29, travel)
                           : DKSiriaiSmoothstep(0.83, 1.0, travel));
            double t = check_tiktok_shape(f, progress, tension);
            double s = check_siriai_shape(f, progress, material, direction, tension);
            if (i > 0) {
                CHECK(fabs(t - priorTikTok) < 0.25);
                CHECK(fabs(s - priorSiri) < 0.40);
            }
            priorTikTok = t;
            priorSiri = s;
        }
    }
    for (int endpoint = 0; endpoint <= 1; endpoint++) {
        for (int i = 0; i <= 32; i++) {
            double progress = endpoint ? 1.0 + (double)i / 320.0 : -(double)i / 320.0;
            check_tiktok_shape(f, progress, 0.0);
            check_siriai_shape(f, progress, 1.0, endpoint, 0.0);
        }
    }

    DKSiriaiLiquidGeometry line = siriai(f, 1.0, DKSiriaiWhiteProgress, 0.0, 0.0);
    double anchor = check_siriai_shape(f, 1.0, DKSiriaiWhiteProgress, 0.0, 0.0);
    for (int i = 0; i <= 120; i++) {
        double mat = DKSiriaiWhiteProgress + (DKSiriaiHiddenProgress - DKSiriaiWhiteProgress) * (i / 120.0);
        DKSiriaiLiquidGeometry fading = siriai(f, 1.0, mat, 0.0, 0.0);
        CHECK(equal(line.centerX, fading.centerX) && equal(line.centerY, fading.centerY));
        CHECK(equal(line.width, fading.width) && equal(line.height, fading.height));
        CHECK(equal(anchor, check_siriai_shape(f, 1.0, mat, 0.0, 0.0)));
    }
    printf("%s width=%.0f camera=%.0f compactLine=%.2fx%.2f\n", f.name, f.width, f.camera, line.width, line.height);
}

static void check_tiktok_liquid_micro_and_rebound(void) {
    // 1. Exact C1 continuity across pull=0 and micro=0 (zero dead-flat start, zero kink)
    const double eps = 1e-6;
    double slopeUp = (DKTikTokMicroResponseFromPull(eps) - DKTikTokMicroResponseFromPull(0.0)) / eps;
    double slopeDown = (DKTikTokMicroResponseFromPull(0.0) - DKTikTokMicroResponseFromPull(-eps)) / eps;
    CHECK(slopeUp > 0.030 && slopeUp < 0.045);
    CHECK(fabs(slopeUp - slopeDown) < 1e-5);

    DKTikTokLiquidOptics op0 = DKTikTokEvaluateLiquidOptics(0.0, 0.0, 0.0, 1.0, 0, 0);
    CHECK(equal(op0.liftY, 0.0) && equal(op0.scaleX, 1.0) && equal(op0.scaleY, 1.0));
    CHECK(equal(op0.rimOpacity, 0.0) && equal(op0.shadowOpacity, 0.0));
    CHECK(equal(op0.iconFollowY, 0.0) && equal(op0.iconScaleDelta, 1.0));

    // Scenario A: Static subtle pull-up (2pt, 4pt, 8pt) -> immediate buoyant lift, vertical stretch, top sheen, lifted shadow, subtle icon follow
    DKTikTokLiquidOptics up2 = DKTikTokEvaluateLiquidOptics(DKTikTokMicroResponseFromPull(2.0), 0.0, 0.0, 1.0, 0, 0);
    DKTikTokLiquidOptics up4 = DKTikTokEvaluateLiquidOptics(DKTikTokMicroResponseFromPull(4.0), 0.0, 0.0, 1.0, 0, 0);
    DKTikTokLiquidOptics up8 = DKTikTokEvaluateLiquidOptics(DKTikTokMicroResponseFromPull(8.0), 0.0, 0.0, 1.0, 0, 0);
    DKTikTokLiquidOptics up40 = DKTikTokEvaluateLiquidOptics(DKTikTokMicroResponseFromPull(40.0), 0.0, 0.0, 1.0, 0, 0);
    CHECK(up2.liftY < -0.25 && up4.liftY < up2.liftY && up8.liftY < up4.liftY && up40.liftY < up8.liftY);
    CHECK(up40.liftY > -6.0); // bounded nonlinearly
    CHECK(up2.scaleY > 1.002 && up8.scaleY > up2.scaleY && up40.scaleY < 1.05);
    CHECK(up2.scaleX < 0.999 && up8.scaleX < up2.scaleX && up40.scaleX > 0.975);
    CHECK(up4.topEdgeSheen > up4.bottomEdgeSheen && up8.topEdgeSheen > up4.topEdgeSheen);
    CHECK(up2.rimOpacity > 0.05 && up8.rimOpacity > up2.rimOpacity && up40.rimOpacity <= 0.50);
    CHECK(up2.shadowOpacity > 0.01 && up8.shadowRadius > up2.shadowRadius && up8.shadowOffsetY > up2.shadowOffsetY);
    CHECK(up2.iconFollowY < -0.05 && up8.iconFollowY < up2.iconFollowY && up40.iconFollowY >= -1.15);

    // Scenario B: Static subtle pull-down (-2pt, -4pt, -8pt, -40pt) -> asymmetric compression, horizontal spread, bottom sheen, tightened shadow
    DKTikTokLiquidOptics dn2 = DKTikTokEvaluateLiquidOptics(DKTikTokMicroResponseFromPull(-2.0), 0.0, 0.0, 1.0, 0, 0);
    DKTikTokLiquidOptics dn4 = DKTikTokEvaluateLiquidOptics(DKTikTokMicroResponseFromPull(-4.0), 0.0, 0.0, 1.0, 0, 0);
    DKTikTokLiquidOptics dn8 = DKTikTokEvaluateLiquidOptics(DKTikTokMicroResponseFromPull(-8.0), 0.0, 0.0, 1.0, 0, 0);
    DKTikTokLiquidOptics dn40 = DKTikTokEvaluateLiquidOptics(DKTikTokMicroResponseFromPull(-40.0), 0.0, 0.0, 1.0, 0, 0);
    CHECK(dn2.liftY > 0.25 && dn4.liftY > dn2.liftY && dn8.liftY > dn4.liftY && dn40.liftY > dn8.liftY);
    // Genuine physical asymmetry: downward cushion is firmer than upward buoyant hover
    CHECK(fabs(dn40.liftY) < fabs(up40.liftY) - 1.5);
    CHECK(dn2.scaleY < 0.998 && dn8.scaleY < dn2.scaleY && dn40.scaleY > 0.945);
    CHECK(dn2.scaleX > 1.001 && dn8.scaleX > dn2.scaleX && dn40.scaleX < 1.035);
    CHECK(dn4.bottomEdgeSheen > dn4.topEdgeSheen && dn8.bottomEdgeSheen > dn4.bottomEdgeSheen);
    CHECK(dn8.shadowRadius < 7.0 && dn8.shadowOffsetY < 3.0);
    CHECK(dn2.iconFollowY > 0.05 && dn8.iconFollowY > dn2.iconFollowY && dn40.iconFollowY <= 1.00);

    // Scenario C: Continuous slow pull-up then slow pull-down across zero on all 5 fixtures
    for (size_t fi = 0; fi < sizeof(fixtures) / sizeof(fixtures[0]); fi++) {
        DockFixture f = fixtures[fi];
        DKTikTokDockGeometry prevG = {0};
        DKTikTokLiquidOptics prevO = {0};
        for (int s = -40; s <= 40; s++) {
            double pull = (double)s * 0.5;
            double m = DKTikTokMicroResponseFromPull(pull);
            DKTikTokLiquidOptics opt = {0};
            DKTikTokDockGeometry g = DKTikTokDockShapeLiquid(
                f.capsuleWidth, f.capsuleHeight, f.capsuleWidth * 0.81, f.camera, f.gap,
                f.scale, f.bottomLimit, 0.0, 0.0, m, 0.0, 0, 0, &opt);
            double left = g.capsuleCenterX - g.capsuleWidth * 0.5;
            double right = f.camera > 0.0
                ? (g.cameraX + g.cameraDiameter * 0.5)
                : (g.capsuleCenterX + g.capsuleWidth * 0.5);
            CHECK(equal(left + right, group_width(f)));
            CHECK(g.capsuleCenterY + g.capsuleHeight * 0.5 <= f.bottomLimit + 1e-8);
            if (f.camera > 0.0) {
                CHECK(equal(g.cameraDiameter, f.camera * g.cameraScale));
                CHECK(equal(g.cameraY + g.cameraDiameter * 0.5, g.capsuleCenterY + g.capsuleHeight * 0.5));
                CHECK(g.cameraY + g.cameraDiameter * 0.5 <= f.bottomLimit + 1e-8);
            }
            if (g.captionAlpha > 0.01) {
                double glyphY = g.iconScale * (g.iconOffsetY + 12.0);
                double captionTop = g.iconScale * (g.captionOffsetY - 6.0 * g.captionScale);
                CHECK(captionTop - glyphY > 0.35);
            }
            if (s > -40) {
                CHECK(fabs(g.capsuleWidth - prevG.capsuleWidth) < 0.8);
                CHECK(fabs(g.capsuleHeight - prevG.capsuleHeight) < 0.6);
                CHECK(fabs(g.capsuleCenterY - prevG.capsuleCenterY) < 0.5);
                CHECK(fabs(opt.rimOpacity - prevO.rimOpacity) < 0.08);
                CHECK(fabs(opt.shadowOpacity - prevO.shadowOpacity) < 0.03);
            }
            prevG = g;
            prevO = opt;
        }

        // Scenario G & H: Distinct expand vs collapse choreography with identical endpoints
        DKTikTokDockGeometry col0 = DKTikTokDockShapeLiquid(f.capsuleWidth, f.capsuleHeight, f.capsuleWidth * 0.81,
            f.camera, f.gap, f.scale, f.bottomLimit, 0.0, 0.0, 0.0, 0.0, 0, 0, NULL);
        DKTikTokDockGeometry exp0 = DKTikTokDockShapeLiquid(f.capsuleWidth, f.capsuleHeight, f.capsuleWidth * 0.81,
            f.camera, f.gap, f.scale, f.bottomLimit, 0.0, 0.0, 0.0, 1.0, 0, 0, NULL);
        DKTikTokDockGeometry col1 = DKTikTokDockShapeLiquid(f.capsuleWidth, f.capsuleHeight, f.capsuleWidth * 0.81,
            f.camera, f.gap, f.scale, f.bottomLimit, 1.0, 0.0, 0.0, 0.0, 0, 0, NULL);
        DKTikTokDockGeometry exp1 = DKTikTokDockShapeLiquid(f.capsuleWidth, f.capsuleHeight, f.capsuleWidth * 0.81,
            f.camera, f.gap, f.scale, f.bottomLimit, 1.0, 0.0, 0.0, 1.0, 0, 0, NULL);
        CHECK(equal(col0.capsuleWidth, exp0.capsuleWidth) && equal(col0.capsuleHeight, exp0.capsuleHeight));
        CHECK(equal(col1.capsuleWidth, exp1.capsuleWidth) && equal(col1.capsuleHeight, exp1.capsuleHeight));
        DKTikTokDockGeometry colMid = DKTikTokDockShapeLiquid(f.capsuleWidth, f.capsuleHeight, f.capsuleWidth * 0.81,
            f.camera, f.gap, f.scale, f.bottomLimit, 0.5, 0.0, 0.0, 0.0, 0, 0, NULL);
        DKTikTokDockGeometry expMid = DKTikTokDockShapeLiquid(f.capsuleWidth, f.capsuleHeight, f.capsuleWidth * 0.81,
            f.camera, f.gap, f.scale, f.bottomLimit, 0.5, 0.0, 0.0, 1.0, 0, 0, NULL);
        CHECK(expMid.capsuleWidth > colMid.capsuleWidth + 1.5);
    }

    // Scenario D & E: 3-regime release inertia (low / medium / high speed) in both up & down directions at 60Hz & 120Hz
    const double speeds[3] = {90.0, 420.0, 1200.0};
    for (int dir = -1; dir <= 1; dir += 2) {
        double peaks[3] = {0.0, 0.0, 0.0};
        for (int si = 0; si < 3; si++) {
            double startM = dir * 0.45;
            double m60 = startM, v60 = 0.0;
            double m120 = startM, v120 = 0.0;
            int cross60 = 0, cross120 = 0;
            double panVelY = (dir > 0) ? -speeds[si] : speeds[si];
            DKTikTokApplyMicroReleaseImpulse(m60, &v60, panVelY, si < 2 ? 1 : 0);
            DKTikTokApplyMicroReleaseImpulse(m120, &v120, panVelY, si < 2 ? 1 : 0);
            int signChanges60 = 0;
            for (int f = 0; f < 120; f++) {
                double prev60 = m60;
                m60 = DKTikTokMicroSpringStep(m60, 0.0, &v60, &cross60, 1.0 / 60.0, 0, speeds[si]);
                for (int sub = 0; sub < 2; sub++) {
                    m120 = DKTikTokMicroSpringStep(m120, 0.0, &v120, &cross120, 1.0 / 120.0, 0, speeds[si]);
                }
                if (prev60 * m60 < 0.0) signChanges60++;
                double overshoot = -dir * m60;
                if (overshoot > peaks[si]) peaks[si] = overshoot;
                CHECK(fabs(m60 - m120) < 0.025);
            }
            CHECK(signChanges60 <= 1); // ZERO secondary bounce!
            CHECK(equal(m60, 0.0) && equal(m120, 0.0));
            CHECK(equal(v60, 0.0) && equal(v120, 0.0));
        }
        CHECK(peaks[0] < 0.015);       // Low speed: ultra-soft settle
        CHECK(peaks[2] < 0.14);        // High speed: mass-weighted single overshoot, NOT rubber-band bounce
    }

    // Scenario F: Rapid reversal & zero-debt tracker response after large stroke
    DKTikTokMicroTracker tracker;
    DKTikTokMicroTrackerReset(&tracker);
    double pLarge = DKTikTokMicroTrackerStep(&tracker, -120.0);
    CHECK(equal(pLarge, 42.0));
    // Reversing down by 16pt immediately releases from 42pt -> 26pt on frame 1 (no stale -120pt debt!)
    double pRev1 = DKTikTokMicroTrackerStep(&tracker, -104.0);
    CHECK(equal(pRev1, 26.0));
    double pRev2 = DKTikTokMicroTrackerStep(&tracker, -68.0);
    CHECK(equal(pRev2, -10.0));

    // Direct Dock vertical pan discriminator: accepts vertical pulls, strictly ignores horizontal selection scrubbing
    CHECK(DKTikTokDirectPanShouldEngage(0.4, -2.0) == 1);
    CHECK(DKTikTokDirectPanShouldEngage(0.4, 2.0) == 1);
    CHECK(DKTikTokDirectPanShouldEngage(12.0, -3.0) == 0);
    CHECK(DKTikTokDirectPanShouldEngage(-24.0, 4.0) == 0);
    CHECK(DKTikTokDirectPanShouldEngage(0.0, 0.8) && !DKFeedDirectPanClaimsTouch(0.0, 0.8));
    CHECK(!DKTikTokDirectPanShouldEngage(0, 0) && !DKTikTokDirectPanShouldEngage(0.01, 0.07));

    // ReduceMotion guarantee: exact zero micro deformation, zero rim, zero dynamic shadow
    DKTikTokLiquidOptics rmOpt = {0};
    DKTikTokDockGeometry rmG = DKTikTokDockShapeLiquid(254.0, 62.0, 206.7, 62.0, 12.0, 1.0, 83.0,
        0.0, 0.5, 0.8, 0.5, 0, 1, &rmOpt);
    CHECK(equal(rmG.capsuleWidth, 254.0) && equal(rmG.capsuleHeight, 62.0));
    CHECK(equal(rmOpt.rimOpacity, 0.0) && equal(rmOpt.shadowOpacity, 0.0) && equal(rmOpt.liftY, 0.0));
}

static void check_anti_jitter_monotonicity_hysteresis_and_frame_timing(void) {
    // 1. TikTok 0%->100% full collapse & 100%->0% full expand: ZERO macro/micro seesaw, ZERO release snap-down!
    // Reproduces the exact beta11 real-device regression (dockTop reversed -1.5pt at 75%->100% and dropped +5.16pt on release).
    const double restW = 324.0, restH = 62.0, compactW = 262.4, cam = 0.0, gap = 0.0, baseScale = 1.0, bottomLimit = 83.0;
    for (int startedCompact = 0; startedCompact <= 1; startedCompact++) {
        DKFeedPanState pan;
        DKFeedPanReset(&pan, startedCompact, 0, startedCompact ? 1.0 : 0.0);
        DKTikTokMicroTracker tracker;
        DKTikTokMicroTrackerReset(&tracker);
        double shown = startedCompact ? 1.0 : 0.0;
        double vel = 0.0, stretch = 0.0, micro = 0.0, microVel = 0.0;
        int microCross = 0;
        double blend = startedCompact ? 1.0 : 0.0;
        int intent = startedCompact ? 1 : 0;
        const double dt = 1.0 / 120.0;
        double prevTop = 0.0;
        double topAtRelease = 0.0;
        for (int frame = 1; frame <= 60; frame++) {
            double y = startedCompact ? (frame * 1.4) : (-frame * 1.4);
            double velY = startedCompact ? 168.0 : -168.0;
            DKFeedPanDecision dec = DKFeedPanStep(&pan, 0.0, y, velY, -y, fmax(0.0, fmin(1.0, shown)), 0);
            double target = (dec.action == DKFeedPanActionUpdate) ? dec.tiktokDragTarget : shown;
            double pull = DKTikTokMicroTrackerStep(&tracker, y);
            double shown01 = fmax(0.0, fmin(1.0, shown));
            double target01 = fmax(0.0, fmin(1.0, target));
            double macroP = startedCompact ? fmin(shown01, target01) : fmax(shown01, target01);
            double microGoal = DKTikTokMicroTargetForDrag(pull, macroP, startedCompact);
            intent = DKFeedResolveExpandingIntent(1, startedCompact, target, shown, intent);
            double prevV = vel;
            DKFeedSpringConfig cfg = DKTikTokResolveSpringConfig(1, 0, fabs(velY));
            shown = DKFeedSpringStepConfigured(shown, target, &vel, dt, cfg);
            stretch = DKTikTokStretchStep(stretch, 0.5 * (prevV + vel), dt);
            micro = DKTikTokMicroSpringStep(micro, microGoal, &microVel, &microCross, dt, 1, fabs(velY));
            blend = DKTikTokDirectionBlendStep(blend, intent, dt);
            DKTikTokDockGeometry g = DKTikTokDockShapeLiquid(
                restW, restH, compactW, cam, gap, baseScale, bottomLimit,
                shown, stretch, micro, blend, 0, 0, NULL);
            double dockTop = 873.0 + (g.capsuleCenterY - g.capsuleHeight * 0.5);
            if (frame > 1) {
                CHECK(fabs(dockTop - prevTop) < 0.70);
                // Once past initial micro pickup (p >= 0.25 for collapse, p <= 0.75 for expand),
                // dockTop must advance cleanly frame-by-frame toward destination without reversing!
                if (!startedCompact && shown >= 0.25) {
                    CHECK(dockTop >= prevTop - 0.02);
                }
                if (startedCompact && shown <= 0.75) {
                    CHECK(dockTop <= prevTop + 0.08);
                }
            }
            prevTop = dockTop;
            topAtRelease = dockTop;
        }
        // At 100% collapse (or 0% expand) before release, micro has cleanly handed off to macro -> ZERO 5pt release snap!
        double settledGoal = startedCompact ? 0.0 : 1.0;
        DKTikTokDockGeometry settled = DKTikTokDockShapeLiquid(
            restW, restH, compactW, cam, gap, baseScale, bottomLimit,
            settledGoal, 0.0, 0.0, startedCompact ? 1.0 : 0.0, 0, 0, NULL);
        double settledTop = 873.0 + (settled.capsuleCenterY - settled.capsuleHeight * 0.5);
        CHECK(fabs(topAtRelease - settledTop) < 0.65);
        CHECK(fabs(micro) < 0.02);
    }

    // 2. Exact C1 continuity across pullPts=0 at BOTH expanded (0) and compact (1)
    const double eps = 1e-6;
    for (int sc = 0; sc <= 1; sc++) {
        double p = sc ? 0.82 : 0.18;
        double sUp = (DKTikTokMicroTargetForDrag(eps, p, sc) - DKTikTokMicroTargetForDrag(0.0, p, sc)) / eps;
        double sDn = (DKTikTokMicroTargetForDrag(0.0, p, sc) - DKTikTokMicroTargetForDrag(-eps, p, sc)) / eps;
        CHECK(sUp > 0.0 && fabs(sUp - sDn) < 1e-5);
    }

    // 3. Direction-intent hysteresis: small thumb jiggle (+/-0.012 progress) at mid-stroke (p=0.50)
    // NEVER flips expandBlend 0<->1 -> eliminates SiriAI +/-10pt width tremor and TikTok bloom chatter!
    for (int initialIntent = 0; initialIntent <= 1; initialIntent++) {
        int intent = initialIntent;
        double blend = initialIntent ? 1.0 : 0.0;
        double shown = 0.50;
        DKSiriaiLiquidGeometry baseSiri = DKSiriaiLiquidShape(254.0, 62.0, 62.0, 12.0, 83.0, shown, 1.0, blend, 0.0);
        for (int i = 0; i < 40; i++) {
            double jiggleGoal = shown + ((i % 2 == 0) ? 0.012 : -0.012);
            intent = DKFeedResolveExpandingIntent(1, 0, jiggleGoal, shown, intent);
            CHECK(intent == initialIntent);
            blend = DKSiriaiDirectionBlendStep(blend, intent, 1.0 / 120.0);
            DKSiriaiLiquidGeometry curSiri = DKSiriaiLiquidShape(254.0, 62.0, 62.0, 12.0, 83.0, shown, 1.0, blend, 0.0);
            CHECK(fabs(curSiri.width - baseSiri.width) < 1e-9);
        }
        // Genuine reversal exceeding hysteresis (> 0.018) immediately switches intent cleanly
        double reverseGoal = initialIntent ? (shown + 0.03) : (shown - 0.03);
        int switched = DKFeedResolveExpandingIntent(1, 0, reverseGoal, shown, intent);
        CHECK(switched == !initialIntent);
    }

    // 4. ProMotion mixed-cadence dt sanitization (60Hz <-> 80Hz <-> 120Hz, targetTimestamp step-back, 50ms hitch, soft-pause wakeup)
    double lastFrame = 0.0;
    // Wakeup from soft-pause: uses (target - timestamp) = 1/120s
    double dt0 = DKFeedSanitizeFrameDelta(10.008333, 10.000000, &lastFrame);
    CHECK(fabs(dt0 - (1.0 / 120.0)) < 1e-5 && fabs(lastFrame - 10.008333) < 1e-6);
    // ProMotion 60Hz -> 120Hz step-up where targetTimestamp temporarily steps back by 4ms:
    // MUST stay positive, finite, bounded, and NEVER regress lastFrame backwards!
    double dtBack = DKFeedSanitizeFrameDelta(10.004000, 9.995667, &lastFrame);
    CHECK(dtBack >= (1.0 / 240.0) && dtBack <= (1.0 / 30.0));
    CHECK(fabs(lastFrame - 10.008333) < 1e-6);
    // Normal 60Hz frame (+16.67ms)
    double dt60 = DKFeedSanitizeFrameDelta(10.025000, 10.008333, &lastFrame);
    CHECK(fabs(dt60 - 0.016667) < 1e-4);
    // Video decode hitch (+75ms): clamped to 1/30s (never explodes velocity)
    double dtHitch = DKFeedSanitizeFrameDelta(10.100000, 10.083333, &lastFrame);
    CHECK(fabs(dtHitch - (1.0 / 30.0)) < 1e-6);
    // Non-finite input guard
    double dtNan = DKFeedSanitizeFrameDelta(NAN, NAN, &lastFrame);
    CHECK(isfinite(dtNan) && dtNan >= (1.0 / 240.0) && dtNan <= (1.0 / 30.0));
}

static void check_finger_tracking_and_outward_pull(void) {
    CHECK(DKTikTokDirectPanShouldEngage(0.0, 2.0) && !DKFeedDirectPanClaimsTouch(0.0, 2.0));
    CHECK(!DKFeedDirectPanClaimsTouch(0.0, 7.49));
    CHECK(DKFeedDirectPanClaimsTouch(0.0, -7.5) && DKFeedDirectPanClaimsTouch(1.0, 8.0));
    CHECK(!DKFeedDirectPanClaimsTouch(9.0, 8.0) && !DKFeedDirectPanClaimsTouch(18.0, 2.0));
    const int rates[] = {30, 60, 120};
    for (size_t r = 0; r < sizeof(rates) / sizeof(rates[0]); ++r) {
        double dt = 1.0 / rates[r], micro = 0.0, velocity = 0.0;
        int crossed = 0;
        for (int i = 0; i < 1000; ++i) {
            double goal = (i % 2 ? -1.0 : 1.0) * DKTikTokMicroResponseFromPull(4.0);
            double previous = micro;
            micro = DKTikTokMicroSpringStep(micro, goal, &velocity, &crossed, dt, 1, 420);
            CHECK((micro - previous) * (goal - previous) > 0.0);
            CHECK(fabs(goal - micro) < fabs(goal - previous));
            CHECK((goal - micro) * (goal - previous) >= 0.0);
        }
        DKTikTokApplyMicroReleaseImpulse(micro, &velocity, 0, 1);
        CHECK(fabs(velocity) <= 0.90);
        for (int i = 0; i < rates[r] * 2; ++i)
            micro = DKTikTokMicroSpringStep(micro, 0.0, &velocity, &crossed, dt, 0, 0);
        CHECK(micro == 0.0 && velocity == 0.0);
    }
    for (int compact = 0; compact <= 1; ++compact) {
        DKFeedPanState pan;
        DKFeedPanReset(&pan, compact, 0, compact);
        double sign = compact ? -1.0 : 1.0, last = compact;
        for (int i = 2; i <= 100; ++i) {
            double y = i * sign;
            DKFeedPanDecision dec = DKFeedPanStep(&pan, 0.0, y, sign * 60, 0.0, compact, 0);
            CHECK(dec.action == DKFeedPanActionUpdate);
            double target = DKSiriaiPanTarget(&pan, y, dec.dragTarget);
            CHECK((target - last) * sign < 0.0);
            CHECK(fabs(target - compact) <= (compact ? 0.025 : 0.040));
            last = target;
        }
        DKFeedPanDecision release = DKFeedPanStep(&pan, 0.0, 100 * sign, 0.0, 0.0, compact, 1);
        CHECK(release.action == DKFeedPanActionCancel && release.targetCompact == compact);
    }
}

static void check_rendered_material(void) {
    for (int siri = 0; siri <= 1; ++siri) {
        for (int direction = -1; direction <= 1; direction += 2) {
            DKDockMotion model;
            DKFeedPanState pan;
            DKDockMotionReset(&model, siri, 0);
            DKDockMotionBegin(&model, 0, 0, 0.32);
            DKFeedPanReset(&pan, 0, 0, 0);
            const double samples[] = {0.3, 0.8, 0.4, 0};
            for (int i = 0; i < 4; ++i) {
                double y = direction * samples[i];
                if (i < 3) CHECK(DKTikTokDirectPanShouldEngage(0.025, y));
                CHECK(!DKFeedDirectPanClaimsTouch(0.025, y));
                DKFeedPanDecision d = DKFeedPanStep(&pan, 0.025, y, 0, 0, model.frame.progress, 0);
                CHECK(d.action == DKFeedPanActionNone);
                double target = DKFeedDirectMacroTarget(&pan, d, siri);
                DKDockMotionInput(&model, target, y, 0, 0.32, (i + 1) / 120.0);
                DKDockFrame f = DKDockMotionStep(&model, 1.0 / 120.0);
                CHECK(f.progress == 0 && f.fingerY == y);
                if (i == 0) CHECK(f.shellY * direction > 0 && f.strain * direction < 0);
            }
            double before = model.frame.shellY;
            DKDockMotionRelease(&model, 0, 0, 1);
            CHECK(model.frame.shellY == before);
            for (int i = 0; i < 400 && !model.frame.settled; ++i) DKDockMotionStep(&model, 1.0 / 120.0);
            CHECK(model.frame.settled && model.frame.shellY == 0 && model.frame.progress == 0);
            CHECK(!DKTikTokDirectPanShouldEngage(0.8, 0.3) && !DKFeedDirectPanClaimsTouch(4.2, 0.8));
        }
    }
    for (unsigned i = 0; i < sizeof(fixtures) / sizeof(fixtures[0]); ++i) {
        DockFixture host = fixtures[i];
        for (int side = -10; side <= 10; ++side) {
            DKDockFrame a = {0}, b = {0};
            a.leftStrain = b.rightStrain = side / 10.0;
            a.centerStrain = b.centerStrain = side / 24.0;
            a.rightStrain = b.leftStrain = side / 48.0;
            DKDockGlassWarp left = DKDockGlassProject(a, host.capsuleWidth, host.capsuleHeight, host.scale);
            DKDockGlassWarp right = DKDockGlassProject(b, host.capsuleWidth, host.capsuleHeight, host.scale);
            for (int j = -4; j <= 4; ++j) {
                double x = host.capsuleWidth * j / 8.0;
                double l = (x + left.offsetX) / (1 + left.perspectiveX * x);
                double r = (-x + right.offsetX) / (1 - right.perspectiveX * x);
                CHECK(fabs(l + r) < 1e-9);
                CHECK(fabs(left.shearY * x - right.shearY * -x) < 1e-9);
                if (j == -4 || j == 4 || !side) CHECK(fabs(l - x) < 1e-9);
            }
            CHECK(fabs(left.scaleY - right.scaleY) < 1e-12);
            CHECK(fabs(left.offsetY - right.offsetY) < 1e-12);
            if (!side) CHECK(left.scaleY == 1 && left.offsetY == 0 && left.shearY == 0);
            DKDockGlassWarp whiteLine = DKDockGlassProject(a, host.capsuleWidth, 4, host.scale);
            CHECK(whiteLine.scaleY == 1 && whiteLine.perspectiveX == 0);
        }
    }
    for (int direction = -1; direction <= 1; ++direction) {
        double actual = DKDockClipContentLag(44, -20.9, 21.1, direction * 1.6);
        CHECK(-20.9 + actual >= -21.4 - 1e-12);
        CHECK(21.1 + actual <= 21.4 + 1e-12);
        if (!direction) CHECK(actual == 0);
    }
    DKDisplayedDock prev = {0.25, -1, 300, 62}, latest = {0.45, -3, 280, 58};
    DKDisplayedDock visible = DKDockReadPresentation(prev, latest, 290, 60);
    CHECK(fabs(visible.progress - 0.35) < 1e-12 && visible.shellY == -2);
    CHECK(DKDockReadPresentation(prev, latest, 500, 100).progress == prev.progress);
    CHECK(DKDockReadPresentation(prev, latest, NAN, NAN).progress == latest.progress);
    DKDockMotion interrupted = {0};
    DKDockMotionReset(&interrupted, 0, 0);
    DKDockMotionBegin(&interrupted, visible.progress, visible.shellY, 0.23);
    CHECK(interrupted.frame.progress == visible.progress && interrupted.frame.shellY == visible.shellY);

    // TikTok Max -> Min mid-collapse smoothness regression:
    // Top edge (capsuleCenterY - capsuleHeight/2) must never lurch backward upward in the middle segment,
    // and mid-stroke release velocity must stay continuous without sudden clamping.
    DockFixture std = fixtures[1];
    double prevTop = -1e9;
    for (int i = 0; i <= 100; ++i) {
        double p = i / 100.0;
        DKTikTokDockGeometry g = tiktok(std, p, 0.0);
        double top = g.capsuleCenterY - g.capsuleHeight * 0.5;
        if (i > 0) CHECK(top >= prevTop - 0.12);
        prevTop = top;
    }
    DKDockMotion midRel = {0};
    DKDockMotionReset(&midRel, 0, 0.0);
    DKDockMotionBegin(&midRel, 0.0, 0.0, 0.5);
    double tm = 0.0;
    for (int i = 1; i <= 8; ++i) {
        tm += 1.0 / 120.0;
        DKDockMotionInput(&midRel, fmin(1.0, i * 0.075), -i * 6.5, -780.0, 0.5, tm);
        DKDockMotionStep(&midRel, 1.0 / 120.0);
    }
    double preReleaseVel = midRel.progress.v;
    DKDockMotionRelease(&midRel, 1.0, -780.0, 0);
    CHECK(midRel.progress.v >= fmin(preReleaseVel, 6.0) - 0.1);
}

int main(void) {
    check_rendered_material();
    check_finger_tracking_and_outward_pull();
    for (size_t i = 0; i < sizeof(fixtures) / sizeof(fixtures[0]); i++) check_paths(fixtures[i]);
    check_rapid_reverse_at_both_cadences(0);
    check_rapid_reverse_at_both_cadences(1);
    check_line_and_touch();
    check_breath_takeover_soft_pause_and_hysteresis();
    check_tiktok_liquid_micro_and_rebound();
    check_anti_jitter_monotonicity_hysteresis_and_frame_timing();
    printf("PASS: %u Dock refinement sweep checks\n", checks);
    return EXIT_SUCCESS;
}
