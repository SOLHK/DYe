//
//  DKNoteDetailGlass.xm
//  DYKiller
//
//  图文详情页 Compose 顶栏与底栏的液态玻璃。
//   - 两条栏是 Compose + DanceUI 渲染，元素是渲染视图的直接子视图，按类型与顺序识别。
//   - 玻璃垫在 Compose 视图下方，元素只用 transform 移位，栏底色清除后内容从栏下滚过。
//   - Compose 按原生布局坐标判定点击，整块玻璃的触摸在读坐标时换算到对应元素的中心。
//

#import "DKChatGlassStore.h"
#import "DKCommentGlass.h"
#import "DKComposeTouchRemap.h"
#import "DKGlassGuard.h"
#import "DKInstagramSystemThemeSync.h"
#import "DKKeys.h"
#import "DKNoteDetailGlassShared.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"

#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <vector>

@interface DKNoteBottomBar : UIView @end
@interface DKNoteFullPageContainerVC : UIViewController @end
@interface DKNoteFullPageListVC : UIViewController @end
@interface DKNoteCommentInputView : UIView @end
@interface DKNoteInlineCommentYYLabel : UIView @end
@interface DKNoteInlineCommentBaseLabel : UIView @end
@interface DKNoteInlineCommentFooterView : UIView @end

static const CGFloat kDKNoteBottomHeight = 46.0;
static const CGFloat kDKNoteCapsuleEndPadding = 4.0;

static Class gDKNoteTopBarClass;
static Class gDKNoteBottomBarClass;
static Class gDKNoteInheritedClass;
static Class gDKNoteDrawingClass;
static Class gDKNoteShapeClass;
static Class gDKNoteGraphicsClass;
static Class gDKNoteInputClass;
static Class gDKNoteFullPageContainerClass;
static Class gDKNoteTabListVCClass;
static Class gDKNoteFullPageListVCClass;
static Class gDKNoteAlbumSliderClass;
static Class gDKNoteKMPArticleHostClass;
static Class gDKNoteInlineCommentYYLabelClass;
static Class gDKNoteInlineCommentBaseLabelClass;
static Class gDKNoteInlineCommentFooterClass;
static Class gDKNoteYYLabelBaseClass;
static NSHashTable<UIView *> *gDKNoteRenderViews;
static NSHashTable<UIViewController *> *gDKNoteFullPageControllers;
static NSHashTable<UIView *> *gDKNoteThemedViews;
static BOOL gDKNoteThemeWriting = NO;

static char kDKNoteEmojiOrigBgKey;
static char kDKNoteOrigOverrideStyleKey;
static char kDKNoteOrigTextColorKey;
static char kDKNoteOrigAttrTextKey;
static char kDKNoteOrigYYLayoutKey;
static char kDKNoteAppliedYYLayoutKey;
static char kDKNoteOrigBtnAttrNormalKey;
static char kDKNoteOrigBtnColorNormalKey;
static char kDKNoteOrigImageKey;
static char kDKNoteOrigTintKey;
static char kDKNoteImageMonoCacheKey;
static char kDKNoteLastDarkStateKey;

static void DKNoteSyncCommentInputViewAppearance(UIView *inputView, BOOL dark);
static void DKNoteSyncFullPageAppearance(UIViewController *containerVC);

static UIView *DKNoteBarForRenderView(UIView *renderView) {
    for (UIView *node = renderView.superview; node; node = node.superview) {
        if ([node isKindOfClass:gDKNoteTopBarClass] || [node isKindOfClass:gDKNoteBottomBarClass]) return node;
    }
    return nil;
}

static CGPoint DKNoteCenter(CGRect rect) {
    return CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect));
}

API_AVAILABLE(ios(26.0))
static UIVisualEffectView *DKNotePlaceGlass(DKChatGlassStore *store, UIView *source, UIView *bar, CGRect rect, CGPoint origin) {
    CGFloat radius = CGRectGetHeight(rect) * 0.5;
    UIVisualEffectView *glass = [store placeGlassFor:source in:bar frame:CGRectOffset(rect, origin.x, origin.y)
                          shape:DKChatGlassShapeRounded radius:radius interactive:YES tint:nil];
    DKNoteStyleGlass(glass, bar, radius);
    return glass;
}

API_AVAILABLE(ios(26.0))
static void DKNoteSyncTopBar(DKChatGlassStore *store, UIView *bar, UIView *renderView, UIView *touchView) {
    NSMutableArray<UIView *> *controls = [NSMutableArray array];
    NSMutableArray<UIView *> *texts = [NSMutableArray array];
    UIView *followShape = nil;
    for (UIView *child in renderView.subviews) {
        if ([child isKindOfClass:gDKNoteInheritedClass]) {
            [controls addObject:child];
        } else if ([child isKindOfClass:gDKNoteDrawingClass]) {
            [texts addObject:child];
        } else if ([child isKindOfClass:gDKNoteShapeClass]) {
            followShape = child;
        } else if ([child isKindOfClass:gDKNoteGraphicsClass]) {
            DKAdjustFade(child, 0.0, CGSizeZero);  // 底部分隔线
        }
    }
    if (controls.count < 2) return;

    UIView *back = controls.firstObject;
    UIView *search = controls.lastObject;
    UIView *avatar = controls.count > 2 ? controls[1] : nil;
    UIView *name = texts.firstObject;
    CGPoint origin = [renderView convertPoint:CGPointZero toView:bar];
    CGFloat width = CGRectGetWidth(renderView.bounds);
    CGRect backFrame = DKAdjustLayoutFrame(back);
    CGFloat top = CGRectGetMidY(backFrame) - kDKNoteTopHeight * 0.5;
    NSMutableArray<DKComposeTouchRegion *> *hits = [NSMutableArray array];

    // 返回键的箭头在原生 24pt 框内偏左，框不移动时箭头正好落在玻璃中心。
    CGRect backGlass = CGRectMake(kDKNoteEdge, top, kDKNoteTopHeight, kDKNoteTopHeight);
    DKNotePlaceGlass(store, back, bar, backGlass, origin);
    [hits addObject:[DKComposeTouchRegion regionWithRect:backGlass target:DKNoteCenter(backFrame)
                                          sourceView:renderView touchView:touchView]];
    CGFloat cursor = CGRectGetMaxX(backGlass) + kDKNoteClusterGap;

    if (avatar) {
        CGRect frame = DKAdjustLayoutFrame(avatar);
        CGRect glass = CGRectMake(cursor, top, kDKNoteTopHeight, kDKNoteTopHeight);
        DKAdjustTransform(avatar, CGAffineTransformMakeTranslation(CGRectGetMidX(glass) - CGRectGetMidX(frame), 0.0));
        DKNotePlaceGlass(store, avatar, bar, glass, origin);
        [hits addObject:[DKComposeTouchRegion regionWithRect:glass target:DKNoteCenter(frame)
                                          sourceView:renderView touchView:touchView]];
        cursor = CGRectGetMaxX(glass) + kDKNoteClusterGap;
    }

    CGRect searchFrame = DKAdjustLayoutFrame(search);
    CGRect searchGlass = CGRectMake(width - kDKNoteEdge - kDKNoteTopHeight, top, kDKNoteTopHeight, kDKNoteTopHeight);
    DKAdjustTransform(search, CGAffineTransformMakeTranslation(CGRectGetMidX(searchGlass) - CGRectGetMidX(searchFrame), 0.0));
    DKNotePlaceGlass(store, search, bar, searchGlass, origin);
    [hits addObject:[DKComposeTouchRegion regionWithRect:searchGlass target:DKNoteCenter(searchFrame)
                                          sourceView:renderView touchView:touchView]];
    CGFloat limit = CGRectGetMinX(searchGlass) - kDKNoteEdge;

    if (followShape) {
        CGRect frame = DKAdjustLayoutFrame(followShape);
        DKAdjustFade(followShape, 0.0, CGSizeZero);
        CGRect glass = CGRectMake(CGRectGetMinX(frame), top, CGRectGetWidth(frame), kDKNoteTopHeight);
        DKNotePlaceGlass(store, followShape, bar, glass, origin);
        [hits addObject:[DKComposeTouchRegion regionWithRect:glass target:DKNoteCenter(frame)
                                          sourceView:renderView touchView:touchView]];
        limit = CGRectGetMinX(glass) - kDKNoteEdge;
    }

    if (name && CGRectGetWidth(name.bounds) > 0.0 && (!followShape || texts.count > 1)) {
        CGRect frame = DKAdjustLayoutFrame(name);
        CGFloat capsuleWidth = CGRectGetWidth(frame) + kDKNoteNamePadding * 2.0;
        CGRect glass = CGRectMake(cursor, top, MIN(capsuleWidth, limit - cursor), kDKNoteTopHeight);
        DKAdjustTransform(name, CGAffineTransformMakeTranslation(cursor + kDKNoteNamePadding - CGRectGetMinX(frame), 0.0));
        UIVisualEffectView *glassView = DKNotePlaceGlass(store, name, bar, glass, origin);
        // 长用户名超出胶囊的部分裁掉。
        if (capsuleWidth > limit - cursor) [store maskView:name toGlass:glassView];
        [hits addObject:[DKComposeTouchRegion regionWithRect:glass target:DKNoteCenter(frame)
                                          sourceView:renderView touchView:touchView]];
    }

    DKComposeSetTouchRegions(touchView, hits);
    DKNoteSetContentOverflow(bar, YES);
}

struct DKNoteBottomButton {
    CGPoint nativeCenter;
    CGRect contentFrame;
    CGFloat centerX;
};

