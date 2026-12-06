//
//  DKProfileSwipeWorksPolicy.h
//  DYKiller / Dye
//
//  「左滑进入主页默认作品页」纯 C11 路由来源识别与一次性令牌策略：
//   严格区分 5 种入口：
//    1. 视频页左滑进入作者主页  -> 允许干预默认 Tab 至「作品」(profileTabType == 0)
//    2. 点击头像进入主页        -> 绝不干预
//    3. 点击昵称进入主页        -> 绝不干预
//    4. 商品链接进入商品/橱窗   -> 绝不干预
//    5. 用户主动切换橱窗        -> 绝不干预
//

#ifndef DKProfileSwipeWorksPolicy_h
#define DKProfileSwipeWorksPolicy_h

#include <math.h>
#include <stdint.h>

typedef enum {
    DKProfileEntrySourceUnknown = 0,
    DKProfileEntrySourceFeedLeftSwipe = 1, // 视频页左滑手势进入作者主页
    DKProfileEntrySourceAvatarTap = 2,     // 点击头像进入主页
    DKProfileEntrySourceNicknameTap = 3,   // 点击昵称进入主页
    DKProfileEntrySourceGoodsLink = 4,     // 商品链接/购物车进入商品页或橱窗
    DKProfileEntrySourceManualTab = 5,     // 用户主动点击主页 Tab 栏（含商品橱窗）
} DKProfileEntrySource;

typedef struct {
    int enabled;
    double leftSwipeTime;
    double nonSwipeSuppressUntil;
    DKProfileEntrySource lastNonSwipeSource;
    uint64_t pendingAuthorHash;
    int tokenConsumed;
} DKProfileSwipeWorksState;

static inline void DKProfileSwipeWorksReset(DKProfileSwipeWorksState *s, int enabled) {
    if (!s) return;
    s->enabled = !!enabled;
    s->leftSwipeTime = -10.0;
    s->nonSwipeSuppressUntil = -10.0;
    s->lastNonSwipeSource = DKProfileEntrySourceUnknown;
    s->pendingAuthorHash = 0;
    s->tokenConsumed = 1;
}

/// 判定视频页水平手势位移是否构成有效左滑进入作者主页动作。
static inline int DKProfileSwipeIsFeedLeftSwipeGesture(double dx, double dy, double velocityX) {
    if (!isfinite(dx) || !isfinite(dy)) return 0;
    if (dx >= -22.0) return 0;
    if (fabs(dx) <= 1.35 * fabs(dy)) return 0;
    if (isfinite(velocityX) && velocityX > 80.0) return 0; // 已反转回右滑
    return 1;
}

static inline void DKProfileSwipeRecordFeedLeftSwipe(DKProfileSwipeWorksState *s,
                                                     uint64_t authorHash,
                                                     double now) {
    if (!s || !s->enabled || !isfinite(now)) return;
    s->leftSwipeTime = now;
    s->pendingAuthorHash = authorHash;
    s->tokenConsumed = 0;
}

static inline void DKProfileSwipeRecordNonSwipe(DKProfileSwipeWorksState *s,
                                                DKProfileEntrySource source,
                                                double now) {
    if (!s || !isfinite(now)) return;
    s->lastNonSwipeSource = source;
    s->nonSwipeSuppressUntil = now + 1.5;
    s->tokenConsumed = 1;
    s->leftSwipeTime = -10.0;
}

/// 根据开关、是否自己主页、宿主 enterMethod 提示及手势时间窗，严格判定本次着陆是否应默认选中作品页（tabType=0）。
/// explicitSlideLeftFromHost: 1=宿主明确上报左滑来源, -1=宿主明确上报非左滑来源（头像/昵称/商品/橱窗）, 0=未知
static inline int DKProfileSwipeShouldForceWorksTab(DKProfileSwipeWorksState *s,
                                                    int isCurrentUser,
                                                    int hasWorksTab,
                                                    int explicitSlideLeftFromHost,
                                                    int alreadyHandledVisit,
                                                    double now) {
    if (!s || !s->enabled || isCurrentUser || !hasWorksTab || alreadyHandledVisit || !isfinite(now)) {
        return 0;
    }
    // 宿主明确声明是非左滑来源（如 click_head / click_name / goods / showcase）：立即拒绝
    if (explicitSlideLeftFromHost < 0) return 0;
    // 近期发生过头像/昵称/商品点击或主动切橱窗：严格拒绝
    if (now < s->nonSwipeSuppressUntil) return 0;

    if (explicitSlideLeftFromHost > 0) {
        s->tokenConsumed = 1;
        return 1;
    }
    if (!s->tokenConsumed && s->leftSwipeTime > -1.0 && (now - s->leftSwipeTime) >= 0.0 && (now - s->leftSwipeTime) <= 1.45) {
        s->tokenConsumed = 1;
        return 1;
    }
    return 0;
}

#endif /* DKProfileSwipeWorksPolicy_h */
