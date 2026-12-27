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
@class AWEFeedVideoButton;

#ifdef __cplusplus
extern "C" {
#endif

/// 右侧互动栈布局前同步移除行显隐，确保 UIStackView 单次排布即收拢占位。
void DKInteractionAppearancePrepareStack(AWEElementStackView *stack);
/// 右侧互动栈布局后应用外观；不是右侧栈时直接返回。由元素栈的统一布局入口调用。
void DKInteractionAppearanceApplyStack(AWEElementStackView *stack);
void DKInteractionAppearanceRestoreSmartStack(AWEElementStackView *stack);

/// 按钮资源或宿主变化时，同步 Smart 单项规则。
void DKInteractionAppearanceApplySmartButton(AWEFeedVideoButton *button);

/// 手动上移和进度条时长留位。
CGFloat DKInteractionAppearanceOffset(UIView *stack);

/// 右侧栈的行是否因显示方式为「移除」而收拢：行内是互动按钮、头像或听音乐组件且对应项为移除。
BOOL DKInteractionRowRemoved(UIView *row);
BOOL DKInteractionRowHasVisibleAction(UIView *row);
UIView *DKActiveListenEntry(UIViewController *page);

/// 设置改变后立即刷新当前页面上的播放交互层。
void DKInteractionAppearanceRefresh(void);

/// 输出当前可见右侧交互层状态，供调试探针使用。
NSString *DKInteractionAppearanceStatus(void);

#ifdef __cplusplus
}
#endif

#endif /* DKInteractionAppearance_h */
