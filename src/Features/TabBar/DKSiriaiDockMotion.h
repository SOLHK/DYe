#ifndef DKSiriaiDockMotion_h
#define DKSiriaiDockMotion_h

#include <math.h>

// 先完成胶囊几何并在收拢缓冲段同步叠入白色，最后按设置淡出短线。
static const double DKSiriaiWhiteProgress = 1.16;
static const double DKSiriaiHiddenProgress = 1.34;
static const double DKSiriaiLineWidthRatio = 0.141;
static const double DKSiriaiOpenElasticScale = 0.56;
static const double DKSiriaiCompactElasticScale = 1.25;

// 手势耦合参数：1.2pt 滤除触控静止微噪，42pt 双端 C1 柔顺跟手映射，2.6pt 稳健保速换向，7.5pt 优雅提交。
static const double DKFeedDeadZone = 1.2;
static const double DKFeedCommitDistance = 7.5;
static const double DKFeedReversalDistance = 2.6;
static const double DKFeedDragStroke = 42.0;
static const double DKFeedVerticalRatio = 1.2;
static const double DKFeedFlickProjection = 0.08;
static const double DKFeedReverseFlickProjection = 0.045;
static const double DKFeedScrollLockThreshold = 2.0;

typedef struct {
    int direction;          // -1 = 上滑收起, +1 = 下拉展开, 0 = 未定方向
    int reversed;           // 拖动中途是否发生换向
    int caughtMotion;       // 是否在起手时接手了正在运行的弹簧
    int startedCompact;     // 起手时底栏是否处于收起态
    int targetCompact;      // 当前意图终点（1 = 收起, 0 = 展开）
    double anchorY;
    double anchorProgress;
    double lastY;
    double extremeY;
} DKFeedPanState;

typedef enum {
    DKFeedPanActionNone = 0,
    DKFeedPanActionUpdate = 1,
    DKFeedPanActionCommit = 2,
    DKFeedPanActionCancel = 3,
} DKFeedPanAction;

typedef struct {
    DKFeedPanAction action;
    int targetCompact;
    double dragTarget;
    double releaseVelocityY;
    double tiktokDragTarget;
} DKFeedPanDecision;

typedef enum {
    DKFeedTabSyncKeep = 0,
    DKFeedTabSyncResetSnap = 1,
    DKFeedTabSyncResetAnimate = 2,
} DKFeedTabSyncAction;

static inline DKFeedTabSyncAction DKFeedResolveTabSyncAction(int barReplaced, int tabChanged, int following) {
    if (barReplaced) return DKFeedTabSyncResetSnap;
    if (tabChanged) return DKFeedTabSyncResetAnimate;
    (void)following;
    return DKFeedTabSyncKeep;
}

typedef struct {
    double omega0;
    double zeta;
} DKFeedSpringConfig;

typedef struct {
    double width, height, centerX, centerY;
    double cameraScale, cameraX, cameraY;
    double glyphScale, captionAmount, contentAlpha, surfaceAlpha, whiteAmount;
} DKSiriaiDockGeometry;

typedef struct {
    double capsuleWidth;      // 实时胶囊宽度（视觉坐标系）
    double capsuleHeight;     // 实时胶囊高度（视觉坐标系）
    double cornerRadius;      // 实时胶囊等效圆角半径（与宽、高协调变化）
    double capsuleCenterX;    // 胶囊中心 X（相对展开组左缘，整组视觉居中）
    double capsuleCenterY;    // 胶囊中心 Y（相对展开胶囊顶缘）
    double scaleX;            // 相对展开胶囊宽度的比例
    double scaleY;            // 相对展开胶囊高度的比例
    double gap;               // 胶囊右缘与拍摄圆键左缘的实时协调间距
    double cameraScale;       // 拍摄圆键等比缩放（确保圆键与自定义圆形图标无二次缩放或压扁）
    double cameraDiameter;    // 拍摄圆键实时直径
    double cameraX;           // 拍摄圆键中心 X（相对展开组左缘）
    double cameraY;           // 拍摄圆键中心 Y（相对展开胶囊顶缘）
    double iconScale;         // 图标独立缩放（视觉等比，含轻微独立弹性节奏）
    double iconOffsetY;       // 图标相对按钮中心的基准纵向偏移
    double captionScale;      // 标题相对图标的独立缩放因子
    double captionOffsetY;    // 标题相对按钮中心的基准纵向偏移（保持基线稳定）
    double captionAlpha;      // 标题独立透明度（比图标更早淡出，展开时晚于图标恢复）
    double edgeCohesion;      // 左右边缘内聚前导量（>=0，展开/紧凑端点精确归零）
} DKTikTokDockGeometry;

