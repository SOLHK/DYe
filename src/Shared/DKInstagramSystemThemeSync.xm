// Scoped system appearance for the native views used by INS pages.
#import "DKInstagramSystemThemeSync.h"
#import "DKInstagramRuntimeBridge.h"
#import "DouyinHeaders.h"
#import <objc/runtime.h>

@interface UIView (DKInsNativeThemeSync)
- (void)awe_preferLightTheme;
- (void)awe_themeReloadShouldEnumerateSubviews:(BOOL)enumerate canOptimize:(BOOL)optimize;
@end

static char kSavedStyleKey;
static char kAppliedStyleKey;
static char kAppliedNativePreferenceKey;
static BOOL sDKInsThemeSyncing = NO;

void DKInsSyncNativeSystemTheme(UIView *view, BOOL active) {
    if (!view || sDKInsThemeSyncing) return;
    NSNumber *applied = objc_getAssociatedObject(view, &kAppliedStyleKey);
    if (!active && !applied) return;

    UIUserInterfaceStyle style;
    if (active) {
        style = DKInsPageInterfaceStyle(view);
        if (applied && applied.integerValue == style && view.overrideUserInterfaceStyle == style) return;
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

    if (view.overrideUserInterfaceStyle != style) view.overrideUserInterfaceStyle = style;

    BOOL ownsPreference = [objc_getAssociatedObject(view, &kAppliedNativePreferenceKey) boolValue];
    // Only take ownership of a native preference that can be removed on disable.
    if (active && (ownsPreference
        || ([view respondsToSelector:@selector(awe_hasPreferredTheme)]
            && [view respondsToSelector:@selector(awe_preferLightTheme)]
            && [view respondsToSelector:@selector(awe_preferDarkTheme)]
            && [view respondsToSelector:@selector(awe_cancelPreferredTheme)]
            && ![view awe_hasPreferredTheme]))) {
        objc_setAssociatedObject(view, &kAppliedNativePreferenceKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (style == UIUserInterfaceStyleDark) [view awe_preferDarkTheme];
        else [view awe_preferLightTheme];
    } else if (!active && ownsPreference) {
        objc_setAssociatedObject(view, &kAppliedNativePreferenceKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [view awe_cancelPreferredTheme];
    }

    if (view.overrideUserInterfaceStyle != style) view.overrideUserInterfaceStyle = style;
    if (view.window && [view respondsToSelector:@selector(awe_themeReloadShouldEnumerateSubviews:canOptimize:)]) {
        sDKInsThemeSyncing = YES;
        @try {
            [view awe_themeReloadShouldEnumerateSubviews:YES canOptimize:YES];
        } @finally {
            sDKInsThemeSyncing = NO;
        }
    }
}
