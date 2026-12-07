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

static void DKInsConfigureSmoothAnimationFPS(CAAnimation *anim) {
    if (!anim) return;
    if (@available(iOS 15.0, *)) {
        anim.preferredFrameRateRange = CAFrameRateRangeMake(80.0f, 120.0f, 120.0f);
    }
}

/// 生成圆润饱满的 Instagram 标准红心矢量路径（归一化于 size×size 矩形内）。
static UIBezierPath *DKInsHeartBezierPathInSize(CGSize size) {
    CGFloat w = size.width;
    CGFloat h = size.height;
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(w * 0.50, h * 0.89)];
    [p addCurveToPoint:CGPointMake(w * 0.06, h * 0.34)
         controlPoint1:CGPointMake(w * 0.24, h * 0.72)
         controlPoint2:CGPointMake(w * 0.06, h * 0.55)];
    [p addCurveToPoint:CGPointMake(w * 0.31, h * 0.10)
         controlPoint1:CGPointMake(w * 0.06, h * 0.18)
         controlPoint2:CGPointMake(w * 0.17, h * 0.10)];
    [p addCurveToPoint:CGPointMake(w * 0.50, h * 0.24)
         controlPoint1:CGPointMake(w * 0.40, h * 0.10)
         controlPoint2:CGPointMake(w * 0.47, h * 0.16)];
    [p addCurveToPoint:CGPointMake(w * 0.69, h * 0.10)
         controlPoint1:CGPointMake(w * 0.53, h * 0.16)
         controlPoint2:CGPointMake(w * 0.60, h * 0.10)];
    [p addCurveToPoint:CGPointMake(w * 0.94, h * 0.34)
         controlPoint1:CGPointMake(w * 0.83, h * 0.10)
         controlPoint2:CGPointMake(w * 0.94, h * 0.18)];
    [p addCurveToPoint:CGPointMake(w * 0.50, h * 0.89)
         controlPoint1:CGPointMake(w * 0.94, h * 0.55)
         controlPoint2:CGPointMake(w * 0.76, h * 0.72)];
    [p closePath];
    return p;
}

static NSArray *DKInsNextHeartGradientColors(void) {
    NSUInteger idx = (gDKInsHeartPaletteIndex++) % 3;
    switch (idx) {
        case 0:
            // Instagram 经典日落暖橙 → 烈焰粉红 → 玫瑰品红
            return @[
                (id)[UIColor colorWithRed:1.00 green:0.49 blue:0.06 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:1.00 green:0.19 blue:0.36 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.89 green:0.16 blue:0.45 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.74 green:0.17 blue:0.56 alpha:1.0].CGColor,
            ];
        case 1:
            // Instagram 珊瑚红 → 绯红 → 紫玫
            return @[
                (id)[UIColor colorWithRed:1.00 green:0.35 blue:0.31 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.98 green:0.20 blue:0.45 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.84 green:0.16 blue:0.47 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.60 green:0.18 blue:0.75 alpha:1.0].CGColor,
            ];
        default:
            // Instagram 暖桃橙 → 霓虹红 → 深品红
            return @[
                (id)[UIColor colorWithRed:1.00 green:0.59 blue:0.20 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:1.00 green:0.19 blue:0.25 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.90 green:0.12 blue:0.44 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.71 green:0.15 blue:0.66 alpha:1.0].CGColor,
            ];
    }
}

/// 构造单颗带柔和立体投影与斜向高光的渐变红心视图。
static UIView *DKInsCreateGradientHeartView(CGFloat side) {
    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, side, side)];
    container.userInteractionEnabled = NO;
    container.backgroundColor = UIColor.clearColor;
    container.layer.shadowColor = [UIColor colorWithRed:0.45 green:0.04 blue:0.18 alpha:1.0].CGColor;
    container.layer.shadowOffset = CGSizeMake(0.0, side * 0.06);
    container.layer.shadowRadius = side * 0.14;
    container.layer.shadowOpacity = 0.34f;

    UIBezierPath *heartPath = DKInsHeartBezierPathInSize(CGSizeMake(side, side));
    container.layer.shadowPath = heartPath.CGPath;

    CAGradientLayer *grad = [CAGradientLayer layer];
    grad.frame = container.bounds;
    grad.colors = DKInsNextHeartGradientColors();
    grad.locations = @[ @0.00, @0.38, @0.72, @1.00 ];
    grad.startPoint = CGPointMake(0.15, 0.05);
    grad.endPoint = CGPointMake(0.88, 0.95);

    CAShapeLayer *mask = [CAShapeLayer layer];
    mask.frame = container.bounds;
    mask.path = heartPath.CGPath;
    mask.fillColor = UIColor.whiteColor.CGColor;
    grad.mask = mask;

    // 轻柔顶部左肩高光，增加丝滑饱满光泽
    CAGradientLayer *gloss = [CAGradientLayer layer];
    gloss.frame = container.bounds;
    gloss.colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:0.32].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.06].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.00].CGColor,
    ];
    gloss.locations = @[ @0.0, @0.32, @0.62 ];
    gloss.startPoint = CGPointMake(0.20, 0.05);
    gloss.endPoint = CGPointMake(0.68, 0.72);
    [grad addSublayer:gloss];

    [container.layer addSublayer:grad];
    return container;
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

