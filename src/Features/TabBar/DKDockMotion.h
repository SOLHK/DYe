#ifndef DKDockMotion_h
#define DKDockMotion_h

#include <math.h>

// p=0 is the open capsule, p=1 the compact Dock. Distances are UIKit points,
// velocities/accelerations use seconds, and (x, y) run from left/top (0) to right/bottom (1).
typedef enum {
    DKDockRest, DKDockContact, DKDockTracking, DKDockReversing,
    DKDockCoasting, DKDockRebounding, DKDockSettling
} DKDockPhase;

typedef enum {
    DKDockPhysicsStyleTikTok = 0,    // 响应灵敏、动态明显、自然跟手
    DKDockPhysicsStyleSiriai = 1,    // 细腻流畅、具有浮动和呼吸感
    DKDockPhysicsStyleInstagram = 2, // 轻盈、克制、柔和、细腻
} DKDockPhysicsStyle;

typedef enum {
    DKDockGripZoneCenter = 0,
    DKDockGripZoneLeft = 1,
    DKDockGripZoneRight = 2,
    DKDockGripZoneTopLeft = 3,
    DKDockGripZoneTopRight = 4,
    DKDockGripZoneBottomLeft = 5,
    DKDockGripZoneBottomRight = 6,
} DKDockGripZone;

typedef struct {
    double maxShellX;      // 横向安全位移天花板（始终保持在安全布局区域内）
    double linearZoneX;    // 正常区 1:1 紧密跟手半径
    double followRatioX;   // 手指水平位移到容器受力的阻尼比例
    double heldOmegaX;     // 持指态水平跟随固有角频率
    double heldZetaX;      // 持指态水平阻尼比
    double freeOmegaX;     // 松手回弹水平角频率（F = -k(x - x0) - c*v）
    double freeZetaX;      // 松手回弹水平阻尼比
    double coastTauX;      // 快速横推惯性衰减时间常数
    double flickGainX;     // 快速推动释放速度继承增益
    double stretchGainX;   // 受力一侧弹性伸展幅度
    double iconLagGainX;   // 内部图标水平滞后幅度
    double pillLagGainX;   // 选中胶囊水平跟随幅度
    double cornerTiltMax;  // 边角受力连续倾斜上限（弧度）
    double nearTau;        // 受力近端形变响应时间常数
    double farTau;         // 远端延迟跟随时间常数
    double sigmaSq;        // 触点高斯力场扩散方差
    double macroOmegaBase; // 纵向宏回弹基础角频率
    double macroZetaBase;  // 纵向宏回弹基础阻尼比
    double shellHeldW;     // 纵向持指弹性频率
    double shellFreeW;     // 纵向松手回弹频率
    double shellFreeZ;     // 纵向松手阻尼比
    double pullScaleY;     // 纵向拉扯饱和尺度
    double elasticY1;      // 纵向一阶弹性系数
    double elasticY2;      // 纵向二阶非对称弹性系数
} DKDockStyleParams;

static inline DKDockStyleParams DKDockParamsForStyle(DKDockPhysicsStyle style) {
    DKDockStyleParams p;
    if (style == DKDockPhysicsStyleSiriai) {
        // SiriAI：液态浮动、明显呼吸感与柔韧回弹（视觉层形变与布局锚点解耦）
        p.maxShellX = 13.4;
        p.linearZoneX = 3.3;
        p.followRatioX = 0.65;
        p.heldOmegaX = 30.0;
        p.heldZetaX = 0.96;
        p.freeOmegaX = 11.2;
        p.freeZetaX = 0.87;
        p.coastTauX = 0.065;
        p.flickGainX = 0.041;
        p.stretchGainX = 0.060;
        p.iconLagGainX = 0.48;
        p.pillLagGainX = 0.38;
        p.cornerTiltMax = 0.011;
        p.nearTau = 0.020;
        p.farTau = 0.064;
        p.sigmaSq = 0.22;
        p.macroOmegaBase = 11.8;
        p.macroZetaBase = 0.74;
        p.shellHeldW = 32.0;
        p.shellFreeW = 15.2;
        p.shellFreeZ = 0.64;
        p.pullScaleY = 23.0;
        p.elasticY1 = 2.85;
        p.elasticY2 = 0.38;
    } else if (style == DKDockPhysicsStyleInstagram) {
        // INS：轻盈灵动、细腻 Q 弹物理回弹
        p.maxShellX = 9.2;
        p.linearZoneX = 2.6;
        p.followRatioX = 0.56;
        p.heldOmegaX = 34.0;
        p.heldZetaX = 0.96;
        p.freeOmegaX = 17.0;
        p.freeZetaX = 0.89;
        p.coastTauX = 0.045;
        p.flickGainX = 0.033;
        p.stretchGainX = 0.052;
        p.iconLagGainX = 0.38;
        p.pillLagGainX = 0.32;
        p.cornerTiltMax = 0.009;
        p.nearTau = 0.015;
        p.farTau = 0.044;
        p.sigmaSq = 0.18;
        p.macroOmegaBase = 14.2;
        p.macroZetaBase = 0.74;
        p.shellHeldW = 34.0;
        p.shellFreeW = 17.2;
        p.shellFreeZ = 0.64;
        p.pullScaleY = 21.5;
        p.elasticY1 = 2.65;
        p.elasticY2 = 0.32;
    } else {
        // TikTok：120Hz 丝滑流体调校 —— 顺滑跟手、灵敏连续换向与柔韧单次缓冲落位，消除快速上下滑动生硬刹停感
        p.maxShellX = 11.2;
        p.linearZoneX = 3.0;
        p.followRatioX = 0.60;
        p.heldOmegaX = 36.5;
        p.heldZetaX = 0.96;
        p.freeOmegaX = 17.2;
        p.freeZetaX = 0.90;
        p.coastTauX = 0.050;
        p.flickGainX = 0.036;
        p.stretchGainX = 0.048;
        p.iconLagGainX = 0.36;
        p.pillLagGainX = 0.30;
        p.cornerTiltMax = 0.009;
        p.nearTau = 0.011;
        p.farTau = 0.032;
        p.sigmaSq = 0.18;
        p.macroOmegaBase = 15.2;
        p.macroZetaBase = 0.88;
        p.shellHeldW = 38.5;
        p.shellFreeW = 17.4;
        p.shellFreeZ = 0.86;
        p.pullScaleY = 22.0;
        p.elasticY1 = 2.54;
        p.elasticY2 = 0.31;
    }
    return p;
}

typedef struct {
    // 纵向与通用状态（保持与所有既有单测与调用方 100% 兼容）
    double progress, velocity, acceleration;
    double shellY, shellVelocity, shellAcceleration;
    double strain, leftStrain, centerStrain, rightStrain;
    double iconLagY, pillLagY, highlightX, highlight, originX, directionBlend;
    double fingerY, fingerVelocity, fingerAcceleration;
    // 双轴水平与 2D 受力扩展状态
    double shellX, shellVelocityX, shellAccelerationX;
    double strainX, stretchX, tiltAngle;
    double topLeftStrain, topRightStrain, bottomLeftStrain, bottomRightStrain;
    double iconLagX, pillLagX, originY;
    double fingerX, fingerVelocityX, fingerAccelerationX;
    double gestureDuration, dragAngle;
    DKDockGripZone gripZone;
    DKDockPhysicsStyle style;
    DKDockPhase phase;
    int settled, physicsDisabled;
} DKDockFrame;

typedef struct { double x, v, a; } DKDockAxis;
typedef struct { double time, target, pull, pullX; } DKDockTargetSample;

typedef struct {
    DKDockFrame frame;
    DKDockAxis progress, shell, icon, pill;
    DKDockAxis shellX, iconX, pillX;
    double macroGoal, grabProgress, grabShell, grabShellX, grabStrain, grabStrainX, grip, gripY;
    double rawY, pullY, rawX, pullX, directionAnchor, sampleTime;
    double fingerVelocity, fingerAcceleration, fingerVelocityX, fingerAccelerationX;
    double directionTarget, directionReverseTravel, targetVelocity, continuousConfidence;
    DKDockTargetSample samples[5];
    int sampleCount, dirSampleCount, targetDirection, directionDriveSign;
    double inputPeriod, sampleElapsed, lastSampledTarget, lastShellGoal, lastShellXGoal;
    double releaseSpeed, releaseSpeedX, coastVelocity, coastVelocityX, releaseStrain;
    double peakFingerSpeed, releaseSpan, adaptiveRateScale;
    double visualTime, grabVisualTime, lastInputTime, lastTurnTime, gestureDuration;
    DKDockPhysicsStyle style;
    int siriai, held, direction, velocityAdaptive;
} DKDockMotion;

static inline double DKDockLimit(double value, double low, double high) {
    return fmax(low, fmin(value, high));
}

