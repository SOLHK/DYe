//
//  DKTabBarIconDraw.h
//  DYKiller
//
//  底栏图标的绘制核心：纯 CoreGraphics，不依赖 UIKit，可在 macOS 上渲染核对。
//  24×24 网格、线宽 1.75；支持首页、朋友、消息、我的多套可选图标（均含未选线框态与选中实心态）。
//  context 须为 UIKit 朝向（原点在左上、y 向下），且带 alpha（镂空用 kCGBlendModeClear）。
//

#ifndef DKTabBarIconDraw_h
#define DKTabBarIconDraw_h

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, DKTabBarGlyph) {
    DKTabBarGlyphHome = 0,
    DKTabBarGlyphMall,
    DKTabBarGlyphFriends,
    DKTabBarGlyphMessage,
    DKTabBarGlyphMe,
};

typedef NS_ENUM(NSInteger, DKTabBarHomeVariant) {
    DKTabBarHomeVariantDefault = 0,       // 默认拱门房屋
    DKTabBarHomeVariantIGHouse = 1,       // 图一左1：IG 开放底拱房屋
    DKTabBarHomeVariantPortraitPlay = 2,  // 图一左2：竖屏播放胶囊
    DKTabBarHomeVariantLandscapePlay = 3, // 图二左1：横屏播放圆角矩形
    DKTabBarHomeVariantTikTokHouse = 4,   // 图三左1：TikTok 竖槽小屋
};

typedef NS_ENUM(NSInteger, DKTabBarFriendsVariant) {
    DKTabBarFriendsVariantDefault = 0,    // 默认双人
    DKTabBarFriendsVariantSilhouette = 1, // 图二左2：左小右大动态双人剪影
    DKTabBarFriendsVariantTikTok = 2,     // 图三左2：TikTok 平底双人
};

typedef NS_ENUM(NSInteger, DKTabBarMessageVariant) {
    DKTabBarMessageVariantDefault = 0,    // 默认三点气泡
    DKTabBarMessageVariantPaperPlane = 1, // 图一左3：IG 纸飞机
    DKTabBarMessageVariantTikTokInbox = 2,// 图三左3：TikTok 方气泡横线
};

typedef NS_ENUM(NSInteger, DKTabBarMeVariant) {
    DKTabBarMeVariantDefault = 0,         // 默认人像
    DKTabBarMeVariantCircleAvatar = 1,    // 图二左3：圆框人像
    DKTabBarMeVariantTikTokProfile = 2,   // 图三左4：TikTok 平底人像
};

#ifdef __cplusplus
extern "C" {
#endif

/// 把 SVG path data 解析成 CGPath（M/L/H/V/C/S/A/Z 大小写）。解析失败返回 NULL。调用方负责释放。
CGPathRef DKSVGPathCreate(const char *data);

/// 在 rect（正方形）里画默认变体 tab 图标：filled 为选中态的实心画法，否则为线框。
void DKTabBarDrawGlyph(CGContextRef context, DKTabBarGlyph glyph, BOOL filled, CGRect rect, CGColorRef color);

/// 在 rect（正方形）里画指定变体（variant）的 tab 图标；越界变体回退默认（0）。
void DKTabBarDrawGlyphVariant(CGContextRef context, DKTabBarGlyph glyph, NSInteger variant,
                              BOOL filled, CGRect rect, CGColorRef color);

/// 实心照相机（镜头环与闪光点镂空）。
void DKTabBarDrawCamera(CGContextRef context, CGRect rect, CGColorRef color);

/// 双色照相机的彩色层：青、红两层机身各向左右错开 0.9，镜头与闪光点处挖空。
/// 与 DKTabBarDrawCamera 的机身叠在一起即为完整的双色图标。
void DKTabBarDrawCameraAccent(CGContextRef context, CGRect rect);

#ifdef __cplusplus
}
#endif

#endif /* DKTabBarIconDraw_h */
