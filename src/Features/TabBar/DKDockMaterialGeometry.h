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

// 2D 仿射合成快路径（省略 m14 透视项）下的有符号横向微折射位移：
// 摒弃 1D 射影端点补偿项 +warp.offsetX 在无 m14 时的反向右移残差，使左侧滑动/左滑严格向左 (<0)、右侧滑动/右滑严格向右 (>0)、居中静息精确为 0。
static inline double DKDockAffinePlatterShiftX(DKDockFrame frame, double width, double height) {
    if (height <= 8.0 || width <= 1.0) return 0.0;
    double visible = DKDockLimit((height - 8.0) / 18.0, 0.0, 1.0);
    double sideLever = (frame.originX - 0.5) * 2.0;
    double sSmooth = sqrt(frame.strain * frame.strain + 0.0016) - 0.04;
    double vertResponse = tanh(sSmooth / 0.22);
    double horizResponse = tanh(frame.strainX / 0.34);
    double signedLateral = DKDockLimit(0.88 * horizResponse + 0.84 * sideLever * vertResponse, -1.0, 1.0);
    return visible * signedLateral * fmin(1.45, width * 0.0045);
}
// Native selection follows the finger between slots. Only the final 2pt of
// padding and the overscroll are elastic. The resting inset is 4pt.
static inline double DKDockLensCenterX(double center, double lensWidth, double platterWidth) {
    if (!(lensWidth > 0 && platterWidth > lensWidth) || !isfinite(center)) return center;
    double inset = fmin(2.0, (platterWidth - lensWidth) * 0.5);
    double edge = lensWidth * 0.5 + inset;
    double travel = inset + 1.5;
    if (center < edge) return edge - travel * tanh((edge - center) / travel);
    if (center > platterWidth - edge)
        return platterWidth - edge + travel * tanh((center - (platterWidth - edge)) / travel);
    return center;
}


// 结合选中胶囊在底板内的真实左右净空动态限幅：
// 即使位于最左端「首页」(minX≈4pt) 或最右端「我」，左滑/左侧滑动依然顺滑向左贴合外胶囊同心弧边（保留 rimMargin 安全边）且绝不越界裁切。
static inline double DKDockClampPillOffsetX(double rawLagX, double platterShiftX,
                                            double pillMinX, double pillMaxX,
                                            double containerWidth, double rimMargin,
                                            double maxTravel) {
    double cap = (isfinite(maxTravel) && maxTravel > 0.0) ? maxTravel : 4.6;
    double shift = isfinite(platterShiftX) ? platterShiftX : 0.0;
    double lag = isfinite(rawLagX) ? rawLagX : 0.0;
    double total = DKDockLimit(shift + lag, -cap, cap);
    if (isfinite(containerWidth) && containerWidth > 10.0
        && isfinite(pillMinX) && isfinite(pillMaxX) && pillMaxX > pillMinX) {
        double margin = isfinite(rimMargin) ? fmax(0.0, rimMargin) : 0.65;
        double leftClear = fmax(0.0, pillMinX - margin);
        double rightClear = fmax(0.0, containerWidth - pillMaxX - margin);
        total = DKDockLimit(total, -leftClear, rightClear);
    }
    return DKDockLimit(total - shift, -cap, cap);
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
