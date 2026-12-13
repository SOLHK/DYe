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

static inline int DKFeedVerticalContact(double dx, double dy) {
    return isfinite(dx) && isfinite(dy) && fabs(dy) >= 0.12 && fabs(dy) > 1.35 * fabs(dx);
}

typedef struct {
    int direction;          // -1 = 上滑收起, +1 = 下拉展开, 0 = 未定方向
    int reversed;           // 拖动中途是否发生换向
    int caughtMotion;       // 是否在起手时接手了正在运行的弹簧
    int startedCompact;     // 起手时底栏是否处于收起态
    int targetCompact;      // 当前意图终点（1 = 收起, 0 = 展开）
    double anchorY;
    double trackingAnchorY;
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
    double width;            // 实时胶囊宽度
    double height;           // 实时胶囊高度
    double cornerRadius;     // 实时胶囊等效圆角半径 = 0.5 * min(width, height)
    double centerX;          // 胶囊中心 X（相对展开整组左缘，整组严格水平居中）
    double centerY;          // 胶囊中心 Y（相对展开整组顶缘）
    double gap;              // 胶囊右缘与拍摄圆键左缘实时间距
    double cameraScale;      // 拍摄圆键等比缩放（0..1+）
    double cameraX;          // 拍摄圆键中心 X（相对展开整组左缘）
    double cameraY;          // 拍摄圆键中心 Y（相对展开整组顶缘）
    double cameraAlpha;      // 拍摄圆键独立透明度（展开时晚于玻璃材质、早于图标出现）
    double iconScale;        // 图标独立等比缩放
    double iconOffsetY;      // 图标纵向偏移
    double iconAlpha;        // 图标独立透明度（收缩阶段渐隐，展开阶段早于文字恢复）
    double captionScale;     // 文字相对图标缩放因子
    double captionOffsetY;   // 文字基线稳定偏移
    double captionAlpha;     // 文字独立透明度（收缩最早渐隐，展开最后恢复）
    double whiteAmount;      // 短线融合度（0 = 原生液态玻璃，1 = 通透短线）
    double glassAlpha;       // 原生玻璃底板连续透明度（与短线平滑重叠过渡，零断层）
    double surfaceAlpha;     // 短线整体显隐透明度（1 -> 0 对应“收缩后隐藏短线”淡出）
    double luminousSheen;    // 形变/拖动期轻微光感与折射高光强度（0..1，克制连续）
    double endpointWidthSlope;   // 端点处 d(width)/d(progress)，用于回弹 C1 切线衔接
    double endpointHeightSlope;  // 端点处 d(height)/d(progress)，用于回弹 C1 切线衔接
    double endpointBottomSlope;  // 端点处 d(bottom)/d(progress)，用于回弹 C1 切线衔接
    int hasEndpointTangents;
} DKSiriaiLiquidGeometry;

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

// At rest, dragging away from the available stroke can still load the SiriAI
// glass. Its existing endpoint tangents deform the capsule or line continuously.
static inline double DKSiriaiPanTarget(const DKFeedPanState *pan, double translationY,
                                       double dragTarget) {
    double endpoint = pan->direction < 0 ? 1.0 : 0.0;
    if (!pan->direction || pan->anchorProgress != endpoint) return dragTarget;
    double stroke = fmax(0.0, (translationY - pan->anchorY) * pan->direction);
    double limit = endpoint == 0.0 ? -0.040 : 0.025;
    return endpoint + limit * tanh(stroke / 24.0);
}

// TikTok 微拉起手即时线性顺应 + 末端零斜率收束曲线（H(0)=0, H(1)=1, H'(0)=0.36, H'(1)=0）：
// 消除 1..10pt 微微拉动变大时因 smoothstep 初段斜率为 0 导致的“先冻住不动、松手突然变大”跳变感。
static inline double DKTikTokContinuousDragTarget(double anchorProgress, int direction, double stroke) {
    double base = isfinite(anchorProgress) ? fmax(0.0, fmin(1.0, anchorProgress)) : 0.0;
    if (direction == 0 || !isfinite(stroke) || stroke <= 0.0) return base;
    double endpoint = direction < 0 ? 1.0 : 0.0;
    double x = fmax(0.0, fmin(1.0, stroke / DKFeedDragStroke));
    const double m0 = (direction > 0) ? 0.42 : 0.40;
    double blend = x * (m0 + x * ((3.0 - 2.0 * m0) + x * (m0 - 2.0)));
    return base + (endpoint - base) * blend;
}

