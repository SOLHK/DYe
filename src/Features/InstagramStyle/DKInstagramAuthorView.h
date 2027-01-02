//
//  DKInstagramAuthorView.h
//  DYKiller / Dye
//
//  Instagram Reels 风格左下角作者信息区域（纯 UIKit 复用视图）：
//  - 第一行：真实圆形作者头像 + 作者用户名 + 真实关注/取消关注按钮；
//  - 第二行：严格单行视频描述，超出单行仅在行尾显示浅色「...」（无「展开」二字），
//    点击文案直接拉起 Instagram 统一展开文案 + 发布日期 + 真实原生评论区面板；
//  - 音乐与拍同款入口统一收口到右侧「=」更多菜单，视频画面上不再显示音乐条。
//

#ifndef DKInstagramAuthorView_h
#define DKInstagramAuthorView_h

#import <UIKit/UIKit.h>

@interface DKInstagramAuthorView : UIView

/// 当前作品的原生私信快捷回复栏，随原生控件卸载而释放。
@property (nonatomic, weak) UIView *quickReplyView;
- (NSInteger)motionGroupForSubview:(UIView *)view;
/// 实时跟随时直接更新标量，避免在每个显示帧为布局锚点分配关联对象。
@property (nonatomic) CGPoint progressAnchor; // 容器高度、卡片底边
@property (nonatomic) CGFloat lastAvatarTop;
@property (nonatomic, copy) NSAttributedString *publishInfoText;
@property (nonatomic, copy) void (^onTapAuthor)(void);
@property (nonatomic, copy) void (^onTapFollow)(BOOL currentlyFollowed);
@property (nonatomic, copy) void (^onTapMusic)(void);
@property (nonatomic, copy) void (^onTapExpandCaption)(void);
@property (nonatomic, copy) void (^onToggleExpanded)(BOOL expanded);

@property (nonatomic, readonly, copy) NSString *awemeID;
@property (nonatomic, readonly) BOOL expanded;
@property (nonatomic, readonly) BOOL captionTruncated;
@property (nonatomic, readonly, copy) NSString *renderedCaptionText;
@property (nonatomic, readonly) NSInteger followStatus;
@property (nonatomic, readonly) BOOL hasAvatarImage;
/// 控制是否显示圆形作者头像（默认 YES，关闭后隐藏头像并优化作者名左齐紧凑排版）。
@property (nonatomic) BOOL showAvatar;
/// 控制是否显示「关注 / 已关注」按钮（默认 YES，关闭后即时隐藏，保留头像/昵称/文案）。
@property (nonatomic) BOOL showFollowButton;

/// 绑定当前作品数据（切换作品自动刷新全部字段；同一作品仅更新变更字段）。
- (void)configureWithAwemeID:(NSString *)awemeID
                  authorName:(NSString *)authorName
                 avatarImage:(UIImage *)avatarImage
                   avatarURL:(NSString *)avatarURL
                 avatarURLs:(NSArray<NSString *> *)avatarURLs
                   authorUID:(NSString *)authorUID
                followStatus:(NSInteger)followStatus
                isSelfAuthor:(BOOL)isSelfAuthor
                  musicTitle:(NSString *)musicTitle
                 captionText:(NSString *)captionText;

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

/// 兼容旧调用接口（单行模式由 onTapExpandCaption 拉起展开文案 + 评论面板）。
- (void)setExpanded:(BOOL)expanded animated:(BOOL)animated;

/// 依据最大宽度计算视图所需高度（用于贴底精确布局，无 Auto Layout 约束冲突）。
- (CGFloat)preferredHeightForWidth:(CGFloat)maxWidth;

@end

#ifdef __cplusplus
extern "C" {
#endif

BOOL DKInsImageIsSolidOrBlankPlaceholder(UIImage *image);
UIImage *DKInsCachedAvatarImage(NSString *urlString);
UIImage *DKInsCachedAvatarImageForCandidates(NSArray<NSString *> *urlStrings, NSString *authorUID);
void DKInsStoreAvatarImage(UIImage *image, NSString *urlString);
void DKInsStoreAvatarImageForCandidates(UIImage *image, NSArray<NSString *> *urlStrings, NSString *authorUID);
void DKInsCancelHostImageRequestOnView(UIImageView *iv);
BOOL DKInsLoadAvatarViaHostWebImage(UIImageView *targetView,
                                    NSArray<NSString *> *urlStrings,
                                    void (^onImage)(UIImage *img));
void DKInsPrewarmAvatarURL(NSString *urlString);
void DKInsPrewarmAvatarURLs(NSArray<NSString *> *urlStrings, NSString *authorUID);

#ifdef __cplusplus
}
#endif

#endif /* DKInstagramAuthorView_h */
