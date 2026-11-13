// 底部栏目保留原生内容与手势，玻璃和前景共用底栏的横向范围。
#import "DKRelatedBarBackground.h"
#import "DKPlaybackCatalog.h"
#import "DKPlaybackCleanRules.h"
#import "DKPlaybackOverlay.h"
#import "DKGlassFlexView.h"
#import "DKGlassTabBar.h"
#import "DKMusicEntryGlass.h"
#import "DKViewAdjust.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import <objc/runtime.h>

@interface DKRelatedBarGlass : DKGlassFlexView
@property (nonatomic) BOOL usesClearGlass;
@end
@implementation DKRelatedBarGlass
@end

static char kDKRelatedBarGlassKey;
static char kDKRelatedBarContentKey;
static BOOL gDKRelatedBarBackgroundUsed;
static BOOL gDKRelatedBarGlassUsed;

static BOOL DKRelatedBarColorVisible(UIColor *color) {
    return color && CGColorGetAlpha(color.CGColor) > 0;
}

// 底色衬在其他内容下面才算背景：容器、带底色的文字（标签胶囊）、盖住同级内容的空白视图。
// 不遮挡内容的小色块（分隔圆点）本身就是内容。
static BOOL DKRelatedBarViewIsBackdrop(UIView *view) {
    if (!DKRelatedBarColorVisible(view.backgroundColor)) return NO;
    if (view.subviews.count || [view respondsToSelector:@selector(attributedText)]) return YES;
    for (UIView *sibling in view.superview.subviews) {
        if (sibling == view || [sibling isKindOfClass:DKRelatedBarGlass.class]
            || sibling.hidden || CGRectIsEmpty(sibling.bounds)) continue;
        if (CGRectContainsPoint(view.frame, sibling.center)) return YES;
    }
    return NO;
}

static void DKRelatedBarSyncBackdrops(UIView *view, BOOL transparent) {
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:DKRelatedBarGlass.class]) continue;
        if (!transparent || DKAdjustBackgroundCleared(subview) || DKRelatedBarViewIsBackdrop(subview)) {
            DKAdjustClearBackground(subview, transparent);
        }
        DKRelatedBarSyncBackdrops(subview, transparent);
    }
}

