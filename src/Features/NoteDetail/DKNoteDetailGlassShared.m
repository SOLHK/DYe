#import "DKNoteDetailGlassShared.h"
#import "DKGlassGuard.h"
#import "DKKeys.h"
#import "DKUtils.h"

#import <objc/runtime.h>

const CGFloat kDKNoteTopHeight = 40.0;
const CGFloat kDKNoteEdge = 8.0;
const CGFloat kDKNoteClusterGap = 4.0;
const CGFloat kDKNoteGlassMergeSpacing = 2.0;
const CGFloat kDKNoteNamePadding = 12.0;

static char kDKNoteGlassHitsKey;
static char kDKNoteScrollerClippingKey;
static char kDKNoteSharedOrigBgKey;
static char kDKNoteSharedAppliedBgKey;

@interface DKNoteGlassHit ()
@property (nonatomic) CGRect rect;
@property (nonatomic, weak) UIView *target;
@end

@interface DKNoteScrollerClipping : NSObject
@property (nonatomic, weak) UIScrollView *scroller;
@property (nonatomic) BOOL clipsToBounds;
@end
@implementation DKNoteScrollerClipping
@end

@implementation DKNoteGlassHit
+ (instancetype)hitWithRect:(CGRect)rect target:(UIView *)target {
    DKNoteGlassHit *hit = [self new];
    hit.rect = rect;
    hit.target = target;
    return hit;
}
@end

id DKNoteTrackedOriginalBackground(UIView *view) {
    return view ? objc_getAssociatedObject(view, &kDKNoteSharedOrigBgKey) : nil;
}

UIColor *DKNoteTrackedAppliedBackground(UIView *view) {
    return view ? objc_getAssociatedObject(view, &kDKNoteSharedAppliedBgKey) : nil;
}

void DKNoteSetTrackedBackgroundRecord(UIView *view, id originalBg, UIColor *appliedBg) {
    if (!view) return;
    objc_setAssociatedObject(view, &kDKNoteSharedOrigBgKey, originalBg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kDKNoteSharedAppliedBgKey, appliedBg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL DKNoteColorLuminanceAlpha(UIColor *color, UITraitCollection *traits, CGFloat *lumOut, CGFloat *alphaOut) {
    if (!color) return NO;
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![resolved getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat w = 0;
        if ([resolved getWhite:&w alpha:&a]) {
            r = g = b = w;
        } else {
            CGColorRef cg = resolved.CGColor;
            if (!cg) return NO;
            size_t n = CGColorGetNumberOfComponents(cg);
            const CGFloat *c = CGColorGetComponents(cg);
            if (!c || n < 2) return NO;
            if (n == 2) { r = g = b = c[0]; a = c[1]; }
            else { r = c[0]; g = c[1]; b = c[2]; a = (n >= 4 ? c[3] : 1.0); }
        }
    }
    if (lumOut) *lumOut = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    if (alphaOut) *alphaOut = a;
    return YES;
}

// 0 = 透明/未决，1 = 原生深色底板，-1 = 原生浅色底板
static NSInteger DKNoteClassifyNativeSurface(UIView *view) {
    if (!view) return 0;
    id saved = DKNoteTrackedOriginalBackground(view);
    UIColor *applied = DKNoteTrackedAppliedBackground(view);
    BOOL stillShowingApplied = (saved != nil && applied != nil && view.backgroundColor != nil
                                && [view.backgroundColor isEqual:applied]);
    UIColor *bg = stillShowingApplied ? ((saved == NSNull.null) ? nil : (UIColor *)saved) : view.backgroundColor;
    CGFloat lum = 0, a = 0;
    if (!DKNoteColorLuminanceAlpha(bg, view.traitCollection, &lum, &a) || a < 0.82) return 0;
    if (lum < 0.25) return 1;
    if (lum >= 0.72) return -1;
    return 0;
}

BOOL DKNoteNativeSurfaceIsDark(UIView *view) {
    if (!view) return NO;
    static Class sFullPageCls = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sFullPageCls = NSClassFromString(@"AWEFullPageFeedContainerViewController");
    });
    if (!sFullPageCls) return NO;
    UIViewController *owner = nil;
    for (UIResponder *resp = view; resp; resp = resp.nextResponder) {
        if ([resp isKindOfClass:sFullPageCls]) {
            owner = (UIViewController *)resp;
            break;
        }
    }
    if (!owner || !owner.isViewLoaded) return NO;
    NSInteger rootKind = DKNoteClassifyNativeSurface(owner.view);
    if (rootKind != 0) return rootKind > 0;
    for (UIViewController *child in owner.childViewControllers) {
        if (!child.isViewLoaded) continue;
        NSInteger childKind = DKNoteClassifyNativeSurface(child.view);
        if (childKind != 0) return childKind > 0;
        for (UIViewController *grand in child.childViewControllers) {
            if (!grand.isViewLoaded) continue;
            NSInteger grandKind = DKNoteClassifyNativeSurface(grand.view);
            if (grandKind != 0) return grandKind > 0;
            for (UIView *sub in grand.view.subviews) {
                if ([sub isKindOfClass:UICollectionView.class] && CGRectGetHeight(sub.bounds) > 120.0) {
                    NSInteger cvKind = DKNoteClassifyNativeSurface(sub);
                    if (cvKind != 0) return cvKind > 0;
                }
            }
        }
    }
    return NO;
}

