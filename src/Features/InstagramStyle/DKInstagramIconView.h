//
//  DKInstagramIconView.h
//  DYKiller / Dye
//
//  Instagram Reels 右侧五键互动图标视图（Like / Comment / Repost / Share / Save）
//  与底部五栏纯图标矢量绘制器（Home / Reels / Direct / Search / Profile）。
//

#ifndef DKInstagramIconView_h
#define DKInstagramIconView_h

#import <UIKit/UIKit.h>
#import "DKHDRControls.h"

typedef NS_ENUM(NSInteger, DKInstagramIconKind) {
    DKInstagramIconKindNone = 0,
    DKInstagramIconKindLike,
    DKInstagramIconKindComment,
    DKInstagramIconKindRepost,
    DKInstagramIconKindShare,
    DKInstagramIconKindFavorite,
    DKInstagramIconKindMore,
};

typedef NS_ENUM(NSInteger, DKInstagramDockIconKind) {
    DKInstagramDockIconHome = 0,
    DKInstagramDockIconReels = 1,
    DKInstagramDockIconDirect = 2,
    DKInstagramDockIconSearch = 3,
    DKInstagramDockIconProfile = 4,
};

static inline UIColor *DKInsDockRedColor(void) {
    return [UIColor colorWithRed:1. green:44./255. blue:85./255. alpha:1.];
}

@interface DKInstagramIconView : UIView <DKHDRElements>

@property (nonatomic, readonly) DKInstagramIconKind kind;
@property (nonatomic, readonly) BOOL active;

- (instancetype)initWithKind:(DKInstagramIconKind)kind;

/// 切换图标种类（Cell 复用或角色变动时瞬时复位，无残留动画）。
- (void)configureKind:(DKInstagramIconKind)kind active:(BOOL)active;

/// 真实业务状态同步；animated=NO 用于复用/首帧，animated=YES 执行 Instagram 弹性动画。
- (void)setActive:(BOOL)active animated:(BOOL)animated;

/// 轻按微反馈（缩放回弹，不干扰原生按钮热区）。
- (void)setPressed:(BOOL)pressed;

/// 停止所有进行中动画并恢复静态态（离窗 / 复用时调用）。
- (void)stopAnimationsAndRestoreStatic;

/// 返回当前矢量图标在本视图坐标系内的真实光学墨迹外框（供 DKFeedDockTextLayout 精确测量无文字行的底边对齐）。
- (CGRect)dk_dockOpticalBounds;

/// 在 24×24 网格上静态绘制指定右侧 Instagram Reels 图标。
+ (void)drawStaticKind:(DKInstagramIconKind)kind active:(BOOL)active inContext:(CGContextRef)context rect:(CGRect)rect;

/// 渲染底部五栏 Instagram 纯图标（Home / Reels / Direct / Search / Profile），默认白色图标。
+ (UIImage *)dockIconImageForKind:(DKInstagramDockIconKind)kind selected:(BOOL)selected side:(CGFloat)side;

/// 渲染底部五栏 Instagram 纯图标，支持深色液态玻璃（lightInk=YES 白图标）与浅色液态玻璃（lightInk=NO 深墨图标）。
+ (UIImage *)dockIconImageForKind:(DKInstagramDockIconKind)kind selected:(BOOL)selected lightInk:(BOOL)lightInk side:(CGFloat)side;
+ (UIImage *)dockIconImageForKind:(DKInstagramDockIconKind)kind selected:(BOOL)selected lightInk:(BOOL)lightInk redInk:(BOOL)redInk side:(CGFloat)side;

/// 渲染 Instagram Sans Headline 艺术体字标（纯矢量模板图，自动适配深浅色，可选右侧轻细向下折线箭头 ⌄）。
+ (UIImage *)instagramWordmarkImageWithChevron:(BOOL)showChevron;

@end

#endif /* DKInstagramIconView_h */
