//
//  ins_phase1_policies_test.c
//  DYKiller / Dye
//
//  阶段一核心状态机与策略回归测试：
//   1. 全局上下文搜索路由策略（DKContextSearchPolicy.h）：全部 8 种页面上下文、三级优先级、防重入/防转场/防连点
//   2. 播放器一键静音与控制策略（DKPlayerMutePolicy.h）：记忆关/开、作品/实例切换、内容类型隔离、写入失败回滚、短暂呼出自动隐藏
//   3. 左滑作者主页默认作品页策略（DKProfileSwipeWorksPolicy.h）：严格区分 5 种入口来源与单次着陆消耗
//

#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

#include "../src/Features/InstagramStyle/DKContextSearchPolicy.h"
#include "../src/Features/InstagramStyle/DKInstagramHomeStartup.h"
#include "../src/Features/InstagramStyle/DKPlayerMutePolicy.h"
#include "../src/Features/Profile/DKProfileSwipeWorksPolicy.h"
#include "../src/Features/Profile/DKProfileMixGeometry.h"

static int gChecks = 0;
#define CHECK(cond) do { assert(cond); gChecks++; } while (0)

static void test_context_search_policy(void) {
    // 1. 页面上下文推导（不依赖 Tab 序号，综合顶层业务信号判定）
    DKSearchContextSignals s = {0};
    s.hasDoubleColumnFeed = 1;
    CHECK(DKContextSearchResolve(s) == DKSearchContextHomeDoubleColumn);

    memset(&s, 0, sizeof(s));
    s.hasReelsVideoFeed = 1;
    CHECK(DKContextSearchResolve(s) == DKSearchContextReels);

    memset(&s, 0, sizeof(s));
    s.hasFollowFeed = 1;
    CHECK(DKContextSearchResolve(s) == DKSearchContextFollow);

    memset(&s, 0, sizeof(s));
    s.hasMessagesPage = 1;
    CHECK(DKContextSearchResolve(s) == DKSearchContextMessages);

    memset(&s, 0, sizeof(s));
    s.hasProfilePage = 1;
    s.profileIsCurrentUser = 1;
    CHECK(DKContextSearchResolve(s) == DKSearchContextSelfProfile);

    s.profileIsCurrentUser = 0;
    CHECK(DKContextSearchResolve(s) == DKSearchContextOtherProfile);

    // 商品橱窗/商城覆盖底层主页或信息流信号
    s.hasShowcaseOrMall = 1;
    CHECK(DKContextSearchResolve(s) == DKSearchContextShowcaseMall);

    memset(&s, 0, sizeof(s));
    CHECK(DKContextSearchResolve(s) == DKSearchContextGeneric);

    // 2. 三级路由优先级
    CHECK(DKContextSearchPickTier(1, 1, 1) == DKSearchRouteTierNativeEntrance);
    CHECK(DKContextSearchPickTier(0, 1, 1) == DKSearchRouteTierModuleRoute);
    CHECK(DKContextSearchPickTier(0, 0, 1) == DKSearchRouteTierGlobalFallback);
    CHECK(DKContextSearchPickTier(0, 0, 0) == DKSearchRouteTierNone);

    // 3. 防重入、防连点、防转场与已在搜索页拦截
    DKContextSearchGuard g;
    DKContextSearchGuardReset(&g);
    memset(&s, 0, sizeof(s));
    s.hasReelsVideoFeed = 1;
    CHECK(DKContextSearchCanTrigger(&g, s, 10.0) == 1);
    DKContextSearchMarkBegin(&g, DKSearchContextReels, 10.0);
    // 进行中禁止重入
    CHECK(DKContextSearchCanTrigger(&g, s, 10.1) == 0);
    DKContextSearchMarkFinish(&g, DKSearchRouteTierNativeEntrance);
    // 防抖间隔 0.45s 内禁止连点
    CHECK(DKContextSearchCanTrigger(&g, s, 10.30) == 0);
    CHECK(DKContextSearchCanTrigger(&g, s, 10.50) == 1);

    // 已在搜索页或正在转场或存在阻塞 Modal 必须拦截
    s.hasActiveModalSearch = 1;
    CHECK(DKContextSearchCanTrigger(&g, s, 20.0) == 0);
    s.hasActiveModalSearch = 0;
    s.isTransitioning = 1;
    CHECK(DKContextSearchCanTrigger(&g, s, 20.0) == 0);
    s.isTransitioning = 0;
    s.hasBlockingModal = 1;
    CHECK(DKContextSearchCanTrigger(&g, s, 20.0) == 0);
}

