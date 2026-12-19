#ifndef DKTikTokDockLiquid_h
#define DKTikTokDockLiquid_h

#include <math.h>

// TikTok 动态 Dock 液态交互专项物理与光学解算（纯 C11，帧率无关，30/60/120Hz 一致）：
// - 将真实手指位移连续映射到微幅上提悬浮拉伸与微幅下拉柔性压缩（非对称物理，零阈值跳变，过零 C1 连续）；
// - 结合动态边缘高光（随 Dock 局部坐标同步移动）、单层悬浮阴影调制、图标克制惯性跟随与三档速度松手回弹；
// - 严格保持展开/紧凑静息几何、组水平居中、拍摄圆键正圆底齐与标题基线锁定零漂移。

typedef struct {
    double microInputY;     // 有符号实时手指纵向微位移追踪（[-42, +42] pt，零历史债、换向即时释放）
    double lastRawY;        // 上一帧窗口坐标 Y
    int initialized;        // 是否已锁定首帧
} DKTikTokMicroTracker;

typedef struct {
    double micro;           // 滤波后的连续微响应（>0 上提悬浮拉伸，<0 下拉柔性压缩，0 为精确静息）
    double liftY;           // 纵向悬浮/缓冲位移（pt，负值上浮，正值下沉缓冲）
    double scaleX;          // 横向液态形变乘子（上提轻敛，下拉柔展，静息精确 1.0）
    double scaleY;          // 纵向液态形变乘子（上提轻伸，下拉压缩，静息精确 1.0）
    double cornerSoftness;  // 轮廓圆角柔度因子（围绕 1.0 连续响应形变）
    double topEdgeSheen;    // 顶部玻璃边缘高光强度 [0, 1]
    double bottomEdgeSheen; // 底部玻璃边缘高光强度 [0, 1]
    double rimOpacity;      // 边缘高光图层总透明度 [0, 1]（静息精确 0.0，绝不常驻发白）
    double shadowOpacity;   // 单层动态悬浮阴影增量透明度 [0, 0.16]（静息精确 0.0，杜绝双重阴影）
    double shadowRadius;    // 动态悬浮阴影模糊半径（pt，上浮发散、压缩收紧）
    double shadowOffsetY;   // 动态悬浮阴影纵向偏移（pt，上浮拉开、压缩贴近）
    double iconFollowY;     // 图标同步纵向微跟随（pt，克制收敛于 [-1.15, +1.00]，静息精确 0.0）
    double iconScaleDelta;  // 图标等比微呼吸乘子（静息精确 1.0，绝不压扁或模糊）
} DKTikTokLiquidOptics;

static inline void DKTikTokMicroTrackerReset(DKTikTokMicroTracker *tracker) {
    if (!tracker) return;
    tracker->microInputY = 0.0;
    tracker->lastRawY = 0.0;
    tracker->initialized = 0;
}

// 追踪真实手指纵向位移并返回有符号拉力（pull > 0 表示手指上提，pull < 0 表示手指下拉）：
// 在 ±42pt 内严格 1:1 跟随手指位移；大行程自动限幅，确保反向拖动第一帧立即释放而无历史欠账。
static inline double DKTikTokMicroTrackerStep(DKTikTokMicroTracker *tracker, double rawY) {
    if (!tracker || !isfinite(rawY)) return 0.0;
    const double bound = 42.0;
    if (!tracker->initialized) {
        tracker->initialized = 1;
        tracker->lastRawY = rawY;
        tracker->microInputY = fmax(-bound, fmin(bound, rawY));
        return -tracker->microInputY;
    }
    double dy = rawY - tracker->lastRawY;
    tracker->lastRawY = rawY;
    if (!isfinite(dy)) dy = 0.0;
    double next = tracker->microInputY + dy;
    if (next > bound) next = bound;
    if (next < -bound) next = -bound;
    tracker->microInputY = next;
    return -tracker->microInputY;
}

// 非对称 C1 连续位移映射：
// - 上提（pull > 0）：低幅即时线性起势、中段柔和增强、大位移平滑饱和至 +1.00；
// - 下拉（pull < 0）：过零斜率与上提精确 C1 衔接（0.03667/pt），中大位移阻力更沉实、饱和至 -0.86。
static inline double DKTikTokMicroResponseFromPull(double pullPts) {
    if (!isfinite(pullPts) || pullPts == 0.0) return 0.0;
    if (pullPts > 0.0) {
        double s = pullPts / 24.0;
        return tanh(0.88 * s + 0.16 * s * tanh(s));
    }
    double d = (-pullPts) / 21.0;
    const double kDown = (0.88 / 24.0) * 21.0 / 0.86;
    return -0.86 * tanh(kDown * d + 0.10 * d * tanh(d));
}