static inline double DKSiriaiSmoothstep(double from, double to, double value) {
    if (!isfinite(value) || from == to) return 0.0;
    double t = fmax(0.0, fmin(1.0, (value - from) / (to - from)));
    return t * t * (3.0 - 2.0 * t);
}

// 锚定当前实时姿态的双端 C1 连续跟手目标：起手/换向 (stroke=0) 与落点 (stroke=DKFeedDragStroke) 斜率均为 0，彻底消除固定档位与换向折角。
static inline double DKFeedContinuousDragTarget(double anchorProgress, int direction, double stroke) {
    double base = isfinite(anchorProgress) ? fmax(0.0, fmin(1.0, anchorProgress)) : 0.0;
    if (direction == 0 || !isfinite(stroke) || stroke <= 0.0) return base;
    double endpoint = direction < 0 ? 1.0 : 0.0;
    double blend = DKSiriaiSmoothstep(0.0, DKFeedDragStroke, stroke);
    return base + (endpoint - base) * blend;
}

// TikTok 越界跟手渐增阻尼映射：主行程 [0, DKFeedDragStroke] 保持双端 C1 柔顺映射，
// 超出展开 (0.0) 或紧凑 (1.0) 边界后通过平滑 tanh 橡胶曲线递进加阻，克制弹性且 C1 无折角。
static inline double DKTikTokDragTargetWithBoundary(double anchorProgress, int direction, double stroke) {
    double base = isfinite(anchorProgress) ? fmax(0.0, fmin(1.0, anchorProgress)) : 0.0;
    if (direction == 0 || !isfinite(stroke) || stroke <= 0.0) return base;
    double endpoint = direction < 0 ? 1.0 : 0.0;
    double limit = direction < 0 ? 0.045 : 0.055;
    if (fabs(endpoint - base) > 1e-6) {
        if (stroke <= DKFeedDragStroke) {
            return DKFeedContinuousDragTarget(base, direction, stroke);
        }
        double excess = stroke - DKFeedDragStroke;
        double scale = 45.0;
        double arg = (excess * excess) / (scale * (excess + scale));
        double over = limit * tanh(arg);
        return endpoint + (direction < 0 ? over : -over);
    }
    double scale = 38.0;
    double arg = (stroke * stroke) / (scale * (stroke + scale));
    double over = limit * tanh(arg);
    return endpoint + (direction < 0 ? over : -over);
}

static inline void DKFeedPanReset(DKFeedPanState *state, int startedCompact, int caughtMotion, double currentShown) {
    state->direction = 0;
    state->reversed = 0;
    state->caughtMotion = caughtMotion ? 1 : 0;
    state->startedCompact = startedCompact ? 1 : 0;
    state->targetCompact = state->startedCompact;
    state->anchorY = 0.0;
    state->anchorProgress = state->caughtMotion
        ? (isfinite(currentShown) ? fmax(0.0, fmin(1.0, currentShown)) : 0.0)
        : (state->startedCompact ? 1.0 : 0.0);
    state->lastY = 0.0;
    state->extremeY = 0.0;
}