// Aweme can force its window light while the scene remains dark. Observe
// the scene itself, since that override also blocks child trait callbacks.
UIUserInterfaceStyle DKNotePageStyle(UIView *bar) {
    UIWindowScene *scene = bar.window.windowScene;
    if (@available(iOS 17.0, *)) {
        static char observed;
        if (scene && !objc_getAssociatedObject(scene, &observed)) {
            [scene registerForTraitChanges:@[UITraitUserInterfaceStyle.class]
                               withHandler:^(__unused UIWindowScene *changed, __unused UITraitCollection *previous) {
                DKNoteRefresh();
            }];
            objc_setAssociatedObject(scene, &observed, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    UIUserInterfaceStyle pluginStyle = DKPluginInterfaceStyle(bar);
    if (pluginStyle == UIUserInterfaceStyleDark) return UIUserInterfaceStyleDark;
    if (DKNoteNativeSurfaceIsDark(bar)) return UIUserInterfaceStyleDark;
    return pluginStyle;
}

void DKNoteStyleGlass(UIVisualEffectView *glass, UIView *bar, CGFloat radius) {
    if (!glass) return;
    UIUserInterfaceStyle style = DKNotePageStyle(bar);
    if (glass.overrideUserInterfaceStyle != style) glass.overrideUserInterfaceStyle = style;
    UIView *content = glass.contentView;
    content.layer.cornerRadius = radius;
    if (content.backgroundColor && CGColorGetAlpha(content.backgroundColor.CGColor) > 0.001) {
        content.backgroundColor = UIColor.clearColor;
    }
}

BOOL DKNoteGlassEnabled(void) {
    return DKGlassOSAvailable() && DKPrefBool(DKKeyNoteDetailGlass);
}

void DKNoteSetGlassHits(UIView *bar, NSArray<DKNoteGlassHit *> *hits) {
    objc_setAssociatedObject(bar, &kDKNoteGlassHitsKey, hits, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

UIView *DKNoteGlassTargetAtPoint(UIView *bar, CGPoint point) {
    NSArray<DKNoteGlassHit *> *hits = objc_getAssociatedObject(bar, &kDKNoteGlassHitsKey);
    for (DKNoteGlassHit *hit in hits) {
        if (!CGRectContainsPoint(hit.rect, point)) continue;
        UIView *target = hit.target;
        for (UIView *view = target; view; view = view.superview) {
            if (view.hidden || view.alpha <= 0.01 || !view.userInteractionEnabled) break;
            if (view == bar) return target;
        }
    }
    return nil;
}

UIScrollView *DKNoteScrollerForBar(UIView *bar) {
    Class scrollerClass = objc_getClass("AWETabListContainerScrollView");
    for (UIView *sibling in bar.superview.subviews) {
        if (sibling == bar) continue;
        if ([sibling isKindOfClass:scrollerClass]) return (UIScrollView *)sibling;
        for (UIView *child in sibling.subviews) {
            if ([child isKindOfClass:scrollerClass]) return (UIScrollView *)child;
        }
    }
    return nil;
}

// 关闭外层滚动视图裁剪，让内容从顶栏下方滚过。
void DKNoteSetContentOverflow(UIView *bar, BOOL overflow) {
    UIScrollView *scroller = overflow ? DKNoteScrollerForBar(bar) : nil;
    DKNoteScrollerClipping *saved = objc_getAssociatedObject(bar, &kDKNoteScrollerClippingKey);
    if (saved && (!scroller || saved.scroller != scroller)) {
        saved.scroller.clipsToBounds = saved.clipsToBounds;
        objc_setAssociatedObject(bar, &kDKNoteScrollerClippingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        saved = nil;
    }
    if (!scroller) return;
    if (!saved) {
        saved = [DKNoteScrollerClipping new];
        saved.scroller = scroller;
        saved.clipsToBounds = scroller.clipsToBounds;
        objc_setAssociatedObject(bar, &kDKNoteScrollerClippingKey, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (scroller.clipsToBounds) scroller.clipsToBounds = NO;
}
