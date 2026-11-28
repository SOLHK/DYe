//
//  DKVideoStyleSurface.h
//  DYKiller / Dye
//
//  视频同款非液态/非模糊玻璃柔雾底色（#F5F2F6 哑光雾白）与选中色（左上角樱粉微光渐隐至雾白银灰）共享视觉组件。
//  同时提供纯 CALayer 与 UIView 封装：UIVisualEffectView 仅挂载到 contentView，
//  Swift 私有 UIKit 容器（platter / _UITabSelectionView）仅挂载纯 CALayer，不修改私有 subviews。
//

#ifndef DKVideoStyleSurface_h
#define DKVideoStyleSurface_h

#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, DKVideoSelectedStyle) {
    DKVideoSelectedStyleDefault = 0,     // 默认
    DKVideoSelectedStyleSakuraMist = 1,  // 柔粉微光（视频同款选中色）
};

/// 纯 CALayer 柔雾底色（#F5F2F6 哑光雾白 + 0.65pt 细边 + 轻投影），适合直接挂在私有容器 layer 上。
@interface DKVideoMatteBackdropLayer : CALayer
@end

/// 纯 CALayer 视频同款选中色胶囊（左上角 #EEB1C2 樱粉柔光渐隐至 #E7E5E8 珍珠雾灰 + 粉银光边）。
@interface DKVideoSelectedPillLayer : CALayer
/// YES：叠加在柔雾白底或浅色表面（1:1 还原视频浅色雾面胶囊）；NO：叠加在深色液态玻璃上（高透樱粉微光）。
@property (nonatomic, assign) BOOL lightBackdrop;
@end

/// UIView 封装版本，供普通 UIView 或 UIVisualEffectView.contentView 使用。
@interface DKVideoMatteBackdropView : UIView
@end

/// UIView 封装版本，供普通 UIView 或 UIVisualEffectView.contentView 使用。
@interface DKVideoSelectedPillView : UIView
@property (nonatomic, assign) BOOL lightBackdrop;
@end

#ifdef __cplusplus
extern "C" {
#endif

/// 视频同款深炭黑内容色（#141416），用于柔雾白底上的文字与单色图标。
UIColor *DKVideoMatteInkColor(BOOL emphasized);

/// 为容器内标签与单色图标应用 / 还原柔雾白底所需的深色前景（跳过 UIVisualEffectView 内部子树，可无损复位）。
void DKVideoStyleApplyDarkInk(UIView *root, BOOL enabled);

#ifdef __cplusplus
}
#endif

#endif /* DKVideoStyleSurface_h */