// 统一视频流原生拖动手势状态机：
// 1. 末帧松手完整采纳最终位移，避免冷启动或久未滑动（低帧率唤醒）稀疏帧丢弃真实滑动距离；
// 2. 当 AWEFeedTableView 本身已产生纵向滚动位移时不再被横向比误拒，兼顾单手微斜刷视频与真横滑防误触；
// 3. 过滤手指离屏瞬间的小幅电容反向速度毛刺，避免完整上滑后被误翻回展开态。
static inline DKFeedPanDecision DKFeedPanStep(DKFeedPanState *state, double dx, double y,
                                              double velocityY, double scrollDeltaY,
                                              double currentShown, int ended) {
    DKFeedPanDecision out = { DKFeedPanActionNone, state->startedCompact, state->anchorProgress, 0.0, state->anchorProgress };
    if (!isfinite(dx) || !isfinite(y)) {
        if (ended) {
            out.action = DKFeedPanActionCancel;
            out.targetCompact = state->startedCompact;
        }
        return out;
    }
    double velY = isfinite(velocityY) ? velocityY : 0.0;
    double scrollY = isfinite(scrollDeltaY) ? scrollDeltaY : 0.0;
    // table.contentOffset.y 增加表示手指上滑（y < 0），故 -scrollY 与手指位移 y 同号。
    int tableScrolled = fabs(scrollY) >= DKFeedScrollLockThreshold;

    if (state->direction == 0) {
        if (!tableScrolled && fabs(dx) > 1.0 && fabs(y) <= DKFeedVerticalRatio * fabs(dx)) {
            if (ended) {
                out.action = DKFeedPanActionCancel;
                out.targetCompact = state->startedCompact;
            }
            return out;
        }
        double effectiveY = y;
        if (fabs(effectiveY) <= DKFeedDeadZone && tableScrolled && fabs(scrollY) > DKFeedDeadZone) {
            effectiveY = -scrollY;
        }
        if (fabs(effectiveY) <= DKFeedDeadZone) {
            if (ended) {
                out.action = DKFeedPanActionCancel;
                out.targetCompact = state->startedCompact;
            }
            return out;
        }
        state->direction = effectiveY < 0.0 ? -1 : 1;
        state->anchorY = state->direction * DKFeedDeadZone;
        state->anchorProgress = state->caughtMotion
            ? (isfinite(currentShown) ? fmax(0.0, fmin(1.0, currentShown)) : 0.0)
            : (state->startedCompact ? 1.0 : 0.0);
        state->lastY = effectiveY;
        state->extremeY = effectiveY;
        state->targetCompact = (state->direction < 0) ? 1 : 0;
        if (!ended) {
            double stroke = (effectiveY - state->anchorY) * state->direction;
            out.action = DKFeedPanActionUpdate;
            out.targetCompact = state->targetCompact;
            out.dragTarget = DKFeedContinuousDragTarget(state->anchorProgress, state->direction, stroke);
            out.tiktokDragTarget = DKTikTokDragTargetWithBoundary(state->anchorProgress, state->direction, stroke);
            return out;
        }
        y = effectiveY;
    } else {
        state->lastY = y;
        double movement = (y - state->extremeY) * state->direction;
        if (movement <= -DKFeedReversalDistance) {
            state->direction = -state->direction;
            state->reversed = 1;
            state->anchorY = state->extremeY;
            state->anchorProgress = isfinite(currentShown) ? fmax(0.0, fmin(1.0, currentShown)) : 0.0;
            state->extremeY = y;
            state->targetCompact = (state->direction < 0) ? 1 : 0;
        } else if (movement > 0.0) {
            state->extremeY = y;
        }
        if (!ended) {
            double stroke = (y - state->anchorY) * state->direction;
            out.action = DKFeedPanActionUpdate;
            out.targetCompact = state->targetCompact;
            out.dragTarget = DKFeedContinuousDragTarget(state->anchorProgress, state->direction, stroke);
            out.tiktokDragTarget = DKTikTokDragTargetWithBoundary(state->anchorProgress, state->direction, stroke);
            return out;
        }
    }

    double reversePull = (state->extremeY - y) * state->direction;
    double reverseVel = -velY * state->direction;
    if (reverseVel > 480.0
        || (reverseVel > 240.0 && reversePull >= 0.8
            && (reversePull + reverseVel * DKFeedReverseFlickProjection) >= DKFeedReversalDistance)) {
        state->targetCompact = (velY < 0.0) ? 1 : 0;
        out.action = DKFeedPanActionCommit;
        out.targetCompact = state->targetCompact;
        out.releaseVelocityY = velY;
        return out;
    }

    if (!state->reversed && !state->caughtMotion) {
        if (state->targetCompact == state->startedCompact) {
            out.action = DKFeedPanActionCancel;
            out.targetCompact = state->startedCompact;
            return out;
        }
        double stroke = (y - state->anchorY) * state->direction;
        double peakStroke = (state->extremeY - state->anchorY) * state->direction;
        double scrollStroke = (-scrollY) * state->direction - DKFeedDeadZone;
        double bestStroke = fmax(stroke, fmax(peakStroke, scrollStroke));
        double projected = bestStroke + fmax(0.0, velY * state->direction * DKFeedFlickProjection);
        if (projected < (DKFeedCommitDistance - DKFeedDeadZone)) {
            out.action = DKFeedPanActionCancel;
            out.targetCompact = state->startedCompact;
            return out;
        }
    }

    out.action = DKFeedPanActionCommit;
    out.targetCompact = state->targetCompact;
    out.releaseVelocityY = velY;
    return out;
}

