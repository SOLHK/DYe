//
//  DKFeedHorizontalWake.h
//  DYKiller / Dye
//
//  纯 C11、帧率无关的核心算法与状态机：
//  1. 横向拉动 / 微横拉唤醒状态机（TikTok / SiriAI 底栏与顶栏 + Instagram 顶栏）；
//  2. Instagram Reels 顶栏方向识别与防抖显隐状态机（区分手指方向与内容滚动偏移，
//     处理初次进入、顶部边界强制显示、微动防抖、快速滑动响应、停滑保态与连续切视频防闪烁）；
//  3. Instagram Reels 顶栏平移 + 透明姿态解算器；
//  4. Instagram 风格互动数字格式化器（196 / 2,555 / 1.2万 / 18.7万）。
//

#ifndef DKFeedHorizontalWake_h
#define DKFeedHorizontalWake_h

#include <math.h>
#include <stddef.h>
#include <stdio.h>
#include "../TabBar/DKSiriaiDockMotion.h"

/* === 1. 横向拉动 / 微横拉唤醒状态机 === */

static const double DKHorizontalWakeDeadZone = 3.0;
static const double DKHorizontalWakeCommitDistance = 7.0;
static const double DKHorizontalWakeProjectedCommit = 7.5;
static const double DKHorizontalWakeFlickProjection = 0.045;
static const double DKHorizontalWakeFullStroke = 52.0; // 拓宽至自然拇指横滑弧长，消除 26pt 骤然弹开感
static const double DKHorizontalWakeMinRatio = 1.20;
static const double DKHorizontalWakeVerticalRejectY = 6.0;
static const double DKHorizontalWakeVerticalRejectRatio = 0.92;

typedef enum {
    DKHorizontalWakeActionNone = 0,
    DKHorizontalWakeActionUpdate = 1,
    DKHorizontalWakeActionCommit = 2,
    DKHorizontalWakeActionCancel = 3,
    DKHorizontalWakeActionDisqualified = 4,
} DKHorizontalWakeAction;

typedef struct {
    int active;              // 已进入横向跟手阶段（1 = 正在驱动展开过渡）
    int disqualified;        // 已被纵向滑动/表滚动淘汰（1 = 本次触摸不再触发横向唤醒）
    int direction;           // -1 = 左滑, +1 = 右滑, 0 = 未定
    double maxAbsDx;         // 本次触摸累计最大横向位移绝对值
    double lastAbsDx;        // 最近一次横向位移绝对值
    double lastVelX;         // 最近一次横向速度（pt/s）
} DKFeedHorizontalWakeState;

typedef struct {
    DKHorizontalWakeAction action;
    double expandFraction;   // [0, 1]：0 = 保持原最小化进度，1 = 已拉满到完全最大化
    double horizontalStroke; // 扣除死区后的有效横向位移（pt）
    double releaseSpeed;     // 用于驱动 TikTok/SiriAI 展开弹簧的等效正速度（>= 0）
} DKFeedHorizontalWakeDecision;

static inline void DKFeedHorizontalWakeReset(DKFeedHorizontalWakeState *state) {
    if (!state) return;
    state->active = 0;
    state->disqualified = 0;
    state->direction = 0;
    state->maxAbsDx = 0.0;
    state->lastAbsDx = 0.0;
    state->lastVelX = 0.0;
}

// 起手即时柔顺跟手 + 末端零冲击收束的 C1 单调 Hermite 曲线：
// H(0)=0, H(1)=1, H'(0)=0.64（消除初段死滞后中段猛冲）, H'(1)=0（末端自然贴合最大化）
static inline double DKHorizontalWakeEaseOutCurve(double stroke, double fullStroke) {
    if (!isfinite(stroke) || fullStroke <= 0.0 || stroke <= 0.0) return 0.0;
    double x = fmax(0.0, fmin(1.0, stroke / fullStroke));
    const double m0 = 0.64;
    return x * (m0 + x * ((3.0 - 2.0 * m0) + x * (m0 - 2.0)));
}

static inline double DKHorizontalWakeMapReleaseSpeed(double speed, int cancelled) {
    double floorSpeed = cancelled ? 260.0 : 180.0;
    double gentle = floorSpeed + fmin(speed, 180.0) * 0.24;
    double scaled = gentle + fmax(0.0, speed - 180.0) * 0.42;
    return fmin(560.0, fmax(floorSpeed, scaled));
}

