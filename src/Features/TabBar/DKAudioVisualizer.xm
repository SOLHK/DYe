//
//  DKAudioVisualizer.xm
//  悬浮玻璃底栏的音频可视化。
//
//  三条不可回退的结论（都来自 0.5.2-beta2/beta3 的设备导出）：
//
//  · 必须【按能量选源】。抖音同时跑两只 RemoteIO，其中一只全程恒零；取"第一路"会永远
//    画不出东西。选源在 DKAudioTapCopyLatestSamples 里做。
//
//  · 不需要暂停闸门，也不需要静音闸门。暂停时回调照常送全零 buffer，条子自然衰减到静止态；
//    抖音内静音时它根本不建 unit，整体淡出。多写一层状态判断只会引入不一致。
//
//  · 条子不做成玻璃。Apple 自己的音频指示（Music 正在播放、语音备忘录、灵动岛）全是实心
//    内容标记——玻璃是承载内容的容器，不是数据标记本身。几十个 UIGlassEffect 也扛不住逐帧。
//

#import "DKAudioVisualizer.h"
#import "DKAudioLevels.h"
#import "DKAudioTap.h"
#import "DKGlassGuard.h"
#import "DKGlassTabBar.h"
#import "DKKeys.h"
#import "DKRefreshRateCoordinator.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>

#pragma mark - 尺寸

// 三个位置的尺寸全在这里。上机看完观感只改这几个数，不用碰下面任何逻辑。
//
// ① 的横向范围刻意收在胶囊【顶边直线段】上（圆角半径 31，即 x 从 left+31 到 right−31），
// 基线压在胶囊顶边上与之相切；②③ 的条根同样与轮廓相切，不插进玻璃。
static const CGFloat kDKTopWidth = 4.0, kDKTopMin = 4.0, kDKTopMax = 34.0;
static const NSUInteger kDKTopCount = 32;

static const CGFloat kDKCapsuleWidth = 3.0, kDKCapsuleMin = 3.0, kDKCapsuleMax = 24.0;
static const NSUInteger kDKCapsuleCount = 96;

static const CGFloat kDKPlusWidth = 3.0, kDKPlusMin = 3.0, kDKPlusMax = 16.0;
static const NSUInteger kDKPlusCount = 28;

// 起落手感。上升快、下降慢是音频可视化的通用口径；这两个值用 beta3 那份真实录音离线定过：
// 实测块间（21.33 ms）最大下降 0.0877，对应自然衰减约 4.1/秒，与 0.24 s 的时间常数相符。
static const NSTimeInterval kDKAttackTau = 0.035, kDKDecayTau = 0.240;
static const NSTimeInterval kDKReduceMotionAttackTau = 0.20, kDKReduceMotionDecayTau = 0.60;

// 透明度随幅度走：静止态的圆点很淡，峰值很实，读起来有纵深。
static const CGFloat kDKAlphaBase = 0.28, kDKAlphaSpan = 0.55;
static const CGFloat kDKReduceTransparencyBase = 0.55, kDKReduceTransparencySpan = 0.40;

static const NSTimeInterval kDKIdleSeconds = 0.25;   // 多久没回调算"停了"
static const NSTimeInterval kDKFadeDuration = 0.30;
static const CGFloat kDKFluidResample = 3.0;         // 流体形态按条数的几倍重采样轮廓

// 与 DKKeyAudioVizPosition 的取值一一对应，顺序即设置对话框里的顺序。
typedef NS_ENUM(NSInteger, DKVizMode) {
    DKVizModeOff = 0,
    DKVizModeTop,            // ① 胶囊上方水平
    DKVizModeCapsuleRing,    // ② 胶囊整栏环绕
    DKVizModePlusRing,       // ③ 圆键环绕
};

#pragma mark - 状态

@interface DKAudioVisualizerDriver : NSObject
- (void)tick:(CADisplayLink *)link;
@end

// 一根条子的落位：轮廓上的锚点 + 让它的伸展方向对准外法向的旋转角。
typedef struct {
    CGPoint anchor;
    CGFloat rotation;
} DKVizAnchor;

static UIView *gHost = nil;
static CALayer *gPoseLayer = nil;
static CAShapeLayer *gFluidLayer = nil;
static NSMutableArray<CALayer *> *gBars = nil;
static CADisplayLink *gLink = nil;
static DKAudioVisualizerDriver *gDriver = nil;

