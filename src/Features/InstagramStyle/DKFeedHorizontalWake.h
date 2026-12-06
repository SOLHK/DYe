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
static const double DKHorizontalWakeFullStroke = 26.0;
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
    double effectiveStroke = state->active ? fmax(liveStroke, stroke * 0.72) : 0.0;
    double expandFrac = state->active ? DKSiriaiSmoothstep(0.0, DKHorizontalWakeFullStroke, effectiveStroke) : 0.0;
    double speed = fabs(velX) > 1e-3 ? fabs(velX) : fabs(state->lastVelX);

    if (ended) {
        double projected = state->maxAbsDx + speed * DKHorizontalWakeFlickProjection;
        int clearlyHorizontal = state->active
            || (state->maxAbsDx >= DKHorizontalWakeCommitDistance && absDx > DKHorizontalWakeMinRatio * absDy);
        if (clearlyHorizontal
            && (state->maxAbsDx >= DKHorizontalWakeCommitDistance || projected >= DKHorizontalWakeProjectedCommit)) {
            out.action = DKHorizontalWakeActionCommit;
            out.expandFraction = 1.0;
            out.horizontalStroke = stroke;
            double mapped = fmin(920.0, fmax(cancelled ? 260.0 : 180.0, speed * 0.75));
            out.releaseSpeed = mapped;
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
        out.releaseSpeed = fmin(920.0, speed * 0.75);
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