// 按跟手态（快拉增阻尼）/ 轻拉取消回浮 / 低速柔顺过渡 / 高速高阻尼收束自适应匹配弹簧参数。
static inline DKFeedSpringConfig DKFeedResolveSpringConfig(int following, int cancelReturn,
                                                           double releaseSpeed, int siriai) {
    DKFeedSpringConfig cfg;
    double speed = isfinite(releaseSpeed) ? fabs(releaseSpeed) : 0.0;
    if (following) {
        // 跟手阶段采用近临界黏滞阻尼：轻提柔和去抖，快速上下拉时主动增加黏滞阻尼权重（类 TikTok 手感）。
        double dragEnergy = DKSiriaiSmoothstep(150.0, 950.0, speed);
        double slowFollow = siriai ? 21.0 : 22.0;
        double fastFollow = siriai ? 15.0 : 15.5;
        cfg.omega0 = slowFollow + (fastFollow - slowFollow) * dragEnergy;
        cfg.zeta = 0.98;
        return cfg;
    }
    if (cancelReturn) {
        cfg.omega0 = 10.0;
        cfg.zeta = 0.94;
        return cfg;
    }
    double energy = DKSiriaiSmoothstep(160.0, 950.0, speed);
    double slowOmega = siriai ? 9.8 : 10.2;
    double fastOmega = siriai ? 14.0 : 14.4;
    double slowZeta  = siriai ? 0.91 : 0.90;
    double fastZeta  = siriai ? 0.82 : 0.81;
    cfg.omega0 = slowOmega + (fastOmega - slowOmega) * energy;
    cfg.zeta = slowZeta + (fastZeta - slowZeta) * energy;
    return cfg;
}

// 松手快拨顺向初速耦合：仅对中高速度温和补充顺向动量并按剩余行程平滑羽化，轻提放手绝不强推，快滑保留厚重阻尼感。
static inline void DKFeedApplySwipeImpulse(double shown, double goal, double *velocity, double panVelocityY) {
    if (!isfinite(shown) || !isfinite(goal) || !isfinite(panVelocityY) || !velocity) return;
    if (!isfinite(*velocity)) *velocity = 0.0;
    double gap = goal - shown;
    double absGap = fabs(gap);
    if (absGap <= 0.10) return;
    double toward = gap > 0.0 ? 1.0 : -1.0;
    double alignedPtsPerSec = (-panVelocityY) * toward;
    if (alignedPtsPerSec <= 320.0) return;
    double currentAligned = (*velocity) * toward;
    if (currentAligned < -0.15) return;
    double gapScale = DKSiriaiSmoothstep(0.10, 0.45, absGap);
    double boost = fmin(1.50, ((alignedPtsPerSec - 320.0) / 360.0) * 0.42) * gapScale;
    if (boost > currentAligned) *velocity = toward * boost;
}

