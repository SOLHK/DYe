//
//  DKInstagramIconView.h
//  DYKiller / Dye
//
//  Instagram Reels 右侧互动栏 1:1 矢量线框图标视图：
//  - 点赞：纯白线框爱心 → 点赞后 Instagram 红 (#FF3040) 实心弹性跳动；
//  - 评论：Instagram 右下尾空心圆形气泡；
//  - 收藏：Instagram 竖向折口书签线框 → 收藏后纯白实心弹性跳动；
//  - 分享：Instagram 平顶对角折痕空心纸飞机。
//

#ifndef DKInstagramIconView_h
#define DKInstagramIconView_h

#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, DKInstagramIconKind) {
    DKInstagramIconKindNone = 0,
    DKInstagramIconKindLike,
    DKInstagramIconKindComment,
    DKInstagramIconKindFavorite,
    DKInstagramIconKindShare,
};

@interface DKInstagramIconView : UIView

@property (nonatomic, readonly) DKInstagramIconKind kind;
@property (nonatomic, readonly) BOOL active;

- (instancetype)initWithKind:(DKInstagramIconKind)kind;

/// 切换图标种类（Cell 复用或角色变动时瞬时复位，无残留动画）。
- (void)configureKind:(DKInstagramIconKind)kind active:(BOOL)active;

/// 点赞 / 收藏真实业务状态同步；animated=NO 用于复用/首帧，animated=YES 执行 Instagram 风格弹性填充动画。
- (void)setActive:(BOOL)active animated:(BOOL)animated;

/// 轻按微反馈（缩放回弹，不干扰原生按钮热区）。
- (void)setPressed:(BOOL)pressed;

/// 停止所有进行中动画并恢复静态态（离窗 / 复用时调用）。
- (void)stopAnimationsAndRestoreStatic;

/// 在 24×24 网格上静态绘制指定 Instagram Reels 图标（供预览或离线渲染使用）。
+ (void)drawStaticKind:(DKInstagramIconKind)kind active:(BOOL)active inContext:(CGContextRef)context rect:(CGRect)rect;

@end

#endif /* DKInstagramIconView_h */