static inline double DKFeedHorizontalWakeTarget(double anchorProgress, double expandFraction) {
    double base = isfinite(anchorProgress) ? fmax(0.0, fmin(1.0, anchorProgress)) : 1.0;
    double frac = isfinite(expandFraction) ? fmax(0.0, fmin(1.0, expandFraction)) : 0.0;
    return base * (1.0 - frac);
}

static inline DKFeedHorizontalWakeDecision DKFeedHorizontalWakeStep(DKFeedHorizontalWakeState *state,
                                                                    double dx,
                                                                    double dy,
                                                                    double velocityX,
                                                                    double scrollDeltaY,
                                                                    int ended,
                                                                    int cancelled) {
    DKFeedHorizontalWakeDecision out = { DKHorizontalWakeActionNone, 0.0, 0.0, 0.0 };
    if (!state) return out;
    if (state->disqualified) {
        out.action = DKHorizontalWakeActionDisqualified;
        return out;
    }
    if (!isfinite(dx) || !isfinite(dy)) {
        if (ended) out.action = DKHorizontalWakeActionCancel;
        return out;
    }

    double absDx = fabs(dx);
    double absDy = fabs(dy);
    double velX = isfinite(velocityX) ? velocityX : 0.0;
    double scrollY = isfinite(scrollDeltaY) ? scrollDeltaY : 0.0;

    if (fabs(scrollY) >= DKFeedScrollLockThreshold
        || (!state->active && absDy >= DKHorizontalWakeVerticalRejectY
            && absDy >= absDx * DKHorizontalWakeVerticalRejectRatio)) {
        state->disqualified = 1;
        out.action = state->active ? DKHorizontalWakeActionCancel : DKHorizontalWakeActionDisqualified;
        return out;
    }

    if (absDx > state->maxAbsDx) state->maxAbsDx = absDx;
    state->lastAbsDx = absDx;
    if (fabs(velX) > 1e-3) state->lastVelX = velX;

    if (!state->active) {
        if (absDx >= DKHorizontalWakeDeadZone && absDx > DKHorizontalWakeMinRatio * absDy) {
            state->active = 1;
            state->direction = dx < 0.0 ? -1 : 1;
        }
    }

    double stroke = fmax(0.0, state->maxAbsDx - DKHorizontalWakeDeadZone);
    double liveStroke = fmax(0.0, absDx - DKHorizontalWakeDeadZone);
    // 双向连续跟手：去除 0.72 硬锁棘轮，使最小化状态下左滑或右滑跟手与微回拉均自然顺滑无跳变
    double effectiveStroke = state->active ? liveStroke : 0.0;
    double expandFrac = state->active ? DKHorizontalWakeEaseOutCurve(effectiveStroke, DKHorizontalWakeFullStroke) : 0.0;
    double speed = fabs(velX) > 1e-3 ? fabs(velX) : fabs(state->lastVelX);

    if (ended) {
        double projected = state->maxAbsDx + speed * DKHorizontalWakeFlickProjection;
        int clearlyHorizontal = state->active
            || (state->maxAbsDx >= DKHorizontalWakeCommitDistance && absDx > DKHorizontalWakeMinRatio * absDy);
        int reversedBack = (state->active && state->maxAbsDx > 10.0 && absDx < DKHorizontalWakeCommitDistance * 0.65);
        if (clearlyHorizontal && !reversedBack
            && (state->maxAbsDx >= DKHorizontalWakeCommitDistance || projected >= DKHorizontalWakeProjectedCommit)) {
            out.action = DKHorizontalWakeActionCommit;
            out.expandFraction = 1.0;
            out.horizontalStroke = stroke;
            out.releaseSpeed = DKHorizontalWakeMapReleaseSpeed(speed, cancelled);
            return out;
        }
        out.action = state->active ? DKHorizontalWakeActionCancel : DKHorizontalWakeActionNone;
        out.expandFraction = 0.0;
        out.horizontalStroke = 0.0;
        return out;
    }

    if (state->active) {
        out.action = DKHorizontalWakeActionUpdate;
        out.expandFraction = expandFrac;
        out.horizontalStroke = effectiveStroke;
        out.releaseSpeed = fmin(560.0, speed * 0.52);
    }
    return out;
}

