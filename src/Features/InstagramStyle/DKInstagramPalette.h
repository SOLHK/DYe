#ifndef DKInstagramPalette_h
#define DKInstagramPalette_h

#import <UIKit/UIKit.h>
#import <objc/message.h>

static NSString *const DKKeyInsDarkPalette = @"DYKillerInsDarkPalette";
static NSString *const DKKeyInsAppearanceFollowMode = @"DYKillerAppearanceFollowMode";

static inline BOOL DKInsUsesNativeDarkPalette(void) {
    return [NSUserDefaults.standardUserDefaults integerForKey:DKKeyInsDarkPalette] == 1;
}

static inline UIColor *DKInsRGBColor(NSUInteger rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xff) / 255.0
                          green:((rgb >> 8) & 0xff) / 255.0
                           blue:(rgb & 0xff) / 255.0
                          alpha:1.0];
}

static inline UIColor *DKInsPageBackground(BOOL dark) {
    if (!dark) return UIColor.whiteColor;
    return DKInsRGBColor(DKInsUsesNativeDarkPalette() ? 0x161616 : 0x0C0F14);
}

static inline UIColor *DKInsDarkControlColor(void) {
    return DKInsRGBColor(DKInsUsesNativeDarkPalette() ? 0x26262A : 0x282D33);
}

static inline UIColor *DKInsDarkSecondaryInk(void) {
    return DKInsRGBColor(DKInsUsesNativeDarkPalette() ? 0xA3A3A3 : 0xA7ADB5);
}

static inline UIUserInterfaceStyle DKInsResolvedViewInterfaceStyle(UIView *view) {
    for (UIView *cur = view; cur && ![cur isKindOfClass:UIWindow.class]; cur = cur.superview) {
        if (cur.overrideUserInterfaceStyle != UIUserInterfaceStyleUnspecified) {
            return cur.overrideUserInterfaceStyle;
        }
    }
    if ([NSUserDefaults.standardUserDefaults integerForKey:DKKeyInsAppearanceFollowMode] == 1) {
        Class mgrCls = NSClassFromString(@"AWEUIThemeManager");
        SEL sharedSel = NSSelectorFromString(@"sharedInstance");
        SEL lightSel = NSSelectorFromString(@"isLightTheme");
        if (mgrCls && [mgrCls respondsToSelector:sharedSel]) {
            id mgr = ((id (*)(id, SEL))objc_msgSend)(mgrCls, sharedSel);
            if (mgr && [mgr respondsToSelector:lightSel]) {
                BOOL isLight = ((BOOL (*)(id, SEL))objc_msgSend)(mgr, lightSel);
                return isLight ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
            }
        }
    }
    UIWindowScene *scene = view.window.windowScene;
    if (!scene) {
        for (UIScene *candidate in UIApplication.sharedApplication.connectedScenes) {
            if (![candidate isKindOfClass:UIWindowScene.class]) continue;
            UIWindowScene *ws = (UIWindowScene *)candidate;
            if (ws.activationState == UISceneActivationStateForegroundActive
                || ws.activationState == UISceneActivationStateForegroundInactive) {
                scene = ws;
                break;
            }
        }
    }
    UIUserInterfaceStyle style = scene ? scene.traitCollection.userInterfaceStyle : UIUserInterfaceStyleUnspecified;
    if (style == UIUserInterfaceStyleUnspecified && view) {
        style = view.traitCollection.userInterfaceStyle;
    }
    return style == UIUserInterfaceStyleDark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
}

static inline UIColor *DKInsClearGlassTintForStyle(UIUserInterfaceStyle style) {
    return style == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:0.0 alpha:0.30] : nil;
}

#endif