// 微交互到宏展开/收起的平滑交接（严格过零 C1 连续，消除 75%→100% 反向打架与松手 5pt 骤降）：
// - 静息起手微幅区间（travel < 0.08）：保留 100% 细腻悬浮/压缩反馈（紧凑态按 78% 克制比例）；
// - 进入宏展开/收缩行程（travel ∈ [0.08, 0.48]）：平滑将垂直位移控制权移交宏曲线，抵达另一端精确归零。
static inline double DKTikTokMicroTargetForDrag(double pullPts, double macroProgress, int startedCompact) {
    double raw = DKTikTokMicroResponseFromPull(pullPts);
    if (raw == 0.0) return 0.0;
    double p = isfinite(macroProgress) ? fmax(0.0, fmin(1.0, macroProgress)) : 0.0;
    double travel = startedCompact ? (1.0 - p) : p;
    double handoff = 1.0 - DKSiriaiSmoothstep(0.04, 0.36, travel);
    double scale = startedCompact ? 0.78 : 1.0;
    return raw * handoff * scale;
}

// 兼容无起手态参数的单端调用（默认展开起手）。
static inline double DKTikTokMicroTargetForProgress(double pullPts, double macroProgress) {
    return DKTikTokMicroTargetForDrag(pullPts, macroProgress, 0);
}

// A directional displacement can preview glass pressure before either the
// feed's macro dead zone or UIKit's touch-ownership threshold is crossed.
static inline int DKTikTokDirectPanShouldEngage(double dx, double dy) {
    return DKFeedVerticalContact(dx, dy);
}

static inline int DKFeedDirectPanClaimsTouch(double dx, double dy) {
    return fabs(dy) >= DKFeedCommitDistance && DKTikTokDirectPanShouldEngage(dx, dy);
}

// Called only during an admitted direct contact. An undecided macro pan still
// delivers every displacement to the material, anchored at the grab position.
static inline double DKFeedDirectMacroTarget(const DKFeedPanState *pan, DKFeedPanDecision d, int siriai) {
    if (d.action != DKFeedPanActionUpdate) return pan->anchorProgress;
    return DKFeedDockTrackingTarget(pan, siriai);
}

// TikTok 方向编排连续混合器（0.0 = 收起编排，1.0 = 展开编排），正反向随时切换零跳变。
static inline double DKTikTokDirectionBlendStep(double currentBlend, int expanding, double dt) {
    double cur = isfinite(currentBlend) ? fmax(0.0, fmin(1.0, currentBlend)) : 0.0;
    double target = expanding ? 1.0 : 0.0;
    if (!isfinite(dt) || dt <= 0.0) return cur;
    const double tau = 0.085;
    double alpha = 1.0 - exp(-dt / tau);
    double next = cur + (target - cur) * alpha;
    if (!isfinite(next) || fabs(target - next) <= 0.0005) return target;
    return fmax(0.0, fmin(1.0, next));
}

// Only the released glass carries spring inertia. While the finger is down
// direction changes follow its latest sample without accumulating momentum.
static inline DKFeedSpringConfig DKTikTokMicroSpringConfig(double releaseSpeed) {
    DKFeedSpringConfig cfg;
    double speed = isfinite(releaseSpeed) ? fabs(releaseSpeed) : 0.0;
    double midBlend = DKSiriaiSmoothstep(140.0, 520.0, speed);
    double highBlend = DKSiriaiSmoothstep(520.0, 1200.0, speed);
    cfg.omega0 = 13.4 + 2.4 * midBlend + 1.8 * highBlend;
    cfg.zeta = 0.91 - 0.035 * midBlend - 0.025 * highBlend;
    return cfg;
}

