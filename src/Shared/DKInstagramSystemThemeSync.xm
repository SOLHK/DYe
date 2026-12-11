// Scoped system appearance for the native views used by INS pages.
#import "DKInstagramSystemThemeSync.h"
#import "DKInstagramRuntimeBridge.h"
#import "DouyinHeaders.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

@interface UIView (DKInsNativeThemeSync)
- (void)awe_preferLightTheme;
- (void)awe_themeReloadShouldEnumerateSubviews:(BOOL)enumerate canOptimize:(BOOL)optimize;
@end

static char kSavedStyleKey;
static char kAppliedStyleKey;
static char kAppliedNativePreferenceKey;
static char kAppliedNativePreferenceStyleKey;
static BOOL sDKInsThemeSyncing = NO;
static NSHashTable<UIView *> *sDKInsPendingThemeReloadViews = nil;
static BOOL sDKInsThemeReloadScheduled = NO;

BOOL DKInsIsNativeSystemThemeSyncing(void) {
    return sDKInsThemeSyncing;
}

static void DKInsScheduleCoalescedNativeThemeSubtreeReload(UIView *view) {
    if (!view) return;
    if (!sDKInsPendingThemeReloadViews) {
        sDKInsPendingThemeReloadViews = [NSHashTable weakObjectsHashTable];
    }
    [sDKInsPendingThemeReloadViews addObject:view];
    if (sDKInsThemeReloadScheduled) return;
    sDKInsThemeReloadScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        sDKInsThemeReloadScheduled = NO;
        NSArray<UIView *> *candidates = sDKInsPendingThemeReloadViews.allObjects;
        [sDKInsPendingThemeReloadViews removeAllObjects];
        if (candidates.count == 0) return;

        NSMutableArray<UIView *> *roots = [NSMutableArray arrayWithCapacity:candidates.count];
        for (UIView *v in candidates) {
            if (!v.window || ![v respondsToSelector:@selector(awe_themeReloadShouldEnumerateSubviews:canOptimize:)]) {
                continue;
            }
            BOOL coveredByAncestor = NO;
            for (UIView *anc = v.superview; anc; anc = anc.superview) {
                if ([candidates containsObject:anc] && anc.window == v.window) {
                    coveredByAncestor = YES;
                    break;
                }
            }
            if (!coveredByAncestor) [roots addObject:v];
        }
        if (roots.count == 0) return;

        [UIView performWithoutAnimation:^{
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            BOOL prevSync = sDKInsThemeSyncing;
            sDKInsThemeSyncing = YES;
            @try {
                for (UIView *rootView in roots) {
                    [rootView awe_themeReloadShouldEnumerateSubviews:YES canOptimize:NO];
                }
            } @finally {
                sDKInsThemeSyncing = prevSync;
                [CATransaction commit];
            }
        }];
    });
}

void DKInsSyncNativeSystemThemeWithOptions(UIView *view, BOOL active, BOOL enumerateSubtree) {
    if (!NSThread.isMainThread || !view || sDKInsThemeSyncing) return;
    NSNumber *applied = objc_getAssociatedObject(view, &kAppliedStyleKey);
    if (!active && !applied) return;

    BOOL ownsPreference = [objc_getAssociatedObject(view, &kAppliedNativePreferenceKey) boolValue];
    NSNumber *appliedPrefStyle = objc_getAssociatedObject(view, &kAppliedNativePreferenceStyleKey);

    UIUserInterfaceStyle style;
    if (active) {
        style = DKInsPageInterfaceStyle(view);
        BOOL styleUnchanged = (applied && applied.integerValue == style && view.overrideUserInterfaceStyle == style);
        BOOL prefUnchanged = (!ownsPreference || (appliedPrefStyle && appliedPrefStyle.integerValue == style));
        if (styleUnchanged && prefUnchanged) return;
        if (!applied) {
            objc_setAssociatedObject(view, &kSavedStyleKey, @(view.overrideUserInterfaceStyle),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        objc_setAssociatedObject(view, &kAppliedStyleKey, @(style), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        style = (UIUserInterfaceStyle)[objc_getAssociatedObject(view, &kSavedStyleKey) integerValue];
        objc_setAssociatedObject(view, &kSavedStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kAppliedStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (view.overrideUserInterfaceStyle != applied.integerValue) style = view.overrideUserInterfaceStyle;
    }

    BOOL didMutateTheme = NO;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    sDKInsThemeSyncing = YES;
    @try {
        if (view.overrideUserInterfaceStyle != style) {
            view.overrideUserInterfaceStyle = style;
            didMutateTheme = YES;
        }

        // Only take ownership of a native preference that can be removed on disable.
        if (active && (ownsPreference
            || ([view respondsToSelector:@selector(awe_hasPreferredTheme)]
                && [view respondsToSelector:@selector(awe_preferLightTheme)]
                && [view respondsToSelector:@selector(awe_preferDarkTheme)]
                && [view respondsToSelector:@selector(awe_cancelPreferredTheme)]
                && ![view awe_hasPreferredTheme]))) {
            if (!ownsPreference || !appliedPrefStyle || appliedPrefStyle.integerValue != style) {
                objc_setAssociatedObject(view, &kAppliedNativePreferenceKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(view, &kAppliedNativePreferenceStyleKey, @(style), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                if (style == UIUserInterfaceStyleDark) [view awe_preferDarkTheme];
                else [view awe_preferLightTheme];
                didMutateTheme = YES;
            }
        } else if (!active && ownsPreference) {
            objc_setAssociatedObject(view, &kAppliedNativePreferenceKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kAppliedNativePreferenceStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [view awe_cancelPreferredTheme];
            didMutateTheme = YES;
        }

        if (view.overrideUserInterfaceStyle != style) {
            view.overrideUserInterfaceStyle = style;
            didMutateTheme = YES;
        }
    } @finally {
        sDKInsThemeSyncing = NO;
        [CATransaction commit];
    }

    if (enumerateSubtree && didMutateTheme && view.window
        && [view respondsToSelector:@selector(awe_themeReloadShouldEnumerateSubviews:canOptimize:)]) {
        DKInsScheduleCoalescedNativeThemeSubtreeReload(view);
    }
}

void DKInsSyncNativeSystemTheme(UIView *view, BOOL active) {
    DKInsSyncNativeSystemThemeWithOptions(view, active, YES);
}
