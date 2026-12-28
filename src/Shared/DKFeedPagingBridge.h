//
//  DKFeedPagingBridge.h
//  UIKit / 宿主作品流桥接：维护当前活跃播放上下文、检测弹窗/评论/手势阻断、
//  通过真实原生翻页接口或 UITableView 滚动安全翻到下一条（绝不模拟触摸）。
//

#ifndef DKFeedPagingBridge_h
#define DKFeedPagingBridge_h

#import <UIKit/UIKit.h>
#import "DKFeedPagingArbiter.h"

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

/// 从播放交互控制器或子视图解析所属场景（纯只读）。
DKSmartFeedScene DKFeedPagingSceneForController(UIViewController * _Nullable controller, id _Nullable model);

/// 记录当前在屏播放交互控制器与作品（仅弱引用控制器与视图，不长期持有已销毁对象）。
DKSmartFeedScene DKFeedPagingUpdateActiveContext(UIViewController * _Nullable interactionVC, id _Nullable model);

/// Last observed feed page; callers must verify native selection and window before use.
UIViewController * _Nullable DKFeedPagingLastObservedPage(void);

/// 当前在屏活跃作品 ID（弱上下文核对用）。
NSString * _Nullable DKFeedPagingCurrentAwemeID(void);

/// 当前在屏活跃作品模型（只读）。
id _Nullable DKFeedPagingCurrentAwemeModel(void);

/// 当前活跃场景。
DKSmartFeedScene DKFeedPagingCurrentScene(void);

/// 当前是否存在阻断自动翻页的交互状态（评论展开、弹窗/分享/长按面板、拖动进度条、手指拖动表、后台等）。
BOOL DKFeedPagingHasBlockingUI(UIViewController * _Nullable interactionVC, NSString * _Nullable * _Nullable outReason);

/// 按仲裁票据延迟调度真实原生翻页（自动校验 session/generation/阻断状态/列表边界）。
void DKFeedPagingScheduleExecution(DKFeedPagingTicket *ticket,
                                   UIViewController * _Nullable interactionVC,
                                   void (^ _Nullable completion)(BOOL executed, DKFeedPagingStopReason stopReason));

/// 翻页桥接的运行能力与统计诊断文字。
NSString *DKFeedPagingBridgeDiagnostics(void);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END

#endif /* DKFeedPagingBridge_h */