// 微交互通道帧率无关解析二阶弹簧：支持双向（上提正值 / 下拉负值）单次克制微过冲与零二次反弹落位。
static inline double DKTikTokMicroSpringStep(double current, double target, double *velocity,
                                             int *crossedZero, double dt,
                                             int following, double releaseSpeed) {
    if (!isfinite(target)) target = 0.0;
    if (!isfinite(current) || !velocity || !isfinite(*velocity)) {
        if (velocity) *velocity = 0.0;
        if (crossedZero) *crossedZero = 0;
        return target;
    }
    if (!isfinite(dt) || dt <= 0.0) return current;

    if (following) {
        double remaining = exp(-dt / 0.035);
        double error = (current - target) * remaining;
        *velocity = -error / 0.035;
        if (fabs(error) < 0.0002) {
            *velocity = 0.0;
            return target;
        }
        return target + error;
    }
    DKFeedSpringConfig cfg = DKTikTokMicroSpringConfig(releaseSpeed);
    double err = current - target;
    double v = *velocity;
    double omega0 = cfg.omega0;
    double zeta = cfg.zeta;

    int returningAfterCross = (!following && target == 0.0 && crossedZero && *crossedZero
                               && err * v <= 0.0);
    int outwardFromZero = (!following && target == 0.0 && err * v > 0.0);
    if (outwardFromZero) {
        // 过冲向外运动时随越界幅度平滑递增阻尼，克制单次微过冲不发飘。
        double extraZeta = (0.98 - zeta) * DKSiriaiSmoothstep(0.012, 0.095, fabs(err));
        zeta = fmin(0.98, zeta + extraZeta);
    }

    double newErr, newVel;
    if (returningAfterCross) {
        double decay = exp(-omega0 * dt);
        double c2 = v + omega0 * err;
        newErr = (err + c2 * dt) * decay;
        newVel = (v - omega0 * c2 * dt) * decay;
        if (newErr * err <= 0.0) {
            *velocity = 0.0;
            *crossedZero = 0;
            return target;
        }
    } else {
        double wd = omega0 * sqrt(fmax(1e-6, 1.0 - zeta * zeta));
        double alpha = zeta * omega0;
        double decay = exp(-alpha * dt);
        double cosT = cos(wd * dt);
        double sinT = sin(wd * dt);
        newErr = decay * (err * cosT + ((v + alpha * err) / wd) * sinT);
        newVel = decay * (v * cosT - ((alpha * v + omega0 * omega0 * err) / wd) * sinT);
        if (!following && target == 0.0 && crossedZero && !(*crossedZero) && err * newErr < 0.0) {
            *crossedZero = 1;
        }
    }

    if (!isfinite(newErr) || !isfinite(newVel)
        || (fabs(newErr) <= 0.0004 && fabs(newVel) <= 0.006)) {
        *velocity = 0.0;
        if (crossedZero) *crossedZero = 0;
        return target;
    }
    *velocity = newVel;
    return fmax(-1.15, fmin(1.15, target + newErr));
}

// 微交互通道松手惯性注入：低速柔顺收束、中速保留自然惯性、高速限幅防橡皮筋弹跳。
static inline void DKTikTokApplyMicroReleaseImpulse(double currentMicro, double *microVel,
                                                    double panVelocityY, int cancelReturn) {
    if (!isfinite(currentMicro) || !microVel || !isfinite(panVelocityY)) return;
    if (!isfinite(*microVel)) *microVel = 0.0;
    double pullVel = -panVelocityY; // >0 上提速度，<0 下拉速度
    double speed = fabs(pullVel);
    double cap = cancelReturn ? 0.72 : 1.25;
    *microVel = fmax(-cap, fmin(cap, *microVel));
    if (speed <= 60.0) return;
    double sign = pullVel >= 0.0 ? 1.0 : -1.0;
    double normalized = fmin(cap, ((speed - 60.0) / 520.0) * (cancelReturn ? 0.32 : 0.52));
    // 若手指在松手瞬间继续同向推进，平滑叠加惯性；若已反向折返，则顺势助推回位。
    double blended = *microVel + sign * normalized * 0.65;
    *microVel = fmax(-cap, fmin(cap, blended));
}