static void test_player_mute_policy(void) {
    DKPlayerMuteState st;
    // 默认：显示静音按钮=开，记忆静音=关
    DKPlayerMuteStateInit(&st, 1, 0, 0);
    DKPlayerControlPresentation p = DKPlayerMuteOnContextSync(
        &st, 0x1001, 101, DKPlayerContentVideo, 1, 0, 0, 1.0);
    CHECK(p.shouldApplyToPlayer == 0);
    CHECK(p.displayMutedIcon == 0);
    CHECK(p.showPlayButton == 0);
    CHECK(p.showMuteButton == 0); // 播放中不常驻遮挡画面

    // 暂停时同时展示中央播放按钮与独立静音按钮
    p = DKPlayerMuteEvaluatePresentation(&st, 1, 2.0);
    CHECK(p.showPlayButton == 1);
    CHECK(p.showMuteButton == 1);

    // 用户在暂停时点击静音 -> 仅作用于当前会话作品
    p = DKPlayerMuteOnUserToggle(&st, 2.5);
    CHECK(p.shouldApplyToPlayer == 1);
    CHECK(p.targetMuted == 1);
    CHECK(p.displayMutedIcon == 1);
    DKPlayerMuteConfirmWrite(&st, 1, 1);

    // 同一作品播放器重建仍维持会话静音
    p = DKPlayerMuteOnContextSync(&st, 0x1002, 101, DKPlayerContentVideo, 1, 0, 0, 3.0);
    CHECK(p.shouldApplyToPlayer == 1);
    CHECK(p.targetMuted == 1);

    // 关闭记忆模式：切换到新作品（202）后恢复非静音
    p = DKPlayerMuteOnContextSync(&st, 0x1003, 202, DKPlayerContentVideo, 1, 0, 0, 4.0);
    CHECK(p.shouldApplyToPlayer == 0);
    CHECK(p.displayMutedIcon == 0);

    // 开启记忆模式：静音后跨作品、跨实例、重启均恢复静音，且播放中绝不弹出静音按钮遮挡画面
    DKPlayerMuteStateInit(&st, 1, 1, 1);
    p = DKPlayerMuteOnContextSync(&st, 0x2001, 301, DKPlayerContentVideo, 1, 0, 0, 10.0);
    CHECK(p.shouldApplyToPlayer == 1);
    CHECK(p.targetMuted == 1);
    CHECK(p.displayMutedIcon == 1);
    CHECK(p.showMuteButton == 0); // 播放中切视频绝不弹显静音按钮
    // 暂停时清晰显示静音状态图标，恢复播放后立即隐藏
    p = DKPlayerMuteEvaluatePresentation(&st, 1, 11.0);
    CHECK(p.showPlayButton == 1);
    CHECK(p.showMuteButton == 1);
    CHECK(p.displayMutedIcon == 1);
    p = DKPlayerMuteEvaluatePresentation(&st, 0, 12.5);
    CHECK(p.showMuteButton == 0);

    // 直播流安全隔离：不强行篡改直播静音
    p = DKPlayerMuteOnContextSync(&st, 0x2002, 401, DKPlayerContentLive, 1, 0, 0, 15.0);
    CHECK(p.shouldApplyToPlayer == 0);
    CHECK(p.showMuteButton == 0);

    // 不支持安全静音的播放器：拒绝伪改 UI 状态
    p = DKPlayerMuteOnContextSync(&st, 0x2003, 501, DKPlayerContentVideo, 0, 0, 1, 16.0);
    CHECK(p.showMuteButton == 0);
    p = DKPlayerMuteOnUserToggle(&st, 16.2);
    CHECK(p.shouldApplyToPlayer == 0);
    CHECK(p.displayMutedIcon == 0);

    // 写入失败回滚：UI 绝不与真实播放器状态分裂
    DKPlayerMuteStateInit(&st, 1, 0, 0);
    DKPlayerMuteOnContextSync(&st, 0x3001, 601, DKPlayerContentVideo, 1, 0, 1, 20.0);
    p = DKPlayerMuteOnUserToggle(&st, 20.5);
    CHECK(p.targetMuted == 1);
    DKPlayerMuteConfirmWrite(&st, 0, 0); // 写入失败，真实播放器仍为 0
    CHECK(st.actualPlayerMuted == 0);
    CHECK(st.sessionItemMuted == 0);
}

