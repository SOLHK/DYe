#ifndef DKSiriaiDockMotion_h
#define DKSiriaiDockMotion_h

#include <math.h>

// 先完成胶囊几何并在收拢缓冲段同步叠入白色，最后按设置淡出短线。
static const double DKSiriaiWhiteProgress = 1.16;
static const double DKSiriaiHiddenProgress = 1.34;
static const double DKSiriaiLineWidthRatio = 0.141;
static const double DKSiriaiOpenElasticScale = 0.56;
static const double DKSiriaiCompactElasticScale = 1.25;

// 手势判据：1.5pt 内滤除静止微抖，1.5~6pt 提供微张力预响应，6pt 触发或实时换向。
static const double DKFeedDeadZone = 1.5;
static const double DKFeedTriggerDistance = 6.0;
static const double DKFeedReversalDistance = 6.0;
static const double DKFeedPreTensionMax = 0.032;

typedef struct {
    double width, height, centerX, centerY;
    double cameraScale, cameraX, cameraY;
    double glyphScale, captionAmount, contentAlpha, surfaceAlpha, whiteAmount;
} DKSiriaiDockGeometry;

static inline double DKSiriaiSmoothstep(double from, double to, double value) {
    double t = fmax(0.0, fmin(1.0, (value - from) / (to - from)));
    return t * t * (3.0 - 2.0 * t);
}

// 越过阈值前的微张力：只在远离当前稳态的方向产生柔和弹性预拉，衔接触发后的弹簧。
static inline double DKFeedPreTensionTarget(double restTarget, double translationY) {
    double distance = fabs(translationY);
    if (distance <= DKFeedDeadZone) return restTarget;
    // 下拉 (y > 0) 朝展开 0.0 预拉；上推 (y < 0) 朝紧凑 1.0 预拉。
    double pullTowardCompact = translationY < 0.0 ? 1.0 : 0.0;
    if (pullTowardCompact == restTarget) return restTarget;
    double span = DKFeedTriggerDistance - DKFeedDeadZone;
    double u = span > 0.0 ? fmin(1.0, (distance - DKFeedDeadZone) / span) : 1.0;
    double delta = DKFeedPreTensionMax * u * u;
    return restTarget + (pullTowardCompact - restTarget) * delta;
}

// 将手指快滑速度耦合为顺向初速增益；中途反向仍在拐弯时不覆盖已有惯性，保持圆润弧线。
static inline void DKFeedApplySwipeImpulse(double shown, double goal, double *velocity, double panVelocityY) {
    double gap = goal - shown;
    if (fabs(gap) <= 0.40) return;
    double toward = gap > 0.0 ? 1.0 : -1.0;
    double strokeSpeed = -panVelocityY / 260.0;
    double aligned = strokeSpeed * toward;
    if (aligned <= 0.0) return;
    double currentAligned = (*velocity) * toward;
    if (currentAligned < -0.5) return;
    double boost = fmin(2.8, aligned * 0.38);
    if (boost > currentAligned) *velocity = toward * boost;
}

// 二阶连续弹簧：去程采用欠阻尼谐振子获得自然单次越界回弹，越顶回程无缝切换同频临界阻尼（C2 连续、零二次振荡）。
// 解析解对 30 / 60 / 120Hz 及可变刷新率完全一致，中途换向保留实时速度。
static inline double DKFeedSpringStep(double shown, double target, double *velocity, double dt, int siriai) {
    if (dt <= 0.0) return shown;
    double err = shown - target;
    double v = *velocity;
    const double omega0 = siriai ? 18.8 : 19.2;
    const double zeta = siriai ? 0.73 : 0.72;

    int endpointReturn = (target == 0.0 && err < 0.0 && v >= 0.0)
                      || (target == 1.0 && err > 0.0 && v <= 0.0);
    double newErr, newVel;
    if (endpointReturn) {
        double decay = exp(-omega0 * dt);
        double c2 = v + omega0 * err;
        newErr = (err + c2 * dt) * decay;
        newVel = (v - omega0 * c2 * dt) * decay;
        if (newErr * err <= 0.0) {
            *velocity = 0.0;
            return target;
        }
    } else {
        double wd = omega0 * sqrt(1.0 - zeta * zeta);
        double alpha = zeta * omega0;
        double decay = exp(-alpha * dt);
        double cosT = cos(wd * dt);
        double sinT = sin(wd * dt);
        newErr = decay * (err * cosT + ((v + alpha * err) / wd) * sinT);
        newVel = decay * (v * cosT - ((alpha * v + omega0 * omega0 * err) / wd) * sinT);
    }

    if (fabs(newErr) <= 0.0003 && fabs(newVel) <= 0.005) {
        *velocity = 0.0;
        return target;
    }
    *velocity = newVel;
    return target + newErr;
}