// TikTok 宏状态松手惯性耦合（三档速度感）：补足中速区（140..320pt/s）的平滑动量衔接，
// 并在微幅取消回弹时保留极克制惯性，消除松手瞬间的“硬刹车”停顿。
static inline void DKTikTokApplyReleaseImpulse(double shown, double goal, double *velocity,
                                               double panVelocityY, int cancelReturn) {
    if (!isfinite(shown) || !isfinite(goal) || !isfinite(panVelocityY) || !velocity) return;
    if (!isfinite(*velocity)) *velocity = 0.0;
    if (cancelReturn) {
        // 轻推未达提交阈值：若松手瞬间仍有轻微顺向惯性，保留柔和尾势由高阻尼弹簧自然拉回。
        double speed = fabs(panVelocityY);
        if (speed <= 120.0) return;
        double pullDir = (panVelocityY < 0.0) ? 1.0 : -1.0;
        double carry = fmin(0.24, ((speed - 120.0) / 700.0) * 0.24);
        if (fabs(*velocity) < carry) *velocity = pullDir * carry;
        return;
    }
    double gap = goal - shown;
    double absGap = fabs(gap);
    if (absGap <= 0.06) return;
    double toward = gap > 0.0 ? 1.0 : -1.0;
    double alignedPtsPerSec = (-panVelocityY) * toward;
    if (alignedPtsPerSec <= 140.0) return;
    double currentAligned = (*velocity) * toward;
    if (currentAligned < -0.15) return;
    double gapScale = DKSiriaiSmoothstep(0.06, 0.42, absGap);
    double midRamp = DKSiriaiSmoothstep(140.0, 340.0, alignedPtsPerSec) * 0.28;
    double highRamp = fmax(0.0, ((alignedPtsPerSec - 340.0) / 360.0) * 0.42);
    double boost = fmin(1.60, midRamp + highRamp) * gapScale;
    if (boost > currentAligned) *velocity = toward * boost;
}

// 非对称液态玻璃光学与微形变解算（全部 12 路通道过零严格 C1 连续，静息精确归零/归一）：
// - 上提（micro > 0）：轻盈悬浮上移、轻微纵伸横敛、顶部高光亮起、悬浮阴影发散加深、图标轻跟；
// - 下拉（micro < 0）：沉稳下沉缓冲、明显纵向压缩与横向柔展、底部压缩折光亮起、贴地阴影收紧、图标微压跟随。
static inline DKTikTokLiquidOptics DKTikTokEvaluateLiquidOptics(double micro, double stretchTension,
                                                                double macroProgress, double baseScale,
                                                                int lightPage, int reduceMotion) {
    DKTikTokLiquidOptics out;
    out.micro = 0.0;
    out.liftY = 0.0;
    out.scaleX = 1.0;
    out.scaleY = 1.0;
    out.cornerSoftness = 1.0;
    out.topEdgeSheen = 0.0;
    out.bottomEdgeSheen = 0.0;
    out.rimOpacity = 0.0;
    out.shadowOpacity = 0.0;
    out.shadowRadius = 7.0;
    out.shadowOffsetY = 3.0;
    out.iconFollowY = 0.0;
    out.iconScaleDelta = 1.0;

    if (reduceMotion) return out;
    double m = isfinite(micro) ? fmax(-1.0, fmin(1.05, micro)) : 0.0;
    double tension = isfinite(stretchTension) ? fmax(-1.0, fmin(1.0, stretchTension)) : 0.0;
    double scaleBase = (isfinite(baseScale) && baseScale > 0.0) ? baseScale : 1.0;
    double p = isfinite(macroProgress) ? fmax(0.0, fmin(1.0, macroProgress)) : 0.0;

    if (fabs(m) <= 1e-5 && fabs(tension) <= 1e-5) return out;

    double m2 = m * m;
    out.micro = m;
    // 纵向位移：上提轻盈悬浮至 -4.0pt 以内，下拉沉稳缓冲，过零斜率严格 C1 一致，丝滑克制不发飘。
    out.liftY = (-3.55 * m - 0.96 * m2) * scaleBase;
    // 玻璃形变：克制收敛果冻感，保持液态玻璃细腻张力与优雅比例。
    out.scaleY = fmax(0.94, fmin(1.045, 1.0 + 0.034 * m - 0.005 * m2));
    out.scaleX = fmax(0.96, fmin(1.04, 1.0 - 0.019 * m + 0.004 * m2));
    out.cornerSoftness = fmax(0.97, fmin(1.03, 1.0 + 0.026 * m));

    // 光感与动态边缘高光：无发白静息遮罩，能量归零即透明。
    double energy = fmin(1.0, hypot(m, 0.35 * tension));
    double smoothEnergy = fmax(0.0, sqrt(energy * energy + 0.0004) - 0.02);
    double rimIntensity = 1.0 - exp(-3.1 * smoothEnergy);
    double upBias = 0.5 + 0.5 * tanh(2.8 * m);
    out.topEdgeSheen = rimIntensity * (0.28 + 0.72 * upBias);
    out.bottomEdgeSheen = rimIntensity * (0.28 + 0.72 * (1.0 - upBias));
    out.rimOpacity = (lightPage ? 0.36 : 0.48) * rimIntensity;

    // 单层动态悬浮阴影：上浮时阴影柔和发散并略微拉开，下拉压缩时收紧贴地，静息精确为 0 避免双重阴影。
    double maxShadow = (lightPage ? 0.055 : 0.085) + (lightPage ? 0.045 : 0.065) * upBias;
    out.shadowOpacity = maxShadow * (1.0 - exp(-2.6 * smoothEnergy));
    out.shadowRadius = fmax(3.5, 7.0 + 7.2 * m + 3.8 * m2);
    out.shadowOffsetY = fmax(1.0, 3.0 + 4.4 * m + 2.8 * m2);

    // 图标克制同步跟随：严控在 ±1.15pt 内，既有真实质量惯性又绝不独立漂移。
    double follow = (-0.95 * m - 0.18 * tension) * (1.0 - 0.45 * p);
    out.iconFollowY = fmax(-1.15, fmin(1.00, follow));
    out.iconScaleDelta = fmax(0.975, fmin(1.020, 1.0 + 0.012 * m - 0.005 * m2));
    return out;
}

