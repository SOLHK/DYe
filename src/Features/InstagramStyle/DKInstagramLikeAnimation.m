//
//  DKInstagramLikeAnimation.m
//  DYKiller / Dye
//
//  Instagram Reels 多段渐变红心矢量动画 + 转发悬浮提示条实现。
//

#import "DKInstagramLikeAnimation.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>

static NSUInteger gDKInsHeartPaletteIndex = 0;
static NSUInteger gDKInsMiniHeartTiltIndex = 0;
static CFTimeInterval gDKInsLastDoubleTapStamp = 0.0;
static NSUInteger gDKInsRapidTapStreak = 0;

static void DKInsConfigureSmoothAnimationFPS(CAAnimation *anim) {
    if (!anim) return;
    if (@available(iOS 15.0, *)) {
        anim.preferredFrameRateRange = CAFrameRateRangeMake(80.0f, 120.0f, 120.0f);
    }
}

/// 生成圆润饱满的 Instagram 风格红心矢量路径（按宽略大于高比例绘制于 size 内）。
static UIBezierPath *DKInsHeartBezierPathInSize(CGSize size) {
    CGFloat w = size.width;
    CGFloat h = size.height;
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(w * 0.50, h * 0.91)];
    [p addCurveToPoint:CGPointMake(w * 0.04, h * 0.36)
         controlPoint1:CGPointMake(w * 0.22, h * 0.74)
         controlPoint2:CGPointMake(w * 0.04, h * 0.56)];
    [p addCurveToPoint:CGPointMake(w * 0.30, h * 0.09)
         controlPoint1:CGPointMake(w * 0.04, h * 0.17)
         controlPoint2:CGPointMake(w * 0.15, h * 0.09)];
    [p addCurveToPoint:CGPointMake(w * 0.50, h * 0.23)
         controlPoint1:CGPointMake(w * 0.40, h * 0.09)
         controlPoint2:CGPointMake(w * 0.47, h * 0.15)];
    [p addCurveToPoint:CGPointMake(w * 0.70, h * 0.09)
         controlPoint1:CGPointMake(w * 0.53, h * 0.15)
         controlPoint2:CGPointMake(w * 0.60, h * 0.09)];
    [p addCurveToPoint:CGPointMake(w * 0.96, h * 0.36)
         controlPoint1:CGPointMake(w * 0.85, h * 0.09)
         controlPoint2:CGPointMake(w * 0.96, h * 0.17)];
    [p addCurveToPoint:CGPointMake(w * 0.50, h * 0.91)
         controlPoint1:CGPointMake(w * 0.96, h * 0.56)
         controlPoint2:CGPointMake(w * 0.78, h * 0.74)];
    [p closePath];
    return p;
}

static NSArray *DKInsNextHeartGradientColors(void) {
    // 8 组 Instagram 标志性暖橙 / 珊瑚 / 烈焰红 / 玫瑰品红 / 霓虹紫渐变，非连续步进避免连续两心撞色
    static const NSUInteger kPaletteCount = 8;
    gDKInsHeartPaletteIndex = (gDKInsHeartPaletteIndex + 3) % kPaletteCount;
    switch (gDKInsHeartPaletteIndex) {
        case 0:
            // 日落暖金橙 → 烈焰珊瑚红 → 玫瑰红
            return @[
                (id)[UIColor colorWithRed:1.00 green:0.60 blue:0.10 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:1.00 green:0.24 blue:0.24 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.93 green:0.15 blue:0.42 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.78 green:0.14 blue:0.58 alpha:1.0].CGColor,
            ];
        case 1:
            // 霓虹珊瑚 → 绯红 → 紫玫
            return @[
                (id)[UIColor colorWithRed:1.00 green:0.38 blue:0.26 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.99 green:0.18 blue:0.44 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.84 green:0.16 blue:0.52 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.58 green:0.17 blue:0.80 alpha:1.0].CGColor,
            ];
        case 2:
            // 蜜桃金 → 朱红 → 深品红
            return @[
                (id)[UIColor colorWithRed:1.00 green:0.68 blue:0.18 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:1.00 green:0.22 blue:0.30 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.89 green:0.13 blue:0.46 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.66 green:0.16 blue:0.70 alpha:1.0].CGColor,
            ];
        case 3:
            // 莓果粉 → 玫红 → 幻紫
            return @[
                (id)[UIColor colorWithRed:1.00 green:0.28 blue:0.52 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.92 green:0.16 blue:0.48 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.74 green:0.15 blue:0.65 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.49 green:0.18 blue:0.88 alpha:1.0].CGColor,
            ];
        case 4:
            // 橘焰橙 → 樱桃红 → 绛紫
            return @[
                (id)[UIColor colorWithRed:1.00 green:0.50 blue:0.08 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:1.00 green:0.16 blue:0.34 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.86 green:0.12 blue:0.50 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.68 green:0.14 blue:0.68 alpha:1.0].CGColor,
            ];
        case 5:
            // 暖杏黄 → 亮红 → 兰花玫
            return @[
                (id)[UIColor colorWithRed:1.00 green:0.72 blue:0.24 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:1.00 green:0.26 blue:0.28 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.95 green:0.14 blue:0.44 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.79 green:0.18 blue:0.55 alpha:1.0].CGColor,
            ];
        case 6:
            // 玫瑰珊瑚 → 霓虹洋红 → 紫罗兰
            return @[
                (id)[UIColor colorWithRed:1.00 green:0.42 blue:0.42 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.96 green:0.13 blue:0.38 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.80 green:0.16 blue:0.58 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.52 green:0.20 blue:0.76 alpha:1.0].CGColor,
            ];
        default:
            // 炽橙 → 正红 → 玫瑰品红
            return @[
                (id)[UIColor colorWithRed:1.00 green:0.55 blue:0.06 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.99 green:0.19 blue:0.22 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.91 green:0.14 blue:0.40 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.74 green:0.16 blue:0.62 alpha:1.0].CGColor,
            ];
    }
}