// 速度与幅度耦合速率倍率解算器（开启「跟随滑动速度调整动画速率」时对 TikTok 与 SiriAI 同步生效）：
// - 慢划 / 轻幅拉动（~60..200 pt/s）：速率平滑放缓至 0.62x..0.82x，完整展现细腻液态过渡；
// - 中速滑动（~420..620 pt/s）：自然 1.0x 基准节奏；
// - 快拉 / 大幅甩动（~950..1800+ pt/s）：速率平滑提速至 1.18x..1.36x，既利落跟手又完整展现全套液态展开/收起过渡（杜绝 1~2 帧跳大）。
static inline double DKDockResolveVelocityAdaptiveScale(double fingerSpeedPts, double gestureTravelPts, int siriai) {
    double spd = isfinite(fingerSpeedPts) ? fabs(fingerSpeedPts) : 0.0;
    double trv = isfinite(gestureTravelPts) ? fabs(gestureTravelPts) : 0.0;
    double slowT = DKDockLimit((spd - 65.0) / 360.0, 0.0, 1.0);
    double slowSmooth = slowT * slowT * (3.0 - 2.0 * slowT);
    double fastT = DKDockLimit((spd - 480.0) / 1150.0, 0.0, 1.0);
    double fastSmooth = fastT * fastT * (3.0 - 2.0 * fastT);
    double ampT = DKDockLimit((trv - 6.0) / (siriai ? 96.0 : 68.0), 0.0, 1.0);
    double ampSmooth = ampT * ampT * (3.0 - 2.0 * ampT);

    double minRate = siriai ? 0.55 : 0.53;
    double maxRate = siriai ? 1.44 : 1.50;
    double base = minRate + (1.0 - minRate) * (0.76 * slowSmooth + 0.24 * ampSmooth);
    double boosted = base + (maxRate - 1.0) * (0.80 * fastSmooth + 0.20 * fastSmooth * ampSmooth);
    return DKDockLimit(boosted, minRate, maxRate);
}

// 统一非线性橡皮筋模型（C1 连续）：
//  - 正常区 |x| <= linearZone：斜率严格为 1.0，与手指紧密 1:1 跟随；
//  - 边界渐进区 |x| > linearZone：阻力随距离平滑增大，渐近于 ±limit，绝不无限延伸或突然截断。
static inline double DKDockRubberBand(double offset, double linearZone, double limit) {
    if (!isfinite(offset) || limit <= 0.0) return 0.0;
    double a = fabs(offset);
    double lin = DKDockLimit(linearZone, 0.0, limit * 0.65);
    if (a <= lin) return offset;
    double room = fmax(1e-6, limit - lin);
    double mapped = fmin(limit, lin + room * tanh((a - lin) / room));
    return copysign(mapped, offset);
}

// 显式弹簧阻尼回复力模型：F = -k(x - x0) - c*v（按实际 deltaTime 积分）
static inline double DKDockSpringForce(double x, double x0, double v, double k, double c) {
    return -k * (x - x0) - c * v;
}

static inline DKDockGripZone DKDockClassifyGripZone(double x01, double y01) {
    double x = isfinite(x01) ? DKDockLimit(x01, 0.0, 1.0) : 0.5;
    double y = isfinite(y01) ? DKDockLimit(y01, 0.0, 1.0) : 0.5;
    int left = x < 0.30;
    int right = x > 0.70;
    int top = y < 0.32;
    int bottom = y > 0.68;
    if (left && top) return DKDockGripZoneTopLeft;
    if (right && top) return DKDockGripZoneTopRight;
    if (left && bottom) return DKDockGripZoneBottomLeft;
    if (right && bottom) return DKDockGripZoneBottomRight;
    if (left) return DKDockGripZoneLeft;
    if (right) return DKDockGripZoneRight;
    return DKDockGripZoneCenter;
}

// Direction choreography shares exact endpoints (p=0 and p=1). Outside interior
// progress or active endpoint overtravel, directionBlend has zero visual effect.
static inline double DKDockDirectionBlendVisibleWeight(double progress) {
    if (!isfinite(progress)) return 0.0;
    double p01 = DKDockLimit(progress, 0.0, 1.0);
    double interior = 4.0 * p01 * (1.0 - p01);
    double overtravel = fabs(progress - p01);
    return fmin(1.0, interior + 6.0 * overtravel);
}

// The top navigation follows the published pose with a small excursion. Both
// expanded and compact rest positions coincide with the host's original frame.
static inline double DKDockTopBarTranslation(double progress, double shellY) {
    double p = DKDockLimit(progress, 0.0, 1.0);
    return 6.0 * p * (1.0 - p) + 0.8 * tanh(shellY / 4.0);
}

// Display timestamps identify actual refreshes. A predicted target timestamp
// may move backwards on a cadence switch. Use its interval to bound the work
// on the first frame after a stall; the latest finger position remains the target.
static inline double DKDockFrameDelta(double *previous, double timestamp, double target) {
    double fallback = target - timestamp;
    if (!isfinite(fallback) || fallback < 1.0 / 240.0 || fallback > 1.0 / 24.0)
        fallback = 1.0 / 120.0;
    if (!isfinite(timestamp) || timestamp <= *previous) return fallback;
    double dt = *previous > 0.0 ? timestamp - *previous : fallback;
    *previous = timestamp;
    return fmin(dt, fmax(1.0 / 30.0, 2.0 * fallback));
}

// 手势预测使用下一次呈现时间，积分也应跨相邻的呈现时间。变频时上一帧的间隔可能不同。
static inline double DKDockPresentationDelta(double *previous, double timestamp, double target) {
    if (!(target > timestamp)) target = timestamp + 1.0 / 120.0;
    if (target <= *previous) return 0.0;
    double dt = target - (*previous > 0.0 ? *previous : timestamp);
    *previous = target;
    return fmin(dt, 1.0 / 30.0);
}

// Compare against the last pose actually submitted to CA. Accumulated small
// movements eventually cross the threshold; a velocity-only decay or an
// endpoint-invisible directionBlend change does not repaint every layer.
static inline int DKDockVisibleFrameChanged(DKDockFrame old, DKDockFrame next) {
    double dirWeight = fmax(DKDockDirectionBlendVisibleWeight(old.progress),
                            DKDockDirectionBlendVisibleWeight(next.progress));
    double rimPeak = fmax(old.highlight, next.highlight);
    double strainPeak = fmax(fmax(fabs(old.strain), fabs(next.strain)),
                             fmax(fabs(old.strainX), fabs(next.strainX)));
    return old.physicsDisabled != next.physicsDisabled || old.settled != next.settled
        || fabs(next.progress - old.progress) > 0.00008
        || fabs(next.shellY - old.shellY) > 0.015
        || fabs(next.shellX - old.shellX) > 0.015
        || fabs(next.strain - old.strain) > 0.003
        || fabs(next.strainX - old.strainX) > 0.003
        || fabs(next.stretchX - old.stretchX) > 0.0008
        || fabs(next.tiltAngle - old.tiltAngle) > 0.0005
        || fabs(next.leftStrain - old.leftStrain) > 0.0035
        || fabs(next.centerStrain - old.centerStrain) > 0.0035
        || fabs(next.rightStrain - old.rightStrain) > 0.0035
        || fabs(next.iconLagY - old.iconLagY) > 0.015
        || fabs(next.pillLagY - old.pillLagY) > 0.015
        || fabs(next.iconLagX - old.iconLagX) > 0.015
        || fabs(next.pillLagX - old.pillLagX) > 0.015
        || fabs(next.highlight - old.highlight) > 0.003
        || (dirWeight > 1e-4 && fabs(next.directionBlend - old.directionBlend) * dirWeight > 0.0005)
        || ((rimPeak > 0.004 || strainPeak > 0.005)
            && (fabs(next.highlightX - old.highlightX) > 0.0005
                || fabs(next.originX - old.originX) > 0.0005
                || fabs(next.originY - old.originY) > 0.0005));
}

// Separate visible Dock-body motion from low-amplitude optical/internal tails.
// Layout maintenance (deferred text measurement, badges, native slider commit)
// only needs to wait while the finger is down or the Dock outline is moving.
static inline int DKDockMotionDefersLayout(const DKDockMotion *m) {
    if (!m || m->frame.settled) return 0;
    if (m->held) return 1;
    if (fabs(m->progress.x - m->macroGoal) > 0.004 || fabs(m->progress.v) > 0.04) return 1;
    if (fabs(m->shell.x) > 0.25 || fabs(m->shell.v) > 1.20) return 1;
    if (fabs(m->shellX.x) > 0.25 || fabs(m->shellX.v) > 1.20) return 1;
    double dirWeight = DKDockDirectionBlendVisibleWeight(m->progress.x);
    double dirGoal = m->macroGoal == 0.0 ? 1.0 : 0.0;
    if (dirWeight > 0.02 && fabs(m->frame.directionBlend - dirGoal) * dirWeight > 0.005) return 1;
    return 0;
}