static void test_profile_swipe_works_policy(void) {
    DKProfileSwipeWorksState st;

    // 1. 开关默认关闭 -> 全部放行原生
    DKProfileSwipeWorksReset(&st, 0);
    DKProfileSwipeRecordFeedLeftSwipe(&st, 99, 5.0);
    CHECK(DKProfileSwipeShouldForceWorksTab(&st, 0, 1, 0, 0, 5.3) == 0);

    // 2. 开启开关 + 明确视频左滑手势 -> 允许干预他人主页至作品页（单次消费）
    DKProfileSwipeWorksReset(&st, 1);
    CHECK(DKProfileSwipeIsFeedLeftSwipeGesture(-36.0, 5.0, -400.0) == 1);
    CHECK(DKProfileSwipeIsFeedLeftSwipeGesture(36.0, 5.0, 400.0) == 0);   // 右滑不算
    CHECK(DKProfileSwipeIsFeedLeftSwipeGesture(-12.0, 2.0, -100.0) == 0); // 微滑不算
    CHECK(DKProfileSwipeIsFeedLeftSwipeGesture(-30.0, 40.0, -200.0) == 0); // 竖向主导不算

    DKProfileSwipeRecordFeedLeftSwipe(&st, 888, 10.0);
    CHECK(DKProfileSwipeShouldForceWorksTab(&st, 0, 1, 0, 0, 10.4) == 1);
    // 令牌已消费，用户后续手动切换商品橱窗不再干预
    CHECK(DKProfileSwipeShouldForceWorksTab(&st, 0, 1, 0, 0, 10.5) == 0);
    CHECK(DKProfileSwipeShouldForceWorksTab(&st, 0, 1, 1, 1, 10.5) == 0); // alreadyHandledVisit=1

    // 3. 点击头像进入主页 -> 即使之前有左滑残留也不干预
    DKProfileSwipeRecordFeedLeftSwipe(&st, 888, 20.0);
    DKProfileSwipeRecordNonSwipe(&st, DKProfileEntrySourceAvatarTap, 20.1);
    CHECK(DKProfileSwipeShouldForceWorksTab(&st, 0, 1, 0, 0, 20.3) == 0);

    // 4. 点击昵称进入主页 -> 不干预
    DKProfileSwipeRecordNonSwipe(&st, DKProfileEntrySourceNicknameTap, 25.0);
    CHECK(DKProfileSwipeShouldForceWorksTab(&st, 0, 1, 0, 0, 25.2) == 0);

    // 5. 商品链接 / 宿主明确标记 goods/click_head -> 绝不干预
    DKProfileSwipeRecordFeedLeftSwipe(&st, 888, 30.0);
    CHECK(DKProfileSwipeShouldForceWorksTab(&st, 0, 1, -1, 0, 30.2) == 0);

    // 6. 自己主页 或 作者无作品页 -> 不干预
    DKProfileSwipeRecordFeedLeftSwipe(&st, 888, 35.0);
    CHECK(DKProfileSwipeShouldForceWorksTab(&st, 1, 1, 1, 0, 35.1) == 0);
    CHECK(DKProfileSwipeShouldForceWorksTab(&st, 0, 0, 1, 0, 35.1) == 0);

    // 7. 超过时间窗（1.45s）自动失效
    DKProfileSwipeRecordFeedLeftSwipe(&st, 888, 40.0);
    CHECK(DKProfileSwipeShouldForceWorksTab(&st, 0, 1, 0, 0, 42.0) == 0);
}

static void test_home_short_startup_batch(void) {
    // One locally available item needs another page without requiring a scroll.
    CHECK(DKInsHomeShouldLoadStartupPage(true, false, false, 1, 0));
    CHECK(DKInsHomeShouldLoadStartupPage(true, false, false, 0, 0));
    CHECK(!DKInsHomeShouldLoadStartupPage(true, true, false, 1, 0));
    CHECK(!DKInsHomeShouldLoadStartupPage(false, false, false, 1, 0));
    CHECK(!DKInsHomeShouldLoadStartupPage(true, false, false, 3, 0));
    CHECK(!DKInsHomeShouldLoadStartupPage(true, false, false, 1, 1));
    CHECK(DKInsHomeShouldLoadStartupPage(true, false, true, 5, 3));
    CHECK(!DKInsHomeShouldLoadStartupPage(true, false, true, 6, 3));
    CHECK(!DKInsHomeShouldLoadStartupPage(true, false, true, 0, 4));
}

int main(void) {
    CHECK(DKMixTargetsItem(0, 0, 1));
    CHECK(DKMixTargetsItem(0, -1, 1));
    CHECK(!DKMixTargetsItem(0, -1, 2));
    CHECK(!DKMixTargetsItem(0, 1, 2));
    CHECK(!DKMixTargetsItem(1, 1, 1));
    CHECK(!DKMixTargetsItem(0, 0, 0));
    CHECK(DKProfileCategoryWidth(16, 414, 372) == 356);
    CHECK(DKProfileCategoryWidth(16, 414, 440) == 414);
    CHECK(DKProfileCategoryWidth(8, 302, 250) == 242);
    CHECK(DKProfileCategoryWidth(20, 725, 680) == 660);
    test_context_search_policy();
    test_player_mute_policy();
    test_profile_swipe_works_policy();
    test_home_short_startup_batch();
    printf("PASS ins_phase1_policies_test (%d checks)\n", gChecks);
    return 0;
}