// TikTok 越界跟手渐增阻尼映射：主行程 [0, DKFeedDragStroke] 保持即时顺应至柔和收束的 C1 单调曲线，
// 超出展开 (0.0) 或紧凑 (1.0) 边界后通过平滑 tanh 橡胶曲线递进加阻，克制弹性且 C1 无折角。
static inline double DKTikTokDragTargetWithBoundary(double anchorProgress, int direction, double stroke) {
    double base = isfinite(anchorProgress) ? fmax(0.0, fmin(1.0, anchorProgress)) : 0.0;
    if (direction == 0 || !isfinite(stroke) || stroke <= 0.0) return base;
    double endpoint = direction < 0 ? 1.0 : 0.0;
    double limit = direction < 0 ? 0.045 : 0.055;
    if (fabs(endpoint - base) > 1e-6) {
        if (stroke <= DKFeedDragStroke) {
            return DKTikTokContinuousDragTarget(base, direction, stroke);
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

// Map the gesture to the visible travel. The 324pt SiriAI capsule narrows to
// a 46pt line; mapping all 278pt onto a 42pt finger stroke let a pair of pan
// callbacks collapse the entire HUD before a third frame was drawn. Retain
// the native pan arbitration and flick threshold, and shorten the stroke
// proportionally when regrabbing partway through a transition.
static const double DKSiriaiAutoHideDelaySeconds = 1.20;

static inline double DKFeedDockTrackingTarget(const DKFeedPanState *pan, int siriai) {
    double endpoint = pan->direction < 0 ? 1.0 : 0.0;
    double remaining = fabs(endpoint - pan->anchorProgress);
    double fullTravel = siriai ? 118.0 : 84.0;
    double travel = DKFeedDragStroke + (fullTravel - DKFeedDragStroke) * remaining;
    double stroke = (pan->lastY - pan->trackingAnchorY) * pan->direction;
    double base = pan->anchorProgress;
    if (base > 0.0 && base < 1.0) {
        // Continue at the current point on the active curve. For SiriAI invert
        // smoothstep analytically; for TikTok invert DKTikTokContinuousDragTarget
        // via 4 Newton steps so mid-transition re-grab has zero jump or dead spot.
        double targetFrac = (pan->direction < 0) ? base : (1.0 - base);
        double coordinate = 0.5 + sin(asin(2.0 * targetFrac - 1.0) / 3.0);
        if (!siriai) {
            const double m0 = (pan->direction > 0) ? 0.42 : 0.40;
            double x = targetFrac;
            for (int iter = 0; iter < 5; iter++) {
                double fx = x * (m0 + x * ((3.0 - 2.0 * m0) + x * (m0 - 2.0))) - targetFrac;
                double dfx = m0 + x * (2.0 * (3.0 - 2.0 * m0) + 3.0 * x * (m0 - 2.0));
                if (fabs(dfx) <= 1e-6) break;
                x = fmax(0.0, fmin(1.0, x - fx / dfx));
            }
            coordinate = x;
        }
        stroke += coordinate * fullTravel;
        base = 1.0 - endpoint;
        travel = fullTravel;
    }
    double normalized = stroke * DKFeedDragStroke / travel;
    if (siriai) {
        double goal = DKFeedContinuousDragTarget(base, pan->direction, normalized);
        return DKSiriaiPanTarget(pan, pan->lastY, goal);
    }
    return DKTikTokDragTargetWithBoundary(base, pan->direction, normalized);
}

static inline void DKFeedPanReset(DKFeedPanState *state, int startedCompact, int caughtMotion, double currentShown) {
    state->direction = 0;
    state->reversed = 0;
    state->caughtMotion = caughtMotion ? 1 : 0;
    state->startedCompact = startedCompact ? 1 : 0;
    state->targetCompact = state->startedCompact;
    state->anchorY = 0.0;
    state->trackingAnchorY = 0.0;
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
        state->trackingAnchorY = state->anchorY;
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
        double previousY = state->lastY;
        state->lastY = y;
        double movement = (y - state->extremeY) * state->direction;
        if (movement <= -DKFeedReversalDistance) {
            state->direction = -state->direction;
            state->reversed = 1;
            state->anchorY = state->extremeY;
            // The already displayed part of the return stroke must not be
            // counted twice when hysteresis finally confirms the reversal.
            state->trackingAnchorY = previousY;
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

// Small slow excursions and a few points of backlash at lift-off should
// release near the visible endpoint rather than traverse the full HUD.
static inline DKFeedPanDecision DKFeedDockEndDecision(const DKFeedPanState *pan, DKFeedPanDecision d,
                                                       double shown, int siriai) {
    if (d.action != DKFeedPanActionCommit || fabs(d.releaseVelocityY) >= 150.0) return d;
    double stroke = fabs(pan->extremeY - pan->anchorY);
    int nearEnd = shown <= 0.14 ? 0 : (shown >= 0.86 ? 1 : -1);
    if (nearEnd >= 0 && nearEnd != d.targetCompact && stroke < (siriai ? 13.0 : 9.0)) {
        d.action = DKFeedPanActionCancel;
        d.targetCompact = nearEnd;
    }
    return d;
}

// 按跟手态（快拉增阻尼）/ 轻拉取消回浮 / 低速柔顺过渡 / 高速高阻尼收束自适应匹配弹簧参数。
// SiriAI 与 TikTok 保持独立物理性格：SiriAI 频率更舒缓、阻尼更沉稳，呈现优雅克制的液态收束。
static inline DKFeedSpringConfig DKFeedResolveSpringConfig(int following, int cancelReturn,
                                                           double releaseSpeed, int siriai) {
    DKFeedSpringConfig cfg;
    double speed = isfinite(releaseSpeed) ? fabs(releaseSpeed) : 0.0;
    if (following) {
        // 跟手阶段采用近临界黏滞阻尼：保留慢滑柔顺与 TikTok/SiriAI 风格区分，
        // 同时适度缓解高速滑动时的过重滞后。
        double dragEnergy = DKSiriaiSmoothstep(150.0, 950.0, speed);
        double slowFollow = siriai ? 18.0 : 22.5;
        double fastFollow = siriai ? 14.8 : 17.5;
        cfg.omega0 = slowFollow + (fastFollow - slowFollow) * dragEnergy;
        cfg.zeta = 0.98;
        return cfg;
    }
    if (cancelReturn) {
        cfg.omega0 = siriai ? 8.8 : 10.0;
        cfg.zeta = siriai ? 0.96 : 0.94;
        return cfg;
    }
    double energy = DKSiriaiSmoothstep(160.0, 950.0, speed);
    double slowOmega = siriai ? 8.6 : 10.2;
    double fastOmega = siriai ? 12.2 : 14.4;
    double slowZeta  = siriai ? 0.94 : 0.90;
    double fastZeta  = siriai ? 0.825 : 0.81;
    cfg.omega0 = slowOmega + (fastOmega - slowOmega) * energy;
    cfg.zeta = slowZeta + (fastZeta - slowZeta) * energy;
    return cfg;
}

// SiriAI 方向感知弹簧参数：收束到短线时略增阻尼防止多次弹跳，反向展开时保持舒缓优雅不突兀。
static inline DKFeedSpringConfig DKSiriaiResolveSpringConfig(int following, int cancelReturn,
                                                             double releaseSpeed, int expanding) {
    DKFeedSpringConfig cfg = DKFeedResolveSpringConfig(following, cancelReturn, releaseSpeed, 1);
    if (!following && !cancelReturn) {
        if (!expanding) {
            cfg.zeta = fmin(0.96, cfg.zeta + 0.015);
        } else {
            cfg.omega0 = fmin(12.0, cfg.omega0);
            cfg.zeta = fmax(0.835, cfg.zeta);
        }
    }
    return cfg;
}

// SiriAI 专属克制初速耦合：中高速滑动温和保留动量，展开回胶囊时严控峰值速度避免突兀加速。
static inline void DKSiriaiApplySwipeImpulse(double shown, double goal, double *velocity, double panVelocityY) {
    if (!isfinite(shown) || !isfinite(goal) || !isfinite(panVelocityY) || !velocity) return;
    if (!isfinite(*velocity)) *velocity = 0.0;
    double gap = goal - shown;
    double absGap = fabs(gap);
    if (absGap <= 0.10) return;
    double toward = gap > 0.0 ? 1.0 : -1.0;
    double alignedPtsPerSec = (-panVelocityY) * toward;
    if (alignedPtsPerSec <= 360.0) return;
    double currentAligned = (*velocity) * toward;
    if (currentAligned < -0.12) return;
    double gapScale = DKSiriaiSmoothstep(0.10, 0.48, absGap);
    double cap = (goal < shown) ? 1.05 : 1.18;
    double boost = fmin(cap, ((alignedPtsPerSec - 360.0) / 420.0) * 0.36) * gapScale;
    if (boost > currentAligned) *velocity = toward * boost;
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

// TikTok 跟手保持高频低滞后丝滑响应（快速连续上下滑零黏滞、零顿挫），松手后采用柔韧液态缓冲优雅落位。
static inline DKFeedSpringConfig DKTikTokResolveSpringConfig(int following, int cancelReturn,
                                                             double releaseSpeed) {
    DKFeedSpringConfig cfg = DKFeedResolveSpringConfig(following, cancelReturn, releaseSpeed, 0);
    double speed = isfinite(releaseSpeed) ? fabs(releaseSpeed) : 0.0;
    double energy = DKSiriaiSmoothstep(150.0, 950.0, speed);
    if (following) {
        // 快速上下连滑时保持充沛跟手刚度（23.2 -> 24.8 rad/s），消除高速拖拽下omega骤降带来的沉重迟滞感
        cfg.omega0 = 23.2 + 1.6 * energy;
        cfg.zeta = 0.93;
    } else if (cancelReturn) {
        cfg.omega0 += 1.0;
        cfg.zeta = 0.90;
    } else {
        cfg.omega0 = 11.2 + 4.0 * energy;
        cfg.zeta = fmax(0.83, fmin(0.89, 0.89 - 0.055 * energy));
    }
    return cfg;
}

// TikTok 统一缩放进度：柔和缓入缓出，两端 C1 连续延展越界呼吸。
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
    const double openLimit = 0.10;
    const double compactLimit = 0.082;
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
    double loading = DKSiriaiSmoothstep(0.0, 0.18, fabs(target) - fabs(currentStretch));
    double reversing = DKSiriaiSmoothstep(0.0, 0.22, -target * currentStretch);
    double response = loading + (1.0 - loading) * reversing;
    double tau = 0.095 - 0.040 * response;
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

    // 左右边缘沿同一内聚曲线收束。收柔中段前倾避免宽/高脱节，同时保持 C1 端点切线。
    double w;
    if (u <= 0.0) {
        w = 1.12 * u;
    } else if (u >= 1.0) {
        w = 1.0 + (u - 1.0);
    } else {
        double om = 1.0 - u;
        double om2 = om * om;
        w = u + 0.12 * u * om2 + 0.40 * u * u * om2;
    }
    w = 0.78 * w + 0.22 * softP;
    shape.edgeCohesion = (u > 0.0 && u < 1.0) ? fmax(0.0, w - u) : 0.0;

    // 高度基准收拢曲线 h(u)：平滑衔接起手微伸与中段收拢，消除 25%→55% 区间骤降感，两端与越界段 C1 衔接。
    double h;
    if (u <= 0.0) {
        h = 0.44 * u;
    } else if (u >= 1.0) {
        h = 1.0 + 0.94 * (u - 1.0);
    } else {
        h = u * (0.44 + u * (1.18 - 0.62 * u));
    }

    // 上滑起手液态纵向拉伸脉冲 psi(u) = u^2 * (1 - u)^7 / ( (2/9)^2 * (7/9)^7 )：
    // 比 (1-u)^8 更宽缓、振幅更克制（+0.0365），端点 u=0/u=1 值与一阶导均为 0，平滑渡过中段。
    double psi = 0.0;
    if (u > 0.0 && u < 1.0) {
        double om = 1.0 - u;
        double om2 = om * om;
        double om7 = om2 * om2 * om2 * om;
        psi = (u * u * om7) / 0.0085100191120089;
    }

    double baseSx = 1.0 + (compactSx - 1.0) * w;
    double baseSy = 1.0 - (1.0 - compactSy) * h + 0.0365 * psi;
    double sx = fmax(0.35, fmin(1.18, baseSx * (1.0 - 0.009 * tension)));
    double sy = fmax(0.55, fmin(1.18, baseSy * (1.0 + 0.012 * tension)));

    shape.scaleX = sx;
    shape.scaleY = sy;
    shape.capsuleWidth = restCapsuleWidth * sx;
    shape.capsuleHeight = restCapsuleHeight * sy;
    shape.cornerRadius = 0.5 * fmin(shape.capsuleWidth, shape.capsuleHeight);

    // 纵向沉降：与高度收敛同频平顺过渡，消除中段顶边倒冲，落点精确吻合 2.4 * baseScale。
    double dropU;
    if (u <= 0.0) {
        dropU = 0.62 * u;
    } else if (u >= 1.0) {
        dropU = 1.0 + 0.94 * (u - 1.0);
    } else {
        dropU = u * (0.62 + u * (0.82 - 0.44 * u));
    }
    dropU = fmax(-0.18, fmin(1.18, dropU));
    double verticalDrop = (2.4 * dropU - 0.35 * tension) * scaleBase;

    // 拍摄圆键使用胶囊的纵向比例作等比缩放，任意手动尺寸均共享同一底边。
    double cameraScale = sy;
    double gapTravel = 0.80 * w + 0.20 * h;
    double gapScale = (1.0 - 0.22 * gapTravel) * (1.0 - 0.012 * tension);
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
    double liftWindow = u01 * (1.0 - u01);
    shape.iconOffsetY = -6.8 * (DKFeedItemLift(u) + 0.36 * liftWindow * liftWindow);

    // 标题扩大淡入淡出区间，前段保留字形大小，几何周期两端保持稳定基线。
    shape.captionAlpha = 1.0 - DKSiriaiSmoothstep(0.01, 0.49, u01);
    double relScale = 1.0 - 0.22 * DKSiriaiSmoothstep(0.0, 1.0, u);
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

// SiriAI 方向编排连续混合器（帧率无关精确指数解，60Hz/120Hz 一致）：
// 0.0 = 三阶段收缩编排（初收束 → 液态内聚 → 精致短线）；
// 1.0 = 六阶段反向展开编排（短线延展 → 胶囊恢复 → 玻璃材质 → 拍摄圆键 → 图标 → 文字）；
// 中途反向拖动时平滑连续过渡，彻底杜绝形态或元素跳变。
static inline double DKSiriaiDirectionBlendStep(double currentBlend, int expanding, double dt) {
    double cur = isfinite(currentBlend) ? fmax(0.0, fmin(1.0, currentBlend)) : 0.0;
    double target = expanding ? 1.0 : 0.0;
    if (!isfinite(dt) || dt <= 0.0) return cur;
    const double tau = 0.085;
    double alpha = 1.0 - exp(-dt / tau);
    double next = cur + (target - cur) * alpha;
    if (!isfinite(next) || fabs(target - next) <= 0.0005) return target;
    return fmax(0.0, fmin(1.0, next));
}

// SiriAI 速度光感/折射张力滤波器（帧率无关精确指数解）：拖动与形变期产生柔和光感变化，静止时精确归零。
static inline double DKSiriaiTensionStep(double currentTension, double velocity, double dt) {
    if (!isfinite(currentTension)) currentTension = 0.0;
    if (!isfinite(velocity)) velocity = 0.0;
    if (!isfinite(dt) || dt <= 0.0) return currentTension;
    double target = tanh(velocity / 4.2);
    double tau = (fabs(target) > fabs(currentTension)) ? 0.075 : 0.130;
    double alpha = 1.0 - exp(-dt / tau);
    double next = currentTension + (target - currentTension) * alpha;
    if (!isfinite(next) || (fabs(target) < 1e-5 && fabs(next) <= 0.0005)) {
        return 0.0;
    }
    return fmax(-1.0, fmin(1.0, next));
}

// SiriAI 越界平滑阻尼饱和（C2 连续），防止高速触边时出现过度拉伸或压扁。
static inline double DKSiriaiSoftOvertravel(double overtravel) {
    if (!isfinite(overtravel) || overtravel == 0.0) return 0.0;
    const double openLimit = 0.12;
    const double lineLimit = 0.09;
    if (overtravel < 0.0) {
        return -openLimit * tanh((-overtravel) / openLimit);
    }
    return lineLimit * tanh(overtravel / lineLimit);
}

// 判断起手/松手时是否应继续保持「收缩后隐藏短线」已淡出状态：
// 当底栏/顶栏已处于收缩态且开启了隐藏短线，并且短线正在淡出或已越过可见白线区（> 1.16），
// 继续上滑切换下一个视频或手指微触抖动时必须锁定隐藏态，绝不允许把短线重新闪出来。
static inline int DKSiriaiShouldPreserveHiddenLine(int compact, int hidesLine,
                                                   int currentlyFading, double materialProgress) {
    if (!compact || !hidesLine) return 0;
    if (currentlyFading) return 1;
    return isfinite(materialProgress) && materialProgress > (DKSiriaiWhiteProgress + 1e-4);
}

// 仅当用户明确产生向展开方向的真实拉动行程（target < 0.92，过滤起手 < 1pt 触控微颤与上滑越界回弹）时，
// 才解除短线隐藏锁并平滑唤醒胶囊。
static inline int DKSiriaiDragShouldWakeHiddenLine(double target) {
    return isfinite(target) && target < 0.92;
}

// SiriAI 统一材质与短线淡出连续步进（支持可选速度自适应倍率 speedScale）：
// 1.0 = 纯净原生液态玻璃，1.16 = 通透短线稳定态，1.34 = 短线完全淡出。
// 当 fadingLine=1 且仍处于收缩端驻留带（goal >= 0.92 且 geometry >= 0.92）时严格保持 DKSiriaiHiddenProgress，
// 彻底杜绝开启「收缩后隐藏短线」后上滑切到下一个视频时短线短暂闪出的问题！
static inline double DKSiriaiMaterialStepScaled(double currentMaterial, double prevGeometry,
                                                double geometry, double goal,
                                                int fadingLine, int reduceMotion,
                                                double dt, double speedScale) {
    double mat = isfinite(currentMaterial) ? fmax(1.0, fmin(DKSiriaiHiddenProgress, currentMaterial)) : 1.0;
    double rateMul = (isfinite(speedScale) && speedScale > 0.2) ? fmax(0.45, fmin(2.20, speedScale)) : 1.0;
    int stayHidden = fadingLine && isfinite(goal) && isfinite(geometry)
        && goal >= 0.92 && geometry >= 0.92;
    double expected = stayHidden
        ? DKSiriaiHiddenProgress
        : ((goal >= 0.999 && geometry >= 0.985)
            ? (fadingLine ? DKSiriaiHiddenProgress : DKSiriaiWhiteProgress)
            : 1.0);
    if (reduceMotion) return expected;
    if (!isfinite(dt) || dt <= 0.0) return mat;

    if (expected > 1.0) {
        if (mat == expected) return mat;
        int inFadeBand = (expected > DKSiriaiWhiteProgress) || (mat > DKSiriaiWhiteProgress);
        double rate = (inFadeBand
            ? ((DKSiriaiHiddenProgress - DKSiriaiWhiteProgress) / 0.22)
            : ((DKSiriaiWhiteProgress - 1.0) / 0.15)) * rateMul;
        double diff = expected - mat;
        double step = rate * dt;
        return fabs(diff) <= step ? expected : (mat + copysign(step, diff));
    }

    // 初始下拉先按时间唤醒短线；展开行程加快融合，不在某个几何阈值整帧跳到玻璃。
    double travel = fmax(0.0, DKSiriaiGeometryProgress(prevGeometry) - DKSiriaiGeometryProgress(geometry));
    return fmax(1.0, mat - (1.38 * rateMul * dt + 0.62 * travel));
}

static inline double DKSiriaiMaterialStep(double currentMaterial, double prevGeometry,
                                          double geometry, double goal,
                                          int fadingLine, int reduceMotion, double dt) {
    return DKSiriaiMaterialStepScaled(currentMaterial, prevGeometry, geometry, goal,
                                      fadingLine, reduceMotion, dt, 1.0);
}

// 短线稳定后的极轻微材质呼吸曲线（4.4s 慢周期，透明度仅向下柔缓呼吸 10%，无缩放、无闪烁、零高频 CPU 依赖）。
static inline double DKSiriaiBreathOpacity(double baseOpacity, double elapsedSeconds,
                                           int breathingActive, int reduceMotion) {
    if (!isfinite(baseOpacity) || baseOpacity <= 0.0) return 0.0;
    double base = fmax(0.0, fmin(1.0, baseOpacity));
    if (!breathingActive || reduceMotion || !isfinite(elapsedSeconds) || elapsedSeconds <= 0.0) {
        return base;
    }
    const double period = 4.4;
    const double twoPi = 6.28318530717958647692;
    double wave = 0.5 - 0.5 * cos((twoPi * elapsedSeconds) / period);
    return base * (1.0 - 0.10 * wave);
}

// 短线呼吸允许判定：仅在短线完全稳定、未淡出、无用户拖动、无原生覆盖、未开减少动态效果时启用。
static inline int DKSiriaiBreathEligible(int compact, int following, int fadingLine,
                                         int nativeCover, int reduceMotion,
                                         double geometry, double velocity,
                                         double surfaceAlpha, double whiteAmount) {
    if (!compact || following || fadingLine || nativeCover || reduceMotion) return 0;
    if (!isfinite(geometry) || !isfinite(velocity) || !isfinite(surfaceAlpha) || !isfinite(whiteAmount)) return 0;
    return fabs(geometry - 1.0) <= 1e-6 && fabs(velocity) <= 1e-4
        && fabs(surfaceAlpha - 1.0) <= 1e-6 && fabs(whiteAmount - 1.0) <= 1e-6;
}

// 短线呼吸被打断时的连续接管缩放：读取当前 presentationLayer.opacity 相对 model opacity 的比值，
// 消除移除 CABasicAnimation 瞬间的 10% 亮跳，随后在非淡出路径中平滑回归 1.0。
static inline double DKSiriaiBreathTakeoverScale(double modelOpacity, double presentedOpacity) {
    if (!isfinite(modelOpacity) || modelOpacity <= 1e-4 || !isfinite(presentedOpacity)) return 1.0;
    double clampedPresented = fmax(0.0, fmin(1.0, presentedOpacity));
    double scale = clampedPresented / modelOpacity;
    return fmax(0.80, fmin(1.05, scale));
}

static inline double DKSiriaiBreathTakeoverStep(double currentScale, double dt) {
    if (!isfinite(currentScale)) return 1.0;
    if (fabs(currentScale - 1.0) <= 0.0005) return 1.0;
    if (!isfinite(dt) || dt <= 0.0) return currentScale;
    double alpha = 1.0 - exp(-dt / 0.09);
    double next = currentScale + (1.0 - currentScale) * alpha;
    return fabs(next - 1.0) <= 0.0005 ? 1.0 : next;
}

// 手指按住静止时的软暂停判定：仅暂停 DisplayLink 并清空帧时间戳，绝不调用 Finish 破坏跟手会话。
static inline int DKFeedCanSoftPauseWhileFollowing(int following, int springSettled, int matSettled,
                                                   int blendSettled, int breathTakeoverSettled,
                                                   int visualChanged) {
    return (following && springSettled && matSettled && blendSettled
            && breathTakeoverSettled && !visualChanged) ? 1 : 0;
}

// 方向编排迟滞判定：跟手阶段仅当目标相对当前进度超出明确迟滞带（±0.018）才翻转展开/收起编排，
// 防止拇指停顿、微颤或弹簧微小过冲触发 expandBlend 0↔1 反复震荡（消除 SiriAI ±10pt 与 TikTok 宽度抖动）。
static inline int DKFeedResolveExpandingIntent(int following, int compact,
                                               double goal, double shown,
                                               int currentExpanding) {
    if (!following) return compact ? 0 : 1;
    if (!isfinite(goal) || !isfinite(shown)) return currentExpanding ? 1 : 0;
    const double hysteresis = 0.018;
    if (currentExpanding) {
        return (goal > shown + hysteresis) ? 0 : 1;
    }
    return (goal < shown - hysteresis) ? 1 : 0;
}

// ProMotion (60/80/120Hz) 与软暂停唤醒帧时间归一化：
// 单调维护上一帧目标时间戳，防止刷新率切换（60Hz→120Hz）导致 targetTimestamp 回退或掉帧 dt 突刺引发速度毛刺。
static inline double DKFeedSanitizeFrameDelta(double targetTimestamp, double linkTimestamp,
                                              double *lastFrameTimestamp) {
    double fallback = (isfinite(targetTimestamp) && isfinite(linkTimestamp)
                       && targetTimestamp > linkTimestamp)
        ? (targetTimestamp - linkTimestamp)
        : (1.0 / 120.0);
    if (!isfinite(fallback) || fallback < (1.0 / 240.0) || fallback > (1.0 / 30.0)) {
        fallback = 1.0 / 120.0;
    }
    double dt = fallback;
    if (lastFrameTimestamp && isfinite(*lastFrameTimestamp) && *lastFrameTimestamp > 0.0
        && isfinite(targetTimestamp)) {
        double raw = targetTimestamp - *lastFrameTimestamp;
        if (raw >= (1.0 / 240.0) && raw <= (1.0 / 24.0)) {
            dt = raw;
        } else if (raw > (1.0 / 24.0)) {
            dt = 1.0 / 30.0;
        } else {
            dt = fallback;
        }
    }
    if (lastFrameTimestamp && isfinite(targetTimestamp) && targetTimestamp > 0.0) {
        if (*lastFrameTimestamp <= 0.0 || targetTimestamp > *lastFrameTimestamp) {
            *lastFrameTimestamp = targetTimestamp;
        }
    }
    return fmax(1.0 / 240.0, fmin(1.0 / 30.0, dt));
}

// 延迟淡出任务 generation + session 双重校验：任何旧任务绝不可覆盖已切换/重新拖动的新状态。
static inline int DKSiriaiCanAcceptFadeTicket(unsigned long ticket, unsigned long currentGeneration,
                                              unsigned long ticketSession, unsigned long currentSession,
                                              int following, int hidesLine, int compact) {
    return (ticket == currentGeneration
         && ticketSession == currentSession
         && !following && hidesLine && compact) ? 1 : 0;
}

static inline double DKSiriaiFadeCurve(double from, double to, double progress) {
    double t = fmax(0.0, fmin(1.0, (progress - from) / (to - from)));
    return t * t * t * (10.0 + t * (-15.0 + 6.0 * t));
}

// SiriAI 进化版液态形态解算器：
// · 收缩（expandBlend=0）：第一阶段初收束（高先轻降、字图柔和渐隐、圆键靠拢）→ 第二阶段液态内聚（左右边缘自然收束，保持优雅纵横比与圆角）→ 第三阶段精致通透短线；
// · 反向展开（expandBlend=1）：1.短线横向自然延展 → 2.胶囊轮廓舒展恢复 → 3.玻璃材质平滑叠回 → 4.拍摄圆键自然出现 → 5.图标恢复 → 6.文字最后恢复；
// · 两套编排共享同一连续 progress 与两端静息态，通过 expandBlend 连续混合，正反向随时切换零跳变。
static inline DKSiriaiLiquidGeometry DKSiriaiLiquidShape(double capsuleWidth, double capsuleHeight,
                                                         double camera, double gap, double bottomLimit,
                                                         double progress, double materialProgress,
                                                         double expandBlend, double motionTension) {
    DKSiriaiLiquidGeometry shape = {0};
    if (!isfinite(capsuleWidth) || capsuleWidth <= 0.0
        || !isfinite(capsuleHeight) || capsuleHeight <= 0.0
        || !isfinite(bottomLimit) || bottomLimit <= 0.0) {
        return shape;
    }
    int hasCamera = isfinite(camera) && camera > 0.0;
    double cam = hasCamera ? camera : 0.0;
    double gap0 = (hasCamera && isfinite(gap) && gap > 0.0) ? gap : 0.0;
    double b = isfinite(expandBlend) ? fmax(0.0, fmin(1.0, expandBlend)) : 0.0;
    double tension = isfinite(motionTension) ? fmax(-1.0, fmin(1.0, motionTension)) : 0.0;
    double matP = isfinite(materialProgress) ? fmax(1.0, fmin(DKSiriaiHiddenProgress, materialProgress)) : 1.0;

    double p = DKSiriaiGeometryProgress(progress);
    double e = 1.0 - p;

    double totalWidth = capsuleWidth + gap0 + cam;
    double groupHeight0 = fmax(capsuleHeight, cam);
    double thin = fmin(capsuleHeight, fmax(2.0, fmin(4.0, capsuleHeight * 0.037)));
    double lineWidth = totalWidth * DKSiriaiLineWidthRatio;
    double endBottom = fmin(groupHeight0 * 1.14 + thin * 0.5, bottomLimit);

    // 1. 收缩起手保留胶囊高度，中段两侧逐渐内聚，宽度曲线峰值斜率约 1.12。
    double collapseH = p * (1.10 + p * (0.04 - 0.14 * p));
    double collapseW = p * (0.78 + p * (0.68 - 0.46 * p));
    // 展开先恢复宽度，再抬起胶囊上缘；两端与收缩使用相同的静止几何。
    double expandW = p * (0.60 + p * (0.26 + 0.14 * p));
    double expandH = p * (1.40 + p * (-0.10 - 0.30 * p));

    double wTravel = collapseW + (expandW - collapseW) * b;
    double hTravel = collapseH + (expandH - collapseH) * b;

    double restBottom = fmin(groupHeight0, bottomLimit);
    double dropTravel = hTravel * (0.32 + 0.68 * wTravel);
    // 先轻抬下缘，再沿可用高度回落；两端已限制在安全区，无需在中段截断曲线。
    double gathering = 0.16 * restBottom * hTravel * (1.0 - hTravel) * (1.0 - wTravel);
    double bottom = restBottom + (endBottom - restBottom) * dropTravel - gathering;

    shape.width = capsuleWidth + (lineWidth - capsuleWidth) * wTravel;
    shape.height = capsuleHeight + (thin - capsuleHeight) * hTravel;
    shape.cornerRadius = 0.5 * fmin(shape.width, shape.height);
    shape.centerY = bottom - shape.height * 0.5;

    // 2. 拍摄圆键：收缩阶段逐渐并入整体形态并柔隐；展开阶段待短线延展、轮廓与玻璃恢复后自然浮现。
    //    收缩时圆键缩放与间距略早于淡出归零、展开时淡入略早于缩放起势，保证整组视觉中轴全程严格居中零漂移。
    double collapseCamScale = 1.0 - DKSiriaiSmoothstep(0.0, 0.62, p);
    double collapseCamAlpha = 1.0 - DKSiriaiFadeCurve(0.17, 0.67, p);
    double collapseGapRatio = 1.0 - DKSiriaiSmoothstep(0.0, 0.60, p);

    double expandCamScale = DKSiriaiSmoothstep(0.30, 0.88, e);
    double expandCamAlpha = DKSiriaiFadeCurve(0.25, 0.77, e);
    double expandGapRatio = DKSiriaiSmoothstep(0.32, 0.86, e);

    shape.cameraScale = hasCamera ? (collapseCamScale + (expandCamScale - collapseCamScale) * b) : 0.0;
    shape.cameraAlpha = hasCamera ? (collapseCamAlpha + (expandCamAlpha - collapseCamAlpha) * b) : 0.0;
    shape.gap = hasCamera ? (gap0 * (collapseGapRatio + (expandGapRatio - collapseGapRatio) * b)) : 0.0;

    double curCamW = hasCamera ? (cam * shape.cameraScale) : 0.0;
    double curGroupW = shape.width + shape.gap + curCamW;
    double left = (totalWidth - curGroupW) * 0.5;
    shape.centerX = left + shape.width * 0.5;
    shape.cameraX = hasCamera ? (left + shape.width + shape.gap + curCamW * 0.5) : 0.0;
    shape.cameraY = hasCamera ? (bottom - curCamW * 0.5) : shape.centerY;

    // 3. 图标与文字独立节奏：收缩时文字先渐隐、图标随行渐隐；展开时拍摄键→图标→文字依次自然恢复。
    double collapseIconAlpha = 1.0 - DKSiriaiFadeCurve(0.12, 0.62, p);
    double collapseIconScale = 1.0 - 0.36 * DKSiriaiSmoothstep(0.0, 0.65, p);
    double expandIconAlpha = DKSiriaiFadeCurve(0.41, 0.86, e);
    double expandIconScale = 0.64 + 0.36 * DKSiriaiSmoothstep(0.40, 0.88, e);

    shape.iconAlpha = collapseIconAlpha + (expandIconAlpha - collapseIconAlpha) * b;
    shape.iconScale = collapseIconScale + (expandIconScale - collapseIconScale) * b;

    double collapseCaptionAlpha = 1.0 - DKSiriaiFadeCurve(0.025, 0.39, p);
    double expandCaptionAlpha = DKSiriaiFadeCurve(0.62, 1.0, e);
    shape.captionAlpha = collapseCaptionAlpha + (expandCaptionAlpha - collapseCaptionAlpha) * b;

    // UIKit 把偏移乘回独立图标比例。先在视觉坐标中确定中心，再换算回按钮坐标。
    double iconLift = 1.0 - DKSiriaiSmoothstep(0.15, 0.64, p);
    shape.iconOffsetY = -6.8 * iconLift / shape.iconScale;
    shape.captionOffsetY = 13.2 / shape.iconScale;
    double captionVisualScale = 1.0 - 0.18 * DKSiriaiSmoothstep(0.0, 0.55, p);
    // 标题宽度不超过列间距的同一缩放比例，长标题在反向展开的半透明阶段也不挤到邻列。
    shape.captionScale = fmin(captionVisualScale, shape.width / capsuleWidth) / shape.iconScale;

    // 4. 短线与原生液态玻璃连续交叉融合：将白线显影严格限制在细短线带宽内，
    // 消除最大化→小横条中段白闪，并保证交叉过渡期 fmax(whiteAmount, glassAlpha) 饱满无黑洞。
    double lineBand = 1.0 - DKSiriaiSmoothstep(thin + 0.35, thin + 4.8, shape.height);
    double geoWhiteCollapse = 0.38 * DKSiriaiFadeCurve(0.88, 1.0, p);
    double geoWhiteExpand = 0.38 * (1.0 - DKSiriaiFadeCurve(0.02, 0.18, e));
    double geoWhite = (geoWhiteCollapse + (geoWhiteExpand - geoWhiteCollapse) * b) * lineBand;
    double matWhite = DKSiriaiSmoothstep(1.0, DKSiriaiWhiteProgress, matP) * lineBand;
    shape.whiteAmount = geoWhite + (1.0 - geoWhite) * matWhite;
    double hideBand = 1.0 - DKSiriaiSmoothstep(thin + 2.2, thin + 5.6, shape.height);
    shape.surfaceAlpha = 1.0 - hideBand * DKSiriaiSmoothstep(DKSiriaiWhiteProgress, DKSiriaiHiddenProgress, matP);
    shape.glassAlpha = shape.surfaceAlpha * (1.0 - DKSiriaiSmoothstep(0.54, 0.99, shape.whiteAmount));

    const double pi = 3.14159265358979323846;
    double morphGlow = sin(pi * p) * 0.65 + 0.35 * DKSiriaiSmoothstep(0.65, 1.0, p);
    double motionGlow = 0.30 * fabs(tension) * (1.0 - 0.5 * shape.whiteAmount);
    shape.luminousSheen = fmax(0.0, fmin(1.0, (morphGlow + motionGlow) * shape.surfaceAlpha));

    // 记录端点解析一阶导数，供回弹阶段与主曲线在 p=0 / p=1 精确 C1 切线衔接。
    const double spanRatio = 1.0 - DKSiriaiLineWidthRatio;
    const double s0 = DKSiriaiOpenElasticScale / (spanRatio * 1.18);
    const double s1 = (DKSiriaiLineWidthRatio * DKSiriaiCompactElasticScale) / (spanRatio * 0.82);
    if (progress <= 0.0) {
        double dw = 0.78 + (0.60 - 0.78) * b;
        double dh = 1.10 + (1.40 - 1.10) * b;
        shape.endpointWidthSlope = (lineWidth - capsuleWidth) * dw * s0;
        shape.endpointHeightSlope = (thin - capsuleHeight) * dh * s0;
        shape.endpointBottomSlope = ((endBottom - restBottom) * (0.32 * dh) - 0.16 * restBottom * dh) * s0;
        shape.hasEndpointTangents = 1;
    } else if (progress >= 1.0) {
        double dw = 0.76 + (1.54 - 0.76) * b;
        double dh = 0.76 + (0.30 - 0.76) * b;
        shape.endpointWidthSlope = (lineWidth - capsuleWidth) * dw * s1;
        shape.endpointHeightSlope = (thin - capsuleHeight) * dh * s1;
        shape.endpointBottomSlope = (endBottom - restBottom) * (dh + 0.68 * dw) * s1;
        shape.hasEndpointTangents = 1;
    }

    return shape;
}

static inline double DKSiriaiBoundedTangentDelta(double overtravel, double slope, double maxMagnitude) {
    if (!isfinite(overtravel) || !isfinite(slope) || !isfinite(maxMagnitude)
        || overtravel == 0.0 || fabs(slope) <= 1e-12 || maxMagnitude <= 1e-12) {
        return 0.0;
    }
    return maxMagnitude * tanh((slope * overtravel) / maxMagnitude);
}

// SiriAI 液态形态越界回弹：在 p=0 / p=1 处与主曲线一阶导数精确衔接，同时独立执行 bottomLimit 安全区限幅，
// 保持整组严格水平居中、圆角自洽及胶囊与拍摄键底边对齐。
static inline void DKSiriaiLiquidApplyRebound(DKSiriaiLiquidGeometry *shape, double overtravel,
                                              double groupWidth, double camera, double bottomLimit) {
    if (!shape || !isfinite(overtravel) || overtravel == 0.0 || shape->height <= 0.0
        || !isfinite(groupWidth) || groupWidth <= 0.0 || !isfinite(bottomLimit) || bottomLimit <= 0.0) return;
    double soft = DKSiriaiSoftOvertravel(overtravel);
    if (shape->hasEndpointTangents) {
        double oldBottom = shape->centerY + shape->height * 0.5;
        double maxW = (overtravel < 0.0) ? (shape->width * 0.08) : (shape->width * 0.16);
        double maxH = (overtravel < 0.0) ? (shape->height * 0.08) : (shape->height * 0.28);
        double maxB = fmax(2.0, 0.08 * fmax(shape->height, bottomLimit * 0.25));

        double newW = shape->width + DKSiriaiBoundedTangentDelta(overtravel, shape->endpointWidthSlope, maxW);
        double newH = shape->height + DKSiriaiBoundedTangentDelta(overtravel, shape->endpointHeightSlope, maxH);
        double newBottom = oldBottom + DKSiriaiBoundedTangentDelta(overtravel, shape->endpointBottomSlope, maxB);

        // 安全区限幅独立于端点切线计算：仅在触及底边安全区或极端尺寸下限时介入。
        if (newH < 1.0) newH = 1.0;
        if (newH > bottomLimit) newH = bottomLimit;
        if (newW < newH + 1.0) newW = newH + 1.0;
        if (newBottom > bottomLimit) newBottom = bottomLimit;

        double camScale = shape->cameraScale;
        if (camera > 0.0 && camScale > 0.0 && overtravel < 0.0) {
            // 主曲线在 p=0+ 处 d(cameraScale)/dp = 0；二阶项保证 C1 零折角同时保留轻微弹性呼吸。
            double bloom = 1.0 + 1.8 * soft * soft;
            camScale = fmin(camScale * bloom, bottomLimit / camera);
        }
        double scaledCameraDiameter = (camera > 0.0) ? (camera * camScale) : 0.0;
        double left = (groupWidth - newW - shape->gap - scaledCameraDiameter) * 0.5;
        shape->width = newW;
        shape->height = newH;
        shape->cornerRadius = 0.5 * fmin(newW, newH);
        shape->centerX = left + newW * 0.5;
        shape->centerY = newBottom - newH * 0.5;
        if (camera > 0.0) {
            shape->cameraScale = camScale;
            shape->cameraX = left + newW + shape->gap + scaledCameraDiameter * 0.5;
            shape->cameraY = newBottom - scaledCameraDiameter * 0.5;
        } else {
            shape->cameraY = shape->centerY;
        }
        if (overtravel < 0.0) {
            shape->iconScale *= (1.0 + 1.8 * soft * soft);
        }
        return;
    }

    double sx = 1.0 - (soft < 0.0 ? DKSiriaiOpenElasticScale : 1.05) * soft;
    double cameraRadius = (camera > 0.0) ? camera * shape->cameraScale * 0.5 : 0.0;
    double top = shape->centerY - shape->height * 0.5;
    double bottom = shape->centerY + shape->height * 0.5;
    if (cameraRadius > 0.0) {
        top = fmin(top, shape->cameraY - cameraRadius);
        bottom = fmax(bottom, shape->cameraY + cameraRadius);
    }
    double height = fmax(1e-6, bottom - top);
    double sy = fmin(sx, bottomLimit / height);
    double newTop = fmax(0.0, fmin(bottomLimit - height * sy, top + height * (1.0 - sy) * 0.5));
    shape->width *= sx;
    shape->gap *= sx;
    double scaledCameraDiameter = 2.0 * cameraRadius * sy;
    double left = (groupWidth - shape->width - shape->gap - scaledCameraDiameter) * 0.5;
    shape->centerX = left + shape->width * 0.5;
    if (camera > 0.0) {
        shape->cameraX = left + shape->width + shape->gap + scaledCameraDiameter * 0.5;
        shape->cameraY = newTop + (shape->cameraY - top) * sy;
        shape->cameraScale *= sy;
    }
    shape->centerY = newTop + (shape->centerY - top) * sy;
    shape->height *= sy;
    shape->cornerRadius = 0.5 * fmin(shape->width, shape->height);
    shape->iconScale *= sy;
}

#include "DKTikTokDockLiquid.h"

#endif
