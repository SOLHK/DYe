//
//  DKInstagramDockView.h
//  DYKiller / Dye
//
//  Instagram Reels 风格底部液态玻璃五栏纯图标导航栏（Home / Reels / Direct / Search / Profile）：
//  - 严格 LTR 均匀分布，仅显示矢量图标，不显示中文文字；
//  - 默认选中 Reels，灰色半透明液态胶囊高亮滑动切换（无抖音红色高亮）；
//  - 接入统一双轴物理核心（DKDockFrame）：支持左右微拉、快速横推、斜向拖动、边角受力形变、
//    无遮罩动态边缘高光同步、选中胶囊与图标双轴滞后（视觉与点击区严格分离）；
//  - 原生兼容 TikTok / SiriAI 动态收缩、短线隐藏与动画中断无瞬移接管。
//

#ifndef DKInstagramDockView_h
#define DKInstagramDockView_h

#import <UIKit/UIKit.h>
#import "DKDockMotion.h"
#import "DKInstagramStyle.h"

@interface DKInstagramDockView : UIView

@property (nonatomic, readonly) DKInsBottomTab selectedTab;
@property (nonatomic, assign) BOOL lightAppearance;   // NO = 深色液态玻璃黑（视频流），YES = 浅色液态玻璃+深色图标（浅色消息/主页）
@property (nonatomic, assign) BOOL noBackdrop;        // NO = INS 灰黑底色液态玻璃（默认），YES = TikTok / SiriAI 同款无底色清透液态玻璃
@property (nonatomic, assign) BOOL tapHapticDisabled; // YES = 关闭底栏点击震动反馈（默认 NO）
@property (nonatomic, assign) BOOL hideBadgeWhenCompact; // YES = 收缩后隐藏 Direct 未读红点/角标（默认 NO）
@property (nonatomic, assign) CGFloat dockScaleFactor;  // 整体缩放系数（0.10–2.50，默认 1.0）
@property (nonatomic, assign) CGFloat dockLengthFactor; // 长度（宽）缩放系数（0.10–2.50，默认 1.0）
@property (nonatomic, assign) CGFloat dockHeightFactor; // 高度（高）缩放系数（0.10–2.50，默认 1.0）
@property (nonatomic, copy) void (^onSelectTab)(DKInsBottomTab tab);
@property (nonatomic, copy) void (^onSystemAppearanceChange)(void);

/// 更新当前选中的底栏标签（animated=YES 时执行平滑弹簧灰胶囊切换）。
- (void)setSelectedTab:(DKInsBottomTab)selectedTab animated:(BOOL)animated;

/// 切换深色/浅色液态玻璃外观（animated=YES 时平滑过渡玻璃染色与图标极性）。
- (void)setLightAppearance:(BOOL)lightAppearance animated:(BOOL)animated;

/// 切换 INS 灰黑底 vs TikTok/SiriAI 无底色清透液态玻璃。
- (void)setNoBackdrop:(BOOL)noBackdrop animated:(BOOL)animated;

/// 同步 Direct（消息）真实未读角标（nil = 无角标，@"" = 红点，@"2" / @"99+" = 数字角标）。
- (void)setDirectBadgeValue:(NSString *)badgeValue;

/// 兼容接口：按 (progress, siriai, shellY) 驱动收缩姿态（内部转为统一 DKDockFrame）。
- (void)applyCollapseProgress:(CGFloat)progress siriai:(BOOL)siriai shellY:(CGFloat)shellY;

/// 完整物理姿态提交接口：同一帧 DKDockFrame 原子驱动外层玻璃、折射形变、高光、选中胶囊与内部图标。
- (void)applyDockFrame:(DKDockFrame)frame siriai:(BOOL)siriai hideLine:(BOOL)hideLine;

/// 带 SiriAI 连续材质进度（1.0=液态玻璃 → 1.16=短线 → 1.34=淡出）的完整姿态提交接口。
- (void)applyDockFrame:(DKDockFrame)frame siriai:(BOOL)siriai materialProgress:(double)materialProgress;

/// 胶囊当前在自身坐标系中的可见矩形（含 Q 弹微交互形变，供命中测试与动画中断接管使用）。
- (CGRect)capsuleFrameInSelf;

/// 纯宏观 [0,1] 布局胶囊矩形（不含 Q 弹 overtravel / shellY，供进度条/作者卡/直播标题稳定锚定）。
- (CGRect)layoutCapsuleFrameInSelf;

/// 读取当前 Core Animation 实际呈现层的宽度与中心点（用于动画中断无瞬移接管）。
- (BOOL)readPresentedCapsuleWidth:(CGFloat *)widthOut center:(CGPoint *)centerOut;

/// 静止态胶囊在自身坐标系中的基准矩形（用于双轴受力触点归一化）。
- (CGRect)restCapsuleFrame;

/// 2.0.7：push/pop 转场（宿主底栏被 UIKit 挪进转场视图随页面平移）期间改用不依赖背景采样的
/// 实色胶囊 + 普通图标按钮渲染，避免液态玻璃与透镜在转场容器里失效导致底栏「缺失」。
@property (nonatomic, assign) BOOL transitionFallback;

/// 非导航转场截帧（如关闭评论区/半屏面板时宿主调用 snapshotView / renderInContext:）的无损快照包装：
/// 仅在底层临时垫入兜底胶囊供截帧采样，绝不隐藏实时 _nativeTabBar (_UILiquidLensView)、绝不重置布局缓存，根除底栏闪跳。
- (void)performNonDestructiveSnapshot:(void (^)(void))snapshotBlock;

/// 生成与当前实时清透液态玻璃完全同材质的转场玻璃副本视图（UIImageView 子类，兼容抖音 _tabbarSnapshotView），
/// 左滑进入/右滑退出个人主页时实时折射背后视频画面，杜绝底栏变色、发灰或选中胶囊加深。
- (UIImageView *)makeLiveTransitionReplicaView;

@end

#endif /* DKInstagramDockView_h */
