#ifndef DKDockMaterialGeometry_h
#define DKDockMaterialGeometry_h

#include "DKDockMotion.h"

// Coefficients mapped directly into the native platter's sublayerTransform.
typedef struct { double perspectiveX, offsetX, scaleY, shearY, offsetY; } DKDockGlassWarp;
typedef struct { double progress, shellY, width, centerY; } DKDisplayedDock;

static inline DKDockGlassWarp DKDockGlassProject(DKDockFrame frame, double width, double height, double yScale) {
    DKDockGlassWarp warp = {0, 0, 1, 0, 0};
    if (height <= 8 || width <= 1 || yScale <= 0.001) return warp;
    double visible = DKDockLimit((height - 8) / 18, 0, 1);
    double tl = DKDockEdgeOffset(frame, 0, 0), tr = DKDockEdgeOffset(frame, 1, 0);
    double bl = DKDockEdgeOffset(frame, 0, 1), br = DKDockEdgeOffset(frame, 1, 1);
    double tc = DKDockEdgeOffset(frame, 0.5, 0), bc = DKDockEdgeOffset(frame, 0.5, 1);
    double taper = DKDockLimit((bl - tl - br + tr) / (2 * height), -0.025, 0.025) * visible;
    // (x + offsetX)/(1 + perspectiveX*x) preserves both horizontal endpoints.
    warp.perspectiveX = 2 * taper / width;
    warp.offsetX = width * 0.5 * taper;
    warp.scaleY += visible * (bc - tc) / height;
    warp.shearY = visible * (tr + br - tl - bl) / (2 * width * yScale);
    warp.offsetY = visible * (tc + bc) / (2 * yScale);
    return warp;
}

// Margins use the currently rendered extents of both icon and caption in the
// button's local coordinates. Never correct or move the native layout at rest.
static inline double DKDockClipContentLag(double buttonHeight, double top, double bottom, double lag) {
    double half = fmax(0, buttonHeight / 2 - 0.6);
    return DKDockLimit(lag, fmin(0, -half - top), fmax(0, half - bottom));
}

// Interpolating along the last submitted segment recovers the displayed pose
// between commits. A stale Core Animation sample cannot project past either end.
static inline DKDisplayedDock DKDockReadPresentation(DKDisplayedDock prev, DKDisplayedDock latest,
                                                    double shownWidth, double shownCenterY) {
    double dw = latest.width - prev.width, dy = latest.centerY - prev.centerY;
    double span = dw * dw + dy * dy;
    if (span < 1e-6 || !isfinite(shownWidth) || !isfinite(shownCenterY)) return latest;
    double t = DKDockLimit(((shownWidth - prev.width) * dw + (shownCenterY - prev.centerY) * dy) / span, 0, 1);
    DKDisplayedDock shown = {prev.progress + t * (latest.progress - prev.progress),
                             prev.shellY + t * (latest.shellY - prev.shellY), prev.width + t * dw, prev.centerY + t * dy};
    return shown;
}

#endif