/* === 2. Instagram 顶栏方向识别与防抖显隐状态机 === */

static const double DKInsNavTopBoundaryY = 8.0;          // 顶部安全边界：contentOffset.y <= 8pt 强制显示顶栏
static const double DKInsNavHideThreshold = 26.0;        // 累计上滑（内容上移 / offset 增加）隐藏阈值（pt）
static const double DKInsNavRevealThreshold = 20.0;      // 累计下滑（内容下移 / offset 减少）显示阈值（pt）
static const double DKInsNavFastFlickVelocity = 520.0;   // 快速轻扫速度阈值（pt/s）
static const double DKInsNavFastMinDisplacement = 10.0;  // 快速轻扫仍需最小位移防误触（pt）
static const double DKInsNavBounceNoise = 2.0;           // 忽略 < 2pt 的单帧抖动
static const double DKInsNavReverseCooldown = 0.14;      // 140ms 连续翻页防闪烁反向冷却窗（用户非拖动减速期生效）

typedef enum {
    DKInsScrollNavEventNone = 0,
    DKInsScrollNavEventHide = 1,
    DKInsScrollNavEventShow = 2,
} DKInsScrollNavEvent;

typedef struct {
    int hidden;                // 当前逻辑态：0 = 显示（默认），1 = 隐藏
    int tracking;              // 是否处于用户真实手指拖动中
    int lastDirection;         // +1 = 内容上移(offset增 / 手指上滑)，-1 = 内容下移(offset减 / 手指下滑)，0 = 未定
    int hasLastOffset;         // 是否已记录基准 contentOffset.y
    double lastOffsetY;        // 上一次采样的 contentOffset.y
    double accumulatedDelta;   // 当前同向累计滚动位移（正 = offset 增加，负 = offset 减少）
    double lastCommitTime;     // 最近一次切换显隐状态的时间戳（秒），用于防闪烁
} DKInsScrollNavState;

typedef struct {
    DKInsScrollNavEvent event;
    int targetHidden;          // 期望目标态（0 = 显示，1 = 隐藏）
    double springOmega;        // 根据滑动速度自适应调整的弹簧角频率（快滑更快响应）
} DKInsScrollNavDecision;

static inline void DKInsScrollNavReset(DKInsScrollNavState *state, int initialHidden) {
    if (!state) return;
    state->hidden = initialHidden ? 1 : 0;
    state->tracking = 0;
    state->lastDirection = 0;
    state->hasLastOffset = 0;
    state->lastOffsetY = 0.0;
    state->accumulatedDelta = 0.0;
    state->lastCommitTime = -10.0;
}

static inline void DKInsScrollNavBeginDrag(DKInsScrollNavState *state, double contentOffsetY) {
    if (!state) return;
    state->tracking = 1;
    state->lastDirection = 0;
    state->accumulatedDelta = 0.0;
    if (isfinite(contentOffsetY)) {
        state->hasLastOffset = 1;
        state->lastOffsetY = contentOffsetY;
    }
}

static inline void DKInsScrollNavEndDrag(DKInsScrollNavState *state) {
    if (!state) return;
    state->tracking = 0;
    state->accumulatedDelta = 0.0;
}

