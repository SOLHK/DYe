// 搜索中间页：区块配置来源、整块榜单与语音入口。
#import "DKSearchClean.h"
#import "DKSideBarMallDarkTheme.h"
#import "DKPlaybackClean.h"
#import "DKGlassFlexView.h"
#import "DKInstagramPalette.h"
#import "DKInstagramStyle.h"
#import "DKInstagramSystemThemeSync.h"
#import "DKInteractionAnimations.h"
#import "DKGlassGuard.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>

static UIColor *DKSearchUnifiedDarkColor(void) {
    if (DKInstagramStyleEnabled() && !DKInsUsesNativeDarkPalette()) {
        return DKInsPageBackground(YES);
    }
    // 41.6 原生 AI 卡片与双列 Compose 卡片均为 #1F1F1F。让页面底板跟随它们。
    return [UIColor colorWithWhite:31.0 / 255.0 alpha:1.0];
}

static BOOL DKSearchResolveColorLuminance(UIColor *color, UITraitCollection *traits, CGFloat *alphaOut, CGFloat *lumOut) {
    if (!color) return NO;
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([resolved getRed:&r green:&g blue:&b alpha:&a]) {
        if (alphaOut) *alphaOut = a;
        if (lumOut) *lumOut = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        return YES;
    }
    CGFloat w = 0;
    if ([resolved getWhite:&w alpha:&a]) {
        if (alphaOut) *alphaOut = a;
        if (lumOut) *lumOut = w;
        return YES;
    }
    return NO;
}

static BOOL DKSearchColorIsOpaqueDark(UIColor *color, UITraitCollection *traits) {
    CGFloat a = 0, lum = 1.0;
    if (!DKSearchResolveColorLuminance(color, traits, &a, &lum)) return NO;
    return a >= 0.85 && lum < 0.24;
}

static BOOL DKSearchColorIsOpaqueLight(UIColor *color, UITraitCollection *traits) {
    CGFloat a = 0, lum = 0.0;
    if (!DKSearchResolveColorLuminance(color, traits, &a, &lum)) return NO;
    return a >= 0.85 && lum > 0.62;
}

static id DKSearchObjProperty(id obj, NSString *selName);
static NSInteger DKSearchCurrentGlassMode(void);
static char kDKSearchAppliedViewBgKey;

static UIViewController *DKSearchOwningSearchVC(UIView *view) {
    for (UIResponder *r = view; r; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) {
            NSString *cls = NSStringFromClass(r.class);
            if ([cls isEqualToString:@"AWESearchViewController"]) {
                return (UIViewController *)r;
            }
        }
    }
    return nil;
}

static BOOL DKSearchHasActiveNavigationTransition(UIView *view) {
    for (UIResponder *r = view; r; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) {
            UIViewController *vc = (UIViewController *)r;
            if (vc.transitionCoordinator != nil || vc.navigationController.transitionCoordinator != nil) {
                return YES;
            }
            if ([vc isKindOfClass:UINavigationController.class]) {
                return ((UINavigationController *)vc).transitionCoordinator != nil;
            }
        }
    }
    return NO;
}

static BOOL DKSearchReturningFromVideo(UIViewController *vc) {
    id<UIViewControllerTransitionCoordinator> tc = vc.transitionCoordinator ?: vc.navigationController.transitionCoordinator;
    UIViewController *from = [tc viewControllerForKey:UITransitionContextFromViewControllerKey];
    return [from isKindOfClass:NSClassFromString(@"AWEAwemeDetailTableViewController")];
}

// 抖音把 UIWindow.overrideUserInterfaceStyle 钉死在浅色，应用内暗黑模式与个人主页搜索均通过自身深色背景渲染，
// 不能仅凭 view.traitCollection.userInterfaceStyle 判断，必须结合宿主实际深色底板与 AWEUIThemeManager 综合识别。
static BOOL DKSearchIsDarkAppearanceForVC(UIViewController *vc, UIView *view) {
    UIView *root = vc.viewIfLoaded ?: view;
    UITraitCollection *traits = root.traitCollection ?: view.traitCollection;
    // 加载时的白底和上次由插件写入的深色都不能作为宿主切换主题的依据。
    if (DKAppearanceFollowsDouyin()) {
        BOOL dark = DKDouyinInterfaceStyle(root) == UIUserInterfaceStyleDark;
        if (dark || [root.backgroundColor isEqual:objc_getAssociatedObject(root, &kDKSearchAppliedViewBgKey)]) return dark;
    }
    if (root && DKSearchColorIsOpaqueDark(root.backgroundColor, traits)) return YES;
    if (root && DKSearchColorIsOpaqueLight(root.backgroundColor, traits)) return NO;
    for (UIView *anc = view; anc; anc = anc.superview) {
        if (DKSearchColorIsOpaqueDark(anc.backgroundColor, traits)) return YES;
        if (DKSearchColorIsOpaqueLight(anc.backgroundColor, traits)) return NO;
        if (anc == root) break;
    }
    if (vc) {
        for (NSString *prop in @[ @"searchMiddleViewController", @"searchResultViewController", @"searchSugViewController" ]) {
            UIViewController *child = DKSearchObjProperty(vc, prop);
            if ([child isKindOfClass:UIViewController.class] && child.isViewLoaded) {
                UIView *cv = child.view;
                if (DKSearchColorIsOpaqueDark(cv.backgroundColor, cv.traitCollection)) return YES;
                if (DKSearchColorIsOpaqueLight(cv.backgroundColor, cv.traitCollection)) return NO;
            }
        }
    }
    if (traits && traits.userInterfaceStyle == UIUserInterfaceStyleDark) return YES;
    return DKDouyinInterfaceStyle(view) == UIUserInterfaceStyleDark;
}

static BOOL DKSearchIsDarkAppearance(UIView *view) {
    if (!view) return NO;
    return DKSearchIsDarkAppearanceForVC(DKSearchOwningSearchVC(view), view);
}

// 统一有效深色外观判定：
// • 「跟随系统」：严格以插件全局系统深浅色为准（即使抖音应用内锁定浅色，系统深色时整页搜索界面完整切换为暗色）；
// • 「跟随抖音」：跟随抖音当前搜索宿主/全局深色主题。
static BOOL DKSearchEffectiveDarkForVC(UIViewController *vc, UIView *view) {
    UIView *ref = view ?: vc.viewIfLoaded;
    if (!DKAppearanceFollowsDouyin()) {
        return DKPluginInterfaceStyle(ref) == UIUserInterfaceStyleDark;
    }
    return DKSearchIsDarkAppearanceForVC(vc, ref);
}

#pragma mark - 搜索全界面深色模式完整自适应与无损还原

static NSHashTable<UIView *> *gDKSearchThemedViews = nil;
static NSHashTable<CALayer *> *gDKSearchThemedLayers = nil;
static NSHashTable<UIViewController *> *gDKSearchActiveVCs = nil;
static BOOL gDKSearchThemeMutating = NO;

static char kDKSearchOrigViewBgKey;
static char kDKSearchOrigLayerBgKey;
static char kDKSearchAppliedLayerBgKey;
static char kDKSearchOrigTextColorKey;
static char kDKSearchAppliedTextColorKey;
static char kDKSearchOrigAttrTextKey;
static char kDKSearchAppliedAttrTextKey;
static char kDKSearchOrigYYLayoutKey;
static char kDKSearchAppliedYYLayoutKey;
static char kDKSearchOrigBtnTitleColKey;
static char kDKSearchAppliedBtnTitleColKey;
static char kDKSearchOrigBtnAttrTitleKey;
static char kDKSearchAppliedBtnAttrTitleKey;
static char kDKSearchOrigPlaceholderKey;
static char kDKSearchAppliedPlaceholderKey;
static char kDKSearchOrigKeyboardAppKey;
static char kDKSearchOrigOverrideStyleKey;
static char kDKSearchOrigTintColorKey;
static char kDKSearchOrigIconImageKey;
static char kDKSearchIconMonoCacheKey;
static char kDKSearchOrigLayerGradColorsKey;
static char kDKSearchAppliedLayerGradColorsKey;
static char kDKSearchOrigShapeFillKey;
static char kDKSearchAppliedShapeFillKey;
static char kDKSearchCoalescedPassKey;

static void DKSearchTrackThemedView(UIView *view) {
    if (!view) return;
    if (!gDKSearchThemedViews) gDKSearchThemedViews = [NSHashTable weakObjectsHashTable];
    [gDKSearchThemedViews addObject:view];
}

static void DKSearchTrackThemedLayer(CALayer *layer) {
    if (!layer) return;
    if (!gDKSearchThemedLayers) gDKSearchThemedLayers = [NSHashTable weakObjectsHashTable];
    [gDKSearchThemedLayers addObject:layer];
}

static BOOL DKSearchExtractRGBA(UIColor *color, UITraitCollection *traits,
                                CGFloat *rOut, CGFloat *gOut, CGFloat *bOut, CGFloat *aOut) {
    if (![color isKindOfClass:UIColor.class]) return NO;
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([resolved getRed:&r green:&g blue:&b alpha:&a]) {
        if (rOut) *rOut = r;
        if (gOut) *gOut = g;
        if (bOut) *bOut = b;
        if (aOut) *aOut = a;
        return YES;
    }
    CGFloat w = 0;
    if ([resolved getWhite:&w alpha:&a]) {
        if (rOut) *rOut = w;
        if (gOut) *gOut = w;
        if (bOut) *bOut = w;
        if (aOut) *aOut = a;
        return YES;
    }
    CGColorRef cg = resolved.CGColor;
    if (!cg) return NO;
    size_t n = CGColorGetNumberOfComponents(cg);
    const CGFloat *comp = CGColorGetComponents(cg);
    if (!comp || n < 2) return NO;
    if (n == 2) {
        if (rOut) *rOut = comp[0];
        if (gOut) *gOut = comp[0];
        if (bOut) *bOut = comp[0];
        if (aOut) *aOut = comp[1];
        return YES;
    }
    if (rOut) *rOut = comp[0];
    if (gOut) *gOut = comp[1];
    if (bOut) *bOut = comp[2];
    if (aOut) *aOut = (n >= 4 ? comp[3] : 1.0);
    return YES;
}

static UIColor *DKSearchRemapInkForDark(UIColor *color, UITraitCollection *traits, CGFloat defaultWhiteAlpha) {
    if (!color) return nil;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!DKSearchExtractRGBA(color, traits, &r, &g, &b, &a) || a <= 0.02) return nil;
    CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    CGFloat maxC = MAX(r, MAX(g, b));
    CGFloat minC = MIN(r, MIN(g, b));
    CGFloat sat = (maxC > 0.001) ? ((maxC - minC) / maxC) : 0.0;

    if (lum >= 0.60) return nil;
    // 保留热榜橙金/红粉标签（「热」「独家」「新」、1/2/3 榜首色标）与高亮品牌色
    if (sat >= 0.34 && r > b + 0.14) return nil;
    // 深蓝色链接/置顶词提亮为清透亮蓝
    if (b > r + 0.10 && b >= g && sat >= 0.22) {
        return [UIColor colorWithRed:0.45 green:0.74 blue:1.0 alpha:MAX(a, 0.92)];
    }
    // 搜索双列卡片的标题和作者使用 #161823，亮度很低但相对饱和度约为 0.37。
    if ((sat < 0.32 || maxC - minC < 0.06) && lum < 0.56) {
        CGFloat outAlpha = defaultWhiteAlpha;
        if (a < 0.45 || lum > 0.40) {
            outAlpha = MIN(defaultWhiteAlpha, 0.50);
        } else if (a < 0.76 || lum > 0.22) {
            outAlpha = MIN(MAX(defaultWhiteAlpha, 0.64), 0.72);
        }
        return [UIColor colorWithWhite:1.0 alpha:outAlpha];
    }
    return nil;
}

static NSAttributedString *DKSearchRemapAttributedForDark(NSAttributedString *src, UITraitCollection *traits,
                                                          CGFloat defaultWhiteAlpha, BOOL fillMissingFg) {
    if (![src isKindOfClass:NSAttributedString.class] || src.length == 0) return nil;
    __block NSMutableAttributedString *mut = nil;
    NSString *ctColorKey = (__bridge NSString *)kCTForegroundColorAttributeName;
    UIColor *fallbackWhite = [UIColor colorWithWhite:1.0 alpha:defaultWhiteAlpha];
    [src enumerateAttributesInRange:NSMakeRange(0, src.length) options:0
                         usingBlock:^(NSDictionary<NSAttributedStringKey, id> *attrs, NSRange range, __unused BOOL *stop) {
        UIColor *fg = nil;
        id nsCol = attrs[NSForegroundColorAttributeName];
        if ([nsCol isKindOfClass:UIColor.class]) {
            fg = (UIColor *)nsCol;
        } else {
            id ctCol = attrs[ctColorKey];
            if (ctCol && CFGetTypeID((__bridge CFTypeRef)ctCol) == CGColorGetTypeID()) {
                fg = [UIColor colorWithCGColor:(__bridge CGColorRef)ctCol];
            }
        }
        UIColor *mapped = fg ? DKSearchRemapInkForDark(fg, traits, defaultWhiteAlpha) : nil;
        if (!mapped && !fg && fillMissingFg) {
            mapped = fallbackWhite;
        }
        if (mapped) {
            if (!mut) mut = [src mutableCopy];
            [mut addAttribute:NSForegroundColorAttributeName value:mapped range:range];
            if (attrs[ctColorKey]) {
                [mut addAttribute:ctColorKey value:(__bridge id)mapped.CGColor range:range];
            }
        }
    }];
    return mut ? [mut copy] : nil;
}