// TikTok 完整液态形态 + 光学合成解算器：
// - 复用 DKTikTokDockShape 的展开/紧凑静息端点与非重叠文字算法；
// - 叠加方向编排（expandBlend）、连续微幅上提/下拉形变与安全区底边保护；
// - 保持整组严格水平居中、拍摄圆键严格 1:1 正圆底齐、标题文字全程稳健不重叠。
static inline DKTikTokDockGeometry DKTikTokDockShapeLiquid(double restCapsuleWidth, double restCapsuleHeight,
                                                           double compactCapsuleWidth, double cameraDiameter,
                                                           double restGap, double baseScale, double bottomLimit,
                                                           double progress, double stretchTension,
                                                           double micro, double expandBlend,
                                                           int lightPage, int reduceMotion,
                                                           DKTikTokLiquidOptics *opticsOut) {
    DKTikTokDockGeometry shape = DKTikTokDockShape(
        restCapsuleWidth, restCapsuleHeight, compactCapsuleWidth, cameraDiameter,
        restGap, baseScale, progress, reduceMotion ? 0.0 : stretchTension);
    DKTikTokLiquidOptics optics = DKTikTokEvaluateLiquidOptics(
        micro, stretchTension, progress, baseScale, lightPage, reduceMotion);
    if (opticsOut) *opticsOut = optics;
    if (shape.capsuleWidth <= 0.0 || shape.capsuleHeight <= 0.0 || reduceMotion) {
        return shape;
    }

    int hasCamera = isfinite(cameraDiameter) && cameraDiameter > 0.0;
    double cam = hasCamera ? cameraDiameter : 0.0;
    double gap0 = (hasCamera && isfinite(restGap) && restGap > 0.0) ? restGap : 0.0;
    double scaleBase = (isfinite(baseScale) && baseScale > 0.0) ? baseScale : 1.0;
    double p01 = isfinite(progress) ? fmax(0.0, fmin(1.0, progress)) : 0.0;
    double b = isfinite(expandBlend) ? fmax(0.0, fmin(1.0, expandBlend)) : 0.0;

    // 双向丝滑液态编排（对齐 SiriAI 灵动顺滑度，同时保持 TikTok 胶囊语义）：
    // 1. 全程消除基础几何 psi(u) 在 u≈0.22 处造成的 +3.65% 纵向反向鼓包，既解决起手前 25% 顶边停滞后骤降的顿挫感，
    //    也彻底消除快速上下往复滑动时 directionBlend 正反切换引发的 ±2.3pt 高度呼吸抽搐；
    // 2. 展开中段横向率先如水滴般舒展（expandBloomX），收起中段纵向柔顺内敛（collapseGlideY），两端 p=0/p=1 精确归零。
    double midWindow = p01 * (1.0 - p01);
    double expandBloomX = 1.0 + 0.026 * b * (4.0 * midWindow);
    double collapseGlideY = 1.0 - 0.010 * (1.0 - b) * (4.0 * midWindow);
    double baseScaleY = shape.scaleY;
    double uCurve = DKTikTokScaleProgress(DKTikTokSoftOvertravel(progress));
    if (uCurve > 0.0 && uCurve < 1.0) {
        double om = 1.0 - uCurve;
        double om2 = om * om;
        double om7 = om2 * om2 * om2 * om;
        double psiCancel = (uCurve * uCurve * om7) / 0.0085100191120089;
        baseScaleY -= 0.0365 * psiCancel;
    }

    double finalSx = fmax(0.35, fmin(1.20, shape.scaleX * optics.scaleX * expandBloomX));
    double finalSy = fmax(0.55, fmin(1.20, baseScaleY * collapseGlideY * optics.scaleY));

    double prevCenterY = shape.capsuleCenterY;
    double newCenterY = prevCenterY + optics.liftY;
    double newH = restCapsuleHeight * finalSy;
    double newW = restCapsuleWidth * finalSx;

    // 保持拍摄圆键严格正圆（等比随胶囊纵向缩放），并保证任意安全区高度下底边不裁切。
    double camScale = finalSy;
    double curCamD = hasCamera ? (cam * camScale) : 0.0;
    double gapScale = 1.0 - 0.018 * optics.micro;
    double curGap = hasCamera ? fmax(gap0 * 0.55, shape.gap * gapScale) : 0.0;

    double restCameraOffsetY = (restCapsuleHeight - cam) * 0.5;
    double newBottom = newCenterY + newH * 0.5;
    double newCamBottom = newCenterY + restCameraOffsetY * camScale + curCamD * 0.5;
    double groupBottom = hasCamera ? fmax(newBottom, newCamBottom) : newBottom;
    if (isfinite(bottomLimit) && bottomLimit > 0.0 && groupBottom > bottomLimit) {
        double clampShift = groupBottom - bottomLimit;
        newCenterY -= clampShift;
    }

    double restGroupW = restCapsuleWidth + gap0 + cam;
    double groupMidX = restGroupW * 0.5;
    double curGroupW = newW + curGap + curCamD;
    double groupLeft = groupMidX - curGroupW * 0.5;

    shape.scaleX = finalSx;
    shape.scaleY = finalSy;
    shape.capsuleWidth = newW;
    shape.capsuleHeight = newH;
    shape.cornerRadius = 0.5 * fmin(newW, newH);
    shape.gap = curGap;
    shape.cameraScale = hasCamera ? camScale : 1.0;
    shape.cameraDiameter = curCamD;
    shape.capsuleCenterX = groupLeft + newW * 0.5;
    shape.capsuleCenterY = newCenterY;
    shape.cameraX = hasCamera ? (groupLeft + newW + curGap + curCamD * 0.5) : 0.0;
    shape.cameraY = hasCamera ? (newCenterY + restCameraOffsetY * camScale) : newCenterY;

    // 图标保持 1:1 等比清晰，同时叠加克制微呼吸与同步纵向微跟随；文字保持稳定相对间距绝不重叠。
    shape.iconScale = fmax(0.70, fmin(1.12, shape.iconScale * optics.iconScaleDelta));
    if (fabs(optics.iconFollowY) > 1e-6) {
        // 按钮内坐标由 UIKit 乘回 iconScale，先换算以保证视觉跟随精确收敛在 ±1.15pt 内。
        double invIcon = shape.iconScale > 1e-4 ? (1.0 / shape.iconScale) : 1.0;
        shape.iconOffsetY += optics.iconFollowY * invIcon;
        // 标题随悬浮 Dock 整体自然同向微跟（0.60 权重），既不脱出胶囊也不逼近图标。
        shape.captionOffsetY += (optics.iconFollowY * 0.60) * invIcon;
    }
    (void)scaleBase;
    return shape;
}


