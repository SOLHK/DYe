#include "../src/Features/TabBar/DKSiriaiDockMotion.h"
#include <assert.h>
#include <stdio.h>

// The camera is a separate view. The anchor must track the midpoint of the complete group.
static void check_centered_dock(double screen, double capsule, double capsuleHeight, double camera, double bottomLimit) {
    double gap = camera > 0.0 ? 8.0 : 0.0;
    double width = capsule + gap + camera;
    double left = (screen - width) / 2.0;
    double previous = width;
    double previousGlyph = 1.0;
    for (int sample = 0; sample <= 1000; sample++) {
        double p = sample / 1000.0;
        DKSiriaiDockGeometry shape = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, p);
        double groupLeft = left + shape.centerX - shape.width / 2.0;
        double groupRight = camera > 0.0 ? left + shape.cameraX + camera * shape.cameraScale / 2.0
                                         : groupLeft + shape.width;
        assert(fabs((groupLeft + groupRight) / 2.0 - screen / 2.0) < 1e-9);
        assert(shape.width > 0.0 && shape.height > 0.0 && shape.surfaceAlpha == 1.0);
        assert(shape.whiteAmount == 0.0);
        assert(groupRight - groupLeft <= previous + 1e-9);
        assert(shape.centerY + shape.height / 2.0 <= bottomLimit + 1e-9);
        assert(shape.cameraY + camera * shape.cameraScale / 2.0 <= bottomLimit + 1e-9);
        assert(shape.glyphScale >= 0.0 && shape.glyphScale <= previousGlyph + 1e-9);
        if (p >= 0.48) assert(shape.captionAmount == 0.0);
        previousGlyph = shape.glyphScale;
        previous = groupRight - groupLeft;
    }
    DKSiriaiDockGeometry line = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, 1.0);
    DKSiriaiDockGeometry tint = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, 1.08);
    DKSiriaiDockGeometry white = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, DKSiriaiWhiteProgress);
    DKSiriaiDockGeometry fade = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, 1.25);
    DKSiriaiDockGeometry hidden = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, DKSiriaiHiddenProgress);
    DKSiriaiDockGeometry almost = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, nextafter(1.0, 0.0));
    assert(almost.whiteAmount == 0.0 && almost.surfaceAlpha == 1.0);
    assert(line.contentAlpha == 0.0 && line.whiteAmount == 0.0 && line.surfaceAlpha == 1.0);
    assert(fabs(tint.whiteAmount - 0.5) < 1e-9 && tint.surfaceAlpha == 1.0);
    assert(white.whiteAmount == 1.0 && white.surfaceAlpha == 1.0);
    assert(fade.whiteAmount == 1.0 && hidden.whiteAmount == 1.0);
    assert(fabs(left + line.centerX - screen / 2.0) < 1e-9 && fabs(line.width - width * 0.141) < 1e-9);
    assert(fade.surfaceAlpha > 0.0 && fade.surfaceAlpha < 1.0 && hidden.surfaceAlpha == 0.0);
    assert(line.centerX == tint.centerX && line.centerY == tint.centerY && line.width == tint.width && line.height == tint.height);
    assert(line.centerX == hidden.centerX && line.centerY == hidden.centerY && line.width == hidden.width);

    double firstOpening = 1.0 - DKSiriaiGeometryProgress(0.99);
    assert(firstOpening > 0.0 && firstOpening < 0.005);
    assert(DKSiriaiGeometryProgress(0.01) > 0.0 && DKSiriaiGeometryProgress(0.01) < 0.007);
    // A shallow scrub spends nearly half the finger travel near the compact reference pose.
    DKSiriaiDockGeometry compact = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, 0.48);
    double rowRatio = (compact.width + (camera + gap) * compact.cameraScale) / width;
    assert(rowRatio > 0.79 && rowRatio < 0.82);
    assert(compact.height / capsuleHeight > 0.78 && compact.height / capsuleHeight < 0.82);
    assert(compact.glyphScale > 0.89 && compact.glyphScale < 0.93);
    assert(compact.captionAmount == 0.0 && compact.contentAlpha == 1.0);
    if (!camera) assert(fabs(compact.centerY - capsuleHeight * 0.5) < 2.5);

    // Pick up a full or partial tint without changing the first frame. The first
    // downward sample must grow the capsule while the carried tint retreats.
    for (int i = 0; i < 3; i++) {
        const double start = (double[]){1.08, DKSiriaiWhiteProgress, DKSiriaiHiddenProgress}[i];
        DKSiriaiDockGeometry initial = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, start);
        double material = DKSiriaiMaterialAfterTravel(start, 1.0, 1.0);
        DKSiriaiDockGeometry pickedUp = line;
        DKSiriaiSetDockMaterial(&pickedUp, material);
        assert(pickedUp.width == initial.width && pickedUp.whiteAmount == initial.whiteAmount);
        assert(pickedUp.surfaceAlpha == initial.surfaceAlpha);

        material = DKSiriaiMaterialAfterTravel(material, 1.0, 0.99);
        DKSiriaiDockGeometry reopening = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, 0.99);
        DKSiriaiSetDockMaterial(&reopening, material);
        assert(reopening.width > line.width);
        if (start <= DKSiriaiWhiteProgress) {
            assert(reopening.whiteAmount > 0.0 && reopening.whiteAmount < initial.whiteAmount);
        } else {
            assert(reopening.surfaceAlpha > 0.0);
        }

        // Reversing before the blend completes cannot add more white material.
        double reversing = DKSiriaiMaterialAfterTravel(material, 0.99, 1.0);
        assert(reversing <= material);
        DKSiriaiDockGeometry shrunkAgain = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, 1.0);
        DKSiriaiSetDockMaterial(&shrunkAgain, reversing);
        assert(shrunkAgain.width == line.width && shrunkAgain.whiteAmount <= reopening.whiteAmount);
        assert(DKSiriaiMaterialAfterTravel(reversing, 1.0, 0.90) == 1.0);
    }
}

