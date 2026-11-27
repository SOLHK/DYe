#ifndef DKSiriaiDockMotion_h
#define DKSiriaiDockMotion_h

#include <math.h>
// 先完成胶囊几何，再过渡到白色，最后才按设置淡出。
static const double DKSiriaiWhiteProgress = 1.16;
static const double DKSiriaiHiddenProgress = 1.34;

typedef struct {
    double width, height, centerX, centerY;
    double cameraScale, cameraX, cameraY;
    double glyphScale, captionAmount, contentAlpha, surfaceAlpha, whiteAmount;
} DKSiriaiDockGeometry;

static inline double DKSiriaiSmoothstep(double from, double to, double value) {
    double t = fmax(0.0, fmin(1.0, (value - from) / (to - from)));
    return t * t * (3.0 - 2.0 * t);
}

// 单调三次曲线：承接松手时沿目标方向的速度，抵达端点时速度为零。
static inline double DKSiriaiSettleFraction(double time, double slope) {
    double u = fmax(0.0, fmin(1.0, time));
    double s = fmax(0.0, fmin(3.0, slope));
    return u * (s + u * (3.0 - 2.0 * s + u * (s - 2.0)));
}

// 小尺寸附近降低每一段手指位移对尺寸的影响。两端分别以较低斜率和原斜率接入。
static inline double DKSiriaiGeometryProgress(double progress) {
    double p = fmax(0.0, fmin(1.0, progress));
    if (p < 0.12) {
        double start = 1.0 - p / 0.12;
        return p * (1.0 - 0.55 * start * start);
    }
    const double easeRange = 0.16;
    double opening = 1.0 - p;
    if (opening >= easeRange) return p;
    double remaining = 1.0 - opening / easeRange;
    return 1.0 - opening * (1.0 - 0.78 * remaining * remaining);
}

// 白色随实际的尺寸变化退去。反向拖动继续退白，松手收到底后再变白。
static inline double DKSiriaiMaterialAfterTravel(double material, double from, double to) {
    double travel = fabs(DKSiriaiGeometryProgress(to) - DKSiriaiGeometryProgress(from));
    return fmax(1.0, material - 4.0 * travel);
}

static inline void DKSiriaiSetDockMaterial(DKSiriaiDockGeometry *shape, double progress) {
    shape->whiteAmount = DKSiriaiSmoothstep(1.0, DKSiriaiWhiteProgress, progress);
    shape->surfaceAlpha = 1.0 - DKSiriaiSmoothstep(DKSiriaiWhiteProgress, DKSiriaiHiddenProgress, progress);
}

// 局部原点在展开时玻璃组的左上角，长条和整个 Dock 共用水平中线。
static inline DKSiriaiDockGeometry DKSiriaiDockShape(double capsuleWidth, double capsuleHeight, double camera,
                                                    double gap, double bottomLimit, double progress) {
    double p = DKSiriaiGeometryProgress(progress);
    double q = p * (1.20 - 0.20 * p);
    double width = capsuleWidth + gap + camera;
    double height = fmax(capsuleHeight, camera);
    double thin = fmin(capsuleHeight, fmax(2.0, fmin(4.0, capsuleHeight * 0.037)));
    double endBottom = fmin(height * 1.14 + thin * 0.5, bottomLimit);
    // 先收紧相邻按钮的间距，初段围绕胶囊中心缩放，后段才移向白条。
    double heightTravel = q * (0.92 + 0.08 * q);
    double groupHeight = height + (thin - height) * heightTravel;
    double center = height * 0.5 + (endBottom - thin * 0.5 - height * 0.5) * heightTravel * q;
    double bottom = center + groupHeight * 0.5;
    DKSiriaiDockGeometry shape;
    shape.width = capsuleWidth + (width * 0.141 - capsuleWidth) * q;
    shape.height = capsuleHeight + (thin - capsuleHeight) * heightTravel;
    shape.cameraScale = 1.0 - q;
    shape.centerX = (width - (camera + gap) * shape.cameraScale) * 0.5;
    shape.centerY = bottom - shape.height * 0.5;
    shape.cameraX = shape.centerX + shape.width * 0.5 + (gap + camera * 0.5) * shape.cameraScale;
    shape.cameraY = bottom - camera * shape.cameraScale * 0.5;
    // 图标保持等比，先靠拢，再随短条收小；标题在图标仍清晰时退出。
    shape.glyphScale = (1.0 - q) * (1.0 + 0.78 * q);
    shape.captionAmount = 1.0 - DKSiriaiSmoothstep(0.0, 0.20, q);
    shape.contentAlpha = 1.0 - DKSiriaiSmoothstep(0.48, 0.93, p);
    DKSiriaiSetDockMaterial(&shape, progress);
    return shape;
}

#endif