/// 构造单颗带柔和立体投影、流光渐变与左上高光的矢量红心视图。
static UIView *DKInsCreateGradientHeartView(CGSize size, BOOL shimmer) {
    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, size.width, size.height)];
    container.userInteractionEnabled = NO;
    container.backgroundColor = UIColor.clearColor;
    CGFloat refSide = MAX(size.width, size.height);
    container.layer.shadowColor = [UIColor colorWithRed:0.48 green:0.04 blue:0.20 alpha:1.0].CGColor;
    container.layer.shadowOffset = CGSizeMake(0.0, refSide * 0.065);
    container.layer.shadowRadius = refSide * 0.15;
    container.layer.shadowOpacity = 0.36f;

    UIBezierPath *heartPath = DKInsHeartBezierPathInSize(size);
    container.layer.shadowPath = heartPath.CGPath;

    CAGradientLayer *grad = [CAGradientLayer layer];
    grad.frame = container.bounds;
    grad.colors = DKInsNextHeartGradientColors();
    grad.locations = @[ @0.00, @0.36, @0.70, @1.00 ];
    grad.startPoint = CGPointMake(0.08, 0.88);
    grad.endPoint = CGPointMake(0.92, 0.12);

    if (shimmer && !UIAccessibilityIsReduceMotionEnabled()) {
        CABasicAnimation *shift = [CABasicAnimation animationWithKeyPath:@"locations"];
        shift.fromValue = @[ @0.00, @0.30, @0.62, @1.00 ];
        shift.toValue = @[ @0.00, @0.46, @0.78, @1.00 ];
        shift.duration = 0.56;
        shift.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        DKInsConfigureSmoothAnimationFPS(shift);
        [grad addAnimation:shift forKey:@"dk.insGradShimmer"];
    }

    CAShapeLayer *mask = [CAShapeLayer layer];
    mask.frame = container.bounds;
    mask.path = heartPath.CGPath;
    mask.fillColor = UIColor.whiteColor.CGColor;
    grad.mask = mask;

    // 左上肩柔和光泽，凸显立体饱满度
    CAGradientLayer *gloss = [CAGradientLayer layer];
    gloss.frame = container.bounds;
    gloss.colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:0.34].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.08].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.00].CGColor,
    ];
    gloss.locations = @[ @0.0, @0.34, @0.64 ];
    gloss.startPoint = CGPointMake(0.18, 0.04);
    gloss.endPoint = CGPointMake(0.70, 0.72);
    [grad addSublayer:gloss];

    [container.layer addSublayer:grad];
    return container;
}