// TikTok 液态底栏本体驱动信号合成（解耦视觉底栏物理与上方文案 HUD 锚点）：
// - 将持指应变 strain、手指瞬时速度与松手动量耦合到统一的微形变驱动通道 [-1.05, +1.05]；
// - 拓宽微幅上提/下拉的弹性保持窗口（travel < 0.08 保持 100%，0.08..0.48 C2 五次平滑交接），
//   并注入快速上下滑动时的流体冲击脉冲，使「上微提、下微拉、快速滑动」真正表现为底栏自身的悬浮 Q 弹物理形变。
static inline double DKTikTokResolveBodyMicroDrive(double strain, double macroVelocity,
                                                   double fingerVelocityY, double travelFromGrab,
                                                   int held) {
    double st = isfinite(strain) ? strain : 0.0;
    double mv = isfinite(macroVelocity) ? macroVelocity : 0.0;
    double fv = isfinite(fingerVelocityY) ? fingerVelocityY : 0.0;
    double trv = isfinite(travelFromGrab) ? fabs(travelFromGrab) : 0.0;

    double u = fmax(0.0, fmin(1.0, (trv - 0.075) / 0.40));
    double handoff = 1.0 - u * u * u * (u * (u * 6.0 - 15.0) + 10.0);

    // 连续高速切视频中途再次触屏接管（mv 仍处于宏观运动中）时，按实时宏观速度平滑收敛残余应变增益，
    // 彻底消除 travelFromGrab 归零瞬间 handoff 0->1 引起的单帧纵向微跳与顿挫感。
    double inFlightCalm = 1.0 / (1.0 + 0.32 * mv * mv);

    // 手指上滑 fv < 0 对应正向悬浮拉伸脉冲 (>0)，手指下拉 fv > 0 对应负向缓冲压缩脉冲 (<0)；
    // 松手后 fv 在物理核心按 38ms 指数衰减，双通道连续混合彻底消除松手帧 held 1->0 的阶跃跳动。
    (void)held;
    double flickLoad = 0.17 * tanh(-fv / 860.0) + 0.15 * tanh(mv / 4.6);
    double flickGate = 0.32 + 0.68 * handoff * inFlightCalm;
    double combined = st * 0.96 * handoff * inFlightCalm + flickLoad * flickGate;
    if (fabs(combined) <= 1e-5) return 0.0;
    return fmax(-1.00, fmin(1.05, combined));
}

