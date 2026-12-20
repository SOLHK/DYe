//
//  DKInstagramCommentCaptionHeaderView.h
//  DYKiller / Dye
//
//  Instagram Reels 图四统一展开文案 + 发布日期评论头视图（纯 UIKit 复用组件）：
//   - 挂载于抖音真实原生评论列表顶部，随评论流自然滚动：
//     顶部为圆形作者头像 + 粗体作者名 + 可实时操作/同步的「关注 / 已关注」胶囊按钮；
//     中间为完整多行视频文案（#话题柔和区分色）；
//     下方为真实发布日期（如「11月27日」）与极细底部分隔线，紧接原生评论列表与底部评论输入框。
//   - 同时提供兜底独立暗色底弹层，兼容关闭评论区的视频。
//

#ifndef DKInstagramCommentCaptionHeaderView_h
#define DKInstagramCommentCaptionHeaderView_h

#import <UIKit/UIKit.h>

@interface DKInstagramCommentCaptionHeaderView : UIView

@property (nonatomic, copy) NSAttributedString *publishInfoText;
@property (nonatomic, copy) void (^onTapAuthor)(void);
@property (nonatomic, copy) void (^onTapFollow)(BOOL currentlyFollowed);

@property (nonatomic, assign) BOOL lightAppearance;
@property (nonatomic, assign) BOOL showFollowButton;
@property (nonatomic, readonly, copy) NSString *captionText;
@property (nonatomic, readonly, copy) NSString *publishDateText;
@property (nonatomic, readonly) NSInteger followStatus;
@property (nonatomic, readonly) BOOL hasRealAvatar;

- (void)configureWithAuthorName:(NSString *)authorName
                    avatarImage:(UIImage *)avatarImage
                      avatarURL:(NSString *)avatarURL
                     avatarURLs:(NSArray<NSString *> *)avatarURLs
                      authorUID:(NSString *)authorUID
                   followStatus:(NSInteger)followStatus
                   isSelfAuthor:(BOOL)isSelfAuthor
                    captionText:(NSString *)captionText
                publishDateText:(NSString *)publishDateText;

- (void)configureWithAuthorName:(NSString *)authorName
                    avatarImage:(UIImage *)avatarImage
                      avatarURL:(NSString *)avatarURL
                   followStatus:(NSInteger)followStatus
                   isSelfAuthor:(BOOL)isSelfAuthor
                    captionText:(NSString *)captionText
                publishDateText:(NSString *)publishDateText;

- (void)updateAvatarImage:(UIImage *)avatarImage;

- (void)updateFollowStatus:(NSInteger)followStatus isSelfAuthor:(BOOL)isSelfAuthor;

/// 按当前容器宽度精确计算头视图完整高度（无截断、无约束冲突）。
- (CGFloat)preferredHeightForWidth:(CGFloat)width;

/// 兜底：若当前视频无法拉起原生评论区，以 Instagram 风格暗色半屏弹窗展示完整文案与发布日期。
+ (UIView *)presentFallbackSheetInWindow:(UIWindow *)window
                              authorName:(NSString *)authorName
                             avatarImage:(UIImage *)avatarImage
                               avatarURL:(NSString *)avatarURL
                            followStatus:(NSInteger)followStatus
                            isSelfAuthor:(BOOL)isSelfAuthor
                        showFollowButton:(BOOL)showFollowButton
                             captionText:(NSString *)captionText
                         publishDateText:(NSString *)publishDateText
                             onTapAuthor:(void (^)(void))onTapAuthor
                             onTapFollow:(void (^)(BOOL currentlyFollowed))onTapFollow;

@end

#endif /* DKInstagramCommentCaptionHeaderView_h */
