#ifndef DKTikTokRelease_h
#define DKTikTokRelease_h

#import "DKTikTokSpring.h"
#import "DKRefreshRateCoordinator.h"
#import <UIKit/UIKit.h>

// Keep the outer glass and camera moving during a main-thread stall. UIKit's
// button mirrors can have their own timebase. Drive their contents from the
// matching display-link sample, just as during direct manipulation.
static inline void DKTikTokQueueRelease(DKTikTokContinuousState *state, UIView *bar, CGRect rest,
                                        CGSize baseScale, CGFloat compactWidth, UIView *camera, CGRect cameraRest) {
    if (!bar.window || CGRectIsEmpty(rest)) return;
    DKTikTokContinuousState sample = *state;
    CGFloat diameter = camera ? cameraRest.size.width : 0;
    CGFloat gap = diameter > 0 ? MAX(0, CGRectGetMinX(cameraRest) - CGRectGetMaxX(rest)) : 0;
    CGFloat dx = bar.center.x - CGRectGetMidX(rest), dy = bar.center.y - CGRectGetMidY(rest);
    NSMutableArray *shell = [NSMutableArray array];
    NSMutableArray *plus = diameter > 0 ? [NSMutableArray array] : nil;
    const double step = 1.0 / 120.0;
    for (int i = 0; i <= 120; ++i) {
        DKTikTokNativePose p = DKTikTokSolveContinuousPose(sample.progress, sample.velocity, sample.deform,
            sample.flex, rest.size.width, rest.size.height, compactWidth, diameter, gap, 0, 0);
        [shell addObject:[NSValue valueWithCATransform3D:CATransform3DMakeAffineTransform(
            CGAffineTransformMake(baseScale.width * p.scaleX, 0, 0, baseScale.height * p.scaleY,
                p.capsuleCenterX - rest.size.width * 0.5 + dx * (p.scaleX - 1), p.liftY + dy * (p.scaleY - 1)))]];
        if (plus) {
            CATransform3D t = CATransform3DMakeScale(p.cameraScale, p.cameraScale, 1);
            t.m41 = CGRectGetMinX(rest) + p.cameraX - CGRectGetMidX(cameraRest);
            t.m42 = p.liftY;
            [plus addObject:[NSValue valueWithCATransform3D:t]];
        }
        if (!sample.active) break;
        DKTikTokContinuousStep(&sample, step);
    }
    if (sample.active || shell.count < 3) return;
    CFTimeInterval start = CACurrentMediaTime();
    state->releaseTime = start;
    UIScreen *screen = bar.window.windowScene.screen;
    CAKeyframeAnimation *(^curve)(CALayer *, NSArray *) = ^CAKeyframeAnimation *(CALayer *layer, NSArray *values) {
        CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
        a.beginTime = [layer convertTime:start fromLayer:nil];
        a.values = values;
        a.duration = (values.count - 1) * step;
        a.fillMode = kCAFillModeForwards;
        a.removedOnCompletion = NO;
        DKRefreshRateConfigureAnimation(a, screen);
        return a;
    };
    [bar.layer addAnimation:curve(bar.layer, shell) forKey:@"DYe.tt.bar"];
    if (plus) [camera.layer addAnimation:curve(camera.layer, plus) forKey:@"DYe.tt.plus"];
}

#endif