static void DKInsSpawnLandingHaloInView(UIView *hostView, CGPoint center) {
    if (!hostView || UIAccessibilityIsReduceMotionEnabled()) return;
    CAShapeLayer *ring = [CAShapeLayer layer];
    CGFloat r = 20.0;
    ring.bounds = CGRectMake(0.0, 0.0, r * 2.0, r * 2.0);
    ring.position = center;
    ring.path = [UIBezierPath bezierPathWithOvalInRect:ring.bounds].CGPath;
    ring.fillColor = UIColor.clearColor.CGColor;
    ring.strokeColor = [UIColor colorWithRed:1.00 green:0.22 blue:0.40 alpha:0.85].CGColor;
    ring.lineWidth = 2.4;
    [hostView.layer addSublayer:ring];

    CABasicAnimation *scale = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    scale.fromValue = @0.42;
    scale.toValue = @1.38;

    CABasicAnimation *lw = [CABasicAnimation animationWithKeyPath:@"lineWidth"];
    lw.fromValue = @2.6;
    lw.toValue = @0.3;

    CAKeyframeAnimation *op = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    op.values = @[ @0.0, @0.85, @0.0 ];
    op.keyTimes = @[ @0.0, @0.22, @1.0 ];

    CAAnimationGroup *rg = [CAAnimationGroup animation];
    rg.animations = @[ scale, lw, op ];
    rg.duration = 0.34;
    rg.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.18f :0.94f :0.32f :1.0f];
    rg.fillMode = kCAFillModeForwards;
    rg.removedOnCompletion = NO;
    DKInsConfigureSmoothAnimationFPS(rg);
    [ring addAnimation:rg forKey:@"dk.insLandHalo"];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.38 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [ring removeFromSuperlayer];
    });
}

@interface DKInsRepostToastView : UIView
@property (nonatomic, copy, nullable) dispatch_block_t onUndo;
@end

@implementation DKInsRepostToastView {
    UIButton *_undoBtn;
    BOOL _dismissed;
}

- (instancetype)initWithReposted:(BOOL)reposted onUndo:(dispatch_block_t)onUndo {
    if ((self = [super initWithFrame:CGRectZero])) {
        _onUndo = [onUndo copy];
        self.layer.cornerRadius = 21.0;
        if (@available(iOS 13.0, *)) {
            self.layer.cornerCurve = kCACornerCurveContinuous;
        }
        self.layer.masksToBounds = NO;
        self.backgroundColor = [UIColor colorWithRed:24.0 / 255.0 green:24.0 / 255.0 blue:28.0 / 255.0 alpha:0.92];
        self.layer.borderWidth = 0.5;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
        self.layer.shadowColor = UIColor.blackColor.CGColor;
        self.layer.shadowOpacity = 0.28f;
        self.layer.shadowRadius = 14.0;
        self.layer.shadowOffset = CGSizeMake(0.0, 6.0);

        UILabel *msg = [[UILabel alloc] init];
        msg.tag = 101;
        msg.text = reposted ? @"已转发给朋友" : @"已取消转发";
        msg.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
        msg.textColor = UIColor.whiteColor;
        [self addSubview:msg];

        // 绿色转发小圆点标识
        UIView *dot = [[UIView alloc] init];
        dot.tag = 100;
        dot.backgroundColor = reposted
            ? [UIColor colorWithRed:0.0 green:210.0 / 255.0 blue:106.0 / 255.0 alpha:1.0]
            : [UIColor colorWithWhite:0.70 alpha:1.0];
        dot.layer.cornerRadius = 4.0;
        [self addSubview:dot];

        if (reposted && onUndo) {
            UIView *sep = [[UIView alloc] init];
            sep.tag = 102;
            sep.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.18];
            [self addSubview:sep];

            _undoBtn = [UIButton buttonWithType:UIButtonTypeSystem];
            [_undoBtn setTitle:@"撤销" forState:UIControlStateNormal];
            [_undoBtn setTitleColor:[UIColor colorWithRed:0.32 green:0.65 blue:1.0 alpha:1.0]
                           forState:UIControlStateNormal];
            _undoBtn.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
            [_undoBtn addTarget:self action:@selector(handleUndoTap) forControlEvents:UIControlEventTouchUpInside];
            [self addSubview:_undoBtn];
        }
    }
    return self;
}

- (CGSize)intrinsicLayoutSize {
    UILabel *msg = [self viewWithTag:101];
    CGSize textSz = [msg sizeThatFits:CGSizeMake(220.0, 42.0)];
    CGFloat w = 16.0 + 8.0 + 9.0 + ceil(textSz.width) + 16.0;
    if (_undoBtn) {
        w += 10.0 + 1.0 + 10.0 + 44.0;
    }
    return CGSizeMake(MAX(132.0, MIN(320.0, w)), 42.0);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat h = CGRectGetHeight(self.bounds);
    UIView *dot = [self viewWithTag:100];
    UILabel *msg = [self viewWithTag:101];
    UIView *sep = [self viewWithTag:102];

    CGFloat x = 16.0;
    dot.frame = CGRectMake(x, (h - 8.0) * 0.5, 8.0, 8.0);
    x += 17.0;

    CGSize textSz = [msg sizeThatFits:CGSizeMake(220.0, h)];
    msg.frame = CGRectMake(x, 0.0, ceil(textSz.width), h);
    x += ceil(textSz.width);

    if (_undoBtn && sep) {
        x += 10.0;
        sep.frame = CGRectMake(x, 12.0, 0.75, h - 24.0);
        x += 7.0;
        _undoBtn.frame = CGRectMake(x, 0.0, MAX(48.0, CGRectGetWidth(self.bounds) - x - 6.0), h);
    }
}

