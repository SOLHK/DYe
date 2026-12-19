//
//  DKInstagramRuntimeBridge.h
//  DYKiller / Dye
//
//  Instagram Reels 全按钮真实原生功能桥接与页面路由中枢：
//  - 顶部导航（+ / Reels / 好友）
//  - 底部五栏（Home / Reels / Direct / Search / Profile + 未读消息角标读取）
//  - 右侧五键（Repost 推荐给朋友真实触发与状态同步、数量规范格式化）
//  - 作者信息区（真实头像/用户名/音乐/文案读取、关注与取消关注真实调用、主页/音乐详情跳转）
//

#ifndef DKInstagramRuntimeBridge_h
#define DKInstagramRuntimeBridge_h

#import <UIKit/UIKit.h>
#import "DKInstagramStyle.h"

#ifdef __cplusplus
extern "C" {
#endif

/// 抖音全局明暗外观，适用于 INS 自绘的非视频页面。
UIUserInterfaceStyle DKInsPageInterfaceStyle(UIView *view);

/// 安全触发视图或其子树上的原生 UIControl 事件或 UITapGestureRecognizer 真实目标动作。
BOOL DKInsInvokeNativeTapOnView(UIView *view);

/// 格式化互动计数（196 / 2,555 / 1.2万 / 18.7万）。
NSString *DKInsFormatCountString(long long count);

/// 读取当前处于最前景的抖音根 TabBar 控制器与底部栏。
UITabBarController *DKInsFindActiveTabBarController(void);
UIView *DKInsFindActiveDouyinTabBar(void);

/// 读取消息（Direct）页的真实未读角标文案（如 @"2" / @"99+" / @"" / nil）。
NSString *DKInsDirectUnreadBadgeValue(void);

/// 根据当前 TabBar 选中页与首页当前频道，推导当前真实页面归属。
DKInsBottomTab DKInsCurrentActiveBottomTab(void);
DKInsTopNavTab DKInsCurrentActiveTopNavTab(void);

/// 首页容器当前是否正停留在「推荐 / Reels」单列视频流（不含原生双列图文/经验/关注/精选等非 Reels 频道）。
BOOL DKInsFeedIsOnReelsChannel(void);

/// 当前是否停留在 INS 原生双列图文/经验/精选瀑布流首页。
BOOL DKInsIsOnDoubleColumnHome(void);

/// 首页非 Reels 频道（如经验/双列首页/精选）的真实原生标题，供 Home 顶栏居中展示。
NSString *DKInsCurrentHomeChannelTitle(void);

/// 返回首页容器当前真实可用的原生频道条目（每项包含 @"id" 与 @"title"，严禁构造模拟频道）。
NSArray<NSDictionary<NSString *, NSString *> *> *DKInsLiveHomeChannelEntries(void);

/// 切换到指定真实原生频道 ID（用于 Home 顶栏标题下拉选择器）。
BOOL DKInsSwitchToHomeChannelID(NSString *channelID);

#pragma mark - 顶部导航与底部五栏真实路由

BOOL DKInsRouteTriggerPublish(void);
BOOL DKInsRouteToHome(void);
BOOL DKInsRouteToReels(BOOL allowRefreshIfActive);
BOOL DKInsRouteToFriends(BOOL allowRefreshIfActive);
BOOL DKInsRouteToDirect(void);
BOOL DKInsRouteToNotifications(void);
BOOL DKInsRouteToSearch(void);
BOOL DKInsRouteToProfile(void);

#pragma mark - 视频交互真实动作与数据读取

/// 读取当前作品的真实 Repost（推荐给朋友）状态与真实计数。
void DKInsQueryRepostState(UIViewController *interactionVC, BOOL *outActive, long long *outCount, BOOL *outSupported);

/// 触发当前作品的真实原生「推荐给朋友 / 转发」动作（绝不拿分享面板冒充，绝不假改图标状态）。
BOOL DKInsTriggerRepostAction(UIViewController *interactionVC);

/// 从 AWEPlayInteractionViewController 读取当前作品真实作者/音乐/文案/关注状态数据。
@class AWEAwemeModel;
@interface DKInsAuthorSnapshot : NSObject
@property (nonatomic, strong) AWEAwemeModel *model;
@property (nonatomic, copy) NSString *awemeID;
@property (nonatomic, copy) NSString *authorName;
@property (nonatomic, copy) NSString *authorUID;
@property (nonatomic, copy) NSString *avatarURL;
@property (nonatomic, copy) NSArray<NSString *> *avatarURLs;
@property (nonatomic, strong) UIImage *liveAvatarImage;
@property (nonatomic, assign) NSInteger followStatus; // 0 未关注, 1 已关注, 2 互相关注
@property (nonatomic, assign) BOOL isSelfAuthor;
@property (nonatomic, copy) NSString *musicTitle;
@property (nonatomic, copy) NSString *musicCoverURL;
@property (nonatomic, strong) UIImage *liveMusicCoverImage;
@property (nonatomic, copy) NSString *captionText;
@property (nonatomic, copy) NSString *publishDateText;
@end

DKInsAuthorSnapshot *DKInsReadAuthorSnapshot(UIViewController *interactionVC);
DKInsAuthorSnapshot *DKInsReadAuthorSnapshotFast(UIViewController *interactionVC, BOOL includeMusicAndViewTree);

/// 提前绑定/解析复用 Cell 的待展示模型（兼容 Aweme 41.5 configureWithModelDeferringInteraction: 延迟更新链路）。
void DKInsBindPendingInteractionModel(UIViewController *interactionVC, id model);
id DKInsEffectiveModelForInteraction(UIViewController *interactionVC);
void DKInsRecordProfilePictureViewUserID(UIView *picView, NSString *userID);
NSString *DKInsExtractModelAvatarURL(id model);
NSArray<NSString *> *DKInsExtractModelAvatarURLs(id model);
NSString *DKInsExtractModelAuthorUID(id model);

/// 打开当前视频的真实原生评论面板（与点击右侧评论图标一致，顶部自动缩小视频，底部弹出评论流）。
BOOL DKInsOpenCommentPanelForInteractionVC(UIViewController *interactionVC);

/// 触发真实原生关注 / 取消关注（绝不只改按钮文字，绝不跳转作者主页）。
BOOL DKInsTriggerFollowToggle(UIViewController *interactionVC, BOOL currentlyFollowed);

/// 打开真实原生作者个人主页 / 音乐详情页。
BOOL DKInsOpenAuthorProfile(UIViewController *interactionVC);
BOOL DKInsOpenMusicDetail(UIViewController *interactionVC);

/// 第六键「=」Instagram 底部菜单真实原生功能桥接：拍同款 / 合拍和拼接 / 听抖音 / 无水印保存视频 / 不感兴趣 / 举报 / 原生长按菜单。
BOOL DKInsTriggerShootSame(UIViewController *interactionVC);
BOOL DKInsTriggerDuet(UIViewController *interactionVC);
BOOL DKInsTriggerListenDouyin(UIViewController *interactionVC);
BOOL DKInsTriggerSaveMedia(UIViewController *interactionVC);
BOOL DKInsTriggerDislike(UIViewController *interactionVC);
BOOL DKInsTriggerReport(UIViewController *interactionVC);
BOOL DKInsTriggerNativeLongPressPanel(UIViewController *interactionVC);

/// 是否正处于 INS 桥接的直调原生 LongPress VM 执行窗口（供 AWELongPressPanelManager 透传 completion）。
BOOL DKInsIsDirectLongPressVMDispatching(void);
/// 是否正处于 INS 桥接的无痕长按面板执行窗口（强制 0ms 无动画关闭隐藏面板并立刻回调 completion）。
BOOL DKInsIsHeadlessLongPressDismissInstant(void);

/// 运行期桥接命中诊断（供探针核实每个按钮的真实调用路径与次数）。
NSString *DKInsBridgeDiagnostics(void);

#ifdef __cplusplus
}
#endif

#endif /* DKInstagramRuntimeBridge_h */