// Saturation limits inertial load, then velocity and displacement are integrated
// from the same acceleration. A substep of at most 1/240 s resolves the stiffest
// contact spring. A release changes its driving force without rewriting x or v.
static inline void DKDockAdvanceAxis(DKDockAxis *axis, double goal, double w, double damping,
                                     double maxV, double maxA, double drivingV, double dt) {
    double k = w * w;
    double c = 2.0 * damping * w;
    double acceleration = DKDockSpringForce(axis->x, goal, axis->v - drivingV, k, c);
    double desiredV = DKDockLimit(axis->v + dt * acceleration, -maxV, maxV);
    double nextV = axis->v + DKDockLimit(desiredV - axis->v, -maxA * dt, maxA * dt);
    axis->a = (nextV - axis->v) / dt;
    axis->x += 0.5 * dt * (axis->v + nextV);
    axis->v = nextV;
}

static inline double DKDockBlend(double from, double to, double dt, double tau) {
    return from + (to - from) * (-expm1(-dt / tau));
}

static inline DKDockTargetSample DKDockSampleAt(const DKDockMotion *m, double time) {
    if (m->sampleCount > 0 && time >= m->samples[m->sampleCount - 1].time)
        return m->samples[m->sampleCount - 1];
    DKDockTargetSample sampled = m->samples[0];
    for (int i = 1; i < m->sampleCount; ++i) {
        DKDockTargetSample a = m->samples[i - 1], b = m->samples[i];
        double denom = b.time - a.time;
        double fraction = denom > 1e-9 ? DKDockLimit((time - a.time) / denom, 0.0, 1.0) : 1.0;
        sampled.target = a.target + fraction * (b.target - a.target);
        sampled.pull = a.pull + fraction * (b.pull - a.pull);
        sampled.pullX = a.pullX + fraction * (b.pullX - a.pullX);
        if (time <= b.time) break;
    }
    return sampled;
}

// A held capsule advances by the live target displacement. Smooth continuous
// drags carry target-velocity awareness inside the braking envelope so fast
// swipes stay glued to the finger, while single-packet jumps and abnormal steps
// remain bounded by the base velocity/acceleration budget.
static inline void DKDockTrackProgress(DKDockMotion *m, double dt, double presentationTime) {
    DKDockAxis *p = &m->progress;
    double target = m->macroGoal;
    m->sampleElapsed += dt;
    // Fade in resampling as touch packets become sparser than display frames.
    // Alternating 80/120 Hz must not move the target by a full packet at once.
    if (m->dirSampleCount >= 3 && m->inputPeriod > 1.10 * dt) {
        double mix = DKDockLimit((m->inputPeriod / dt - 1.10) / 0.70, 0.0, 1.0);
        mix = mix * mix * (3.0 - 2.0 * mix);
        double now = isfinite(presentationTime) ? presentationTime : m->sampleTime + m->sampleElapsed;
        double measured = DKDockSampleAt(m, now - m->inputPeriod).target;
        target -= mix * DKDockLimit(target - measured, -0.028, 0.028);
        if (m->targetDirection > 0) target = fmax(target, m->lastSampledTarget);
        if (m->targetDirection < 0) target = fmin(target, m->lastSampledTarget);
    }
    m->lastSampledTarget = target;
    double gap = target - p->x;
    dt = fmin(dt, 1.0 / 30.0);
    double staleWindow = fmax(0.026, 1.8 * m->inputPeriod);
    if (m->sampleElapsed > staleWindow) {
        m->targetVelocity *= exp(-dt / 0.014);
        m->continuousConfidence *= exp(-dt / 0.018);
    }
    double vFeed = (gap * m->targetVelocity > 0.0) ? (m->continuousConfidence * m->targetVelocity) : 0.0;
    double aMax = m->siriai ? 205.0 : 240.0;
    double vMax = m->siriai ? 6.3 : 10.25;
    double braking = m->siriai ? 280.0 : 340.0;
    if (m->continuousConfidence > 0.001) {
        double contCap = m->siriai ? 10.5 : 16.5;
        vMax = fmax(vMax, fmin(contCap, fabs(m->targetVelocity) + 2.2 * m->continuousConfidence));
        aMax += m->continuousConfidence * (m->siriai ? 310.0 : 390.0);
        braking += m->continuousConfidence * (m->siriai ? 330.0 : 420.0);
    }
    double turnAge = m->visualTime - m->lastTurnTime;
    if (turnAge < 0.065) {
        double energy = fmin(1.0, fmax(fabs(m->fingerAcceleration) / 2200.0, fabs(m->fingerVelocity) / 950.0));
        double gain = energy * (1.0 - turnAge / 0.065);
        aMax += 560.0 * gain;
        braking += 560.0 * gain;
    }
    if (gap * p->v < 0) aMax = braking;
    double tau = m->siriai ? 0.0024 : 0.0034;
    if (m->velocityAdaptive) {
        double liveSpeed = hypot(m->fingerVelocity, m->fingerVelocityX * 0.85);
        double liveTravel = hypot(m->rawY, m->rawX * 0.85);
        double targetRate = DKDockResolveVelocityAdaptiveScale(liveSpeed, liveTravel, m->siriai);
        double rateScale = DKDockBlend(m->adaptiveRateScale > 0.2 ? m->adaptiveRateScale : 1.0, targetRate, dt, 0.028);
        m->adaptiveRateScale = rateScale;
        int expanding = (gap < -1e-5);
        // Crossfade the two responses around normal speed. A hard branch
        // here changed both the time constant and the braking cap mid-drag.
        double mix = DKDockLimit((rateScale - 0.90) / 0.20, 0.0, 1.0);
        mix = mix * mix * (3.0 - 2.0 * mix);
        double slowTau = (m->siriai ? 0.006 : 0.008)
                       + 0.022 * DKDockLimit((1.0 - rateScale) / 0.38, 0.0, 1.0);
        double effRate = expanding ? (1.0 + 0.65 * (rateScale - 1.0)) : rateScale;
        double fastTau = (expanding ? (m->siriai ? 0.0055 : 0.0065)
                                    : (m->siriai ? 0.0024 : 0.0022)) / effRate;
        double expandCap = m->siriai ? 5.8 : 7.4;
        double fastLimit = (expanding ? fmin(expandCap, vMax) : vMax) * effRate;
        tau = slowTau + (fastTau - slowTau) * mix;
        vMax = vMax * (0.44 + 0.56 * rateScale) * (1.0 - mix) + fastLimit * mix;
        aMax *= (0.48 + 0.52 * rateScale) * (1.0 - mix) + (0.82 + 0.38 * effRate) * mix;
        braking *= 1.0 + (0.35 * effRate - 0.15) * mix;
    }
    double distance = fabs(gap);
    double brakeRel = 2.0 * distance / (dt + sqrt(dt * dt + 2.0 * distance / braking));
    double limit = fmin(vMax, fabs(vFeed) + brakeRel);
    double wanted = gap * (-expm1(-dt / tau)) / dt;
    wanted = DKDockLimit(wanted, -limit, limit);
    double previous = p->v;
    p->v += DKDockLimit(wanted - p->v, -aMax * dt, aMax * dt);
    p->a = (p->v - previous) / dt;
    p->x += p->v * dt;
}

static inline void DKDockMotionResetWithStyle(DKDockMotion *m, DKDockPhysicsStyle style, double progress) {
    DKDockMotion zero = {0};
    *m = zero;
    double p = isfinite(progress) ? DKDockLimit(progress, 0.0, 1.0) : 0.0;
    m->style = style;
    m->siriai = (style == DKDockPhysicsStyleSiriai) ? 1 : 0;
    m->velocityAdaptive = 0;
    m->adaptiveRateScale = 1.0;
    m->progress.x = m->frame.progress = m->macroGoal = p;
    m->grip = m->frame.originX = m->frame.highlightX = 0.5;
    m->gripY = m->frame.originY = 0.5;
    m->frame.stretchX = 1.0;
    m->frame.gripZone = DKDockGripZoneCenter;
    m->frame.style = style;
    m->frame.directionBlend = p >= 0.5 ? 0.0 : 1.0;
    m->directionTarget = m->frame.directionBlend;
    m->frame.phase = DKDockRest;
    m->frame.settled = 1;
}

static inline void DKDockMotionSetVelocityAdaptive(DKDockMotion *m, int enabled) {
    if (!m) return;
    m->velocityAdaptive = enabled ? 1 : 0;
    if (!m->velocityAdaptive) m->adaptiveRateScale = 1.0;
}

static inline void DKDockMotionReset(DKDockMotion *m, int siriai, double progress) {
    DKDockMotionResetWithStyle(m, siriai ? DKDockPhysicsStyleSiriai : DKDockPhysicsStyleTikTok, progress);
}