- (void)handleUndoTap {
    if (_dismissed) return;
    dispatch_block_t cb = _onUndo;
    _onUndo = nil;
    [self dismissAnimated:YES];
    if (cb) cb();
}

- (void)dismissAnimated:(BOOL)animated {
    if (_dismissed) return;
    _dismissed = YES;
    if (!animated || UIAccessibilityIsReduceMotionEnabled()) {
        [self removeFromSuperview];
        return;
    }
    [UIView animateWithDuration:0.22 delay:0.0
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        self.alpha = 0.0;
        self.transform = CGAffineTransformMakeTranslation(0.0, 10.0);
    } completion:^(__unused BOOL f) {
        [self removeFromSuperview];
    }];
}

@end

static __weak DKInsRepostToastView *gActiveRepostToast = nil;

#pragma mark - Liquid Glass UI 按钮果冻弹性与镜面高光扫光（复刻 liquidglass.onemorethink.dev）

@interface DKInsLiquidGlassButtonHandler : NSObject
- (void)handleDown:(UIButton *)btn;
- (void)handleCancel:(UIButton *)btn;
- (void)handleTap:(UIButton *)btn;
@end

@implementation DKInsLiquidGlassButtonHandler

- (void)handleDown:(UIButton *)btn {
    if (!btn || UIAccessibilityIsReduceMotionEnabled()) return;
    CGFloat w = CGRectGetWidth(btn.bounds);
    // 宽胶囊按钮轻压微缩，小图标按钮轻盈微胀聚光，契合 Liquid Glass 触感反馈
    CGFloat sx = (w > 64.0) ? 0.96 : 1.06;
    CGFloat sy = (w > 64.0) ? 0.94 : 1.06;
    [UIView animateWithDuration:0.14
                          delay:0.0
         usingSpringWithDamping:0.68
          initialSpringVelocity:0.35
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        btn.transform = CGAffineTransformMakeScale(sx, sy);
    } completion:nil];
}

- (void)handleCancel:(UIButton *)btn {
    if (!btn) return;
    [UIView animateWithDuration:0.30
                          delay:0.0
         usingSpringWithDamping:0.62
          initialSpringVelocity:0.25
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        btn.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)handleTap:(UIButton *)btn {
    if (!btn) return;
    [self handleCancel:btn];
    if (CGRectGetWidth(btn.bounds) >= 32.0 && btn.layer.cornerRadius >= 6.0) {
        BOOL light = (btn.traitCollection.userInterfaceStyle != UIUserInterfaceStyleDark);
        [DKInstagramLikeAnimation playLiquidGlassSpecularSweepOnView:btn lightTheme:light];
    }
}

@end

static DKInsLiquidGlassButtonHandler *DKInsSharedLiquidGlassHandler(void) {
    static DKInsLiquidGlassButtonHandler *h = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ h = [DKInsLiquidGlassButtonHandler new]; });
    return h;
}

@implementation DKInstagramLikeAnimation