static void check_follow(double hz) {
    double dt = 1.0 / hz;
    double shown = 0.0, velocity = 0.0;
    // A coalesced pan event can skip half the travel. Draw intermediate sizes until caught up.
    for (int i = 0; i < hz / 2; i++) {
        double next = DKFeedFollowStep(shown, 0.55, &velocity, dt);
        assert(next >= shown && next <= 0.55 && next - shown <= 6.0 * dt + 1e-9);
        if (!i) assert(next > 0.0 && next < 0.55);
        shown = next;
    }
    assert(shown == 0.55 && velocity == 0.0);
    shown = DKFeedFollowStep(shown, 1.0, &velocity, dt);
    assert(velocity > 0.0);
    // Reverse before reaching the old target. The very next refresh must already move back.
    double back = DKFeedFollowStep(shown, shown - 0.01, &velocity, dt);
    assert(back < shown && back > shown - 0.01 && velocity < 0.0);
    // A slow finger moving about half a stroke per second stays within two percent of travel.
    shown = velocity = 0.0;
    for (int i = 1; i <= hz; i++) {
        double target = 0.5 * i * dt;
        shown = DKFeedFollowStep(shown, target, &velocity, dt);
        assert(shown <= target && target - shown < 0.02);
    }
}

static void check_landing(double end, double hz) {
    const double direction = end == 1.0 ? 1.0 : -1.0;
    const double peakTime = 1.0 / 12.0;
    const double peak = end + direction * 0.04;
    const double dt = 1.0 / hz;
    for (int start = 0; start < 3; start++) {
        double from = end - direction * (double[]){0.12, 0.035, 0.0}[start];
        for (int v = 0; v < 4; v++) {
            double velocity = direction * (double[]){-1.0, 0.0, 0.6, 6.0}[v];
            assert(DKFeedLandingSample(from, end, velocity, 0.0) == from);
            assert(DKFeedLandingSample(from, end, velocity, peakTime) == peak);
            assert(DKFeedLandingSample(from, end, velocity, DKFeedLandingDuration) == end);
            // Before / after the single peak, including asymmetric 30 Hz sampling.
            double last = from, sampledPeak = 0.0;
            int returning = 0;
            for (int i = 1; i <= (int)ceil(DKFeedLandingDuration * hz); i++) {
                double sample = DKFeedLandingSample(from, end, velocity, i * dt);
                double outward = direction * (sample - end);
                assert(outward <= 0.04 + 1e-10 && direction * (sample - from) >= -1e-10);
                if (direction * (sample - last) < 0.0) returning = 1;
                if (returning) assert(direction * (sample - last) <= 1e-10);
                sampledPeak = fmax(sampledPeak, outward);
                last = sample;
            }
            assert(returning && sampledPeak > 0.035 && last == end);
            assert(fabs(DKFeedLandingSample(from, end, velocity, peakTime + 0.13) - end) < 0.002);
            // Interrupt at the actual displayed apex, then pull into the interval.
            double nextVelocity = 0.0;
            double next = DKFeedFollowStep(peak, end - direction * 0.01, &nextVelocity, dt);
            assert(direction * (next - peak) < 0.0 && direction * (nextVelocity) < 0.0);
            assert(direction * (next - end) > -0.01);
        }
    }
}