static DKVizMode gMode = DKVizModeOff;
static BOOL gFluid = NO;
static BOOL gVisible = NO;
static float gDockPoseOpacity = 1.0f;
static CFTimeInterval gLastTimestamp = 0;
static NSTimeInterval gFftAccum = 0.0;
static NSInteger gVizRateState = -1; // -1=未配置, 0=活跃, 1=静止降频

// 布局产物。gCount 为 0 表示还没建起来。
static NSUInteger gCount = 0;
static DKVizAnchor *gAnchors = NULL;
static float *gU = NULL;          // 每根条对应的频段位置 0…1（0 = 最低频）
static float *gLevels = NULL;     // 当前显示的电平
static float *gTargets = NULL;
static float *gBands = NULL;
static CGFloat gBarWidth = 0, gBarMin = 0, gBarMax = 0;
// 上次布局用的几何签名，变了才重建。
static CGRect gCapsuleFrame = CGRectNull;
static CGRect gPlusFrame = CGRectNull;

#pragma mark - 开关

static DKVizMode DKVizCurrentMode(void) {
    if (!DKGlassOSAvailable()) return DKVizModeOff;
    NSInteger position = DKPrefInteger(DKKeyAudioVizPosition);
    if (position < DKVizModeOff || position > DKVizModePlusRing) return DKVizModeOff;
    return (DKVizMode)position;
}

BOOL DKAudioVisualizerOwnsView(UIView *view) {
    return view != nil && view == gHost;
}

#pragma mark - 轮廓参数化

// 胶囊外轮廓，从【顶部中点】出发顺时针。圆角等于半高时它就是一条标准胶囊线。
// 从顶部起算是为了让低频（能量最大）落在正上方——参见 DKVizBuildRing 里的 u 映射。
static void DKVizCapsulePoint(CGRect rect, CGFloat radius, CGFloat s,
                              CGPoint *point, CGPoint *normal) {
    CGFloat halfStraight = CGRectGetWidth(rect) / 2.0 - radius;
    CGFloat arc = (CGFloat)M_PI * radius;
    CGFloat straight = CGRectGetWidth(rect) - 2.0 * radius;
    CGFloat a = halfStraight, b = a + arc, c = b + straight, d = c + arc;
    CGFloat top = CGRectGetMinY(rect), bottom = CGRectGetMaxY(rect);

    if (s < a) {
        *point = CGPointMake(CGRectGetMidX(rect) + s, top);
        *normal = CGPointMake(0, -1);
    } else if (s < b) {
        CGFloat angle = -(CGFloat)M_PI_2 + (s - a) / radius;
        CGPoint center = CGPointMake(CGRectGetMaxX(rect) - radius, top + radius);
        *normal = CGPointMake(cos(angle), sin(angle));
        *point = CGPointMake(center.x + radius * normal->x, center.y + radius * normal->y);
    } else if (s < c) {
        *point = CGPointMake(CGRectGetMaxX(rect) - radius - (s - b), bottom);
        *normal = CGPointMake(0, 1);
    } else if (s < d) {
        CGFloat angle = (CGFloat)M_PI_2 + (s - c) / radius;
        CGPoint center = CGPointMake(CGRectGetMinX(rect) + radius, top + radius);
        *normal = CGPointMake(cos(angle), sin(angle));
        *point = CGPointMake(center.x + radius * normal->x, center.y + radius * normal->y);
    } else {
        *point = CGPointMake(CGRectGetMinX(rect) + radius + (s - d), top);
        *normal = CGPointMake(0, -1);
    }
}

static void DKVizCirclePoint(CGPoint center, CGFloat radius, CGFloat perimeter, CGFloat s,
                             CGPoint *point, CGPoint *normal) {
    CGFloat angle = -(CGFloat)M_PI_2 + (s / perimeter) * 2.0 * (CGFloat)M_PI;
    *normal = CGPointMake(cos(angle), sin(angle));
    *point = CGPointMake(center.x + radius * normal->x, center.y + radius * normal->y);
}

// 让图层的伸展方向（本地 -Y）对准外法向：R(θ)·(0,−1) = (sinθ, −cosθ) = (nx, ny)。
static CGFloat DKVizRotationForNormal(CGPoint normal) {
    return atan2(normal.x, -normal.y);
}

#pragma mark - 布局

static void DKVizFreeGeometry(void) {
    free(gAnchors); gAnchors = NULL;
    free(gU);       gU = NULL;
    free(gLevels);  gLevels = NULL;
    free(gTargets); gTargets = NULL;
    free(gBands);   gBands = NULL;
    gCount = 0;
}

