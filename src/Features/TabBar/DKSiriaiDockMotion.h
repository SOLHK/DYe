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
    DKFeedPanDecision out = { DKFeedPanActionNone, state->startedCompact, state->anchorProgress, 0.0 };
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
    double boost = fmin(1.50, ((alignedPtsPerSec - 320.0) / 420.0) * 0.34) * gapScale;
    if (boost > currentAligned) *velocity = toward * boost;
}

// 二阶连续弹簧（支持自适应刚度与阻尼）：去程欠阻尼单次呼吸，越顶回程无缝切换同频临界阻尼（C2 连续、零二次抖动）。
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

// 图标纵向让位系数：两端均 C1 连续平滑收束（u=0 柔和呼吸，u=1 零斜率落位正中），前中段保持充足文字间距。
static inline double DKFeedItemLift(double collapseProgress) {
    if (!isfinite(collapseProgress)) return 1.0;
    if (collapseProgress <= 0.0) return 1.0 - 0.30 * collapseProgress;
    if (collapseProgress >= 1.0) return 0.0;
    return 1.0 - collapseProgress * (0.30 + collapseProgress * (0.20 + collapseProgress * (2.70 - 2.20 * collapseProgress)));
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