static void check_rebound_shape(double capsule, double camera, double bottomLimit) {
    double gap = camera > 0.0 ? 8.0 : 0.0;
    double width = capsule + gap + camera;
    for (int end = 0; end <= 1; end++) {
        DKSiriaiDockGeometry rest = DKSiriaiDockShape(capsule, 62.0, camera, gap, bottomLimit, end);
        DKSiriaiDockGeometry shape = rest;
        DKSiriaiApplyRebound(&shape, end == 1 ? 0.04 : -0.04, width, camera, bottomLimit);
        double left = shape.centerX - shape.width * 0.5;
        double right = camera > 0.0 ? shape.cameraX + camera * shape.cameraScale * 0.5 : left + shape.width;
        double restGroup = rest.width + (camera + gap) * rest.cameraScale;
        assert(fabs((left + right) * 0.5 - width * 0.5) < 1e-9);
        assert(fabs((right - left) / restGroup - (end == 1 ? 0.988 : 1.0076)) < 1e-9);
        assert(shape.glyphScale == rest.glyphScale && shape.captionAmount == rest.captionAmount);
        assert(shape.whiteAmount == 0.0 && shape.surfaceAlpha == 1.0 && shape.height > 0.0);
        assert(shape.centerY - shape.height * 0.5 >= -1e-9);
        assert(shape.centerY + shape.height * 0.5 <= bottomLimit + 1e-9);
        if (camera > 0.0) {
            double r = camera * shape.cameraScale * 0.5;
            assert(shape.cameraY - r >= -1e-9 && shape.cameraY + r <= bottomLimit + 1e-9);
            assert(shape.cameraX - r >= shape.centerX + shape.width * 0.5 - 1e-9);
        }
    }
}

int main(void) {
    check_centered_dock(440.0, 324.0, 62.0, 0.0, 83.0); // recorded R6 device
    check_centered_dock(375.0, 254.0, 62.0, 52.0, 80.0);
    check_centered_dock(440.0, 300.0, 56.0, 76.0, 83.0);
    check_follow(30.0);
    check_follow(60.0);
    check_follow(120.0);
    for (int end = 0; end <= 1; end++) {
        check_landing(end, 30.0);
        check_landing(end, 60.0);
        check_landing(end, 120.0);
    }
    check_rebound_shape(324.0, 0.0, 83.0);
    check_rebound_shape(254.0, 52.0, 80.0);
    check_rebound_shape(300.0, 76.0, 76.0);
    for (int slope = -3; slope <= 6; slope++) {
        double last = 0.0;
        for (int i = 0; i <= 120; i++) {
            double f = DKSiriaiSettleFraction(i / 120.0, slope);
            assert(f >= last - 1e-12 && f <= 1.0 + 1e-12);
            last = f;
        }
        assert(last == 1.0);
    }
    puts("PASS: 30/60/120 Hz following, one reversible rebound at both ends, centered glass and minimum-only whitening");
    return 0;
}
