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
        CGFloat r, g, b, a;
        if (base.linearExposure > 1 || ![base getRed:&r green:&g blue:&b alpha:&a] || a <= 0) return base;
        CGFloat peak = MAX(r,MAX(g,b)), low = MIN(r,MIN(g,b));
        if (peak > 1 || low < (whiteOnly ? 0.95 : 0.42) || peak-low > (whiteOnly ? 0.025 : 0.14)) return base;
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
#ifdef __cplusplus
}
#endif
