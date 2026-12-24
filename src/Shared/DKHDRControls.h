#pragma once
#import <UIKit/UIKit.h>
#import "../Features/HDR/DKHDRPolicy.h"

typedef void (^DKHDRVisitor)(UIView *owner, CALayer *ink, DKHDRRole role);
@protocol DKHDRElements <NSObject>
- (void)dk_visitHDRControls:(DKHDRVisitor)visit;
@end

static inline UIColor *DKHDRColor(UIColor *base, CGFloat factor, BOOL whiteOnly) {
    if (!base || factor <= 1) return base;
    if (@available(iOS 26.0, *)) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if (base.linearExposure > 1) return base;
        if (![base getRed:&r green:&g blue:&b alpha:&a]) {
            CGFloat w = 0;
            if (![base getWhite:&w alpha:&a]) return base;
            r = g = b = w;
        }
        if (a <= 0) return base;
        CGFloat peak = MAX(r, MAX(g, b)), low = MIN(r, MIN(g, b));
        if (peak > 1.02 || low < (whiteOnly ? 0.88 : 0.40) || peak - low > (whiteOnly ? 0.04 : 0.16)) return base;
        r = MIN(1.0, MAX(0.0, r));
        g = MIN(1.0, MAX(0.0, g));
        b = MIN(1.0, MAX(0.0, b));
        return [UIColor colorWithRed:r green:g blue:b alpha:a linearExposure:factor];
    }
    return base;
}

#ifdef __cplusplus
extern "C" {
#endif
void DKHDRAppear(UIViewController *page);
void DKHDREnd(UIViewController *page);
void DKHDROptionsChanged(void);
void DKHDRRebind(void);
void DKHDRRestoreColors(void);
NSString *DKHDRDiagnosticSummary(void);
#ifdef __cplusplus
}
#endif