// 单段三次 Hermite 几何映射：全程严格单调平滑，两端斜率精确衔接越界弹性缩放（C1 连续）。
static inline double DKSiriaiGeometryProgress(double progress) {
    double p = fmax(0.0, fmin(1.0, progress));
    const double spanRatio = 1.0 - DKSiriaiLineWidthRatio;
    const double s0 = DKSiriaiOpenElasticScale / (spanRatio * 1.18);
    const double s1 = (DKSiriaiLineWidthRatio * DKSiriaiCompactElasticScale) / (spanRatio * 0.82);
    const double b = 3.0 - 2.0 * s0 - s1;
    const double c = s0 + s1 - 2.0;
    return p * (s0 + p * (b + p * c));
}

// 白色随实际的尺寸变化迅速退回清透玻璃；反向重压时不会凭空增加白色。
static inline double DKSiriaiMaterialAfterTravel(double material, double from, double to) {
    double travel = fabs(DKSiriaiGeometryProgress(to) - DKSiriaiGeometryProgress(from));
    return fmax(1.0, material - 5.0 * travel);
}

static inline void DKSiriaiSetDockMaterial(DKSiriaiDockGeometry *shape, double progress) {
    shape->whiteAmount = DKSiriaiSmoothstep(1.0, DKSiriaiWhiteProgress, progress);
    shape->surfaceAlpha = 1.0 - DKSiriaiSmoothstep(DKSiriaiWhiteProgress, DKSiriaiHiddenProgress, progress);
}

// 局部原点在展开时玻璃组的左上角，长条和整个 Dock 共用水平中线。
static inline DKSiriaiDockGeometry DKSiriaiDockShape(double capsuleWidth, double capsuleHeight, double camera,
                                                    double gap, double bottomLimit, double progress) {
    double p = DKSiriaiGeometryProgress(progress);
    double q = p * (1.18 - 0.18 * p);
    double width = capsuleWidth + gap + camera;
    double height = fmax(capsuleHeight, camera);
    double thin = fmin(capsuleHeight, fmax(2.0, fmin(4.0, capsuleHeight * 0.037)));
    double endBottom = fmin(height * 1.14 + thin * 0.5, bottomLimit);
    // 先收紧相邻按钮间距并柔化高度，顺滑下沉收束为底部居中的短条。
    double heightTravel = q * (0.90 + 0.10 * q);
    double groupHeight = height + (thin - height) * heightTravel;
    double center = height * 0.5 + (endBottom - thin * 0.5 - height * 0.5) * heightTravel * q;
    double bottom = center + groupHeight * 0.5;
    DKSiriaiDockGeometry shape;
    shape.width = capsuleWidth + (width * DKSiriaiLineWidthRatio - capsuleWidth) * q;
    shape.height = capsuleHeight + (thin - capsuleHeight) * heightTravel;
    shape.cameraScale = 1.0 - q;
    shape.centerX = (width - (camera + gap) * shape.cameraScale) * 0.5;
    shape.centerY = bottom - shape.height * 0.5;
    shape.cameraX = shape.centerX + shape.width * 0.5 + (gap + camera * 0.5) * shape.cameraScale;
    shape.cameraY = bottom - camera * shape.cameraScale * 0.5;
    // 图标保持等比聚拢，在胶囊尚有充足高度时自然淡出，避免压扁裁切。
    shape.glyphScale = (1.0 - q) * (1.0 + 0.78 * q);
    shape.captionAmount = 1.0 - DKSiriaiSmoothstep(0.0, 0.26, q);
    shape.contentAlpha = 1.0 - DKSiriaiSmoothstep(0.28, 0.78, p);
    DKSiriaiSetDockMaterial(&shape, progress);
    return shape;
}

// 回弹沿整组水平中心做液态呼吸缩放，材质从独立进度读取。
static inline void DKSiriaiApplyRebound(DKSiriaiDockGeometry *shape, double overtravel, double groupWidth,
                                        double camera, double bottomLimit) {
    if (overtravel == 0.0) return;
    double sx = 1.0 - (overtravel < 0.0 ? DKSiriaiOpenElasticScale : DKSiriaiCompactElasticScale) * overtravel;
    double cameraRadius = camera * shape->cameraScale * 0.5;
    double top = shape->centerY - shape->height * 0.5;
    double bottom = shape->centerY + shape->height * 0.5;
    if (cameraRadius > 0.0) {
        top = fmin(top, shape->cameraY - cameraRadius);
        bottom = fmax(bottom, shape->cameraY + cameraRadius);
    }
    double height = bottom - top;
    double sy = fmin(sx, bottomLimit / height);
    double newTop = fmax(0.0, fmin(bottomLimit - height * sy, top + height * (1.0 - sy) * 0.5));
    double midX = groupWidth * 0.5;
    shape->centerX = midX + (shape->centerX - midX) * sx;
    shape->cameraX = midX + (shape->cameraX - midX) * sx + cameraRadius * (sx - sy);
    shape->centerY = newTop + (shape->centerY - top) * sy;
    shape->cameraY = newTop + (shape->cameraY - top) * sy;
    shape->width *= sx;
    shape->height *= sy;
    shape->cameraScale *= sy;
}

#endif
