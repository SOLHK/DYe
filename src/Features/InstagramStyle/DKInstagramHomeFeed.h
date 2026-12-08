//
//  DKInstagramHomeFeed.h
//  DYKiller / Dye
//
//  Instagram 风格首页信息流（第一栏）：
//   - 顶部渐进模糊导航栏（+ 发布 / Instagram 频道切换 / 通知红心）
//   - Stories 好友动态横向头栏（你的快拍 + 真实关注/推荐作者渐变环）
//   - 垂直信息流卡片（头像/昵称/关注按钮/4:5 媒体区 + 单 AVPlayer 自动播放 + 静音切换 +
//     点赞/评论/转发/分享/收藏互动行 + 可展开文案 + 相对时间）
//   - 严格隔离于 Instagram风，原生模式零挂载零影响。
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, DKInsHomeFeedSource) {
    DKInsHomeFeedSourceRecommend = 0, // 为你推荐（AWEHotListDataController / 双列推荐）
    DKInsHomeFeedSourceFollowing = 1, // 已关注（AWEConcernFeedDataController）
    DKInsHomeFeedSourceFriends   = 2, // 朋友（AWEFamiliarDataController）
};

@interface DKInstagramHomeOverlayView : UIView

@property (nonatomic, assign, readonly) DKInsHomeFeedSource currentSource;
@property (nonatomic, assign) BOOL feedActive;

/// 利用宿主推荐流已在内存中的作品快速预填首屏（零阻塞零磁盘读取），后台继续平滑拉取新内容。
- (void)seedFromLiveFeedModels:(nullable NSArray *)models;

/// 刷新信息流（若尚未加载则首次拉取，否则触发下拉刷新）。
- (void)loadIfNeededOrRefresh:(BOOL)forceRefresh;

/// 回到顶部并在已在顶部时触发刷新（再次点击底栏 Home 图标）。
- (void)scrollToTopOrRefresh;

/// 暂停/恢复行内视频自动播放（进出子页面、切换底栏、应用退后台时调用）。
- (void)pauseInlinePlayback;
- (void)resumeInlinePlaybackIfVisible;

/// 同步系统深浅色外观与底栏安全区高度。
- (void)refreshAppearanceAndLayout;

@end

NS_ASSUME_NONNULL_END