@implementation DKInstagramLikeAnimation

+ (void)playDoubleTapHeartInView:(UIView *)hostView
                         atPoint:(CGPoint)tapPoint
                     targetPoint:(CGPoint)targetPoint
                          onLand:(dispatch_block_t)onLand {
    if (!hostView || CGRectIsEmpty(hostView.bounds)) {
        if (onLand) onLand();
        return;
    }

    CGFloat side = 96.0;
    CGPoint origin = tapPoint;
    if (!isfinite(origin.x) || !isfinite(origin.y)
        || (fabs(origin.x) < 1.0 && fabs(origin.y) < 1.0)) {
        origin = CGPointMake(CGRectGetMidX(hostView.bounds), CGRectGetMidY(hostView.bounds));
    }
    origin.x = MAX(side * 0.45, MIN(CGRectGetWidth(hostView.bounds) - side * 0.45, origin.x));
    origin.y = MAX(side * 0.55, MIN(CGRectGetHeight(hostView.bounds) - side * 0.55, origin.y));

    UIView *heart = DKInsCreateGradientHeartView(side);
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

    // 微幅随机倾角（-13° .. +13°），自然灵动不浮夸
    static NSUInteger sTiltCounter = 0;
    static const CGFloat kTilts[6] = { -0.21, 0.18, -0.14, 0.22, -0.17, 0.12 };
    CGFloat tilt = kTilts[(sTiltCounter++) % 6];

    BOOL hasTarget = (isfinite(targetPoint.x) && isfinite(targetPoint.y)
                      && (fabs(targetPoint.x) > 4.0 || fabs(targetPoint.y) > 4.0)
                      && hypot(targetPoint.x - origin.x, targetPoint.y - origin.y) > 24.0);

    // 丝滑单一动画组（全 GPU CAAnimation，时间与曲线严格衔接无任何中段卡顿）
    CFTimeInterval totalDuration = hasTarget ? 0.62 : 0.64;

    CAKeyframeAnimation *scaleAnim = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    if (hasTarget) {
        scaleAnim.values = @[ @0.16, @1.08, @0.96, @0.84, @0.24 ];
        scaleAnim.keyTimes = @[ @0.00, @0.24, @0.38, @0.58, @1.00 ];
    } else {
        scaleAnim.values = @[ @0.16, @1.08, @0.98, @1.10 ];
        scaleAnim.keyTimes = @[ @0.00, @0.26, @0.46, @1.00 ];
    }
    scaleAnim.timingFunctions = @[
        [CAMediaTimingFunction functionWithControlPoints:0.20f :0.96f :0.32f :1.00f],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
        [CAMediaTimingFunction functionWithControlPoints:0.42f :0.00f :0.58f :1.00f],
        [CAMediaTimingFunction functionWithControlPoints:0.32f :0.00f :0.22f :1.00f],
    ];

    CAKeyframeAnimation *rotAnim = [CAKeyframeAnimation animationWithKeyPath:@"transform.rotation.z"];
    rotAnim.values = @[ @(tilt * 0.55), @(tilt), @(tilt * 0.65), @(0.0) ];
    rotAnim.keyTimes = @[ @0.00, @0.26, @0.48, @1.00 ];
    rotAnim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];

    CAKeyframeAnimation *alphaAnim = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    if (hasTarget) {
        alphaAnim.values = @[ @0.0, @1.0, @1.0, @0.85, @0.0 ];
        alphaAnim.keyTimes = @[ @0.00, @0.12, @0.66, @0.88, @1.00 ];
    } else {
        alphaAnim.values = @[ @0.0, @1.0, @1.0, @0.0 ];
        alphaAnim.keyTimes = @[ @0.00, @0.12, @0.58, @1.00 ];
    }

    CAAnimation *posAnim = nil;
    if (hasTarget) {
        // 先微幅上浮展示，再沿平滑二次贝塞尔弧线精准滑入右侧点赞心形按钮
        CGPoint hoverPt = CGPointMake(origin.x, origin.y - 14.0);
        CGPoint ctrlPt = CGPointMake(hoverPt.x + (targetPoint.x - hoverPt.x) * 0.52,
                                     MIN(hoverPt.y, targetPoint.y) - 42.0);
        UIBezierPath *arc = [UIBezierPath bezierPath];
        [arc moveToPoint:origin];
        [arc addLineToPoint:hoverPt];
        [arc addQuadCurveToPoint:targetPoint controlPoint:ctrlPt];

        CAKeyframeAnimation *fly = [CAKeyframeAnimation animationWithKeyPath:@"position"];
        fly.path = arc.CGPath;
        fly.keyTimes = @[ @0.00, @0.34, @1.00 ];
        fly.timingFunctions = @[
            [CAMediaTimingFunction functionWithControlPoints:0.20f :0.95f :0.35f :1.00f],
            [CAMediaTimingFunction functionWithControlPoints:0.42f :0.00f :0.22f :1.00f],
        ];
        posAnim = fly;
    } else {
        CAKeyframeAnimation *rise = [CAKeyframeAnimation animationWithKeyPath:@"position.y"];
        rise.values = @[ @(origin.y), @(origin.y - 12.0), @(origin.y - 52.0) ];
        rise.keyTimes = @[ @0.00, @0.36, @1.00 ];
        rise.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.22f :0.90f :0.36f :1.00f];
        posAnim = rise;
    }

    CAAnimationGroup *group = [CAAnimationGroup animation];
    group.animations = @[ scaleAnim, rotAnim, alphaAnim, posAnim ];
    group.duration = totalDuration;
    group.fillMode = kCAFillModeForwards;
    group.removedOnCompletion = NO;
    DKInsConfigureSmoothAnimationFPS(group);
    [heart.layer addAnimation:group forKey:@"dk.insDoubleTapHeart"];

    if (onLand) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((hasTarget ? 0.50 : 0.16) * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), onLand);
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((totalDuration + 0.04) * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [heart removeFromSuperview];
    });
}