// Changing the preference clears transient deformation while preserving the current gesture and endpoint.
static inline int DKDockMotionSetPhysicsEnabled(DKDockMotion *m, int enabled) {
    if (m->frame.physicsDisabled == !enabled) return 0;
    int held = m->held;
    int keepAdaptive = m->velocityAdaptive;
    double goal = DKDockLimit(m->macroGoal, 0.0, 1.0);
    double position = m->frame.progress;
    double direction = m->frame.directionBlend;
    DKDockMotionResetWithStyle(m, m->style, position);
    m->directionTarget = m->frame.directionBlend = direction;
    m->velocityAdaptive = keepAdaptive;
    m->frame.physicsDisabled = !enabled;
    m->held = held;
    m->macroGoal = goal;
    m->frame.settled = fabs(m->progress.x - goal) < 0.001;
    m->frame.phase = held ? DKDockTracking : (m->frame.settled ? DKDockRest : DKDockRebounding);
    return 1;
}

static inline void DKDockMotionBegin2D(DKDockMotion *m,
                                       double presentedProgress,
                                       double presentedShellX,
                                       double presentedShellY,
                                       double gripX01,
                                       double gripY01) {
    if (m->frame.physicsDisabled) {
        double position = isfinite(presentedProgress) ? presentedProgress : m->frame.progress;
        double direction = m->frame.directionBlend;
        int adaptive = m->velocityAdaptive;
        DKDockMotionResetWithStyle(m, m->style, position);
        m->directionTarget = m->frame.directionBlend = direction;
        m->velocityAdaptive = adaptive;
        m->frame.physicsDisabled = 1;
        m->held = 1;
        m->frame.phase = DKDockTracking;
        return;
    }
    int wasAtRest = m->frame.phase == DKDockRest;
    DKDockStyleParams sp = DKDockParamsForStyle(m->style);
    if (isfinite(presentedProgress))
        m->progress.x = DKDockLimit(presentedProgress, -0.11, 1.11);
    if (isfinite(presentedShellY)) {
        double shift = DKDockLimit(presentedShellY, -7.5, 5.5) - m->shell.x;
        m->shell.x += shift;
        m->icon.x += shift;
        m->pill.x += shift;
    }
    if (isfinite(presentedShellX)) {
        double lim = sp.maxShellX * 1.12;
        double shiftX = DKDockLimit(presentedShellX, -lim, lim) - m->shellX.x;
        m->shellX.x += shiftX;
        m->iconX.x += shiftX;
        m->pillX.x += shiftX;
    }
    m->frame.progress = m->macroGoal = m->grabProgress = m->progress.x;
    m->frame.shellY = m->grabShell = m->shell.x;
    m->frame.shellX = m->grabShellX = m->shellX.x;
    m->lastShellGoal = m->shell.x;
    m->lastShellXGoal = m->shellX.x;
    m->grabStrain = m->frame.strain;
    m->grabStrainX = m->frame.strainX;
    m->grip = isfinite(gripX01) ? DKDockLimit(gripX01, 0.0, 1.0) : 0.5;
    m->gripY = isfinite(gripY01) ? DKDockLimit(gripY01, 0.0, 1.0) : 0.5;
    m->frame.gripZone = DKDockClassifyGripZone(m->grip, m->gripY);
    if (wasAtRest) {
        m->frame.originX = m->frame.highlightX = m->grip;
        m->frame.originY = m->gripY;
        if (m->progress.x == 0.0 || m->progress.x == 1.0)
            m->frame.directionBlend = m->progress.x;
    }
    m->directionTarget = m->frame.directionBlend;
    m->directionReverseTravel = 0.0;
    m->directionDriveSign = 0;
    m->targetVelocity = 0.0;
    m->continuousConfidence = 0.0;
    m->held = 1;
    m->rawY = m->pullY = m->fingerVelocity = m->fingerAcceleration = 0.0;
    m->rawX = m->pullX = m->fingerVelocityX = m->fingerAccelerationX = 0.0;
    m->sampleTime = 0.0;
    m->directionAnchor = 0.0;
    m->sampleCount = m->dirSampleCount = m->targetDirection = 0;
    m->sampleElapsed = m->inputPeriod = 0.0;
    m->lastSampledTarget = m->macroGoal;
    m->grabVisualTime = m->visualTime;
    m->gestureDuration = 0.0;
    m->lastInputTime = m->visualTime;
    m->coastVelocity = 0.0;
    m->coastVelocityX = 0.0;
    m->peakFingerSpeed = 0.0;
    m->releaseSpan = 0.0;
    m->adaptiveRateScale = 1.0;
    m->direction = 0;
    m->lastTurnTime = -1.0;
    m->frame.phase = DKDockContact;
    m->frame.settled = 0;
}

static inline void DKDockMotionBegin(DKDockMotion *m, double presentedProgress,
                                     double presentedShellY, double gripX01) {
    DKDockMotionBegin2D(m, presentedProgress, m->shellX.x, presentedShellY, gripX01, 0.5);
}

