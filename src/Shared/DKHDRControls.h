#pragma once
#import <UIKit/UIKit.h>
#import "../Features/HDR/DKHDRPolicy.h"

typedef void (^DKHDRVisitor)(UIView *owner, CALayer *ink, DKHDRRole role);
@protocol DKHDRElements <NSObject>
- (void)dk_visitHDRControls:(DKHDRVisitor)visit;
@end

static inline BOOL DKHDRColorExtractRGBA(UIColor *color, CGFloat *rOut, CGFloat *gOut, CGFloat *bOut, CGFloat *aOut) {
    if (!color) return NO;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat w = 0;
        if (![color getWhite:&w alpha:&a]) return NO;
        r = g = b = w;
    }
    if (rOut) *rOut = r;
    if (gOut) *gOut = g;
    if (bOut) *bOut = b;
    if (aOut) *aOut = a;
    return YES;
}

/// 跨色彩空间判断颜色（含已附加 linearExposure 的 Extended sRGB 白色）是否代表纯白（避免 Gray 与 sRGB isEqual 误判覆盖 HDR 色）。
static inline BOOL DKHDRColorIsWhiteInk(UIColor *color) {
    if (!color) return NO;
    UIColor *base = color;
    if (@available(iOS 26.0, *)) {
        base = color.standardDynamicRangeColor ?: color;
    }
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!DKHDRColorExtractRGBA(base, &r, &g, &b, &a)) return NO;
    return a >= 0.98 && r >= 0.98 && g >= 0.98 && b >= 0.98;
}

// 布局同步只比较原始墨色，保留已经附带曝光的同色标题及未选中透明度。
static inline BOOL DKHDRMatchesBaseInk(UIColor *current, UIColor *ink) {
    if ([current isEqual:ink]) return YES;
    if (@available(iOS 26.0, *)) {
        if (current.linearExposure <= 1.0) return NO;
        CGFloat r, g, b, a, r2, g2, b2, a2;
        return DKHDRColorExtractRGBA(current.standardDynamicRangeColor, &r, &g, &b, &a)
            && DKHDRColorExtractRGBA(ink, &r2, &g2, &b2, &a2)
            && fabs(r - r2) < .001 && fabs(g - g2) < .001 && fabs(b - b2) < .001 && fabs(a - a2) < .001;
    }
    return NO;
}

static inline UIColor *DKHDRColor(UIColor *base, CGFloat factor, BOOL whiteOnly) {
    if (!base || factor <= 1.0) return base;
    if (@available(iOS 26.0, *)) {
        if (base.linearExposure > 1.0) return base;
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if (!DKHDRColorExtractRGBA(base, &r, &g, &b, &a)) return base;
        if (a <= 0.01) return base;
        CGFloat peak = MAX(r, MAX(g, b)), low = MIN(r, MIN(g, b));
        if (peak > 1.02 || low < (whiteOnly ? 0.88 : 0.40) || peak - low > (whiteOnly ? 0.04 : 0.16)) return base;
        r = MIN(1.0, MAX(0.0, r));
        g = MIN(1.0, MAX(0.0, g));
        b = MIN(1.0, MAX(0.0, b));
        return [UIColor colorWithRed:r green:g blue:b alpha:a linearExposure:factor];
    }
    return base;
}

/// 生成真正的 Extended Linear sRGB CGColorRef（不依赖 UITraitCollection.currentTraitCollection），
/// 解决定时器/主线程无 HDR trait 上下文中 UIColor.CGColor 退化为 SDR (1,1,1,1) 的问题，并保留彩色激活图标的准确色相。
static inline CGColorRef DKHDRCreateExtendedCGColor(UIColor *base, CGFloat factor, BOOL whiteOnly, BOOL allowChromatic) CF_RETURNS_RETAINED {
    if (!base || factor <= 1.0) return NULL;
    CGColorRef rawCG = base.CGColor;
    if (rawCG) {
        CGColorSpaceRef existingCS = CGColorGetColorSpace(rawCG);
        if (existingCS && CGColorSpaceUsesExtendedRange(existingCS)) {
            const CGFloat *comps = CGColorGetComponents(rawCG);
            size_t count = CGColorGetNumberOfComponents(rawCG);
            if (comps && count >= 3 && (comps[0] > 1.02 || comps[1] > 1.02 || comps[2] > 1.02)) {
                return NULL;
            }
        }
    }
    UIColor *sdr = base;
    if (@available(iOS 26.0, *)) {
        if (base.linearExposure > 1.0) return NULL;
        sdr = base.standardDynamicRangeColor ?: base;
    }
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!DKHDRColorExtractRGBA(sdr, &r, &g, &b, &a)) return NULL;
    if (a <= 0.01) return NULL;

    CGFloat peak = MAX(r, MAX(g, b));
    CGFloat low = MIN(r, MIN(g, b));
    BOOL isNeutralLight = (peak <= 1.02 && low >= (whiteOnly ? 0.88 : 0.40) && (peak - low) <= (whiteOnly ? 0.04 : 0.16));
    BOOL isBrightChromatic = allowChromatic && !whiteOnly && (peak <= 1.02 && low >= 0.0 && peak >= 0.55);
    if (!isNeutralLight && !isBrightChromatic) return NULL;

    // 彩色图标（红心、绿转发、蓝收藏）在保留色相前提下适度收敛上限，避免高饱和通道过曝发白。
    double effectiveFactor = isNeutralLight ? (double)factor : fmin((double)factor, 2.0);
    double lr = DKHDRLinearFromSRGB((double)MIN(1.0, MAX(0.0, r))) * effectiveFactor;
    double lg = DKHDRLinearFromSRGB((double)MIN(1.0, MAX(0.0, g))) * effectiveFactor;
    double lb = DKHDRLinearFromSRGB((double)MIN(1.0, MAX(0.0, b))) * effectiveFactor;

    CGColorSpaceRef extCS = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
    if (!extCS) return NULL;
    // preferredDynamicRange 依赖内容标记。普通 CGColorCreate 即使分量大于 1 也没有标记。
    CGColorRef result = NULL;
    if (@available(iOS 26.0, *)) {
        result = CGColorCreateWithContentHeadroom((float)effectiveFactor, extCS, lr, lg, lb, a);
    }
    CGColorSpaceRelease(extCS);
    return result;
}

#ifdef __cplusplus
extern "C" {
#endif
// 悬浮底栏有纯文字位图及上下合成位图，captionTop 为标题区域的起点（点）。
void DKHDRMarkDockCaption(UIImage *image, CGFloat captionTop);
void DKHDRAppear(UIViewController *page);
void DKHDREnd(UIViewController *page);
void DKHDROptionsChanged(void);
void DKHDRRebind(void);
void DKHDRRestoreColors(void);
NSString *DKHDRDiagnosticSummary(void);
#ifdef __cplusplus
}
#endif
