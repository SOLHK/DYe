#ifndef DKTikTokRelease_h
#define DKTikTokRelease_h

#import "DKTikTokSpring.h"
#import "DKRefreshRateCoordinator.h"
#import <UIKit/UIKit.h>

// Submit one shared release curve for the platter, camera and both UIKit
// button mirrors. The display link keeps hit testing and the feed HUD current
// even if loading the incoming video occupies the main thread for several frames.
static inline void DKTikTokQueueRelease(DKTikTokContinuousState *state, UIView *bar, CGRect rest,
                                        CGSize baseScale, CGFloat compactWidth, UIView *camera, CGRect cameraRest,
                                        NSArray<CALayer *> *buttons, NSArray<CALayer *> *captions) {
    if (!bar.window || CGRectIsEmpty(rest) || !buttons.count) return;
    DKTikTokContinuousState sample = *state;
    CGFloat diameter = camera ? cameraRest.size.width : 0;
    CGFloat gap = diameter > 0 ? MAX(0, CGRectGetMinX(cameraRest) - CGRectGetMaxX(rest)) : 0;
    CGFloat dx = bar.center.x - CGRectGetMidX(rest), dy = bar.center.y - CGRectGetMidY(rest);
    NSMutableArray *shell = [NSMutableArray array], *icons = [NSMutableArray array];
    NSMutableArray *plus = diameter > 0 ? [NSMutableArray array] : nil;
    NSMutableArray *labels = captions.count ? [NSMutableArray array] : nil;
    NSMutableArray *alpha = captions.count ? [NSMutableArray array] : nil;
    const double step = 1.0 / 120.0;
    for (int i = 0; i <= 120; ++i) {
        DKTikTokNativePose p = DKTikTokSolveContinuousPose(sample.progress, sample.velocity, sample.deform,
            sample.flex, rest.size.width, rest.size.height, compactWidth, diameter, gap, captions.count > 0, 0);
        [shell addObject:[NSValue valueWithCATransform3D:CATransform3DMakeAffineTransform(
            CGAffineTransformMake(baseScale.width * p.scaleX, 0, 0, baseScale.height * p.scaleY,
                p.capsuleCenterX - rest.size.width * 0.5 + dx * (p.scaleX - 1), p.liftY + dy * (p.scaleY - 1)))]];
        if (plus) {
            CATransform3D t = CATransform3DMakeScale(p.cameraScale, p.cameraScale, 1);
            t.m41 = CGRectGetMinX(rest) + p.cameraX - CGRectGetMidX(cameraRest);
            t.m42 = p.liftY;
            [plus addObject:[NSValue valueWithCATransform3D:t]];
        }
        CATransform3D icon = CATransform3DMakeScale(p.iconCounterX, p.iconCounterY, 1);
        icon.m42 = p.iconOffsetY * p.iconCounterY;
        [icons addObject:[NSValue valueWithCATransform3D:icon]];
        if (labels) {
            CATransform3D t = CATransform3DMakeScale(p.captionScale, p.captionScale, 1);
            t.m42 = p.captionLocalY;
            [labels addObject:[NSValue valueWithCATransform3D:t]];
            [alpha addObject:@(p.captionAlpha)];
        }
        if (!sample.active) break;
        DKTikTokContinuousStep(&sample, step);
    }
    if (sample.active || shell.count < 3) return;
    CFTimeInterval start = CACurrentMediaTime();
    state->releaseTime = start;
    UIScreen *screen = bar.window.windowScene.screen;
    CAKeyframeAnimation *(^curve)(NSString *, NSArray *) = ^CAKeyframeAnimation *(NSString *path, NSArray *values) {
        CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:path];
        a.beginTime = start;
        a.values = values;
        a.duration = (values.count - 1) * step;
        a.fillMode = kCAFillModeForwards;
        a.removedOnCompletion = NO;
        DKRefreshRateConfigureAnimation(a, screen);
        return a;
    };
    [bar.layer addAnimation:curve(@"transform", shell) forKey:@"DYe.tt.bar"];
    if (plus) [camera.layer addAnimation:curve(@"transform", plus) forKey:@"DYe.tt.plus"];
    CAKeyframeAnimation *iconMotion = curve(@"sublayerTransform", icons);
    for (CALayer *layer in buttons) [layer addAnimation:iconMotion forKey:@"DYe.tt.btn"];
    if (labels) {
        CAKeyframeAnimation *position = curve(@"transform", labels);
        CAKeyframeAnimation *opacity = curve(@"opacity", alpha);
        for (CALayer *layer in captions) {
            [layer addAnimation:position forKey:@"DYe.tt.capTf"];
            [layer addAnimation:opacity forKey:@"DYe.tt.capOp"];
        }
    }
}

#endif