+ (void)playDoubleTapHeartInView:(UIView *)hostView
                         atPoint:(CGPoint)tapPoint
                     targetPoint:(CGPoint)targetPoint
                          onLand:(dispatch_block_t)onLand {
    if (!hostView || CGRectIsEmpty(hostView.bounds)) {
        if (onLand) onLand();
        return;
    }

    CGSize heartSize = CGSizeMake(106.0, 96.0);
    CGPoint origin = tapPoint;
    if (!isfinite(origin.x) || !isfinite(origin.y)
        || (fabs(origin.x) < 1.0 && fabs(origin.y) < 1.0)) {
        origin = CGPointMake(CGRectGetMidX(hostView.bounds), CGRectGetMidY(hostView.bounds));
    }

    // 连续连点双击时增加轻盈错位，呈现出类似 Instagram 连心飞舞的层次感
    CFTimeInterval now = CACurrentMediaTime();
    if (now - gDKInsLastDoubleTapStamp < 0.45) {
        gDKInsRapidTapStreak++;
        static const CGFloat kJitterX[4] = { -12.0, 14.0, -9.0, 11.0 };
        static const CGFloat kJitterY[4] = { -8.0, -4.0, 7.0, -10.0 };
        origin.x += kJitterX[gDKInsRapidTapStreak % 4];
        origin.y += kJitterY[gDKInsRapidTapStreak % 4];
    } else {
        gDKInsRapidTapStreak = 0;
    }
    gDKInsLastDoubleTapStamp = now;

    origin.x = MAX(heartSize.width * 0.48, MIN(CGRectGetWidth(hostView.bounds) - heartSize.width * 0.48, origin.x));
    origin.y = MAX(heartSize.height * 0.56, MIN(CGRectGetHeight(hostView.bounds) - heartSize.height * 0.56, origin.y));

    UIView *heart = DKInsCreateGradientHeartView(heartSize, YES);
    heart.center = origin;
    [hostView addSubview:heart];

    if (UIAccessibilityIsReduceMotionEnabled()) {
        heart.alpha = 0.0;
        [UIView animateWithDuration:0.16 animations:^{
            heart.alpha = 1.0;
        } completion:^(__unused BOOL f) {
            if (onLand) onLand();
            [UIView animateWithDuration:0.22 delay:0.18 options:UIViewAnimationOptionCurveEaseOut animations:^{
                heart.alpha = 0.0;
            } completion:^(__unused BOOL d) {
                [heart removeFromSuperview];
            }];
        }];
        return;
    }

    // 灵动交替倾角（-13° .. +13°），自然不僵硬
    static NSUInteger sTiltCounter = 0;
    static const CGFloat kTilts[6] = { -0.22, 0.19, -0.15, 0.23, -0.18, 0.14 };
    CGFloat tilt = kTilts[(sTiltCounter++) % 6];

    BOOL hasTarget = (isfinite(targetPoint.x) && isfinite(targetPoint.y)
                      && (fabs(targetPoint.x) > 4.0 || fabs(targetPoint.y) > 4.0)
                      && hypot(targetPoint.x - origin.x, targetPoint.y - origin.y) > 22.0);

    // 全 GPU 120Hz CAAnimationGroup：弹性弹出悬停 -> 优雅抛物线精准飞入点赞心形按钮
    CFTimeInterval totalDuration = hasTarget ? 0.64 : 0.64;

    CAKeyframeAnimation *scaleAnim = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    if (hasTarget) {
        scaleAnim.values = @[ @0.12, @1.14, @0.97, @0.86, @0.22 ];
        scaleAnim.keyTimes = @[ @0.00, @0.22, @0.36, @0.58, @1.00 ];
    } else {
        scaleAnim.values = @[ @0.12, @1.14, @0.98, @1.08 ];
        scaleAnim.keyTimes = @[ @0.00, @0.24, @0.44, @1.00 ];
    }
    scaleAnim.timingFunctions = @[
        [CAMediaTimingFunction functionWithControlPoints:0.18f :0.98f :0.30f :1.00f],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
        [CAMediaTimingFunction functionWithControlPoints:0.42f :0.00f :0.58f :1.00f],
        [CAMediaTimingFunction functionWithControlPoints:0.32f :0.00f :0.20f :1.00f],
    ];

    CAKeyframeAnimation *rotAnim = [CAKeyframeAnimation animationWithKeyPath:@"transform.rotation.z"];
    rotAnim.values = @[ @(tilt * 0.55), @(tilt), @(tilt * 0.60), @(0.0) ];
    rotAnim.keyTimes = @[ @0.00, @0.24, @0.46, @1.00 ];
    rotAnim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];

    CAKeyframeAnimation *alphaAnim = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    if (hasTarget) {
        alphaAnim.values = @[ @0.0, @1.0, @1.0, @0.88, @0.0 ];
        alphaAnim.keyTimes = @[ @0.00, @0.10, @0.68, @0.90, @1.00 ];
    } else {
        alphaAnim.values = @[ @0.0, @1.0, @1.0, @0.0 ];
        alphaAnim.keyTimes = @[ @0.00, @0.10, @0.58, @1.00 ];
    }

    CAAnimation *posAnim = nil;
    if (hasTarget) {
        // 先上浮悬停一拍，再沿柔和二次贝塞尔弧线飞向目标点赞按钮中心（兼容右侧栏与首页卡片底栏）
        CGPoint hoverPt = CGPointMake(origin.x, origin.y - 16.0);
        CGFloat arcLift = (targetPoint.y > hoverPt.y) ? 54.0 : 38.0;
        CGPoint ctrlPt = CGPointMake(hoverPt.x + (targetPoint.x - hoverPt.x) * 0.50,
                                     MIN(hoverPt.y, targetPoint.y) - arcLift);
        UIBezierPath *arc = [UIBezierPath bezierPath];
        [arc moveToPoint:origin];
        [arc addLineToPoint:hoverPt];
        [arc addQuadCurveToPoint:targetPoint controlPoint:ctrlPt];

        CAKeyframeAnimation *fly = [CAKeyframeAnimation animationWithKeyPath:@"position"];
        fly.path = arc.CGPath;
        fly.keyTimes = @[ @0.00, @0.34, @1.00 ];
        fly.timingFunctions = @[
            [CAMediaTimingFunction functionWithControlPoints:0.20f :0.96f :0.34f :1.00f],
            [CAMediaTimingFunction functionWithControlPoints:0.40f :0.00f :0.20f :1.00f],
        ];
        posAnim = fly;
    } else {
        CAKeyframeAnimation *rise = [CAKeyframeAnimation animationWithKeyPath:@"position.y"];
        rise.values = @[ @(origin.y), @(origin.y - 14.0), @(origin.y - 58.0) ];
        rise.keyTimes = @[ @0.00, @0.36, @1.00 ];
        rise.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.22f :0.92f :0.36f :1.00f];
        posAnim = rise;
    }

    CAAnimationGroup *group = [CAAnimationGroup animation];
    group.animations = @[ scaleAnim, rotAnim, alphaAnim, posAnim ];
    group.duration = totalDuration;
    group.fillMode = kCAFillModeForwards;
    group.removedOnCompletion = NO;
    DKInsConfigureSmoothAnimationFPS(group);
    [heart.layer addAnimation:group forKey:@"dk.insDoubleTapHeart"];

    __weak UIView *weakHost = hostView;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((hasTarget ? 0.52 : 0.16) * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (hasTarget && weakHost) {
            DKInsSpawnLandingHaloInView(weakHost, targetPoint);
        }
        if (onLand) onLand();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((totalDuration + 0.04) * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [heart removeFromSuperview];
    });
}

