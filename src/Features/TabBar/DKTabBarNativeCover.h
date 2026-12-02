#ifndef DKTabBarNativeCover_h
#define DKTabBarNativeCover_h

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

// 原生 customCoverView 接管期间只隐藏传入的自建玻璃。返回当前接管状态。
// hasPlus 保留「拍摄按钮已移除」的语义，恢复时不会把它重新显示。
BOOL DKTabBarNativeCoverApply(UIView *bar, UIView *glassHost, UIView *plusKey, BOOL hasPlus);

// 自建玻璃保持在原生 cover 之下；没有原生 cover 时沿用玻璃内部置顶顺序。
void DKTabBarNativeCoverOrder(UIView *bar, UIView *glassHost, UIView *plusKey);

// 补读本轮变化和原生进退场动画的最终状态。回调参数为仍然存活的底栏，禁止缓存旧状态。
// 此函数不持有 bar，不驱动或替换原生动画；调用方的 refresh 不应强捕获 bar。
void DKTabBarNativeCoverObserveTransitions(UIView *bar, void (^refresh)(UIView *bar));

// 镜像底栏退场时恢复这次接管之前的原生透明度与触摸状态。
void DKTabBarNativeContentSetSuppressed(UIView *view, BOOL suppressed, BOOL blocksInteraction);

#ifdef __cplusplus
}
#endif

#endif
