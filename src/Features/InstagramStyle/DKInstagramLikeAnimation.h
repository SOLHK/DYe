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

/// 点击右侧点赞心形按钮时，在按钮位置上方轻盈跃出迷你渐变红心与微光星点。
+ (void)playButtonLikeBurstInView:(UIView *)hostView atPoint:(CGPoint)buttonCenter;

/// 展示 Instagram 风格转发成功悬浮提示条（「已转发 · 撤销」），贴合底栏上方平滑淡入。
+ (void)showRepostToastInWindow:(UIWindow *)window
                       reposted:(BOOL)reposted
                    bottomInset:(CGFloat)bottomInset
                         onUndo:(nullable dispatch_block_t)onUndo;

@end

NS_ASSUME_NONNULL_END
