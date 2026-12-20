#pragma once
#include <math.h>

static inline double DKSheetSide(double width) {
    return fmax(10., (width - 420.) * .5);
}
static inline double DKSheetRadius(double width, double height, double inset, double safe) {
    double radius = 34. + fmin(safe, 40.) * .25 + fmin(inset, 16.) * .25;
    return fmin(fmin(width, height) * .5, radius);
}
static inline double DKMenuRestY(double height, double panel, double safe, double top) {
    return fmax(top, height - panel - fmax(14., safe + 4.));
}
static inline double DKSheetBottom(double height, double safe) {
    return height - fmax(10., safe * .5);
}
static inline double DKShareSheetRestY(double height, double panelY, double panelH, double safeBottom, double safeTop) {
    double gap = fmax(10., safeBottom * .5);
    if (fabs((panelY + panelH) - height) <= 2.0 && panelH < height - safeTop - gap) {
        return fmax(safeTop + 8., panelY - gap);
    }
    return panelY;
}
// The field and the action stack may retain the full-screen coordinates
// independently of their already resized Swift container.
static inline double DKSheetFieldWidth(double width, double margin) {
    return fmax(0., width - 2. * margin);
}
static inline double DKSheetActionX(double width, double textInset, double actions) {
    return fmax(0., width - textInset - actions);
}
static inline double DKEditorLift(double middleBottom, double accessoryTop) {
    return middleBottom - accessoryTop + 14.;
}

// Continuous corners are slightly fuller than a circular quarter arc.
static inline int DKSheetHit(double x, double y, double w, double h, double r) {
    if (x < 0 || y < 0 || x > w || y > h) return 0;
    double dx = r - fmin(x, w - x), dy = r - fmin(y, h - y);
    return dx <= 0 || dy <= 0 || pow(dx/r, 2.4) + pow(dy/r, 2.4) <= 1.;
}