// 二阶连续弹簧（支持自适应刚度与阻尼）：去程欠阻尼单次呼吸，越界外冲随深度平滑增阻，越顶回程无缝切换同频临界阻尼（零二次反弹）。
static inline double DKFeedSpringStepConfigured(double shown, double target, double *velocity,
                                                double dt, DKFeedSpringConfig cfg) {
    if (!isfinite(target)) target = 0.0;
    if (!isfinite(shown) || !velocity || !isfinite(*velocity)) {
        if (velocity) *velocity = 0.0;
        return target;
    }
    if (!isfinite(dt) || dt <= 0.0) return shown;
    double err = shown - target;
    double v = *velocity;
    double omega0 = (isfinite(cfg.omega0) && cfg.omega0 > 1.0) ? cfg.omega0 : 16.0;
    double zeta = isfinite(cfg.zeta) ? fmax(0.55, fmin(0.98, cfg.zeta)) : 0.74;

    int endpointReturn = (target == 0.0 && err < 0.0 && v >= 0.0)
                      || (target == 1.0 && err > 0.0 && v <= 0.0);
    int outwardBeyond = (target == 0.0 && err < 0.0 && v < 0.0)
                     || (target == 1.0 && err > 0.0 && v > 0.0);
    if (outwardBeyond) {
        // 超出边界继续外冲时，随越界深度平滑递增阻尼至近临界，自然柔和刹停。
        double extraZeta = (0.98 - zeta) * DKSiriaiSmoothstep(0.006, 0.060, fabs(err));
        zeta = fmin(0.98, zeta + extraZeta);
    }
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

    if (!isfinite(newErr) || !isfinite(newVel) || (fabs(newErr) <= 0.0003 && fabs(newVel) <= 0.005)) {
        *velocity = 0.0;
        return target;
    }
    *velocity = newVel;
    return target + newErr;
}

static inline double DKFeedSpringStep(double shown, double target, double *velocity, double dt, int siriai) {
    return DKFeedSpringStepConfigured(shown, target, velocity, dt,
                                      DKFeedResolveSpringConfig(0, 0, 1000.0, siriai));
}

// TikTok 统一缩放进度：柔和缓入缓出曲线（斜率 [0.82, 1.09]），两端 C1 连续延展越界呼吸，轻提过渡柔顺不生硬。
static inline double DKTikTokScaleProgress(double shown) {
    if (!isfinite(shown)) return 0.0;
    const double s0 = 0.84;
    const double s1 = 0.82;
    if (shown <= 0.0) return s0 * shown;
    if (shown >= 1.0) return 1.0 + s1 * (shown - 1.0);
    const double b = 3.0 - 2.0 * s0 - s1;
    const double c = s0 + s1 - 2.0;
    return shown * (s0 + shown * (b + shown * c));
}

// TikTok 越界进度平滑渐增阻尼饱和（C2 连续：0 与 1 处值、一阶导、二阶导均严格衔接）。
static inline double DKTikTokSoftOvertravel(double rawProgress) {
    if (!isfinite(rawProgress)) return 0.0;
    if (rawProgress >= 0.0 && rawProgress <= 1.0) return rawProgress;
    const double openLimit = 0.14;
    const double compactLimit = 0.12;
    if (rawProgress < 0.0) {
        return -openLimit * tanh((-rawProgress) / openLimit);
    }
    return 1.0 + compactLimit * tanh((rawProgress - 1.0) / compactLimit);
}

// 速度驱动的液态张力平滑滤波器（帧率无关精确指数解，60Hz/120Hz 一致）：
// 上滑正速度产生轻微纵向拉伸张力（>0），下拉负速度产生柔和横向舒展张力（<0），静止时精确衰减归零。
static inline double DKTikTokStretchStep(double currentStretch, double velocity, double dt) {
    if (!isfinite(currentStretch)) currentStretch = 0.0;
    if (!isfinite(velocity)) velocity = 0.0;
    if (!isfinite(dt) || dt <= 0.0) return currentStretch;
    double target = tanh(velocity / 3.8);
    double tau = (fabs(target) > fabs(currentStretch)) ? 0.055 : 0.095;
    double alpha = 1.0 - exp(-dt / tau);
    double next = currentStretch + (target - currentStretch) * alpha;
    if (!isfinite(next) || (fabs(target) < 1e-5 && fabs(next) <= 0.0005)) {
        return 0.0;
    }
    return fmax(-1.0, fmin(1.0, next));
}

// 图标纵向让位系数：两端均 C1 连续平滑收束（u=0 柔和呼吸，u=1 零斜率落位正中），前中段保持充足文字间距。
static inline double DKFeedItemLift(double collapseProgress) {
    if (!isfinite(collapseProgress)) return 1.0;
    if (collapseProgress <= 0.0) return 1.0 - 0.30 * collapseProgress;
    if (collapseProgress >= 1.0) return 0.0;
    return 1.0 - collapseProgress * (0.30 + collapseProgress * (0.20 + collapseProgress * (2.70 - 2.20 * collapseProgress)));
}

