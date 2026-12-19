//
//  DKTopBarMotionController.h
//  DYKiller / Dye
//
//  顶栏三体动态交互（TikTok / SiriAI / 跟随底栏）运行时驱动器。
//

#ifndef DKTopBarMotionController_h
#define DKTopBarMotionController_h

#import <UIKit/UIKit.h>
#import "DKTopBarMotion.h"

#ifdef __cplusplus
extern "C" {
#endif

/// 用户设置的顶栏动态交互档位（0 关闭 / 1 跟随底栏 / 2 tiktok交互 / 3 Siriai交互）。
DKTopBarCollapseMode DKTopBarCollapseCurrentMode(void);

/// 结合「跟随底栏」与顶栏外观开关解析出的当前实际生效模式。
DKTopBarCollapseMode DKTopBarCollapseResolvedMode(void);

/// 顶栏是否当前启用了 TikTok 或 SiriAI 动态交互（生效模式 != Off）。
BOOL DKTopBarMotionIsActive(void);

/// 顶栏当前是否处于就绪态（已挂载在窗口、未处于下拉刷新提示且非关闭态）。
BOOL DKTopBarMotionFeedReady(void);

/// 顶栏当前是否处于收缩态。
BOOL DKTopBarMotionIsCompact(void);

/// 顶栏当前已展示的收缩进度 [0, 1]。
CGFloat DKTopBarMotionCurrentShown(void);

/// 当前是否存在直接拖动顶栏的手势。
BOOL DKTopBarMotionHasActiveDirectPan(void);

/// 当前已挂载的顶栏容器（用于与底栏/视频流手势协调避免双触发）。
UIView *DKTopBarMotionContainerCurrent(void);

/// 由 DKTopBarGlassSync 在布局/材质更新后同步静息几何与视图引用。
void DKTopBarMotionSyncContainer(UIView *container,
                                 UIView *leftItem,
                                 UIView *leftCircle,
                                 UIView *rightItem,
                                 UIView *rightCircle,
                                 UIView *segmentControl,
                                 UIView *capsuleView,
                                 UIView *pillView,
                                 UIView *scrollContainer,
                                 UIView *arrowView,
                                 DKTopBarRestMetrics restMetrics,
                                 BOOL lightPage,
                                 CGFloat refreshTipProgress);

/// 顶栏容器 hitTest 协调：SiriAI 细条态时居中放宽点击展开，空区穿透给下方视频。
/// 返回 YES 表示由本模块接管结果并写入 *outHitView。
BOOL DKTopBarMotionHandleHitTest(UIView *container,
                                 CGPoint point,
                                 UIEvent *event,
                                 UIView **outHitView);

/// 下拉刷新提示进度变化时通知顶栏物理退让至展开态，避免与下拉刷新文案胶囊冲突。
void DKTopBarMotionSetRefreshTipProgress(CGFloat progress);

/// 响应视频流原生滑动 / 页面旁听滑动（与底栏解耦，支持顶栏与底栏不同交互模式混搭）。
BOOL DKTopBarMotionBeginFeedDrag(CGPoint originInWindow, BOOL *caughtMotion);
void DKTopBarMotionUpdateFeedDrag(CGFloat target, CGFloat rawTranslationY, CGFloat velocityY,
                                  CGFloat windowX, NSTimeInterval timestamp);
void DKTopBarMotionEndFeedDrag(BOOL compact, CGFloat velocityY, BOOL cancelReturn);
void DKTopBarMotionSetCompact(BOOL compact, BOOL animated);
void DKTopBarMotionReconcileIdle(BOOL hasActivePan);

/// 与底栏 SiriAI 交互细线同帧联动显隐（fading=YES 同帧开始淡出，fading=NO 同帧唤醒显影）。
void DKTopBarMotionSyncSiriaiLineFade(BOOL fading);

/// 设置变更或底栏收缩档位变更时统一刷新顶栏动态交互状态。
void DKTopBarMotionRefresh(void);

/// 顶栏玻璃关闭或容器拆除时彻底复位全部 transform、alpha、点击态与短线图层。
void DKTopBarMotionTeardown(UIView *container);

/// 供 DKTopBarGlassStatus 附带的简明状态摘要。
NSString *DKTopBarMotionStatus(void);

#ifdef __cplusplus
}
#endif

#endif /* DKTopBarMotionController_h */
