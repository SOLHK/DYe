//
//  DKInstagramVariableBlurView.h
//  DYKiller / Dye
//
//  可复用的 iOS 原生渐进高斯模糊视图（CAFilter("variableBlur") + 平滑 C2 羽化梯度图 + 零色偏 backdrop 净化）。
//  同时服务于 Reels 底部无缝渐进模糊遮罩，以及 INS 首页/消息页顶部渐进模糊导航背景。
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, DKInstagramBlurDirection) {
    DKInstagramBlurDirectionBottomToTop = 0, // 顶部 0px 清晰 → 底部全强度模糊（用于底栏渐进模糊）
    DKInstagramBlurDirectionTopToBottom = 1, // 顶部全强度模糊 → 底部 0px 清晰（用于顶栏渐进模糊）
};

@interface DKInstagramVariableBlurView : UIView

/// 最大高斯模糊半径（pt），默认 24.0。
@property (nonatomic, assign) CGFloat blurRadius;

/// 模糊渐变方向：底栏用 BottomToTop，顶栏用 TopToBottom。
@property (nonatomic, assign) DKInstagramBlurDirection direction;

/// 羽化过渡终点占比（0.20..1.00）：
/// - BottomToTop 时：y=0 为 0%，y=h*rampSpan 处平滑过渡至 100%，其下保持 100%；
/// - TopToBottom 时：y=0..h*(1-rampSpan) 保持 100%，至 y=h 平滑衰减至 0%。
/// 默认 0.68。
@property (nonatomic, assign) CGFloat rampSpan;

/// 幂次塑形指数（默认 1.35，越大起雾越轻柔、顶部边界越不可见）。
@property (nonatomic, assign) CGFloat curveExponent;

/// 可选极轻背景叠色渐变（用于浅/深色导航栏护眼对比，默认 nil 表示纯光学无色偏模糊）。
@property (nonatomic, strong, nullable) UIColor *tintColorOverride;
@property (nonatomic, assign) CGFloat tintMaxAlpha;

/// 强制重建并重新注入 backdrop variableBlur 滤镜（例如系统外观切换或宿主重建后）。
- (void)refreshBlurFilter;

@end

NS_ASSUME_NONNULL_END
