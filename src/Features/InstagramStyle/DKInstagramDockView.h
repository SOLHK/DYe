//
//  DKInstagramDockView.h
//  DYKiller / Dye
//
//  Instagram Reels 风格底栏支持独立图标、可选多语言标题及选中红色。
//  - 标题与图标分离，随 TikTok / SiriAI 动画进度独立缩放、淡出和恢复。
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
/// 5-bit 可见栏目掩码（bit0=Home .. bit4=Profile，默认 0x1F 全部显示；支持任意子集单独开关或全关 0）。
@property (nonatomic, assign) NSUInteger visibleTabMask;
@property (nonatomic, assign) BOOL lightAppearance;   // NO = 深色液态玻璃黑（视频流），YES = 浅色液态玻璃+深色图标（浅色消息/主页）
@property (nonatomic, assign) BOOL noBackdrop;        // NO = INS 灰黑底色液态玻璃（默认），YES = TikTok / SiriAI 同款无底色清透液态玻璃
@property (nonatomic, assign) BOOL tapHapticDisabled; // YES = 关闭底栏点击震动反馈（默认 NO）
@property (nonatomic, assign) BOOL hideBadgeWhenCompact; // YES = 收缩后隐藏 Direct 未读红点/角标（默认 NO）
@property (nonatomic, assign) BOOL appleNativeMinimize;  // YES = iOS 26+ 使用 UITabBarController(OnScrollDown) 原生滚动收缩宿主
@property (nonatomic, readonly) BOOL appleNativeMinimized;
@property (nonatomic, assign) CGFloat dockScaleFactor;  // 整体缩放系数（0.10–2.50，默认 1.0）
@property (nonatomic, assign) CGFloat dockLengthFactor; // 长度（宽）缩放系数（0.10–2.50，默认 1.0）
@property (nonatomic, assign) CGFloat dockHeightFactor; // 高度（高）缩放系数（0.10–2.50，默认 1.0）
@property (nonatomic, assign) double motionMacroGoal;   // 当前宏观目标端点 [0.0, 1.0]（消除过冲回落期速度变号误判）
@property (nonatomic, assign) BOOL feedTableActivelyScrolling; // 视频表是否处于活跃滚动中
@property (nonatomic, copy) void (^onSelectTab)(DKInsBottomTab tab);
@property (nonatomic, copy) void (^onSystemAppearanceChange)(void);

/// 更新当前选中的底栏标签（animated=YES 时执行平滑弹簧灰胶囊切换）。
- (void)setSelectedTab:(DKInsBottomTab)selectedTab animated:(BOOL)animated;

/// 切换深色/浅色液态玻璃外观（animated=YES 时平滑过渡玻璃染色与图标极性）。
- (void)configureLabels:(BOOL)show language:(NSInteger)language selectedRed:(BOOL)red;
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

/// TikTok 交互原生 RenderServer 120Hz 关键帧轨迹动画（纯 GPU 合成，主线程零逐帧开销）。
- (void)applyTikTokSpringCompact:(BOOL)compact
                    fromProgress:(double)fromProgress
                 initialVelocity:(double)initialVelocity
                          omega0:(double)omega0
                            zeta:(double)zeta
                        duration:(double)duration
                        animated:(BOOL)animated;
- (void)applyTikTokSpringState:(const void *)springStatePtr
                      duration:(double)duration
                      animated:(BOOL)animated;
- (void)applyTikTokLivePoseProgress:(double)progress
                             deform:(double)deform
                          expanding:(BOOL)expanding;
/// TikTok 交互无极连续液态姿态（缩放与文字同步无极连续调制，纯 CALayer 热路径）。
- (void)applyTikTokContinuousPoseProgress:(double)progress
                                 velocity:(double)velocity
                                   deform:(double)deform
                                     flex:(double)flex;
- (void)clearTikTokSpringAnimations;
- (BOOL)isTikTokPropertyAnimating;

/// Apple 原生交互（iOS 26+ UITabBarController 原生收缩/展开与圆键底板托管）。
- (void)setAppleNativeMinimized:(BOOL)minimized;
- (UIView *)appleNativeCollapsePlatter;
- (CGRect)appleNativeCollapseFrame;
- (UIView *)appleNativeCollapsedHitView;
- (void)appleNativePlatterDidShow:(UIView *)platter;

/// 记录新一轮滑动起手锚点进度，保证动画途中快速换向/连滑接管时锚点精确连续。
- (void)beginMotionWithAnchorProgress:(double)anchorProgress;

/// 胶囊当前在自身坐标系中的可见矩形（含 Q 弹微交互形变，供命中测试与动画中断接管使用）。
- (CGRect)capsuleFrameInSelf;

/// 纯宏观 [0,1] 布局胶囊矩形（不含 Q 弹 overtravel / shellY，供进度条/作者卡/直播标题稳定锚定）。
- (CGRect)layoutCapsuleFrameInSelf;

/// 读取当前 Core Animation 实际呈现层的宽度与中心点（用于动画中断无瞬移接管）。
- (BOOL)readPresentedCapsuleWidth:(CGFloat *)widthOut center:(CGPoint *)centerOut;

/// 静止态胶囊在自身坐标系中的基准矩形（用于双轴受力触点归一化）。
- (CGRect)restCapsuleFrame;

/// 视图和位图两种转场接口都取自当前底栏，保留实时选中位置与材质。
- (UIImageView *)makeLiveTransitionReplicaView;
- (UIImage *)transitionImage;

@end

#endif /* DKInstagramDockView_h */