// 依据真实滚动状态步进顶部导航显隐状态机：
// - contentOffsetY：当前列表 contentOffset.y（向下浏览下一个视频时增大，回看上一个视频时减小）
// - fingerVelocityY：手指在屏幕上的纵向速度（pt/s，UIPanGestureRecognizer 口径：手指上滑 < 0，手指下滑 > 0）
// - isDragging：1 = 用户手指正在拖动；0 = 减速滑行/回弹阶段
// - timestamp：单调递增时间戳（秒）
static inline DKInsScrollNavDecision DKInsScrollNavStep(DKInsScrollNavState *state,
                                                        double contentOffsetY,
                                                        double fingerVelocityY,
                                                        int isDragging,
                                                        double timestamp) {
    DKInsScrollNavDecision out = { DKInsScrollNavEventNone, state ? state->hidden : 0, 14.5 };
    if (!state || !isfinite(contentOffsetY)) return out;

    double now = isfinite(timestamp) ? timestamp : 0.0;
    double vel = isfinite(fingerVelocityY) ? fingerVelocityY : 0.0;

    // 规则 2：页面处于最顶部时，强制显示顶部导航（允许上滑离顶后再隐藏）。
    if (contentOffsetY <= DKInsNavTopBoundaryY) {
        state->lastOffsetY = contentOffsetY;
        state->hasLastOffset = 1;
        if (state->hidden) {
            state->hidden = 0;
            state->accumulatedDelta = 0.0;
            state->lastCommitTime = now;
            out.event = DKInsScrollNavEventShow;
            out.targetHidden = 0;
            out.springOmega = 16.5;
            return out;
        }
        // 在顶部尝试上滑离顶前不积累误触位移。
        if (!isDragging || vel >= 0.0) {
            state->accumulatedDelta = 0.0;
            return out;
        }
    }

    if (!state->hasLastOffset) {
        state->hasLastOffset = 1;
        state->lastOffsetY = contentOffsetY;
        return out;
    }

    double deltaOffset = contentOffsetY - state->lastOffsetY;
    state->lastOffsetY = contentOffsetY;

    // 停滑或极微抖动时严格保持当前显隐状态，绝不自动闪现或消失。
    if (fabs(deltaOffset) < DKInsNavBounceNoise) {
        return out;
    }

    // 非拖动期（分页吸附减速回弹）忽略反向微回弹，彻底消除连续切视频闪烁。
    if (!isDragging) {
        if ((now - state->lastCommitTime) < DKInsNavReverseCooldown) {
            return out;
        }
        // 惯性滑行时仅当同向持续大跨度位移才允许补判，绝不因吸附回弹反向闪烁。
        if (state->lastDirection != 0 && ((deltaOffset > 0.0 ? 1 : -1) != state->lastDirection)) {
            return out;
        }
    }

    int dir = (deltaOffset > 0.0) ? 1 : -1;
    if (dir != state->lastDirection) {
        state->lastDirection = dir;
        state->accumulatedDelta = deltaOffset;
    } else {
        state->accumulatedDelta += deltaOffset;
    }

    // 根据手指速度自适应调整响应速度（快速上滑/下滑更干脆，慢滑更丝滑）。
    double speedEnergy = DKSiriaiSmoothstep(220.0, 1200.0, fabs(vel));
    double adaptiveOmega = 13.8 + 7.2 * speedEnergy;

    // 隐藏条件：手指向上滑（vel <= 0）且内容向上移（contentOffset.y 增加，accumulatedDelta > 0）。
    if (!state->hidden && dir > 0) {
        int fastUp = (vel <= -DKInsNavFastFlickVelocity && state->accumulatedDelta >= DKInsNavFastMinDisplacement);
        int reachedHide = (state->accumulatedDelta >= DKInsNavHideThreshold) || fastUp;
        if (reachedHide && contentOffsetY > DKInsNavTopBoundaryY) {
            state->hidden = 1;
            state->accumulatedDelta = 0.0;
            state->lastCommitTime = now;
            out.event = DKInsScrollNavEventHide;
            out.targetHidden = 1;
            out.springOmega = adaptiveOmega;
            return out;
        }
    }

    // 显示条件：手指向下滑（vel >= 0）且内容向下移（contentOffset.y 减小，accumulatedDelta < 0）。
    if (state->hidden && dir < 0) {
        int fastDown = (vel >= DKInsNavFastFlickVelocity && state->accumulatedDelta <= -DKInsNavFastMinDisplacement);
        int reachedShow = (state->accumulatedDelta <= -DKInsNavRevealThreshold) || fastDown;
        if (reachedShow) {
            state->hidden = 0;
            state->accumulatedDelta = 0.0;
            state->lastCommitTime = now;
            out.event = DKInsScrollNavEventShow;
            out.targetHidden = 0;
            out.springOmega = adaptiveOmega;
            return out;
        }
    }

    return out;
}

/* === 2b. Instagram 顶栏原生 Pan 手势直驱状态机（彻底解决分页快滑脱手漏判与斜滑误显） === */

typedef struct {
    int active;
    int committedDir;          // 0 = 本次手势尚未触发；+1 = 已触发隐藏(上滑)；-1 = 已触发显示(下滑)
    double extremeY;           // 本次手势沿当前方向到达的最远 translationY，用于支持同一次拖动内丝滑反悔
    double lastValidVelY;      // 松手前最近一次有效纵向速度（避免 Ended 帧速度归零）
} DKInsPanNavState;