static inline void DKDockMotionInput2D(DKDockMotion *m,
                                       double macroTarget,
                                       double translationX,
                                       double translationY,
                                       double velocityX,
                                       double velocityY,
                                       double gripX01,
                                       double gripY01,
                                       double sampleTimestamp) {
    if (!m->held || !isfinite(macroTarget) || !isfinite(translationY)) return;
    if (!isfinite(translationX)) translationX = 0.0;
    if (m->sampleTime > 0.0 && isfinite(sampleTimestamp) && sampleTimestamp < m->sampleTime) return;
    if (m->frame.physicsDisabled) {
        if (isfinite(sampleTimestamp)) m->sampleTime = sampleTimestamp;
        m->macroGoal = DKDockLimit(macroTarget, 0.0, 1.0);
        m->frame.settled = 0;
        return;
    }

    double deltaY = translationY - m->rawY;
    double deltaX = translationX - m->rawX;
    int sameTimestamp = (m->sampleTime > 0.0 && isfinite(sampleTimestamp)
                         && fabs(sampleTimestamp - m->sampleTime) <= 1e-6);
    int hasInterval = m->sampleTime > 0.0 && isfinite(sampleTimestamp) && sampleTimestamp > m->sampleTime + 1e-6;
    double interval = hasInterval ? (sampleTimestamp - m->sampleTime) : 0.0;
    double dt = hasInterval ? DKDockLimit(interval, 0.001, 0.12) : 1.0 / 120.0;

    // Y 轴真实时间戳速度/加速度采样
    if (!sameTimestamp || fabs(deltaY) > 1e-6 || isfinite(velocityY)) {
        double speedY = (hasInterval && interval >= 0.001 && interval <= 0.12 && fabs(deltaY) > 1e-6)
            ? (deltaY / dt)
            : (isfinite(velocityY) ? velocityY : (sameTimestamp ? m->fingerVelocity : deltaY / dt));
        speedY = DKDockLimit(speedY, -2500.0, 2500.0);
        double lastVY = m->fingerVelocity;
        m->fingerVelocity = sameTimestamp ? DKDockBlend(lastVY, speedY, 1.0 / 240.0, 0.014)
                                          : DKDockBlend(lastVY, speedY, dt, 0.014);
        if (!sameTimestamp) {
            m->fingerAcceleration = DKDockLimit((m->fingerVelocity - lastVY) / dt, -18000.0, 18000.0);
        }
    }

    // X 轴真实时间戳速度/加速度采样（双轴独立保留，斜向手势保留完整 X/Y 分量）
    if (!sameTimestamp || fabs(deltaX) > 1e-6 || isfinite(velocityX)) {
        double speedX = (hasInterval && interval >= 0.001 && interval <= 0.12 && fabs(deltaX) > 1e-6)
            ? (deltaX / dt)
            : (isfinite(velocityX) ? velocityX : (sameTimestamp ? m->fingerVelocityX : deltaX / dt));
        speedX = DKDockLimit(speedX, -2800.0, 2800.0);
        double lastVX = m->fingerVelocityX;
        m->fingerVelocityX = sameTimestamp ? DKDockBlend(lastVX, speedX, 1.0 / 240.0, 0.014)
                                           : DKDockBlend(lastVX, speedX, dt, 0.014);
        if (!sameTimestamp) {
            m->fingerAccelerationX = DKDockLimit((m->fingerVelocityX - lastVX) / dt, -20000.0, 20000.0);
        }
    }
    double combinedInstSpeed = hypot(m->fingerVelocity, m->fingerVelocityX * 0.85);
    if (combinedInstSpeed > m->peakFingerSpeed) {
        m->peakFingerSpeed = combinedInstSpeed;
    } else {
        m->peakFingerSpeed = DKDockBlend(m->peakFingerSpeed, combinedInstSpeed, dt, 0.085);
    }

    double target = DKDockLimit(macroTarget, -0.06, 1.05);
    double change = target - m->macroGoal;
    int direction = change > 0.0 ? 1 : (change < 0.0 ? -1 : 0);
    int reversedDir = (direction && m->targetDirection && direction != m->targetDirection);
    if (interval > 0.085) {
        m->sampleCount = 0;
        m->dirSampleCount = 0;
        m->lastSampledTarget = m->progress.x;
        m->targetVelocity = 0.0;
        m->continuousConfidence = 0.0;
    } else if (reversedDir) {
        // Gentle up/down reversal: reset monotonic target window (dirSampleCount) cleanly
        // while preserving sample ring buffer (sampleCount) so pull/pullX lookback never jumps.
        m->dirSampleCount = 0;
        m->lastSampledTarget = m->progress.x;
        m->targetVelocity = 0.0;
        m->continuousConfidence *= 0.65;
    }
    if (hasInterval && interval >= 1.0 / 240.0 && interval <= 1.0 / 24.0) {
        double rawRate = change / interval;
        int highSpeedSwipe = (interval <= 1.0 / 48.0 && fabs(deltaY) >= 8.0 && fabs(m->fingerVelocity) >= 420.0);
        double maxStep = highSpeedSwipe ? (m->siriai ? 0.38 : 0.54) : (m->siriai ? 0.16 : 0.24);
        double maxRate = highSpeedSwipe ? (m->siriai ? 22.0 : 34.0) : (m->siriai ? 9.5 : 13.5);
        double slopeBound = (m->siriai ? 0.018 : 0.028) * fmax(fabs(deltaY), 0.5) + 0.018;
        int gentleMicroMove = (fabs(change) <= 0.045 && fabs(rawRate) <= 2.4 && m->dirSampleCount >= 1);
        int fastSwipeMove = (highSpeedSwipe && fabs(change) <= slopeBound);
        int consistent = fabs(change) <= maxStep && fabs(rawRate) <= maxRate
            && fabs(change) <= slopeBound
            && (interval <= 1.0 / 42.0 || m->dirSampleCount >= 2 || gentleMicroMove || fastSwipeMove);
        if (consistent) {
            if (m->continuousConfidence <= 0.001 || m->targetVelocity * rawRate < 0.0) {
                m->targetVelocity = rawRate;
            } else {
                m->targetVelocity = DKDockBlend(m->targetVelocity, rawRate, interval, highSpeedSwipe ? 0.005 : 0.008);
            }
            m->continuousConfidence = DKDockBlend(m->continuousConfidence, 1.0, interval, highSpeedSwipe ? 0.009 : 0.014);
        } else {
            // 轻微触控抖动时柔和衰减而非骤砍 55%，彻底消除微上提/微下拉起手阶段的速度台阶顿挫。
            m->targetVelocity *= 0.75;
            m->continuousConfidence *= 0.75;
        }
    } else if (hasInterval && interval > 1.0 / 24.0 && interval <= 0.085) {
        // 视频流翻页预热偶发 1~2 帧触控合并（42..85ms）时平滑衔接速度，杜绝骤然清零造成的滚动卡顿。
        double rawRate = DKDockLimit(change / interval, m->siriai ? -8.0 : -11.0, m->siriai ? 8.0 : 11.0);
        m->targetVelocity = DKDockBlend(m->targetVelocity * 0.78, rawRate, interval, 0.024);
        m->continuousConfidence *= 0.78;
    } else if (sameTimestamp) {
        // 同一 UIEvent 时间戳内预接触向 UIPanGestureRecognizer 交接或合并回调：保留已建立的跟手速度与置信度，严禁清零顿挫。
    } else if (!hasInterval || interval > 0.085) {
        m->targetVelocity = 0.0;
        m->continuousConfidence = 0.0;
    }
    if (direction) m->targetDirection = direction;
    m->pullY = DKDockLimit(m->pullY + deltaY, -48.0, 48.0);
    m->pullX = DKDockLimit(m->pullX + deltaX, -140.0, 140.0);

    if (interval >= 1.0 / 240.0 && interval <= 0.085) {
        m->inputPeriod = fmax(fmin(interval, 1.0 / 24.0), m->inputPeriod * exp(-interval / 0.45));
    } else if (interval > 0.085) m->inputPeriod = 0.0;
    if (isfinite(sampleTimestamp) && sampleTimestamp > 0.0) {
        if (m->sampleCount && sampleTimestamp == m->samples[m->sampleCount - 1].time)
            --m->sampleCount;
        if (m->sampleCount == 5) {
            for (int i = 1; i < 5; ++i) m->samples[i - 1] = m->samples[i];
            --m->sampleCount;
        }
        m->samples[m->sampleCount++] = (DKDockTargetSample){sampleTimestamp, target, m->pullY, m->pullX};
        if (m->dirSampleCount < 5) m->dirSampleCount++;
    }
    m->sampleElapsed = 0.0;
    if (isfinite(sampleTimestamp)) m->sampleTime = sampleTimestamp;
    m->lastInputTime = m->visualTime;
    m->macroGoal = target;
    m->rawY = translationY;
    m->rawX = translationX;
    if (isfinite(gripX01)) m->grip = DKDockLimit(gripX01, 0.0, 1.0);
    if (isfinite(gripY01)) m->gripY = DKDockLimit(gripY01, 0.0, 1.0);
    m->frame.gripZone = DKDockClassifyGripZone(m->grip, m->gripY);

    if (fabs(deltaY) > 1e-6) {
        int driveSign = deltaY > 0.0 ? 1 : -1;
        if (driveSign != m->directionDriveSign) {
            m->directionDriveSign = driveSign;
            m->directionReverseTravel = 0.0;
        }
        double prevTravel = m->directionReverseTravel;
        m->directionReverseTravel += fabs(deltaY);
        double midTravel = 0.5 * (prevTravel + m->directionReverseTravel);
        double rampT = DKDockLimit((midTravel - 0.6) / 9.4, 0.0, 1.0);
        double ramp = 0.12 + 0.88 * rampT * rampT * (3.0 - 2.0 * rampT);
        double span = m->siriai ? 34.0 : 28.0;
        double step = (fabs(deltaY) / span) * ramp;
        double dirGoal = driveSign > 0 ? 1.0 : 0.0;
        double remaining = dirGoal - m->directionTarget;
        if (fabs(remaining) <= step) m->directionTarget = dirGoal;
        else m->directionTarget += copysign(step, remaining);
    }

    double signedTravel = translationY - m->directionAnchor;
    if ((!m->direction && fabs(signedTravel) >= 0.12)
        || (m->direction && m->direction * signedTravel <= -0.55)) {
        if (m->direction) m->lastTurnTime = m->visualTime;
        m->frame.phase = m->direction ? DKDockReversing : DKDockTracking;
        m->direction = signedTravel < 0.0 ? -1 : 1;
        m->directionAnchor = translationY;
    } else if (m->direction * signedTravel > 0.0) {
        m->directionAnchor = translationY;
    } else if (fabs(deltaX) >= 0.12 && m->frame.phase == DKDockContact) {
        m->frame.phase = DKDockTracking;
    }
    m->frame.settled = 0;
}

static inline void DKDockMotionInput(DKDockMotion *m, double macroTarget, double translationY,
                                     double velocityY, double gripX01, double sampleTimestamp) {
    DKDockMotionInput2D(m, macroTarget, m->rawX, translationY, 0.0, velocityY, gripX01, m->gripY, sampleTimestamp);
}

