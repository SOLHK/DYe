#ifndef DKSiriaiDockMotion_h
#define DKSiriaiDockMotion_h

#include <math.h>
// 先完成胶囊几何，再过渡到白色，最后才按设置淡出。
static const double DKSiriaiWhiteProgress = 1.16;
static const double DKSiriaiHiddenProgress = 1.34;
static const double DKSiriaiLineWidthRatio = 0.141;
static const double DKSiriaiOpenElasticScale = 0.19;
static const double DKSiriaiCompactElasticScale = 0.30;

typedef struct {
    double width, height, centerX, centerY;
    double cameraScale, cameraX, cameraY;
    double glyphScale, captionAmount, contentAlpha, surfaceAlpha, whiteAmount;
} DKSiriaiDockGeometry;

static inline double DKSiriaiSmoothstep(double from, double to, double value) {
    double t = fmax(0.0, fmin(1.0, (value - from) / (to - from)));
    return t * t * (3.0 - 2.0 * t);
}

static const double DKFeedLandingDuration = 1.0 / 12.0 + 0.22;

// 端点前接住当前速度，只越过一次。到顶与落稳时速度都为零。
static inline double DKFeedLandingSample(double from, double end, double velocity, double elapsed) {
    if (elapsed <= 0.0) return from;
    if (elapsed >= DKFeedLandingDuration) return end;
    const double peakTime = 1.0 / 12.0;
    const double baseReturnTime = 0.20;
    double amplitude = end == 1.0 ? 0.04 : -0.04;
    double peak = end + amplitude;
    if (elapsed < peakTime) {
        // 四次 Bézier 的末两个控制点都在峰值。倒数第三点匹配回程的起始加速度。
        double ratio = peakTime / baseReturnTime;
        double p2 = peak - amplitude * ratio * ratio;
        double p1 = from + velocity * peakTime / 4.0;
        p1 = end == 1.0 ? fmax(from, fmin(p1, p2)) : fmin(from, fmax(p1, p2));
        double u = elapsed / peakTime;
        double r = 1.0 - u;
        return peak + r * r * (r * r * (from - peak) + 4.0 * r * u * (p1 - peak)
                               + 6.0 * u * u * (p2 - peak));
    }
    // 参考片的最后两帧只剩亚像素位移。在原回程里把末端速度降到零，到位即可开始转材质。
    const double finishWindow = 0.035;
    const double returnTime = DKFeedLandingDuration - peakTime;
    double sincePeak = elapsed - peakTime;
    double finishPhase = fmax(0.0, (sincePeak - (returnTime - finishWindow)) / finishWindow);
    double squared = finishPhase * finishPhase;
    sincePeak += finishWindow * squared * squared * (1.0 - finishPhase);

    // 原回程曲线在转向后的前 60ms 保留起步速度。
    const double tailStart = 0.06;
    double x = fmax(0.0, (sincePeak - tailStart) / (returnTime - tailStart));
    double delay = (returnTime - baseReturnTime) * x * x * x * (10.0 + x * (-15.0 + 6.0 * x));
    double u = (sincePeak - delay) / baseReturnTime;
    double remaining = 1.0 - u;
    return end + amplitude * remaining * remaining * remaining * (1.0 + 3.0 * u);
}

// 浅拖留给胶囊和图标收拢，深拖继续压成白条。两段在接点的位置和斜率相同。
static inline double DKSiriaiGeometryProgress(double progress) {
    double p = fmax(0.0, fmin(1.0, progress));
    const double knee = 0.46;
    // 只在最后 4% 的行程匹配整组宽度两侧的斜率。远离端点时修正量及其前两阶导数均为零。
    double edge = fmin(p, 1.0 - p);
    double weight = fmax(0.0, 1.0 - edge / 0.04);
    double correction = edge * weight * weight * weight;
    if (p <= knee) {
        double openSlope = DKSiriaiOpenElasticScale / ((1.0 - DKSiriaiLineWidthRatio) * 1.20);
        return p * (0.34 + 0.16 * p) + (openSlope - 0.34) * correction;
    }
    double atKnee = knee * (0.34 + 0.16 * knee);
    double slope = 0.34 + 0.32 * knee;
    double u = (p - knee) / (1.0 - knee);
    double compactSlope = DKSiriaiLineWidthRatio * DKSiriaiCompactElasticScale
        / ((1.0 - DKSiriaiLineWidthRatio) * 0.80);
    return atKnee + (1.0 - atKnee) * u * u * (3.0 - 2.0 * u)
        + (1.0 - knee) * u * (1.0 - u) * ((1.0 - u) * slope - u * 0.25)
        + (0.25 - compactSlope) * correction;
}

