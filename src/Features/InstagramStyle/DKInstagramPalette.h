#ifndef DKInstagramPalette_h
#define DKInstagramPalette_h

#import <UIKit/UIKit.h>

static NSString *const DKKeyInsDarkPalette = @"DYKillerInsDarkPalette";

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

#endif