static inline void DKInsPanNavReset(DKInsPanNavState *state) {
    if (!state) return;
    state->active = 0;
    state->committedDir = 0;
    state->extremeY = 0.0;
    state->lastValidVelY = 0.0;
}

// 直接依据 UIPanGestureRecognizer 的真实手指位移与速度判定顶栏显隐：
// - translationY < 0：手指上滑（浏览下一个视频）→ 隐藏顶栏；
// - translationY > 0：手指向下滑（回看上一个视频 / 拉出顶栏）→ 显示顶栏；
// - 对快滑（速度投影）、短促分页轻扫、顶部下拉与同手势中途折返全部确定性响应，斜向上滑绝不误弹出顶栏。
static inline DKInsScrollNavDecision DKInsPanNavStep(DKInsPanNavState *state,
                                                     int currentHidden,
                                                     double translationX,
                                                     double translationY,
                                                     double velocityY,
                                                     double contentOffsetY,
                                                     int ended) {
    DKInsScrollNavDecision out = { DKInsScrollNavEventNone, currentHidden ? 1 : 0, 14.5 };
    if (!state || !isfinite(translationX) || !isfinite(translationY)) return out;

    double dx = translationX;
    double dy = translationY;
    double vel = isfinite(velocityY) ? velocityY : 0.0;
    double offsetY = isfinite(contentOffsetY) ? contentOffsetY : 0.0;

    if (!state->active) {
        state->active = 1;
        state->committedDir = 0;
        state->extremeY = dy;
        state->lastValidVelY = vel;
    }

    if (fabs(vel) > 15.0) {
        state->lastValidVelY = vel;
    }
    double effectiveVel = (fabs(vel) > 15.0) ? vel : state->lastValidVelY;

    // 明显横向滑动（如左滑进主页/右滑返回）直接忽略，不干扰纵向显隐。
    double absDx = fabs(dx);
    double absDy = fabs(dy);
    if (absDx > 10.0 && absDy < absDx * 0.95) {
        return out;
    }

    // 处于列表最顶部且未上滑离开时，始终显示顶栏。
    if (offsetY <= DKInsNavTopBoundaryY && dy >= -6.0 && currentHidden) {
        state->committedDir = -1;
        state->extremeY = dy;
        out.event = DKInsScrollNavEventShow;
        out.targetHidden = 0;
        out.springOmega = 16.0;
        return out;
    }

    // 追踪当前手势极值以支持“拖动中途明显反向”丝滑切换。
    if (state->committedDir > 0) {
        if (dy < state->extremeY) state->extremeY = dy;
        // 已经上滑触发隐藏后，若手指在同一拖动中明确回拉下滑 >= 22pt，允许立即滑出顶栏。
        double pullBack = dy - state->extremeY;
        if (pullBack >= 22.0 && effectiveVel >= -40.0) {
            state->committedDir = -1;
            state->extremeY = dy;
            double energy = DKSiriaiSmoothstep(220.0, 1100.0, fabs(effectiveVel));
            out.event = DKInsScrollNavEventShow;
            out.targetHidden = 0;
            out.springOmega = 14.2 + 5.6 * energy;
            return out;
        }
        return out;
    } else if (state->committedDir < 0) {
        if (dy > state->extremeY) state->extremeY = dy;
        // 已经下滑触发显示后，若手指在同一拖动中明确折返上滑 >= 26pt 且不在顶部，允许收起顶栏。
        double pushUp = state->extremeY - dy;
        if (pushUp >= 26.0 && effectiveVel <= 40.0 && offsetY > DKInsNavTopBoundaryY) {
            state->committedDir = 1;
            state->extremeY = dy;
            double energy = DKSiriaiSmoothstep(220.0, 1100.0, fabs(effectiveVel));
            out.event = DKInsScrollNavEventHide;
            out.targetHidden = 1;
            out.springOmega = 14.2 + 5.6 * energy;
            return out;
        }
        return out;
    }

    double speedEnergy = DKSiriaiSmoothstep(220.0, 1150.0, fabs(effectiveVel));
    double adaptiveOmega = 14.0 + 5.8 * speedEnergy;

    // 向下滑（dy > 0）：显示顶栏（灵敏可靠，涵盖慢拉、短轻扫、松手惯性投影）
    if (currentHidden && dy > 0.0 && absDy >= absDx * 1.05) {
        double projected = dy + (ended && effectiveVel > 0.0 ? effectiveVel * 0.055 : 0.0);
        int dragReached = (dy >= 16.0);
        int flickReached = (dy >= 7.0 && effectiveVel >= 320.0);
        int endReached = (ended && dy >= 5.0 && projected >= 16.0 && effectiveVel >= -40.0);
        if (dragReached || flickReached || endReached) {
            state->committedDir = -1;
            state->extremeY = dy;
            out.event = DKInsScrollNavEventShow;
            out.targetHidden = 0;
            out.springOmega = adaptiveOmega;
            return out;
        }
    }

    // 向上滑（dy < 0）：隐藏顶栏（要求已离开顶部或正向下一页翻页）
    if (!currentHidden && dy < 0.0 && absDy >= absDx * 1.05) {
        double projected = (-dy) + (ended && effectiveVel < 0.0 ? (-effectiveVel) * 0.055 : 0.0);
        int dragReached = ((-dy) >= 22.0);
        int flickReached = ((-dy) >= 9.0 && effectiveVel <= -380.0);
        int endReached = (ended && (-dy) >= 7.0 && projected >= 22.0 && effectiveVel <= 40.0);
        if ((dragReached || flickReached || endReached) && (offsetY > DKInsNavTopBoundaryY || (-dy) >= 24.0)) {
            state->committedDir = 1;
            state->extremeY = dy;
            out.event = DKInsScrollNavEventHide;
            out.targetHidden = 1;
            out.springOmega = adaptiveOmega;
            return out;
        }
    }

    return out;
}

