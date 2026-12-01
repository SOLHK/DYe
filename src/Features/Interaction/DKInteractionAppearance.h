//
//  DKInteractionAppearance.h
//  DYKiller
//
//  视频右侧互动按钮、头像与听音乐组件的外观定制。
//

#ifndef DKInteractionAppearance_h
#define DKInteractionAppearance_h

#import <UIKit/UIKit.h>

@class AWEElementStackView;

#ifdef __cplusplus
extern "C" {
#endif

/// 右侧互动栈布局后应用外观；不是右侧栈时直接返回。由元素栈的统一布局入口调用。
void DKInteractionAppearanceApplyStack(AWEElementStackView *stack);

/// 右侧互动栈内可见内容的最大底边（栈局部坐标）；没有可见内容时为 NAN。
CGFloat DKInteractionAppearanceContentBottom(UIView *stack);

/// 右侧互动栈当前的自动让位偏移量（正值上移，负值下移）。
CGFloat DKInteractionAppearanceAutomaticLift(UIView *stack);

/// 动态底栏联动自动让位：与手动上移由同一 transform 所有者合成，互不覆盖。
void DKInteractionAppearanceSetAutomaticLift(UIView *stack, CGFloat lift);

/// 右侧栈的行是否因显示方式为「移除」而收拢：行内是互动按钮、头像或听音乐组件且对应项为移除。
BOOL DKInteractionRowRemoved(UIView *row);

/// 设置改变后立即刷新当前页面上的播放交互层。
void DKInteractionAppearanceRefresh(void);

/// 输出当前可见右侧交互层状态，供调试探针使用。
NSString *DKInteractionAppearanceStatus(void);

#ifdef __cplusplus
}
#endif

#endif /* DKInteractionAppearance_h */
