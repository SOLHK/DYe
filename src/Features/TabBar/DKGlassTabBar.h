//
//  DKGlassTabBar.h
//  DYKiller
//
//  悬浮玻璃底栏对外只暴露当前的两个实例（胶囊与拍摄圆键），供调试导出采集其状态。
//

#ifndef DKGlassTabBar_h
#define DKGlassTabBar_h

#import <UIKit/UIKit.h>
#import "DKHDRControls.h"

#ifdef __cplusplus
extern "C" {
#endif

/// 悬浮玻璃底栏是否开启（系统支持且开关打开）。开启时抖音自绘底栏的背景与按钮由玻璃底栏接管。
BOOL DKGlassTabBarActive(void);

/// 仅包围当前窗口的底栏触摸分发。返回 YES 时由调用者配对结束。
BOOL DKTabBarHapticBeginTouches(NSSet<UITouch *> *touches);
void DKTabBarHapticEndScope(void);

/// 底栏与短视频界面按钮是否采用视频同款「柔性粉雾」（非液态玻璃 / 非模糊玻璃，#F5F2F6 哑光雾白）。
BOOL DKGlassTabBarUsesMatte(void);

/// 底栏与短视频界面按钮是否采用「粉雾玻璃」（透明液态玻璃 + 视频同款樱粉微光与珍珠粉雾底色）。
BOOL DKGlassTabBarUsesPinkMistGlass(void);

/// 底栏选中块是否采用视频同款「柔粉微光」（#EEB1C2 → #E7E5E8）。
BOOL DKGlassTabBarUsesSakuraSelected(void);

/// 当前挂载中的玻璃底栏；功能关闭时为 nil。
UITabBar *DKGlassTabBarCurrent(void);

/// 当前挂在抖音底栏下的玻璃底栏视图：动态收缩开启时是私有控制器的 view，否则是 UITabBar 本身。
UIView *DKGlassBarHostCurrent(void);

/// 动态收缩：切换收缩状态。形变由系统完成；系统入口不可用时保持展开。
void DKGlassTabBarSetCollapsed(BOOL collapsed);
/// 底板被系统显示时调用：收缩状态下胶囊显示，说明点圆键开始展开，同步内部状态。
void DKGlassTabBarPlatterDidShow(UIView *platter);
/// 收缩底板；未建立时为 nil。
UIView *DKGlassTabBarCollapsePlatter(void);
/// 收缩底板在 UITabBar 内的位置与尺寸。UIKit 写入时一律换成这个值。
CGRect DKGlassTabBarCollapseFrame(void);
/// 收缩状态下接收触摸的圆键；未收缩时为 nil。
UIView *DKGlassTabBarCollapsedHitView(void);

/// 跟随刷视频档位保留所有按钮，按轻拉与滑动方向在展开与紧凑间弹性切换。
BOOL DKGlassTabBarFeedCompact(void);
/// 视频流动效底栏是否已挂入窗口且静息几何就绪，可立即承接跟手拖动。
BOOL DKGlassTabBarFeedReady(void);
/// 当前正在呈现的连续收缩进度（0.0~1.0），供跟手锚定与快速反向无缝衔接。
CGFloat DKGlassTabBarCurrentFeedShown(void);
/// 视频流动效是否正处于实时跟手拖动或 60/120Hz 弹簧动画中（供进度条与文案走纯 GPU 平移避免布局风暴）。
BOOL DKGlassTabBarFeedMotionBusy(void);
void DKGlassTabBarSetFeedPaging(UITableView *table, BOOL paging);
/// SiriAI 短线完全淡出，仅用于记录布局诊断。
BOOL DKGlassTabBarFeedLineIsHidden(void);
/// 与顶栏 SiriAI 交互细线同帧联动显隐。
void DKGlassTabBarSyncSiriaiLineFade(BOOL fading);
/// 原生底栏正在为同一窗口覆盖动态 Dock。
BOOL DKGlassTabBarFeedIsCovered(UIViewController *page);
/// TikTok / SiriAI 当前形变轮廓（含拍摄键）的窗口坐标；不属于当前页面时为 CGRectNull。
/// SiriAI 白线及拍摄键淡出沿用同一帧形变几何，透明度不参与锚点计算。
CGRect DKGlassTabBarFeedDockFrame(UIViewController *page);
/// 当前窗口纯宏观 Dock 轮廓顶边（不含 Q 弹微交互），供作者卡兜底锚定与直播预览标题同步使用。
CGFloat DKGlassTabBarCurrentMacroDockTopInWindow(UIWindow *window);
/// 评论区/半屏弹层退场瞬态兜底读取宏观 Dock 顶边（忽略宿主底栏瞬态 alpha/hidden 渐变，防止控件退场跳闪）。
CGFloat DKGlassTabBarFallbackMacroDockTopInWindow(UIWindow *window);
/// 尝试开始视频流跟手拖动；底栏尚未就绪时返回 NO。若接手正在播放的动效，*caughtMotion 置 YES。
BOOL DKGlassTabBarBeginFeedDrag(CGPoint originInWindow, BOOL *caughtMotion);
void DKGlassTabBarUpdateFeedDragMotion(CGFloat target, CGFloat translationY, CGFloat velocityY,
                                      CGFloat windowX, NSTimeInterval timestamp);
void DKGlassTabBarUpdateFeedDragMotion2D(CGFloat target, CGFloat translationX, CGFloat translationY,
                                         CGFloat velocityX, CGFloat velocityY,
                                         CGPoint windowPoint, NSTimeInterval timestamp);
void DKGlassTabBarEndFeedDrag(BOOL compact, CGFloat velocityY, BOOL cancelReturn);
void DKGlassTabBarEndFeedDrag2D(BOOL compact, CGFloat velocityX, CGFloat velocityY, BOOL cancelReturn);
void DKGlassTabBarSetFeedCompact(BOOL compact, BOOL animated);
/// TikTok 交互 RenderServer 原生弹簧触发（中途反向无缝保速接管，零 CADisplayLink 逐帧开销）。
void DKGlassTabBarTriggerTikTokCompact(BOOL compact, CGFloat swipeSpeedY, BOOL animated);
/// TikTok 交互无极跟手追踪与松手多速度段 GPU RenderServer 弹簧交接（微提/微拉/慢滑/快滑全连续）。
BOOL DKGlassTabBarBeginTikTokDrag(CGFloat startY);
void DKGlassTabBarUpdateTikTokDrag(CGFloat dx, CGFloat y, CGFloat velocityY,
                                   CGFloat scrollDeltaY, NSTimeInterval timestamp);
void DKGlassTabBarUpdateTikTokHorizontalWake(CGFloat expandFraction, CGFloat strokePts,
                                             CGFloat speedPts, NSTimeInterval timestamp);
void DKGlassTabBarEndTikTokDrag(CGFloat velocityY, NSInteger forcedCompact, BOOL forcedCancel);
/// 应用回到前台后校准空闲态，清理后台挂起残留的陈旧跟手标志或帧时间戳。
void DKGlassTabBarReconcileFeedIdle(BOOL hasActivePan);
BOOL DKGlassTabBarFeedAllowsHit(UIView *bar, CGPoint point);

/// 按当前设置重跑一次挂载与几何。给设置页用：改完立刻生效，不必等抖音下一次布局。
void DKGlassTabBarRefresh(void);

/// 拍摄图标当前用的四周内缩：抖音原图与自定义圆形图标是两档。探针据此报告几何。
CGFloat DKGlassPlusIconInset(void);

/// 当前挂载中的拍摄圆键；功能关闭时为 nil。
UIVisualEffectView *DKGlassPlusKeyCurrent(void);

/// 底栏玻璃的材质：模糊 / 清透档与深色染色跟胶囊、拍摄圆键一致。供底栏上的其他玻璃共用。
UIGlassEffect *DKGlassTabBarMakeEffect(UIUserInterfaceStyle style, BOOL interactive) API_AVAILABLE(ios(26.0));

/// 悬浮胶囊底板（iOS 26 的 _UITabBarPlatterView，iOS 27 的 _UITabBarItemPlatterView）。音频可视化的环绕轮廓以它为准。
UIView *DKGlassPlatterCurrent(void);

/// 悬浮胶囊玻璃改写的状态，一句话自述。胶囊材质由 platter 自己的 glassEffect 决定，
/// 而非 UITabBarAppearance.backgroundEffect；这行是唯一能证明改写成没成的读数。
NSString *DKGlassPlatterGlassStatus(void);

/// 胶囊几何的当前读数，一句话自述：项目数与参考数、目标与实测胶囊宽、按钮量与内缩来源。
NSString *DKGlassGeometryStatus(void);

/// 内容取色（标题与拍摄图标）的当前判定，一句话自述：极性、两个色、依据来源。
/// 极性跟底色走而非跟深浅色模式走，依据是抖音自绘按钮的文字色。
NSString *DKGlassInkStatus(void);

/// 向 HDR 控件增强模块暴露深色视频流下悬浮玻璃底栏的图标、标题与角标数字（严格非运动属性，兼容 TikTok / SiriAI / Apple 原生交互）。
void DKGlassTabBarVisitHDRControls(DKHDRVisitor visit);

#ifdef __cplusplus
}
#endif

#endif /* DKGlassTabBar_h */