/* === 2c. Instagram 顶栏严格翻页级显隐裁决（微上拉/微下提绝不显示，仅下滑回上一条视频才纵向显示） === */

typedef struct {
    int active;
    int committedEvent;        // 本次拖拽已触发的显隐事件
    double startOffsetY;       // 本次触摸起手时列表所在的基准页 contentOffset.y
    double pageHeight;         // 视频分页高度（pt，例如 956pt）
    double lastValidVelY;      // 松手前最近一次有效手指纵向速度（pt/s，上滑 < 0，下滑 > 0）
} DKInsFeedPagingNavState;

static inline void DKInsFeedPagingNavReset(DKInsFeedPagingNavState *state) {
    if (!state) return;
    state->active = 0;
    state->committedEvent = DKInsScrollNavEventNone;
    state->startOffsetY = 0.0;
    state->pageHeight = 0.0;
    state->lastValidVelY = 0.0;
}

static inline void DKInsFeedPagingNavBegin(DKInsFeedPagingNavState *state,
                                           double contentOffsetY,
                                           double pageHeight) {
    if (!state) return;
    double h = (isfinite(pageHeight) && pageHeight > 180.0) ? pageHeight : 844.0;
    double y = isfinite(contentOffsetY) ? fmax(0.0, contentOffsetY) : 0.0;
    // 吸附到当前所在视频页基准偏移，防止前一次微回弹残差干扰翻页判定。
    double snappedPageY = floor((y + h * 0.5) / h) * h;
    state->active = 1;
    state->committedEvent = DKInsScrollNavEventNone;
    state->startOffsetY = snappedPageY;
    state->pageHeight = h;
    state->lastValidVelY = 0.0;
}