// 每次刷新只提交一次几何。小位移使用临界阻尼，大步输入限制速度；反向从当前显示位置起步。
static inline double DKFeedFollowStep(double shown, double target, double *velocity, double dt, int fingerDown) {
    double gap = target - shown;
    if (gap * *velocity < 0.0) *velocity = 0.0;
    const double frequency = fingerDown ? 58.0 : 65.0;
    const double maxSpeed = 6.0;
    double lag = *velocity - frequency * gap;
    double decay = exp(-frequency * dt);
    double movement = gap + (lag * dt - gap) * decay;
    if (fabs(gap) <= 0.00025 || movement * gap >= gap * gap) {
        *velocity = 0.0;
        return target;
    }
    double speed = (*velocity - frequency * lag * dt) * decay;
    *velocity = fmax(-maxSpeed, fmin(maxSpeed, speed));
    return shown + copysign(fmin(fabs(movement), maxSpeed * dt), gap);
}

// 在已收到的两个位置之间取样，速度延迟和限速单独作用在实际显示的尺寸上。
static inline double DKFeedSampleInput(double current, double target, double dt, double *inputTimeLeft) {
    if (dt <= 0.0) return current;
    if (*inputTimeLeft > dt) target = current + (target - current) * (dt / *inputTimeLeft);
    *inputTimeLeft = fmax(0.0, *inputTimeLeft - dt);
    return target;
}

// 给轻拉保留少量阻尼。换向首帧即移动，大步仍渐近每秒六个行程。
static inline double DKFeedDirectStep(double shown, double target, double *velocity, double dt) {
    if (dt <= 0.0) return shown;
    double gap = target - shown;
    double retained = fmin(0.30, exp(-dt / 0.010)) * gap / (1.0 + fabs(gap) / 0.0075);
    if (fabs(retained) > 0.000001) gap -= retained;
    else retained = 0.0;
    double direct = 5.4 * dt;
    double excess = fabs(gap) - direct;
    if (excess <= 0.0) {
        *velocity = gap / dt;
        return retained == 0.0 ? target : shown + gap;
    }
    double headroom = 0.6 * dt;
    double step = copysign(direct + headroom * excess / (headroom + excess), gap);
    *velocity = step / dt;
    return shown + step;
}

typedef struct {
    double from, velocity, coastTime, duration;
} DKFeedReleaseMotion;

// 刚换向就松手，延续最后的速度，滑行的最远位置限制在已有的回弹范围内。
static inline DKFeedReleaseMotion DKFeedMakeReleaseMotion(double from, double goal, double velocity, double extent) {
    DKFeedReleaseMotion motion = {from, fmax(-6.0, fmin(6.0, velocity)), 0.0, 0.0};
    if (motion.velocity == 0.0) return motion;
    double distance = goal - from;
    double room = motion.velocity > 0.0 ? 1.0 + fmax(0.0, extent) - from : from - fmin(0.0, extent);
    int towardGoal = motion.velocity * distance > 0.0;
    if (towardGoal) room = fabs(distance);
    if (room <= 0.0) return motion;
    motion.duration = 0.12 + 0.15 * sqrt(fmin(1.0, fabs(distance)));
    // 正沿手指方向落向目标时接续实际手速，只在余量很小时提前减速。
    motion.coastTime = fmin(towardGoal ? motion.duration : 0.045, room / fabs(motion.velocity));
    return motion;
}

static inline double DKFeedReleaseSample(DKFeedReleaseMotion motion, double goal, double elapsed) {
    if (elapsed <= 0.0) return motion.from;
    if (elapsed >= motion.duration) return goal;
    double coast = motion.from - motion.velocity * motion.coastTime * expm1(-elapsed / motion.coastTime);
    const double coastLead = 1.0 / 30.0;
    if (elapsed <= coastLead) return coast;
    double u = (elapsed - coastLead) / (motion.duration - coastLead);
    double blend = u * u * u * (10.0 + u * (-15.0 + 6.0 * u));
    return coast + (goal - coast) * blend;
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
    shape.width = capsuleWidth + (width * DKSiriaiLineWidthRatio - capsuleWidth) * q;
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

// 回弹只变原玻璃组的轮廓，材质从独立的进度读取。拍摄键及其间距算在整组水平中心内。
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
