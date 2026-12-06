//
//  DKInstagramAuthorView.h
//  DYKiller / Dye
//
//  Instagram Reels 风格左下角作者信息区域（纯 UIKit 复用视图）：
//  - 第一行：真实圆形作者头像 + 作者用户名 + 真实关注/取消关注按钮；
//  - 第二行：音乐音符图标 + 当前视频真实音乐名称（点击跳转音乐详情）；
//  - 第三行：视频描述（默认最多两行折叠，点击平滑展开/收起，切换作品自动复原折叠）。
//

#ifndef DKInstagramAuthorView_h
#define DKInstagramAuthorView_h

#import <UIKit/UIKit.h>

@interface DKInstagramAuthorView : UIView

@property (nonatomic, copy) void (^onTapAuthor)(void);
@property (nonatomic, copy) void (^onTapFollow)(BOOL currentlyFollowed);
@property (nonatomic, copy) void (^onTapMusic)(void);
@property (nonatomic, copy) void (^onToggleExpanded)(BOOL expanded);

@property (nonatomic, readonly, copy) NSString *awemeID;
@property (nonatomic, readonly) BOOL expanded;
@property (nonatomic, readonly) NSInteger followStatus;
/// 控制是否显示「关注 / 已关注」按钮（默认 YES，关闭后即时隐藏，保留头像/昵称/音乐/文案）。
@property (nonatomic) BOOL showFollowButton;

/// 绑定当前作品数据（切换作品自动重置文案折叠态；同一作品仅刷新变化字段）。
- (void)configureWithAwemeID:(NSString *)awemeID
                  authorName:(NSString *)authorName
                 avatarImage:(UIImage *)avatarImage
                   avatarURL:(NSString *)avatarURL
                followStatus:(NSInteger)followStatus
                isSelfAuthor:(BOOL)isSelfAuthor
                  musicTitle:(NSString *)musicTitle
                 captionText:(NSString *)captionText;

/// 实时同步真实关注状态（0 未关注 / 1 已关注 / 2 互相关注）。
- (void)updateFollowStatus:(NSInteger)followStatus isSelfAuthor:(BOOL)isSelfAuthor;

/// 补充注入晚到的真实头像图片。
- (void)updateAvatarImage:(UIImage *)avatarImage;

/// 展开或收起超过两行的视频描述。
- (void)setExpanded:(BOOL)expanded animated:(BOOL)animated;

/// 依据最大宽度计算视图所需高度（用于贴底精确布局，无 Auto Layout 约束冲突）。
- (CGFloat)preferredHeightForWidth:(CGFloat)maxWidth;

@end

#endif /* DKInstagramAuthorView_h */