// 纵向显隐严格规则：
// 1. 向上滑浏览下一条视频（dy < 0）：正常平滑收起顶栏；
// 2. 在当前视频微微上拉或微微下提（无论 10pt..180pt 慢拉回弹还是在首条视频下拉刷新微提）：严禁弹出顶栏！
// 3. 只有真正下滑翻回上一条视频（存在上一页 startOffsetY >= 0.5*pageHeight，且下拉跨越 >= 44% 页高，
//    或松手触发分页回翻轻扫 dy >= 38pt 且有效下滑速度 >= 460pt/s / 实际偏移已回跨 >= 36% 页高）才纵向恢复顶栏！
//    （在当前视频原地唤醒顶栏由左右横拉 / 左右微横拉专属负责。）
static inline DKInsScrollNavDecision DKInsFeedPagingNavStep(DKInsFeedPagingNavState *state,
                                                            int currentHidden,
                                                            double translationX,
                                                            double translationY,
                                                            double velocityY,
                                                            double contentOffsetY,
                                                            int ended) {
    DKInsScrollNavDecision out = { DKInsScrollNavEventNone, currentHidden ? 1 : 0, 15.0 };
    if (!state || !isfinite(translationX) || !isfinite(translationY)) return out;
    if (!state->active) {
        DKInsFeedPagingNavBegin(state, contentOffsetY, 844.0);
    }

    double dx = translationX;
    double dy = translationY;
    double vel = isfinite(velocityY) ? velocityY : 0.0;
    double offsetY = isfinite(contentOffsetY) ? contentOffsetY : state->startOffsetY;
    double pageH = (state->pageHeight > 180.0) ? state->pageHeight : 844.0;

    if (fabs(vel) > 15.0) {
        state->lastValidVelY = vel;
    }
    double effectiveVel = (fabs(vel) > 15.0) ? vel : state->lastValidVelY;

    double absDx = fabs(dx);
    double absDy = fabs(dy);
    if (absDx > 10.0 && absDy < absDx * 0.95) {
        return out;
    }

    double speedEnergy = DKSiriaiSmoothstep(220.0, 1150.0, fabs(effectiveVel));
    double adaptiveOmega = 14.2 + 5.8 * speedEnergy;

    // 向上滑切下一条视频 → 隐藏顶栏
    if (!currentHidden && state->committedEvent != DKInsScrollNavEventHide
        && dy < 0.0 && absDy >= absDx * 1.05) {
        double projected = (-dy) + (ended && effectiveVel < 0.0 ? (-effectiveVel) * 0.055 : 0.0);
        int dragHide = ((-dy) >= 26.0);
        int flickHide = ((-dy) >= 10.0 && effectiveVel <= -380.0);
        int endHide = (ended && (-dy) >= 8.0 && projected >= 26.0 && effectiveVel <= 40.0);
        if ((dragHide || flickHide || endHide) && (offsetY > DKInsNavTopBoundaryY || (-dy) >= 28.0)) {
            state->committedEvent = DKInsScrollNavEventHide;
            out.event = DKInsScrollNavEventHide;
            out.targetHidden = 1;
            out.springOmega = adaptiveOmega;
            return out;
        }
    }

    // 向下滑回上一条视频 → 仅在真实触发“回上一页”时显示顶栏，微微上拉/微微下提一律保持隐藏！
    int hasPreviousVideo = (state->startOffsetY >= pageH * 0.45);
    if (currentHidden && hasPreviousVideo && state->committedEvent != DKInsScrollNavEventShow) {
        double pageBackScroll = state->startOffsetY - offsetY;
        int draggedAcrossHalfPage = (dy >= pageH * 0.44 || pageBackScroll >= pageH * 0.40) && effectiveVel >= -60.0;
        int endedPageBackCommit = ended && dy >= 36.0 && absDy >= absDx * 1.10
            && (pageBackScroll >= pageH * 0.34
                || (effectiveVel >= 420.0 && (dy + effectiveVel * 0.18) >= 145.0));
        if (draggedAcrossHalfPage || endedPageBackCommit) {
            state->committedEvent = DKInsScrollNavEventShow;
            out.event = DKInsScrollNavEventShow;
            out.targetHidden = 0;
            out.springOmega = adaptiveOmega;
            return out;
        }
    }

    return out;
}

/* === 3. Instagram 顶栏显隐姿态解算 === */

typedef struct {
    double alpha;        // 顶栏（+ 按钮与 Reels / 好友）透明度 [0, 1]
    double translationY; // 顶栏向上收起平移量（pt：0.0 -> -18.0pt，完全收起无占位跳变）
    double scale;        // 轻微缩放（1.0 -> 0.97），增强原生 Reels 呼吸感
    int interactive;     // 是否接收触摸（1 = 可点，0 = 隐藏穿透）
} DKInsTopBarPose;

static inline DKInsTopBarPose DKInsTopBarComputePose(double hideProgress, int reduceMotion) {
    DKInsTopBarPose pose;
    double p = isfinite(hideProgress) ? fmax(0.0, fmin(1.0, hideProgress)) : 0.0;
    double fade = DKSiriaiSmoothstep(0.0, 0.88, p);
    double slide = DKSiriaiSmoothstep(0.0, 1.0, p);
    pose.alpha = 1.0 - fade;
    pose.translationY = reduceMotion ? 0.0 : (-18.0 * slide);
    pose.scale = reduceMotion ? 1.0 : (1.0 - 0.03 * slide);
    pose.interactive = (pose.alpha >= 0.25) ? 1 : 0;
    return pose;
}

