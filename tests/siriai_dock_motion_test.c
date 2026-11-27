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
    double previousMapped = 0.0;
    for (int sample = 0; sample <= 1000; sample++) {
        double p = sample / 1000.0;
        double mapped = DKSiriaiGeometryProgress(p);
        if (sample > 0) {
            double slope = (mapped - previousMapped) * 1000.0;
            // Smooth single-piece Hermite: responsive at both ends, no mid-stroke lurch (> 1.4x).
            assert(slope > 0.24 && slope < 1.35);
        }
        previousMapped = mapped;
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
        if (p >= 0.42) assert(shape.captionAmount == 0.0);
        if (p >= 0.78) assert(shape.contentAlpha == 0.0);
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
    assert(fabs(left + line.centerX - screen / 2.0) < 1e-9 && fabs(line.width - width * DKSiriaiLineWidthRatio) < 1e-9);
    assert(fade.surfaceAlpha > 0.0 && fade.surfaceAlpha < 1.0 && hidden.surfaceAlpha == 0.0);
    assert(line.centerX == tint.centerX && line.centerY == tint.centerY && line.width == tint.width && line.height == tint.height);
    assert(line.centerX == hidden.centerX && line.centerY == hidden.centerY && line.width == hidden.width);

    // Pick up a full or partial tint without changing the first frame, and dissolve rapidly on opening.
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

        double reversing = DKSiriaiMaterialAfterTravel(material, 0.99, 1.0);
        assert(reversing <= material);
        assert(DKSiriaiMaterialAfterTravel(reversing, 1.0, 0.80) == 1.0);
    }
}

static void check_spring_invariance_and_single_rebound(int siriai) {
    const double rates[] = {30.0, 60.0, 120.0};
    for (int end = 0; end <= 1; end++) {
        double start = end == 1 ? 0.0 : 1.0;
        double direction = end == 1 ? 1.0 : -1.0;
        double refPeak = 0.0;
        for (int r = 0; r < 3; r++) {
            double hz = rates[r];
            double dt = 1.0 / hz;
            double x = start, v = 0.0;
            double peakOutward = 0.0;
            int crossedGoal = 0;
            int returning = 0;
            double prev = x;
            for (int step = 0; step < (int)(hz * 1.0); step++) {
                double next = DKFeedSpringStep(x, (double)end, &v, dt, siriai);
                double outward = direction * (next - (double)end);
                if (outward > 0.0) crossedGoal = 1;
                if (crossedGoal && direction * (next - prev) < -1e-12) returning = 1;
                if (returning) {
                    // Strictly monotonic return without any secondary crossing.
                    assert(direction * (next - prev) <= 1e-12);
                    assert(outward >= -1e-12);
                }
                if (outward > peakOutward) peakOutward = outward;
                prev = x = next;
            }
            assert(crossedGoal && returning);
            assert(x == (double)end && v == 0.0);
            // Natural ~3.3%-4.0% single overshoot matching Video 1 & Video 2.
            assert(peakOutward > 0.030 && peakOutward < 0.045);
            if (r == 0) refPeak = peakOutward;
            else assert(fabs(peakOutward - refPeak) < 0.002);
        }
    }
}

static void check_velocity_preserving_reversals(void) {
    // Rapid back-and-forth scrubbing (Video 2 pattern) must preserve velocity across reversals
    // without snapping or exploding.
    double x = 0.80, v = 0.0;
    const double dt = 1.0 / 120.0;
    // Start expanding toward 0.0 for 90ms
    for (int i = 0; i < 11; i++) x = DKFeedSpringStep(x, 0.0, &v, dt, 0);
    assert(x < 0.55 && v < -1.5);
    double vBeforeFlip = v;
    // Flip target to 1.0 mid-flight: first 120Hz frame decelerates smoothly rather than snapping v to 0
    double xNext = DKFeedSpringStep(x, 1.0, &v, dt, 0);
    assert(xNext < x); // Still rounding the turn smoothly!
    assert(v > vBeforeFlip && v < 0.0);
    // Within ~40ms it reverses cleanly toward 1.0
    for (int i = 0; i < 6; i++) xNext = DKFeedSpringStep(xNext, 1.0, &v, dt, 0);
    assert(v > 0.0);
    // And settles cleanly at 1.0
    for (int i = 0; i < 90; i++) xNext = DKFeedSpringStep(xNext, 1.0, &v, dt, 0);
    assert(xNext == 1.0 && v == 0.0);
}