static BOOL DKVizAllocGeometry(NSUInteger count) {
    DKVizFreeGeometry();
    gAnchors = (DKVizAnchor *)calloc(count, sizeof(DKVizAnchor));
    gU = (float *)calloc(count, sizeof(float));
    gLevels = (float *)calloc(count, sizeof(float));
    gTargets = (float *)calloc(count, sizeof(float));
    gBands = (float *)calloc(DKAudioLevelsBandCount(), sizeof(float));
    if (!gAnchors || !gU || !gLevels || !gTargets || !gBands) {
        DKVizFreeGeometry();
        return NO;
    }
    gCount = count;
    return YES;
}

// 环绕：沿周长等距摆条，u 取"距顶部中点的较短弧长"归一化。
// 于是正上方 = 最低频 = 能量最大，绕到正下方 = 最高频 = 实测素材里基本为零，底部自然静止。
static void DKVizBuildRing(NSUInteger count, CGFloat perimeter,
                           void (^pointAt)(CGFloat s, CGPoint *point, CGPoint *normal)) {
    for (NSUInteger k = 0; k < count; k++) {
        CGFloat s = (k + 0.5) * perimeter / count;
        CGPoint point = CGPointZero, normal = CGPointZero;
        pointAt(s, &point, &normal);
        gAnchors[k] = (DKVizAnchor){ point, DKVizRotationForNormal(normal) };
        gU[k] = (float)(MIN(s, perimeter - s) / (perimeter / 2.0));
    }
}

static void DKVizBuildTop(CGRect capsule) {
    CGFloat radius = MIN(CGRectGetHeight(capsule), CGRectGetWidth(capsule)) / 2.0;
    CGFloat width = CGRectGetWidth(capsule) - 2.0 * radius;      // 只占顶边直线段
    CGFloat gap = (width - kDKTopCount * kDKTopWidth) / (kDKTopCount - 1);
    for (NSUInteger k = 0; k < kDKTopCount; k++) {
        CGFloat x = CGRectGetMinX(capsule) + radius + k * (kDKTopWidth + gap) + kDKTopWidth / 2.0;
        gAnchors[k] = (DKVizAnchor){ CGPointMake(x, CGRectGetMinY(capsule)), 0.0 };
        // 低频在中央，与环绕形态的"低频在正上方"在视觉上对齐。
        gU[k] = (float)(fabs((double)k - (kDKTopCount - 1) / 2.0) / ((kDKTopCount - 1) / 2.0));
    }
}

static BOOL DKVizRectNearlyEqual(CGRect a, CGRect b) {
    if (CGRectIsNull(a) && CGRectIsNull(b)) return YES;
    if (CGRectIsNull(a) || CGRectIsNull(b)) return NO;
    return fabs(a.origin.x - b.origin.x) <= 0.05
        && fabs(a.origin.y - b.origin.y) <= 0.05
        && fabs(a.size.width - b.size.width) <= 0.05
        && fabs(a.size.height - b.size.height) <= 0.05;
}

static BOOL DKVizUpdateAnchors(DKVizMode mode, CGRect capsule, CGRect plus) {
    if (!gAnchors || !gU || gCount == 0) return NO;
    switch (mode) {
        case DKVizModeTop: {
            if (CGRectIsNull(capsule) || CGRectGetHeight(capsule) <= 4.0) return NO;
            CGFloat radius = MIN(CGRectGetHeight(capsule), CGRectGetWidth(capsule)) / 2.0;
            if (CGRectGetWidth(capsule) - 2.0 * radius <= 2.0) return NO;
            DKVizBuildTop(capsule);
            return YES;
        }
        case DKVizModeCapsuleRing: {
            if (CGRectIsNull(capsule) || CGRectGetWidth(capsule) <= 4.0 || CGRectGetHeight(capsule) <= 4.0) return NO;
            CGFloat capsuleRadius = MIN(CGRectGetHeight(capsule), CGRectGetWidth(capsule)) / 2.0;
            CGFloat perimeter = 2.0 * (CGRectGetWidth(capsule) - 2.0 * capsuleRadius) +
                                2.0 * (CGFloat)M_PI * capsuleRadius;
            if (perimeter <= 8.0) return NO;
            DKVizBuildRing(gCount, perimeter, ^(CGFloat s, CGPoint *p, CGPoint *n) {
                DKVizCapsulePoint(capsule, capsuleRadius, s, p, n);
            });
            return YES;
        }
        case DKVizModePlusRing: {
            if (CGRectIsNull(plus) || CGRectGetWidth(plus) <= 4.0 || CGRectGetHeight(plus) <= 4.0) return NO;
            CGFloat radius = CGRectGetHeight(plus) / 2.0;
            CGFloat perimeter = 2.0 * (CGFloat)M_PI * radius;
            if (perimeter <= 8.0) return NO;
            CGPoint center = CGPointMake(CGRectGetMidX(plus), CGRectGetMidY(plus));
            DKVizBuildRing(gCount, perimeter, ^(CGFloat s, CGPoint *p, CGPoint *n) {
                DKVizCirclePoint(center, radius, perimeter, s, p, n);
            });
            return YES;
        }
        default:
            return NO;
    }
}