/* === 3b. Instagram 顶部横滑。频道分页始终受限，作者转场单独交给宿主。 === */

static inline int DKInsUseAuthorSwipe(int enabled, double dx, double dy) {
    return enabled && dx < 0.0 && -dx > fabs(dy);
}

// 胶囊优先排在好友右边，窄屏换到导航下一行。
static inline double DKInsDailyBubbleLeft(double width, double tabsRight, double bubbleWidth) {
    double x = ceil(tabsRight) + 10.0;
    return x + bubbleWidth <= width - 8.0 ? x : -1.0;
}

// 根据当前按钮下标、顶部当前可见按钮总数以及横滑手势的位移/速度，返回目标按钮下标；
// 若无需切换（按钮数 <= 1、纵向为主、未达切换阈值、或已处左右边界），返回 -1。
static inline int DKInsTopBarSwipeTargetIndex(int currentIndex,
                                              int tabCount,
                                              double dx,
                                              double dy,
                                              double velocityX,
                                              int ended) {
    if (tabCount <= 1 || currentIndex < 0 || currentIndex >= tabCount) return -1;
    // Reels / 好友双栏只接受好友右滑返回，左滑保留给原生作者主页或图集。
    if (tabCount == 2 && dx < 0.0) return -1;
    if (!isfinite(dx) || !isfinite(dy)) return -1;
    double vx = isfinite(velocityX) ? velocityX : 0.0;
    double absDx = fabs(dx);
    double absDy = fabs(dy);
    if (absDx < 20.0 || absDy > 42.0 || absDx < absDy * 1.35) return -1;

    // 手指向左滑 (dx < 0) → 切到右侧下一个顶部按钮 (+1)；手指向右滑 (dx > 0) → 切到左侧上一个顶部按钮 (-1)。
    int step = (dx < 0.0) ? 1 : -1;
    int nextIndex = currentIndex + step;
    if (nextIndex < 0 || nextIndex >= tabCount) return -1;

    if (!ended) {
        // 拖拽中仅在非常明确的横向滑程 (>= 88pt) 且未折返时提前响应。
        if (absDx >= 88.0 && (dx * vx >= -80.0)) return nextIndex;
        return -1;
    }

    int dragCommit = (absDx >= 48.0 && (dx * vx >= -120.0));
    int flickCommit = (absDx >= 24.0 && fabs(vx) >= 360.0 && (dx * vx > 0.0));
    return (dragCommit || flickCommit) ? nextIndex : -1;
}

/* === 4. Instagram 互动数字格式化器 === */

// 格式化互动计数，匹配 Instagram Reels 视觉规范（196 / 2,555 / 1.2万 / 18.7万 / 7万 / 1.2亿）。
static inline void DKInsFormatCountC(long long count, char *buf, size_t cap) {
    if (!buf || cap == 0) return;
    if (count <= 0) {
        buf[0] = '\0';
        return;
    }
    if (count < 1000) {
        snprintf(buf, cap, "%lld", count);
        return;
    }
    if (count < 10000) {
        snprintf(buf, cap, "%lld,%03lld", count / 1000, count % 1000);
        return;
    }
    if (count < 100000000LL) {
        long long tenths = (count + 500LL) / 1000LL; // 四舍五入到 0.1 万
        long long whole = tenths / 10LL;
        long long frac = tenths % 10LL;
        if (frac == 0) {
            snprintf(buf, cap, "%lld\xE4\xB8\x87", whole); // 万
        } else {
            snprintf(buf, cap, "%lld.%lld\xE4\xB8\x87", whole, frac);
        }
        return;
    }
    long long tenths = (count + 5000000LL) / 10000000LL; // 四舍五入到 0.1 亿
    long long whole = tenths / 10LL;
    long long frac = tenths % 10LL;
    if (frac == 0) {
        snprintf(buf, cap, "%lld\xE4\xBA\xBF", whole); // 亿
    } else {
        snprintf(buf, cap, "%lld.%lld\xE4\xBA\xBF", whole, frac);
    }
}

#endif /* DKFeedHorizontalWake_h */