+ (void)playButtonLikeBurstInView:(UIView *)hostView atPoint:(CGPoint)buttonCenter {
    if (!hostView || UIAccessibilityIsReduceMotionEnabled()) return;
    if (!isfinite(buttonCenter.x) || !isfinite(buttonCenter.y)) return;

    // 1. 轻盈跃出并轻晃的迷你渐变红心（带柔光晕环与 6 颗放射渐变微粒）
    UIView *miniHeart = DKInsCreateGradientHeartView(CGSizeMake(28.0, 25.0), YES);
    miniHeart.center = buttonCenter;
    [hostView addSubview:miniHeart];

    static const CGFloat kMiniTilts[4] = { -0.24, 0.22, -0.18, 0.26 };
    CGFloat miniTilt = kMiniTilts[(gDKInsMiniHeartTiltIndex++) % 4];
    CGFloat driftX = (miniTilt > 0.0) ? 7.0 : -7.0;

    CAKeyframeAnimation *scale = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    scale.values = @[ @0.32, @1.14, @0.96, @0.72 ];
    scale.keyTimes = @[ @0.00, @0.30, @0.62, @1.00 ];

    CAKeyframeAnimation *rot = [CAKeyframeAnimation animationWithKeyPath:@"transform.rotation.z"];
    rot.values = @[ @0.0, @(miniTilt), @(miniTilt * 0.5) ];
    rot.keyTimes = @[ @0.00, @0.42, @1.00 ];

    UIBezierPath *hopPath = [UIBezierPath bezierPath];
    [hopPath moveToPoint:CGPointMake(buttonCenter.x, buttonCenter.y - 2.0)];
    [hopPath addQuadCurveToPoint:CGPointMake(buttonCenter.x + driftX, buttonCenter.y - 40.0)
                    controlPoint:CGPointMake(buttonCenter.x + driftX * 0.35, buttonCenter.y - 28.0)];
    CAKeyframeAnimation *hop = [CAKeyframeAnimation animationWithKeyPath:@"position"];
    hop.path = hopPath.CGPath;

    CAKeyframeAnimation *alpha = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    alpha.values = @[ @0.0, @1.0, @0.94, @0.0 ];
    alpha.keyTimes = @[ @0.00, @0.16, @0.66, @1.00 ];

    CAAnimationGroup *heartGroup = [CAAnimationGroup animation];
    heartGroup.animations = @[ scale, rot, hop, alpha ];
    heartGroup.duration = 0.48;
    heartGroup.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.20f :0.96f :0.34f :1.0f];
    heartGroup.fillMode = kCAFillModeForwards;
    heartGroup.removedOnCompletion = NO;
    DKInsConfigureSmoothAnimationFPS(heartGroup);
    [miniHeart.layer addAnimation:heartGroup forKey:@"dk.insMiniHeart"];

    // 2. 按钮落点轻柔光晕环
    DKInsSpawnLandingHaloInView(hostView, buttonCenter);

    // 3. 六颗放射渐变微粒沿弧散开
    static const CGFloat kAngles[6] = { -2.62, -2.08, -1.57, -1.06, -0.52, 0.28 };
    static const CGFloat kRadii[6]  = { 24.0, 30.0, 28.0, 30.0, 24.0, 19.0 };
    NSArray<UIColor *> *dotColors = @[
        [UIColor colorWithRed:1.00 green:0.56 blue:0.14 alpha:1.0],
        [UIColor colorWithRed:1.00 green:0.20 blue:0.34 alpha:1.0],
        [UIColor colorWithRed:0.95 green:0.22 blue:0.56 alpha:1.0],
        [UIColor colorWithRed:1.00 green:0.36 blue:0.26 alpha:1.0],
        [UIColor colorWithRed:0.84 green:0.18 blue:0.62 alpha:1.0],
        [UIColor colorWithRed:1.00 green:0.46 blue:0.28 alpha:1.0],
    ];
    NSMutableArray<CALayer *> *dots = [NSMutableArray arrayWithCapacity:6];
    for (int i = 0; i < 6; i++) {
        CALayer *dot = [CALayer layer];
        CGFloat d = (i % 2 == 0) ? 4.6 : 3.4;
        dot.bounds = CGRectMake(0.0, 0.0, d, d);
        dot.position = buttonCenter;
        dot.cornerRadius = d * 0.5;
        dot.backgroundColor = dotColors[i].CGColor;
        [hostView.layer addSublayer:dot];
        [dots addObject:dot];

        CGPoint endPt = CGPointMake(buttonCenter.x + cos(kAngles[i]) * kRadii[i],
                                    buttonCenter.y + sin(kAngles[i]) * kRadii[i]);
        CABasicAnimation *move = [CABasicAnimation animationWithKeyPath:@"position"];
        move.fromValue = [NSValue valueWithCGPoint:buttonCenter];
        move.toValue = [NSValue valueWithCGPoint:endPt];

        CAKeyframeAnimation *dScale = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
        dScale.values = @[ @0.18, @1.08, @0.08 ];
        dScale.keyTimes = @[ @0.0, @0.30, @1.0 ];

        CAKeyframeAnimation *dAlpha = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
        dAlpha.values = @[ @0.0, @0.96, @0.0 ];
        dAlpha.keyTimes = @[ @0.0, @0.20, @1.0 ];

        CAAnimationGroup *dg = [CAAnimationGroup animation];
        dg.animations = @[ move, dScale, dAlpha ];
        dg.duration = 0.38;
        dg.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.20f :0.95f :0.35f :1.0f];
        dg.fillMode = kCAFillModeForwards;
        dg.removedOnCompletion = NO;
        DKInsConfigureSmoothAnimationFPS(dg);
        [dot addAnimation:dg forKey:@"dk.insDot"];
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.52 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [miniHeart removeFromSuperview];
        for (CALayer *dot in dots) [dot removeFromSuperlayer];
    });
}