static void DKVizApplyStyleColors(void) {
    if (!gHost) return;
    UIColor *color = [UIColor.labelColor resolvedColorWithTraitCollection:gHost.traitCollection];
    if (gFluidLayer) {
        gFluidLayer.fillColor = [color colorWithAlphaComponent:kDKAlphaBase + kDKAlphaSpan * 0.35].CGColor;
        return;
    }
    CGColorRef cgColor = color.CGColor;
    for (CALayer *bar in gBars) bar.backgroundColor = cgColor;
}

static void DKVizRebuildLayers(void) {
    for (CALayer *bar in gBars) [bar removeFromSuperlayer];
    [gBars removeAllObjects];
    [gFluidLayer removeFromSuperlayer];
    gFluidLayer = nil;
    if (!gHost) return;
    if (!gPoseLayer) {
        gPoseLayer = [CALayer layer];
        gPoseLayer.actions = @{ @"opacity": NSNull.null, @"bounds": NSNull.null, @"position": NSNull.null };
        gPoseLayer.frame = gHost.bounds;
        [gHost.layer addSublayer:gPoseLayer];
    } else if (gPoseLayer.superlayer != gHost.layer) {
        [gHost.layer addSublayer:gPoseLayer];
    }
    gPoseLayer.frame = gHost.bounds;
    gPoseLayer.opacity = gDockPoseOpacity;

    UIColor *color = [UIColor.labelColor resolvedColorWithTraitCollection:gHost.traitCollection];
    if (gFluid) {
        gFluidLayer = [CAShapeLayer layer];
        gFluidLayer.fillColor = [color colorWithAlphaComponent:kDKAlphaBase + kDKAlphaSpan * 0.35].CGColor;
        gFluidLayer.actions = @{ @"path": NSNull.null, @"fillColor": NSNull.null };
        [gPoseLayer addSublayer:gFluidLayer];
        return;
    }
    for (NSUInteger k = 0; k < gCount; k++) {
        CALayer *bar = [CALayer layer];
        bar.backgroundColor = color.CGColor;
        bar.cornerRadius = gBarWidth / 2.0;
        bar.anchorPoint = CGPointMake(0.5, 1.0);
        bar.bounds = CGRectMake(0, 0, gBarWidth, gBarMin);
        bar.position = gAnchors[k].anchor;
        bar.affineTransform = CGAffineTransformMakeRotation(gAnchors[k].rotation);
        bar.opacity = kDKAlphaBase;
        bar.actions = @{ @"bounds": NSNull.null, @"opacity": NSNull.null,
                         @"position": NSNull.null, @"transform": NSNull.null };
        [gPoseLayer addSublayer:bar];
        [gBars addObject:bar];
    }
}

static void DKVizTeardown(void) {
    DKAudioTapSetLiveMeteringEnabled(NO);
    [gLink invalidate];
    gLink = nil;
    gDriver = nil;
    [gHost removeFromSuperview];
    gHost = nil;
    gPoseLayer = nil;
    gFluidLayer = nil;
    [gBars removeAllObjects];
    DKVizFreeGeometry();
    gMode = DKVizModeOff;
    gVisible = NO;
    gDockPoseOpacity = 1.0f;
    gFftAccum = 0.0;
    gVizRateState = -1;
    gCapsuleFrame = CGRectNull;
    gPlusFrame = CGRectNull;
    DKAudioLevelsReset();
}

#pragma mark - 逐帧

