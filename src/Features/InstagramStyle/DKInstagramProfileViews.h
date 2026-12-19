//
//  DKInstagramProfileViews.h
//  DYKiller / Dye
//
//  Instagram 风格个人主页（我的 & 作者主页）顶栏、头部信息卡与作品标签栏矢量图标视图。
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface DKInsProfileSnapshot : NSObject
@property (nonatomic, assign) BOOL isSelfProfile;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *handleText;
@property (nonatomic, copy) NSString *bioText;
@property (nonatomic, copy) NSString *metaPillText;
@property (nonatomic, copy, nullable) NSString *avatarURL;
@property (nonatomic, strong, nullable) UIImage *avatarImage;
@property (nonatomic, assign) long long postCount;
@property (nonatomic, assign) long long followerCount;
@property (nonatomic, assign) long long followingCount;
@property (nonatomic, assign) NSInteger followStatus; // 0 未关注 / 1 已关注 / 2 互相关注
@property (nonatomic, assign) BOOL verified;
@end

/// Ins 主页顶栏。自己的主页使用居中的名称，作者主页使用靠左的名称。
@interface DKInstagramProfileNavBarView : UIView
@property (nonatomic, assign) BOOL isSelfProfile;
@property (nonatomic, copy) NSString *titleText;
@property (nonatomic, copy, nullable) dispatch_block_t onTapLeading;
@property (nonatomic, copy, nullable) dispatch_block_t onTapTitle;
@property (nonatomic, copy, nullable) dispatch_block_t onTapSecondaryTrailing;
@property (nonatomic, copy, nullable) dispatch_block_t onTapTrailing;
- (void)refreshTheme;
@property (nonatomic, readonly) UIView *titleAnchor;
@end

/// Instagram 风格主页头部卡（84pt 头像 + 共享便签气泡 + 姓名 + 三列数据 + 简介 + 圆角双按钮行）
@interface DKInstagramProfileHeaderView : UIView
@property (nonatomic, copy, nullable) dispatch_block_t onTapAvatar;
@property (nonatomic, readonly) UIView *avatarAnchor;
@property (nonatomic, copy, nullable) dispatch_block_t onTapNote;
@property (nonatomic, copy, nullable) dispatch_block_t onTapPosts;
@property (nonatomic, copy, nullable) dispatch_block_t onTapFollowers;
@property (nonatomic, copy, nullable) dispatch_block_t onTapFollowing;
@property (nonatomic, copy, nullable) dispatch_block_t onTapPrimaryButton;   // 本人: 编辑主页 / 作者: 关注
@property (nonatomic, copy, nullable) dispatch_block_t onTapSecondaryButton; // 本人: 分享主页 / 作者: 发消息
@property (nonatomic, copy, nullable) dispatch_block_t onTapAccessoryButton; // 👤+ 推荐/添加好友
- (void)applySnapshot:(DKInsProfileSnapshot *)snapshot;
- (CGFloat)preferredHeightForWidth:(CGFloat)width;
- (void)refreshThemeAndNote;
@end

#ifdef __cplusplus
extern "C" {
#endif

void DKInstagramPresentProfileInfo(UIView *anchor, UIViewController *presenter,
                                   NSString * _Nullable douyinID,
                                   NSString * _Nullable gender,
                                   NSString * _Nullable location,
                                   NSString * _Nullable workLocation);

/// 绘制 Instagram 主页分栏图标（作品网格 / Reels 影片 / 喜欢红心 / 收藏书签 / 私密锁）。
UIImage *DKInstagramProfileTabIconForTitle(NSString *title, BOOL selected, BOOL darkTheme);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