static void check_pretension_and_impulse(void) {
    // Stationary noise inside deadzone causes zero movement.
    assert(DKFeedPreTensionTarget(0.0, 0.0) == 0.0);
    assert(DKFeedPreTensionTarget(0.0, -1.4) == 0.0);
    assert(DKFeedPreTensionTarget(1.0, 1.4) == 1.0);
    // Pulling in the already-satisfied direction does not push into overtravel.
    assert(DKFeedPreTensionTarget(0.0, 4.5) == 0.0);
    assert(DKFeedPreTensionTarget(1.0, -4.5) == 1.0);
    // Pulling toward opposite state produces smooth monotonic pre-tension <= DKFeedPreTensionMax.
    double prev = 0.0;
    for (int i = 16; i <= 60; i++) {
        double y = -0.1 * i;
        double t = DKFeedPreTensionTarget(0.0, y);
        assert(t >= prev && t <= DKFeedPreTensionMax + 1e-12);
        prev = t;
    }
    assert(fabs(prev - DKFeedPreTensionMax) < 1e-12);

    // Swipe impulse boosts launch from rest without clobbering opposing mid-air momentum.
    double v = 0.0;
    DKFeedApplySwipeImpulse(0.0, 1.0, &v, -1200.0);
    assert(v > 1.0 && v <= 2.8);
    double opposing = -3.0;
    DKFeedApplySwipeImpulse(0.2, 1.0, &opposing, -1500.0);
    assert(opposing == -3.0);
}

static void check_rebound_shape(double capsule, double camera, double bottomLimit) {
    double gap = camera > 0.0 ? 8.0 : 0.0;
    double width = capsule + gap + camera;
    for (int end = 0; end <= 1; end++) {
        DKSiriaiDockGeometry rest = DKSiriaiDockShape(capsule, 62.0, camera, gap, bottomLimit, end);
        DKSiriaiDockGeometry shape = rest;
        DKSiriaiApplyRebound(&shape, end == 1 ? 0.038 : -0.038, width, camera, bottomLimit);
        double left = shape.centerX - shape.width * 0.5;
        double right = camera > 0.0 ? shape.cameraX + camera * shape.cameraScale * 0.5 : left + shape.width;
        double restGroup = rest.width + (camera + gap) * rest.cameraScale;

        // C1 continuity across both endpoints.
        double outward = end == 1 ? 1e-6 : -1e-6;
        DKSiriaiDockGeometry inside = DKSiriaiDockShape(capsule, 62.0, camera, gap, bottomLimit, end - outward);
        DKSiriaiDockGeometry outside = rest;
        DKSiriaiApplyRebound(&outside, outward, width, camera, bottomLimit);
        double insideSpan = inside.width;
        double outsideSpan = outside.width;
        if (camera > 0.0) {
            insideSpan = inside.cameraX + camera * inside.cameraScale * 0.5 - (inside.centerX - inside.width * 0.5);
            outsideSpan = outside.cameraX + camera * outside.cameraScale * 0.5 - (outside.centerX - outside.width * 0.5);
        }
        double approachSlope = (restGroup - insideSpan) / outward;
        double reboundSlope = (outsideSpan - restGroup) / outward;
        assert(approachSlope < 0.0 && fabs(approachSlope - reboundSlope) < 0.01);
        assert(fabs((left + right) * 0.5 - width * 0.5) < 1e-9);
        // Lively visible Liquid Glass bloom at open (> 1.02x) and cushion at compact (< 0.96x).
        if (end == 0) assert((right - left) / restGroup > 1.020);
        else assert((right - left) / restGroup < 0.960);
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
    check_centered_dock(440.0, 324.0, 62.0, 0.0, 83.0);
    check_centered_dock(375.0, 254.0, 62.0, 52.0, 80.0);
    check_centered_dock(440.0, 300.0, 56.0, 76.0, 83.0);
    check_spring_invariance_and_single_rebound(0);
    check_spring_invariance_and_single_rebound(1);
    check_velocity_preserving_reversals();
    check_pretension_and_impulse();
    check_rebound_shape(324.0, 0.0, 83.0);
    check_rebound_shape(254.0, 52.0, 80.0);
    check_rebound_shape(300.0, 76.0, 76.0);
    puts("PASS: 30/60/120 Hz harmonic spring, velocity-preserving reversals, centered Siriai morph and liquid rebound");
    return 0;
}