static CGFloat DKNoteCapsuleEndInset(CGRect capsule, CGRect contentFrame) {
    CGFloat radius = CGRectGetHeight(capsule) * 0.5;
    CGFloat midY = CGRectGetMidY(capsule);
    CGFloat dy = MIN(radius, MAX(fabs(CGRectGetMinY(contentFrame) - midY),
                                 fabs(CGRectGetMaxY(contentFrame) - midY)));
    return radius - sqrt(radius * radius - dy * dy) + kDKNoteCapsuleEndPadding;
}

static void DKNoteSpaceBottomButtons(std::vector<DKNoteBottomButton> &buttons, CGRect capsule) {
    if (buttons.size() < 2) return;
    const auto &first = buttons.front();
    const auto &last = buttons.back();
    CGFloat start = CGRectGetMinX(capsule) + DKNoteCapsuleEndInset(capsule, first.contentFrame)
                    + (first.nativeCenter.x - CGRectGetMinX(first.contentFrame));
    CGFloat end = CGRectGetMaxX(capsule) - DKNoteCapsuleEndInset(capsule, last.contentFrame)
                  - (CGRectGetMaxX(last.contentFrame) - last.nativeCenter.x);
    CGFloat step = (end - start) / (buttons.size() - 1);

    // 相邻外接框重叠时沿用原生间距。
    for (NSUInteger index = 1; index < buttons.size(); index++) {
        const auto &left = buttons[index - 1];
        const auto &right = buttons[index];
        CGFloat occupied = (CGRectGetMaxX(left.contentFrame) - left.nativeCenter.x)
                           + (right.nativeCenter.x - CGRectGetMinX(right.contentFrame));
        if (step < occupied) return;
    }
    for (NSUInteger index = 0; index < buttons.size(); index++) {
        buttons[index].centerX = start + step * index;
    }
}

API_AVAILABLE(ios(26.0))
static void DKNoteSyncBottomBar(DKChatGlassStore *store, UIView *bar, UIView *renderView, UIView *touchView) {
    NSMutableArray<UIView *> *icons = [NSMutableArray array];
    NSMutableArray<UIView *> *counts = [NSMutableArray array];
    UIView *inputHost = nil;
    for (UIView *child in renderView.subviews) {
        if ([child isKindOfClass:gDKNoteInheritedClass]) {
            [icons addObject:child];
        } else if ([child isKindOfClass:gDKNoteDrawingClass]) {
            [counts addObject:child];
        } else if ([child isKindOfClass:gDKNoteGraphicsClass]) {
            DKAdjustFade(child, 0.0, CGSizeZero);  // 白色底板与顶部分隔线
        } else if (child.subviews.firstObject && [child.subviews.firstObject isKindOfClass:gDKNoteInputClass]) {
            inputHost = child;
        }
    }
    DKNoteSetGlassHits(bar, nil);
    if (!inputHost || icons.count == 0) return;

    UIView *input = inputHost.subviews.firstObject;
    [store clearBackingOfView:input];

    CGPoint origin = [renderView convertPoint:CGPointZero toView:bar];
    CGFloat width = CGRectGetWidth(renderView.bounds);
    CGRect inputFrame = DKAdjustLayoutFrame(inputHost);
    CGFloat top = CGRectGetMidY(inputFrame) - kDKNoteBottomHeight * 0.5;

    CGRect inputGlass = CGRectMake(kDKNoteEdge, top, CGRectGetMaxX(inputFrame) - kDKNoteEdge, kDKNoteBottomHeight);
    UIVisualEffectView *inputGlassView = DKNotePlaceGlass(store, input, bar, inputGlass, origin);
    if (inputGlassView) DKNoteSetGlassHits(bar, @[[DKNoteGlassHit hitWithRect:inputGlassView.frame target:input]]);

    CGRect capsule = CGRectMake(CGRectGetMaxX(inputGlass) + kDKNoteEdge, top,
                                width - kDKNoteEdge - CGRectGetMaxX(inputGlass) - kDKNoteEdge, kDKNoteBottomHeight);
    CGRect firstIcon = DKAdjustLayoutFrame(icons.firstObject);
    CGRect lastIcon = DKAdjustLayoutFrame(icons.lastObject);
    CGFloat shift = CGRectGetMidX(capsule) - (CGRectGetMinX(firstIcon) + CGRectGetMaxX(lastIcon)) * 0.5;
    std::vector<DKNoteBottomButton> buttons;
    buttons.reserve(icons.count);
    for (UIView *icon in icons) {
        CGRect frame = DKAdjustLayoutFrame(icon);
        CGPoint center = DKNoteCenter(frame);
        buttons.push_back({center, frame, center.x + shift});
    }

    // 将数字归入水平中心最近的图标，合并两者的布局框。
    std::vector<NSUInteger> countOwners;
    countOwners.reserve(counts.count);
    for (UIView *count in counts) {
        CGRect frame = DKAdjustLayoutFrame(count);
        CGFloat centerX = CGRectGetMidX(frame);
        NSUInteger owner = 0;
        for (NSUInteger index = 1; index < buttons.size(); index++) {
            if (fabs(centerX - buttons[index].nativeCenter.x) < fabs(centerX - buttons[owner].nativeCenter.x)) {
                owner = index;
            }
        }
        buttons[owner].contentFrame = CGRectUnion(buttons[owner].contentFrame, frame);
        countOwners.push_back(owner);
    }
    DKNoteSpaceBottomButtons(buttons, capsule);
    for (NSUInteger index = 0; index < counts.count; index++) {
        const auto &button = buttons[countOwners[index]];
        DKAdjustTransform(counts[index], CGAffineTransformMakeTranslation(button.centerX - button.nativeCenter.x, 0.0));
    }
    DKNotePlaceGlass(store, icons.firstObject, bar, capsule, origin);

    // 按相邻新中心的中点划分胶囊，每段映射到图标的原生中心。
    NSMutableArray<DKComposeTouchRegion *> *hits = [NSMutableArray arrayWithCapacity:icons.count];
    CGFloat left = CGRectGetMinX(capsule);
    for (NSUInteger index = 0; index < icons.count; index++) {
        const auto &button = buttons[index];
        DKAdjustTransform(icons[index], CGAffineTransformMakeTranslation(button.centerX - button.nativeCenter.x, 0.0));
        CGFloat right = CGRectGetMaxX(capsule);
        if (index + 1 < icons.count) {
            right = (button.centerX + buttons[index + 1].centerX) * 0.5;
        }
        CGRect segment = CGRectMake(left, top, right - left, kDKNoteBottomHeight);
        [hits addObject:[DKComposeTouchRegion regionWithRect:segment target:button.nativeCenter
                                          sourceView:renderView touchView:touchView]];
        left = right;
    }
    DKComposeSetTouchRegions(touchView, hits);
}

API_AVAILABLE(ios(26.0))
static void DKNoteRestore(UIView *bar, UIView *renderView, UIView *touchView) {
    [DKChatGlassStore removeStoreForOwner:bar];
    for (UIView *child in renderView.subviews) {
        DKAdjustTransform(child, CGAffineTransformIdentity);
        DKAdjustFade(child, 1.0, CGSizeZero);
    }
    DKComposeSetTouchRegions(touchView, nil);
    DKNoteSetGlassHits(bar, nil);
    if ([bar isKindOfClass:gDKNoteTopBarClass]) DKNoteSetContentOverflow(bar, NO);
}

static void DKNoteSync(UIView *renderView) {
    if (!NSThread.isMainThread) return;
    if (@available(iOS 26.0, *)) {
        UIView *bar = DKNoteBarForRenderView(renderView);
        if (!bar) return;
        [gDKNoteRenderViews addObject:renderView];
        UIView *touchView = DKComposeTouchView(renderView);
        if (!touchView) return;

        if (!DKNoteGlassEnabled()) {
            if ([DKChatGlassStore storeForOwner:bar create:NO]) DKNoteRestore(bar, renderView, touchView);
            BOOL darkBar = (DKNotePageStyle(bar) == UIUserInterfaceStyleDark);
            for (UIView *sub in renderView.subviews) {
                if (gDKNoteInputClass && [sub isKindOfClass:gDKNoteInputClass]) {
                    DKNoteSyncCommentInputViewAppearance(sub, darkBar);
                } else if (sub.subviews.firstObject && gDKNoteInputClass && [sub.subviews.firstObject isKindOfClass:gDKNoteInputClass]) {
                    DKNoteSyncCommentInputViewAppearance(sub.subviews.firstObject, darkBar);
                }
            }
            return;
        }
        DKChatGlassStore *store = [DKChatGlassStore storeForOwner:bar create:YES];
        if (store.syncing) return;
        UIUserInterfaceStyle barStyle = DKNotePageStyle(bar);
        [store beginWithClear:DKPrefBool(DKKeyNoteDetailGlassClear) style:barStyle];
        [store clearBackingOfView:bar];
        if ([bar isKindOfClass:gDKNoteTopBarClass]) {
            DKNoteSyncTopBar(store, bar, renderView, touchView);
        } else {
            DKNoteSyncBottomBar(store, bar, renderView, touchView);
            BOOL darkBar = (barStyle == UIUserInterfaceStyleDark);
            for (UIView *sub in renderView.subviews) {
                if (gDKNoteInputClass && [sub isKindOfClass:gDKNoteInputClass]) {
                    DKNoteSyncCommentInputViewAppearance(sub, darkBar);
                } else if (sub.subviews.firstObject && gDKNoteInputClass && [sub.subviews.firstObject isKindOfClass:gDKNoteInputClass]) {
                    DKNoteSyncCommentInputViewAppearance(sub.subviews.firstObject, darkBar);
                }
            }
        }
        [store end];
    }
}

