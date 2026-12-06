#ifndef DKDockMaterialGeometry_h
#define DKDockMaterialGeometry_h

#include "DKDockMotion.h"

// Coefficients mapped directly into the native platter's sublayerTransform.
// Existing fields kept in leading positions for full compatibility with existing tests.
typedef struct {
    double perspectiveX, offsetX, scaleY, shearY, offsetY;
    double scaleX, shearX;
} DKDockGlassWarp;

typedef struct { double progress, shellY, width, centerY; } DKDisplayedDock;
typedef struct { double progress, shellX, shellY, width, centerX, centerY; } DKDisplayedDock2D;

static inline DKDockGlassWarp DKDockGlassProject(DKDockFrame frame, double width, double height, double yScale) {
    DKDockGlassWarp warp = {0, 0, 1, 0, 0, 1, 0};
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

    // 水平弹性拉伸与边角微倾投影：仅在存在水平/边角形变时激活，静息时严格恒等 (scaleX=1, shearX=0)。
    double sxDelta = (frame.stretchX > 0.5 ? (frame.stretchX - 1.0) : 0.0) * visible;
    warp.scaleX = 1.0 + DKDockLimit(sxDelta, -0.06, 0.06);
    warp.shearX = visible * DKDockLimit(frame.tiltAngle * 0.65, -0.025, 0.025);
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

// Dual-axis presentation layer projection: recovers exact (progress, shellX, shellY)
// on mid-flight interruption so re-grabbing never teleports horizontally or vertically.
static inline DKDisplayedDock2D DKDockReadPresentation2D(DKDisplayedDock2D prev, DKDisplayedDock2D latest,
                                                         double shownWidth, double shownCenterX, double shownCenterY) {
    double dw = latest.width - prev.width;
    double dx = latest.centerX - prev.centerX;
    double dy = latest.centerY - prev.centerY;
    double span = dw * dw + dx * dx + dy * dy;
    if (span < 1e-6 || !isfinite(shownWidth) || !isfinite(shownCenterX) || !isfinite(shownCenterY)) return latest;
    double t = DKDockLimit(((shownWidth - prev.width) * dw + (shownCenterX - prev.centerX) * dx
                            + (shownCenterY - prev.centerY) * dy) / span, 0.0, 1.0);
    DKDisplayedDock2D shown = {
        prev.progress + t * (latest.progress - prev.progress),
        prev.shellX + t * (latest.shellX - prev.shellX),
        prev.shellY + t * (latest.shellY - prev.shellY),
        prev.width + t * dw,
        prev.centerX + t * dx,
        prev.centerY + t * dy
    };
    return shown;
}

#endif