static void DKVizApplyBars(void) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    BOOL reduceTransparency = UIAccessibilityIsReduceTransparencyEnabled();
    CGFloat span = reduceTransparency ? kDKReduceTransparencySpan : kDKAlphaSpan;
    CGFloat base = reduceTransparency ? kDKReduceTransparencyBase : kDKAlphaBase;
    for (NSUInteger k = 0; k < gBars.count; k++) {
        CGFloat level = gLevels[k];
        CALayer *bar = gBars[k];
        // 写 bounds 而不是 transform 缩放：transform 会把 cornerRadius 一起压扁，
        // 低电平时端头变成椭圆。写 bounds 时 Core Animation 自动把圆角夹到较短边的一半，
        // 高度收到等于宽度就正好是个圆点。
        bar.bounds = CGRectMake(0, 0, gBarWidth, gBarMin + (gBarMax - gBarMin) * level);
        bar.opacity = (float)(base + span * level);
    }
    [CATransaction commit];
}

// 流体形态：按条数的若干倍重采样轮廓，电平在条与条之间插值，再用二次贝塞尔的中点法收成平滑闭合路径。
static void DKVizApplyFluid(CGRect capsule, CGRect plus) {
    if (!gFluidLayer || gCount == 0) return;
    NSUInteger samples = (NSUInteger)(gCount * kDKFluidResample);
    CGMutablePathRef path = CGPathCreateMutable();

    if (gMode == DKVizModeTop) {
        CGFloat radius = MIN(CGRectGetHeight(capsule), CGRectGetWidth(capsule)) / 2.0;
        CGFloat left = CGRectGetMinX(capsule) + radius;
        CGFloat width = CGRectGetWidth(capsule) - 2.0 * radius;
        CGFloat baseline = CGRectGetMinY(capsule);
        CGPathMoveToPoint(path, NULL, left, baseline);
        CGPoint previous = CGPointZero;
        for (NSUInteger k = 0; k < gCount; k++) {
            CGPoint current = CGPointMake(left + (k + 0.5) * width / gCount,
                                          baseline - (gBarMin + (gBarMax - gBarMin) * gLevels[k]));
            if (k == 0) CGPathAddLineToPoint(path, NULL, current.x, current.y);
            else CGPathAddQuadCurveToPoint(path, NULL, previous.x, previous.y,
                                           (previous.x + current.x) / 2.0, (previous.y + current.y) / 2.0);
            previous = current;
        }
        CGPathAddLineToPoint(path, NULL, previous.x, previous.y);
        CGPathAddLineToPoint(path, NULL, left + width, baseline);
        CGPathCloseSubpath(path);
    } else {
        BOOL capsuleRing = gMode == DKVizModeCapsuleRing;
        CGFloat radius = capsuleRing ? MIN(CGRectGetHeight(capsule), CGRectGetWidth(capsule)) / 2.0
                                     : CGRectGetHeight(plus) / 2.0;
        CGFloat perimeter = capsuleRing
            ? 2.0 * (CGRectGetWidth(capsule) - 2.0 * radius) + 2.0 * (CGFloat)M_PI * radius
            : 2.0 * (CGFloat)M_PI * radius;
        // 胶囊环绕时 plus 可能是 CGRectNull（拍摄键被其他插件移除），别去取它的中点。
        CGPoint center = capsuleRing ? CGPointZero
                                     : CGPointMake(CGRectGetMidX(plus), CGRectGetMidY(plus));

        CGPoint first = CGPointZero, previous = CGPointZero;
        for (NSUInteger j = 0; j <= samples; j++) {
            NSUInteger index = j % samples;
            CGFloat s = (index + 0.5) * perimeter / samples;
            CGPoint point = CGPointZero, normal = CGPointZero;
            if (capsuleRing) DKVizCapsulePoint(capsule, radius, s, &point, &normal);
            else DKVizCirclePoint(center, radius, perimeter, s, &point, &normal);

            CGFloat position = (CGFloat)index * gCount / samples;
            NSUInteger low = (NSUInteger)position;
            CGFloat frac = position - low;
            CGFloat level = gLevels[low % gCount] * (1.0 - frac) + gLevels[(low + 1) % gCount] * frac;
            CGFloat length = gBarMin + (gBarMax - gBarMin) * level;
            CGPoint outer = CGPointMake(point.x + normal.x * length, point.y + normal.y * length);

            if (j == 0) { first = outer; previous = outer; CGPathMoveToPoint(path, NULL, outer.x, outer.y); }
            else {
                CGPathAddQuadCurveToPoint(path, NULL, previous.x, previous.y,
                                          (previous.x + outer.x) / 2.0, (previous.y + outer.y) / 2.0);
                previous = outer;
            }
        }
        CGPathAddQuadCurveToPoint(path, NULL, previous.x, previous.y,
                                  (previous.x + first.x) / 2.0, (previous.y + first.y) / 2.0);
        CGPathCloseSubpath(path);
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    gFluidLayer.path = path;
    [CATransaction commit];
    CGPathRelease(path);
}

static void DKVizSetVisible(BOOL visible) {
    if (visible == gVisible || !gHost) return;
    gVisible = visible;
    [UIView animateWithDuration:kDKFadeDuration animations:^{ gHost.alpha = visible ? 1.0 : 0.0; }];
}

@implementation DKAudioVisualizerDriver

- (void)tick:(CADisplayLink *)link {
    if (gCount == 0 || !gHost) return;
    NSTimeInterval dt = gLastTimestamp > 0 ? link.timestamp - gLastTimestamp : 1.0 / 60.0;
    gLastTimestamp = link.timestamp;
    if (dt <= 0 || dt > 0.5) dt = 1.0 / 60.0;

    BOOL active = DKAudioTapHasRecentAudio(kDKIdleSeconds);
    DKVizSetVisible(active);

    // 音频 FFT 频段分析固定解耦在约 60Hz 采样步长；电平平滑与轮廓渲染随显示刷新率（最高 120Hz）连续插值。
    gFftAccum += dt;
    static const NSTimeInterval kDKFftStep = 1.0 / 60.0;
    if (gVizRateState < 0 || gFftAccum >= kDKFftStep - 0.0005) {
        NSTimeInterval sampleDt = gFftAccum > 0.0 ? gFftAccum : dt;
        gFftAccum = fmod(gFftAccum, kDKFftStep);
        if (!DKAudioLevelsSampleBands(gBands, sampleDt)) {
            memset(gTargets, 0, gCount * sizeof(float));
        } else {
            DKAudioLevelsResample(gBands, gU, gTargets, (uint32_t)gCount);
            DKAudioLevelsSpatialSmooth(gTargets, (uint32_t)gCount);
        }
    }

    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    DKAudioLevelsSmooth(gLevels, gTargets, (uint32_t)gCount, dt,
                        reduceMotion ? kDKReduceMotionAttackTau : kDKAttackTau,
                        reduceMotion ? kDKReduceMotionDecayTau : kDKDecayTau);

    // 停了且已经全部落回静止态时，仅在状态切换时更新刷新率范围，避免逐帧重写或与全局 120Hz 互相打架。
    BOOL settled = !active;
    if (settled) {
        for (NSUInteger k = 0; k < gCount; k++) {
            if (gLevels[k] > 0.002f) { settled = NO; break; }
        }
    }
    NSInteger desiredRateState = settled ? 1 : 0;
    if (gVizRateState != desiredRateState) {
        gVizRateState = desiredRateState;
        DKRefreshRateConfigureDisplayLink(link,
            settled ? DKRefreshRateClientAudioVizSettled : DKRefreshRateClientAudioVizActive,
            gHost.window.windowScene.screen);
    }
    if (settled || gDockPoseOpacity <= 0.002f) return;
    DKRefreshRateRecordUIAnimationTimestamp(link.timestamp,
        DKRefreshRateIsActive() ? DKRefreshRateHardwareMaxFPS(gHost.window.windowScene.screen) : 60);

    if (gFluid) DKVizApplyFluid(gCapsuleFrame, gPlusFrame);
    else DKVizApplyBars();
}

@end

void DKAudioVisualizerSyncDockPose(UIView *douyinBar, CGRect capsule, CGRect plus,
                                   CGFloat capsuleAlpha, CGFloat plusAlpha) {
    if (!gHost || !gPoseLayer || gMode == DKVizModeOff || gCount == 0 || !douyinBar) return;
    if (gHost.superview != douyinBar) return;
    if (!CGRectEqualToRect(gHost.frame, douyinBar.bounds)) {
        gHost.frame = douyinBar.bounds;
        gPoseLayer.frame = gHost.bounds;
    }
    CGFloat rawAlpha = (gMode == DKVizModePlusRing) ? plusAlpha : capsuleAlpha;
    float desiredOpacity = (float)fmax(0.0, fmin(1.0, isfinite(rawAlpha) ? rawAlpha : 0.0));
    BOOL geomChanged = !DKVizRectNearlyEqual(capsule, gCapsuleFrame) || !DKVizRectNearlyEqual(plus, gPlusFrame);
    BOOL alphaChanged = desiredOpacity != gDockPoseOpacity;
    if (!geomChanged && !alphaChanged) return;
    BOOL wasHidden = gDockPoseOpacity <= 0.002f;

    gCapsuleFrame = capsule;
    gPlusFrame = plus;
    // A fading but stationary Dock keeps its existing anchors. Refresh them
    // before showing a layer that moved while hidden.
    BOOL valid = (!geomChanged && !wasHidden) || DKVizUpdateAnchors(gMode, capsule, plus);
    float appliedOpacity = valid ? desiredOpacity : 0.0f;
    gDockPoseOpacity = appliedOpacity;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (gPoseLayer.opacity != appliedOpacity) gPoseLayer.opacity = appliedOpacity;
    if (valid && appliedOpacity > 0.002f && (geomChanged || wasHidden)) {
        if (gFluid) {
            DKVizApplyFluid(capsule, plus);
        } else {
            NSUInteger n = MIN(gBars.count, gCount);
            for (NSUInteger k = 0; k < n; k++) {
                CALayer *bar = gBars[k];
                bar.position = gAnchors[k].anchor;
                bar.affineTransform = CGAffineTransformMakeRotation(gAnchors[k].rotation);
            }
        }
    }
    [CATransaction commit];
}

#pragma mark - 挂载

void DKAudioVisualizerLayout(UIView *douyinBar) {
    if (!DKGlassOSAvailable()) {
        if (gHost) DKVizTeardown();
        return;
    }
    DKVizMode mode = DKVizCurrentMode();
    UIView *platter = DKGlassPlatterCurrent();
    UIView *plusKey = DKGlassPlusKeyCurrent();
    // 三个位置都以玻璃胶囊/圆键为基准，悬浮玻璃底栏关着时整体不成立。
    if (mode == DKVizModeOff || !douyinBar || !platter) {
        if (gHost) DKVizTeardown();
        return;
    }

    CGRect capsule = [platter convertRect:platter.bounds toView:douyinBar];
    CGRect plus = plusKey && !plusKey.isHidden ? plusKey.frame : CGRectNull;
    if (mode == DKVizModePlusRing && CGRectIsNull(plus)) {
        if (gHost) DKVizTeardown();
        return;
    }
    BOOL fluid = DKPrefInteger(DKKeyAudioVizStyle) != 0;
    DKAudioTapSetLiveMeteringEnabled(YES);

    if (!gHost) {
        gHost = [[UIView alloc] initWithFrame:douyinBar.bounds];
        gHost.userInteractionEnabled = NO;
        gHost.clipsToBounds = NO;      // 条子要长到底栏外面去
        gHost.alpha = 0.0;
        gBars = [NSMutableArray array];
        gVisible = NO;
    }
    // 挂在玻璃【之下】：条根塞在玻璃边缘底下，不会出现硬接缝。
    UIView *glass = DKGlassBarHostCurrent();
    if (gHost.superview != douyinBar) {
        if (glass.superview == douyinBar) [douyinBar insertSubview:gHost belowSubview:glass];
        else [douyinBar addSubview:gHost];
    } else if (glass.superview == douyinBar &&
               [douyinBar.subviews indexOfObjectIdenticalTo:gHost] >
               [douyinBar.subviews indexOfObjectIdenticalTo:glass]) {
        [douyinBar insertSubview:gHost belowSubview:glass];
    }
    if (!CGRectEqualToRect(gHost.frame, douyinBar.bounds)) {
        gHost.frame = douyinBar.bounds;
        if (gPoseLayer) gPoseLayer.frame = gHost.bounds;
    }

    // 深浅色是唯一继承不到的东西：抖音把 window.overrideUserInterfaceStyle 钉死浅色，
    // 只有场景那一层是系统直接下发的真值。与 DKGlassApplyStyle 同源。
    UIUserInterfaceStyle style = DKPluginInterfaceStyle(douyinBar);
    BOOL styleChanged = style != UIUserInterfaceStyleUnspecified &&
                        gHost.overrideUserInterfaceStyle != style;
    if (styleChanged) gHost.overrideUserInterfaceStyle = style;

    BOOL structureChanged = mode != gMode || fluid != gFluid || gCount == 0 || !gPoseLayer;
    BOOL frameChanged = !DKVizRectNearlyEqual(capsule, gCapsuleFrame) || !DKVizRectNearlyEqual(plus, gPlusFrame);
    if (!structureChanged && !frameChanged && !styleChanged) return;

    if (!structureChanged) {
        if (styleChanged) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            DKVizApplyStyleColors();
            [CATransaction commit];
        }
        if (frameChanged) {
            CGFloat capAlpha = platter ? platter.alpha : 0.0;
            CGFloat camAlpha = (plusKey && !plusKey.isHidden) ? plusKey.alpha : 0.0;
            DKAudioVisualizerSyncDockPose(douyinBar, capsule, plus, capAlpha, camAlpha);
        }
        return;
    }

    gCapsuleFrame = capsule;
    gPlusFrame = plus;
    gMode = mode;
    gFluid = fluid;
    gDockPoseOpacity = (float)(mode == DKVizModePlusRing ? plusKey.alpha : platter.alpha);

    NSUInteger count = 0;
    switch (mode) {
        case DKVizModeTop:
            gBarWidth = kDKTopWidth; gBarMin = kDKTopMin; gBarMax = kDKTopMax;
            count = kDKTopCount;
            break;
        case DKVizModeCapsuleRing:
            gBarWidth = kDKCapsuleWidth; gBarMin = kDKCapsuleMin; gBarMax = kDKCapsuleMax;
            count = kDKCapsuleCount;
            break;
        case DKVizModePlusRing:
            gBarWidth = kDKPlusWidth; gBarMin = kDKPlusMin; gBarMax = kDKPlusMax;
            count = kDKPlusCount;
            break;
        default:
            break;
    }
    BOOL built = count > 0 && DKVizAllocGeometry(count);
    if (built && !DKVizUpdateAnchors(mode, capsule, plus)) {
        gDockPoseOpacity = 0.0f;
    }
    // 建不起来就整套拆干净：几何签名已经写进去了，半吊子状态会让下一轮布局直接早退，
    // 从此再也不重试。
    if (!built) { DKVizTeardown(); return; }
    DKVizRebuildLayers();

    if (!gLink) {
        gDriver = [[DKAudioVisualizerDriver alloc] init];
        gLink = [CADisplayLink displayLinkWithTarget:gDriver selector:@selector(tick:)];
        gVizRateState = 0;
        gFftAccum = 0.0;
        DKRefreshRateConfigureDisplayLink(gLink, DKRefreshRateClientAudioVizActive,
                                          douyinBar.window.windowScene.screen);
        gLastTimestamp = 0;
        [gLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
}

#pragma mark - 设置项注册

// 取样包装已装上时，按设置同步取样开关：关过「调试工具」后包装处于关闭态，
// 可视化重新开启时要把它打开，关闭可视化时一并关掉。没装上的只能在启动时装
// （DKAudioProbeInstallIfEnabled），仍需重启抖音。
static void DKAudioVisualizerPreferenceDidChange(void) {
    if (DKAudioTapIsInstalled()) DKAudioTapSetEnabled(DKAudioSamplingWanted());
}

// 位置与形态都是单选，用对话框选。画面不需要额外的即时刷新通路：
// DKAudioVisualizerLayout 每次底栏布局都会重读，位置/形态变了自然会重建。
%ctor {
    // 首次开启要重启抖音才能装上取样，恢复后单独点名。
    DKSettingsRegister(DKKeyAudioVizPosition, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeChoice(DKKeyAudioVizPosition, @"可视化位置",
                                                 @[ @"关闭", @"胶囊上方水平", @"胶囊整栏环绕", @"拍摄圆键环绕" ]);
        DKSettingsOnChange(item, ^{ DKAudioVisualizerPreferenceDidChange(); });
        return DKSettingsNeedsRestart(DKSettingsWithInfo(item,
            @"在悬浮玻璃底栏周围画随声音跳动的实时频谱，需开启「悬浮玻璃底栏」；选「关闭」不显示。移除拍摄按钮后「拍摄圆键环绕」不显示。"));
    });
    DKSettingsRegister(DKKeyAudioVizStyle, ^AWESettingItemModel *{
        return DKSettingsWithInfo(DKMakeChoice(DKKeyAudioVizStyle, @"可视化形态", @[ @"离散条", @"连续流体" ]),
            @"频谱的画法：离散条为一根根独立的竖条，连续流体为一条平滑起伏的轮廓。");
    });
}