#pragma mark - 图文详情页深色模式全量背景与文字适配

static UIColor *DKNoteDarkPageColor(void) {
    static UIColor *c = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        c = [UIColor colorWithRed:0.051 green:0.051 blue:0.059 alpha:1.0]; // #0D0D0F
    });
    return c;
}

static UIColor *DKNoteDarkPillColor(void) {
    return [UIColor colorWithWhite:1.0 alpha:0.10];
}

static UIColor *DKNoteDarkInputFieldColor(void) {
    static UIColor *c = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        c = [UIColor colorWithRed:0.133 green:0.133 blue:0.149 alpha:1.0]; // #222226
    });
    return c;
}

static BOOL DKNoteExtractRGBAForTraits(UIColor *color, UITraitCollection *traits,
                                       CGFloat *r, CGFloat *g, CGFloat *b, CGFloat *a) {
    if (!color) return NO;
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat rr = 0, gg = 0, bb = 0, aa = 0;
    if ([resolved getRed:&rr green:&gg blue:&bb alpha:&aa]) {
        if (r) *r = rr;
        if (g) *g = gg;
        if (b) *b = bb;
        if (a) *a = aa;
        return YES;
    }
    CGFloat ww = 0;
    if ([resolved getWhite:&ww alpha:&aa]) {
        if (r) *r = ww;
        if (g) *g = ww;
        if (b) *b = ww;
        if (a) *a = aa;
        return YES;
    }
    CGColorRef cg = resolved.CGColor;
    if (!cg) return NO;
    size_t n = CGColorGetNumberOfComponents(cg);
    const CGFloat *comp = CGColorGetComponents(cg);
    if (!comp || n < 2) return NO;
    if (n == 2) {
        if (r) *r = comp[0];
        if (g) *g = comp[0];
        if (b) *b = comp[0];
        if (a) *a = comp[1];
        return YES;
    }
    if (r) *r = comp[0];
    if (g) *g = comp[1];
    if (b) *b = comp[2];
    if (a) *a = (n >= 4 ? comp[3] : 1.0);
    return YES;
}

static BOOL DKNoteExtractRGBA(UIColor *color, CGFloat *r, CGFloat *g, CGFloat *b, CGFloat *a) {
    return DKNoteExtractRGBAForTraits(color, nil, r, g, b, a);
}

static CGFloat DKNoteColorLuminance(CGFloat r, CGFloat g, CGFloat b) {
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

static BOOL DKNoteIsOpaqueLightColorForTraits(UIColor *color, UITraitCollection *traits) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!DKNoteExtractRGBAForTraits(color, traits, &r, &g, &b, &a)) return NO;
    return a >= 0.82 && DKNoteColorLuminance(r, g, b) >= 0.72;
}

static BOOL DKNoteIsOpaqueLightColor(UIColor *color) {
    return DKNoteIsOpaqueLightColorForTraits(color, nil);
}

static UIColor *DKNoteRemapInkForDark(UIColor *color, UITraitCollection *traits, CGFloat defaultWhiteAlpha) {
    if (!color) return [UIColor colorWithWhite:1.0 alpha:defaultWhiteAlpha];
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (!DKNoteExtractRGBAForTraits(color, traits, &r, &g, &b, &a)) return nil;
    if (a <= 0.01) return nil;
    CGFloat lum = DKNoteColorLuminance(r, g, b);
    CGFloat maxC = MAX(r, MAX(g, b));
    CGFloat minC = MIN(r, MIN(g, b));
    CGFloat sat = (maxC > 0.001) ? ((maxC - minC) / maxC) : 0.0;

    // 已经足够明亮的文字保持原样
    if (lum >= 0.58) return nil;

    // 深蓝 @提及 / 话题链接提亮为通透浅蓝 #75BFFF
    if (b > r + 0.10 && b >= g && sat >= 0.24) {
        return [UIColor colorWithRed:0.46 green:0.75 blue:1.0 alpha:MAX(a, 0.92)];
    }

    // 保留高饱和暖红/橙/粉标签（如「作者」「关注」、小红心数）
    if (sat >= 0.36 && r > b + 0.18) {
        return nil;
    }

    // 抖音正文及次级文字的 #161823 饱和度约 0.37，但通道差只有 0.051。
    if ((maxC - minC < 0.12 || sat < 0.35) && lum < 0.52) {
        CGFloat outAlpha = defaultWhiteAlpha;
        if (a < 0.78 || lum > 0.22) {
            outAlpha = MIN(defaultWhiteAlpha, 0.80);
        }
        return [UIColor colorWithWhite:1.0 alpha:outAlpha];
    }
    return nil;
}

static NSAttributedString *DKNoteRemapAttributedStringForDark(NSAttributedString *src,
                                                              UITraitCollection *traits,
                                                              CGFloat defaultWhiteAlpha) {
    if (![src isKindOfClass:NSAttributedString.class] || src.length == 0) return nil;
    __block NSMutableAttributedString *mut = nil;
    NSString *ctKey = (__bridge NSString *)kCTForegroundColorAttributeName;
    [src enumerateAttributesInRange:NSMakeRange(0, src.length) options:0 usingBlock:^(NSDictionary *attrs, NSRange range, __unused BOOL *stop) {
        if (attrs[NSAttachmentAttributeName] || attrs[@"YYTextBackgroundBorder"]) return;
        UIColor *fg = attrs[NSForegroundColorAttributeName];
        id ct = attrs[ctKey];
        UIColor *ctColor = nil;
        if (ct && CFGetTypeID((__bridge CFTypeRef)ct) == CGColorGetTypeID()) {
            ctColor = [UIColor colorWithCGColor:(__bridge CGColorRef)ct];
        }
        UIColor *resolvedFg = nil;
        if ([fg isKindOfClass:UIColor.class]) {
            resolvedFg = traits ? [fg resolvedColorWithTraitCollection:traits] : fg;
        }
        UIColor *effectiveFg = resolvedFg ?: ctColor;
        UIColor *mapped = DKNoteRemapInkForDark(effectiveFg, nil, defaultWhiteAlpha);
        // YYText 的绘制层会优先读 Core Text，两个前景属性必须一致且为实色。
        if (!mapped && ctColor && DKNoteRemapInkForDark(ctColor, nil, defaultWhiteAlpha)) {
            mapped = resolvedFg ?: DKNoteRemapInkForDark(ctColor, nil, defaultWhiteAlpha);
        }
        if (!mapped) return;
        if (!mut) mut = [src mutableCopy];
        [mut addAttribute:NSForegroundColorAttributeName value:mapped range:range];
        [mut addAttribute:ctKey value:(__bridge id)mapped.CGColor range:range];
    }];
    return [mut copy];
}

static void DKNoteRecordThemedView(UIView *view) {
    if (view && gDKNoteThemedViews) [gDKNoteThemedViews addObject:view];
}

static void DKNoteSetTrackedBackground(UIView *view, UIColor *targetColor) {
    if (!view || !targetColor) return;
    id saved = DKNoteTrackedOriginalBackground(view);
    UIColor *applied = DKNoteTrackedAppliedBackground(view);
    if (!saved || (applied && view.backgroundColor && ![view.backgroundColor isEqual:applied])) {
        saved = view.backgroundColor ?: (id)[NSNull null];
    }
    DKNoteSetTrackedBackgroundRecord(view, saved, targetColor);
    DKNoteRecordThemedView(view);
    if (![view.backgroundColor isEqual:targetColor]) {
        view.backgroundColor = targetColor;
    }
}

static void DKNoteRestoreTrackedBackground(UIView *view) {
    if (!view) return;
    id origBg = DKNoteTrackedOriginalBackground(view);
    if (origBg) {
        UIColor *applied = DKNoteTrackedAppliedBackground(view);
        if (!applied || !view.backgroundColor || [view.backgroundColor isEqual:applied]) {
            view.backgroundColor = (origBg == (id)[NSNull null]) ? nil : (UIColor *)origBg;
        }
        DKNoteSetTrackedBackgroundRecord(view, nil, nil);
    }
}

