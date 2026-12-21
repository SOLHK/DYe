#pragma once
#include <math.h>

// 参考录屏约 8 个 30 fps 帧。位移在峰值处速度为零，宽度继续舒展至落稳。
static const double DKSheetRiseDuration = 8.0 / 30.0;

typedef struct {
    double y, scaleX, scaleY;
} DKSheetPose;

static inline DKSheetPose DKSheetPoseAt(double height, double progress) {
    double t = fmin(1.0, fmax(0.0, progress));
    double rest = 1.0 - t;
    double travel = fmin(96.0, height * 0.16);
    double lift = fmin(7.0, height * 0.011);
    double y;
    if (t < 0.5) {
        double u = 1.0 - 2.0 * t;
        y = (travel + lift) * u * u - lift;
    } else {
        double u = 2.0 * rest;
        y = -lift * u * u * (3.0 - 2.0 * u);
    }
    return (DKSheetPose){y, 1.0 - 0.035 * rest * rest, 1.0 - 0.021 * rest * rest * rest};
}

#ifdef __OBJC__
#import "DKRefreshRateCoordinator.h"

// 仅在打开时采样一次。独立的输入条用同一时钟和缩放中心，不改变宿主布局与手势。
static inline void DKPlaySheetRise(UIView *view, NSString *key, CGFloat height,
                                   CGPoint offsetFromPanel, CFTimeInterval start) {
    if (CGRectIsEmpty(view.bounds) || height <= 0.0) return;
    NSMutableArray *values = [NSMutableArray arrayWithCapacity:33];
    for (int i = 0; i <= 32; ++i) {
        DKSheetPose p = DKSheetPoseAt(height, i / 32.0);
        CATransform3D pose = CATransform3DMakeScale(p.scaleX, p.scaleY, 1.0);
        pose.m41 = offsetFromPanel.x * (p.scaleX - 1.0);
        pose.m42 = p.y + offsetFromPanel.y * (p.scaleY - 1.0);
        [values addObject:[NSValue valueWithCATransform3D:pose]];
    }
    CAKeyframeAnimation *rise = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
    rise.additive = YES;
    rise.values = values;
    rise.duration = DKSheetRiseDuration;
    if (start > 0) rise.beginTime = [view.layer convertTime:start fromLayer:nil];
    DKRefreshRateConfigureAnimation(rise, view.window.screen);
    [view.layer addAnimation:rise forKey:key];
}
#endif
