//
//  DKChatInputLayout.m
//  DYKiller
//
//  聊天输入区的悬浮布局：行内几何、文字区 inset 的计算与回写、收起态下沉，以及「行几何 → 文字区 → 玻璃」的单一同步入口。
//

#import "DKChatInputLayout.h"
#import "DKChatInput.h"
#import "DKChatInputGlass.h"
#import "DKInstagramSystemThemeSync.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

const CGFloat kDKChatRowGap = 8.0;
const CGFloat kDKChatButtonDiameter = 44.0;
const CGFloat kDKChatCapsuleTextPadding = 12.0;
const CGFloat kDKChatPanelInset = 8.0;
const CGFloat kDKChatPanelRadius = 22.0;
const CGFloat kDKChatFoldedSink = 16.0;

static BOOL gDKChatSyncing;

#pragma mark - 几何

DKChatRowFrames DKChatRowFramesMake(CGRect band, NSUInteger leftCount, NSUInteger rightCount) {
    DKChatRowFrames frames = {0};
    if (CGRectIsEmpty(band) || leftCount > DKChatRowLeftLimit || rightCount > DKChatRowRightLimit) return frames;
    CGFloat diameter = MIN(CGRectGetHeight(band), kDKChatButtonDiameter);
    if (diameter <= 0.0) return frames;
    CGFloat top = CGRectGetMaxY(band) - diameter;
    for (NSUInteger index = 0; index < leftCount; index++) {
        frames.left[index] = CGRectMake(CGRectGetMinX(band) + index * (diameter + kDKChatRowGap), top, diameter, diameter);
    }
    for (NSUInteger index = 0; index < rightCount; index++) {
        CGFloat x = CGRectGetMaxX(band) - (rightCount - index) * diameter - (rightCount - 1 - index) * kDKChatRowGap;
        frames.right[index] = CGRectMake(x, top, diameter, diameter);
    }
    frames.leftCount = leftCount;
    frames.rightCount = rightCount;
    CGFloat capsuleX = leftCount > 0 ? CGRectGetMaxX(frames.left[leftCount - 1]) + kDKChatRowGap : CGRectGetMinX(band);
    CGFloat capsuleRight = rightCount > 0 ? CGRectGetMinX(frames.right[0]) - kDKChatRowGap : CGRectGetMaxX(band);
    frames.capsule = CGRectMake(capsuleX, CGRectGetMinY(band), MAX(0.0, capsuleRight - capsuleX), CGRectGetHeight(band));
    return frames;
}

static NSArray<UIView *> *DKChatShownButtons(id layout, const char *ivar, UIView *elements) {
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    for (UIView *button in DKChatInputObjectIvar(layout, ivar)) {
        if (![button isKindOfClass:UIView.class] || button.hidden || button.alpha < 0.01
            || ![button isDescendantOfView:elements]) continue;
        [buttons addObject:button];
    }
    return buttons;
}

void DKChatInputRowButtons(id layout, NSArray<UIView *> **left, NSArray<UIView *> **right) {
    UIView *elements = DKChatInputObjectIvar(layout, "_inputBarElementContainer");
    if (left) *left = DKChatShownButtons(layout, "_leftButtons", elements);
    if (right) *right = DKChatShownButtons(layout, "_rightButtons", elements);
}

BOOL DKChatInputRowFrames(id layout, DKChatRowFrames *frames) {
    UIView *elements = DKChatInputObjectIvar(layout, "_inputBarElementContainer");
    UIView *plate = DKChatInputObjectIvar(layout, "_textViewBackgroundView");
    if (!elements || !plate || CGRectIsEmpty(plate.bounds)) return NO;
    NSArray<UIView *> *left, *right;
    DKChatInputRowButtons(layout, &left, &right);
    *frames = DKChatRowFramesMake([plate convertRect:plate.bounds toView:elements], left.count, right.count);
    return !CGRectIsEmpty(frames->capsule);
}

static UIView *DKChatGrowingTextView(id layout) {
    return DKChatInputObjectIvar(DKChatInputComponent(layout, @"IESIMInputTextComponent"), "_textView");
}

UIEdgeInsets DKChatInputTextInsets(id layout, UIView *growing, UIEdgeInsets native) {
    if (!layout || !growing || growing != DKChatGrowingTextView(layout)
        || !DKChatInputGlassWanted(DKChatInputController(layout))) return native;
    UIView *elements = DKChatInputObjectIvar(layout, "_inputBarElementContainer");
    UITextView *text = DKChatInputObjectIvar(growing, "internalTextView");
    DKChatRowFrames frames;
    if (!text || ![growing isDescendantOfView:elements] || !DKChatInputRowFrames(layout, &frames)) return native;
    // 文字首字的横向起点 = 内部文字视图 x + 行片段留白 + 容器左内边距，右侧对称。
    CGRect capsule = [elements convertRect:frames.capsule toView:growing];
    CGFloat padding = text.textContainer.lineFragmentPadding;
    UIEdgeInsets insets = native;
    insets.left = CGRectGetMinX(capsule) + kDKChatCapsuleTextPadding - padding - text.textContainerInset.left;
    insets.right = CGRectGetWidth(growing.bounds) - CGRectGetMaxX(capsule) + kDKChatCapsuleTextPadding
        - padding - text.textContainerInset.right;
    return insets;
}

CGRect DKChatInputFoldedFrame(id layout, CGRect native) {
    UIViewController *input = DKChatInputController(layout);
    if (!DKChatInputGlassWanted(input)) return native;
    // 原生 y = 父视图高 − 行高 − 底部让位，让位量由父视图高与 frame 底边反推；没有让位的机型不下沉。
    CGFloat bottomOffset = CGRectGetHeight(input.view.superview.bounds) - CGRectGetMaxY(native);
    native.origin.y += MIN(kDKChatFoldedSink, MAX(0.0, bottomOffset));
    return native;
}