// TikTok 液态玻璃 Dock 独立几何解算器：
// 局部原点 x=0 为展开整组左缘，y=0 为展开胶囊顶缘；整组（胶囊 + 间距 + 拍摄圆键）全程围绕水平中线严格对称居中。
// 1. 胶囊宽度采用内聚前导曲线 w(u)（左右边缘自然向内收拢），高度采用滞后收拢 + 起手平滑纵向拉伸脉冲 psi(u)；
// 2. 速度张力 stretchTension 施加面积守恒的微幅纵伸横敛，静止时自动归零，两端几何精确回归静息值；
// 3. 拍摄圆键共享同一连续进度与张力，保持正圆无压扁，并兼容胶囊/圆键不同尺寸设置下的底边对齐；
// 4. 图标拥有独立缩放节奏与纵向居中轨迹，文字比图标更早淡出、展开晚于图标恢复，且文字基线全程锁定无上下跳动。
static inline DKTikTokDockGeometry DKTikTokDockShape(double restCapsuleWidth, double restCapsuleHeight,
                                                     double compactCapsuleWidth, double cameraDiameter,
                                                     double restGap, double baseScale,
                                                     double progress, double stretchTension) {
    DKTikTokDockGeometry shape = {0};
    if (!isfinite(restCapsuleWidth) || restCapsuleWidth <= 0.0
        || !isfinite(restCapsuleHeight) || restCapsuleHeight <= 0.0) {
        return shape;
    }
    int hasCamera = isfinite(cameraDiameter) && cameraDiameter > 0.0;
    double cam = hasCamera ? cameraDiameter : 0.0;
    double gap0 = (hasCamera && isfinite(restGap) && restGap > 0.0) ? restGap : 0.0;
    double scaleBase = (isfinite(baseScale) && baseScale > 0.0) ? baseScale : 1.0;
    double compactW = (isfinite(compactCapsuleWidth) && compactCapsuleWidth > 0.0)
        ? fmin(restCapsuleWidth, compactCapsuleWidth)
        : (restCapsuleWidth * 0.81);
    double compactSx = fmax(0.35, fmin(1.0, compactW / restCapsuleWidth));
    const double compactSy = 0.80;
    double tension = isfinite(stretchTension) ? fmax(-1.0, fmin(1.0, stretchTension)) : 0.0;

    double softP = DKTikTokSoftOvertravel(progress);
    double u = DKTikTokScaleProgress(softP);
    double u01 = fmax(0.0, fmin(1.0, u));

    // 左右边缘内聚前导曲线 w(u)：C1 连续跨越 0/1，全段严格单调（最小斜率 > 0.80）。
    double w;
    if (u <= 0.0) {
        w = 1.16 * u;
    } else if (u >= 1.0) {
        w = 1.0 + (u - 1.0);
    } else {
        double om = 1.0 - u;
        double om2 = om * om;
        w = u + 0.16 * u * om2 + 0.72 * u * u * om2;
    }
    shape.edgeCohesion = (u > 0.0 && u < 1.0) ? fmax(0.0, w - u) : 0.0;

    // 高度基准收拢曲线 h(u)（两端 C1 连续，中段相对宽度轻度滞后）。
    double h;
    if (u <= 0.0) {
        h = 0.72 * u;
    } else if (u >= 1.0) {
        h = 1.0 + 0.80 * (u - 1.0);
    } else {
        h = u * (0.72 + u * (0.76 - 0.48 * u));
    }

    // 上滑起手液态纵向拉伸脉冲 psi(u) = u^2 * (1 - u)^8 / (0.2^2 * 0.8^8)：
    // 端点 u=0/u=1 值与一阶导均为 0（与越界段 C1 严丝合缝），在 u=0.20 处达峰 1.0。
    double psi = 0.0;
    if (u > 0.0 && u < 1.0) {
        double om = 1.0 - u;
        double om2 = om * om;
        double om4 = om2 * om2;
        psi = (u * u * om4 * om4) / 0.0067108864;
    }

    double baseSx = 1.0 + (compactSx - 1.0) * w;
    double baseSy = 1.0 - (1.0 - compactSy) * h + 0.044 * psi;
    double sx = fmax(0.35, fmin(1.18, baseSx * (1.0 - 0.010 * tension)));
    double sy = fmax(0.55, fmin(1.18, baseSy * (1.0 + 0.014 * tension)));

    shape.scaleX = sx;
    shape.scaleY = sy;
    shape.capsuleWidth = restCapsuleWidth * sx;
    shape.capsuleHeight = restCapsuleHeight * sy;
    shape.cornerRadius = 0.5 * fmin(shape.capsuleWidth, shape.capsuleHeight);

    // 纵向沉降：与拉伸期协调，起手轻柔、落点精确吻合 beta4 的 2.4 * baseScale。
    double dropU;
    if (u <= 0.0) {
        dropU = 0.40 * u;
    } else if (u >= 1.0) {
        dropU = 1.0 + 0.80 * (u - 1.0);
    } else {
        dropU = u * (0.40 + u * (1.40 - 0.80 * u));
    }
    dropU = fmax(-0.18, fmin(1.18, dropU));
    double verticalDrop = (2.4 * dropU - 0.35 * tension) * scaleBase;

    // 拍摄圆键：与胶囊共享同一连续进度与张力，保持正圆，间距随内聚自然收紧。
    double cameraScale = (1.0 - (1.0 - compactSy) * h + 0.032 * psi) * (1.0 + 0.008 * tension);
    cameraScale = fmax(0.55, fmin(1.15, cameraScale));
    double gapScale = (1.0 - 0.22 * w) * (1.0 - 0.012 * tension);
    double curGap = hasCamera ? fmax(gap0 * 0.55, gap0 * gapScale) : 0.0;
    double curCamD = hasCamera ? (cam * cameraScale) : 0.0;

    double restGroupW = restCapsuleWidth + gap0 + cam;
    double groupMidX = restGroupW * 0.5;
    double curGroupW = shape.capsuleWidth + curGap + curCamD;
    double groupLeft = groupMidX - curGroupW * 0.5;

    shape.gap = curGap;
    shape.cameraScale = hasCamera ? cameraScale : 1.0;
    shape.cameraDiameter = curCamD;
    shape.capsuleCenterX = groupLeft + shape.capsuleWidth * 0.5;
    shape.capsuleCenterY = restCapsuleHeight * 0.5 + verticalDrop;
    shape.cameraX = hasCamera ? (groupLeft + shape.capsuleWidth + curGap + curCamD * 0.5) : 0.0;
    double restCameraOffsetY = (restCapsuleHeight - cam) * 0.5;
    shape.cameraY = hasCamera ? (shape.capsuleCenterY + restCameraOffsetY * cameraScale) : shape.capsuleCenterY;

    // 图标独立缩放节奏（与胶囊 scaleY 解耦，保持 1:1 等比；展开时率先恢复，紧凑态保留 0.85 高辨识度）。
    double ip;
    if (u <= 0.0) {
        ip = 0.80 * u;
    } else if (u >= 1.0) {
        ip = 1.0 + 0.85 * (u - 1.0);
    } else {
        ip = u * (0.80 + u * (0.55 - 0.35 * u));
    }
    double iconScale = (1.0 - (1.0 - 0.85) * ip) * (1.0 - 0.008 * tension);
    iconScale = fmax(0.70, fmin(1.12, iconScale));
    shape.iconScale = iconScale;
    shape.iconOffsetY = -6.8 * DKFeedItemLift(u);

    // 标题独立淡出（2%~46% 行程即收完，远早于图标落定；展开时图标先大幅恢复并腾出空间，文字随后淡入）。
    shape.captionAlpha = 1.0 - DKSiriaiSmoothstep(0.02, 0.46, u01);
    double relScale = (u >= 1.0) ? 0.78 : fmax(0.72, fmin(1.08, 1.0 - 0.22 * u));
    shape.captionScale = relScale;
    // 基线精确锁定：10pt Semibold 标题视觉基线位于标签中心下方 3.5pt（restCenter=13.2 -> restBaseline=16.7pt）。
    // 反解 captionOffsetY 使可见淡出/淡入全程屏幕基线漂移 < 0.01pt，杜绝上跳或下沉。
    const double captionBaselineFromCenter = 3.5;
    const double restCaptionBaselineY = 13.2 + captionBaselineFromCenter;
    double captionWorldScale = iconScale * relScale;
    double dropNormalized = verticalDrop / scaleBase;
    shape.captionOffsetY = (restCaptionBaselineY - dropNormalized - captionBaselineFromCenter * captionWorldScale) / iconScale;

    return shape;
}

