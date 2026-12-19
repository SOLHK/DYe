//
//  DKVideoStyleSurface.h
//  DYKiller / Dye
//
//  视频同款「柔性粉雾」（#F5F2F6 哑光雾白）、「粉雾玻璃」（透明液态玻璃 + 视频同款樱粉微光与珍珠粉雾底色）
//  以及选中色（左上角 #EEB1C2 樱粉微光渐隐至 #E7E5E8 珍珠雾灰）共享视觉组件。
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

/// 纯 CALayer 柔性粉雾底色（#F5F2F6 哑光雾白 + 0.65pt 细边 + 轻投影），适合直接挂在私有容器 layer 上。
@interface DKVideoMatteBackdropLayer : CALayer
@end

/// 纯 CALayer 粉雾玻璃透明叠层（叠在系统 UIGlassEffect 之上，保留真实液态玻璃透视与折射，
/// 精准还原视频同款左上角 #EEB1C2 樱粉微光、#F5F2F6 珍珠粉雾底色与粉银高光边）。
@interface DKVideoPinkMistGlassLayer : CALayer
/// YES：浅色页面底色适配；NO：深色视频画面适配（保持高通透液态玻璃折射）。
@property (nonatomic, assign) BOOL lightBackdrop;
@end

/// 纯 CALayer 视频同款选中色胶囊（左上角 #EEB1C2 樱粉柔光渐隐至 #E7E5E8 珍珠雾灰 + 粉银光边）。
@interface DKVideoSelectedPillLayer : CALayer
/// YES：叠加在浅色表面或柔性粉雾上；NO：叠加在深色液态玻璃上（高透樱粉微光）。
@property (nonatomic, assign) BOOL lightBackdrop;
/// YES：叠加在液态玻璃（含粉雾玻璃）上时保留通透玻璃感；NO：柔性粉雾哑光 1:1 实感。
@property (nonatomic, assign) BOOL translucentGlass;
@end

/// UIView 封装版本，供普通 UIView 或 UIVisualEffectView.contentView 使用。
@interface DKVideoMatteBackdropView : UIView
@end

/// UIView 封装版本，供 UIVisualEffectView.contentView 使用（粉雾玻璃透明叠层）。
@interface DKVideoPinkMistGlassView : UIView
@property (nonatomic, assign) BOOL lightBackdrop;
@end

/// UIView 封装版本，供普通 UIView 或 UIVisualEffectView.contentView 使用。
@interface DKVideoSelectedPillView : UIView
@property (nonatomic, assign) BOOL lightBackdrop;
@property (nonatomic, assign) BOOL translucentGlass;
@end

#ifdef __cplusplus
extern "C" {
#endif

/// 视频同款深炭黑内容色（#141416），用于柔性粉雾底色上的文字与单色图标。
UIColor *DKVideoMatteInkColor(BOOL emphasized);

/// 粉雾玻璃传给 UIGlassEffect.tintColor 的透明粉雾染色，与视频色系严格一致。
UIColor *DKVideoPinkMistGlassTintColor(BOOL lightBackdrop);

/// 粉雾玻璃选中胶囊的透明樱粉玻璃染色（用于顶栏默认选中块或与柔粉微光叠合）。
UIColor *DKVideoPinkMistSelectedTintColor(BOOL lightBackdrop);

/// 为容器内标签与单色图标应用 / 还原柔性粉雾所需的深色前景（跳过 UIVisualEffectView 内部子树，可无损复位）。
void DKVideoStyleApplyDarkInk(UIView *root, BOOL enabled);

/// 为容器内标签与单色图标应用指定前景墨色（传 nil 无损复位到宿主原色）。
void DKVideoStyleApplyCustomInk(UIView *root, UIColor *inkOrNil);

#ifdef __cplusplus
}
#endif

#endif /* DKVideoStyleSurface_h */
