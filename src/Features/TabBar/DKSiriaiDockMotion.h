#ifndef DKSiriaiDockMotion_h
#define DKSiriaiDockMotion_h

#include <math.h>

// 0…1 对应手指行程；松手后才使用最后一段行程淡出长条。
static const double DKSiriaiHiddenProgress = 1.18;

typedef struct {
    double sx, sy;
    double centerX, centerY;
    double lineX, lineY, lineWidth, lineHeight;
    double bodyAlpha, lineAlpha;
} DKSiriaiDockGeometry;

static inline double DKSiriaiSmoothstep(double from, double to, double value) {
    double t = fmax(0.0, fmin(1.0, (value - from) / (to - from)));
    return t * t * (3.0 - 2.0 * t);
}

// 局部原点在展开时玻璃组的左上角，长条和整个 Dock 共用水平中线。
static inline DKSiriaiDockGeometry DKSiriaiDockShape(double width, double height, double bottomLimit, double progress) {
    double p = fmax(0.0, fmin(1.0, progress));
    DKSiriaiDockGeometry shape;
    double pulse = DKSiriaiSmoothstep(0.76, 0.93, p) * (1.0 - DKSiriaiSmoothstep(0.93, 1.0, p));
    double thin = fmin(height, fmax(2.0, fmin(4.0, height * 0.037)));
    shape.lineWidth = width * 0.141 * (1.0 + 0.46 * pulse);
    shape.lineHeight = thin * (1.0 + 1.65 * pulse);
    shape.lineX = width * 0.5;
    shape.lineY = fmin(height * 1.14, bottomLimit - thin * 1.325);
    double shrink = p * (0.30 + 0.70 * p);
    shape.sx = 1.0 - 0.859 * shrink;
    shape.sy = shape.sx + (thin / height - 0.141) * DKSiriaiSmoothstep(0.65, 1.0, p);
    shape.centerX = shape.lineX;
    shape.centerY = height * 0.5 + (shape.lineY - height * 0.5) * (1.0 - pow(1.0 - p, 6.0))
        + height * 2.0 * fmax(-0.05, fmin(0.0, progress));
    shape.bodyAlpha = 1.0 - DKSiriaiSmoothstep(0.64, 1.0, p);
    shape.lineAlpha = DKSiriaiSmoothstep(0.42, 0.94, p)
        * (1.0 - DKSiriaiSmoothstep(1.0, DKSiriaiHiddenProgress, progress));
    return shape;
}

#endif