// TikTok 视频信息流 HUD（左下文案/昵称 + 右侧头像/互动栏 + 进度条）平静跟随滤波器：
// - 原地微幅上提、微幅下拉或未达提交阈值的取消回弹期间，HUD 锚点 100% 锁定在静息端点（0.0 或 1.0），
//   杜绝高对比度白色文案与头像随手指微拉上下抽动抢夺视觉焦点；
// - 仅当底栏真正提交跨态收起/展开时，沿 C2 五次曲线平顺单调过渡至新静息位，两端 0.0 / 1.0 精确对齐零误差。
static inline double DKTikTokResolveCalmHUDProgress(double rawProgress, double grabProgress,
                                                    double macroGoal, int held,
                                                    int tableActivelyScrolling) {
    double p = isfinite(rawProgress) ? fmax(0.0, fmin(1.0, rawProgress)) : 0.0;
    // 回弹中再次拖动时保留接手位置，避免进度条和作者栏被吸回最近的端点。
    double anchor = isfinite(grabProgress) ? fmax(0.0, fmin(1.0, grabProgress)) : 0.0;
    if (anchor > 0.0 && anchor < 1.0) return p;
    double goal = (isfinite(macroGoal) && macroGoal >= 0.5) ? 1.0 : 0.0;
    double goalRaw = isfinite(macroGoal) ? fmax(0.0, fmin(1.0, macroGoal)) : p;

    if (held) {
        double intentSpan = fmax(fabs(goalRaw - anchor), fabs(p - anchor));
        if (intentSpan <= 0.22) {
            return anchor;
        }
        double u = fmax(0.0, fmin(1.0, (intentSpan - 0.22) / 0.34));
        double blend = u * u * u * (u * (u * 6.0 - 15.0) + 10.0);
        return anchor + (p - anchor) * blend;
    }

    // 松手取消回弹（目标端点与起手端点相同，且当前偏离不超过微交互区间）：全程锁定 HUD 不抖动
    if (fabs(goal - anchor) < 0.5 && fabs(p - goal) <= 0.26) {
        return goal;
    }

    // 快速切视频滚动期间抑制微小过冲折返，直接沿单调 C2 曲线向已提交宏目标平滑收敛
    if (tableActivelyScrolling) {
        double dist = fabs(goal - p);
        if (dist <= 0.015) return goal;
    }
    return p;
}

#endif