UIWindowScene *DKChatInputScene(UIViewController *input) {
    for (UIViewController *node = input; node; node = node.parentViewController) {
        UIWindowScene *scene = node.viewIfLoaded.window.windowScene;
        if (scene) return scene;
    }
    return nil;
}

@interface DKChatWallpaperDimView : UIView
@end
@implementation DKChatWallpaperDimView
@end

static char kDKChatWallpaperDimViewKey;
static char kDKChatSavedHostBgKey;
static char kDKChatAppliedHostBgKey;
static char kDKChatSavedFgColorKey;
static char kDKChatAppliedFgColorKey;
static char kDKChatSavedTintColorKey;
static char kDKChatAppliedTintColorKey;
static char kDKChatSavedBtnImgKey;
static char kDKChatAppliedBtnImgKey;
static char kDKChatIconMonoAnalyzedKey;
static char kDKChatIconWhiteCacheKey;
static char kDKChatIconDarkCacheKey;

static BOOL DKChatImageIsMonochrome(UIImage *image, BOOL checkDark) {
    if (!image || !image.CGImage) return NO;
    NSNumber *cached = objc_getAssociatedObject(image, &kDKChatIconMonoAnalyzedKey);
    if (cached) {
        int code = cached.intValue; // 1 = dark mono, 2 = light mono, 0 = colorful
        return checkDark ? (code == 1) : (code == 2);
    }
    const size_t side = 16;
    uint8_t rgba[16 * 16 * 4];
    memset(rgba, 0, sizeof(rgba));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(rgba, side, side, 8, side * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return NO;
    CGContextDrawImage(ctx, CGRectMake(0, 0, side, side), image.CGImage);
    CGContextRelease(ctx);

    NSUInteger opaqueCount = 0, darkNeutral = 0, lightNeutral = 0;
    for (size_t i = 0; i < side * side; i++) {
        uint8_t a = rgba[i * 4 + 3];
        if (a < 28) continue;
        opaqueCount++;
        CGFloat af = (CGFloat)a / 255.0;
        CGFloat r = MIN(1.0, ((CGFloat)rgba[i * 4 + 0] / 255.0) / af);
        CGFloat g = MIN(1.0, ((CGFloat)rgba[i * 4 + 1] / 255.0) / af);
        CGFloat b = MIN(1.0, ((CGFloat)rgba[i * 4 + 2] / 255.0) / af);
        CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
        if ((mx - mn) <= 0.15) {
            if (mx <= 0.42) darkNeutral++;
            else if (mn >= 0.65) lightNeutral++;
        }
    }
    int code = 0;
    if (opaqueCount >= 3) {
        if (((double)darkNeutral / (double)opaqueCount) >= 0.80) code = 1;
        else if (((double)lightNeutral / (double)opaqueCount) >= 0.80) code = 2;
    }
    objc_setAssociatedObject(image, &kDKChatIconMonoAnalyzedKey, @(code), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return checkDark ? (code == 1) : (code == 2);
}

static UIImage *DKChatTintedMonochromeIcon(UIImage *orig, BOOL toWhite) {
    if (!orig) return nil;
    const void *cacheKey = toWhite ? &kDKChatIconWhiteCacheKey : &kDKChatIconDarkCacheKey;
    UIImage *cached = objc_getAssociatedObject(orig, cacheKey);
    if (cached) return cached;
    CGSize sz = orig.size;
    if (sz.width <= 0.5 || sz.height <= 0.5) return nil;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = orig.scale > 0 ? orig.scale : UIScreen.mainScreen.scale;
    fmt.opaque = NO;
    UIImage *tmpl = [orig imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    UIColor *fill = toWhite
        ? [UIColor colorWithWhite:1.0 alpha:0.93]
        : [UIColor colorWithRed:0.086 green:0.094 blue:0.137 alpha:0.92];
    UIImage *outImg = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt]
        imageWithActions:^(__unused UIGraphicsImageRendererContext *rc) {
            [fill set];
            [tmpl drawInRect:CGRectMake(0.0, 0.0, sz.width, sz.height)];
        }];
    outImg = [outImg imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    if (outImg) {
        objc_setAssociatedObject(outImg, &kDKChatIconMonoAnalyzedKey, @(toWhite ? 2 : 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(orig, cacheKey, outImg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return outImg;
}

static UIColor *DKChatMapCapsuleForegroundColor(UIColor *color, UITraitCollection *traits, BOOL dark, BOOL isPlaceholder) {
    if (![color isKindOfClass:UIColor.class]) return nil;
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![resolved getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat w = 0;
        if (![resolved getWhite:&w alpha:&a]) return nil;
        r = g = b = w;
    }
    if (a < 0.12) return nil;
    CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
    if ((mx - mn) > 0.16) return nil;
    CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    if (dark && lum < 0.50) {
        if (isPlaceholder || a < 0.65 || lum > 0.24) {
            return [UIColor colorWithWhite:1.0 alpha:0.56];
        }
        return [UIColor colorWithWhite:1.0 alpha:0.95];
    }
    if (!dark && lum > 0.58) {
        CGFloat outA = (isPlaceholder || a < 0.65) ? 0.48 : 0.92;
        return [UIColor colorWithRed:0.086 green:0.094 blue:0.137 alpha:outA];
    }
    return nil;
}

static void DKChatSyncCapsuleForegroundTree(UIView *root, BOOL active, BOOL dark, int depth) {
    if (!root || depth > 8) return;
    if ([root isKindOfClass:UIVisualEffectView.class]) return;
    NSString *cls = NSStringFromClass(root.class);
    // 保留消息列表面板内表情缩略图与在线绿点不动，仅处理顶栏与输入栏胶囊内的前景文字和单色图标
    if ([cls containsString:@"AWEIMEmoticonPanel"] || [cls containsString:@"AWEIMActiveUserIndicativeView"]
        || [cls containsString:@"DUXBadge"]) {
        return;
    }
    if (depth > 0 && root.backgroundColor) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if ([[root.backgroundColor resolvedColorWithTraitCollection:root.traitCollection] getRed:&r green:&g blue:&b alpha:&a]
            && a >= 0.40 && (MAX(r, MAX(g, b)) - MIN(r, MIN(g, b))) > 0.20) {
            // 彩色实底发送按钮内部白字保持原生
            return;
        }
    }

    if ([root isKindOfClass:UILabel.class]) {
        UILabel *lbl = (UILabel *)root;
        UIColor *cur = lbl.textColor;
        UIColor *prev = objc_getAssociatedObject(lbl, &kDKChatAppliedFgColorKey);
        BOOL still = (prev && cur && [cur isEqual:prev]);
        UIColor *orig = still ? objc_getAssociatedObject(lbl, &kDKChatSavedFgColorKey) : cur;
        BOOL isPlaceholder = ([cls containsString:@"Placeholder"]
                              || [lbl.text containsString:@"发消息"]);
        UIColor *want = active ? DKChatMapCapsuleForegroundColor(orig, lbl.traitCollection, dark, isPlaceholder) : nil;
        if (want) {
            if (!cur || ![cur isEqual:want]) {
                objc_setAssociatedObject(lbl, &kDKChatSavedFgColorKey, orig, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(lbl, &kDKChatAppliedFgColorKey, want, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                lbl.textColor = want;
            }
        } else if (prev) {
            if (still && orig) lbl.textColor = orig;
            objc_setAssociatedObject(lbl, &kDKChatSavedFgColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(lbl, &kDKChatAppliedFgColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    if ([root isKindOfClass:UITextView.class]) {
        UITextView *tv = (UITextView *)root;
        UIColor *cur = tv.textColor;
        UIColor *prev = objc_getAssociatedObject(tv, &kDKChatAppliedFgColorKey);
        BOOL still = (prev && cur && [cur isEqual:prev]);
        UIColor *orig = still ? objc_getAssociatedObject(tv, &kDKChatSavedFgColorKey) : (cur ?: UIColor.blackColor);
        UIColor *want = active ? DKChatMapCapsuleForegroundColor(orig, tv.traitCollection, dark, NO) : nil;
        if (want) {
            if (!cur || ![cur isEqual:want]) {
                objc_setAssociatedObject(tv, &kDKChatSavedFgColorKey, orig, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(tv, &kDKChatAppliedFgColorKey, want, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                tv.textColor = want;
                NSMutableDictionary *typing = [tv.typingAttributes mutableCopy] ?: [NSMutableDictionary dictionary];
                typing[NSForegroundColorAttributeName] = want;
                tv.typingAttributes = typing;
            }
        } else if (prev) {
            if (still && orig) tv.textColor = orig;
            objc_setAssociatedObject(tv, &kDKChatSavedFgColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(tv, &kDKChatAppliedFgColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        UIColor *curTint = tv.tintColor;
        UIColor *prevTint = objc_getAssociatedObject(tv, &kDKChatAppliedTintColorKey);
        BOOL stillTint = (prevTint && curTint && [curTint isEqual:prevTint]);
        UIColor *origTint = stillTint ? objc_getAssociatedObject(tv, &kDKChatSavedTintColorKey) : curTint;
        UIColor *wantTint = active ? DKChatMapCapsuleForegroundColor(origTint, tv.traitCollection, dark, NO) : nil;
        if (wantTint) {
            if (!curTint || ![curTint isEqual:wantTint]) {
                objc_setAssociatedObject(tv, &kDKChatSavedTintColorKey, origTint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(tv, &kDKChatAppliedTintColorKey, wantTint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                tv.tintColor = wantTint;
            }
        } else if (prevTint) {
            if (stillTint && origTint) tv.tintColor = origTint;
            objc_setAssociatedObject(tv, &kDKChatSavedTintColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(tv, &kDKChatAppliedTintColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if ([root isKindOfClass:UIButton.class]) {
        UIButton *btn = (UIButton *)root;
        UIImage *curImg = [btn imageForState:UIControlStateNormal];
        UIImage *prevImg = objc_getAssociatedObject(btn, &kDKChatAppliedBtnImgKey);
        BOOL stillImg = (prevImg && curImg == prevImg);
        UIImage *origImg = stillImg ? objc_getAssociatedObject(btn, &kDKChatSavedBtnImgKey) : curImg;
        UIImage *wantImg = nil;
        if (active && origImg && MAX(origImg.size.width, origImg.size.height) <= 34.0) {
            if (origImg.renderingMode == UIImageRenderingModeAlwaysTemplate) {
                UIColor *wantTint = DKChatMapCapsuleForegroundColor(btn.tintColor, btn.traitCollection, dark, NO);
                if (wantTint) {
                    if (!objc_getAssociatedObject(btn, &kDKChatSavedTintColorKey)) {
                        objc_setAssociatedObject(btn, &kDKChatSavedTintColorKey, btn.tintColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    objc_setAssociatedObject(btn, &kDKChatAppliedTintColorKey, wantTint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    btn.tintColor = wantTint;
                }
            } else if (DKChatImageIsMonochrome(origImg, dark)) {
                wantImg = DKChatTintedMonochromeIcon(origImg, dark);
            }
        }
        if (wantImg) {
            if (curImg != wantImg) {
                objc_setAssociatedObject(btn, &kDKChatSavedBtnImgKey, origImg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(btn, &kDKChatAppliedBtnImgKey, wantImg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [btn setImage:wantImg forState:UIControlStateNormal];
            }
        } else if (prevImg) {
            if (stillImg && origImg) [btn setImage:origImg forState:UIControlStateNormal];
            objc_setAssociatedObject(btn, &kDKChatSavedBtnImgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(btn, &kDKChatAppliedBtnImgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if ([root isKindOfClass:UIImageView.class]) {
        UIImageView *iv = (UIImageView *)root;
        CGSize sz = iv.bounds.size;
        BOOL isAvatarOrLarge = (iv.layer.cornerRadius >= 10.0 || MAX(sz.width, sz.height) > 32.0);
        BOOL managedByBtn = ([iv.superview isKindOfClass:UIButton.class]
                             && [(UIButton *)iv.superview imageForState:UIControlStateNormal] != nil);
        UIImage *curImg = iv.image;
        UIImage *prevImg = objc_getAssociatedObject(iv, &kDKChatAppliedBtnImgKey);
        BOOL stillImg = (prevImg && curImg == prevImg);
        UIImage *origImg = stillImg ? objc_getAssociatedObject(iv, &kDKChatSavedBtnImgKey) : curImg;
        UIImage *wantImg = nil;
        if (active && !isAvatarOrLarge && !managedByBtn && origImg
            && MAX(origImg.size.width, origImg.size.height) <= 34.0) {
            if (origImg.renderingMode == UIImageRenderingModeAlwaysTemplate) {
                UIColor *wantTint = DKChatMapCapsuleForegroundColor(iv.tintColor, iv.traitCollection, dark, NO);
                if (wantTint) {
                    if (!objc_getAssociatedObject(iv, &kDKChatSavedTintColorKey)) {
                        objc_setAssociatedObject(iv, &kDKChatSavedTintColorKey, iv.tintColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    objc_setAssociatedObject(iv, &kDKChatAppliedTintColorKey, wantTint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    iv.tintColor = wantTint;
                }
            } else if (DKChatImageIsMonochrome(origImg, dark)) {
                wantImg = DKChatTintedMonochromeIcon(origImg, dark);
            }
        }
        if (wantImg) {
            if (curImg != wantImg) {
                objc_setAssociatedObject(iv, &kDKChatSavedBtnImgKey, origImg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(iv, &kDKChatAppliedBtnImgKey, wantImg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                iv.image = wantImg;
            }
        } else if (prevImg) {
            if (stillImg && origImg) iv.image = origImg;
            objc_setAssociatedObject(iv, &kDKChatSavedBtnImgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(iv, &kDKChatAppliedBtnImgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    SEL phGet = NSSelectorFromString(@"placeholderColor");
    SEL phSet = NSSelectorFromString(@"setPlaceholderColor:");
    if ([root respondsToSelector:phGet] && [root respondsToSelector:phSet]) {
        id curPh = ((id (*)(id, SEL))objc_msgSend)(root, phGet);
        UIColor *prevPh = objc_getAssociatedObject(root, &kDKChatAppliedFgColorKey);
        BOOL stillPh = (prevPh && [curPh isKindOfClass:UIColor.class] && [curPh isEqual:prevPh]);
        UIColor *origPh = stillPh ? objc_getAssociatedObject(root, &kDKChatSavedFgColorKey) : curPh;
        UIColor *wantPh = (active && [origPh isKindOfClass:UIColor.class])
            ? DKChatMapCapsuleForegroundColor(origPh, root.traitCollection, dark, YES) : nil;
        if (wantPh) {
            if (![curPh isEqual:wantPh]) {
                objc_setAssociatedObject(root, &kDKChatSavedFgColorKey, origPh, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(root, &kDKChatAppliedFgColorKey, wantPh, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                ((void (*)(id, SEL, id))objc_msgSend)(root, phSet, wantPh);
            }
        } else if (prevPh) {
            if (stillPh && origPh) ((void (*)(id, SEL, id))objc_msgSend)(root, phSet, origPh);
            objc_setAssociatedObject(root, &kDKChatSavedFgColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(root, &kDKChatAppliedFgColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }

    for (UIView *sub in root.subviews) {
        DKChatSyncCapsuleForegroundTree(sub, active, dark, depth + 1);
    }
}

UIUserInterfaceStyle DKChatPageStyle(UIViewController *host, UIViewController *input) {
    UIViewController *base = host ?: input.parentViewController;
    return DKPluginInterfaceStyle(input.viewIfLoaded ?: base.viewIfLoaded);
}

UIUserInterfaceStyle DKChatInputStyle(UIViewController *input) {
    return DKChatPageStyle(input.parentViewController, input);
}

void DKChatSyncPageAppearance(UIViewController *host, UIViewController *input) {
    if (!NSThread.isMainThread) return;
    UIViewController *base = host ?: input.parentViewController;
    if (!base || !base.isViewLoaded) return;
    UIView *hostView = base.view;
    UIUserInterfaceStyle chatStyle = DKChatPageStyle(base, input);
    BOOL dark = (chatStyle == UIUserInterfaceStyleDark);
    BOOL followSystem = !DKAppearanceFollowsDouyin();
    BOOL glassActive = input ? DKChatInputGlassWanted(input) : YES;

    DKInsSyncNativeSystemThemeWithOptions(hostView, followSystem, NO);
    if (input.isViewLoaded) {
        DKInsSyncNativeSystemThemeWithOptions(input.view, followSystem, NO);
    }

    // 1. 聊天界面底色与自定义壁纸暗色压暗层（修复图五：暗色下聊天壁纸未压暗、背景偏亮刺眼）
    UIColor *curBg = hostView.backgroundColor;
    UIColor *prevBg = objc_getAssociatedObject(hostView, &kDKChatAppliedHostBgKey);
    BOOL stillOursBg = (prevBg && curBg && [curBg isEqual:prevBg]);
    id savedBgObj = stillOursBg ? objc_getAssociatedObject(hostView, &kDKChatSavedHostBgKey) : curBg;
    UIColor *origBg = (savedBgObj == NSNull.null) ? nil : (UIColor *)savedBgObj;
    UIColor *wantHostBg = nil;
    if (followSystem && dark && [origBg isKindOfClass:UIColor.class]) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if ([[origBg resolvedColorWithTraitCollection:hostView.traitCollection] getRed:&r green:&g blue:&b alpha:&a]
            && a >= 0.70 && (0.2126 * r + 0.7152 * g + 0.0722 * b) > 0.55) {
            wantHostBg = [UIColor colorWithRed:0.078 green:0.082 blue:0.102 alpha:1.0];
        }
    }
    if (wantHostBg) {
        if (!curBg || ![curBg isEqual:wantHostBg]) {
            objc_setAssociatedObject(hostView, &kDKChatSavedHostBgKey, origBg ?: (id)NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(hostView, &kDKChatAppliedHostBgKey, wantHostBg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            hostView.backgroundColor = wantHostBg;
        }
    } else if (prevBg) {
        if (stillOursBg) hostView.backgroundColor = origBg;
        objc_setAssociatedObject(hostView, &kDKChatSavedHostBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(hostView, &kDKChatAppliedHostBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    UIView *listAnchor = nil;
    SEL listVCSel = NSSelectorFromString(@"messageListVC");
    if ([base respondsToSelector:listVCSel]) {
        UIViewController *listVC = ((id (*)(id, SEL))objc_msgSend)(base, listVCSel);
        if ([listVC isKindOfClass:UIViewController.class] && listVC.isViewLoaded && listVC.view.superview == hostView) {
            listAnchor = listVC.view;
        }
    }
    if (!listAnchor) {
        for (UIView *sub in hostView.subviews) {
            if ([sub isKindOfClass:UIScrollView.class]
                || [NSStringFromClass(sub.class) containsString:@"MessageList"]
                || [sub.nextResponder isKindOfClass:NSClassFromString(@"AWEIMMessageListViewController")]) {
                listAnchor = sub;
                break;
            }
        }
    }

    DKChatWallpaperDimView *dimView = objc_getAssociatedObject(hostView, &kDKChatWallpaperDimViewKey);
    BOOL hasNativeWallpaper = NO;
    BOOL hasNativeDarkDim = NO;
    for (UIView *sub in hostView.subviews) {
        if (sub == listAnchor) break;
        if (sub == dimView || sub.hidden || sub.alpha <= 0.02) continue;
        if ([sub isKindOfClass:UIImageView.class]
            || [NSStringFromClass(sub.class) containsString:@"Background"]
            || sub.subviews.count > 0) {
            hasNativeWallpaper = YES;
        }
        if (sub.backgroundColor) {
            CGFloat r = 0, g = 0, b = 0, a = 0;
            if ([[sub.backgroundColor resolvedColorWithTraitCollection:sub.traitCollection] getRed:&r green:&g blue:&b alpha:&a]
                && a >= 0.18 && a <= 0.85 && (0.2126 * r + 0.7152 * g + 0.0722 * b) < 0.12) {
                hasNativeDarkDim = YES;
            }
        }
    }

    BOOL needDimOverlay = dark && listAnchor != nil && (hasNativeWallpaper || followSystem) && !hasNativeDarkDim;
    if (needDimOverlay) {
        if (!dimView) {
            dimView = [[DKChatWallpaperDimView alloc] initWithFrame:hostView.bounds];
            dimView.userInteractionEnabled = NO;
            dimView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            dimView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.36];
            objc_setAssociatedObject(hostView, &kDKChatWallpaperDimViewKey, dimView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!CGRectEqualToRect(dimView.frame, hostView.bounds)) dimView.frame = hostView.bounds;
        if (dimView.superview != hostView) {
            [hostView insertSubview:dimView belowSubview:listAnchor];
        } else {
            NSUInteger dimIdx = [hostView.subviews indexOfObjectIdenticalTo:dimView];
            NSUInteger listIdx = [hostView.subviews indexOfObjectIdenticalTo:listAnchor];
            if (dimIdx != NSNotFound && listIdx != NSNotFound && dimIdx > listIdx) {
                [hostView insertSubview:dimView belowSubview:listAnchor];
            }
        }
        if (dimView.hidden) dimView.hidden = NO;
    } else if (dimView) {
        dimView.hidden = YES;
    }

    // 2. 同步消息列表子树（含暗色「小火人」AI 快捷回复等实色深底气泡内的文字可读性）
    if (listAnchor) {
        DKInsSyncNativeSystemThemeWithOptions(listAnchor, followSystem, YES);
        DKChatSyncDarkBubbleSubtree(listAnchor, NO);
    }

    // 3. 同步顶栏与输入栏液态玻璃胶囊内的前景文字与单色图标深浅极性
    BOOL adaptCapsules = glassActive || followSystem;
    for (UIView *sub in hostView.subviews) {
        if (DKChatInputIsKind(sub, @"AWENavigationBar")) {
            DKChatSyncCapsuleForegroundTree(sub, adaptCapsules, dark, 0);
        }
    }
    if (input.isViewLoaded) {
        DKChatSyncCapsuleForegroundTree(input.view, adaptCapsules, dark, 0);
    }
}

#pragma mark - 写回原生视图

static void DKChatSetFrame(UIView *view, CGRect frame) {
    if (!view || CGRectEqualToRect(view.frame, frame)) return;
    view.frame = frame;
}

// 圆钮按原生左右分组排到槽位；语音态的按住说话区跟胶囊同框，长按与取消逻辑保持原生。
static void DKChatApplyRow(id layout) {
    DKChatRowFrames frames;
    if (!DKChatInputRowFrames(layout, &frames)) return;
    NSArray<UIView *> *left, *right;
    DKChatInputRowButtons(layout, &left, &right);
    for (NSUInteger index = 0; index < frames.leftCount; index++) DKChatSetFrame(left[index], frames.left[index]);
    for (NSUInteger index = 0; index < frames.rightCount; index++) DKChatSetFrame(right[index], frames.right[index]);
    UIView *elements = DKChatInputObjectIvar(layout, "_inputBarElementContainer");
    UIView *audio = DKChatInputObjectIvar(DKChatInputComponent(layout, @"IESIMInputAudioComponent"), "_audioInputView");
    if (audio && !audio.hidden && [audio isDescendantOfView:elements]) DKChatSetFrame(audio, frames.capsule);
}

// 文字区只经原生 setter 写入：DKChatInputTextInsets 在 setter 的 Hook 里换算，这里只在值不一致时触发一次。
static void DKChatApplyTextInsets(id layout) {
    IESIMGrowingTextView *growing = (id)DKChatGrowingTextView(layout);
    if (![growing respondsToSelector:@selector(setContentInsetPurely:)]) return;
    UIEdgeInsets current = growing.contentInset;
    if (UIEdgeInsetsEqualToEdgeInsets(current, DKChatInputTextInsets(layout, growing, current))) return;
    [growing setContentInsetPurely:current];
    [growing setNeedsLayout];
}

#pragma mark - 入口

void DKChatInputSync(id layout) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKChatInputSync(layout); });
        return;
    }
    if (!layout || gDKChatSyncing) return;
    UIViewController *input = DKChatInputController(layout);
    if (!DKChatInputGlassWanted(input)) {
        DKChatInputRestore(layout);
        return;
    }
    gDKChatSyncing = YES;
    DKChatInputRegisterLayout(layout);
    DKChatApplyRow(layout);
    DKChatApplyTextInsets(layout);
    DKChatInputGlassApply(layout, DKPrefBool(DKKeyChatInputGlassClear), DKChatInputStyle(input));
    DKChatSyncPageAppearance(input.parentViewController, input);
    gDKChatSyncing = NO;
}

void DKChatInputRestore(id layout) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKChatInputRestore(layout); });
        return;
    }
    if (!layout || gDKChatSyncing) return;
    DKChatInputGlassRestore(layout);
    UIViewController *input = DKChatInputController(layout);
    if (input) DKChatSyncPageAppearance(input.parentViewController, input);
}

#pragma mark - 实色暗底聊天气泡（「小火人」快捷回复深棕气泡等）亮白文字保护

static char kDKChatSavedBubbleColorKey;
static char kDKChatAppliedBubbleColorKey;
static char kDKChatSavedBubbleAttrKey;
static char kDKChatAppliedBubbleAttrKey;
static char kDKChatSavedBubbleContentsKey;
static char kDKChatAppliedBubbleContentsKey;
static BOOL gDKChatWritingBubbleText = NO;

static BOOL DKChatColorIsDarkSolidFill(UIColor *color, UITraitCollection *traits) {
    if (![color isKindOfClass:UIColor.class]) return NO;
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![resolved getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat w = 0;
        if (![resolved getWhite:&w alpha:&a]) return NO;
        r = g = b = w;
    }
    return (a >= 0.45 && (0.2126 * r + 0.7152 * g + 0.0722 * b) < 0.38);
}

BOOL DKChatBubbleHasDarkSolidBacking(UIView *label) {
    if (!label || !label.superview) return NO;
    UIView *box = label.superview;
    if (DKChatColorIsDarkSolidFill(box.backgroundColor, box.traitCollection)) return YES;

    SEL userBubbleSel = NSSelectorFromString(@"userBubbleView");
    SEL gradViewSel = NSSelectorFromString(@"gradientView");
    for (UIView *sib in box.subviews) {
        if (sib == label || sib.hidden || sib.alpha < 0.10) continue;
        if ([sib respondsToSelector:userBubbleSel]) {
            UIImageView *skinView = ((id (*)(id, SEL))objc_msgSend)(sib, userBubbleSel);
            if ([skinView isKindOfClass:UIImageView.class] && !skinView.hidden && skinView.alpha > 0.10 && skinView.image != nil) {
                // 带个性化气泡皮肤贴图（如粉色小猪气泡）保持原生文字配色
                continue;
            }
        }
        if (DKChatColorIsDarkSolidFill(sib.backgroundColor, sib.traitCollection)) return YES;
        if ([sib respondsToSelector:gradViewSel]) {
            UIView *gv = ((id (*)(id, SEL))objc_msgSend)(sib, gradViewSel);
            if ([gv isKindOfClass:UIView.class] && !gv.hidden && gv.alpha > 0.10) {
                if (DKChatColorIsDarkSolidFill(gv.backgroundColor, gv.traitCollection)) return YES;
                if ([gv.layer isKindOfClass:CAGradientLayer.class]) {
                    NSArray *cols = ((CAGradientLayer *)gv.layer).colors;
                    if (cols.count > 0) {
                        UIColor *firstCol = [UIColor colorWithCGColor:(__bridge CGColorRef)cols.firstObject];
                        if (DKChatColorIsDarkSolidFill(firstCol, gv.traitCollection)) return YES;
                    }
                }
            }
        }
    }
    return NO;
}

static CGImageRef DKChatCreateWhiteBubbleTextCGImage(CGImageRef srcImage) {
    if (!srcImage) return NULL;
    size_t w = CGImageGetWidth(srcImage);
    size_t h = CGImageGetHeight(srcImage);
    if (w < 2 || h < 2 || w > 2200 || h > 600) return NULL;

    size_t pixelCount = w * h;
    size_t byteCount = pixelCount * 4;
    uint8_t *buf = (uint8_t *)calloc(byteCount, 1);
    if (!buf) return NULL;

    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!cs) cs = CGColorSpaceCreateDeviceRGB();
    CGBitmapInfo bmpInfo = (CGBitmapInfo)(kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGContextRef ctx = CGBitmapContextCreate(buf, w, h, 8, w * 4, cs, bmpInfo);
    if (!ctx) {
        CGColorSpaceRelease(cs);
        free(buf);
        return NULL;
    }
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), srcImage);

    NSUInteger opaqueBgCount = 0;
    NSUInteger darkNeutralCount = 0;
    NSUInteger lightNeutralCount = 0;
    for (size_t i = 0; i < pixelCount; i++) {
        uint8_t a = buf[i * 4 + 3];
        if (a >= 242) opaqueBgCount++;
        if (a < 4) continue;
        float af = (float)a / 255.0f;
        float r = MIN(1.0f, ((float)buf[i * 4 + 0] / 255.0f) / af);
        float g = MIN(1.0f, ((float)buf[i * 4 + 1] / 255.0f) / af);
        float b = MIN(1.0f, ((float)buf[i * 4 + 2] / 255.0f) / af);
        float chroma = MAX(r, MAX(g, b)) - MIN(r, MIN(g, b));
        float lum = 0.2126f * r + 0.7152f * g + 0.0722f * b;
        // 只改局部绘图缓冲，颜色判定与重映射一次完成；不符合条件时整块丢弃。
        if (a >= 48 && chroma <= 0.18f) {
            if (lum < 0.46f) darkNeutralCount++;
            else if (lum > 0.62f) lightNeutralCount++;
        }
        if (chroma <= 0.18f && lum < 0.48f) {
            float outAf = MIN(1.0f, af * 0.95f);
            uint8_t pv = (uint8_t)lrintf(outAf * 255.0f);
            buf[i * 4 + 0] = pv;
            buf[i * 4 + 1] = pv;
            buf[i * 4 + 2] = pv;
            buf[i * 4 + 3] = pv;
        }
    }

    BOOL needsWhite = darkNeutralCount > lightNeutralCount
        && ((double)opaqueBgCount / (double)pixelCount) <= 0.85;
    CGImageRef outImg = needsWhite ? CGBitmapContextCreateImage(ctx) : NULL;
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    free(buf);
    return outImg;
}

// 异步排字和布局共用每个图层最后一张位图的判定。保留原图用于复用时还原，
// 未改色的图也记住，避免每次布局重新解码和扫描相同像素。
id DKChatBubbleLayerContents(CALayer *layer, id contents, BOOL dark) {
    if (!layer || gDKChatWritingBubbleText) return contents;
    id original = objc_getAssociatedObject(layer, &kDKChatSavedBubbleContentsKey);
    id applied = objc_getAssociatedObject(layer, &kDKChatAppliedBubbleContentsKey);
    if (!dark || !contents || CFGetTypeID((__bridge CFTypeRef)contents) != CGImageGetTypeID()) {
        if (applied) {
            objc_setAssociatedObject(layer, &kDKChatSavedBubbleContentsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(layer, &kDKChatAppliedBubbleContentsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (contents == applied) return original;
        }
        return contents;
    }
    if (contents == original || contents == applied) return applied;
    id result = CFBridgingRelease(DKChatCreateWhiteBubbleTextCGImage((__bridge CGImageRef)contents)) ?: contents;
    objc_setAssociatedObject(layer, &kDKChatSavedBubbleContentsKey, contents, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(layer, &kDKChatAppliedBubbleContentsKey, result, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return result;
}

static NSAttributedString *DKChatMapBubbleAttributedStringToLight(NSAttributedString *attr, UITraitCollection *traits) {
    if (![attr isKindOfClass:NSAttributedString.class] || attr.length == 0) return nil;
    __block NSMutableAttributedString *mut = nil;
    NSString *ctKey = (__bridge NSString *)kCTForegroundColorAttributeName;
    UIColor *whiteInk = [UIColor colorWithWhite:1.0 alpha:0.95];
    [attr enumerateAttributesInRange:NSMakeRange(0, attr.length) options:0
                          usingBlock:^(NSDictionary<NSAttributedStringKey, id> *attrs, NSRange range, __unused BOOL *stop) {
        UIColor *src = nil;
        id nsCol = attrs[NSForegroundColorAttributeName];
        if ([nsCol isKindOfClass:UIColor.class]) {
            src = (UIColor *)nsCol;
        } else {
            id ctCol = attrs[ctKey];
            if (ctCol && CFGetTypeID((__bridge CFTypeRef)ctCol) == CGColorGetTypeID()) {
                src = [UIColor colorWithCGColor:(__bridge CGColorRef)ctCol];
            }
        }
        BOOL needsWhite = (src == nil);
        if (src) {
            UIColor *res = traits ? [src resolvedColorWithTraitCollection:traits] : src;
            CGFloat r = 0, g = 0, b = 0, a = 0;
            if ([res getRed:&r green:&g blue:&b alpha:&a] && a >= 0.15) {
                CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
                CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
                if ((mx - mn) <= 0.18 && lum < 0.48) needsWhite = YES;
            }
        }
        if (needsWhite) {
            if (!mut) mut = [attr mutableCopy];
            [mut addAttribute:NSForegroundColorAttributeName value:whiteInk range:range];
            [mut addAttribute:ctKey value:(__bridge id)whiteInk.CGColor range:range];
        }
    }];
    return mut ? [mut copy] : nil;
}

static CALayer *DKChatResolveTextKitContentLayer(UIView *label) {
    SEL clSel = NSSelectorFromString(@"contentLayer");
    if ([label respondsToSelector:clSel]) {
        id cl = ((id (*)(id, SEL))objc_msgSend)(label, clSel);
        if ([cl isKindOfClass:CALayer.class]) return (CALayer *)cl;
    }
    return label.layer;
}

void DKChatSyncDarkBubbleLabel(UIView *label, BOOL restoreOnly) {
    if (!label || gDKChatWritingBubbleText) return;
    SEL getAttrSel = @selector(attributedText);
    SEL setAttrSel = @selector(setAttributedText:);
    CALayer *contentLayer = DKChatResolveTextKitContentLayer(label);
    BOOL wantLightText = !restoreOnly && DKChatBubbleHasDarkSolidBacking(label);

    if (!wantLightText) {
        NSAttributedString *origAttr = objc_getAssociatedObject(label, &kDKChatSavedBubbleAttrKey);
        NSAttributedString *appliedAttr = objc_getAssociatedObject(label, &kDKChatAppliedBubbleAttrKey);
        if (origAttr && [label respondsToSelector:getAttrSel] && [label respondsToSelector:setAttrSel]) {
            NSAttributedString *cur = ((id (*)(id, SEL))objc_msgSend)(label, getAttrSel);
            if (!appliedAttr || [cur isEqualToAttributedString:appliedAttr]) {
                gDKChatWritingBubbleText = YES;
                ((void (*)(id, SEL, id))objc_msgSend)(label, setAttrSel, origAttr);
                gDKChatWritingBubbleText = NO;
            }
        }
        objc_setAssociatedObject(label, &kDKChatSavedBubbleAttrKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(label, &kDKChatAppliedBubbleAttrKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if ([label respondsToSelector:getAttrSel] && [label respondsToSelector:setAttrSel]) {
        NSAttributedString *curAttr = ((id (*)(id, SEL))objc_msgSend)(label, getAttrSel);
        NSAttributedString *prevApplied = objc_getAssociatedObject(label, &kDKChatAppliedBubbleAttrKey);
        BOOL stillOurs = (prevApplied && curAttr && [curAttr isEqualToAttributedString:prevApplied]);
        NSAttributedString *baseAttr = stillOurs ? objc_getAssociatedObject(label, &kDKChatSavedBubbleAttrKey) : curAttr;
        NSAttributedString *mapped = DKChatMapBubbleAttributedStringToLight(baseAttr, label.traitCollection);
        if (mapped && (!curAttr || ![curAttr isEqualToAttributedString:mapped])) {
            objc_setAssociatedObject(label, &kDKChatSavedBubbleAttrKey, baseAttr, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(label, &kDKChatAppliedBubbleAttrKey, mapped, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            gDKChatWritingBubbleText = YES;
            ((void (*)(id, SEL, id))objc_msgSend)(label, setAttrSel, mapped);
            SEL redrawSel = NSSelectorFromString(@"_setLayoutNeedRedraw");
            if ([label respondsToSelector:redrawSel]) {
                ((void (*)(id, SEL))objc_msgSend)(label, redrawSel);
            }
            gDKChatWritingBubbleText = NO;
        }
    }

    id current = contentLayer.contents;
    id updated = DKChatBubbleLayerContents(contentLayer, current, wantLightText);
    if (updated != current) {
        gDKChatWritingBubbleText = YES;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        contentLayer.contents = updated;
        [CATransaction commit];
        gDKChatWritingBubbleText = NO;
    }
}

void DKChatSyncDarkBubbleSubtree(UIView *root, BOOL restoreOnly) {
    if (!root) return;
    static Class sTextKitCls = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sTextKitCls = NSClassFromString(@"IESIMTextKitLabel");
    });
    if (sTextKitCls && [root isKindOfClass:sTextKitCls]) {
        DKChatSyncDarkBubbleLabel(root, restoreOnly);
        return;
    }
    if ([root isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)root;
        UIColor *applied = objc_getAssociatedObject(label, &kDKChatAppliedBubbleColorKey);
        BOOL ours = applied && [label.textColor isEqual:applied];
        if (!restoreOnly && DKChatBubbleHasDarkSolidBacking(label)) {
            if (ours) return;
            UIColor *want = DKChatMapCapsuleForegroundColor(label.textColor, label.traitCollection, YES, NO);
            if (want) {
                objc_setAssociatedObject(label, &kDKChatSavedBubbleColorKey, label.textColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(label, &kDKChatAppliedBubbleColorKey, want, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                label.textColor = want;
                return;
            }
        }
        if (applied) {
            if (ours) label.textColor = objc_getAssociatedObject(label, &kDKChatSavedBubbleColorKey);
            objc_setAssociatedObject(label, &kDKChatSavedBubbleColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(label, &kDKChatAppliedBubbleColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    for (UIView *sub in root.subviews) {
        DKChatSyncDarkBubbleSubtree(sub, restoreOnly);
    }
}
