#include <math.h>
#include <stdio.h>
#include <stdlib.h>

#include "../src/Features/Progress/DKProgressDockGeometry.h"
#include "../src/Features/TabBar/DKFeedDockPresentation.h"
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

static void check_paths(DockFixture f) {
    check_tiktok_endpoint_velocity(f);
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

int main(void) {
    for (size_t i = 0; i < sizeof(fixtures) / sizeof(fixtures[0]); i++) check_paths(fixtures[i]);
    check_rapid_reverse_at_both_cadences(0);
    check_rapid_reverse_at_both_cadences(1);
    check_line_and_touch();
    printf("PASS: %u Dock refinement sweep checks\n", checks);
    return EXIT_SUCCESS;
}
