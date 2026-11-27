#include "../src/Features/TabBar/DKSiriaiDockMotion.h"
#include <assert.h>
#include <stdio.h>

// The camera is a separate view. The anchor must track the midpoint of the complete group.
static void check_centered_dock(double screen, double capsule, double camera) {
    double gap = camera > 0.0 ? 8.0 : 0.0;
    double width = capsule + gap + camera;
    double left = (screen - width) / 2.0;
    double height = fmax(56.0, camera);
    double previous = width;
    for (int sample = 0; sample <= 100; sample++) {
        double p = sample / 100.0;
        DKSiriaiDockGeometry shape = DKSiriaiDockShape(width, height, height + 8.0, p);
        double groupLeft = left + shape.centerX - width * shape.sx / 2.0;
        double groupRight = groupLeft + (capsule + gap + camera) * shape.sx;
        assert(fabs((groupLeft + groupRight) / 2.0 - screen / 2.0) < 1e-9);
        assert(fabs(left + shape.lineX - screen / 2.0) < 1e-9);
        assert(shape.sx > 0.0 && shape.sy > 0.0);
        assert(width * shape.sx <= previous + 1e-9);
        assert(shape.lineY + shape.lineHeight / 2.0 <= height + 8.0 + 1e-9);
        previous = width * shape.sx;
    }
    DKSiriaiDockGeometry line = DKSiriaiDockShape(width, height, height + 8.0, 1.0);
    DKSiriaiDockGeometry fade = DKSiriaiDockShape(width, height, height + 8.0, 1.09);
    DKSiriaiDockGeometry hidden = DKSiriaiDockShape(width, height, height + 8.0, DKSiriaiHiddenProgress);
    assert(line.bodyAlpha == 0.0 && line.lineAlpha == 1.0);
    assert(fade.lineAlpha > 0.0 && fade.lineAlpha < 1.0 && hidden.lineAlpha == 0.0);
    assert(line.lineX == hidden.lineX && line.lineY == hidden.lineY && line.lineWidth == hidden.lineWidth);
}

int main(void) {
    check_centered_dock(375.0, 254.0, 52.0);
    check_centered_dock(440.0, 300.0, 76.0);
    check_centered_dock(440.0, 310.0, 0.0);
    puts("PASS centered Dock and line throughout drag and fade, with and without camera");
    return 0;
}
