//
//  DKInstagramDockView.h
//  DYKiller / Dye
//
//  Instagram Reels 风格底部深色磨砂玻璃五栏纯图标导航栏（Home / Reels / Direct / Search / Profile）：
//  - 严格 LTR 均匀分布，仅显示白色线性/选中矢量图标，不显示中文文字；
//  - 默认选中 Reels，灰色半透明胶囊高亮滑动切换（无抖音红色高亮）；
//  - 同步 Direct 真实未读角标，正确适配 Home Indicator；
//  - 原生兼容 TikTok / SiriAI 动态收缩与左右横拉/微横拉展开动画。
//

#ifndef DKInstagramDockView_h
#define DKInstagramDockView_h

#import <UIKit/UIKit.h>
#import "DKInstagramStyle.h"

@interface DKInstagramDockView : UIView

@property (nonatomic, readonly) DKInsBottomTab selectedTab;
@property (nonatomic, assign) BOOL lightAppearance; // NO = 深色液态玻璃黑（视频流），YES = 浅色液态玻璃+深色图标（浅色消息/主页）
@property (nonatomic, copy) void (^onSelectTab)(DKInsBottomTab tab);

/// 更新当前选中的底栏标签（animated=YES 时执行 120Hz 灰胶囊平滑滑动动画）。
- (void)setSelectedTab:(DKInsBottomTab)selectedTab animated:(BOOL)animated;

/// 切换深色/浅色液态玻璃外观（animated=YES 时平滑过渡玻璃染色与图标极性）。
- (void)setLightAppearance:(BOOL)lightAppearance animated:(BOOL)animated;

/// 同步 Direct（消息）真实未读角标（nil = 无角标，@"" = 红点，@"2" / @"99+" = 数字角标）。
- (void)setDirectBadgeValue:(NSString *)badgeValue;

/// 应用 TikTok / SiriAI 动态收缩姿态（progress: 0.0 展开 → 1.0 最小化；siriai: YES 细短线态）。
- (void)applyCollapseProgress:(CGFloat)progress siriai:(BOOL)siriai shellY:(CGFloat)shellY;

/// 胶囊当前在自身坐标系中的可见矩形（供进度条净空与触摸命中测试使用）。
- (CGRect)capsuleFrameInSelf;

@end

#endif /* DKInstagramDockView_h */