+ (void)pulseLandingButtonView:(UIView *)buttonView {
    if (!buttonView || UIAccessibilityIsReduceMotionEnabled()) return;
    CAKeyframeAnimation *pop = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    pop.values = @[ @1.00, @1.26, @0.93, @1.04, @1.00 ];
    pop.keyTimes = @[ @0.00, @0.28, @0.58, @0.82, @1.00 ];
    pop.duration = 0.34;
    pop.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    DKInsConfigureSmoothAnimationFPS(pop);
    [buttonView.layer removeAnimationForKey:@"dk.insLikeBtnPop"];
    [buttonView.layer addAnimation:pop forKey:@"dk.insLikeBtnPop"];
}

+ (void)animateLikeButtonView:(UIView *)buttonView
                        liked:(BOOL)liked
                   inHostView:(UIView *)hostView {
    if (!buttonView || UIAccessibilityIsReduceMotionEnabled()) return;
    CAKeyframeAnimation *pop = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    if (liked) {
        pop.values = @[ @1.00, @0.80, @1.26, @0.94, @1.03, @1.00 ];
        pop.keyTimes = @[ @0.00, @0.16, @0.46, @0.72, @0.88, @1.00 ];
        pop.duration = 0.38;
    } else {
        pop.values = @[ @1.00, @0.86, @1.03, @1.00 ];
        pop.keyTimes = @[ @0.00, @0.32, @0.74, @1.00 ];
        pop.duration = 0.24;
    }
    pop.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    DKInsConfigureSmoothAnimationFPS(pop);
    [buttonView.layer removeAnimationForKey:@"dk.insLikeBtnPop"];
    [buttonView.layer addAnimation:pop forKey:@"dk.insLikeBtnPop"];

    if (liked && hostView && buttonView.superview) {
        CGPoint pt = [buttonView.superview convertPoint:buttonView.center toView:hostView];
        [self playButtonLikeBurstInView:hostView atPoint:pt];
    }
}

+ (BOOL)hasRecentDoubleTapWithin:(NSTimeInterval)seconds {
    if (gDKInsLastDoubleTapStamp <= 0.0 || seconds <= 0.0) return NO;
    return (CACurrentMediaTime() - gDKInsLastDoubleTapStamp) <= seconds;
}

