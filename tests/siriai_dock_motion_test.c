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
        if (p >= 0.2) assert(shape.captionAmount == 0.0);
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
    assert(DKSiriaiGeometryProgress(0.83) == 0.83);
    assert(DKSiriaiGeometryProgress(0.01) > 0.0 && DKSiriaiGeometryProgress(0.01) < 0.007);
    // At the reference video's compact size the icons are still readable and round.
    DKSiriaiDockGeometry compact = DKSiriaiDockShape(capsule, capsuleHeight, camera, gap, bottomLimit, 0.2);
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

int main(void) {
    check_centered_dock(440.0, 324.0, 62.0, 0.0, 83.0); // recorded R6 device
    check_centered_dock(375.0, 254.0, 62.0, 52.0, 80.0);
    check_centered_dock(440.0, 300.0, 56.0, 76.0, 83.0);
    for (int slope = -3; slope <= 6; slope++) {
        double last = 0.0;
        for (int i = 0; i <= 120; i++) {
            double f = DKSiriaiSettleFraction(i / 120.0, slope);
            assert(f >= last - 1e-12 && f <= 1.0 + 1e-12);
            last = f;
        }
        assert(last == 1.0);
    }
    puts("PASS: eased reversible geometry, gradual opening tint and minimum-only whitening");
    return 0;
}
