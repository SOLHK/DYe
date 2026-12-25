//
//  DKInstagramStyle.h
//  DYKiller / Dye
//
//  Instagram Reels 风格完整状态、开关判定、顶栏/底栏/视频全屏/作者卡/右侧五键联动与运行时控制接口。
//

#ifndef DKInstagramStyle_h
#define DKInstagramStyle_h

#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, DKFeedStyleMode) {
    DKFeedStyleModeNative = 0,
    DKFeedStyleModeInstagram = 1,
};

typedef NS_ENUM(NSInteger, DKInsTopNavTab) {
    DKInsTopNavTabReels = 0,
    DKInsTopNavTabFriends = 1,
};

typedef NS_ENUM(NSInteger, DKInsBottomTab) {
    DKInsBottomTabHome = 0,
    DKInsBottomTabReels = 1,
    DKInsBottomTabDirect = 2,
    DKInsBottomTabSearch = 3,
    DKInsBottomTabProfile = 4,
};

typedef NS_ENUM(NSInteger, DKInsDockBackdropMode) {
    DKInsDockBackdropDefault = 0,      // 默认 INS 灰黑底色液态玻璃
    DKInsDockBackdropAlwaysClear = 1,  // 始终无底色清透液态玻璃
    DKInsDockBackdropFollowSystem = 2, // 跟随系统（深色暗黑底 / 浅色无底色）
};

typedef NS_ENUM(NSInteger, DKInsHomeTabTarget) {
    DKInsHomeTabTargetDefault    = 0,  // 默认（Instagram首页）
    DKInsHomeTabTargetNearby     = 1,  // 同城
    DKInsHomeTabTargetFollow     = 2,  // 关注
    DKInsHomeTabTargetFriends    = 3,  // 好友
    DKInsHomeTabTargetHotspot    = 4,  // 热点
    DKInsHomeTabTargetExperience = 5,  // 经验
    DKInsHomeTabTargetGroupon    = 6,  // 团购
    DKInsHomeTabTargetLive       = 7,  // 直播
};