static inline void DKDockMotionRelease2D(DKDockMotion *m, double endpoint,
                                         double velocityX, double velocityY, int cancelled) {
    m->held = 0;
    m->macroGoal = endpoint >= 0.5 ? 1.0 : 0.0;
    if (m->frame.physicsDisabled) {
        m->frame.settled = fabs(m->progress.x - m->macroGoal) < 0.00001;
        m->frame.phase = m->frame.settled ? DKDockRest : DKDockRebounding;
        return;
    }
    double speedY = isfinite(velocityY) ? DKDockLimit(velocityY, -2500.0, 2500.0) : m->fingerVelocity;
    double speedX = isfinite(velocityX) ? DKDockLimit(velocityX, -2800.0, 2800.0) : m->fingerVelocityX;
    if (cancelled) {
        speedY *= 0.32;
        speedX *= 0.28;
    }
    m->releaseSpeed = fabs(speedY);
    m->releaseSpeedX = fabs(speedX);
    m->coastVelocity = speedY;
    m->coastVelocityX = speedX;
    m->releaseSpan = fabs(m->macroGoal - m->progress.x);
    if (m->velocityAdaptive) {
        double effSpeed = fmax(hypot(speedY, speedX * 0.85), m->peakFingerSpeed * (cancelled ? 0.45 : 0.82));
        double effTravel = hypot(m->rawY, m->rawX * 0.85);
        m->adaptiveRateScale = DKDockResolveVelocityAdaptiveScale(effSpeed, effTravel, m->siriai);
        // 快拉松手顺向注入克制平滑初速，保证展开/收起完整播放多帧液态过渡动画而非单帧跳变。
        double gap = m->macroGoal - m->progress.x;
        if (!cancelled && fabs(gap) > 0.05 && m->adaptiveRateScale > 1.06) {
            double toward = gap > 0.0 ? 1.0 : -1.0;
            double maxCarry = (gap < 0.0) ? (m->siriai ? 3.0 : 3.5) : (m->siriai ? 3.4 : 4.2);
            double carry = DKDockLimit((m->adaptiveRateScale - 1.0) * (m->siriai ? 3.2 : 3.8) * fmin(1.0, fabs(gap) * 1.8), 0.0, maxCarry);
            if (m->progress.v * toward < carry) {
                m->progress.v = toward * carry;
            }
        } else if (m->adaptiveRateScale < 0.88) {
            double cap = (m->siriai ? 2.1 : 2.5) * m->adaptiveRateScale;
            m->progress.v = DKDockLimit(m->progress.v, -cap, cap);
        }
    } else {
        m->adaptiveRateScale = 1.0;
        double gap = m->macroGoal - m->progress.x;
        if (!cancelled && fabs(gap) > 0.05 && (-speedY * (gap > 0.0 ? 1.0 : -1.0)) > 95.0) {
            double toward = gap > 0.0 ? 1.0 : -1.0;
            double naturalCarry = DKDockLimit((-speedY * toward - 95.0) / 305.0, 0.0, m->siriai ? 2.6 : 3.2)
                                * fmin(1.0, fabs(gap) * 2.0);
            if (m->progress.v * toward < naturalCarry) {
                m->progress.v = toward * naturalCarry;
            }
        }
    }
    // 快速横推时按边界剩余弹性空间平滑缓冲释放初速，消除靠近 maxShellX 时的硬撞墙骤停并保持 60/120Hz 严格一致
    if (fabs(speedX) > 140.0) {
        DKDockStyleParams sp = DKDockParamsForStyle(m->style);
        double xRatio = (m->shellX.x * speedX > 0.0)
            ? DKDockLimit(fabs(m->shellX.x) / fmax(1.0, sp.maxShellX), 0.0, 1.0)
            : 0.0;
        double headroom = 1.0 - 0.58 * xRatio * xRatio;
        double injectedV = DKDockLimit(speedX * sp.flickGainX * 4.5 * headroom, -180.0, 180.0);
        if (m->shellX.v * injectedV <= 0.0 || fabs(injectedV) > fabs(m->shellX.v)) {
            m->shellX.v = injectedV;
        }
    }
    m->releaseStrain = fmin(1.0, 3.0 * fmax(fabs(m->frame.strain), fabs(m->frame.strainX)));
    m->frame.phase = (fabs(m->coastVelocity) >= 110.0 || fabs(m->coastVelocityX) >= 160.0)
        ? DKDockCoasting : DKDockRebounding;
    m->frame.settled = 0;
}

static inline void DKDockMotionRelease(DKDockMotion *m, double endpoint, double velocityY, int cancelled) {
    DKDockMotionRelease2D(m, endpoint, m->fingerVelocityX, velocityY, cancelled);
}

// A quadratic Bezier cross-section interpolates the left, center and right
// spring samples. Its slope is continuous across the selected pill and rim.
static inline double DKDockEdgeOffset(DKDockFrame frame, double x01, int bottom) {
    double x = DKDockLimit(x01, 0.0, 1.0), a = 1.0 - x;
    double local = a * a * frame.leftStrain + 2.0 * a * x * frame.centerStrain + x * x * frame.rightStrain;
    return local * (bottom ? 0.75 : -2.35);
}

static inline int DKDockAxisQuiet(DKDockAxis a, double goal, double positionEpsilon, double velocityEpsilon) {
    return fabs(a.x - goal) < positionEpsilon && fabs(a.v) < velocityEpsilon;
}

