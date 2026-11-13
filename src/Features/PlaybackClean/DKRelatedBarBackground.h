// 播放页相关栏目的玻璃材质和原生底色，由元素栈布局同步。
#ifndef DKRelatedBarBackground_h
#define DKRelatedBarBackground_h
#import <UIKit/UIKit.h>
#ifdef __cplusplus
extern "C" {
#endif
void DKRelatedBarBackgroundApplyStack(UIView *stack);
void DKRelatedBarLayoutController(UIViewController *controller);
BOOL DKRelatedBarOwnsRow(UIView *row);
void DKRelatedBarPrepareRow(UIView *row);
void DKRelatedBarRemoveRow(UIView *row);
CGFloat DKRelatedBarStackLift(UIView *stack);
UIView *DKRelatedBarHitTestRow(UIView *row, CGPoint point, UIEvent *event);
UIView *DKRelatedBarHitTestStack(UIView *stack, CGPoint point, UIEvent *event);
BOOL DKRelatedBarStackOwnsRows(UIView *stack);
BOOL DKRelatedBarClaimsProgressPoint(UIView *container, CGPoint point, UIEvent *event);
/// 把非交互层的玻璃放在宿主内容下方，传 CGRectNull 时移除。
void DKRelatedBarSyncGlass(UIView *host, CGRect frame);
/// 原生内容移出栏目时撤回横向映射，避免跟随复用视图。
void DKRelatedBarRestoreContent(UIView *content);
/// 单行的接管结果与残留底色，供调试探针使用。
NSString *DKRelatedBarBackgroundRowStatus(UIView *row);
#ifdef __cplusplus
}
#endif
#endif