void DKRelatedBarSyncGlass(UIView *host, CGRect frame) {
    DKRelatedBarGlass *glass = objc_getAssociatedObject(host, &kDKRelatedBarGlassKey);
    if (CGRectIsEmpty(frame)) {
        if (glass) {
            [glass removeFromSuperview];
            objc_setAssociatedObject(host, &kDKRelatedBarGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    if (@available(iOS 26.0, *)) {
        BOOL needsEffect = glass.effect == nil;
        if (!glass) {
            glass = [[DKRelatedBarGlass alloc] initWithFrame:frame];
            glass.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
            glass.userInteractionEnabled = NO;
            glass.accessibilityElementsHidden = YES;
            glass.flexSourceView = host;
            objc_setAssociatedObject(host, &kDKRelatedBarGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        BOOL clear = DKPrefBool(DKKeyGlassTabBarClear);
        UIUserInterfaceStyle style = host.window.windowScene.traitCollection.userInterfaceStyle;
        if (needsEffect || glass.usesClearGlass != clear || glass.overrideUserInterfaceStyle != style) {
            glass.usesClearGlass = clear;
            glass.overrideUserInterfaceStyle = style;
            glass.effect = DKGlassTabBarMakeEffect(style, YES);
        }
        if (!CGRectEqualToRect(glass.frame, frame)) glass.frame = frame;
        if (host.subviews.firstObject != glass) [host insertSubview:glass atIndex:0];
    }
}

static BOOL DKRelatedBarRestoreTransform(UIView *content) {
    if (!objc_getAssociatedObject(content, &kDKRelatedBarContentKey)) return NO;
    DKAdjustTransform(content, CGAffineTransformIdentity);
    objc_setAssociatedObject(content, &kDKRelatedBarContentKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return YES;
}

void DKRelatedBarRestoreContent(UIView *content) {
    if (!DKRelatedBarRestoreTransform(content)) return;
    DKAdjustClearBackground(content, NO);
    DKRelatedBarSyncBackdrops(content, NO);
}

static CGRect DKRelatedBarFrame(UIView *row) {
    CGRect bounds = CGRectInset(row.bounds, 0.0, 2.0);
    if (CGRectIsEmpty(bounds)) return CGRectNull;
    CGRect group = DKGlassTabBarGroupFrame(row);
    if (CGRectIsNull(group)) return CGRectInset(bounds, 16.0, 0.0);

    // 用底栏的左右边缘，纵向沿用栏目原有位置与高度。
    CGRect span = CGRectMake(CGRectGetMinX(group), CGRectGetMinY(bounds),
                             CGRectGetWidth(group), CGRectGetHeight(bounds));
    return CGRectIntersection(bounds, span);
}

static void DKRelatedBarFitContent(UIView *row, CGRect frame) {
    BOOL enabled = !CGRectIsEmpty(frame);
    CGFloat scale = enabled ? CGRectGetWidth(frame) / CGRectGetWidth(row.bounds) : 1.0;
    for (UIView *content in row.subviews) {
        if ([content isKindOfClass:DKRelatedBarGlass.class]) continue;
        if (!enabled) {
            DKRelatedBarRestoreTransform(content);
            continue;
        }
        // 宿主内部按原生宽度排布。只映射横轴，图标、文字、尾箭头和原生手势一起收进胶囊。
        CGFloat center = content.center.x;
        CGFloat target = CGRectGetMinX(frame) + (center - CGRectGetMinX(row.bounds)) * scale;
        DKAdjustTransform(content, CGAffineTransformMake(scale, 0.0, 0.0, 1.0, target - center, 0.0));
        objc_setAssociatedObject(content, &kDKRelatedBarContentKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

void DKRelatedBarBackgroundApplyStack(UIView *stack) {
    DKMusicEntryGlassApplyStack(stack);
    BOOL transparent = DKPrefBool(DKKeyPlaybackBottomBarTransparent);
    BOOL glassEnabled = DKGlassTabBarActive();
    if (!transparent && !glassEnabled && !gDKRelatedBarBackgroundUsed && !gDKRelatedBarGlassUsed) return;
    if (!DKPlaybackCatalogStackIsBottom(stack)) return;
    // 清屏页的底部容器放的是倍速等控件，不是相关栏目。
    if (DKPlaybackOverlayIsPureControl(stack)) {
        transparent = NO;
        glassEnabled = NO;
    }
    if (transparent) gDKRelatedBarBackgroundUsed = YES;

    for (UIView *row in ((UIStackView *)stack).arrangedSubviews) {
        BOOL hadGlass = objc_getAssociatedObject(row, &kDKRelatedBarGlassKey) != nil;
        CGRect frame = CGRectNull;
        DKDisplayMode mode;
        if (glassEnabled && !row.hidden && row.alpha > 0.01) {
            NSString *key = DKCleanKeyForRow(row);
            if (([key isEqualToString:DKKeyPlaybackRelatedSearchMode]
                || [key isEqualToString:DKKeyPlaybackVideoCollectionMode])
                && DKPlaybackCatalogRowMode(row, &mode) && mode == DKDisplayModeShow) {
                frame = DKRelatedBarFrame(row);
            }
        }
        BOOL useGlass = !CGRectIsEmpty(frame);
        if (hadGlass || useGlass || (gDKRelatedBarBackgroundUsed && DKCleanRowElement(row))) {
            DKRelatedBarSyncBackdrops(row, transparent || useGlass);
        }
        if (hadGlass || useGlass) {
            DKAdjustClearBackground(row, useGlass);
            DKRelatedBarFitContent(row, frame);
            DKRelatedBarSyncGlass(row, frame);
            if (useGlass) gDKRelatedBarGlassUsed = YES;
        }
    }
}

static void DKRelatedBarCollectColors(UIView *view, NSMutableArray<NSString *> *cleared, NSMutableArray<NSString *> *remaining) {
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:DKRelatedBarGlass.class]) continue;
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
    DKRelatedBarGlass *glass = objc_getAssociatedObject(row, &kDKRelatedBarGlassKey);
    return [NSString stringWithFormat:@"      背景透明=%d 已清底色=[%@] 保留底色=[%@] 栏目玻璃=%@\n",
        DKPrefBool(DKKeyPlaybackBottomBarTransparent),
        [cleared componentsJoinedByString:@" "], [remaining componentsJoinedByString:@" "],
        glass.superview == row ? NSStringFromCGRect(glass.frame) : @"无"];
}