static inline DKDockFrame DKDockMotionStepTimed(DKDockMotion *m, double realDt, double presentationTime) {
    DKDockFrame *f = &m->frame;
    if (!isfinite(realDt) || realDt <= 0.0 || f->settled) return *f;
    double elapsed = fmin(realDt, 0.25);
    if (m->frame.physicsDisabled) {
        double p = m->held ? m->macroGoal : DKDockBlend(m->progress.x, m->macroGoal, elapsed, 0.055);
        int reached = fabs(p - m->macroGoal) < 0.001;
        f->progress = m->progress.x = reached ? m->macroGoal : p;
        f->settled = reached;
        f->phase = m->held ? DKDockTracking : (reached ? DKDockRest : DKDockRebounding);
        return *f;
    }
    int steps = (int)ceil(elapsed * 240.0 - 1e-10);
    if (steps < 1) steps = 1;
    double h = elapsed / steps;
    DKDockStyleParams sp = DKDockParamsForStyle(m->style);
    int siri = (m->style == DKDockPhysicsStyleSiriai) ? 1 : 0;
    double speedMix = fmin(m->releaseSpeed / 1150.0, 1.0);
    double macroW = sp.macroOmegaBase + 1.8 * speedMix;
    double macroZ = sp.macroZetaBase - 0.016 * speedMix;
    double rateScale = (m->velocityAdaptive && isfinite(m->adaptiveRateScale) && m->adaptiveRateScale > 0.2)
        ? m->adaptiveRateScale : 1.0;
    if (m->velocityAdaptive) {
        macroW *= rateScale;
        if (rateScale < 1.0) {
            // 慢划过渡更柔顺舒展。
            macroZ = fmin(0.90, macroZ + 0.10 * (1.0 - rateScale));
        } else {
            macroZ = fmax(siri ? 0.71 : 0.70, macroZ - 0.020 * (rateScale - 1.0));
        }
    }
    if (m->held) DKDockTrackProgress(m, elapsed, presentationTime);
    double displayTime = isfinite(presentationTime) ? presentationTime : m->sampleTime + m->sampleElapsed;

    double moved = fabs(m->macroGoal - m->grabProgress);
    double u = DKDockLimit((moved - (siri ? 0.045 : 0.030)) / (siri ? 0.36 : 0.50), 0.0, 1.0);
    // C2 五次平滑过渡：微提/微拉交接给宏观收缩时二阶导数为零，绝无加速顿挫感。
    double handoff = 1.0 - u * u * u * (u * (u * 6.0 - 15.0) + 10.0);
    double shellGoal = 0.0, strainGoal = 0.0;
    double shellXGoal = 0.0, strainXGoal = 0.0;
    double directionGoal = m->held
        ? m->directionTarget
        : (m->macroGoal == 0.0 ? 1.0 : 0.0);
    double directionTau = m->held
        ? (siri ? 0.020 : 0.016)
        : (siri ? 0.070 : 0.054);
    double iconGoal = 0.0, pillGoal = 0.0;
    double iconXGoal = 0.0, pillXGoal = 0.0;

    for (int step = 0; step < steps; ++step) {
        m->visualTime += h;
        if (m->held) m->gestureDuration = m->visualTime - m->grabVisualTime;

        double load = 0.0, contactDrive = 0.0;
        double loadX = 0.0, contactDriveX = 0.0;
        if (m->held) {
            double pull = m->pullY;
            double pullX = m->pullX;
            // Cadence-invariant C1 smoothstep fade-in over gestureDuration (identical at 30/60/120Hz):
            // eliminates the sampleCount 1->2 backward jump at touch onset, while preserving sample history
            // across gentle up/down reversals so micro-oscillations have zero sawtooth or contactDrive spikes.
            if (m->sampleCount >= 2 && m->inputPeriod > 0.0) {
                double ramp = DKDockLimit((m->gestureDuration - m->inputPeriod) / fmax(0.016, 2.0 * m->inputPeriod), 0.0, 1.0);
                double pullMix = ramp * ramp * (3.0 - 2.0 * ramp);
                if (pullMix > 1e-6) {
                    double time = displayTime - (steps - step - 1) * h - m->inputPeriod;
                    DKDockTargetSample smp = DKDockSampleAt(m, time);
                    pull -= pullMix * DKDockLimit(pull - smp.pull, -1.2, 1.2);
                    pullX -= pullMix * DKDockLimit(pullX - smp.pullX, -2.4, 2.4);
                }
            }
            // Y 轴非线性接触弹性：拓宽微幅线性顺应区（3.0 -> 4.6pt），使微微上提/下拉全程丝滑连贯不发木
            load = tanh(-pull / sp.pullScaleY);
            double compliance = 1.0 - load * load;
            double elastic = -sp.elasticY1 * load - sp.elasticY2 * load * load;
            elastic += ((siri ? 0.84 : 0.78) * tanh(pull / 3.0) + 0.24 * tanh(pull / 11.0)) * compliance;
            shellGoal = DKDockLimit((m->grabShell + elastic) * handoff, -5.8, 4.2);
            double rawDriveY = 0.72 * handoff * compliance * (shellGoal - m->lastShellGoal) / h;
            contactDrive = DKDockLimit(rawDriveY, -28.0, 28.0);
            m->lastShellGoal = shellGoal;

            // X 轴双轴橡皮筋位移（紧跟手指、靠近边界阻力渐增、绝不越界）
            double rawScaledX = m->grabShellX + pullX * sp.followRatioX;
            shellXGoal = DKDockRubberBand(rawScaledX, sp.linearZoneX, sp.maxShellX);
            loadX = tanh(shellXGoal / fmax(1.0, sp.maxShellX * 0.62));
            double complianceX = 1.0 - 0.72 * loadX * loadX;
            contactDriveX = DKDockLimit(0.78 * complianceX * (shellXGoal - m->lastShellXGoal) / h, -72.0, 72.0);
            m->lastShellXGoal = shellXGoal;
        }

        double age = m->visualTime - m->lastInputTime;
        if (!m->held || age > 0.042) {
            m->fingerVelocity *= exp(-h / 0.038);
            m->fingerAcceleration *= exp(-h / 0.022);
            m->fingerVelocityX *= exp(-h / 0.038);
            m->fingerAccelerationX *= exp(-h / 0.022);
        }
        double coast = m->coastVelocity;
        m->coastVelocity *= exp(-h / (siri ? 0.042 : 0.038));
        double coastX = m->coastVelocityX;
        m->coastVelocityX *= exp(-h / sp.coastTauX);

        double gap = m->macroGoal - m->progress.x;
        double driveCap = siri ? 1.10 : 1.65;
        double drive = (!m->held && gap * coast < 0.0)
            ? DKDockLimit(-coast / (siri ? 1150.0 : 680.0), -driveCap, driveCap) * fmin(1.0, fabs(gap) * 3.8) : 0.0;
        if (!m->held) {
            double v = m->progress.v;
            double room = v > 0.0 ? 1.035 - m->progress.x : m->progress.x + 0.045;
            double braking = v * v / (2.0 * fmax(0.0003, room));
            double normalLimit = siri ? 77.0 : 108.0;
            double hardBrakeThreshold = normalLimit * 1.32;
            if (braking > hardBrakeThreshold) {
                double limit = fmin(siri ? 1750.0 : 2000.0, braking);
                double duration = fmin(h, fabs(v) / limit);
                double next = v - copysign(limit * duration, v);
                m->progress.x += 0.5 * (v + next) * duration;
                m->progress.a = (next - v) / h;
                m->progress.v = next;
            } else {
                double releaseMaxV = (siri ? 4.4 : 5.8) * rateScale;
                double baseAccel = normalLimit * (m->velocityAdaptive ? fmax(0.55, rateScale * 1.15) : 1.0);
                double smoothBrake = fmax(baseAccel, normalLimit + fmax(0.0, braking - normalLimit * 0.72) * 0.75);
                double adaptAccelLimit = fmin(siri ? 1750.0 : 2000.0, smoothBrake);
                if (gap * v > 0.0 && fabs(v) > releaseMaxV) {
                    releaseMaxV = fmin((siri ? 7.8 : 10.5) * fmax(1.0, rateScale), fabs(v));
                }
                DKDockAdvanceAxis(&m->progress, m->macroGoal, macroW, macroZ,
                                  releaseMaxV, adaptAccelLimit, drive * rateScale, h);
            }
        }

        // Y 轴弹性壳体积分（持指期灵动跟手、松手期鲜明单呼吸 Q 弹回正）
        DKDockAdvanceAxis(&m->shell, shellGoal, m->held ? sp.shellHeldW : sp.shellFreeW,
                          m->held ? 0.94 : sp.shellFreeZ, siri ? 56.0 : 76.0, siri ? 1500.0 : 2100.0,
                          m->held ? contactDrive : DKDockLimit(coast * m->releaseStrain * 0.020, -16.0, 16.0), h);

        // X 轴双轴水平弹性积分（松手时靠近边界动态提升回复刚度，保证安全区域内平滑减速回弹）
        double xRatio = fmin(1.0, fabs(m->shellX.x) / fmax(1.0, sp.maxShellX));
        double boundaryStiffBoost = m->held ? 1.0 : (1.0 + 0.95 * xRatio * xRatio);
        double freeDriveX = DKDockLimit(coastX * sp.flickGainX * (1.0 - 0.85 * xRatio * xRatio), -48.0, 48.0);
        DKDockAdvanceAxis(&m->shellX, shellXGoal,
                          (m->held ? sp.heldOmegaX : sp.freeOmegaX) * boundaryStiffBoost,
                          m->held ? sp.heldZetaX : sp.freeZetaX,
                          190.0, 4200.0,
                          m->held ? contactDriveX : freeDriveX, h);
        // 绝对安全护栏：任何极端瞬时速度均不允许离开安全布局区，柔和停泊无硬反弹跳变
        if (fabs(m->shellX.x) > sp.maxShellX) {
            m->shellX.x = copysign(sp.maxShellX, m->shellX.x);
            if (m->shellX.x * m->shellX.v > 0.0) m->shellX.v = 0.0;
        }

        f->originX = DKDockBlend(f->originX, m->grip, h, siri ? 0.065 : 0.043);
        f->originY = DKDockBlend(f->originY, m->gripY, h, siri ? 0.065 : 0.043);

        // Y 轴形变张力
        double heldStrain = m->held ? (m->grabStrain + load) * handoff : 0.0;
        double rateWeight = handoff * fmin(1.0, fabs(load) * 4.0);
        double dynamicStrain = m->held ? -rateWeight * ((siri ? 0.075 : 0.105) * tanh(m->fingerVelocity / 650.0)
                                          + (siri ? 0.02 : 0.035) * tanh(m->fingerAcceleration / 8000.0)) : 0.0;
        strainGoal = DKDockLimit(heldStrain + dynamicStrain, -1.0, 1.0);
        f->strain = DKDockBlend(f->strain, strainGoal, h, m->held ? (siri ? 0.028 : 0.018) : (siri ? 0.096 : 0.078));

        // X 轴形变张力（微拉与快速推动同步驱动玻璃拉伸）
        double normShellX = DKDockLimit(m->shellX.x / fmax(1.0, sp.maxShellX), -1.0, 1.0);
        double dynStrainX = m->held
            ? (0.12 * tanh(m->fingerVelocityX / 900.0))
            : (0.16 * tanh(m->shellX.v / 65.0));
        strainXGoal = DKDockLimit(normShellX + dynStrainX, -1.0, 1.0);
        f->strainX = DKDockBlend(f->strainX, strainXGoal, h, m->held ? sp.nearTau : (sp.farTau * 1.35));

        // 三点水平波浪（左侧受力左先动右延迟、右侧受力严格镜像、中央均衡）
        double *samples[] = { &f->leftStrain, &f->centerStrain, &f->rightStrain };
        for (int i = 0; i < 3; ++i) {
            double posX = 0.5 * i;
            double distance = fabs(posX - f->originX);
            double weight = 0.16 + 0.84 * exp(-distance * distance / sp.sigmaSq);
            double tau = sp.nearTau + distance * sp.farTau;
            // 水平受力向拉动一侧施加连续耦合形变
            double lateralSign = (i == 0) ? -1.0 : ((i == 2) ? 1.0 : 0.0);
            double lateralCoupling = 0.24 * f->strainX * lateralSign;
            *samples[i] = DKDockBlend(*samples[i], (f->strain + lateralCoupling) * weight, h, tau);
        }

        // 四角 2D 连续力场（边角受力同时产生水平与垂直连续形变）
        double cornerX[4] = { 0.0, 1.0, 0.0, 1.0 };
        double cornerY[4] = { 0.0, 0.0, 1.0, 1.0 };
        double *corners[4] = { &f->topLeftStrain, &f->topRightStrain, &f->bottomLeftStrain, &f->bottomRightStrain };
        double combinedLoad = hypot(f->strain, f->strainX);
        for (int c = 0; c < 4; ++c) {
            double dxC = cornerX[c] - f->originX;
            double dyC = cornerY[c] - f->originY;
            double d2 = dxC * dxC + 0.55 * dyC * dyC;
            double wC = 0.14 + 0.86 * exp(-d2 / (sp.sigmaSq * 1.35));
            double tauC = sp.nearTau + sqrt(d2) * sp.farTau;
            double signedForce = f->strain * (cornerY[c] < 0.5 ? 1.0 : -0.45)
                               + f->strainX * (cornerX[c] < 0.5 ? -0.65 : 0.65);
            double targetC = DKDockLimit(signedForce * wC + 0.12 * combinedLoad * wC, -1.0, 1.0);
            *corners[c] = DKDockBlend(*corners[c], targetC, h, tauC);
        }

        // 图标与选中胶囊双轴弹性惯性滞后（鲜明悬浮质量感，视觉层解耦、不改变点击热区）
        iconGoal = m->shell.x - (siri ? 0.24 : 0.34) * f->strain;
        pillGoal = m->shell.x + (siri ? 0.24 : 0.32) * f->strain;
        DKDockAdvanceAxis(&m->icon, iconGoal, siri ? 30.0 : 36.0, 0.82, 85.0, 2400.0, 0.0, h);
        DKDockAdvanceAxis(&m->pill, pillGoal, siri ? 25.0 : 30.0, 0.78, 85.0, 2400.0, 0.0, h);

        double sideLeverX = (f->originX - 0.5) * 2.0;
        double sSmooth = sqrt(f->strain * f->strain + 0.0016) - 0.04;
        double verticalResponse = tanh(sSmooth / 0.22);
        double pillDriveX = m->held ? contactDriveX : freeDriveX;
        double horizIntent = DKDockLimit(0.55 * tanh(f->strainX / 0.36) + 0.45 * (shellXGoal / fmax(1.0, sp.maxShellX)), -1.0, 1.0);
        double pillOmegaX = (m->held ? sp.heldOmegaX : sp.freeOmegaX) * boundaryStiffBoost;
        double pillZetaX = m->held ? sp.heldZetaX : fmax(0.84, sp.freeZetaX);
        iconXGoal = m->shellX.x - sp.iconLagGainX * m->shellX.x + 0.65 * sideLeverX * verticalResponse;
        pillXGoal = shellXGoal + sp.pillLagGainX * (5.6 * horizIntent + 10.2 * sideLeverX * verticalResponse);
        DKDockAdvanceAxis(&m->iconX, iconXGoal, siri ? 28.0 : 35.0, 0.84, 120.0, 3200.0, 0.0, h);
        DKDockAdvanceAxis(&m->pillX, pillXGoal, pillOmegaX, pillZetaX, 190.0, 4200.0, pillDriveX, h);

        f->highlightX = DKDockBlend(f->highlightX, DKDockLimit(f->originX + 0.16 * f->strainX, 0.0, 1.0),
                                    h, siri ? 0.050 : 0.031);
        f->directionBlend = DKDockBlend(f->directionBlend, directionGoal, h, directionTau);
    }

    f->progress = m->progress.x;
    f->velocity = m->progress.v;
    f->acceleration = m->progress.a;
    f->shellY = m->shell.x;
    f->shellVelocity = m->shell.v;
    f->shellAcceleration = m->shell.a;
    f->shellX = m->shellX.x;
    f->shellVelocityX = m->shellX.v;
    f->shellAccelerationX = m->shellX.a;
    f->fingerY = m->rawY;
    f->fingerVelocity = m->fingerVelocity;
    f->fingerAcceleration = m->fingerAcceleration;
    f->fingerX = m->rawX;
    f->fingerVelocityX = m->fingerVelocityX;
    f->fingerAccelerationX = m->fingerAccelerationX;
    f->gestureDuration = m->gestureDuration;
    f->dragAngle = (fabs(m->rawX) > 1e-4 || fabs(m->rawY) > 1e-4) ? atan2(m->rawY, m->rawX) : 0.0;
    f->style = m->style;

    f->iconLagY = 1.4 * tanh((m->icon.x - m->shell.x) / 1.4);
    f->pillLagY = 1.7 * tanh((m->pill.x - m->shell.x) / 1.7);
    f->iconLagX = 2.6 * tanh((m->iconX.x - m->shellX.x) / 2.6);
    f->pillLagX = 2.8 * tanh((m->pillX.x - m->shellX.x) / 2.8);
    // 水平弹性拉伸与连续边角微倾（始终柔和且无突变）
    f->stretchX = 1.0 + sp.stretchGainX * fabs(f->strainX);
    double leverX = (f->originX - 0.5) * 2.0; // [-1, +1]
    double leverY = (f->originY - 0.5) * 2.0; // [-1, +1]
    double rawTilt = (0.65 * leverX * f->strain + 0.55 * leverY * f->strainX) * sp.cornerTiltMax;
    f->tiltAngle = DKDockLimit(rawTilt, -sp.cornerTiltMax, sp.cornerTiltMax);

    double totalStrain = fmin(1.0, hypot(f->strain, f->strainX));
    double totalShellSpeed = hypot(f->shellVelocity, f->shellVelocityX * 0.65);
    f->highlight = DKDockLimit(0.78 * totalStrain + 0.15 * totalShellSpeed / 45.0
                               + 0.07 * fabs(f->velocity) / 3.5, 0.0, 1.0);

    if (m->held && f->phase == DKDockReversing) {
        int macroLeads = handoff < 0.4 || fabs(m->macroGoal - f->progress) > 0.025;
        int turned = macroLeads ? m->direction * f->velocity < -0.015
                                : m->direction * f->shellVelocity > 0.02;
        if (turned) f->phase = DKDockTracking;
    }
    if (!m->held) {
        if (f->phase == DKDockCoasting && fabs(m->coastVelocity) < 75.0 && fabs(m->coastVelocityX) < 90.0)
            f->phase = DKDockRebounding;
        if (f->phase == DKDockRebounding && fabs(f->progress - m->macroGoal) < 0.035
            && fabs(f->velocity) < 0.28 && fabs(f->shellY) < 0.42 && fabs(f->shellX) < 0.45)
            f->phase = DKDockSettling;
    }

    int progressQuiet = DKDockAxisQuiet(m->progress, m->macroGoal,
                                        m->held ? 0.00016 : 0.00045,
                                        m->held ? 0.003 : 0.008);
    int shellQuiet = DKDockAxisQuiet(m->shell, shellGoal,
                                     m->held ? 0.003 : 0.008,
                                     m->held ? 0.045 : 0.085)
        && DKDockAxisQuiet(m->shellX, shellXGoal,
                           m->held ? 0.004 : 0.010,
                           m->held ? 0.055 : 0.100);
    int childrenQuiet = DKDockAxisQuiet(m->icon, iconGoal, m->held ? 0.003 : 0.008, m->held ? 0.045 : 0.085)
        && DKDockAxisQuiet(m->pill, pillGoal, m->held ? 0.003 : 0.008, m->held ? 0.045 : 0.085)
        && DKDockAxisQuiet(m->iconX, iconXGoal, m->held ? 0.004 : 0.010, m->held ? 0.055 : 0.100)
        && DKDockAxisQuiet(m->pillX, pillXGoal, m->held ? 0.004 : 0.010, m->held ? 0.055 : 0.100);
    double dirWeight = DKDockDirectionBlendVisibleWeight(f->progress);
    int directionQuiet = (!m->held && progressQuiet && dirWeight < 0.004)
        || fabs(f->directionBlend - directionGoal) < 0.0005;
    int opticsVisible = f->highlight > 0.004 || fabs(f->strain) > 0.004 || fabs(f->strainX) > 0.004;
    int originQuiet = !opticsVisible
        || (fabs(f->originX - m->grip) < 0.0005 && fabs(f->originY - m->gripY) < 0.0005
            && fabs(f->highlightX - DKDockLimit(m->grip + 0.16 * strainXGoal, 0.0, 1.0)) < 0.001);
    int strainQuiet = fabs(f->strain - strainGoal) < (m->held ? 0.0005 : 0.004)
        && fabs(f->strainX - strainXGoal) < (m->held ? 0.0006 : 0.0045);

    if (progressQuiet && shellQuiet && childrenQuiet && strainQuiet && directionQuiet && originQuiet
        && fabs(m->coastVelocity) < 0.15 && fabs(m->coastVelocityX) < 0.20
        && fabs(m->fingerVelocity) < 0.15 && fabs(m->fingerVelocityX) < 0.20) {
        double *samples[] = { &f->leftStrain, &f->centerStrain, &f->rightStrain };
        double edgeEps = m->held ? 0.0006 : 0.0045;
        int quiet = 1;
        for (int i = 0; i < 3; ++i) {
            double distance = 0.5 * i - m->grip;
            double lateralSign = (i == 0) ? -1.0 : ((i == 2) ? 1.0 : 0.0);
            double final = (strainGoal + 0.24 * strainXGoal * lateralSign)
                         * (0.16 + 0.84 * exp(-distance * distance / sp.sigmaSq));
            if (fabs(*samples[i] - final) > edgeEps) quiet = 0;
        }
        if (quiet) {
            f->settled = 1;
            if (m->held && f->phase == DKDockReversing) f->phase = DKDockTracking;
            if (!m->held) {
                double p = m->macroGoal;
                DKDockPhysicsStyle keepStyle = m->style;
                int keepAdaptive = m->velocityAdaptive;
                DKDockMotionResetWithStyle(m, keepStyle, p);
                m->velocityAdaptive = keepAdaptive;
                m->frame.directionBlend = directionGoal;
                m->directionTarget = directionGoal;
            }
        }
    }
    return m->frame;
}

static inline DKDockFrame DKDockMotionStep(DKDockMotion *m, double realDt) {
    return DKDockMotionStepTimed(m, realDt, NAN);
}

#endif