// 标题相对图标的连续就地缩放因子：与 glyphScale 相乘后在原槽位从 >1.0 弹性舒展连续无级缩至 ~0.58。
static inline double DKFeedCaptionScaleFactor(double collapseProgress) {
    if (!isfinite(collapseProgress)) return 1.0;
    if (collapseProgress >= 1.0) return 0.72;
    return 1.0 - 0.28 * collapseProgress;
}

// 标题连续透明度：与原位缩放同步在 3%~80% 行程内丝滑显隐，展开时先开空间再显字、收缩时先隐字再居中，全程零重叠。
static inline double DKFeedCaptionAlpha(double collapseProgress) {
    if (!isfinite(collapseProgress)) return 1.0;
    double clamped = fmax(0.0, fmin(1.0, collapseProgress));
    return 1.0 - DKSiriaiSmoothstep(0.03, 0.80, clamped);
}

// 图标与标题在按钮基准坐标下的纵向中心偏移：标题始终留在下方原位缩放，绝不上移叠压图标。
static inline double DKFeedIconBaseOffsetY(double collapseProgress) {
    return -6.8 * DKFeedItemLift(collapseProgress);
}

static inline double DKFeedCaptionBaseOffsetY(double collapseProgress) {
    double clampedLift = fmax(0.0, fmin(1.0, DKFeedItemLift(collapseProgress)));
    return 13.2 + 0.8 * (1.0 - clampedLift);
}

