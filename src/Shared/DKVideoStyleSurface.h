//
//  DKVideoStyleSurface.h
//  DYKiller / Dye
//
//  视频同款非液态/非模糊玻璃柔雾底色（#F5F2F6 哑光雾白）与选中色（左上角樱粉微光渐隐至雾白银灰）共享视觉组件。
//

#ifndef DKVideoStyleSurface_h
#define DKVideoStyleSurface_h

#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, DKVideoSelectedStyle) {
    DKVideoSelectedStyleDefault = 0,     // 默认
    DKVideoSelectedStyleSakuraMist = 1,  // 柔粉微光（视频同款选中色）
};

/// 视频同款非液态玻璃 / 非模糊玻璃的纯净哑光雾白底色视图（#F5F2F6 + 细腻描边与轻浮影）。
@interface DKVideoMatteBackdropView : UIView
@end

/// 视频同款选中色胶囊（左上角 #EEB1C2 樱粉柔光渐隐至 #E7E5E8 珍珠雾灰 + 细微粉银光边）。
@interface DKVideoSelectedPillView : UIView
/// YES：叠加在柔雾白底或浅色表面（1:1 还原视频浅色雾面胶囊）；NO：叠加在深色液态玻璃上（高透樱粉微光）。
@property (nonatomic, assign) BOOL lightBackdrop;
@end

#ifdef __cplusplus
extern "C" {
#endif

/// 视频同款深炭黑内容色（#141416），用于柔雾白底上的文字与单色图标。
UIColor *DKVideoMatteInkColor(BOOL emphasized);

/// 为容器内标签与单色图标应用 / 还原柔雾白底所需的深色前景（可无损复位）。
void DKVideoStyleApplyDarkInk(UIView *root, BOOL enabled);

#ifdef __cplusplus
}
#endif

#endif /* DKVideoStyleSurface_h */
