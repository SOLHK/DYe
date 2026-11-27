//
//  DKProgressOffset.h
//  DYKiller
//
//  进度条上移与图片指示器上移。
//

#ifndef DKProgressOffset_h
#define DKProgressOffset_h

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 可见进度线与悬浮底栏之间给拖动热区保留的距离。
extern const CGFloat DKProgressDockGap;

/// 进度条容器每轮布局后调用：登记容器并记下进度条的原生底边位置。由进度条容器的统一布局入口调用。
void DKProgressOffsetLayoutContainer(UIView *container);

/// 底栏几何或设置变化后重取原生布局，同时刷新相关栏目。手动上移设置继续保留。
void DKProgressOffsetRefresh(void);

/// 当前进度条实际使用的自动避让量，不含用户设置的上移量。
CGFloat DKProgressOffsetAutomaticLift(UIView *container);

/// 稳定可见的首页中，进度线底边允许到达的最下位置（页面坐标）；无主底栏或翻页中返回 NAN。
CGFloat DKProgressOffsetDockBottom(UIViewController *page);

/// 靠左栏目的固定参考线，按视频流底栏展开时的尺寸计算。
CGFloat DKProgressOffsetRestingDockBottom(UIViewController *page);

/// 图片指示器布局后、挂入窗口时调用：播放交互层里的实例按设置上移并记下原生底边位置，其余实例不处理。
/// 由图片指示器的统一布局入口调用。
void DKStoryIndicatorLayout(UIView *view);
/// 相关栏目已经自绘并移出原生栈时，按可见分段线和实际 Dock 校准整块原生指示器。
void DKStoryIndicatorAlignRows(UIView *view, UIViewController *page, CGFloat managedHeight);

/// 底部栏目以进度条原位为对齐零点；两条参考线重合时优先提示进度条。
NSString *DKRelatedBarOffsetNote(NSInteger value);

/// 设置、本机实测位置与各进度条 / 图片指示器的当前状态，一段多行文字，供探针输出。
NSString *DKProgressOffsetStatus(void);

#ifdef __cplusplus
}
#endif

#endif /* DKProgressOffset_h */