+ (void)showRepostToastInWindow:(UIWindow *)window
                       reposted:(BOOL)reposted
                    bottomInset:(CGFloat)bottomInset
                         onUndo:(dispatch_block_t)onUndo {
    if (!window) return;
    if (gActiveRepostToast) {
        [gActiveRepostToast dismissAnimated:NO];
    }

    DKInsRepostToastView *toast = [[DKInsRepostToastView alloc] initWithReposted:reposted onUndo:onUndo];
    gActiveRepostToast = toast;
    CGSize sz = [toast intrinsicLayoutSize];
    CGFloat w = CGRectGetWidth(window.bounds);
    CGFloat h = CGRectGetHeight(window.bounds);
    CGFloat safeBot = window.safeAreaInsets.bottom;
    CGFloat offsetBot = MAX(bottomInset, safeBot + 82.0);
    toast.frame = CGRectMake((w - sz.width) * 0.5, h - offsetBot - sz.height, sz.width, sz.height);
    toast.alpha = 0.0;
    toast.transform = CGAffineTransformMakeTranslation(0.0, 12.0);
    [window addSubview:toast];

    if (UIAccessibilityIsReduceMotionEnabled()) {
        toast.alpha = 1.0;
        toast.transform = CGAffineTransformIdentity;
    } else {
        [UIView animateWithDuration:0.28 delay:0.0 usingSpringWithDamping:0.92 initialSpringVelocity:0.1
                            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            toast.alpha = 1.0;
            toast.transform = CGAffineTransformIdentity;
        } completion:nil];
    }

    __weak DKInsRepostToastView *weakToast = toast;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakToast dismissAnimated:YES];
    });
}

+ (void)attachLiquidGlassPressMotionToButton:(UIButton *)button {
    if (!button) return;
    DKInsLiquidGlassButtonHandler *h = DKInsSharedLiquidGlassHandler();
    [button removeTarget:h action:NULL forControlEvents:UIControlEventAllEvents];
    [button addTarget:h action:@selector(handleDown:)
     forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [button addTarget:h action:@selector(handleCancel:)
     forControlEvents:UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    [button addTarget:h action:@selector(handleTap:)
     forControlEvents:UIControlEventTouchUpInside];
}

+ (void)playLiquidGlassSpecularSweepOnView:(UIView *)view lightTheme:(BOOL)lightTheme {
    if (!view || UIAccessibilityIsReduceMotionEnabled()) return;
    CGRect b = view.bounds;
    if (CGRectGetWidth(b) < 16.0 || CGRectGetHeight(b) < 12.0) return;

    CALayer *clipHost = [CALayer layer];
    clipHost.frame = b;
    clipHost.cornerRadius = view.layer.cornerRadius;
    if (@available(iOS 13.0, *)) {
        clipHost.cornerCurve = view.layer.cornerCurve;
    }
    clipHost.masksToBounds = YES;
    [view.layer addSublayer:clipHost];

    CGFloat bandW = MAX(42.0, CGRectGetWidth(b) * 0.56);
    CAGradientLayer *sheen = [CAGradientLayer layer];
    sheen.frame = CGRectMake(-bandW, -6.0, bandW, CGRectGetHeight(b) + 12.0);
    CGFloat peakAlpha = lightTheme ? 0.52 : 0.34;
    sheen.colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:peakAlpha].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
    ];
    sheen.locations = @[ @0.0, @0.5, @1.0 ];
    sheen.startPoint = CGPointMake(0.0, 0.25);
    sheen.endPoint = CGPointMake(1.0, 0.75);
    [clipHost addSublayer:sheen];

    CABasicAnimation *sweep = [CABasicAnimation animationWithKeyPath:@"position.x"];
    sweep.fromValue = @(-bandW * 0.45);
    sweep.toValue = @(CGRectGetWidth(b) + bandW * 0.45);

    CAKeyframeAnimation *fade = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    fade.values = @[ @0.0, @1.0, @0.85, @0.0 ];
    fade.keyTimes = @[ @0.0, @0.22, @0.68, @1.0 ];

    CAAnimationGroup *grp = [CAAnimationGroup animation];
    grp.animations = @[ sweep, fade ];
    grp.duration = 0.42;
    grp.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.22f :0.92f :0.32f :1.0f];
    grp.fillMode = kCAFillModeForwards;
    grp.removedOnCompletion = NO;
    DKInsConfigureSmoothAnimationFPS(grp);
    [sheen addAnimation:grp forKey:@"dk.insGlassSweep"];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.46 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [clipHost removeFromSuperlayer];
    });
}

@end