#ifdef __cplusplus
extern "C" {
#endif

/// 当前刷视频风格档位：0 原生 / 1 Instagram风。
DKFeedStyleMode DKFeedStyleCurrentMode(void);

/// 是否开启「Instagram风」总开关。
BOOL DKInstagramStyleEnabled(void);

/// 顶部 Instagram Reels / 好友无框居中 LTR 导航。
BOOL DKInstagramTopBarLayoutActive(void);

/// 允许左滑进入作者主页，保留顶部频道的右滑边界。
BOOL DKInstagramTopBarFreeLeftSwipeEnabled(void);
void DKInstagramPlaceDailyBubble(UIView *bubble);

/// 顶部导航接管横滑时阻止拉出左侧栏。
BOOL DKInstagramTopBarShouldBlockSideBarSwipe(void);

/// 把发抖音按钮从底栏移到左上角（+ 按钮）。
BOOL DKInstagramMovesPublishToTopLeft(void);

/// 隐藏顶栏右上角搜索按钮。
BOOL DKInstagramHidesTopSearch(void);

/// 顶栏方向识别自动隐藏（上滑隐藏、下滑回看与顶部边界强制显示、横拉唤醒）。
BOOL DKInstagramTopBarAutoHideActive(void);

/// Instagram 视频全屏 + 横屏模糊背景填充 + 顶部/底部渐变 + 隐藏「全屏观看」。
BOOL DKInstagramVideoFullscreenActive(void);

/// Instagram 可选底部模糊遮罩（开启后保持原生未裁切视频比例，底部叠加视频同色系模糊遮罩）。
BOOL DKInstagramBottomBlurMaskActive(void);

/// Instagram 底栏无底色档位（0 关闭/灰黑底，1 始终无底色，2 跟随系统：深色暗黑底 / 浅色无底色）。
DKInsDockBackdropMode DKInstagramDockBackdropMode(void);

/// Instagram 底栏是否处于无底色模式（始终无底色档位）。
BOOL DKInstagramDockNoBackdropActive(void);

/// 与顶栏 SiriAI 交互细线同帧联动显隐。
void DKInstagramDockSyncSiriaiLineFade(BOOL fading);

/// Instagram 风格半屏评论区是否显示顶部居中白色下拉短条（默认开启，关闭后隐藏并收紧顶部间距）。
BOOL DKInstagramShowsCommentGrabber(void);

/// 右侧六键（Like / Comment / Repost / Share / Save / More）Instagram 线框图标与规范数字。
BOOL DKInstagramRightIconsActive(void);

/// 右侧六键各自独立开关（均默认开启）。
BOOL DKInstagramShowsRightLike(void);
BOOL DKInstagramShowsRightComment(void);
BOOL DKInstagramShowsRightRepost(void);
BOOL DKInstagramShowsRightShare(void);
BOOL DKInstagramShowsRightFavorite(void);
BOOL DKInstagramShowsRightMore(void);

/// 精简右侧作者头像与底部听音乐唱片（还原纯图标右侧栏）。
BOOL DKInstagramCleansRightAvatarMusic(void);

/// 底部 Instagram 风格作者信息区（真实头像 + 用户名 + 真实关注/取消关注 + 真实音乐 + 两行可展开文案）。
BOOL DKInstagramAuthorOverlayActive(void);

/// Instagram 作者信息区内显示作者头像（可在「Instagram风」设置页单独开关，默认开启；关闭后作者名自动左对齐并优化紧凑排版）。
BOOL DKInstagramShowsAuthorAvatar(void);

/// Instagram 作者信息区内显示「关注」按钮（可在「Instagram风」设置页单独开关，默认开启）。
BOOL DKInstagramShowsFollowButton(void);

/// Instagram 风格下是否显示底部「相关搜索」栏（默认关闭，开启后恢复显示原生相关搜索栏）。
BOOL DKInstagramShowsRelatedBar(void);

/// 底部 Instagram 深色磨砂玻璃五栏导航（Home / Reels / Direct / Search / Profile）。
BOOL DKInstagramBottomDockActive(void);

/// 底部五栏导航各按钮独立开关（均默认开启）及 5-bit 可见掩码（bit0=Home .. bit4=Profile）。
BOOL DKInstagramShowsDockTab(DKInsBottomTab tab);
NSUInteger DKInstagramDockVisibleTabMask(void);

/// Instagram 中央液态玻璃播放按钮与播放器控制升级。
BOOL DKInstagramPlayerControlsActive(void);

/// Instagram 风格首页信息流（第一栏：顶栏 + Stories 好友圈 + 信息流卡片，无缝进入 Reels）。
BOOL DKInstagramHomeFeedActive(void);

/// Instagram 底栏最左侧 Home 按钮接入目标（默认 0 为 Instagram 首页，1..7 接入抖音原生同城/关注/好友/热点/经验/团购/直播）。
DKInsHomeTabTarget DKInstagramHomeTabTarget(void);

/// Instagram 风格消息页（第三栏 Direct：顶栏渐进模糊 + 搜索胶囊 + 便签气泡 + 极简私信列表）。
BOOL DKInstagramMessagesUIActive(void);

/// Instagram 风格个人主页（第五栏我的 & 作者主页：三列数据 + 便签 + 按钮行 + 图标标签栏）。
BOOL DKInstagramProfileUIActive(void);

/// Instagram 风格渐变红心点赞动画（双击抛物线飞心 + 单击星点微爆）。
BOOL DKInstagramLikeAnimationActive(void);
void DKInstagramRecordTap(UIWindow *window, UITouch *touch);

/// 转发本地状态查询/写入与静默原生转发面板触发接口。
BOOL DKInstagramIsLocallyReposted(NSString *awemeID);
void DKInstagramSetLocallyReposted(NSString *awemeID, BOOL reposted);
void DKInstagramArmSilentSharePanelRepost(UIViewController *interactionVC,
                                          NSString *awemeID,
                                          BOOL wantUndo,
                                          void (^completion)(BOOL succeeded, BOOL isNowReposted));

/// 显示一键静音按钮（默认开启）。
BOOL DKPlayerMuteButtonEnabled(void);

/// 记忆静音状态（默认关闭）。
BOOL DKPlayerMuteRememberEnabled(void);

/// 左滑进入作者主页默认作品页（默认关闭）。
BOOL DKLeftSwipeProfileDefaultWorksEnabled(void);

#pragma mark - Instagram 顶栏显隐驱动（供滚动方向识别与横向唤醒调用）

BOOL DKInstagramTopBarFeedReadyInWindow(UIWindow *window);
BOOL DKInstagramTopBarIsHidden(void);
BOOL DKInstagramTopBarCanHorizontalReveal(void);
CGFloat DKInstagramTopBarCurrentHideProgress(void);
UIView *DKInstagramTopBarContainerCurrent(void);

void DKInstagramTopBarBeginDrag(void);
void DKInstagramTopBarUpdateDragProgress(CGFloat hideProgress);
void DKInstagramTopBarEndDrag(BOOL hidden, CGFloat velocityY, BOOL cancelReturn);
void DKInstagramTopBarSetHidden(BOOL hidden, BOOL animated);
void DKInstagramTopBarSetHiddenWithOmega(BOOL hidden, BOOL animated, CGFloat omega);
void DKInstagramTopBarReconcileIdle(BOOL hasActivePan);

/// 同步「默认隐藏顶部按钮（暂停时显示）」开关下的顶栏显隐态（覆盖首页与好友流顶栏）。
void DKInstagramTopBarSyncPauseVisibility(BOOL paused, BOOL animated);

/// 同步顶栏当前激活标签（Reels vs 好友）与深浅主题。
void DKInstagramTopBarSyncSelection(DKInsTopNavTab tab);

/// 根据首页当前频道（推荐 Reels vs 关注 Home）同步顶栏显示形态与底栏选中项。
void DKInstagramTopBarSyncChannelState(void);

/// 驱动视频流滚动方向状态机（供 AWEFeedTableView 滚动生命周期调用）。
void DKInstagramTopBarScrollWillBeginDragging(UIScrollView *scrollView);
void DKInstagramTopBarScrollDidScroll(UIScrollView *scrollView);
void DKInstagramTopBarScrollDidEndDragging(UIScrollView *scrollView, BOOL decelerate);
void DKInstagramTopBarScrollDidEndDecelerating(UIScrollView *scrollView);
/// 直接由视频流原生 UIPanGestureRecognizer 驱动顶栏显隐（涵盖首页与好友流，解决分页快滑脱手漏判）。
void DKInstagramTopBarHandleFeedPan(UIPanGestureRecognizer *pan, UITableView *table);

#pragma mark - 子模块刷新入口（供总刷新串联，无需重启实时生效）

void DKInstagramVideoLayoutRefresh(void);
void DKInstagramRightRailRefresh(void);
void DKInstagramAuthorOverlayRefresh(void);
void DKInstagramAuthorPublishInfoRefresh(void);
void DKInstagramShareSheetRefresh(void);
void DKInstagramAuthorSyncLayoutForPage(UIViewController *page);
void DKInstagramAuthorSyncLayoutForPageWithDockTop(UIViewController *page, CGFloat dockTop);
/// 120Hz 动态 Dock 连续帧轻量亚像素跟随（O(1) 更新作者卡纵向中心，零文字重测、零像素阶梯取整）。
CGFloat DKInstagramAuthorSyncLiveDockTopForPage(UIViewController *page, CGFloat dockTop);
/// TikTok RenderServer 弹簧联动：单次更新作者卡目标位置并附加同频硬件 CASpringAnimation，零逐帧主线程开销。
CGFloat DKInstagramAuthorSyncLiveDockTopAnimatedForPage(UIViewController *page, CGFloat dockTop,
                                                        BOOL animated, CGFloat omega0, CGFloat zeta,
                                                        CGFloat initialVelocity, CGFloat duration);
void DKInstagramAuthorEnsurePopulatedForPage(UIViewController *page);
/// 返回该交互页在给定 dockTop 下左下角作者卡圆形头像的理论顶边（交互层坐标系，用于对齐右侧最底部按钮）。
CGFloat DKInstagramAuthorTargetAvatarTopForPage(UIViewController *page, CGFloat dockTop);
void DKInstagramPlayerControlsRefresh(void);
void DKInstagramHomeFeedRefresh(void);
void DKInstagramHomeFeedSetVisible(BOOL visible);
BOOL DKInstagramHomeFeedIsVisible(void);
void DKInstagramMessagesRefresh(void);
void DKInstagramMessagesRefreshAppearance(void);
BOOL DKMessageSecondaryController(UIViewController *vc);
void DKMessageSecondaryRow(UIView *row);
BOOL DKMessageSecondaryLightStatus(UIWindow *window);
void DKInstagramHomeFeedRefreshAppearance(void);
void DKInstagramProfileRefresh(void);
void DKInstagramProfileSyncNavigation(UIView *container);
void DKInstagramDockRefresh(void);
void DKInstagramDockSyncSelection(void);
CGRect DKInstagramDockFeedDockFrame(UIViewController *page);
/// 返回当前 INS 底栏纯宏观轮廓顶边（窗口坐标系），供离屏/新入屏页稳定锚定。
CGFloat DKInstagramDockMacroTopInWindow(UIWindow *window);
/// 评论区/弹层关闭动画瞬态兜底读取 INS 底栏宏观顶边（忽略宿主底栏瞬态 alpha/hidden 渐变，严防退场跳闪）。
CGFloat DKInstagramDockFallbackMacroTopInWindow(UIWindow *window);
BOOL DKInstagramDockFeedReady(void);
BOOL DKInstagramDockIsCompact(void);
BOOL DKInstagramDockMotionBusy(void);
BOOL DKInstagramDockIsDirectDragging(void);
BOOL DKInstagramDockIsCovered(void);
BOOL DKInstagramDockLineIsHidden(void);
CGFloat DKInstagramDockCurrentShown(void);
UIView *DKInstagramDockViewCurrent(void);
BOOL DKInstagramDockBeginFeedDrag(CGPoint originInWindow, BOOL *caughtMotion);
void DKInstagramDockUpdateFeedDragMotion(CGFloat target, CGFloat translationY, CGFloat velocityY,
                                         CGFloat windowX, NSTimeInterval timestamp);
void DKInstagramDockUpdateFeedDragMotion2D(CGFloat target, CGFloat translationX, CGFloat translationY,
                                           CGFloat velocityX, CGFloat velocityY,
                                           CGPoint windowPoint, NSTimeInterval timestamp);
void DKInstagramDockEndFeedDrag(BOOL compact, CGFloat velocityY, BOOL cancelReturn);
void DKInstagramDockEndFeedDrag2D(BOOL compact, CGFloat velocityX, CGFloat velocityY, BOOL cancelReturn);
void DKInstagramDockSetCompact(BOOL compact, BOOL animated);
/// TikTok 交互 RenderServer 原生弹簧触发（中途反向无缝保速接管，零 CADisplayLink 逐帧开销）。
void DKInstagramDockTriggerTikTokCompact(BOOL compact, CGFloat swipeSpeedY, BOOL animated);
/// TikTok 交互无极跟手追踪与松手多速度段 GPU RenderServer 弹簧交接（微提/微拉/慢滑/快滑全连续）。
BOOL DKInstagramDockBeginTikTokDrag(CGFloat startY);
void DKInstagramDockUpdateTikTokDrag(CGFloat dx, CGFloat y, CGFloat velocityY,
                                     CGFloat scrollDeltaY, NSTimeInterval timestamp);
void DKInstagramDockUpdateTikTokHorizontalWake(CGFloat expandFraction, CGFloat strokePts,
                                               CGFloat speedPts, NSTimeInterval timestamp);
void DKInstagramDockEndTikTokDrag(CGFloat velocityY, NSInteger forcedCompact, BOOL forcedCancel);
void DKInstagramDockReconcileIdle(BOOL hasActivePan);
/// Apple 原生交互（iOS 26+ 托管 UITabBarController 滚动收缩/展开与圆键命中托管）。
void DKInstagramDockSetAppleNativeMinimized(BOOL minimized);
UIView *DKInstagramDockCollapsePlatter(void);
CGRect DKInstagramDockCollapseFrame(void);
UIView *DKInstagramDockCollapsedHitView(void);
void DKInstagramDockPlatterDidShow(UIView *platter);

/// 设置变更后立即同步刷新全部模块（无需重启）。
void DKInstagramStyleRefresh(void);

/// 状态与功能映射诊断摘要（供调试探针输出）。
NSString *DKInstagramStyleStatus(void);

#ifdef __cplusplus
}
#endif

#endif /* DKInstagramStyle_h */