// 单段三次 Hermite 几何映射：全程严格单调平滑，两端斜率精确衔接越界弹性缩放（C1 连续）。
static inline double DKSiriaiGeometryProgress(double progress) {
    if (!isfinite(progress)) return 0.0;
    double p = fmax(0.0, fmin(1.0, progress));
    const double spanRatio = 1.0 - DKSiriaiLineWidthRatio;
    const double s0 = DKSiriaiOpenElasticScale / (spanRatio * 1.18);
    const double s1 = (DKSiriaiLineWidthRatio * DKSiriaiCompactElasticScale) / (spanRatio * 0.82);
    const double b = 3.0 - 2.0 * s0 - s1;
    const double c = s0 + s1 - 2.0;
    return p * (s0 + p * (b + p * c));
}

static inline double DKSiriaiItemCollapseProgress(double progress, double overtravel) {
    double p = DKSiriaiGeometryProgress(progress);
    double q = p * (1.18 - 0.18 * p);
    double u = q / 0.76;
    if (isfinite(overtravel) && overtravel < 0.0) u += DKSiriaiOpenElasticScale * overtravel;
    return u;
}

// 白色随实际的尺寸变化迅速退回清透玻璃；反向重压时不会凭空增加白色。
static inline double DKSiriaiMaterialAfterTravel(double material, double from, double to) {
    double travel = fabs(DKSiriaiGeometryProgress(to) - DKSiriaiGeometryProgress(from));
    return fmax(1.0, material - 7.5 * travel);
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
    // 胶囊、右侧圆键、图标与文字保持同频同步缩放，顺滑下沉收束为底部居中的短条。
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
    shape.glyphScale = 1.0 - q;
    shape.captionAmount = DKFeedCaptionAlpha(q / 0.76);
    shape.contentAlpha = 1.0 - DKSiriaiSmoothstep(0.34, 0.78, p);
    DKSiriaiSetDockMaterial(&shape, progress);
    return shape;
}

// 回弹沿整组水平中心做液态呼吸缩放，胶囊、按钮、图标与文字全部同步放大/缩小。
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
    shape->glyphScale *= sy;
}

#endif