static BOOL DKNoteImageIsDarkMonochromeIcon(UIImage *img) {
    if (!img) return NO;
    NSNumber *cached = objc_getAssociatedObject(img, &kDKNoteImageMonoCacheKey);
    if (cached) return cached.boolValue;
    CGImageRef cg = img.CGImage;
    if (!cg) return NO;
    size_t w = CGImageGetWidth(cg);
    size_t h = CGImageGetHeight(cg);
    if (w == 0 || h == 0 || w > 128 || h > 128) {
        objc_setAssociatedObject(img, &kDKNoteImageMonoCacheKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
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

    NSUInteger count = 0;
    CGFloat lumSum = 0.0;
    CGFloat maxChroma = 0.0;
    for (size_t i = 0; i < sw * sh; i++) {
        uint8_t a = buf[i * 4 + 3];
        if (a < 28) continue;
        CGFloat af = (CGFloat)a / 255.0;
        CGFloat r = MIN(1.0, ((CGFloat)buf[i * 4 + 0] / 255.0) / af);
        CGFloat g = MIN(1.0, ((CGFloat)buf[i * 4 + 1] / 255.0) / af);
        CGFloat b = MIN(1.0, ((CGFloat)buf[i * 4 + 2] / 255.0) / af);
        CGFloat maxC = MAX(r, MAX(g, b));
        CGFloat minC = MIN(r, MIN(g, b));
        if (maxC - minC > maxChroma) maxChroma = maxC - minC;
        lumSum += DKNoteColorLuminance(r, g, b);
        count++;
    }
    BOOL isDarkMono = (count > 0) && ((lumSum / (CGFloat)count) < 0.48) && (maxChroma < 0.22);
    objc_setAssociatedObject(img, &kDKNoteImageMonoCacheKey, @(isDarkMono), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return isDarkMono;
}

static UIViewController *DKNoteOwningFullPageContainer(UIView *view) {
    if (!view || !gDKNoteFullPageContainerClass) return nil;
    for (UIResponder *resp = view; resp; resp = resp.nextResponder) {
        if ([resp isKindOfClass:gDKNoteFullPageContainerClass]) {
            return (UIViewController *)resp;
        }
    }
    return nil;
}

// 表情附件在 UITextEffectsWindow，响应链仍指向正在编辑的图文页。
UIColor *DKNoteEmojiBackground(UIView *bar, UIColor *color) {
    if (gDKNoteThemeWriting) return color;
    UIViewController *owner = bar.window ? DKNoteOwningFullPageContainer(bar) : nil;
    if (!owner || DKNotePageStyle(owner.view) != UIUserInterfaceStyleDark) {
        UIColor *saved = objc_getAssociatedObject(bar, &kDKNoteEmojiOrigBgKey);
        if (!saved) return color;
        objc_setAssociatedObject(bar, &kDKNoteEmojiOrigBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return [color isEqual:UIColor.clearColor] ? saved : color;
    }
    if (!DKNoteIsOpaqueLightColor(color)) return color;
    objc_setAssociatedObject(bar, &kDKNoteEmojiOrigBgKey, color, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKNoteRecordThemedView(bar);
    return UIColor.clearColor;
}

static void DKNoteApplyDarkInkToLabel(UILabel *label, CGFloat defaultWhiteAlpha) {
    if (!label || gDKNoteThemeWriting) return;
    UITraitCollection *traits = label.traitCollection;
    UIColor *bg = label.backgroundColor;
    if (bg) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if (DKNoteExtractRGBAForTraits(bg, traits, &r, &g, &b, &a) && a >= 0.03 && a <= 0.28 && DKNoteColorLuminance(r, g, b) < 0.35) {
            DKNoteSetTrackedBackground(label, [UIColor colorWithWhite:1.0 alpha:0.12]);
        }
    }
    // 先更新 textColor 再更新 attributedText：复用单元格只调用 setText: 时不会回落到旧的深色 textColor。
    UIColor *tc = label.textColor;
    UIColor *mappedColor = DKNoteRemapInkForDark(tc, traits, defaultWhiteAlpha);
    NSAttributedString *attr = label.attributedText;
    NSAttributedString *mappedAttr = (attr.length > 0)
        ? DKNoteRemapAttributedStringForDark(attr, traits, defaultWhiteAlpha) : nil;
    if (mappedColor) {
        if (!objc_getAssociatedObject(label, &kDKNoteOrigTextColorKey) && tc) {
            objc_setAssociatedObject(label, &kDKNoteOrigTextColorKey, tc, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        DKNoteRecordThemedView(label);
        gDKNoteThemeWriting = YES;
        label.textColor = mappedColor;
        gDKNoteThemeWriting = NO;
    }
    if (mappedAttr) {
        NSAttributedString *prevOrig = objc_getAssociatedObject(label, &kDKNoteOrigAttrTextKey);
        if (!prevOrig || ![prevOrig.string isEqualToString:attr.string]) {
            objc_setAssociatedObject(label, &kDKNoteOrigAttrTextKey, [attr copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        DKNoteRecordThemedView(label);
        gDKNoteThemeWriting = YES;
        label.attributedText = mappedAttr;
        gDKNoteThemeWriting = NO;
    }
}

static void DKNoteApplyDarkInkToYYLabel(UIView *view, CGFloat defaultWhiteAlpha) {
    if (!view || gDKNoteThemeWriting) return;
    static Class sYYLayoutCls = Nil;
    static SEL sGetLayoutSel = NULL;
    static SEL sSetLayoutSel = NULL;
    static SEL sFactorySel = NULL;
    static SEL sGetAttrSel = NULL;
    static SEL sSetAttrSel = NULL;
    static SEL sGetColSel = NULL;
    static SEL sSetColSel = NULL;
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
        if (layout) {
            id applied = objc_getAssociatedObject(view, &kDKNoteAppliedYYLayoutKey);
            if (layout == applied) return;
            @try {
                id srcText = [layout valueForKey:@"text"];
                id container = [layout valueForKey:@"container"];
                if ([srcText isKindOfClass:NSAttributedString.class] && container && sYYLayoutCls && [sYYLayoutCls respondsToSelector:sFactorySel]) {
                    NSAttributedString *mapped = DKNoteRemapAttributedStringForDark((NSAttributedString *)srcText, view.traitCollection, defaultWhiteAlpha);
                    if (mapped) {
                        id newLayout = ((id (*)(id, SEL, id, id))objc_msgSend)(sYYLayoutCls, sFactorySel, container, mapped);
                        if (newLayout) {
                            objc_setAssociatedObject(view, &kDKNoteOrigYYLayoutKey, layout, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            objc_setAssociatedObject(view, &kDKNoteAppliedYYLayoutKey, newLayout, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                            DKNoteRecordThemedView(view);
                            gDKNoteThemeWriting = YES;
                            ((void (*)(id, SEL, id))objc_msgSend)(view, sSetLayoutSel, newLayout);
                            gDKNoteThemeWriting = NO;
                            return;
                        }
                    }
                }
            } @catch (__unused NSException *e) {
                gDKNoteThemeWriting = NO;
            }
        }
    }

    if ([view respondsToSelector:sGetAttrSel] && [view respondsToSelector:sSetAttrSel]) {
        id rawAttr = ((id (*)(id, SEL))objc_msgSend)(view, sGetAttrSel);
        if ([rawAttr isKindOfClass:NSAttributedString.class] && [(NSAttributedString *)rawAttr length] > 0) {
            NSAttributedString *mapped = DKNoteRemapAttributedStringForDark((NSAttributedString *)rawAttr, view.traitCollection, defaultWhiteAlpha);
            if (mapped) {
                if (!objc_getAssociatedObject(view, &kDKNoteOrigAttrTextKey)) {
                    objc_setAssociatedObject(view, &kDKNoteOrigAttrTextKey, [(NSAttributedString *)rawAttr copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                DKNoteRecordThemedView(view);
                gDKNoteThemeWriting = YES;
                ((void (*)(id, SEL, id))objc_msgSend)(view, sSetAttrSel, mapped);
                gDKNoteThemeWriting = NO;
                return;
            }
        }
    }

    if ([view respondsToSelector:sGetColSel] && [view respondsToSelector:sSetColSel]) {
        id rawCol = ((id (*)(id, SEL))objc_msgSend)(view, sGetColSel);
        if ([rawCol isKindOfClass:UIColor.class]) {
            UIColor *mapped = DKNoteRemapInkForDark((UIColor *)rawCol, view.traitCollection, defaultWhiteAlpha);
            if (mapped) {
                if (!objc_getAssociatedObject(view, &kDKNoteOrigTextColorKey)) {
                    objc_setAssociatedObject(view, &kDKNoteOrigTextColorKey, rawCol, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                DKNoteRecordThemedView(view);
                gDKNoteThemeWriting = YES;
                ((void (*)(id, SEL, id))objc_msgSend)(view, sSetColSel, mapped);
                gDKNoteThemeWriting = NO;
            }
        }
    }
}

static void DKNoteApplyDarkInkToButton(UIButton *btn) {
    if (!btn || gDKNoteThemeWriting) return;
    UITraitCollection *traits = btn.traitCollection;
    NSAttributedString *attr = [btn attributedTitleForState:UIControlStateNormal];
    if (attr.length > 0) {
        NSAttributedString *mapped = DKNoteRemapAttributedStringForDark(attr, traits, 0.78);
        if (mapped) {
            if (!objc_getAssociatedObject(btn, &kDKNoteOrigBtnAttrNormalKey)) {
                objc_setAssociatedObject(btn, &kDKNoteOrigBtnAttrNormalKey, [attr copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            DKNoteRecordThemedView(btn);
            gDKNoteThemeWriting = YES;
            [btn setAttributedTitle:mapped forState:UIControlStateNormal];
            gDKNoteThemeWriting = NO;
        }
    }
    UIColor *tc = [btn titleColorForState:UIControlStateNormal];
    UIColor *mappedCol = DKNoteRemapInkForDark(tc, traits, 0.78);
    if (mappedCol) {
        if (!objc_getAssociatedObject(btn, &kDKNoteOrigBtnColorNormalKey) && tc) {
            objc_setAssociatedObject(btn, &kDKNoteOrigBtnColorNormalKey, tc, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        DKNoteRecordThemedView(btn);
        gDKNoteThemeWriting = YES;
        [btn setTitleColor:mappedCol forState:UIControlStateNormal];
        gDKNoteThemeWriting = NO;
    }
    if (btn.titleLabel) {
        DKNoteApplyDarkInkToLabel(btn.titleLabel, 0.78);
    }
}

static void DKNoteApplyDarkInkToIcon(UIImageView *iv, CGFloat whiteAlpha) {
    if (!iv || iv.hidden || !iv.image) return;
    CGRect b = iv.bounds;
    if (b.size.width > 30.5 || b.size.height > 30.5) return;
    if (b.size.width >= 19.5 && iv.clipsToBounds && iv.layer.cornerRadius >= 8.0) return;
    NSString *cls = NSStringFromClass(iv.class);
    if ([cls containsString:@"CommentInteractionBaseImageView"] || [cls containsString:@"Avatar"]) return;

    UIImage *img = iv.image;
    if (img.renderingMode == UIImageRenderingModeAlwaysTemplate) {
        UIColor *targetTint = [UIColor colorWithWhite:1.0 alpha:whiteAlpha];
        if (!iv.tintColor || DKNoteRemapInkForDark(iv.tintColor, iv.traitCollection, whiteAlpha) != nil) {
            if (!objc_getAssociatedObject(iv, &kDKNoteOrigTintKey)) {
                objc_setAssociatedObject(iv, &kDKNoteOrigTintKey, iv.tintColor ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            DKNoteRecordThemedView(iv);
            iv.tintColor = targetTint;
        }
        return;
    }
    if (!DKNoteImageIsDarkMonochromeIcon(img)) return;
    if (!objc_getAssociatedObject(iv, &kDKNoteOrigImageKey)) {
        objc_setAssociatedObject(iv, &kDKNoteOrigImageKey, img, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!objc_getAssociatedObject(iv, &kDKNoteOrigTintKey)) {
        objc_setAssociatedObject(iv, &kDKNoteOrigTintKey, iv.tintColor ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    DKNoteRecordThemedView(iv);
    iv.image = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    iv.tintColor = [UIColor colorWithWhite:1.0 alpha:whiteAlpha];
}

static void DKNoteRestoreAllThemedViews(void) {
    if (!gDKNoteThemedViews) return;
    gDKNoteThemeWriting = YES;
    for (UIView *v in gDKNoteThemedViews.allObjects) {
        if (!v) continue;
        DKNoteRestoreTrackedBackground(v);
        UIColor *emojiOrigBg = objc_getAssociatedObject(v, &kDKNoteEmojiOrigBgKey);
        if (emojiOrigBg) {
            if ([v.backgroundColor isEqual:UIColor.clearColor]) v.backgroundColor = emojiOrigBg;
            objc_setAssociatedObject(v, &kDKNoteEmojiOrigBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        NSNumber *origStyle = objc_getAssociatedObject(v, &kDKNoteOrigOverrideStyleKey);
        if (origStyle) {
            v.overrideUserInterfaceStyle = (UIUserInterfaceStyle)origStyle.integerValue;
            objc_setAssociatedObject(v, &kDKNoteOrigOverrideStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id origLayout = objc_getAssociatedObject(v, &kDKNoteOrigYYLayoutKey);
        if (origLayout) {
            SEL setLayoutSel = NSSelectorFromString(@"setTextLayout:");
            if ([v respondsToSelector:setLayoutSel] && [v respondsToSelector:@selector(textLayout)]
                && ((id (*)(id, SEL))objc_msgSend)(v, @selector(textLayout)) == objc_getAssociatedObject(v, &kDKNoteAppliedYYLayoutKey)) {
                ((void (*)(id, SEL, id))objc_msgSend)(v, setLayoutSel, origLayout);
            }
            objc_setAssociatedObject(v, &kDKNoteOrigYYLayoutKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(v, &kDKNoteAppliedYYLayoutKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id origAttr = objc_getAssociatedObject(v, &kDKNoteOrigAttrTextKey);
        if ([origAttr isKindOfClass:NSAttributedString.class]) {
            SEL setAttrSel = NSSelectorFromString(@"setAttributedText:");
            NSAttributedString *current = [v respondsToSelector:@selector(attributedText)]
                ? ((id (*)(id, SEL))objc_msgSend)(v, @selector(attributedText)) : nil;
            if ([v respondsToSelector:setAttrSel] && [current.string isEqualToString:[origAttr string]]) {
                ((void (*)(id, SEL, id))objc_msgSend)(v, setAttrSel, origAttr);
            }
            objc_setAssociatedObject(v, &kDKNoteOrigAttrTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        id origCol = objc_getAssociatedObject(v, &kDKNoteOrigTextColorKey);
        if ([origCol isKindOfClass:UIColor.class]) {
            SEL setColSel = NSSelectorFromString(@"setTextColor:");
            if ([v respondsToSelector:setColSel]) {
                ((void (*)(id, SEL, id))objc_msgSend)(v, setColSel, origCol);
            }
            objc_setAssociatedObject(v, &kDKNoteOrigTextColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if ([v isKindOfClass:UIButton.class]) {
            UIButton *btn = (UIButton *)v;
            id btnAttr = objc_getAssociatedObject(btn, &kDKNoteOrigBtnAttrNormalKey);
            if ([btnAttr isKindOfClass:NSAttributedString.class]) {
                [btn setAttributedTitle:(NSAttributedString *)btnAttr forState:UIControlStateNormal];
                objc_setAssociatedObject(btn, &kDKNoteOrigBtnAttrNormalKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            id btnCol = objc_getAssociatedObject(btn, &kDKNoteOrigBtnColorNormalKey);
            if ([btnCol isKindOfClass:UIColor.class]) {
                [btn setTitleColor:(UIColor *)btnCol forState:UIControlStateNormal];
                objc_setAssociatedObject(btn, &kDKNoteOrigBtnColorNormalKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
        if ([v isKindOfClass:UIImageView.class]) {
            UIImageView *iv = (UIImageView *)v;
            id origImg = objc_getAssociatedObject(iv, &kDKNoteOrigImageKey);
            if ([origImg isKindOfClass:UIImage.class]) {
                iv.image = (UIImage *)origImg;
                objc_setAssociatedObject(iv, &kDKNoteOrigImageKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            id origTint = objc_getAssociatedObject(iv, &kDKNoteOrigTintKey);
            if (origTint) {
                iv.tintColor = (origTint == [NSNull null]) ? nil : (UIColor *)origTint;
                objc_setAssociatedObject(iv, &kDKNoteOrigTintKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }
    [gDKNoteThemedViews removeAllObjects];
    gDKNoteThemeWriting = NO;
}

static void DKNoteSyncCommentInputViewAppearance(UIView *inputView, BOOL dark) {
    if (!inputView) return;
    if (!dark) return;
    if (!DKNoteGlassEnabled()) {
        UIColor *bg = inputView.backgroundColor;
        if (!bg || DKNoteIsOpaqueLightColor(bg) || CGColorGetAlpha(bg.CGColor) > 0.02) {
            DKNoteSetTrackedBackground(inputView, DKNoteDarkPillColor());
        }
    }
    for (UIView *sub in inputView.subviews) {
        if ([sub isKindOfClass:UILabel.class]) {
            DKNoteApplyDarkInkToLabel((UILabel *)sub, 0.65);
        } else if (gDKNoteYYLabelBaseClass && [sub isKindOfClass:gDKNoteYYLabelBaseClass]) {
            DKNoteApplyDarkInkToYYLabel(sub, 0.90);
        } else if ([sub isKindOfClass:UIImageView.class]) {
            DKNoteApplyDarkInkToIcon((UIImageView *)sub, 0.68);
        }
    }
}

static void DKNoteAdaptCellSubtreeForDark(UIView *node, BOOL insideInputCell, int depth) {
    if (!node || depth > 9) return;
    if ([node isKindOfClass:UIVisualEffectView.class]) return;
    if ([node isKindOfClass:NSClassFromString(@"AWECommentAudioContentView")]) {
        [node setNeedsLayout];
        return;
    }
    if (gDKNoteAlbumSliderClass && [node isKindOfClass:gDKNoteAlbumSliderClass]) return;
    if (gDKNoteKMPArticleHostClass && [node isKindOfClass:gDKNoteKMPArticleHostClass]) return;

    NSString *cls = NSStringFromClass(node.class);
    if ([cls containsString:@"AFDFullPageSliderContainer"] ||
        [cls containsString:@"KMPArticleAreaHostContainerView"] ||
        [cls containsString:@"ComposeView"] ||
        [cls hasPrefix:@"DanceUI."] ||
        [cls containsString:@"TTPlayerView"] ||
        [cls containsString:@"CommentHorizontalMultiImageView"] ||
        [cls containsString:@"CommentInteractionBaseImageView"] ||
        [cls containsString:@"DUXLottieView"] ||
        [cls containsString:@"AWEUILoadingView"]) {
        return;
    }

    if (gDKNoteInputClass && [node isKindOfClass:gDKNoteInputClass]) {
        DKNoteSyncCommentInputViewAppearance(node, YES);
        return;
    }

    if ([cls containsString:@"CommentCellComponentHighLightView"]) {
        UIColor *bg = node.backgroundColor;
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if (bg && DKNoteExtractRGBA(bg, &r, &g, &b, &a)) {
            if (a >= 0.80 && DKNoteColorLuminance(r, g, b) >= 0.72) {
                DKNoteSetTrackedBackground(node, UIColor.clearColor);
            } else if (a > 0.01 && a <= 0.25 && DKNoteColorLuminance(r, g, b) < 0.35) {
                DKNoteSetTrackedBackground(node, [UIColor colorWithWhite:1.0 alpha:MAX(a, 0.06)]);
            }
        }
        return;
    }

    if ([node isMemberOfClass:UIView.class]) {
        CGRect f = node.bounds;
        UIColor *bg = node.backgroundColor;
        if (f.size.height > 0.1 && f.size.height <= 1.6 && f.size.width >= 14.0 && bg && CGColorGetAlpha(bg.CGColor) > 0.01) {
            CGFloat lineAlpha = (f.size.width <= 32.0) ? 0.30 : 0.12;
            DKNoteSetTrackedBackground(node, [UIColor colorWithWhite:1.0 alpha:lineAlpha]);
        } else if (insideInputCell && f.size.height >= 28.0 && f.size.height <= 46.0 && f.size.width >= 140.0 && bg && CGColorGetAlpha(bg.CGColor) > 0.01) {
            DKNoteSetTrackedBackground(node, DKNoteDarkPillColor());
        } else if (bg && DKNoteIsOpaqueLightColor(bg)) {
            DKNoteSetTrackedBackground(node, DKNoteDarkPageColor());
        }
    } else if ([node isKindOfClass:UIButton.class]) {
        DKNoteApplyDarkInkToButton((UIButton *)node);
    } else if ([node isKindOfClass:UILabel.class]) {
        if (![node.superview isKindOfClass:UIButton.class]) {
            CGFloat alpha = [cls containsString:@"FullPageFeedCommentCount"] ? 0.92 : 0.88;
            DKNoteApplyDarkInkToLabel((UILabel *)node, alpha);
        }
    } else if ((gDKNoteYYLabelBaseClass && [node isKindOfClass:gDKNoteYYLabelBaseClass]) ||
               (gDKNoteInlineCommentYYLabelClass && [node isKindOfClass:gDKNoteInlineCommentYYLabelClass]) ||
               [cls containsString:@"YYLabel"] || [cls containsString:@"BaseCellCommentLabel"]) {
        CGFloat alpha = insideInputCell ? 0.56 : 0.92;
        DKNoteApplyDarkInkToYYLabel(node, alpha);
    } else if ([node isKindOfClass:UIImageView.class]) {
        DKNoteApplyDarkInkToIcon((UIImageView *)node, insideInputCell ? 0.76 : 0.68);
    } else if ([node isKindOfClass:UITextView.class]) {
        UITextView *tv = (UITextView *)node;
        UIColor *mapped = DKNoteRemapInkForDark(tv.textColor, tv.traitCollection, 0.92);
        if (mapped) {
            if (!objc_getAssociatedObject(tv, &kDKNoteOrigTextColorKey) && tv.textColor) {
                objc_setAssociatedObject(tv, &kDKNoteOrigTextColorKey, tv.textColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            DKNoteRecordThemedView(tv);
            tv.textColor = mapped;
        }
    }

    for (UIView *sub in node.subviews) {
        DKNoteAdaptCellSubtreeForDark(sub, insideInputCell, depth + 1);
    }
}

static void DKNoteAdaptBarInkRecursive(UIView *node, int depth) {
    if (!node || depth > 7) return;
    if ([node isKindOfClass:UIVisualEffectView.class]) return;
    NSString *cls = NSStringFromClass(node.class);
    if (gDKNoteInputClass && [node isKindOfClass:gDKNoteInputClass]) {
        DKNoteSyncCommentInputViewAppearance(node, YES);
        return;
    }
    if ([cls containsString:@"IESSegmentedIndicator"]) {
        if (node.backgroundColor && DKNoteRemapInkForDark(node.backgroundColor, node.traitCollection, 0.90) != nil) {
            DKNoteSetTrackedBackground(node, [UIColor colorWithWhite:1.0 alpha:0.90]);
        }
        return;
    }
    if ([node isKindOfClass:UIButton.class]) {
        DKNoteApplyDarkInkToButton((UIButton *)node);
    } else if ([node isKindOfClass:UILabel.class]) {
        if (![node.superview isKindOfClass:UIButton.class]) {
            DKNoteApplyDarkInkToLabel((UILabel *)node, 0.90);
        }
    } else if ((gDKNoteYYLabelBaseClass && [node isKindOfClass:gDKNoteYYLabelBaseClass]) ||
               (gDKNoteInlineCommentYYLabelClass && [node isKindOfClass:gDKNoteInlineCommentYYLabelClass]) ||
               [cls containsString:@"YYLabel"]) {
        DKNoteApplyDarkInkToYYLabel(node, 0.90);
    } else if ([node isKindOfClass:UIImageView.class]) {
        DKNoteApplyDarkInkToIcon((UIImageView *)node, 0.88);
    }
    for (UIView *sub in node.subviews) {
        DKNoteAdaptBarInkRecursive(sub, depth + 1);
    }
}

void DKNoteAdaptBarInkForDark(UIView *bar) {
    if (!bar || !NSThread.isMainThread || gDKNoteThemeWriting) return;
    if (DKNotePageStyle(bar) != UIUserInterfaceStyleDark) return;
    DKNoteAdaptBarInkRecursive(bar, 0);
}

void DKNoteSyncCommentRow(UIView *row) {
    if (!row.window || !gDKNoteFullPageControllers.count || gDKNoteThemeWriting) return;
    UIViewController *owner = DKNoteOwningFullPageContainer(row);
    if (owner && DKNotePageStyle(owner.view) == UIUserInterfaceStyleDark) {
        DKNoteAdaptCellSubtreeForDark(row, NO, 0);
    }
}

static void DKNoteSyncSingleListElement(UIView *element, BOOL dark) {
    if (!element || !dark) return;
    NSString *cls = NSStringFromClass(element.class);
    UIColor *darkBg = DKNoteDarkPageColor();

    if ([cls containsString:@"AWEBaseListSectionBackgroundView"]) {
        DKNoteSetTrackedBackground(element, darkBg);
        for (UIView *sub in element.subviews) {
            if (sub.backgroundColor && DKNoteIsOpaqueLightColor(sub.backgroundColor)) {
                DKNoteSetTrackedBackground(sub, darkBg);
            }
        }
        return;
    }

    BOOL isNoteOrCommentCell =
        [element isKindOfClass:UICollectionViewCell.class] ||
        [element isKindOfClass:UICollectionReusableView.class] ||
        [cls containsString:@"FullPageFeed"] ||
        [cls containsString:@"CommentNewCell"] ||
        [cls containsString:@"CommentFooterView"] ||
        [cls containsString:@"AWELoadMoreFooter"];
    if (!isNoteOrCommentCell) return;

    if ([element isKindOfClass:UICollectionViewCell.class]) {
        UICollectionViewCell *cell = (UICollectionViewCell *)element;
        DKNoteSetTrackedBackground(cell, darkBg);
        if (cell.contentView && cell.contentView.backgroundColor && DKNoteIsOpaqueLightColor(cell.contentView.backgroundColor)) {
            DKNoteSetTrackedBackground(cell.contentView, darkBg);
        }
        if (cell.backgroundView && cell.backgroundView.backgroundColor && DKNoteIsOpaqueLightColor(cell.backgroundView.backgroundColor)) {
            DKNoteSetTrackedBackground(cell.backgroundView, darkBg);
        }
    } else if (element.backgroundColor && DKNoteIsOpaqueLightColor(element.backgroundColor)) {
        DKNoteSetTrackedBackground(element, darkBg);
    }

    BOOL insideInputCell = [cls containsString:@"CommentInputCell"];
    DKNoteAdaptCellSubtreeForDark(element, insideInputCell, 0);
}

static void DKNoteSyncCollectionViewSurface(UICollectionView *cv, BOOL dark) {
    if (!cv || !dark) return;
    if (CGRectGetHeight(cv.bounds) <= 120.0 && CGRectGetHeight(cv.frame) <= 120.0) return;
    NSString *superCls = cv.superview ? NSStringFromClass(cv.superview.class) : @"";
    if ([superCls containsString:@"StoryProgress"] || [superCls containsString:@"MultiImage"]) return;

    DKNoteSetTrackedBackground(cv, DKNoteDarkPageColor());
    if (cv.backgroundView && cv.backgroundView.backgroundColor && DKNoteIsOpaqueLightColor(cv.backgroundView.backgroundColor)) {
        DKNoteSetTrackedBackground(cv.backgroundView, DKNoteDarkPageColor());
    }
    if (cv.indicatorStyle != UIScrollViewIndicatorStyleWhite) {
        cv.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    }
    for (UIView *sub in cv.subviews) {
        if ([sub isKindOfClass:UICollectionReusableView.class] ||
            [NSStringFromClass(sub.class) containsString:@"SectionBackground"] ||
            [NSStringFromClass(sub.class) containsString:@"CommentFooterView"] ||
            [NSStringFromClass(sub.class) containsString:@"LoadMoreFooter"]) {
            DKNoteSyncSingleListElement(sub, YES);
        }
    }
    // 直接子 cell 已按 UICollectionReusableView 处理，补齐宿主另包容器的可见 cell。
    for (UICollectionViewCell *cell in cv.visibleCells) {
        if (cell.superview != cv) DKNoteSyncSingleListElement(cell, YES);
    }
}

static BOOL DKNoteIsInsideCommentInput(UIView *view) {
    for (UIView *p = view; p; p = p.superview) {
        NSString *cls = NSStringFromClass(p.class);
        if ([cls containsString:@"CommentInput"]) return YES;
        if ([p isKindOfClass:UICollectionViewCell.class]) break;
    }
    return NO;
}

// 图文直评编辑器直接挂在详情根视图，和评论面板使用不同的控制器。
void DKNoteSyncEditor(UIView *container, BOOL dark) {
    if (!container) return;
    BOOL floatingCard = DKCommentFloatingEditCardActiveForContainer(container);
    BOOL visible = (!container.hidden && container.alpha > 0.01);
    for (UIView *child in container.subviews) {
        if ([child isKindOfClass:NSClassFromString(@"AWECommentInputViewSwiftImpl.CommentInputViewMiddleContainer")]) {
            DKCommentSyncDetailEditorInk(child, dark);
            CGFloat midW = CGRectGetWidth(child.bounds);
            for (UIView *sub in child.subviews) {
                if (![sub isMemberOfClass:UIView.class]) continue;
                if (sub.layer.cornerRadius <= 4.0 || CGRectGetWidth(sub.bounds) < midW * 0.5) continue;
                if (dark && !floatingCard && visible) {
                    if (DKNoteIsOpaqueLightColorForTraits(sub.backgroundColor, sub.traitCollection)) {
                        DKNoteSetTrackedBackground(sub, DKNoteDarkInputFieldColor());
                    }
                } else if (!dark) {
                    DKNoteRestoreTrackedBackground(sub);
                }
            }
        } else if ([child isMemberOfClass:UIView.class]) {
            if (dark && !floatingCard && visible) {
                if (DKNoteIsOpaqueLightColorForTraits(child.backgroundColor, child.traitCollection)) {
                    DKNoteSetTrackedBackground(child, DKNoteDarkPageColor());
                }
            } else if (!dark) {
                DKNoteRestoreTrackedBackground(child);
            }
        }
    }
}

static void DKNoteWalkFullPageContainers(UIView *node, BOOL dark, int depth) {
    if (!node || depth > 11) return;
    if ([node isKindOfClass:UIVisualEffectView.class]) return;

    NSString *cls = NSStringFromClass(node.class);
    if (gDKNoteInputClass && [node isKindOfClass:gDKNoteInputClass]) {
        DKNoteSyncCommentInputViewAppearance(node, dark);
        return;
    }

    if ([cls containsString:@"CommentInputContainerView"]) {
        DKNoteSyncEditor(node, dark);
        return;
    }

    if ([node isKindOfClass:UICollectionView.class]) {
        DKNoteSyncCollectionViewSurface((UICollectionView *)node, dark);
        return;
    }

    if (dark) {
        BOOL isStructuralHost =
            [cls containsString:@"AWETabListContainerScrollView"] ||
            [cls containsString:@"AWETabListTabContainerScrollView"];
        if (isStructuralHost || ([node isMemberOfClass:UIView.class] && CGRectGetWidth(node.bounds) >= 300.0 && CGRectGetHeight(node.bounds) >= 200.0 && (!node.backgroundColor || DKNoteIsOpaqueLightColorForTraits(node.backgroundColor, node.traitCollection)))) {
            DKNoteSetTrackedBackground(node, DKNoteDarkPageColor());
        } else if ([cls containsString:@"FullPageFeedTopBarView"] || [cls containsString:@"FullPageFeedBottomBarView"]) {
            if (!DKNoteGlassEnabled()) {
                if (node.backgroundColor && DKNoteIsOpaqueLightColorForTraits(node.backgroundColor, node.traitCollection)) {
                    DKNoteSetTrackedBackground(node, [UIColor colorWithRed:0.086 green:0.086 blue:0.090 alpha:1.0]);
                }
                DKNoteAdaptCellSubtreeForDark(node, NO, 0);
            } else {
                DKNoteAdaptBarInkForDark(node);
            }
            return;
        }
    }

    for (UIView *sub in node.subviews) {
        DKNoteWalkFullPageContainers(sub, dark, depth + 1);
    }
}

static void DKNoteSyncFullPageAppearance(UIViewController *containerVC) {
    if (!containerVC || !NSThread.isMainThread || !containerVC.isViewLoaded) return;
    UIView *root = containerVC.view;
    if (!root) return;
    if (gDKNoteFullPageControllers) [gDKNoteFullPageControllers addObject:containerVC];

    BOOL nativeDark = DKNoteNativeSurfaceIsDark(root);
    UIUserInterfaceStyle pluginStyle = DKPluginInterfaceStyle(root);
    BOOL followSystem = !DKAppearanceFollowsDouyin();
    // 宿主图文页本身已是深色底板（如抖音深色模式或深色画布）时，禁止「跟随系统浅色」强行把子视图切成浅色黑字。
    BOOL syncSystem = followSystem && !(nativeDark && pluginStyle != UIUserInterfaceStyleDark);
    DKInsSyncNativeSystemThemeWithOptions(root, syncSystem, NO);

    BOOL dark = (DKNotePageStyle(root) == UIUserInterfaceStyleDark);
    NSNumber *prevDark = objc_getAssociatedObject(containerVC, &kDKNoteLastDarkStateKey);
    if (!dark) {
        if (prevDark && prevDark.boolValue) {
            DKNoteRestoreAllThemedViews();
            for (UIView *child in root.subviews) {
                if ([child isKindOfClass:NSClassFromString(@"AWECommentInputViewSwiftImpl.CommentInputContainerView")]) {
                    DKNoteSyncEditor(child, NO);
                }
            }
        }
        objc_setAssociatedObject(containerVC, &kDKNoteLastDarkStateKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (prevDark && prevDark.boolValue) {
            [containerVC setNeedsStatusBarAppearanceUpdate];
            DKNoteRefreshNativeTopBars();
            DKNoteRefreshNativeBottomBars();
        }
        return;
    }

    if (nativeDark && pluginStyle != UIUserInterfaceStyleDark && root.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) {
        if (!objc_getAssociatedObject(root, &kDKNoteOrigOverrideStyleKey)) {
            objc_setAssociatedObject(root, &kDKNoteOrigOverrideStyleKey, @(root.overrideUserInterfaceStyle), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        DKNoteRecordThemedView(root);
        root.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    }

    DKNoteSetTrackedBackground(root, DKNoteDarkPageColor());
    for (UIViewController *child in containerVC.childViewControllers) {
        if (child.isViewLoaded && child.view) {
            DKInsSyncNativeSystemThemeWithOptions(child.view, syncSystem, NO);
            if (CGRectGetHeight(child.view.bounds) >= 200.0) {
                DKNoteSetTrackedBackground(child.view, DKNoteDarkPageColor());
            }
        }
        for (UIViewController *grand in child.childViewControllers) {
            if (grand.isViewLoaded && grand.view) {
                DKInsSyncNativeSystemThemeWithOptions(grand.view, syncSystem, NO);
                if (CGRectGetHeight(grand.view.bounds) >= 200.0) {
                    DKNoteSetTrackedBackground(grand.view, DKNoteDarkPageColor());
                }
            }
        }
    }
    DKNoteWalkFullPageContainers(root, YES, 0);

    objc_setAssociatedObject(containerVC, &kDKNoteLastDarkStateKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!prevDark || !prevDark.boolValue) {
        [containerVC setNeedsStatusBarAppearanceUpdate];
        DKNoteRefreshNativeTopBars();
        DKNoteRefreshNativeBottomBars();
    }
}

void DKNoteRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKNoteRefresh(); });
        return;
    }
    for (UIViewController *vc in gDKNoteFullPageControllers.allObjects) {
        DKNoteSyncFullPageAppearance(vc);
    }
    for (UIView *renderView in gDKNoteRenderViews.allObjects) DKNoteSync(renderView);
    DKNoteRefreshNativeTopBars();
    DKNoteRefreshNativeBottomBars();
}

%group DKNoteFullPageAppearanceHooks
%hook DKNoteFullPageContainerVC
- (void)viewDidLoad {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (NSThread.isMainThread) DKNoteSyncFullPageAppearance(vc);
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (NSThread.isMainThread) DKNoteSyncFullPageAppearance(vc);
}
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (NSThread.isMainThread) DKNoteSyncFullPageAppearance(vc);
}
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (NSThread.isMainThread) DKNoteSyncFullPageAppearance(vc);
}
- (void)awe_themeReload {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (NSThread.isMainThread) DKNoteSyncFullPageAppearance(vc);
}
- (UIStatusBarStyle)preferredStatusBarStyle {
    UIViewController *vc = (UIViewController *)self;
    if (vc.isViewLoaded && DKNotePageStyle(vc.view) == UIUserInterfaceStyleDark) {
        return UIStatusBarStyleLightContent;
    }
    return %orig;
}
- (UIViewController *)childViewControllerForStatusBarStyle {
    UIViewController *vc = (UIViewController *)self;
    if (vc.isViewLoaded && DKNotePageStyle(vc.view) == UIUserInterfaceStyleDark) {
        return nil;
    }
    return %orig;
}
%end
%end

%group DKNoteFullPageListAppearanceHooks
%hook DKNoteFullPageListVC
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (!NSThread.isMainThread || !vc.isViewLoaded) return;
    UIViewController *owner = DKNoteOwningFullPageContainer(vc.view);
    if (!owner) return;
    BOOL dark = (DKNotePageStyle(owner.view) == UIUserInterfaceStyleDark);
    if (!dark) return;
    DKNoteSetTrackedBackground(vc.view, DKNoteDarkPageColor());
    for (UIView *sub in vc.view.subviews) {
        if ([sub isKindOfClass:UICollectionView.class]) {
            DKNoteSyncCollectionViewSurface((UICollectionView *)sub, YES);
        }
    }
}
- (void)collectionView:(UICollectionView *)collectionView willDisplayCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)indexPath {
    %orig;
    if (!NSThread.isMainThread || !cell) return;
    UIViewController *owner = DKNoteOwningFullPageContainer(collectionView ?: cell);
    if (owner && DKNotePageStyle(owner.view) == UIUserInterfaceStyleDark) {
        DKNoteSyncSingleListElement(cell, YES);
    }
}
- (void)collectionView:(UICollectionView *)collectionView willDisplaySupplementaryView:(UICollectionReusableView *)view forElementKind:(NSString *)elementKind atIndexPath:(NSIndexPath *)indexPath {
    %orig;
    if (!NSThread.isMainThread || !view) return;
    UIViewController *owner = DKNoteOwningFullPageContainer(collectionView ?: view);
    if (owner && DKNotePageStyle(owner.view) == UIUserInterfaceStyleDark) {
        DKNoteSyncSingleListElement(view, YES);
    }
}
%end
%end

%group DKNoteCommentInputAppearanceHooks
%hook DKNoteCommentInputView
- (void)layoutSubviews {
    %orig;
    UIView *v = (UIView *)self;
    if (!NSThread.isMainThread) return;
    BOOL dark = (DKNotePageStyle(v) == UIUserInterfaceStyleDark);
    if (dark) {
        DKNoteSyncCommentInputViewAppearance(v, YES);
    }
}
%end
%end

%group DKNoteInlineCommentTextHooks
%hook DKNoteInlineCommentYYLabel
- (void)setTextLayout:(id)layout {
    %orig;
    UIView *v = (UIView *)self;
    if (!NSThread.isMainThread || gDKNoteThemeWriting || !layout || gDKNoteFullPageControllers.count == 0) return;
    UIViewController *owner = DKNoteOwningFullPageContainer(v);
    if (owner && DKNotePageStyle(owner.view) == UIUserInterfaceStyleDark) {
        DKNoteApplyDarkInkToYYLabel(v, DKNoteIsInsideCommentInput(v) ? 0.56 : 0.92);
    }
}
- (void)setAttributedText:(NSAttributedString *)attributedText {
    %orig;
    UIView *v = (UIView *)self;
    if (!NSThread.isMainThread || gDKNoteThemeWriting || attributedText.length == 0 || gDKNoteFullPageControllers.count == 0) return;
    UIViewController *owner = DKNoteOwningFullPageContainer(v);
    if (owner && DKNotePageStyle(owner.view) == UIUserInterfaceStyleDark) {
        DKNoteApplyDarkInkToYYLabel(v, DKNoteIsInsideCommentInput(v) ? 0.56 : 0.92);
    }
}
- (void)setTextColor:(UIColor *)textColor {
    %orig;
    UIView *v = (UIView *)self;
    if (!NSThread.isMainThread || gDKNoteThemeWriting || !textColor || gDKNoteFullPageControllers.count == 0) return;
    UIViewController *owner = DKNoteOwningFullPageContainer(v);
    if (owner && DKNotePageStyle(owner.view) == UIUserInterfaceStyleDark) {
        DKNoteApplyDarkInkToYYLabel(v, DKNoteIsInsideCommentInput(v) ? 0.56 : 0.92);
    }
}
%end
%end

%group DKNoteInlineCommentBaseLabelHooks
%hook DKNoteInlineCommentBaseLabel
- (void)setTextLayout:(id)layout {
    %orig;
    UIView *v = (UIView *)self;
    if (!NSThread.isMainThread || gDKNoteThemeWriting || !layout || gDKNoteFullPageControllers.count == 0) return;
    UIViewController *owner = DKNoteOwningFullPageContainer(v);
    if (owner && DKNotePageStyle(owner.view) == UIUserInterfaceStyleDark) {
        DKNoteApplyDarkInkToYYLabel(v, DKNoteIsInsideCommentInput(v) ? 0.56 : 0.92);
    }
}
- (void)setAttributedText:(NSAttributedString *)attributedText {
    %orig;
    UIView *v = (UIView *)self;
    if (!NSThread.isMainThread || gDKNoteThemeWriting || attributedText.length == 0 || gDKNoteFullPageControllers.count == 0) return;
    UIViewController *owner = DKNoteOwningFullPageContainer(v);
    if (owner && DKNotePageStyle(owner.view) == UIUserInterfaceStyleDark) {
        DKNoteApplyDarkInkToYYLabel(v, DKNoteIsInsideCommentInput(v) ? 0.56 : 0.92);
    }
}
- (void)setTextColor:(UIColor *)textColor {
    %orig;
    UIView *v = (UIView *)self;
    if (!NSThread.isMainThread || gDKNoteThemeWriting || !textColor || gDKNoteFullPageControllers.count == 0) return;
    UIViewController *owner = DKNoteOwningFullPageContainer(v);
    if (owner && DKNotePageStyle(owner.view) == UIUserInterfaceStyleDark) {
        DKNoteApplyDarkInkToYYLabel(v, DKNoteIsInsideCommentInput(v) ? 0.56 : 0.92);
    }
}
%end
%end

%group DKNoteInlineCommentFooterHooks
%hook DKNoteInlineCommentFooterView
- (void)layoutSubviews {
    %orig;
    UIView *v = (UIView *)self;
    if (!NSThread.isMainThread || gDKNoteThemeWriting) return;
    UIViewController *owner = DKNoteOwningFullPageContainer(v);
    if (owner && DKNotePageStyle(owner.view) == UIUserInterfaceStyleDark) {
        DKNoteAdaptCellSubtreeForDark(v, NO, 0);
    }
}
%end
%end

%group DKNoteBottomBarHitHooks
%hook DKNoteBottomBar
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *result = %orig;
    return result && NSThread.isMainThread ? DKNoteGlassTargetAtPoint(self, point) ?: result : result;
}
%end
%end

%ctor {
    gDKNoteRenderViews = [NSHashTable weakObjectsHashTable];
    gDKNoteFullPageControllers = [NSHashTable weakObjectsHashTable];
    gDKNoteThemedViews = [NSHashTable weakObjectsHashTable];
    DKSettingsRegister(DKKeyNoteDetailGlass, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeGlassChoice(DKKeyNoteDetailGlass, DKKeyNoteDetailGlassClear, @"图文详情页液态玻璃", ^{
            DKNoteRefresh();
        });
        return DKSettingsWithInfo(item,
            @"点开图文文案后的详情页：返回、头像、用户名、关注、搜索和底部输入框、互动按钮换成悬浮玻璃，顶栏和底栏透明，内容从栏下方滚过。关闭时保持抖音原生样式。");
    });

    gDKNoteTopBarClass = objc_getClass("AWEUGCKMPImpl.FullPageFeedKMPTopBarView");
    gDKNoteBottomBarClass = objc_getClass("AWEUGCKMPImpl.FullPageFeedKMPBottomBarView");
    gDKNoteInheritedClass = objc_getClass("DanceUI._InheritedView");
    gDKNoteDrawingClass = objc_getClass("DanceUI.CGDrawingView");
    gDKNoteShapeClass = objc_getClass("DanceUI._UIShapeHitTestingView");
    gDKNoteGraphicsClass = objc_getClass("DanceUI._UIGraphicsView");
    gDKNoteInputClass = objc_getClass("AWEKnowledgeRichContentImpl.FullPageFeedCommentInputView");
    gDKNoteFullPageContainerClass = objc_getClass("AWEFullPageFeedContainerViewController");
    gDKNoteTabListVCClass = objc_getClass("AWEKnowledgeRichContentImpl.FullPageFeedTabListViewController");
    gDKNoteFullPageListVCClass = objc_getClass("AWEKnowledgeRichContentImpl.FullPageFeedListViewController");
    gDKNoteAlbumSliderClass = objc_getClass("AFDFullPageSliderContainer");
    gDKNoteKMPArticleHostClass = objc_getClass("AWEUGCKMPImpl.KMPArticleAreaHostContainerView");
    gDKNoteYYLabelBaseClass = objc_getClass("YYLabel");
    Class baseCommentLabelCls = objc_getClass("AWECommentPanelListSwiftImpl.BaseCellCommentLabel");
    gDKNoteInlineCommentYYLabelClass = gDKNoteYYLabelBaseClass ?: baseCommentLabelCls;
    if (baseCommentLabelCls && gDKNoteYYLabelBaseClass
        && ![baseCommentLabelCls isSubclassOfClass:gDKNoteYYLabelBaseClass]
        && [baseCommentLabelCls instancesRespondToSelector:@selector(setTextLayout:)]
        && [baseCommentLabelCls instancesRespondToSelector:@selector(setAttributedText:)]
        && [baseCommentLabelCls instancesRespondToSelector:@selector(setTextColor:)]) {
        gDKNoteInlineCommentBaseLabelClass = baseCommentLabelCls;
    }
    gDKNoteInlineCommentFooterClass = objc_getClass("AWECommentPanelListSwiftImpl.CommentBaseFooterView")
        ?: objc_getClass("AWECommentPanelListSwiftImpl.CommentFooterView");

    if (gDKNoteFullPageContainerClass) {
        %init(DKNoteFullPageAppearanceHooks, DKNoteFullPageContainerVC=gDKNoteFullPageContainerClass);
    }
    if (gDKNoteFullPageListVCClass) {
        %init(DKNoteFullPageListAppearanceHooks, DKNoteFullPageListVC=gDKNoteFullPageListVCClass);
    }
    if (gDKNoteInputClass) {
        %init(DKNoteCommentInputAppearanceHooks, DKNoteCommentInputView=gDKNoteInputClass);
    }
    if (gDKNoteInlineCommentYYLabelClass) {
        %init(DKNoteInlineCommentTextHooks, DKNoteInlineCommentYYLabel=gDKNoteInlineCommentYYLabelClass);
    }
    if (gDKNoteInlineCommentBaseLabelClass) {
        %init(DKNoteInlineCommentBaseLabelHooks, DKNoteInlineCommentBaseLabel=gDKNoteInlineCommentBaseLabelClass);
    }
    if (gDKNoteInlineCommentFooterClass) {
        %init(DKNoteInlineCommentFooterHooks, DKNoteInlineCommentFooterView=gDKNoteInlineCommentFooterClass);
    }

    if (DKGlassOSAvailable() && (gDKNoteTopBarClass || gDKNoteBottomBarClass)) {
        DKComposeObserveRenderLayout(^(UIView *renderView) { DKNoteSync(renderView); });
        if (gDKNoteBottomBarClass) %init(DKNoteBottomBarHitHooks, DKNoteBottomBar=gDKNoteBottomBarClass);
    }
}
