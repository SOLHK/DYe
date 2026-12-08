//
//  DKInstagramLikeAnimation.h
//  DYKiller / Dye
//
//  Instagram Reels 原生质感点赞渐变红心动画 + 转发悬浮提示条（已转发 | 撤销）。
//  全矢量 GPU 渲染（零外部图片依赖），采用近临界丝滑曲线，无生硬 Q 弹抖动。
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface DKInstagramLikeAnimation : NSObject

/// 在指定宿主视图中于 tapPoint 弹出 Instagram 多段渐变红心：
/// - 若提供有效 targetPoint（右侧点赞图标中心），红心轻盈放大后沿优雅抛物线飞入点赞按钮并在落点触发 onLand；
/// - 若 targetPoint 为 CGPointZero，红心平滑上浮淡出。
+ (void)playDoubleTapHeartInView:(UIView *)hostView
                         atPoint:(CGPoint)tapPoint
                     targetPoint:(CGPoint)targetPoint
                          onLand:(nullable dispatch_block_t)onLand;

/// 点击点赞心形按钮时，在按钮位置上方轻盈跃出迷你渐变红心、扩散柔光环与渐变微粒。
+ (void)playButtonLikeBurstInView:(UIView *)hostView atPoint:(CGPoint)buttonCenter;

/// 为点赞按钮本体叠加果冻弹簧回弹动效；当 liked=YES 且提供 hostView 时同步触发迷你渐变红心与星点微爆。
+ (void)animateLikeButtonView:(UIView *)buttonView
                        liked:(BOOL)liked
                   inHostView:(nullable UIView *)hostView;

/// 当双击飞心落入目标点赞按钮时触发的柔和接心弹性回弹（不重复喷发迷你心）。
+ (void)pulseLandingButtonView:(UIView *)buttonView;

/// 判断在最近 seconds 秒内是否刚触发过双击渐变红心，避免模型同步瞬间重复喷发单击迷你心。
+ (BOOL)hasRecentDoubleTapWithin:(NSTimeInterval)seconds;

/// 展示 Instagram 风格转发成功悬浮提示条（「已转发 · 撤销」），贴合底栏上方平滑淡入。
+ (void)showRepostToastInWindow:(UIWindow *)window
                       reposted:(BOOL)reposted
                    bottomInset:(CGFloat)bottomInset
                         onUndo:(nullable dispatch_block_t)onUndo;

/// 复刻 Liquid Glass UI（liquidglass.onemorethink.dev）按钮按压果冻弹性反馈（press 弹簧 ω≈16 ζ≈0.60 + 释放镜面扫光）。
+ (void)attachLiquidGlassPressMotionToButton:(UIButton *)button;

/// 在按钮或液态玻璃胶囊表面播放一道轻盈斜向镜面高光扫光（抵达高光脉冲，自动清理零残留）。
+ (void)playLiquidGlassSpecularSweepOnView:(UIView *)view lightTheme:(BOOL)lightTheme;

@end

NS_ASSUME_NONNULL_END
