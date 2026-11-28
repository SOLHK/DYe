//
//  DKNaloiaIconView.h
//  DYKiller / Dye
//
//  Naloia 专属短视频右侧交互图标的独立 CoreAnimation 矢量视图（收藏繁星 / 评论双语 / 点赞心弦 / 分享飞梭）。
//

#ifndef DKNaloiaIconView_h
#define DKNaloiaIconView_h

#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, DKNaloiaIconKind) {
    DKNaloiaIconKindNone = 0,
    DKNaloiaIconKindLike,
    DKNaloiaIconKindComment,
    DKNaloiaIconKindFavorite,
    DKNaloiaIconKindShare,
};

@interface DKNaloiaIconView : UIView

@property (nonatomic, readonly) DKNaloiaIconKind kind;
@property (nonatomic, readonly) BOOL active;

- (instancetype)initWithKind:(DKNaloiaIconKind)kind;

/// 切换图标种类（Cell 复用或角色变动时瞬时复位，无残留动画）。
- (void)configureKind:(DKNaloiaIconKind)kind active:(BOOL)active;

/// 点赞 / 收藏真实业务状态同步；animated=NO 用于复用/首帧/后台恢复，animated=YES 执行完整双向交互动画。
- (void)setActive:(BOOL)active animated:(BOOL)animated;

/// 评论 / 分享面板展开与实际关闭（含手势关闭）触发的独立开闭动画。
- (void)playPanelOpenAnimation;
- (void)playPanelCloseAnimation;

/// 按压与松手弹性微反馈（挂在独立容器层，不破坏液态玻璃外层交互）。
- (void)setPressed:(BOOL)pressed;

/// 停止所有进行中动画并恢复与当前业务状态一致的静止态（用于退后台、离窗与 Cell 复用）。
- (void)stopAnimationsAndRestoreStatic;

/// 在 88×88 viewBox / 108×108 画布上静态绘制指定 Naloia 图标（无阴影/描边/高光，供设置页预览与静态渲染复用）。
+ (void)drawStaticKind:(DKNaloiaIconKind)kind active:(BOOL)active inContext:(CGContextRef)context rect:(CGRect)rect;

@end

#endif /* DKNaloiaIconView_h */