static void DKSearchSetTrackedViewBg(UIView *view, UIColor *targetColor) {
    if (!view || !targetColor) return;
    UIColor *applied = objc_getAssociatedObject(view, &kDKSearchAppliedViewBgKey);
    if ([view.backgroundColor isEqual:targetColor]) return;
    if (!objc_getAssociatedObject(view, &kDKSearchOrigViewBgKey)
        || (applied && view.backgroundColor && ![view.backgroundColor isEqual:applied])) {
        objc_setAssociatedObject(view, &kDKSearchOrigViewBgKey, view.backgroundColor ?: NSNull.null,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(view, &kDKSearchAppliedViewBgKey, targetColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKSearchTrackThemedView(view);
    BOOL wasLight = DKSearchColorIsOpaqueLight(view.backgroundColor, view.traitCollection);
    view.backgroundColor = targetColor;
    if (wasLight) [view.layer removeAnimationForKey:@"backgroundColor"];
}

static void DKSearchSetTrackedLayerBg(CALayer *layer, UIColor *targetColor) {
    if (!layer || !targetColor) return;
    UIColor *cur = layer.backgroundColor ? [UIColor colorWithCGColor:layer.backgroundColor] : nil;
    UIColor *applied = objc_getAssociatedObject(layer, &kDKSearchAppliedLayerBgKey);
    if (applied && cur && [cur isEqual:targetColor]) return;
    if (!objc_getAssociatedObject(layer, &kDKSearchOrigLayerBgKey)
        || (applied && cur && ![cur isEqual:applied])) {
        objc_setAssociatedObject(layer, &kDKSearchOrigLayerBgKey, cur ?: NSNull.null,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(layer, &kDKSearchAppliedLayerBgKey, targetColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKSearchTrackThemedLayer(layer);
    layer.backgroundColor = targetColor.CGColor;
}

static BOOL DKSearchImageIsDarkMonochromeIcon(UIImage *img) {
    if (!img || !img.CGImage) return NO;
    NSNumber *cached = objc_getAssociatedObject(img, &kDKSearchIconMonoCacheKey);
    if (cached) return cached.boolValue;
    CGImageRef cg = img.CGImage;
    size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
    if (w == 0 || h == 0 || w > 144 || h > 144) {
        objc_setAssociatedObject(img, &kDKSearchIconMonoCacheKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return NO;
    }
    const size_t sw = 16, sh = 16;
    uint8_t buf[sw * sh * 4];
    memset(buf, 0, sizeof(buf));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, sw, sh, 8, sw * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return NO;
    CGContextDrawImage(ctx, CGRectMake(0, 0, sw, sh), cg);
    CGContextRelease(ctx);

    NSUInteger count = 0, opaqueBg = 0;
    CGFloat lumSum = 0.0, maxChroma = 0.0;
    for (size_t i = 0; i < sw * sh; i++) {
        uint8_t a = buf[i * 4 + 3];
        if (a >= 245) opaqueBg++;
        if (a < 26) continue;
        CGFloat af = (CGFloat)a / 255.0;
        CGFloat r = MIN(1.0, ((CGFloat)buf[i * 4 + 0] / 255.0) / af);
        CGFloat g = MIN(1.0, ((CGFloat)buf[i * 4 + 1] / 255.0) / af);
        CGFloat b = MIN(1.0, ((CGFloat)buf[i * 4 + 2] / 255.0) / af);
        CGFloat chroma = MAX(r, MAX(g, b)) - MIN(r, MIN(g, b));
        if (chroma > maxChroma) maxChroma = chroma;
        lumSum += 0.2126 * r + 0.7152 * g + 0.0722 * b;
        count++;
    }
    // 排除满幅不透明实心缩略图及金银铜/红色热榜徽标（maxChroma >= 0.20）
    BOOL isDarkMono = (count >= 3) && (opaqueBg < sw * sh * 0.82)
        && ((lumSum / (CGFloat)count) < 0.48) && (maxChroma < 0.20);
    objc_setAssociatedObject(img, &kDKSearchIconMonoCacheKey, @(isDarkMono), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return isDarkMono;
}

static void DKSearchApplyDarkToIconView(UIImageView *iv, CGFloat whiteAlpha) {
    if (!iv || iv.isHidden || !iv.image) return;
    CGRect b = iv.bounds;
    if (CGRectGetWidth(b) > 34.0 || CGRectGetHeight(b) > 34.0) return;
    if (iv.clipsToBounds && iv.layer.cornerRadius >= 8.0 && CGRectGetWidth(b) >= 16.0) return;
    NSString *cls = NSStringFromClass(iv.class);
    if ([cls containsString:@"Avatar"] || [cls containsString:@"Cover"]) return;

    UIImage *img = iv.image;
    UIColor *targetTint = [UIColor colorWithWhite:1.0 alpha:whiteAlpha];
    if (img.renderingMode == UIImageRenderingModeAlwaysTemplate) {
        if (!iv.tintColor || DKSearchRemapInkForDark(iv.tintColor, iv.traitCollection, whiteAlpha) != nil) {
            if (!objc_getAssociatedObject(iv, &kDKSearchOrigTintColorKey)) {
                objc_setAssociatedObject(iv, &kDKSearchOrigTintColorKey, iv.tintColor ?: NSNull.null,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            DKSearchTrackThemedView(iv);
            iv.tintColor = targetTint;
        }
        return;
    }
    if (!DKSearchImageIsDarkMonochromeIcon(img)) return;
    if (!objc_getAssociatedObject(iv, &kDKSearchOrigIconImageKey)) {
        objc_setAssociatedObject(iv, &kDKSearchOrigIconImageKey, img, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!objc_getAssociatedObject(iv, &kDKSearchOrigTintColorKey)) {
        objc_setAssociatedObject(iv, &kDKSearchOrigTintColorKey, iv.tintColor ?: NSNull.null,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    DKSearchTrackThemedView(iv);
    iv.image = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    iv.tintColor = targetTint;
}

static void DKSearchApplyDarkToLabel(UILabel *label, CGFloat defaultWhiteAlpha) {
    if (!label || gDKSearchThemeMutating) return;
    UITraitCollection *traits = label.traitCollection;
    NSAttributedString *attr = label.attributedText;
    NSAttributedString *appliedAttr = objc_getAssociatedObject(label, &kDKSearchAppliedAttrTextKey);
    if (attr.length > 0 && (!appliedAttr || ![attr isEqualToAttributedString:appliedAttr])) {
        NSAttributedString *mapped = DKSearchRemapAttributedForDark(attr, traits, defaultWhiteAlpha, NO);
        if (mapped) {
            if (!objc_getAssociatedObject(label, &kDKSearchOrigAttrTextKey) || appliedAttr) {
                objc_setAssociatedObject(label, &kDKSearchOrigAttrTextKey, [attr copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            objc_setAssociatedObject(label, &kDKSearchAppliedAttrTextKey, mapped, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            DKSearchTrackThemedView(label);
            gDKSearchThemeMutating = YES;
            label.attributedText = mapped;
            gDKSearchThemeMutating = NO;
            return;
        }
    }
    UIColor *tc = label.textColor;
    UIColor *appliedCol = objc_getAssociatedObject(label, &kDKSearchAppliedTextColorKey);
    if (!appliedCol || (tc && ![tc isEqual:appliedCol])) {
        UIColor *mapped = DKSearchRemapInkForDark(tc, traits, defaultWhiteAlpha);
        if (mapped) {
            if (!objc_getAssociatedObject(label, &kDKSearchOrigTextColorKey) || appliedCol) {
                objc_setAssociatedObject(label, &kDKSearchOrigTextColorKey, tc ?: NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            objc_setAssociatedObject(label, &kDKSearchAppliedTextColorKey, mapped, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            DKSearchTrackThemedView(label);
            gDKSearchThemeMutating = YES;
            label.textColor = mapped;
            gDKSearchThemeMutating = NO;
        }
    }
}

static void DKSearchApplyDarkToYYOrCustomLabel(UIView *view, CGFloat defaultWhiteAlpha) {
    if (!view || gDKSearchThemeMutating) return;
    static Class sYYLayoutCls = Nil;
    static SEL sGetLayoutSel = NULL, sSetLayoutSel = NULL, sFactorySel = NULL;
    static SEL sGetAttrSel = NULL, sSetAttrSel = NULL, sGetColSel = NULL, sSetColSel = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sYYLayoutCls = NSClassFromString(@"YYTextLayout");
        sGetLayoutSel = NSSelectorFromString(@"textLayout");
        sSetLayoutSel = NSSelectorFromString(@"setTextLayout:");
        sFactorySel = NSSelectorFromString(@"layoutWithContainer:text:");
        sGetAttrSel = NSSelectorFromString(@"attributedText");
        sSetAttrSel = NSSelectorFromString(@"setAttributedText:");
        sGetColSel = NSSelectorFromString(@"textColor");
        sSetColSel = NSSelectorFromString(@"setTextColor:");
    });

    if ([view respondsToSelector:sGetLayoutSel] && [view respondsToSelector:sSetLayoutSel]) {
        id layout = ((id (*)(id, SEL))objc_msgSend)(view, sGetLayoutSel);
        if (layout && layout != objc_getAssociatedObject(view, &kDKSearchAppliedYYLayoutKey)) {
            @try {
                id srcText = [layout valueForKey:@"text"];
                id container = [layout valueForKey:@"container"];
                if ([srcText isKindOfClass:NSAttributedString.class] && container
                    && sYYLayoutCls && [sYYLayoutCls respondsToSelector:sFactorySel]) {
                    NSAttributedString *mapped = DKSearchRemapAttributedForDark((NSAttributedString *)srcText, view.traitCollection, defaultWhiteAlpha, NO);
                    if (mapped) {
                        id newLayout = ((id (*)(id, SEL, id, id))objc_msgSend)(sYYLayoutCls, sFactorySel, container, mapped);
                        if (newLayout) {
                            objc_setAssociatedObject(view, &kDKSearchOrigYYLayoutKey, layout, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            objc_setAssociatedObject(view, &kDKSearchAppliedYYLayoutKey, newLayout, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            DKSearchTrackThemedView(view);
                            gDKSearchThemeMutating = YES;
                            ((void (*)(id, SEL, id))objc_msgSend)(view, sSetLayoutSel, newLayout);
                            gDKSearchThemeMutating = NO;
                            return;
                        }
                    }
                }
            } @catch (__unused NSException *e) {
                gDKSearchThemeMutating = NO;
            }
        }
    }
    if ([view respondsToSelector:sGetAttrSel] && [view respondsToSelector:sSetAttrSel]) {
        id rawAttr = ((id (*)(id, SEL))objc_msgSend)(view, sGetAttrSel);
        id appliedAttr = objc_getAssociatedObject(view, &kDKSearchAppliedAttrTextKey);
        if ([rawAttr isKindOfClass:NSAttributedString.class] && [(NSAttributedString *)rawAttr length] > 0
            && (!appliedAttr || ![rawAttr isEqual:appliedAttr])) {
            NSAttributedString *mapped = DKSearchRemapAttributedForDark((NSAttributedString *)rawAttr, view.traitCollection, defaultWhiteAlpha, NO);
            if (mapped) {
                objc_setAssociatedObject(view, &kDKSearchOrigAttrTextKey, [(NSAttributedString *)rawAttr copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(view, &kDKSearchAppliedAttrTextKey, mapped, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKSearchTrackThemedView(view);
                gDKSearchThemeMutating = YES;
                ((void (*)(id, SEL, id))objc_msgSend)(view, sSetAttrSel, mapped);
                gDKSearchThemeMutating = NO;
                return;
            }
        }
    }
    if ([view respondsToSelector:sGetColSel] && [view respondsToSelector:sSetColSel]) {
        id rawCol = ((id (*)(id, SEL))objc_msgSend)(view, sGetColSel);
        id appliedCol = objc_getAssociatedObject(view, &kDKSearchAppliedTextColorKey);
        if ([rawCol isKindOfClass:UIColor.class] && (!appliedCol || ![rawCol isEqual:appliedCol])) {
            UIColor *mapped = DKSearchRemapInkForDark((UIColor *)rawCol, view.traitCollection, defaultWhiteAlpha);
            if (mapped) {
                objc_setAssociatedObject(view, &kDKSearchOrigTextColorKey, rawCol, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(view, &kDKSearchAppliedTextColorKey, mapped, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKSearchTrackThemedView(view);
                gDKSearchThemeMutating = YES;
                ((void (*)(id, SEL, id))objc_msgSend)(view, sSetColSel, mapped);
                gDKSearchThemeMutating = NO;
            }
        }
    }
}

static void DKSearchApplyDarkToButton(UIButton *btn, CGFloat defaultWhiteAlpha) {
    if (!btn || gDKSearchThemeMutating) return;
    UITraitCollection *traits = btn.traitCollection;
    NSAttributedString *attr = [btn attributedTitleForState:UIControlStateNormal];
    NSAttributedString *appliedAttr = objc_getAssociatedObject(btn, &kDKSearchAppliedBtnAttrTitleKey);
    if (attr.length > 0 && (!appliedAttr || ![attr isEqualToAttributedString:appliedAttr])) {
        NSAttributedString *mapped = DKSearchRemapAttributedForDark(attr, traits, defaultWhiteAlpha, NO);
        if (mapped) {
            objc_setAssociatedObject(btn, &kDKSearchOrigBtnAttrTitleKey, [attr copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(btn, &kDKSearchAppliedBtnAttrTitleKey, mapped, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            DKSearchTrackThemedView(btn);
            gDKSearchThemeMutating = YES;
            [btn setAttributedTitle:mapped forState:UIControlStateNormal];
            gDKSearchThemeMutating = NO;
        }
    }
    UIColor *tc = [btn titleColorForState:UIControlStateNormal];
    UIColor *appliedCol = objc_getAssociatedObject(btn, &kDKSearchAppliedBtnTitleColKey);
    if (tc && (!appliedCol || ![tc isEqual:appliedCol])) {
        UIColor *mapped = DKSearchRemapInkForDark(tc, traits, defaultWhiteAlpha);
        if (mapped) {
            objc_setAssociatedObject(btn, &kDKSearchOrigBtnTitleColKey, tc, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(btn, &kDKSearchAppliedBtnTitleColKey, mapped, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            DKSearchTrackThemedView(btn);
            gDKSearchThemeMutating = YES;
            [btn setTitleColor:mapped forState:UIControlStateNormal];
            gDKSearchThemeMutating = NO;
        }
    }
    if (btn.titleLabel) {
        DKSearchApplyDarkToLabel(btn.titleLabel, defaultWhiteAlpha);
    }
    if (btn.imageView) {
        DKSearchApplyDarkToIconView(btn.imageView, 0.86);
    }
}

static UIColor *DKSearchDarkReplacementForSurfaceColor(UIColor *bg, UITraitCollection *traits,
                                                       CGRect bounds, CGFloat cornerRadius,
                                                       CGFloat pageWidth, BOOL isScrollOrRoot) {
    if (!bg) return nil;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!DKSearchExtractRGBA(bg, traits, &r, &g, &b, &a) || a < 0.04) return nil;
    CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    CGFloat maxC = MAX(r, MAX(g, b)), minC = MIN(r, MIN(g, b));
    CGFloat sat = (maxC > 0.001) ? ((maxC - minC) / maxC) : 0.0;
    CGFloat w = CGRectGetWidth(bounds), h = CGRectGetHeight(bounds);

    // 1. 细分割线（水平横线或搜索按钮前的竖向短分隔线）
    if ((h > 0.0 && h <= 1.8 && w >= 24.0) || (w > 0.0 && w <= 1.8 && h >= 10.0 && h <= 36.0)) {
        if (sat < 0.20 && (lum > 0.55 || a < 0.35)) {
            return [UIColor colorWithWhite:1.0 alpha:0.09];
        }
    }

    // 保留高饱和度功能标签色块（红底「热」「独家」、橙金银铜 1/2/3 角标、蓝色按钮等）
    if (sat >= 0.24) return nil;

    // 2. 圆角浅色热榜条目条、置顶蓝灰条、历史搜索胶囊块（cornerRadius >= 3.5）
    if (cornerRadius >= 3.5 && w >= 24.0 && h >= 18.0 && h <= 220.0 && (pageWidth <= 0.0 || w < pageWidth * 0.965)) {
        if (a >= 0.45 && lum >= 0.74) {
            if (b > r + 0.016 && b >= g) {
                return [UIColor colorWithRed:0.29 green:0.60 blue:1.0 alpha:0.12];
            }
            return [UIColor colorWithWhite:1.0 alpha:0.065];
        }
        if (a >= 0.03 && a < 0.25 && lum < 0.35) {
            return [UIColor colorWithWhite:1.0 alpha:0.07];
        }
    }

    // 3. 页面底板、滚动容器、Cell 底板与全宽白色区块背景
    BOOL fullWidth = isScrollOrRoot || (pageWidth > 0.0 && w >= pageWidth * 0.90) || (w >= 300.0 && cornerRadius < 3.5);
    if (fullWidth && a >= 0.80 && lum > 0.62) {
        return DKSearchUnifiedDarkColor();
    }
    return nil;
}

static void DKSearchSyncTextFieldAppearance(UITextField *tf, BOOL dark) {
    if (!tf) return;
    if (dark) {
        if (!objc_getAssociatedObject(tf, &kDKSearchOrigKeyboardAppKey)) {
            objc_setAssociatedObject(tf, &kDKSearchOrigKeyboardAppKey, @(tf.keyboardAppearance),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!objc_getAssociatedObject(tf, &kDKSearchOrigOverrideStyleKey)) {
            objc_setAssociatedObject(tf, &kDKSearchOrigOverrideStyleKey, @(tf.overrideUserInterfaceStyle),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!objc_getAssociatedObject(tf, &kDKSearchOrigTintColorKey)) {
            objc_setAssociatedObject(tf, &kDKSearchOrigTintColorKey, tf.tintColor ?: NSNull.null,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        DKSearchTrackThemedView(tf);
        if (tf.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) {
            tf.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        }
        if (tf.keyboardAppearance != UIKeyboardAppearanceDark) {
            tf.keyboardAppearance = UIKeyboardAppearanceDark;
            if (tf.isFirstResponder) [tf reloadInputViews];
        }
        UIColor *wantText = [UIColor colorWithWhite:1.0 alpha:0.94];
        if (![tf.textColor isEqual:wantText]) {
            if (!objc_getAssociatedObject(tf, &kDKSearchOrigTextColorKey)) {
                objc_setAssociatedObject(tf, &kDKSearchOrigTextColorKey, tf.textColor ?: NSNull.null,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            objc_setAssociatedObject(tf, &kDKSearchAppliedTextColorKey, wantText, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            tf.textColor = wantText;
        }
        tf.tintColor = [UIColor colorWithRed:1.0 green:0.22 blue:0.38 alpha:0.95];

        NSString *rawPh = tf.attributedPlaceholder.string ?: tf.placeholder;
        NSAttributedString *appliedPh = objc_getAssociatedObject(tf, &kDKSearchAppliedPlaceholderKey);
        if (rawPh.length > 0 && (!appliedPh || ![appliedPh.string isEqualToString:rawPh]
            || ![tf.attributedPlaceholder isEqualToAttributedString:appliedPh])) {
            if (!objc_getAssociatedObject(tf, &kDKSearchOrigPlaceholderKey) && tf.attributedPlaceholder) {
                objc_setAssociatedObject(tf, &kDKSearchOrigPlaceholderKey, [tf.attributedPlaceholder copy],
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            UIFont *phFont = tf.font ?: [UIFont systemFontOfSize:15.0];
            NSAttributedString *darkPh = [[NSAttributedString alloc] initWithString:rawPh attributes:@{
                NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.44],
                NSFontAttributeName: phFont,
            }];
            objc_setAssociatedObject(tf, &kDKSearchAppliedPlaceholderKey, darkPh, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            tf.attributedPlaceholder = darkPh;
        }
    }
}

// 41.6 顶部 150pt 皮肤、筛选栏和结果列表各有独立背景。全屏浮层内部还会异步绘制渐变。
static void DKSearchSyncSkin(UIView *host, BOOL dark) {
    if (dark && (DKSearchColorIsOpaqueLight(host.backgroundColor, host.traitCollection) ||
                 DKSearchColorIsOpaqueDark(host.backgroundColor, host.traitCollection)))
        DKSearchSetTrackedViewBg(host, DKSearchUnifiedDarkColor());
    for (UIView *part in host.subviews) {
        NSString *cls = NSStringFromClass(part.class);
        if ([cls isEqualToString:@"AWESearchBackgroundImageView"] ||
            [cls isEqualToString:@"AWESearchFloatingBackgroundImageView"] ||
            [cls isEqualToString:@"AWESearchFloatingBackgroundColorView"] ||
            [cls isEqualToString:@"AWESearchBackgroundGradientView"]) {
            DKAdjustPresentationAlphaForOwner(part, @"search.result.skin", dark ? 0.0 : 1.0);
            if (dark) DKSearchTrackThemedView(part);
        } else if (dark && [cls isEqualToString:@"AWESearchBackgroundColorView"]) {
            DKSearchSetTrackedViewBg(part, DKSearchUnifiedDarkColor());
        }
    }
}

// 41.6 搜索结果卡片容器（AWESearchCachalotGeneralCardContainerView）通过 UIImageView
// qualityStyleBackgroundView 绘制纯白圆角底图；暗色下压隐该浅色底图并统一卡片底板，浅色无损还原。
static void DKSearchSyncCachalotCardContainer(UIView *card, BOOL dark) {
    if (!card) return;
    UIView *qbg = DKSearchObjProperty(card, @"qualityStyleBackgroundView");
    if ([qbg isKindOfClass:UIView.class]) {
        DKAdjustPresentationAlphaForOwner(qbg, @"search.result.skin", dark ? 0.0 : 1.0);
        if (dark) DKSearchTrackThemedView(qbg);
    }
    if (!dark) return;
    UIColor *unified = DKSearchUnifiedDarkColor();
    UIView *aiBg = DKSearchObjProperty(card, @"aiCardBGView");
    if ([aiBg isKindOfClass:UIView.class] && aiBg.backgroundColor &&
        (DKSearchColorIsOpaqueLight(aiBg.backgroundColor, aiBg.traitCollection) ||
         DKSearchColorIsOpaqueDark(aiBg.backgroundColor, aiBg.traitCollection))) {
        DKSearchSetTrackedViewBg(aiBg, unified);
    }
    UIView *cardView = DKSearchObjProperty(card, @"cardView");
    if ([cardView isKindOfClass:UIView.class] && cardView.backgroundColor &&
        DKSearchColorIsOpaqueLight(cardView.backgroundColor, cardView.traitCollection)) {
        DKSearchSetTrackedViewBg(cardView, unified);
    }
}

static void DKSearchApplyDarkSubtree(UIView *node, UIColor *unifiedDark, CGFloat pageWidth,
                                     BOOL insideSearchBar, NSUInteger depth) {
    if (!node || depth > 15) return;
    if ([node isKindOfClass:DKGlassFlexView.class]) return;

    // 跳过内嵌视频播放器画布，绝不污染视频渲染表面
    UIResponder *nextResp = node.nextResponder;
    if ([nextResp isKindOfClass:UIViewController.class]) {
        NSString *vcCls = NSStringFromClass(nextResp.class);
        if ([vcCls containsString:@"PlayerViewController"] || [vcCls containsString:@"PlayVideoViewController"]) {
            return;
        }
    }

    NSString *cls = NSStringFromClass(node.class);
    BOOL isSearchBarNode = insideSearchBar || [cls containsString:@"SearchBar"];
    // 搜索页内嵌 Lynx 动态卡片（热点讨论、相关热点、社会榜等）交由暗色 Lynx 引擎处理背景与位图字形反色。
    if ([cls containsString:@"LynxView"]) {
        DKSideBarMallDarkThemeSyncSearchLynxView(node);
        return;
    }
    if ([cls isEqualToString:@"AWESearchBackgroundView"] ||
        [cls isEqualToString:@"AWESearchFloatingBackgroundView"]) {
        DKSearchSyncSkin(node, YES);
        return;
    }
    if ([cls isEqualToString:@"AWESearchCachalotGeneralCardContainerView"]) {
        DKSearchSyncCachalotCardContainer(node, YES);
    }

    if ([node isKindOfClass:UITextField.class]) {
        DKSearchSyncTextFieldAppearance((UITextField *)node, YES);
        for (UIView *sub in node.subviews) {
            DKSearchApplyDarkSubtree(sub, unifiedDark, pageWidth, YES, depth + 1);
        }
        return;
    }

    if ([node isKindOfClass:UIButton.class]) {
        DKSearchApplyDarkToButton((UIButton *)node, isSearchBarNode ? 0.92 : 0.86);
    } else if ([node isKindOfClass:UILabel.class]) {
        DKSearchApplyDarkToLabel((UILabel *)node, isSearchBarNode ? 0.88 : 0.90);
    } else if ([node isKindOfClass:UIImageView.class]) {
        DKSearchApplyDarkToIconView((UIImageView *)node, isSearchBarNode ? 0.86 : 0.78);
        return;
    } else {
        if ([cls containsString:@"YYLabel"] || [cls containsString:@"RichLabel"] || [cls containsString:@"AttributedLabel"]) {
            DKSearchApplyDarkToYYOrCustomLabel(node, 0.90);
        }
    }

    BOOL isScrollOrCell = [node isKindOfClass:UIScrollView.class]
        || [node isKindOfClass:UITableViewCell.class]
        || [node isKindOfClass:UICollectionViewCell.class];
    if ([node isKindOfClass:UIScrollView.class]) {
        UIScrollView *sv = (UIScrollView *)node;
        if (sv.indicatorStyle != UIScrollViewIndicatorStyleWhite) {
            sv.indicatorStyle = UIScrollViewIndicatorStyleWhite;
        }
    }

    if (!isSearchBarNode) {
        UIColor *viewBg = node.backgroundColor;
        if (viewBg) {
            if (DKSearchColorIsOpaqueDark(viewBg, node.traitCollection)
                && (node.layer.cornerRadius < 4.0
                    || (node.layer.cornerRadius <= 16.0 && CGRectGetHeight(node.bounds) >= 60.0))
                && (pageWidth <= 0.0 || CGRectGetWidth(node.bounds) >= pageWidth * 0.90)) {
                if (![viewBg isEqual:unifiedDark]) DKSearchSetTrackedViewBg(node, unifiedDark);
            } else {
                UIColor *mappedBg = DKSearchDarkReplacementForSurfaceColor(
                    viewBg, node.traitCollection, node.bounds, node.layer.cornerRadius, pageWidth, isScrollOrCell);
                if (mappedBg) {
                    DKSearchSetTrackedViewBg(node, mappedBg);
                }
            }
        } else if (isScrollOrCell && CGRectGetWidth(node.bounds) >= pageWidth * 0.90 && CGRectGetHeight(node.bounds) >= 180.0) {
            if ([node isKindOfClass:UICollectionView.class] || [node isKindOfClass:UITableView.class]) {
                DKSearchSetTrackedViewBg(node, unifiedDark);
            }
        }

        // 处理 AWEGradientView 圆角渐变与纯 CALayer / CAShapeLayer 子层（置顶浅蓝渐变条、TOP 1/2/3 浅色热榜渐变条与顶栏白色渐变）
        void (^adaptShapeOrGradLayer)(CALayer *, CGFloat) = ^(CALayer *targetLayer, CGFloat effCornerRadius) {
            if (!targetLayer || targetLayer.isHidden) return;
            if ([targetLayer isKindOfClass:CAGradientLayer.class]) {
                CAGradientLayer *grad = (CAGradientLayer *)targetLayer;
                NSArray *colors = grad.colors;
                NSArray *appliedGrad = objc_getAssociatedObject(grad, &kDKSearchAppliedLayerGradColorsKey);
                if (colors.count >= 1 && (!appliedGrad || ![colors isEqualToArray:appliedGrad])) {
                    CGFloat maxSat = 0.0, lumSum = 0.0, maxLum = 0.0;
                    BOOL bluish = NO;
                    NSUInteger validStops = 0;
                    for (id item in colors) {
                        if (CFGetTypeID((__bridge CFTypeRef)item) != CGColorGetTypeID()) continue;
                        UIColor *stopCol = [UIColor colorWithCGColor:(__bridge CGColorRef)item];
                        CGFloat sr = 0, sg = 0, sb = 0, sa = 0;
                        if (!DKSearchExtractRGBA(stopCol, node.traitCollection, &sr, &sg, &sb, &sa)) continue;
                        if (sa < 0.04) continue;
                        CGFloat sMax = MAX(sr, MAX(sg, sb)), sMin = MIN(sr, MIN(sg, sb));
                        CGFloat sSat = (sMax > 0.001) ? ((sMax - sMin) / sMax) : 0.0;
                        CGFloat sLum = 0.2126 * sr + 0.7152 * sg + 0.0722 * sb;
                        if (sSat > maxSat) maxSat = sSat;
                        if (sLum > maxLum) maxLum = sLum;
                        if (sb > sr + 0.018 && sb >= sg) bluish = YES;
                        lumSum += sLum;
                        validStops++;
                    }
                    CGFloat lw = CGRectGetWidth(grad.bounds), lh = CGRectGetHeight(grad.bounds);
                    CGFloat avgLum = validStops > 0 ? (lumSum / (CGFloat)validStops) : 0.0;
                    BOOL fullW = (pageWidth > 0.0 && lw >= pageWidth * 0.88) || (lw >= 300.0 && effCornerRadius < 3.5);
                    BOOL isCardPill = (effCornerRadius >= 3.5 && lw >= 40.0 && lh >= 18.0 && lh <= 240.0);
                    if (validStops > 0 && maxSat < 0.26 && ((fullW && maxLum > 0.68) || (isCardPill && avgLum >= 0.72))) {
                        NSMutableArray *darkStops = [NSMutableArray arrayWithCapacity:colors.count];
                        NSUInteger idx = 0;
                        for (id item in colors) {
                            UIColor *stopCol = (CFGetTypeID((__bridge CFTypeRef)item) == CGColorGetTypeID())
                                ? [UIColor colorWithCGColor:(__bridge CGColorRef)item] : UIColor.whiteColor;
                            CGFloat sr = 0, sg = 0, sb = 0, sa = 1.0;
                            DKSearchExtractRGBA(stopCol, node.traitCollection, &sr, &sg, &sb, &sa);
                            UIColor *outStop = nil;
                            if (fullW && !isCardPill) {
                                outStop = [unifiedDark colorWithAlphaComponent:sa];
                            } else if (bluish) {
                                CGFloat baseA = (idx == 0) ? 0.14 : 0.07;
                                outStop = [UIColor colorWithRed:0.29 green:0.60 blue:1.0 alpha:baseA * MIN(1.0, MAX(0.35, sa))];
                            } else {
                                CGFloat baseA = (idx == 0) ? 0.075 : 0.04;
                                outStop = [UIColor colorWithWhite:1.0 alpha:baseA * MIN(1.0, MAX(0.35, sa))];
                            }
                            [darkStops addObject:(__bridge id)outStop.CGColor];
                            idx++;
                        }
                        if (!objc_getAssociatedObject(grad, &kDKSearchOrigLayerGradColorsKey) || appliedGrad) {
                            objc_setAssociatedObject(grad, &kDKSearchOrigLayerGradColorsKey, [colors copy],
                                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        }
                        NSArray *immutStops = [darkStops copy];
                        objc_setAssociatedObject(grad, &kDKSearchAppliedLayerGradColorsKey, immutStops,
                                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        DKSearchTrackThemedLayer(grad);
                        grad.colors = immutStops;
                        if (fullW && !isCardPill) [grad removeAnimationForKey:@"colors"];
                    }
                }
            } else if ([targetLayer isKindOfClass:CAShapeLayer.class]) {
                CAShapeLayer *shape = (CAShapeLayer *)targetLayer;
                if (shape.fillColor) {
                    UIColor *fCol = [UIColor colorWithCGColor:shape.fillColor];
                    UIColor *appliedFill = objc_getAssociatedObject(shape, &kDKSearchAppliedShapeFillKey);
                    if (!appliedFill || ![fCol isEqual:appliedFill]) {
                        UIColor *mappedFill = DKSearchDarkReplacementForSurfaceColor(
                            fCol, node.traitCollection, shape.bounds, MAX(effCornerRadius, 4.0), pageWidth, NO);
                        if (mappedFill) {
                            if (!objc_getAssociatedObject(shape, &kDKSearchOrigShapeFillKey) || appliedFill) {
                                objc_setAssociatedObject(shape, &kDKSearchOrigShapeFillKey, fCol,
                                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            }
                            objc_setAssociatedObject(shape, &kDKSearchAppliedShapeFillKey, mappedFill,
                                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            DKSearchTrackThemedLayer(shape);
                            shape.fillColor = mappedFill.CGColor;
                        }
                    }
                }
            }
        };

        if (![node isKindOfClass:UIControl.class] && ![node isKindOfClass:UIVisualEffectView.class]) {
            if ([node.layer isKindOfClass:CAGradientLayer.class] || [node.layer isKindOfClass:CAShapeLayer.class]) {
                adaptShapeOrGradLayer(node.layer, node.layer.cornerRadius);
            }
            if (node.layer.sublayers.count > 0 && node.layer.sublayers.count <= 24) {
                for (CALayer *subLayer in node.layer.sublayers) {
                    if (subLayer.delegate != nil || subLayer.isHidden) continue;
                    CGFloat effRadius = MAX(subLayer.cornerRadius, node.layer.cornerRadius);
                    if (subLayer.backgroundColor) {
                        UIColor *lCol = [UIColor colorWithCGColor:subLayer.backgroundColor];
                        UIColor *mappedL = DKSearchDarkReplacementForSurfaceColor(
                            lCol, node.traitCollection, subLayer.bounds, effRadius, pageWidth, NO);
                        if (mappedL) {
                            DKSearchSetTrackedLayerBg(subLayer, mappedL);
                        }
                    }
                    if ([subLayer isKindOfClass:CAGradientLayer.class] || [subLayer isKindOfClass:CAShapeLayer.class]) {
                        adaptShapeOrGradLayer(subLayer, effRadius);
                    }
                }
            }
        }
    } else if (DKSearchCurrentGlassMode() == 0 && node.layer.cornerRadius >= 6.0 && CGRectGetWidth(node.bounds) >= 140.0) {
        // 未启用液态玻璃搜索框时，原生灰白胶囊壳同样适配为通透深灰胶囊
        UIColor *mappedCap = DKSearchDarkReplacementForSurfaceColor(
            node.backgroundColor, node.traitCollection, node.bounds, node.layer.cornerRadius, pageWidth, NO);
        if (mappedCap) {
            DKSearchSetTrackedViewBg(node, [UIColor colorWithWhite:1.0 alpha:0.10]);
        }
    }

    for (UIView *sub in node.subviews) {
        DKSearchApplyDarkSubtree(sub, unifiedDark, pageWidth, isSearchBarNode, depth + 1);
    }
}

static void DKSearchRestoreThemedArtifacts(void) {
    gDKSearchThemeMutating = YES;
    for (UIView *v in gDKSearchThemedViews.allObjects) {
        if (!v) continue;
        DKAdjustPresentationAlphaForOwner(v, @"search.result.skin", 1.0);
        id origBg = objc_getAssociatedObject(v, &kDKSearchOrigViewBgKey);
        if (origBg) {
            v.backgroundColor = (origBg == NSNull.null) ? nil : (UIColor *)origBg;
            objc_setAssociatedObject(v, &kDKSearchOrigViewBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(v, &kDKSearchAppliedViewBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id origLayout = objc_getAssociatedObject(v, &kDKSearchOrigYYLayoutKey);
        if (origLayout) {
            SEL setLayoutSel = NSSelectorFromString(@"setTextLayout:");
            if ([v respondsToSelector:setLayoutSel]) {
                ((void (*)(id, SEL, id))objc_msgSend)(v, setLayoutSel, origLayout);
            }
            objc_setAssociatedObject(v, &kDKSearchOrigYYLayoutKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(v, &kDKSearchAppliedYYLayoutKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id origAttr = objc_getAssociatedObject(v, &kDKSearchOrigAttrTextKey);
        if (origAttr) {
            SEL setAttrSel = NSSelectorFromString(@"setAttributedText:");
            // 复用后的卡片已经显示另一条内容，切回浅色不能写回上一条标题。
            if ([origAttr isKindOfClass:NSAttributedString.class] && [v respondsToSelector:setAttrSel]
                && (![v isKindOfClass:UILabel.class] || [[(UILabel *)v text] isEqualToString:[origAttr string]])) {
                ((void (*)(id, SEL, id))objc_msgSend)(v, setAttrSel, origAttr);
            }
            objc_setAssociatedObject(v, &kDKSearchOrigAttrTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(v, &kDKSearchAppliedAttrTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id origCol = objc_getAssociatedObject(v, &kDKSearchOrigTextColorKey);
        if (origCol) {
            SEL setColSel = NSSelectorFromString(@"setTextColor:");
            if ([v respondsToSelector:setColSel]) {
                ((void (*)(id, SEL, id))objc_msgSend)(v, setColSel, (origCol == NSNull.null) ? nil : origCol);
            }
            objc_setAssociatedObject(v, &kDKSearchOrigTextColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(v, &kDKSearchAppliedTextColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if ([v isKindOfClass:UIButton.class]) {
            UIButton *btn = (UIButton *)v;
            id origBtnAttr = objc_getAssociatedObject(btn, &kDKSearchOrigBtnAttrTitleKey);
            if ([origBtnAttr isKindOfClass:NSAttributedString.class]) {
                [btn setAttributedTitle:origBtnAttr forState:UIControlStateNormal];
            }
            id origBtnCol = objc_getAssociatedObject(btn, &kDKSearchOrigBtnTitleColKey);
            if ([origBtnCol isKindOfClass:UIColor.class]) {
                [btn setTitleColor:origBtnCol forState:UIControlStateNormal];
            }
            objc_setAssociatedObject(btn, &kDKSearchOrigBtnAttrTitleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(btn, &kDKSearchAppliedBtnAttrTitleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(btn, &kDKSearchOrigBtnTitleColKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(btn, &kDKSearchAppliedBtnTitleColKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if ([v isKindOfClass:UIImageView.class]) {
            UIImageView *iv = (UIImageView *)v;
            id origImg = objc_getAssociatedObject(iv, &kDKSearchOrigIconImageKey);
            if ([origImg isKindOfClass:UIImage.class]) iv.image = (UIImage *)origImg;
            id origTint = objc_getAssociatedObject(iv, &kDKSearchOrigTintColorKey);
            if (origTint) iv.tintColor = (origTint == NSNull.null) ? nil : (UIColor *)origTint;
            objc_setAssociatedObject(iv, &kDKSearchOrigIconImageKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(iv, &kDKSearchOrigTintColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if ([v isKindOfClass:UITextField.class]) {
            UITextField *tf = (UITextField *)v;
            NSNumber *origKb = objc_getAssociatedObject(tf, &kDKSearchOrigKeyboardAppKey);
            if (origKb) {
                UIKeyboardAppearance wantKb = (UIKeyboardAppearance)origKb.integerValue;
                if (tf.keyboardAppearance != wantKb) {
                    tf.keyboardAppearance = wantKb;
                    if (tf.isFirstResponder) [tf reloadInputViews];
                }
            }
            NSNumber *origStyle = objc_getAssociatedObject(tf, &kDKSearchOrigOverrideStyleKey);
            if (origStyle) tf.overrideUserInterfaceStyle = (UIUserInterfaceStyle)origStyle.integerValue;
            id origTint = objc_getAssociatedObject(tf, &kDKSearchOrigTintColorKey);
            if (origTint) tf.tintColor = (origTint == NSNull.null) ? nil : (UIColor *)origTint;
            id origPh = objc_getAssociatedObject(tf, &kDKSearchOrigPlaceholderKey);
            if ([origPh isKindOfClass:NSAttributedString.class]) tf.attributedPlaceholder = origPh;
            objc_setAssociatedObject(tf, &kDKSearchOrigKeyboardAppKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(tf, &kDKSearchOrigOverrideStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(tf, &kDKSearchOrigTintColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(tf, &kDKSearchOrigPlaceholderKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(tf, &kDKSearchAppliedPlaceholderKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    [gDKSearchThemedViews removeAllObjects];

    for (CALayer *layer in gDKSearchThemedLayers.allObjects) {
        if (!layer) continue;
        id origLBg = objc_getAssociatedObject(layer, &kDKSearchOrigLayerBgKey);
        if (origLBg) {
            layer.backgroundColor = (origLBg == NSNull.null) ? NULL : ((UIColor *)origLBg).CGColor;
            objc_setAssociatedObject(layer, &kDKSearchOrigLayerBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(layer, &kDKSearchAppliedLayerBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id origGrad = objc_getAssociatedObject(layer, &kDKSearchOrigLayerGradColorsKey);
        if ([origGrad isKindOfClass:NSArray.class] && [layer isKindOfClass:CAGradientLayer.class]) {
            ((CAGradientLayer *)layer).colors = (NSArray *)origGrad;
            objc_setAssociatedObject(layer, &kDKSearchOrigLayerGradColorsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(layer, &kDKSearchAppliedLayerGradColorsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id origShapeFill = objc_getAssociatedObject(layer, &kDKSearchOrigShapeFillKey);
        if ([origShapeFill isKindOfClass:UIColor.class] && [layer isKindOfClass:CAShapeLayer.class]) {
            ((CAShapeLayer *)layer).fillColor = ((UIColor *)origShapeFill).CGColor;
            objc_setAssociatedObject(layer, &kDKSearchOrigShapeFillKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(layer, &kDKSearchAppliedShapeFillKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    [gDKSearchThemedLayers removeAllObjects];
    gDKSearchThemeMutating = NO;
}

// 综合结果的加载层、列表和列表 backgroundView 可在控制器布局后分别换色。
// 只处理这些底板，不遍历可见 cell，也不把透明的加载层变成遮住结果的实色层。
static void DKSearchSyncCanvas(UIView *view, UIColor *bg, BOOL opaque) {
    if (!view || [view isKindOfClass:UIImageView.class]) return;
    UIColor *color = view.backgroundColor;
    if (opaque || DKSearchColorIsOpaqueLight(color, view.traitCollection)) {
        DKSearchSetTrackedViewBg(view, bg);
    }
    CGColorRef fill = view.layer.backgroundColor;
    if (fill && DKSearchColorIsOpaqueLight([UIColor colorWithCGColor:fill], view.traitCollection)) {
        DKSearchSetTrackedLayerBg(view.layer, bg);
        [view.layer removeAnimationForKey:@"backgroundColor"];
    }
}

static void DKSearchSyncResultSurface(UIView *surface, UIColor *bg) {
    BOOL list = [surface isKindOfClass:UICollectionView.class];
    BOOL pager = [surface isKindOfClass:NSClassFromString(@"AWESearchSlidingScrollView")];
    DKSearchSyncCanvas(surface, bg, list || pager || [surface isKindOfClass:NSClassFromString(@"SearchCachalotView")]);
    if (pager) return;
    if (list) {
        DKSearchSyncCanvas(((UICollectionView *)surface).backgroundView, bg, NO);
        return;
    }
    CGFloat width = CGRectGetWidth(surface.bounds);
    for (UIView *part in surface.subviews) {
        if ([part isKindOfClass:UICollectionView.class] && [part isKindOfClass:NSClassFromString(@"CachalotCollectionView")]) {
            DKSearchSyncCanvas(part, bg, YES);
            DKSearchSyncCanvas(((UICollectionView *)part).backgroundView, bg, NO);
        } else if (width > 0 && CGRectGetWidth(part.bounds) >= width * 0.9 &&
                   ![part isKindOfClass:UIControl.class] && ![part isKindOfClass:UILabel.class]) {
            DKSearchSyncCanvas(part, bg, NO);
        }
    }
}

// 宿主在加载、切词和回到搜索中间页时重设底色。同步修正当前页的直接背景，
// 不等下一轮 dispatch_async，也不在布局回调中递归扫描列表和 Lynx。
static void DKSearchSyncPageBackground(UIViewController *vc) {
    UIView *root = vc.viewIfLoaded;
    if (!root || gDKSearchThemeMutating) return;
    UIViewController *owner = DKSearchOwningSearchVC(root) ?: vc;
    if (!DKSearchEffectiveDarkForVC(owner, root)) return;
    UIColor *bg = DKSearchUnifiedDarkColor();
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKSearchSyncCanvas(root, bg, YES);
    if (owner != vc) DKSearchSetTrackedViewBg(owner.viewIfLoaded, bg);
    CGFloat width = CGRectGetWidth(root.bounds);
    for (UIView *host in root.subviews) {
        NSString *name = NSStringFromClass(host.class);
        if ([name isEqualToString:@"AWESearchBackgroundView"] ||
            [name isEqualToString:@"AWESearchFloatingBackgroundView"]) {
            DKSearchSyncSkin(host, YES);
        } else if (CGRectGetWidth(host.bounds) >= width * 0.90 &&
                   ![host isKindOfClass:UIImageView.class] &&
                   (DKSearchColorIsOpaqueLight(host.backgroundColor, host.traitCollection) ||
                    DKSearchColorIsOpaqueDark(host.backgroundColor, host.traitCollection))) {
            DKSearchSetTrackedViewBg(host, bg);
        }
        if ([name isEqualToString:@"SearchCachalotView"] || [name isEqualToString:@"AWESeachFullPageLoadingView"] ||
            [name isEqualToString:@"AWESearchFullPageLoadingView"]) {
            DKSearchSyncResultSurface(host, bg);
        }
    }
    [CATransaction commit];
}

// 搜索中间页把原生双列列表嵌在 LynxViewPager 下方。通过控制器访问原生列表，
// 不穿透 Lynx 树，也不影响使用同一个 AWEDCFeedListViewController 的个人主页。
static void DKSearchSyncMiddleCard(UICollectionViewCell *cell, CGFloat width) {
    UIView *content = cell.contentView;
    UIColor *bg = DKSearchUnifiedDarkColor();
    if (DKSearchColorIsOpaqueLight(content.backgroundColor, content.traitCollection)
        || (DKInstagramStyleEnabled() && !DKInsUsesNativeDarkPalette()
            && DKSearchColorIsOpaqueDark(content.backgroundColor, content.traitCollection))) {
        DKSearchSetTrackedViewBg(content, bg);
    }
    DKSearchApplyDarkSubtree(cell, bg, width, NO, 1);
}

static void DKSearchSyncMiddleList(UIViewController *list, BOOL refreshCards) {
    UIViewController *middle = list.parentViewController;
    if (![middle isKindOfClass:NSClassFromString(@"AWESearchMiddleFeedViewController")] || !list.isViewLoaded) return;
    if (gDKSearchThemeMutating || !DKSearchEffectiveDarkForVC(middle.parentViewController ?: middle, list.view)) return;
    UICollectionView *grid = DKSearchObjProperty(list, @"collectionView");
    UIColor *bg = DKSearchUnifiedDarkColor();
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKSearchSetTrackedViewBg(list.view, bg);
    // 不透明列表底板覆盖后方的浅色 AWEGradientView，保留封面原图。
    DKSearchSetTrackedViewBg(grid, bg);
    if (refreshCards) {
        for (UICollectionViewCell *cell in grid.visibleCells) {
            DKSearchSyncMiddleCard(cell, CGRectGetWidth(grid.bounds));
        }
    }
    [CATransaction commit];
}

static void DKSearchUnifyDarkHeaderForVC(UIViewController *vc) {
    if (DKSearchReturningFromVideo(vc)) return;
    if (!vc || !vc.isViewLoaded) return;
    if (!gDKSearchActiveVCs) gDKSearchActiveVCs = [NSHashTable weakObjectsHashTable];
    [gDKSearchActiveVCs addObject:vc];

    UIView *root = vc.view;
    BOOL followSystem = !DKAppearanceFollowsDouyin();
    BOOL dark = DKSearchEffectiveDarkForVC(vc, root);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    DKInsSyncNativeSystemThemeWithOptions(root, followSystem, NO);
    // 中间页、结果页和联想页也可能在 childViewControllers 中，同次换色仅同步一次。
    NSMutableArray<UIViewController *> *pages = [NSMutableArray arrayWithCapacity:3];
    for (NSString *prop in @[ @"searchMiddleViewController", @"searchResultViewController", @"searchSugViewController" ]) {
        UIViewController *child = DKSearchObjProperty(vc, prop);
        if ([child isKindOfClass:UIViewController.class] && child.isViewLoaded &&
            [pages indexOfObjectIdenticalTo:child] == NSNotFound) {
            [pages addObject:child];
            DKInsSyncNativeSystemThemeWithOptions(child.view, followSystem, NO);
        }
    }
    NSArray<UIViewController *> *children = vc.childViewControllers;
    for (UIViewController *child in children) {
        if (child.isViewLoaded && [pages indexOfObjectIdenticalTo:child] == NSNotFound) {
            DKInsSyncNativeSystemThemeWithOptions(child.view, followSystem, NO);
        }
    }

    if (!dark) {
        if (gDKSearchThemedViews.count > 0 || gDKSearchThemedLayers.count > 0) {
            DKSearchRestoreThemedArtifacts();
        }
        objc_setAssociatedObject(vc, @selector(dk_searchInitialDarkThemed), nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [CATransaction commit];
        [vc setNeedsStatusBarAppearanceUpdate];
        [vc.navigationController setNeedsStatusBarAppearanceUpdate];
        return;
    }

    UIColor *unified = DKSearchUnifiedDarkColor();
    CGFloat pageW = CGRectGetWidth(root.bounds);
    DKSearchSetTrackedViewBg(root, unified);

    for (NSString *prop in @[ @"searchBarContainerView", @"topEcomBgView", @"hiverView", @"panbackBlankView", @"contentView" ]) {
        UIView *v = DKSearchObjProperty(vc, prop);
        if ([v isKindOfClass:UIView.class]) {
            if (v.backgroundColor && (DKSearchColorIsOpaqueDark(v.backgroundColor, v.traitCollection)
                                      || DKSearchColorIsOpaqueLight(v.backgroundColor, v.traitCollection))) {
                DKSearchSetTrackedViewBg(v, unified);
            }
        }
    }

    // 显式适配顶栏返回键、相机键、搜索/取消按钮与搜索框
    for (NSString *btnProp in @[ @"returnButton", @"scanButton", @"searchButton", @"cancelButton", @"clearTextButton" ]) {
        UIView *ctrl = DKSearchObjProperty(vc, btnProp);
        if ([ctrl isKindOfClass:UIButton.class]) {
            DKSearchApplyDarkToButton((UIButton *)ctrl, 0.92);
        } else if ([ctrl isKindOfClass:UIView.class]) {
            DKSearchApplyDarkSubtree(ctrl, unified, pageW, YES, 0);
        }
    }
    UIView *bar = DKSearchObjProperty(vc, @"searchBar");
    if ([bar isKindOfClass:UIView.class]) {
        DKSearchApplyDarkSubtree(bar, unified, pageW, YES, 0);
    }

    DKSearchApplyDarkSubtree(root, unified, pageW, NO, 0);
    for (UIViewController *child in children) {
        if (![child isKindOfClass:NSClassFromString(@"AWESearchMiddleFeedViewController")]) continue;
        for (UIViewController *list in child.childViewControllers) {
            if ([list isKindOfClass:NSClassFromString(@"AWEDCFeedListViewController")]) DKSearchSyncMiddleList(list, YES);
        }
    }
    for (UIViewController *child in pages) {
        if (child.isViewLoaded && ![child.view isDescendantOfView:root]) {
            DKSearchSetTrackedViewBg(child.view, unified);
            DKSearchApplyDarkSubtree(child.view, unified, pageW, NO, 0);
        }
    }

    [CATransaction commit];
    objc_setAssociatedObject(vc, @selector(dk_searchInitialDarkThemed), @(dark), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [vc setNeedsStatusBarAppearanceUpdate];
    [vc.navigationController setNeedsStatusBarAppearanceUpdate];
}

static void DKSearchSyncVCGlass(UIViewController *vc);

static void DKSearchFastHeaderSyncOnPopIfEligible(UIViewController *vc) {
    if (!vc || !vc.isViewLoaded) return;
    // The list already has its theme. Its appearance callback refreshes after return.
    if (objc_getAssociatedObject(vc, @selector(dk_searchInitialDarkThemed))
        && !vc.isMovingToParentViewController && !vc.isBeingPresented) return;
    DKSearchUnifyDarkHeaderForVC(vc);
}

static void DKSearchScheduleCoalescedDarkPass(UIViewController *vc) {
    if (!vc || gDKSearchThemeMutating || DKInsIsNativeSystemThemeSyncing()) return;
    DKSearchSyncPageBackground(vc);
    if (objc_getAssociatedObject(vc, &kDKSearchCoalescedPassKey)) return;
    objc_setAssociatedObject(vc, &kDKSearchCoalescedPassKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIViewController *weakVC = vc;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *strongVC = weakVC;
        if (!strongVC) return;
        if (strongVC.viewIfLoaded.window) {
            DKSearchUnifyDarkHeaderForVC(strongVC);
            DKSearchSyncVCGlass(strongVC);
        }
        objc_setAssociatedObject(strongVC, &kDKSearchCoalescedPassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    });
}

static void DKSearchUnifyDarkHeaderInView(UIView *root, NSUInteger depth) {
    if (!root || depth > 5) return;
    UIViewController *ownerVC = DKSearchOwningSearchVC(root);
    if (ownerVC) {
        DKSearchUnifyDarkHeaderForVC(ownerVC);
        return;
    }
    if (DKSearchHasActiveNavigationTransition(root)) return;
    BOOL followSystem = !DKAppearanceFollowsDouyin();
    DKInsSyncNativeSystemThemeWithOptions(root, followSystem, NO);
    BOOL dark = DKSearchEffectiveDarkForVC(nil, root);
    if (!dark) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    UIColor *unified = DKSearchUnifiedDarkColor();
    CGFloat w = CGRectGetWidth(root.bounds);
    if (w >= 300.0 && root.layer.cornerRadius < 3.5) {
        DKSearchSetTrackedViewBg(root, unified);
    }
    DKSearchApplyDarkSubtree(root, unified, w, NO, depth);
    [CATransaction commit];
}

#pragma mark - 搜索页左上角返回按钮 (<) 与顶部搜索框胶囊 液态玻璃 / 模糊玻璃

static NSHashTable<UIViewController *> *gDKSearchGlassVCs = nil;
static NSHashTable<UIView *> *gDKSearchGlassBars = nil;

static char kDKSearchBackGlassViewKey;
static char kDKSearchCapsuleGlassViewKey;
static char kDKSearchGlassRimLayerKey;
static char kDKSearchGlassModeSigKey;
static char kDKSearchSavedBgColorKey;
static char kDKSearchSavedHiddenKey;
static char kDKSearchSavedAlphaKey;
static char kDKSearchBgStrippedFlagKey;

static NSInteger DKSearchCurrentGlassMode(void) {
    if (!DKGlassOSAvailable()) return 0;
    NSInteger mode = DKPrefInteger(DKKeySearchBarGlassStyle);
    return (mode >= 1 && mode <= 2) ? mode : 0;
}

static id DKSearchObjProperty(id obj, NSString *selName) {
    if (!obj || !selName.length) return nil;
    SEL sel = NSSelectorFromString(selName);
    if (![obj respondsToSelector:sel]) return nil;
    NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
    if (!sig || sig.numberOfArguments != 2 || sig.methodReturnType[0] != '@') return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
}

static void DKSearchConfigureGlassView(DKGlassFlexView *glass, UIView *source, CGRect frame,
                                       NSInteger mode, BOOL dark) {
    if (!glass) return;
    glass.flexSourceView = source;
    glass.userInteractionEnabled = NO;
    glass.hidden = NO;
    if (!CGRectEqualToRect(glass.frame, frame)) {
        glass.frame = frame;
    }
    CGFloat radius = MIN(CGRectGetWidth(frame), CGRectGetHeight(frame)) * 0.5;
    BOOL hasNativeGlass = NO;
    if (@available(iOS 26.0, *)) {
        hasNativeGlass = (NSClassFromString(@"UIGlassEffect") != nil);
    }
    NSString *sig = [NSString stringWithFormat:@"%ld|%d|%d", (long)mode, dark ? 1 : 0, hasNativeGlass ? 1 : 0];
    if (![objc_getAssociatedObject(glass, &kDKSearchGlassModeSigKey) isEqualToString:sig] || !glass.effect) {
        objc_setAssociatedObject(glass, &kDKSearchGlassModeSigKey, sig, OBJC_ASSOCIATION_COPY_NONATOMIC);
        if (@available(iOS 26.0, *)) {
            if (hasNativeGlass) {
                BOOL isLiquidClear = (mode == 1);
                UIGlassEffect *effect = [UIGlassEffect effectWithStyle:isLiquidClear
                    ? UIGlassEffectStyleClear : UIGlassEffectStyleRegular];
                if (isLiquidClear) {
                    effect.tintColor = dark
                        ? [UIColor colorWithRed:18.0 / 255.0 green:20.0 / 255.0 blue:30.0 / 255.0 alpha:0.34]
                        : nil;
                } else {
                    effect.tintColor = nil;
                }
                // 强制下发实际暗黑/浅色 trait，防止抖音钉死浅色 window 导致暗黑搜索页出现灰白浅色玻璃胶囊。
                glass.overrideUserInterfaceStyle = dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
                effect.interactive = YES;
                glass.effect = effect;
                glass.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
            }
        }
        if (!hasNativeGlass) {
            UIBlurEffectStyle blur = (mode == 1)
                ? (dark ? UIBlurEffectStyleSystemUltraThinMaterialDark : UIBlurEffectStyleSystemUltraThinMaterialLight)
                : (dark ? UIBlurEffectStyleSystemChromeMaterialDark : UIBlurEffectStyleSystemChromeMaterialLight);
            glass.effect = [UIBlurEffect effectWithStyle:blur];
            glass.overrideUserInterfaceStyle = dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
        }
    }
    if (!hasNativeGlass) {
        glass.layer.cornerRadius = radius;
        glass.layer.masksToBounds = YES;
    }

    CAShapeLayer *rim = objc_getAssociatedObject(glass, &kDKSearchGlassRimLayerKey);
    if (!rim) {
        rim = [CAShapeLayer layer];
        rim.fillColor = UIColor.clearColor.CGColor;
        rim.lineWidth = 0.6;
        [glass.layer addSublayer:rim];
        objc_setAssociatedObject(glass, &kDKSearchGlassRimLayerKey, rim, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    rim.frame = glass.bounds;
    CGRect inset = CGRectInset(glass.bounds, 0.3, 0.3);
    CGFloat ir = MAX(0.0, MIN(CGRectGetWidth(inset), CGRectGetHeight(inset)) * 0.5);
    rim.path = [UIBezierPath bezierPathWithRoundedRect:inset cornerRadius:ir].CGPath;
    CGFloat rimAlpha = (mode == 1) ? (dark ? 0.22 : 0.30) : (dark ? 0.16 : 0.12);
    rim.strokeColor = [UIColor colorWithWhite:(dark ? 1.0 : (mode == 1 ? 1.0 : 0.0)) alpha:rimAlpha].CGColor;
}

static void DKSearchSetOpaqueFillSuppressed(UIView *view, BOOL suppress, BOOL hideCompletely) {
    if (!view) return;
    BOOL applied = [objc_getAssociatedObject(view, &kDKSearchBgStrippedFlagKey) boolValue];
    if (suppress) {
        if (!applied) {
            objc_setAssociatedObject(view, &kDKSearchSavedBgColorKey, view.backgroundColor ?: NSNull.null,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kDKSearchSavedHiddenKey, @(view.isHidden),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kDKSearchSavedAlphaKey, @(view.alpha),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kDKSearchBgStrippedFlagKey, @YES,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (view.backgroundColor && CGColorGetAlpha(view.backgroundColor.CGColor) > 0.005) {
            view.backgroundColor = UIColor.clearColor;
        }
        if (hideCompletely) {
            if (view.alpha != 0.0) view.alpha = 0.0;
        }
    } else if (applied) {
        id origBg = objc_getAssociatedObject(view, &kDKSearchSavedBgColorKey);
        NSNumber *origAlpha = objc_getAssociatedObject(view, &kDKSearchSavedAlphaKey);
        view.backgroundColor = [origBg isKindOfClass:UIColor.class] ? (UIColor *)origBg : nil;
        if (hideCompletely && origAlpha) view.alpha = origAlpha.doubleValue;
        objc_setAssociatedObject(view, &kDKSearchSavedBgColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kDKSearchSavedHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kDKSearchSavedAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kDKSearchBgStrippedFlagKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKSearchSyncBarInternalBackgrounds(UIView *searchBar, BOOL glassActive, NSUInteger depth) {
    if (!searchBar || depth > 5) return;
    if ([searchBar isKindOfClass:DKGlassFlexView.class]) return;
    NSString *cls = NSStringFromClass(searchBar.class);
    BOOL isNativeBarBg = [cls containsString:@"UISearchBarBackground"]
        || [cls containsString:@"_UITextFieldImageBackgroundView"]
        || [cls containsString:@"_UISearchBarFieldEditorBackground"];
    if (isNativeBarBg) {
        DKSearchSetOpaqueFillSuppressed(searchBar, glassActive, YES);
        return;
    }
    if (depth == 0 || [searchBar isKindOfClass:UITextField.class] || [cls containsString:@"SearchContainerView"]) {
        DKSearchSetOpaqueFillSuppressed(searchBar, glassActive, NO);
    }
    for (UIView *sub in searchBar.subviews) {
        DKSearchSyncBarInternalBackgrounds(sub, glassActive, depth + 1);
    }
}

static UIImageView *DKSearchFindButtonIcon(UIView *btn) {
    if (!btn) return nil;
    for (UIView *sub in btn.subviews) {
        if ([sub isKindOfClass:UIImageView.class] && !sub.isHidden
            && CGRectGetWidth(sub.bounds) >= 10.0 && CGRectGetHeight(sub.bounds) >= 10.0) {
            return (UIImageView *)sub;
        }
    }
    return nil;
}

static UIView *DKSearchFindSiblingBackButton(UIView *host, UIView *searchBar) {
    if (!host || !searchBar) return nil;
    CGRect barInHost = [searchBar.superview convertRect:searchBar.frame toView:host];
    for (UIView *sub in host.subviews) {
        if (sub == searchBar || sub.isHidden || sub.alpha <= 0.01) continue;
        if ([sub isKindOfClass:UIControl.class]) {
            CGRect f = sub.frame;
            if (CGRectGetMinX(f) < 36.0 && CGRectGetMaxX(f) <= CGRectGetMinX(barInHost) + 12.0
                && fabs(CGRectGetMidY(f) - CGRectGetMidY(barInHost)) <= 16.0
                && CGRectGetWidth(f) >= 16.0 && CGRectGetWidth(f) <= 56.0) {
                return sub;
            }
        }
    }
    return nil;
}

static void DKSearchApplyGlassPair(NSObject *ownerKeyObj, UIView *host,
                                   UIView *returnBtn, UIView *searchBar,
                                   UIView *fakeBkg, UIView *searchBtn) {
    if (!ownerKeyObj || !host || !searchBar || !searchBar.superview) return;
    NSInteger mode = DKSearchCurrentGlassMode();
    BOOL active = (mode == 1 || mode == 2);
    BOOL dark = !DKAppearanceFollowsDouyin()
        ? (DKPluginInterfaceStyle(host) == UIUserInterfaceStyleDark)
        : DKSearchIsDarkAppearance(host);

    DKGlassFlexView *backGlass = objc_getAssociatedObject(ownerKeyObj, &kDKSearchBackGlassViewKey);
    DKGlassFlexView *capGlass = objc_getAssociatedObject(ownerKeyObj, &kDKSearchCapsuleGlassViewKey);

    UIView *integratedShadow = DKSearchObjProperty(searchBar, @"integratedInputShadowView");
    UIView *bgImgView = DKSearchObjProperty(searchBar, @"backgroundImageView");

    if (!active) {
        if (backGlass) backGlass.hidden = YES;
        if (capGlass) capGlass.hidden = YES;
        DKSearchSyncBarInternalBackgrounds(searchBar, NO, 0);
        DKSearchSetOpaqueFillSuppressed(fakeBkg, NO, NO);
        DKSearchSetOpaqueFillSuppressed(integratedShadow, NO, YES);
        DKSearchSetOpaqueFillSuppressed(bgImgView, NO, YES);
        if (returnBtn) DKAdjustTransform(returnBtn, CGAffineTransformIdentity);
        return;
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    DKSearchSyncBarInternalBackgrounds(searchBar, YES, 0);
    DKSearchSetOpaqueFillSuppressed(integratedShadow, YES, YES);
    DKSearchSetOpaqueFillSuppressed(bgImgView, YES, YES);

    CGRect barFrame = [searchBar.superview convertRect:searchBar.frame toView:host];
    CGRect capFrame = barFrame;
    if (fakeBkg && fakeBkg.superview && !fakeBkg.isHidden && fakeBkg.alpha > 0.01
        && CGRectGetWidth(fakeBkg.bounds) >= CGRectGetWidth(barFrame) * 0.9) {
        capFrame = [fakeBkg.superview convertRect:fakeBkg.frame toView:host];
        DKSearchSetOpaqueFillSuppressed(fakeBkg, YES, NO);
    } else if (searchBtn && searchBtn.superview && !searchBtn.isHidden && searchBtn.alpha > 0.01) {
        // 若右侧「| 搜索」与搜索框同属一体化胶囊（中间有竖线或紧邻），检查外层是否已有灰色圆角壳
        UIView *parent = searchBar.superview;
        if (parent && parent != host && parent.layer.cornerRadius >= 6.0 && CGRectGetWidth(parent.bounds) > CGRectGetWidth(barFrame)) {
            capFrame = [parent.superview convertRect:parent.frame toView:host];
            DKSearchSetOpaqueFillSuppressed(parent, YES, NO);
        }
    }

    if (CGRectGetWidth(capFrame) <= 40.0 || CGRectGetHeight(capFrame) <= 18.0) {
        [CATransaction commit];
        return;
    }

    CGFloat minCapLeft = CGRectGetMinX(capFrame);
    if (returnBtn && returnBtn.superview && !returnBtn.isHidden && returnBtn.alpha > 0.01) {
        CGRect origBtnInHost = [returnBtn.superview convertRect:DKAdjustLayoutFrame(returnBtn) toView:host];
        UIImageView *icon = DKSearchFindButtonIcon(returnBtn);
        CGRect iconInHost = origBtnInHost;
        if (icon) {
            CGRect local = [icon convertRect:icon.bounds toView:returnBtn];
            iconInHost = CGRectOffset(local, origBtnInHost.origin.x - returnBtn.bounds.origin.x,
                                      origBtnInHost.origin.y - returnBtn.bounds.origin.y);
        }

        CGFloat circleSide = MIN(38.0, MAX(34.0, CGRectGetHeight(capFrame)));
        CGFloat circleLeft = MAX(10.0, MIN(14.0, CGRectGetMinX(origBtnInHost) - 4.0));
        CGFloat circleMidX = circleLeft + circleSide * 0.5;
        CGFloat circleMidY = CGRectGetMidY(capFrame);
        CGRect backCircleFrame = CGRectMake(circleLeft, circleMidY - circleSide * 0.5, circleSide, circleSide);

        // 将 `<` 图标精确平移对齐到液态玻璃圆心，视觉严丝合缝居中
        CGFloat dx = circleMidX - CGRectGetMidX(iconInHost);
        DKAdjustTransform(returnBtn, fabs(dx) > 0.25 && fabs(dx) < 16.0
            ? CGAffineTransformMakeTranslation(dx, 0) : CGAffineTransformIdentity);

        if (!backGlass) {
            backGlass = [[DKGlassFlexView alloc] initWithEffect:nil];
            objc_setAssociatedObject(ownerKeyObj, &kDKSearchBackGlassViewKey, backGlass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        UIView *btnDirectChild = returnBtn;
        while (btnDirectChild.superview && btnDirectChild.superview != host) btnDirectChild = btnDirectChild.superview;
        if (btnDirectChild.superview == host) {
            if (backGlass.superview != host) [host insertSubview:backGlass belowSubview:btnDirectChild];
        } else if (backGlass.superview != host) {
            [host insertSubview:backGlass atIndex:0];
        }
        DKSearchConfigureGlassView(backGlass, returnBtn, backCircleFrame, mode, dark);
        minCapLeft = MAX(minCapLeft, CGRectGetMaxX(backCircleFrame) + 6.0);
    } else if (backGlass) {
        backGlass.hidden = YES;
    }

    if (minCapLeft > CGRectGetMinX(capFrame) && (CGRectGetMaxX(capFrame) - minCapLeft) > 80.0) {
        capFrame.size.width = CGRectGetMaxX(capFrame) - minCapLeft;
        capFrame.origin.x = minCapLeft;
    }

    if (!capGlass) {
        capGlass = [[DKGlassFlexView alloc] initWithEffect:nil];
        objc_setAssociatedObject(ownerKeyObj, &kDKSearchCapsuleGlassViewKey, capGlass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIView *barDirectChild = (fakeBkg && fakeBkg.superview && !fakeBkg.isHidden) ? fakeBkg : searchBar;
    while (barDirectChild.superview && barDirectChild.superview != host) barDirectChild = barDirectChild.superview;
    if (barDirectChild.superview == host) {
        if (capGlass.superview != host) [host insertSubview:capGlass belowSubview:barDirectChild];
    } else if (capGlass.superview != host) {
        [host insertSubview:capGlass atIndex:0];
    }
    DKSearchConfigureGlassView(capGlass, searchBar, capFrame, mode, dark);

    [CATransaction commit];
}

static void DKSearchSyncVCGlass(UIViewController *vc) {
    if (DKSearchReturningFromVideo(vc)) return;
    if (!vc || !vc.isViewLoaded) return;
    if (!gDKSearchGlassVCs) gDKSearchGlassVCs = [NSHashTable weakObjectsHashTable];
    [gDKSearchGlassVCs addObject:vc];

    UIView *searchBar = DKSearchObjProperty(vc, @"searchBar");
    if (![searchBar isKindOfClass:UIView.class] || !searchBar.superview) return;
    UIView *returnBtn = DKSearchObjProperty(vc, @"returnButton");
    UIView *fakeBkg = DKSearchObjProperty(vc, @"fakeSearchBarBKGView");
    UIView *searchBtn = DKSearchObjProperty(vc, @"searchButton");
    UIView *container = DKSearchObjProperty(vc, @"searchBarContainerView");
    UIView *host = ([container isKindOfClass:UIView.class] && [searchBar isDescendantOfView:container])
        ? container : searchBar.superview;
    if (![returnBtn isKindOfClass:UIView.class] || ![returnBtn isDescendantOfView:host]) {
        if ([returnBtn isKindOfClass:UIView.class] && returnBtn.superview && [searchBar isDescendantOfView:returnBtn.superview]) {
            host = returnBtn.superview;
        } else {
            returnBtn = DKSearchFindSiblingBackButton(host, searchBar);
        }
    }
    DKSearchApplyGlassPair(vc, host, returnBtn, searchBar,
                           [fakeBkg isKindOfClass:UIView.class] ? fakeBkg : nil,
                           [searchBtn isKindOfClass:UIView.class] ? searchBtn : nil);
}

static void DKSearchSyncStandaloneSearchBarGlass(UIView *bar) {
    if (!bar || !bar.window || !bar.superview) return;
    if (!gDKSearchGlassBars) gDKSearchGlassBars = [NSHashTable weakObjectsHashTable];
    [gDKSearchGlassBars addObject:bar];

    // 若所属 VC 已是 AWESearchViewController，由 VC 统一同步（可完整拿到 fakeSearchBarBKGView / returnButton）
    for (UIResponder *r = bar.nextResponder; r; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) {
            if ([NSStringFromClass(r.class) isEqualToString:@"AWESearchViewController"]) {
                DKSearchSyncVCGlass((UIViewController *)r);
                return;
            }
            // 搜索结果页等其它携带 searchBar + returnButton 的控制器同样自动适配
            UIView *vcBar = DKSearchObjProperty(r, @"searchBar");
            if (vcBar == bar) {
                DKSearchSyncVCGlass((UIViewController *)r);
                return;
            }
            break;
        }
    }
    UIView *host = bar.superview;
    UIView *backBtn = DKSearchFindSiblingBackButton(host, bar);
    if (!backBtn && host.superview) {
        UIView *upperBack = DKSearchFindSiblingBackButton(host.superview, bar);
        if (upperBack) {
            host = host.superview;
            backBtn = upperBack;
        }
    }
    DKSearchApplyGlassPair(bar, host, backBtn, bar, nil, nil);
}

void DKSearchTopBarGlassRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKSearchTopBarGlassRefresh(); });
        return;
    }
    for (UIViewController *vc in gDKSearchGlassVCs.allObjects) {
        DKSearchSyncVCGlass(vc);
    }
    for (UIView *bar in gDKSearchGlassBars.allObjects) {
        DKSearchSyncStandaloneSearchBarGlass(bar);
    }
}

void DKSearchAppearanceRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKSearchAppearanceRefresh(); });
        return;
    }
    for (UIViewController *vc in gDKSearchActiveVCs.allObjects) {
        if (vc.isViewLoaded) {
            DKSearchUnifyDarkHeaderForVC(vc);
        }
    }
    for (UIViewController *vc in gDKSearchGlassVCs.allObjects) {
        if (vc.isViewLoaded && ![gDKSearchActiveVCs containsObject:vc]) {
            DKSearchUnifyDarkHeaderForVC(vc);
        }
    }
    DKSearchTopBarGlassRefresh();
}

@interface BDXLynxKitParams : NSObject
@property (nonatomic, copy) NSString *originURL;
@end

@interface AWEVoiceSearchManager : NSObject
- (BOOL)isVoiceSearchMiddlePagePosition:(long long)position;
- (BOOL)isVoiceSearchSugPagePosition:(long long)position;
@end

%group DKSearchRanks
%hook AWESearchMiddleNATabViewComponent
// 移除全部榜单时返回空模型，走原生零尺寸分支。
+ (id)filerTabDataModel:(id)viewModel {
    id model = %orig;
    return DKPrefBool(DKKeySearchRemoveAllRanks) ? nil : model;
}
%end
%end

%group DKSearchSources
// Lynx 卡片的 abParams 与 settings 最终都经此交给 LynxView。
%hook BDXLynxKitParams
- (NSDictionary *)globalProps {
    return DKSearchCleanGlobalProps(%orig, self.originURL);
}
%end

// 原生中间页的各类型取值方法都汇到这里读取区块配置。
%hook AWEBaseSettings
- (id)objectForKeyPath:(NSString *)keyPath defaultValue:(id)defaultValue stable:(BOOL)stable {
    id value = %orig;
    return [keyPath isEqualToString:DKSearchPageConfigKey] ? DKSearchCleanPageConfig(value) : value;
}
%end

%hook AWESearchABTestServiceObjc
+ (BOOL)middlePageRankClose {
    return DKPrefBool(DKKeySearchRemoveAllRanks) || %orig;
}
%end
%end

%group DKSearchVoice
%hook AWEVoiceSearchManager
- (BOOL)shouldHiddenWithPagePositionType:(long long)position {
    if (DKPrefBool(DKKeySearchRemoveVoice) &&
        ([self isVoiceSearchMiddlePagePosition:position] || [self isVoiceSearchSugPagePosition:position])) return YES;
    return %orig;
}
%end
%end

@interface AWESearchMultilayerViewController : UIViewController
@end

static char kSearchEditing, kSearchHasText;

static UIView *DKSearchMotionView(id vc, NSString *name) {
    id view = DKSearchObjProperty(vc, name);
    return [view isKindOfClass:UIView.class] ? view : nil;
}

static UIView *DKSearchMotionSurface(id vc) {
    UIView *glass = objc_getAssociatedObject(vc, &kDKSearchCapsuleGlassViewKey);
    return (glass.window && !glass.hidden) ? glass : DKSearchMotionView(vc, @"searchBar");
}

// 41.5 dispatches both classic searchBar: and component searchTopBar
// callbacks. Animate once per state change, including dictation and paste.
static void DKSearchEditingChanged(UIViewController *vc, BOOL editing) {
    if (!DKInteractionMotionEnabled() || !vc.viewIfLoaded.window) return;
    if ([objc_getAssociatedObject(vc, &kSearchEditing) boolValue] == editing) return;
    objc_setAssociatedObject(vc, &kSearchEditing, @(editing), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (vc.transitionCoordinator.initiallyInteractive) return;
    DKInteractionSearchMotion(DKSearchMotionSurface(vc), DKSearchMotionView(vc, @"cancelButton"), editing);
}

static void DKSearchQueryChanged(UIViewController *vc, id text) {
    if (!DKInteractionMotionEnabled() || !vc.viewIfLoaded.window) return;
    if (![text isKindOfClass:NSString.class]) text = DKSearchObjProperty(vc, @"latestSearchText");
    if (![text isKindOfClass:NSString.class]) return;
    BOOL filled = [(NSString *)text length] > 0;
    if ([objc_getAssociatedObject(vc, &kSearchHasText) boolValue] == filled) return;
    objc_setAssociatedObject(vc, &kSearchHasText, @(filled), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *button = DKSearchMotionView(vc, filled ? @"clearTextButton" : @"searchButton");
    DKInteractionSearchMotion(DKSearchMotionSurface(vc), button, filled);
}

%group DKSearchFieldMotion
%hook AWESearchViewController
- (void)searchBarTextDidBeginEditing:(id)bar { %orig; DKSearchEditingChanged((id)self, YES); }
- (void)searchBarTextDidEndEditing:(id)bar { %orig; DKSearchEditingChanged((id)self, NO); }
- (void)searchBar:(id)bar textDidChange:(id)text { %orig; DKSearchQueryChanged((id)self, text); }
%end
%end

%group DKSearchTopMotion
%hook AWESearchViewController
- (void)searchTopBarDidBeginEditing:(id)bar { %orig; DKSearchEditingChanged((id)self, YES); }
- (void)searchTopBarDidEndEditing:(id)bar { %orig; DKSearchEditingChanged((id)self, NO); }
- (void)searchTopBarTextDidChange:(id)text { %orig; DKSearchQueryChanged((id)self, text); }
%end
%end

// 结果页和联想页共用顶部区域，切词时让宿主先撤下上一次搜索的卡片。
%group DKSearchRepeatResults
%hook AWEGeneralSearchCachalotViewController
- (BOOL)p_shouldHidePreviousResultsForRepeatSearchWithEnterFrom:(id)source {
    return YES;
}
%end
%end

// 41.6 中间页复用顶部 24pt 渐变。切回输入时它早于联想列表出现，不能等下一轮全页换色。
%group DKSearchMiddleGradient
%hook AWESearchMiddleFeedViewController
- (BOOL)p_shouldShowTopGradientDecoration {
    if (!%orig) return NO;
    UIViewController *middle = (UIViewController *)self;
    return !DKSearchEffectiveDarkForVC(middle.parentViewController ?: middle, middle.viewIfLoaded);
}
%end
%end

%group DKSearchSuggestions
%hook AWESearchViewController
- (void)showSearchSugViewControllerWithKeyKeyword:(id)keyword {
    %orig;
    UIViewController *owner = (UIViewController *)self;
    id sug = DKSearchObjProperty(owner, @"searchSugViewController");
    if ([sug isKindOfClass:UIViewController.class]) DKSearchSyncPageBackground(sug);
    if (DKSearchEffectiveDarkForVC(owner, owner.viewIfLoaded)) {
        UIView *button = DKSearchMotionView(owner, @"searchButton");
        if ([button isKindOfClass:UIButton.class]) DKSearchApplyDarkToButton((UIButton *)button, 0.92);
    }
}
%end
%end

%group DKSearchResultsMotion
%hook AWESearchResultViewController
- (UIStatusBarStyle)preferredStatusBarStyle {
    UIViewController *vc = (UIViewController *)self;
    if (!DKAppearanceFollowsDouyin()) {
        return DKSearchEffectiveDarkForVC(vc, vc.viewIfLoaded)
            ? UIStatusBarStyleLightContent : UIStatusBarStyleDarkContent;
    }
    return %orig;
}
- (void)viewDidLoad {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderInView(vc.viewIfLoaded, 0);
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchSyncPageBackground(vc);
    UIViewController *owner = vc.viewIfLoaded ? DKSearchOwningSearchVC(vc.viewIfLoaded) : nil;
    id<UIViewControllerTransitionCoordinator> tc = vc.transitionCoordinator ?: vc.navigationController.transitionCoordinator;
    if (owner && objc_getAssociatedObject(owner, @selector(dk_searchInitialDarkThemed)) && tc != nil) {
        DKSearchFastHeaderSyncOnPopIfEligible(owner);
        return;
    }
    DKSearchUnifyDarkHeaderInView(vc.viewIfLoaded, 0);
}
- (void)viewDidLayoutSubviews {
    %orig;
    DKSearchSyncPageBackground((id)self);
}
%end
%end

%group DKSearchLoadingBackground
%hook AWEGeneralSearchCachalotViewController
- (void)viewDidLoad {
    %orig;
    DKSearchSyncPageBackground((id)self);
}
- (void)viewDidLayoutSubviews {
    %orig;
    DKSearchSyncPageBackground((id)self);
}
%end
%end

%group DKSearchLoadingUpdate
%hook AWEGeneralSearchCachalotViewController
- (void)p_updateLoadingView {
    %orig;
    DKSearchSyncPageBackground((id)self);
}
%end
%end

// 首次挂窗时同步已有底色。
static void DKSearchSyncMountedCanvas(UIView *surface) {
    if (gDKSearchThemeMutating || !surface.window) return;
    UIViewController *owner = DKSearchOwningSearchVC(surface);
    if (!owner || !DKSearchEffectiveDarkForVC(owner, surface)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKSearchSyncResultSurface(surface, DKSearchUnifiedDarkColor());
    [CATransaction commit];
}

// 切词时，宿主可能在布局之后直接给列表、滚动容器或加载层写白底。
// 在原 setter 前替换颜色，保留最新的宿主值供浅色还原，不递归触发 setter。
static UIColor *DKSearchCanvasColor(UIView *surface, UIColor *color) {
    if (gDKSearchThemeMutating || !surface.window || !DKSearchColorIsOpaqueLight(color, surface.traitCollection))
        return color;
    UIViewController *owner = DKSearchOwningSearchVC(surface);
    if (!owner || !DKSearchEffectiveDarkForVC(owner, surface)) return color;
    UIColor *bg = DKSearchUnifiedDarkColor();
    objc_setAssociatedObject(surface, &kDKSearchOrigViewBgKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(surface, &kDKSearchAppliedViewBgKey, bg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKSearchTrackThemedView(surface);
    return bg;
}

%group DKSearchResultPager
%hook AWESearchSlidingScrollView
- (void)didMoveToWindow {
    %orig;
    DKSearchSyncMountedCanvas((UIView *)self);
}
- (void)setBackgroundColor:(UIColor *)color {
    %orig(DKSearchCanvasColor((UIView *)self, color));
}
%end
%end

%group DKSearchResultCanvas
%hook SearchCachalotView
- (void)didMoveToWindow {
    %orig;
    DKSearchSyncMountedCanvas((id)self);
}
- (void)setBackgroundColor:(UIColor *)color {
    %orig(DKSearchCanvasColor((UIView *)self, color));
}
%end
%end

%group DKSearchResultList
%hook CachalotCollectionView
- (void)didMoveToWindow {
    %orig;
    if ([[(UIView *)self superview] isKindOfClass:%c(SearchCachalotView)]) DKSearchSyncMountedCanvas((id)self);
}
- (void)setBackgroundColor:(UIColor *)color {
    UIView *list = (UIView *)self;
    if ([list.superview isKindOfClass:%c(SearchCachalotView)]) color = DKSearchCanvasColor(list, color);
    %orig(color);
}
- (void)setBackgroundView:(UIView *)background {
    %orig;
    if (background && [[(UIView *)self superview] isKindOfClass:%c(SearchCachalotView)])
        DKSearchSyncMountedCanvas((id)self);
}
%end
%end

@interface DKSearchLoadingCanvasTarget : UIView @end
%group DKSearchLoadingCanvas
%hook DKSearchLoadingCanvasTarget
- (void)didMoveToWindow {
    %orig;
    DKSearchSyncMountedCanvas(self);
}
- (void)layoutSubviews {
    %orig;
    DKSearchSyncMountedCanvas(self);
}
- (void)setBackgroundColor:(UIColor *)color {
    %orig(DKSearchCanvasColor((UIView *)self, color));
}
%end
%end

%group DKSearchMiddleGrid
%hook AWEDCFeedListViewController
- (void)viewDidLayoutSubviews {
    %orig;
    DKSearchSyncMiddleList((id)self, NO);
}
- (void)collectionView:(UICollectionView *)grid willDisplayCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)path {
    %orig;
    UIViewController *middle = [(UIViewController *)self parentViewController];
    if (![middle isKindOfClass:NSClassFromString(@"AWESearchMiddleFeedViewController")]) return;
    if (gDKSearchThemeMutating || !DKSearchEffectiveDarkForVC(middle.parentViewController ?: middle, grid)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKSearchSyncMiddleCard(cell, CGRectGetWidth(grid.bounds));
    [CATransaction commit];
}
%end
%end

%group DKSearchGridTheme
%hook AWEDCFeedBaseCell
- (void)updateColorWithTheme:(long long)theme {
    %orig;
    UICollectionViewCell *cell = (id)self;
    if (!cell.window || gDKSearchThemeMutating ||
        !DKSearchColorIsOpaqueLight(cell.contentView.backgroundColor, cell.traitCollection)) return;
    UIViewController *owner = DKSearchOwningSearchVC(cell);
    if (!owner || !DKSearchEffectiveDarkForVC(owner, cell)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKSearchSyncMiddleCard(cell, CGRectGetWidth(cell.window.bounds));
    [CATransaction commit];
}
%end
%end

static void DKSearchSyncMountedSkin(UIView *host) {
    UIViewController *owner = DKSearchOwningSearchVC(host);
    if (!owner || gDKSearchThemeMutating) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKSearchSyncSkin(host, DKSearchEffectiveDarkForVC(owner, host));
    [CATransaction commit];
}

// 「展开更多」在 AI 内容异步抵达时单独重建渐变，早于列表的下一次布局。
static void DKSearchSyncFold(UIView *fold) {
    static BOOL syncing;
    if (syncing || gDKSearchThemeMutating || !fold.superview) return;
    UIViewController *owner = DKSearchOwningSearchVC(fold);
    if (!DKSearchEffectiveDarkForVC(owner, fold)) return;
    syncing = YES;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    UIColor *bg = DKSearchUnifiedDarkColor();
    CAGradientLayer *gradient = DKSearchObjProperty(fold, @"gradientColorLayer");
    NSArray *stops = gradient.colors;
    if (stops.count && ![stops isEqual:objc_getAssociatedObject(gradient, &kDKSearchAppliedLayerGradColorsKey)]) {
        NSMutableArray *dark = [NSMutableArray arrayWithCapacity:stops.count];
        for (id stop in stops) {
            if (CFGetTypeID((__bridge CFTypeRef)stop) != CGColorGetTypeID()) break;
            CGFloat alpha = CGColorGetAlpha((__bridge CGColorRef)stop);
            [dark addObject:(__bridge id)[bg colorWithAlphaComponent:alpha].CGColor];
        }
        if (dark.count == stops.count && ![stops isEqual:dark]) {
            objc_setAssociatedObject(gradient, &kDKSearchOrigLayerGradColorsKey, stops, OBJC_ASSOCIATION_COPY_NONATOMIC);
            objc_setAssociatedObject(gradient, &kDKSearchAppliedLayerGradColorsKey, dark, OBJC_ASSOCIATION_COPY_NONATOMIC);
            DKSearchTrackThemedLayer(gradient);
            gradient.colors = dark;
            [gradient removeAnimationForKey:@"colors"];
        }
    }
    CALayer *shield = DKSearchObjProperty(fold, @"shieldLayer");
    if (shield.backgroundColor) {
        CGFloat alpha = CGColorGetAlpha(shield.backgroundColor);
        DKSearchSetTrackedLayerBg(shield, [bg colorWithAlphaComponent:alpha]);
        [shield removeAnimationForKey:@"backgroundColor"];
    }
    DKSearchApplyDarkSubtree(fold, bg, CGRectGetWidth(fold.bounds), NO, 0);
    [CATransaction commit];
    syncing = NO;
}

%group DKSearchFoldSkin
%hook AWESearchFoldGradientIconView
- (void)updateGradientColorLayer {
    %orig;
    DKSearchSyncFold((UIView *)self);
}
- (void)updateButtonLayer {
    %orig;
    DKSearchSyncFold((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    DKSearchSyncFold((UIView *)self);
}
%end
%end

static void DKSearchSyncMountedCachalotCard(UIView *card) {
    if (!card || gDKSearchThemeMutating) return;
    UIViewController *owner = DKSearchOwningSearchVC(card);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKSearchSyncCachalotCardContainer(card, DKSearchEffectiveDarkForVC(owner, card));
    [CATransaction commit];
}

%group DKSearchCachalotCardSkin
%hook AWESearchCachalotGeneralCardContainerView
- (void)layoutSubviews {
    %orig;
    DKSearchSyncMountedCachalotCard((UIView *)self);
}
%end
%end

%group DKSearchCachalotCardQualityBg
%hook AWESearchCachalotGeneralCardContainerView
- (void)qualityStyleBackground {
    %orig;
    DKSearchSyncMountedCachalotCard((UIView *)self);
}
%end
%end

%group DKSearchCachalotCardRectBg
%hook AWESearchCachalotGeneralCardContainerView
- (void)rectangleBackground {
    %orig;
    DKSearchSyncMountedCachalotCard((UIView *)self);
}
%end
%end

%group DKSearchCachalotCardThemeChange
%hook AWESearchCachalotGeneralCardContainerView
- (void)themeDidChange:(id)arg0 {
    %orig;
    DKSearchSyncMountedCachalotCard((UIView *)self);
}
%end
%end

%group DKSearchBackgroundSkin
%hook AWESearchBackgroundView
- (void)layoutSubviews {
    %orig;
    DKSearchSyncMountedSkin((id)self);
}
%end
%hook AWESearchBackgroundColorView
- (void)updateWithModel:(id)model {
    %orig;
    DKSearchSyncMountedSkin([(UIView *)self superview]);
}
%end
%hook AWESearchFloatingBackgroundView
- (void)layoutSubviews {
    %orig;
    DKSearchSyncMountedSkin((id)self);
}
%end
%end

%group DKSearchDarkTheme
%hook AWESearchViewController
- (UIStatusBarStyle)preferredStatusBarStyle {
    UIViewController *vc = (UIViewController *)self;
    if (!DKAppearanceFollowsDouyin()) {
        return DKSearchEffectiveDarkForVC(vc, vc.viewIfLoaded)
            ? UIStatusBarStyleLightContent : UIStatusBarStyleDarkContent;
    }
    return %orig;
}
- (UIViewController *)childViewControllerForStatusBarStyle {
    if (!DKAppearanceFollowsDouyin()) {
        return nil;
    }
    return %orig;
}
- (void)viewDidLoad {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderForVC(vc);
    DKSearchSyncVCGlass(vc);
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchFastHeaderSyncOnPopIfEligible(vc);
    DKSearchSyncVCGlass(vc);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchSyncVCGlass(vc);
    DKSearchScheduleCoalescedDarkPass(vc);
}
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchSyncPageBackground(vc);
    if (vc.navigationController.transitionCoordinator != nil) {
        return;
    }
    DKSearchSyncVCGlass(vc);
}
- (void)setTopBarBackgroundViewIfNeed {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchScheduleCoalescedDarkPass(vc);
}
- (void)p_updatePageBackgroundColor {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchScheduleCoalescedDarkPass(vc);
}
- (void)updateSearchTheme {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchScheduleCoalescedDarkPass(vc);
}
- (void)handleUIThemeChangeNotification:(id)note {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchScheduleCoalescedDarkPass(vc);
}
- (void)configNewSearchTheme:(unsigned long long)theme {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchScheduleCoalescedDarkPass(vc);
}
- (void)configSearchTopBarTheme:(unsigned long long)theme {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchScheduleCoalescedDarkPass(vc);
}
- (void)configNewSearchBarAreaWithTheme:(unsigned long long)theme {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchScheduleCoalescedDarkPass(vc);
}
%end

%hook AWESearchMultilayerViewController
- (void)awesearch_addViewController:(id)child viewControllerLayoutBlock:(id)block needTriggerLifeCycleMethod:(BOOL)trigger {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if ([vc isKindOfClass:NSClassFromString(@"AWESearchViewController")]) {
        if ([child isKindOfClass:UIViewController.class]) DKSearchSyncPageBackground(child);
        DKSearchScheduleCoalescedDarkPass(vc);
    }
}
- (void)awesearch_showViewController:(id)child viewControllerLayoutBlock:(id)block withAnimationType:(long long)type completion:(id)comp {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if ([vc isKindOfClass:NSClassFromString(@"AWESearchViewController")]) {
        if ([child isKindOfClass:UIViewController.class]) DKSearchSyncPageBackground(child);
        DKSearchScheduleCoalescedDarkPass(vc);
    }
}
%end

%hook AWESearchMiddleBaseViewController
- (UIStatusBarStyle)preferredStatusBarStyle {
    UIViewController *vc = (UIViewController *)self;
    if (!DKAppearanceFollowsDouyin()) {
        return DKSearchEffectiveDarkForVC(vc, vc.viewIfLoaded)
            ? UIStatusBarStyleLightContent : UIStatusBarStyleDarkContent;
    }
    return %orig;
}
- (void)viewDidLoad {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderInView(vc.viewIfLoaded, 0);
    if ([vc.parentViewController isKindOfClass:NSClassFromString(@"AWESearchViewController")]) {
        DKSearchSyncVCGlass(vc.parentViewController);
    }
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if ([vc.parentViewController isKindOfClass:NSClassFromString(@"AWESearchViewController")]) {
        UIViewController *parent = vc.parentViewController;
        if (parent.navigationController.transitionCoordinator != nil || vc.transitionCoordinator != nil) {
            return;
        }
        DKSearchFastHeaderSyncOnPopIfEligible(parent);
        DKSearchSyncVCGlass(parent);
        return;
    }
    if (vc.navigationController.transitionCoordinator != nil || vc.transitionCoordinator != nil) return;
    DKSearchUnifyDarkHeaderInView(vc.viewIfLoaded, 0);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    UIViewController *owner = DKSearchOwningSearchVC(vc.viewIfLoaded);
    if (owner) DKSearchScheduleCoalescedDarkPass(owner);
    else DKSearchUnifyDarkHeaderInView(vc.viewIfLoaded, 0);
}
%end
%end

// 与侧栏、商城、收藏共用挂载回调，其他页面不再重复查询响应链。
void DKSearchApplyMountedCellTheme(UIView *cell) {
    if (gDKSearchThemeMutating || DKPluginInterfaceStyle(cell) != UIUserInterfaceStyleDark) return;
    if ([cell isKindOfClass:NSClassFromString(@"AWEDCFeedBaseCell")]) return; // 双列在 willDisplayCell 读取绑定后的内容。
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKSearchApplyDarkSubtree(cell, DKSearchUnifiedDarkColor(), CGRectGetWidth(cell.window.bounds), NO, 1);
    [CATransaction commit];
}

#pragma mark - 搜索结果页右下角 AI 追问悬浮圆钮与输入条开关

static NSHashTable<UIView *> *gDKSearchMultiRoundAIViews = nil;
static char kDKSearchAISavedHiddenKey;
static char kDKSearchAISavedAlphaKey;
static char kDKSearchAISuppressedKey, kDKSearchAIInteractionKey;
static BOOL gDKSearchApplyingAIState = NO;

static void DKSearchRegisterMultiRoundAIView(UIView *view) {
    if (!view) return;
    if (!gDKSearchMultiRoundAIViews) {
        gDKSearchMultiRoundAIViews = [NSHashTable weakObjectsHashTable];
    }
    [gDKSearchMultiRoundAIViews addObject:view];
}

static void DKSearchDismissMultiRoundAIActiveState(UIView *view) {
    if (!view) return;
    SEL cancelHintSel = NSSelectorFromString(@"cancelFlowerHintAnimation");
    if ([view respondsToSelector:cancelHintSel]) {
        ((void (*)(id, SEL))objc_msgSend)(view, cancelHintSel);
    }
    SEL cancelExpandSel = NSSelectorFromString(@"cancelFirstRoundExpansion");
    if ([view respondsToSelector:cancelExpandSel]) {
        ((void (*)(id, SEL))objc_msgSend)(view, cancelExpandSel);
    }
    SEL dismissSel = NSSelectorFromString(@"dismissInput");
    UIView *textView = DKSearchObjProperty(view, @"inputTextView");
    if ([textView isKindOfClass:UIView.class] && textView.isFirstResponder) {
        if ([view respondsToSelector:dismissSel]) {
            ((void (*)(id, SEL))objc_msgSend)(view, dismissSel);
        }
        [view endEditing:YES];
    }
}

static void DKSearchSyncMultiRoundAIView(UIView *view) {
    if (!view || gDKSearchApplyingAIState) return;
    DKSearchRegisterMultiRoundAIView(view);
    BOOL removeAI = DKPrefBool(DKKeySearchRemoveAIButton);
    BOOL suppressed = [objc_getAssociatedObject(view, &kDKSearchAISuppressedKey) boolValue];

    if (removeAI) {
        if (!suppressed) {
            if (!objc_getAssociatedObject(view, &kDKSearchAISavedHiddenKey)) {
                objc_setAssociatedObject(view, &kDKSearchAISavedHiddenKey, @(view.isHidden),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (!objc_getAssociatedObject(view, &kDKSearchAISavedAlphaKey)) {
                objc_setAssociatedObject(view, &kDKSearchAISavedAlphaKey, @(view.alpha),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            objc_setAssociatedObject(view, &kDKSearchAISuppressedKey, @YES,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        BOOL prevGuard = gDKSearchApplyingAIState;
        gDKSearchApplyingAIState = YES;
        if (!objc_getAssociatedObject(view, &kDKSearchAIInteractionKey)) {
            objc_setAssociatedObject(view, &kDKSearchAIInteractionKey, @(view.userInteractionEnabled), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!suppressed || !view.hidden || view.alpha > 0) DKSearchDismissMultiRoundAIActiveState(view);
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (!view.isHidden) view.hidden = YES;
        if (view.alpha != 0.0) view.alpha = 0.0;
        if (view.userInteractionEnabled) view.userInteractionEnabled = NO;
        [CATransaction commit];
        gDKSearchApplyingAIState = prevGuard;
    } else if (suppressed) {
        NSNumber *savedHidden = objc_getAssociatedObject(view, &kDKSearchAISavedHiddenKey);
        NSNumber *savedAlpha = objc_getAssociatedObject(view, &kDKSearchAISavedAlphaKey);
        objc_setAssociatedObject(view, &kDKSearchAISuppressedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kDKSearchAISavedHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kDKSearchAISavedAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        BOOL prevGuard = gDKSearchApplyingAIState;
        gDKSearchApplyingAIState = YES;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        NSNumber *interaction = objc_getAssociatedObject(view, &kDKSearchAIInteractionKey);
        if (interaction) view.userInteractionEnabled = interaction.boolValue;
        objc_setAssociatedObject(view, &kDKSearchAIInteractionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.alpha = savedAlpha ? savedAlpha.doubleValue : 1.0;
        view.hidden = savedHidden ? savedHidden.boolValue : NO;
        [CATransaction commit];
        gDKSearchApplyingAIState = prevGuard;
        [view setNeedsLayout];
    }
}

static void DKSearchCollectMultiRoundAIViewsInTree(UIView *root, Class targetCls, NSUInteger depth) {
    if (!root || !targetCls || depth > 18) return;
    if ([root isKindOfClass:targetCls]) {
        DKSearchRegisterMultiRoundAIView(root);
        return;
    }
    for (UIView *sub in root.subviews) {
        DKSearchCollectMultiRoundAIViewsInTree(sub, targetCls, depth + 1);
    }
}

void DKSearchMultiRoundAIRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKSearchMultiRoundAIRefresh(); });
        return;
    }
    Class targetCls = NSClassFromString(@"AWESearchGeneralMultiRoundInputView");
    if (targetCls) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *win in ((UIWindowScene *)scene).windows) {
                DKSearchCollectMultiRoundAIViewsInTree(win, targetCls, 0);
            }
        }
    }
    for (UIView *view in gDKSearchMultiRoundAIViews.allObjects) {
        DKSearchSyncMultiRoundAIView(view);
        [view.superview setNeedsLayout];
    }
}

// 41.6 还会通过四参数的进度过渡把「继续追问」重新挂到结果容器。
%group DKSearchFlowerTransition
%hook DKSearchMultiRoundInputView
- (void)transitionToStatus:(unsigned long long)status duration:(double)duration
                   options:(unsigned long long)options switchProgress:(double)progress {
    %orig;
    DKSearchSyncMultiRoundAIView((UIView *)self);
}
%end
%end

%group DKSearchMultiRoundAI
%hook DKSearchMultiRoundInputView

- (id)initWithFrame:(CGRect)frame {
    UIView *v = (UIView *)%orig;
    if (v) {
        DKSearchSyncMultiRoundAIView(v);
    }
    return v;
}

- (void)didMoveToSuperview {
    %orig;
    DKSearchSyncMultiRoundAIView((UIView *)self);
}

- (void)didMoveToWindow {
    %orig;
    DKSearchSyncMultiRoundAIView((UIView *)self);
}

- (void)layoutSubviews {
    %orig;
    if (DKPrefBool(DKKeySearchRemoveAIButton)) {
        DKSearchSyncMultiRoundAIView((UIView *)self);
    }
}

- (void)setHidden:(BOOL)hidden {
    if (!gDKSearchApplyingAIState) {
        objc_setAssociatedObject(self, &kDKSearchAISavedHiddenKey, @(hidden),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (DKPrefBool(DKKeySearchRemoveAIButton)) {
        objc_setAssociatedObject(self, &kDKSearchAISuppressedKey, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        %orig(YES);
        return;
    }
    %orig(hidden);
}

- (void)setAlpha:(CGFloat)alpha {
    if (!gDKSearchApplyingAIState) {
        objc_setAssociatedObject(self, &kDKSearchAISavedAlphaKey, @(alpha),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (DKPrefBool(DKKeySearchRemoveAIButton)) {
        objc_setAssociatedObject(self, &kDKSearchAISuppressedKey, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        %orig(0.0);
        return;
    }
    %orig(alpha);
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (DKPrefBool(DKKeySearchRemoveAIButton)) return NO;
    return %orig;
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (DKPrefBool(DKKeySearchRemoveAIButton)) return nil;
    return %orig;
}

%end
%end

%group DKSearchMultiRoundAIExtra
%hook DKSearchMultiRoundInputView

- (void)transitionToStatus:(unsigned long long)status duration:(double)duration options:(unsigned long long)options {
    %orig;
    if (DKPrefBool(DKKeySearchRemoveAIButton)) {
        DKSearchSyncMultiRoundAIView((UIView *)self);
    }
}

- (BOOL)showFlowerHintText:(id)text sendEnabled:(BOOL)sendEnabled ownerID:(id)ownerID completion:(id)completion {
    if (DKPrefBool(DKKeySearchRemoveAIButton)) {
        DKSearchSyncMultiRoundAIView((UIView *)self);
        return NO;
    }
    return %orig;
}

%end
%end

%group DKSearchMultiRoundAICachalot
%hook DKSearchCachalotVC

- (double)p_contentInsetBottomForMultiRoundInputView:(id)inputView {
    if (DKPrefBool(DKKeySearchRemoveAIButton)) return 0.0;
    return %orig;
}

- (id)p_visibleMultiRoundInputViewForAIRoundHistoryWords {
    if (DKPrefBool(DKKeySearchRemoveAIButton)) return nil;
    return %orig;
}

- (BOOL)p_shouldExpandFirstRoundInputWithModel:(id)model fromHistoryMultiRound:(BOOL)fromHistory {
    if (DKPrefBool(DKKeySearchRemoveAIButton)) return NO;
    return %orig;
}

%end
%end

%group DKSearchCustomBarGlass
%hook DKCustomSearchBarView
- (void)layoutSubviews {
    %orig;
    UIView *bar = (UIView *)self;
    if (DKSearchHasActiveNavigationTransition(bar)) return;
    DKSearchSyncStandaloneSearchBarGlass(bar);
    if (bar.window && DKSearchEffectiveDarkForVC(DKSearchOwningSearchVC(bar), bar)) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        DKSearchApplyDarkSubtree(bar, DKSearchUnifiedDarkColor(), CGRectGetWidth(bar.window.bounds), YES, 0);
        [CATransaction commit];
    }
}
- (void)didMoveToWindow {
    %orig;
    UIView *bar = (UIView *)self;
    if (DKSearchHasActiveNavigationTransition(bar)) return;
    if (bar.window) {
        DKSearchSyncStandaloneSearchBarGlass(bar);
        if (DKSearchEffectiveDarkForVC(DKSearchOwningSearchVC(bar), bar)) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            DKSearchApplyDarkSubtree(bar, DKSearchUnifiedDarkColor(), CGRectGetWidth(bar.window.bounds), YES, 0);
            [CATransaction commit];
        }
    }
}
%end
%end

void DKSearchInstallNativeHooks(void) {
    DKPlaybackInstallPauseTagHooks();
    static BOOL ranksInstalled, voiceInstalled, darkThemeInstalled;
    Class ranks = NSClassFromString(@"AWESearchMiddleNATabViewComponent");
    if (!ranksInstalled && class_getClassMethod(ranks, @selector(filerTabDataModel:))) {
        %init(DKSearchRanks);
        ranksInstalled = YES;
    }
    Class voice = NSClassFromString(@"AWEVoiceSearchManager");
    if (!voiceInstalled && class_getInstanceMethod(voice, @selector(shouldHiddenWithPagePositionType:)) &&
        class_getInstanceMethod(voice, @selector(isVoiceSearchMiddlePagePosition:)) &&
        class_getInstanceMethod(voice, @selector(isVoiceSearchSugPagePosition:))) {
        %init(DKSearchVoice);
        voiceInstalled = YES;
    }
    if (!darkThemeInstalled && (NSClassFromString(@"AWESearchViewController") || NSClassFromString(@"AWESearchMiddleBaseViewController"))) {
        %init(DKSearchDarkTheme);
        darkThemeInstalled = YES;
    }
    static BOOL fieldMotion, topMotion, resultsMotion;
    Class search = NSClassFromString(@"AWESearchViewController");
    if (!fieldMotion && class_getInstanceMethod(search, @selector(searchBarTextDidBeginEditing:))
        && class_getInstanceMethod(search, @selector(searchBarTextDidEndEditing:))
        && class_getInstanceMethod(search, @selector(searchBar:textDidChange:))) {
        %init(DKSearchFieldMotion);
        fieldMotion = YES;
    }
    if (!topMotion && class_getInstanceMethod(search, @selector(searchTopBarDidBeginEditing:))
        && class_getInstanceMethod(search, @selector(searchTopBarDidEndEditing:))
        && class_getInstanceMethod(search, @selector(searchTopBarTextDidChange:))) {
        %init(DKSearchTopMotion);
        topMotion = YES;
    }
    if (!resultsMotion && NSClassFromString(@"AWESearchResultViewController")) {
        %init(DKSearchResultsMotion);
        resultsMotion = YES;
    }
    static BOOL repeatInstalled, suggestionsInstalled, gradientInstalled;
    if (!gradientInstalled && class_getInstanceMethod(NSClassFromString(@"AWESearchMiddleFeedViewController"),
                                                     @selector(p_shouldShowTopGradientDecoration))) {
        %init(DKSearchMiddleGradient);
        gradientInstalled = YES;
    }
    if (!repeatInstalled && class_getInstanceMethod(NSClassFromString(@"AWEGeneralSearchCachalotViewController"),
                                                   @selector(p_shouldHidePreviousResultsForRepeatSearchWithEnterFrom:))) {
        %init(DKSearchRepeatResults);
        repeatInstalled = YES;
    }
    if (!suggestionsInstalled && class_getInstanceMethod(search, @selector(showSearchSugViewControllerWithKeyKeyword:))) {
        %init(DKSearchSuggestions);
        suggestionsInstalled = YES;
    }
    static BOOL loadingInstalled, middleGridInstalled, gridThemeInstalled, skinInstalled;
    static BOOL resultPagerInstalled, resultCanvasInstalled, resultListInstalled, loadingCanvasInstalled;
    Class results = NSClassFromString(@"AWEGeneralSearchCachalotViewController");
    if (!loadingInstalled && results) {
        %init(DKSearchLoadingBackground);
        if (class_getInstanceMethod(results, @selector(p_updateLoadingView))) {
            %init(DKSearchLoadingUpdate);
        }
        loadingInstalled = YES;
    }
    if (!resultPagerInstalled && NSClassFromString(@"AWESearchSlidingScrollView")) {
        %init(DKSearchResultPager);
        resultPagerInstalled = YES;
    }
    if (!resultCanvasInstalled && NSClassFromString(@"SearchCachalotView")) {
        %init(DKSearchResultCanvas);
        resultCanvasInstalled = YES;
    }
    if (!resultListInstalled && resultCanvasInstalled &&
        [NSClassFromString(@"CachalotCollectionView") isSubclassOfClass:UICollectionView.class]) {
        %init(DKSearchResultList);
        resultListInstalled = YES;
    }
    Class loadingCanvas = NSClassFromString(@"AWESeachFullPageLoadingView") ?: NSClassFromString(@"AWESearchFullPageLoadingView");
    if (!loadingCanvasInstalled && loadingCanvas) {
        %init(DKSearchLoadingCanvas, DKSearchLoadingCanvasTarget = loadingCanvas);
        loadingCanvasInstalled = YES;
    }
    if (!middleGridInstalled && class_getInstanceMethod(NSClassFromString(@"AWEDCFeedListViewController"), @selector(collectionView:willDisplayCell:forItemAtIndexPath:))) {
        %init(DKSearchMiddleGrid);
        middleGridInstalled = YES;
    }
    if (!gridThemeInstalled && class_getInstanceMethod(NSClassFromString(@"AWEDCFeedBaseCell"), @selector(updateColorWithTheme:))) {
        %init(DKSearchGridTheme);
        gridThemeInstalled = YES;
    }
    if (!skinInstalled && NSClassFromString(@"AWESearchBackgroundView") && NSClassFromString(@"AWESearchFloatingBackgroundView")
        && class_getInstanceMethod(NSClassFromString(@"AWESearchBackgroundColorView"), @selector(updateWithModel:))) {
        %init(DKSearchBackgroundSkin);
        skinInstalled = YES;
    }
    static BOOL cachalotCardSkinInstalled;
    Class cachalotCardCls = NSClassFromString(@"AWESearchCachalotGeneralCardContainerView");
    if (!cachalotCardSkinInstalled && cachalotCardCls) {
        %init(DKSearchCachalotCardSkin);
        if (class_getInstanceMethod(cachalotCardCls, @selector(qualityStyleBackground))) {
            %init(DKSearchCachalotCardQualityBg);
        }
        if (class_getInstanceMethod(cachalotCardCls, @selector(rectangleBackground))) {
            %init(DKSearchCachalotCardRectBg);
        }
        if (class_getInstanceMethod(cachalotCardCls, @selector(themeDidChange:))) {
            %init(DKSearchCachalotCardThemeChange);
        }
        cachalotCardSkinInstalled = YES;
    }
    static BOOL customBarGlassInstalled;
    Class customBarCls = NSClassFromString(@"AWECustomSearchBar");
    if (!customBarGlassInstalled && customBarCls) {
        %init(DKSearchCustomBarGlass, DKCustomSearchBarView=customBarCls);
        customBarGlassInstalled = YES;
    }
    static BOOL foldInstalled;
    Class fold = NSClassFromString(@"AWESearchFoldGradientIconView");
    if (!foldInstalled && class_getInstanceMethod(fold, @selector(updateGradientColorLayer))
        && class_getInstanceMethod(fold, @selector(updateButtonLayer))) {
        %init(DKSearchFoldSkin);
        foldInstalled = YES;
    }
    static BOOL multiRoundAIInstalled, multiRoundAIExtraInstalled, multiRoundCachalotInstalled;
    Class multiRoundCls = NSClassFromString(@"AWESearchGeneralMultiRoundInputView");
    if (!multiRoundAIInstalled && multiRoundCls) {
        %init(DKSearchMultiRoundAI, DKSearchMultiRoundInputView=multiRoundCls);
        multiRoundAIInstalled = YES;
        if (class_getInstanceMethod(multiRoundCls, @selector(transitionToStatus:duration:options:switchProgress:))) {
            %init(DKSearchFlowerTransition, DKSearchMultiRoundInputView=multiRoundCls);
        }
        if (!multiRoundAIExtraInstalled
            && class_getInstanceMethod(multiRoundCls, @selector(transitionToStatus:duration:options:))
            && class_getInstanceMethod(multiRoundCls, @selector(showFlowerHintText:sendEnabled:ownerID:completion:))) {
            %init(DKSearchMultiRoundAIExtra, DKSearchMultiRoundInputView=multiRoundCls);
            multiRoundAIExtraInstalled = YES;
        }
        if (DKPrefBool(DKKeySearchRemoveAIButton)) {
            DKSearchMultiRoundAIRefresh();
        }
    }
    Class cachalotCls = NSClassFromString(@"AWEGeneralSearchCachalotViewController");
    if (!multiRoundCachalotInstalled && cachalotCls
        && class_getInstanceMethod(cachalotCls, @selector(p_contentInsetBottomForMultiRoundInputView:))
        && class_getInstanceMethod(cachalotCls, @selector(p_visibleMultiRoundInputViewForAIRoundHistoryWords))
        && class_getInstanceMethod(cachalotCls, @selector(p_shouldExpandFirstRoundInputWithModel:fromHistoryMultiRound:))) {
        %init(DKSearchMultiRoundAICachalot, DKSearchCachalotVC=cachalotCls);
        multiRoundCachalotInstalled = YES;
    }
}

%ctor {
    %init(DKSearchSources);
    // 统一由 DKInstagramSystemThemeSync 分发外观变化。
}
