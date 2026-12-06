//
//  DKFeedHorizontalWake.h
//  DYKiller / Dye
//
//  纯 C11、帧率无关的横向拉动/微横拉唤醒状态机与 Instagram 顶栏姿态解算器：
//  1. 解决 TikTok 交互、SiriAI 交互（底栏与顶栏）及 Instagram 风格顶栏的「左右横拉 / 左右微横拉」从最小化/隐藏恢复到最大化/显示；
//  2. 在最小化/隐藏态下：3pt 起手进入跟手横向揭开过渡（0..26pt 平滑展开到 100%），
//     达到微横拉阈值（>= 7.0pt 或速度投影 >= 7.5pt）松手（含被原生横滑容器取消触摸）立即提交展开动画；
//  3. 严格避让纵向滑动（上下滑视频）、轻微点击抖动与已最大化态（横滑绝不触发收起）。
//

#ifndef DKFeedHorizontalWake_h
#define DKFeedHorizontalWake_h

#include <math.h>
#include "../TabBar/DKSiriaiDockMotion.h"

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
    int active;            // 已进入横向跟手阶段（1 = 正在驱动展开过渡）
    int disqualified;      // 已被纵向滑动/表滚动淘汰（1 = 本次触摸不再触发横向唤醒）
    int direction;         // -1 = 左滑, +1 = 右滑, 0 = 未定
    double maxAbsDx;       // 本次触摸累计最大横向位移绝对值
    double lastAbsDx;      // 最近一次横向位移绝对值
    double lastVelX;       // 最近一次横向速度（pt/s）
} DKFeedHorizontalWakeState;

typedef struct {
    DKHorizontalWakeAction action;
    double expandFraction; // [0, 1]：0 = 保持原最小化进度，1 = 已拉满到完全最大化
    double horizontalStroke; // 扣除死区后的有效横向位移（pt）
    double releaseSpeed;   // 用于驱动 TikTok/SiriAI 展开弹簧的等效正速度（>= 0）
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

// 依据起手时的当前收缩/隐藏进度 anchorProgress（如 1.0）与横向唤醒进度 expandFraction ∈ [0, 1]，
// 计算实时的展开目标进度（向 0.0 收敛）。
static inline double DKFeedHorizontalWakeTarget(double anchorProgress, double expandFraction) {
    double base = isfinite(anchorProgress) ? fmax(0.0, fmin(1.0, anchorProgress)) : 1.0;
    double frac = isfinite(expandFraction) ? fmax(0.0, fmin(1.0, expandFraction)) : 0.0;
    return base * (1.0 - frac);
}

// 步进横向拉动/微横拉唤醒状态机：
// - dx, dy：相对触摸起点的窗口位移（pt）
// - velocityX：横向瞬时/滤波速度（pt/s）
// - scrollDeltaY：当前垂直列表（如 AWEFeedTableView）已产生的纵向滚动位移（pt）
// - ended：1 表示手指离屏（Ended）或被系统/原生横向滚动容器接管（Cancelled）
// - cancelled：1 表示此次结束来自 UITouchPhaseCancelled（例如被频道/主页横滑接管）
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
        if (ended) {
            out.action = DKHorizontalWakeActionCancel;
        }
        return out;
    }

    double absDx = fabs(dx);
    double absDy = fabs(dy);
    double velX = isfinite(velocityX) ? velocityX : 0.0;
    double scrollY = isfinite(scrollDeltaY) ? scrollDeltaY : 0.0;

    // 一旦垂直视频表已经滚动，或未进入横向唤醒前纵向位移明显占优，立刻淘汰，绝不干扰正常上下刷视频。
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
    // 跟手期使用实时位移与峰值位移的平滑融合，避免微幅左右晃动来回抖动，且持续横拉顺滑趋近 1.0。
    double effectiveStroke = state->active ? fmax(liveStroke, stroke * 0.72) : 0.0;
    double expandFrac = state->active ? DKSiriaiSmoothstep(0.0, DKHorizontalWakeFullStroke, effectiveStroke) : 0.0;
    double speed = fabs(velX) > 1e-3 ? fabs(velX) : fabs(state->lastVelX);

    if (ended) {
        double projected = state->maxAbsDx + speed * DKHorizontalWakeFlickProjection;
        int clearlyHorizontal = state->active
            || (state->maxAbsDx >= DKHorizontalWakeCommitDistance && absDx > DKHorizontalWakeMinRatio * absDy);
        // 无论是手指自然松开，还是因为原生横向翻页/主页右滑接管导致的 Cancelled，
        // 只要横向位移（或速度投影）达到了微横拉阈值，一律平滑提交展开至最大化！
        if (clearlyHorizontal
            && (state->maxAbsDx >= DKHorizontalWakeCommitDistance || projected >= DKHorizontalWakeProjectedCommit)) {
            out.action = DKHorizontalWakeActionCommit;
            out.expandFraction = 1.0;
            out.horizontalStroke = stroke;
            // 给 TikTok / SiriAI 展开弹簧提供温和自然的正向释放初速（向下/展开方向）。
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

#pragma mark - Instagram 顶栏显隐姿态解算

typedef struct {
    double alpha;        // 顶栏（+ 按钮与频道文字）透明度 [0, 1]
    double translationY; // 顶栏纵向轻滑位移（pt，隐藏时轻微上滑 -10.5pt）
    double scale;        // 轻微缩放（1.0 -> 0.975），增强原生 Reels 呼吸感
    int interactive;     // 是否接收触摸（1 = 可点，0 = 隐藏穿透）
} DKInsTopBarPose;

// hideProgress: 0.0 = 完全显示，1.0 = 完全隐藏。
static inline DKInsTopBarPose DKInsTopBarComputePose(double hideProgress, int reduceMotion) {
    DKInsTopBarPose pose;
    double p = isfinite(hideProgress) ? fmax(0.0, fmin(1.0, hideProgress)) : 0.0;
    double fade = DKSiriaiSmoothstep(0.0, 0.88, p);
    double slide = DKSiriaiSmoothstep(0.0, 1.0, p);
    pose.alpha = 1.0 - fade;
    pose.translationY = reduceMotion ? 0.0 : (-10.5 * slide);
    pose.scale = reduceMotion ? 1.0 : (1.0 - 0.025 * slide);
    pose.interactive = (pose.alpha >= 0.25) ? 1 : 0;
    return pose;
}

#endif /* DKFeedHorizontalWake_h */
