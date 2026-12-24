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

/// 仅修正播放交互层直属子视图误用播放器高度的写入，保留底边间距。
CGFloat DKProgressHUDOverflow(UIView *child, CGFloat bottom);

/// 进度条容器每轮布局后调用：登记容器并记下进度条的原生底边位置。由进度条容器的统一布局入口调用。
void DKProgressOffsetLayoutContainer(UIView *container);
/// 左、右和底部元素栈完成原生布局与外观更新后，合并刷新文字几何。
void DKProgressOffsetStackDidLayout(UIView *stack);
/// 滑动时合并同一元素栈的子行布局通知，栈自身布局仍同步完成。
void DKProgressOffsetRowDidLayout(UIView *stack);
/// TikTok / SiriAI 每帧最终几何提交时同步，失活时恢复自动位移。
void DKProgressOffsetRefreshDock(void);
/// TikTok / SiriAI 120Hz 动态运动帧 O(1) 亚像素实时联动快路径（零树扫描、零像素阶梯量化）。
void DKProgressOffsetFollowLiveDockTop(UIWindow *window, CGFloat windowDockTop, BOOL exact);
/// TikTok RenderServer 弹簧联动：单次更新可见页进度条/文案/作者卡并附加同频硬件 CASpringAnimation。
void DKProgressOffsetFollowLiveDockTopWithSpring(UIWindow *window, CGFloat windowDockTop,
                                                 BOOL animated, CGFloat omega0, CGFloat zeta,
                                                 CGFloat initialVelocity, CGFloat duration);
/// 动态 Dock 可见主体落定（不再延后布局维护）时立即补齐延后的精确测量并调度相邻预热。
void DKProgressOffsetFlushDeferredLayout(void);
/// 空闲预热相邻离屏作品页的文字测量（测试与空闲主循环共用）。
NSUInteger DKProgressOffsetPrewarmIdleNow(NSUInteger maxCount);
/// 交互页即将展示前同步对齐动态 Dock 轨道与文案，消除入屏首帧跳动。
void DKProgressOffsetPreparePageBeforeDisplay(UIViewController *page);
/// 评论区/弹层退场或宿主底栏显隐恢复后请求合并重同步 Dock 与右侧栏对齐。
void DKProgressOffsetRequestDockResync(void);
/// 作者卡创建或头像顶边高度变化后，请求单页立即重算右侧栏「=」抬升约束。
void DKProgressOffsetRequestPageResync(UIViewController *page);
/// 注册动态 Dock 文本位姿更新后的观察者（供 Instagram 作者卡等叠加层随左栈同步平移）。
void DKProgressOffsetRegisterSyncObserver(void (^observer)(UIViewController *page));
CGFloat DKProgressOffsetActiveSyncDockTop(void);
/// 返回该交互页对应的 Dock 顶边，使用交互层坐标，不依赖滑块起播状态。
CGFloat DKProgressOffsetAuthorDockTopForPage(UIViewController *page);
/// 返回作品详情页（AWEAwemeDetailTableView）底部输入栏（或悬浮玻璃胶囊）的视觉顶边，使用交互层坐标。
CGFloat DKProgressOffsetDetailBottomAnchorTop(UIViewController *page);
/// 详情页底部输入栏玻璃胶囊挂载/变更后请求合并刷新详情页进度条与文案间距。
void DKProgressOffsetScheduleDetailRefresh(void);
/// 兜底换算当前窗口纯宏观 Dock 顶边至交互层坐标，防止新入屏 Cell 首帧缺锚。
CGFloat DKProgressOffsetFallbackAuthorDockTopForView(UIView *rootView);
/// 紧凑 Dock 下方原生 HUD 范围外的触摸，转给同一页的真实控件。
UIView *DKProgressOffsetDockHitTest(UIView *bar, CGPoint point, UIEvent *event);

/// 图片指示器布局后、挂入窗口时调用：播放交互层里的实例按设置上移并记下原生底边位置，其余实例不处理。
/// 由图片指示器的统一布局入口调用。
void DKStoryIndicatorLayout(UIView *view);
/// 详情图集按实际轨道留出文案空间；没有可见轨道时返回 NAN。
CGFloat DKDetailStoryAuthorBottom(UIView *root, CGFloat limit, BOOL apply);
void DKStorySegmentDidBind(UIView *view);

/// 底部栏目以进度条原位为对齐零点；两条参考线重合时优先提示进度条。
NSString *DKRelatedBarOffsetNote(NSInteger value);

/// 设置、本机实测位置与各进度条 / 图片指示器的当前状态，一段多行文字，供探针输出。
NSString *DKProgressOffsetStatus(void);

#ifdef __cplusplus
}
#endif

#endif /* DKProgressOffset_h */
