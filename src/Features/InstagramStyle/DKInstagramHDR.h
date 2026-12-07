//
//  DKInstagramHDR.h
//  DYKiller / Dye
//
//  iOS 26+ 原生 HDR / EDR 高亮清晰白字与图标辅助工具（兼容 iOS 14–25 无降级崩溃）：
//   - 在暗景/黑底视频下自动提升顶部导航、右侧图标计数、左下角作者文案的 HDR 线性曝光（linearExposure）
//     并开启 CALayer CADynamicRangeConstrainedHigh / wantsExtendedDynamicRangeContent，
//     在 OLED XDR 屏幕上呈现与原生 Instagram Reels 一致的通透高亮清晰白字；
//   - 在亮景视频下温和克制（避免刺眼过曝），在浅色页面/深色文字时严格回落 SDR。
//

#ifndef DKInstagramHDR_h
#define DKInstagramHDR_h

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <math.h>
#import <objc/message.h>

static inline UIColor *DKInsHDRWhiteColor(CGFloat alpha, CGFloat linearExposure) {
    CGFloat clampedAlpha = fmax(0.0, fmin(1.0, alpha));
    CGFloat exposure = isfinite(linearExposure) ? fmax(1.0, fmin(2.0, linearExposure)) : 1.0;
    if (exposure > 1.01) {
        static SEL sLinearExposureSel = NULL;
        static BOOL sLinearChecked = NO;
        static BOOL sHasLinearExposure = NO;
        if (!sLinearChecked) {
            sLinearChecked = YES;
            sLinearExposureSel = NSSelectorFromString(@"colorWithRed:green:blue:alpha:linearExposure:");
            sHasLinearExposure = [UIColor respondsToSelector:sLinearExposureSel];
        }
        if (sHasLinearExposure) {
            UIColor *(*fn)(id, SEL, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat) =
                (UIColor *(*)(id, SEL, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat))objc_msgSend;
            UIColor *c = fn(UIColor.class, sLinearExposureSel, 1.0, 1.0, 1.0, clampedAlpha, exposure);
            if (c) return c;
        }
        // iOS 16–25 扩展 sRGB 兜底（UIExtendedSRGBColorSpace，不截断 >1.0 分量）
        CGFloat ext = fmin(1.50, exposure);
        return [UIColor colorWithRed:ext green:ext blue:ext alpha:clampedAlpha];
    }
    return [UIColor colorWithWhite:1.0 alpha:clampedAlpha];
}

static inline void DKInsSetLayerHDR(CALayer *layer, BOOL enabled) {
    if (!layer) return;

    // 1. iOS 26+ QuartzCore CADynamicRangeConstrainedHigh / Standard（运行时符号解析，全 SDK 零编译依赖）
    static SEL sSetPrefDRSel = NULL;
    static BOOL sPrefDRChecked = NO;
    static NSString *sConstrainedHigh = nil;
    static NSString *sStandard = nil;
    if (!sPrefDRChecked) {
        sPrefDRChecked = YES;
        sSetPrefDRSel = NSSelectorFromString(@"setPreferredDynamicRange:");
        CFStringRef *symHigh = (CFStringRef *)dlsym(RTLD_DEFAULT, "CADynamicRangeConstrainedHigh");
        CFStringRef *symStd = (CFStringRef *)dlsym(RTLD_DEFAULT, "CADynamicRangeStandard");
        if (symHigh && *symHigh) sConstrainedHigh = (__bridge NSString *)(*symHigh);
        if (symStd && *symStd) sStandard = (__bridge NSString *)(*symStd);
    }
    if (sSetPrefDRSel && [layer respondsToSelector:sSetPrefDRSel]) {
        NSString *val = enabled ? sConstrainedHigh : sStandard;
        if (val) {
            ((void (*)(id, SEL, id))objc_msgSend)(layer, sSetPrefDRSel, val);
        }
    }

    // 2. iOS 17–25 wantsExtendedDynamicRangeContent 兼容开启
    static SEL sSetWantsEDRSel = NULL;
    static BOOL sWantsChecked = NO;
    if (!sWantsChecked) {
        sWantsChecked = YES;
        sSetWantsEDRSel = NSSelectorFromString(@"setWantsExtendedDynamicRangeContent:");
    }
    if (sSetWantsEDRSel && [layer respondsToSelector:sSetWantsEDRSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(layer, sSetWantsEDRSel, enabled);
    }
}

/// 根据画面平均亮度（0=极暗黑，1=纯白）映射舒适且高辨识度的文字/图标 HDR 线性曝光。
static inline CGFloat DKInsHDRExposureForSceneLuminance(CGFloat avgLuminance, BOOL isLandscapeLetterbox) {
    if (isLandscapeLetterbox) return 1.72; // 16:9 横屏上下纯黑留白，参照原生 INS 高对比 HDR 白字
    CGFloat lum = isfinite(avgLuminance) ? fmax(0.0, fmin(1.0, avgLuminance)) : 0.35;
    if (lum <= 0.24) return 1.68;          // 暗夜/低照度视频：明显 HDR 增亮，文字清晰锐利
    if (lum >= 0.56) return 1.16;          // 明亮日光/雪地视频：温和提亮，不刺眼过曝
    CGFloat t = (lum - 0.24) / (0.56 - 0.24);
    CGFloat s = t * t * (3.0 - 2.0 * t);
    return 1.68 + (1.16 - 1.68) * s;
}

#endif /* DKInstagramHDR_h */