+ (void)playButtonLikeBurstInView:(UIView *)hostView atPoint:(CGPoint)buttonCenter {
    if (!hostView || UIAccessibilityIsReduceMotionEnabled()) return;
    if (!isfinite(buttonCenter.x) || !isfinite(buttonCenter.y)) return;

    // 1. 轻盈跃出的迷你渐变红心（平滑上升淡出）
    UIView *miniHeart = DKInsCreateGradientHeartView(24.0);
    miniHeart.center = buttonCenter;
    [hostView addSubview:miniHeart];

    CAKeyframeAnimation *scale = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    scale.values = @[ @0.45, @1.06, @0.86 ];
    scale.keyTimes = @[ @0.0, @0.40, @1.0 ];

    CABasicAnimation *rise = [CABasicAnimation animationWithKeyPath:@"position.y"];
    rise.fromValue = @(buttonCenter.y - 4.0);
    rise.toValue = @(buttonCenter.y - 34.0);

    CAKeyframeAnimation *alpha = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    alpha.values = @[ @0.0, @0.96, @0.0 ];
    alpha.keyTimes = @[ @0.0, @0.24, @1.0 ];

    CAAnimationGroup *heartGroup = [CAAnimationGroup animation];
    heartGroup.animations = @[ scale, rise, alpha ];
    heartGroup.duration = 0.42;
    heartGroup.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.22f :0.96f :0.36f :1.0f];
    heartGroup.fillMode = kCAFillModeForwards;
    heartGroup.removedOnCompletion = NO;
    DKInsConfigureSmoothAnimationFPS(heartGroup);
    [miniHeart.layer addAnimation:heartGroup forKey:@"dk.insMiniHeart"];

    // 2. 五颗柔和微光粒子沿放射弧散开
    static const CGFloat kAngles[5] = { -2.45, -1.92, -1.57, -1.18, -0.68 };
    static const CGFloat kRadii[5]  = { 24.0, 29.0, 26.0, 28.0, 23.0 };
    NSArray<UIColor *> *dotColors = @[
        [UIColor colorWithRed:1.00 green:0.46 blue:0.16 alpha:1.0],
        [UIColor colorWithRed:1.00 green:0.19 blue:0.36 alpha:1.0],
        [UIColor colorWithRed:0.94 green:0.24 blue:0.56 alpha:1.0],
        [UIColor colorWithRed:1.00 green:0.34 blue:0.28 alpha:1.0],
        [UIColor colorWithRed:0.86 green:0.18 blue:0.50 alpha:1.0],
    ];
    NSMutableArray<CALayer *> *dots = [NSMutableArray arrayWithCapacity:5];
    for (int i = 0; i < 5; i++) {
        CALayer *dot = [CALayer layer];
        CGFloat d = (i % 2 == 0) ? 4.5 : 3.5;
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
        dScale.values = @[ @0.2, @1.0, @0.1 ];
        dScale.keyTimes = @[ @0.0, @0.32, @1.0 ];

        CAKeyframeAnimation *dAlpha = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
        dAlpha.values = @[ @0.0, @0.92, @0.0 ];
        dAlpha.keyTimes = @[ @0.0, @0.22, @1.0 ];

        CAAnimationGroup *dg = [CAAnimationGroup animation];
        dg.animations = @[ move, dScale, dAlpha ];
        dg.duration = 0.36;
        dg.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.20f :0.95f :0.35f :1.0f];
        dg.fillMode = kCAFillModeForwards;
        dg.removedOnCompletion = NO;
        DKInsConfigureSmoothAnimationFPS(dg);
        [dot addAnimation:dg forKey:@"dk.insDot"];
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.46 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [miniHeart removeFromSuperview];
        for (CALayer *dot in dots) [dot removeFromSuperlayer];
    });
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

@end
