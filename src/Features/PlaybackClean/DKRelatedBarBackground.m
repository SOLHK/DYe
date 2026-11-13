// 底部栏目的背景透明与「相关搜索」的玻璃按钮共用原生行布局。
#import "DKRelatedBarBackground.h"
#import "DKPlaybackCatalog.h"
#import "DKPlaybackCleanRules.h"
#import "DKPlaybackOverlay.h"
#import "DKGlassFlexView.h"
#import "DKGlassTabBar.h"
#import "DKViewAdjust.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import <objc/runtime.h>

@interface DKRelatedSearchGlass : DKGlassFlexView
@property (nonatomic) BOOL usesClearGlass;
@end
@implementation DKRelatedSearchGlass
@end

static char kDKRelatedSearchGlassKey;
static BOOL gDKRelatedBarBackgroundUsed;
static BOOL gDKRelatedSearchGlassUsed;

static BOOL DKRelatedBarColorVisible(UIColor *color) {
    return color && CGColorGetAlpha(color.CGColor) > 0;
}

// 底色衬在其他内容下面才算背景：容器、带底色的文字（标签胶囊）、盖住同级内容的空白视图。
// 不遮挡内容的小色块（分隔圆点）本身就是内容。
static BOOL DKRelatedBarViewIsBackdrop(UIView *view) {
    if (!DKRelatedBarColorVisible(view.backgroundColor)) return NO;
    if (view.subviews.count || [view respondsToSelector:@selector(attributedText)]) return YES;
    for (UIView *sibling in view.superview.subviews) {
        if (sibling == view || [sibling isKindOfClass:DKRelatedSearchGlass.class]
            || sibling.hidden || CGRectIsEmpty(sibling.bounds)) continue;
        if (CGRectContainsPoint(view.frame, sibling.center)) return YES;
    }
    return NO;
}

static void DKRelatedBarSyncBackdrops(UIView *view, BOOL transparent) {
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:DKRelatedSearchGlass.class]) continue;
        if (!transparent || DKAdjustBackgroundCleared(subview) || DKRelatedBarViewIsBackdrop(subview)) {
            DKAdjustClearBackground(subview, transparent);
        }
        DKRelatedBarSyncBackdrops(subview, transparent);
    }
}

static void DKRelatedSearchSyncGlass(UIView *row, DKRelatedSearchGlass *glass, CGRect frame) {
    if (CGRectIsEmpty(frame)) {
        if (glass) {
            [glass removeFromSuperview];
            DKAdjustClearBackground(row, NO);
            objc_setAssociatedObject(row, &kDKRelatedSearchGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    if (@available(iOS 26.0, *)) {
        DKAdjustClearBackground(row, YES);
        BOOL needsEffect = glass.effect == nil;
        if (!glass) {
            glass = [[DKRelatedSearchGlass alloc] initWithFrame:frame];
            glass.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
            glass.userInteractionEnabled = NO;
            glass.accessibilityElementsHidden = YES;
            glass.flexSourceView = row;
            objc_setAssociatedObject(row, &kDKRelatedSearchGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            gDKRelatedSearchGlassUsed = YES;
        }
        BOOL clear = DKPrefBool(DKKeyGlassTabBarClear);
        UIUserInterfaceStyle style = row.window.windowScene.traitCollection.userInterfaceStyle;
        if (needsEffect || glass.usesClearGlass != clear || glass.overrideUserInterfaceStyle != style) {
            glass.usesClearGlass = clear;
            glass.overrideUserInterfaceStyle = style;
            glass.effect = DKGlassTabBarMakeEffect(style, YES);
        }
        if (!CGRectEqualToRect(glass.frame, frame)) glass.frame = frame;
        // 保留原生文字、箭头和点击入口，玻璃跟随整行且留在行界内。
        if (row.subviews.firstObject != glass) [row insertSubview:glass atIndex:0];
    }
}

void DKRelatedBarBackgroundApplyStack(UIView *stack) {
    BOOL transparent = DKPrefBool(DKKeyPlaybackBottomBarTransparent);
    BOOL glassEnabled = DKGlassTabBarActive();
    if (!transparent && !glassEnabled && !gDKRelatedBarBackgroundUsed && !gDKRelatedSearchGlassUsed) return;
    if (!DKPlaybackCatalogStackIsBottom(stack)) return;
    // 清屏页的底部容器放的是倍速等控件，不是相关栏目。
    if (DKPlaybackOverlayIsPureControl(stack)) {
        transparent = NO;
        glassEnabled = NO;
    }
    if (transparent) gDKRelatedBarBackgroundUsed = YES;

    for (UIView *row in ((UIStackView *)stack).arrangedSubviews) {
        DKRelatedSearchGlass *glass = objc_getAssociatedObject(row, &kDKRelatedSearchGlassKey);
        CGRect frame = CGRectNull;
        DKDisplayMode mode;
        if (glassEnabled && !row.hidden && row.alpha > 0.01
            && [DKCleanKeyForRow(row) isEqualToString:DKKeyPlaybackRelatedSearchMode]
            && DKPlaybackCatalogRowMode(row, &mode) && mode == DKDisplayModeShow) {
            frame = CGRectInset(row.bounds, 5.0, 2.0);
        }
        BOOL useGlass = !CGRectIsEmpty(frame);
        if (glass || useGlass || (gDKRelatedBarBackgroundUsed && DKCleanRowElement(row))) {
            DKRelatedBarSyncBackdrops(row, transparent || useGlass);
        }
        DKRelatedSearchSyncGlass(row, glass, frame);
    }
}

static void DKRelatedBarCollectColors(UIView *view, NSMutableArray<NSString *> *cleared, NSMutableArray<NSString *> *remaining) {
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:DKRelatedSearchGlass.class]) continue;
        NSString *name = [NSString stringWithFormat:@"%@(%.0fx%.0f)", NSStringFromClass(subview.class),
            CGRectGetWidth(subview.bounds), CGRectGetHeight(subview.bounds)];
        if (DKAdjustBackgroundCleared(subview)) [cleared addObject:name];
        else if (DKRelatedBarColorVisible(subview.backgroundColor)) [remaining addObject:name];
        DKRelatedBarCollectColors(subview, cleared, remaining);
    }
}

NSString *DKRelatedBarBackgroundRowStatus(UIView *row) {
    NSMutableArray<NSString *> *cleared = [NSMutableArray array];
    NSMutableArray<NSString *> *remaining = [NSMutableArray array];
    DKRelatedBarCollectColors(row, cleared, remaining);
    DKRelatedSearchGlass *glass = objc_getAssociatedObject(row, &kDKRelatedSearchGlassKey);
    return [NSString stringWithFormat:@"      背景透明=%d 已清底色=[%@] 保留底色=[%@] 相关搜索玻璃=%@\n",
        DKPrefBool(DKKeyPlaybackBottomBarTransparent),
        [cleared componentsJoinedByString:@" "], [remaining componentsJoinedByString:@" "],
        glass.superview == row ? NSStringFromCGRect(glass.frame) : @"无"];
}
