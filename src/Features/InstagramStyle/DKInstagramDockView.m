//
//  DKInstagramDockView.m
//  DYKiller / Dye
//
//  Instagram Reels iOS 26 真实液态玻璃五栏导航栏（统一双轴物理引擎与零离屏遮罩玻璃同步）：
//   - iOS 26+ 原生 UIGlassEffect(StyleClear) + capsuleConfiguration，绝不在祖先层写 shadowOpacity 避免闪黑；
//   - 所有视觉层（外层容器、UIGlassEffect 折射变形、无 mask 双弧高光、选中胶囊、内部图标）消费同一帧 DKDockFrame；
//   - 内部图标双轴滞后仅施加在 imageView.layer.sublayerTransform 上，绝不偏移 UIButton.frame 实际点击热区。
//

#import "DKInstagramDockView.h"
#import "DKDockMaterialGeometry.h"
#import "DKInstagramIconView.h"
#import "DKSiriaiDockMotion.h"
#import "DKTikTokDockLiquid.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>

static const CGFloat kDKInsDockHeight = 56.0;
static const CGFloat kDKInsDockHorizontalInset = 18.0;
static const CGFloat kDKInsDockMaxWidth = 404.0;
static const CGFloat kDKInsDockPillInset = 4.0;
static const CGFloat kDKInsDockIconSide = 25.0;

@implementation DKInstagramDockView {
    UIView *_capsuleContainer;
    UIVisualEffectView *_glassView;
    UIView *_fallbackTintOverlay;
    CAGradientLayer *_topSheenLayer;
    // 无 mask 纯双弧 CAShapeLayer 动态边缘高光（零离屏遮罩、静息 hidden=YES）
    CAShapeLayer *_topRimLayer;
    CAShapeLayer *_bottomRimLayer;
    CGSize _rimCachedSize;
    UIView *_selectionPill;
    NSArray<UIButton *> *_buttons;
    UILabel *_directBadgeLabel;
    CALayer *_siriaiLineLayer;

    DKInsBottomTab _selectedTab;
    NSString *_badgeValue;
    DKDockFrame _dockFrame;
    BOOL _siriaiMode;
    BOOL _hideSiriaiLine;
    BOOL _usesLiquidGlass;
    BOOL _materialInitialized;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;
        self.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
        _selectedTab = DKInsBottomTabReels;
        _dockFrame.stretchX = 1.0;
        _dockFrame.originX = 0.5;
        _dockFrame.originY = 0.5;
        _dockFrame.highlightX = 0.5;
        _dockFrame.settled = 1;

        if (@available(iOS 26.0, *)) {
            _usesLiquidGlass = (NSClassFromString(@"UIGlassEffect") != nil);
        } else {
            _usesLiquidGlass = NO;
        }

        _capsuleContainer = [[UIView alloc] init];
        _capsuleContainer.backgroundColor = UIColor.clearColor;
        _capsuleContainer.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
        // iOS 26 UIGlassEffect 依赖 capsuleConfiguration 在层外渲染镜面光晕，不可开启 masksToBounds 裁切。
        _capsuleContainer.layer.masksToBounds = !_usesLiquidGlass;
        [self addSubview:_capsuleContainer];

        _glassView = [[UIVisualEffectView alloc] initWithEffect:nil];
        _glassView.userInteractionEnabled = NO;
        if (@available(iOS 26.0, *)) {
            if (_usesLiquidGlass) {
                _glassView.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
            }
        }
        [_capsuleContainer addSubview:_glassView];

        // 仅在 iOS < 26 无 UIGlassEffect 时使用的轻透暗/亮叠层
        _fallbackTintOverlay = [[UIView alloc] init];
        _fallbackTintOverlay.userInteractionEnabled = NO;
        _fallbackTintOverlay.hidden = _usesLiquidGlass;
        [_capsuleContainer addSubview:_fallbackTintOverlay];

        // 细微顶部边缘高光（iOS < 26 补足镜面感）
        _topSheenLayer = [CAGradientLayer layer];
        _topSheenLayer.startPoint = CGPointMake(0.5, 0.0);
        _topSheenLayer.endPoint = CGPointMake(0.5, 1.0);
        _topSheenLayer.hidden = _usesLiquidGlass;
        [_capsuleContainer.layer addSublayer:_topSheenLayer];

        // 无 mask 双弧高光层：挂在 _glassView.layer 上随同一套 2D 折射矩阵形变，绝不断裂错位。
        _topRimLayer = [self makeRimArcLayer];
        _bottomRimLayer = [self makeRimArcLayer];
        [_glassView.layer addSublayer:_topRimLayer];
        [_glassView.layer addSublayer:_bottomRimLayer];

        // 选中状态：半透明液态灰胶囊（绝不使用抖音红色选中态）
        _selectionPill = [[UIView alloc] init];
        _selectionPill.layer.borderWidth = 0.5;
        _selectionPill.userInteractionEnabled = NO;
        [_capsuleContainer addSubview:_selectionPill];

        NSArray<NSString *> *a11yTitles = @[ @"首页", @"Reels", @"消息", @"搜索", @"我" ];
        NSMutableArray<UIButton *> *btns = [NSMutableArray arrayWithCapacity:5];
        for (NSInteger i = 0; i < 5; i++) {
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
            btn.tag = i;
            btn.backgroundColor = UIColor.clearColor;
            btn.accessibilityLabel = a11yTitles[i];
            btn.adjustsImageWhenHighlighted = NO;
            [btn addTarget:self action:@selector(handleTabTap:) forControlEvents:UIControlEventTouchUpInside];
            [btn addTarget:self action:@selector(handleTabDown:)
          forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
            [btn addTarget:self action:@selector(handleTabUp:)
          forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
            [_capsuleContainer addSubview:btn];
            [btns addObject:btn];
        }
        _buttons = [btns copy];

        // Direct（消息）真实未读角标
        _directBadgeLabel = [[UILabel alloc] init];
        _directBadgeLabel.font = [UIFont monospacedDigitSystemFontOfSize:10.5 weight:UIFontWeightBold];
        _directBadgeLabel.textColor = UIColor.whiteColor;
        _directBadgeLabel.backgroundColor = [UIColor colorWithRed:1.0 green:(48.0 / 255.0) blue:(64.0 / 255.0) alpha:1.0];
        _directBadgeLabel.textAlignment = NSTextAlignmentCenter;
        _directBadgeLabel.layer.masksToBounds = YES;
        _directBadgeLabel.hidden = YES;
        _directBadgeLabel.userInteractionEnabled = NO;
        [_capsuleContainer addSubview:_directBadgeLabel];

        // SiriAI 最小化短线指示条（仅在 SiriAI 收缩态显现）
        _siriaiLineLayer = [CALayer layer];
        _siriaiLineLayer.opacity = 0.0f;
        [self.layer addSublayer:_siriaiLineLayer];

        [self applyGlassMaterialAnimated:NO];
        [self refreshButtonImages];
    }
    return self;
}

- (CAShapeLayer *)makeRimArcLayer {
    CAShapeLayer *layer = [CAShapeLayer layer];
    layer.zPosition = 2.0;
    layer.fillColor = NULL;
    layer.lineWidth = 0.85;
    layer.lineCap = kCALineCapRound;
    layer.masksToBounds = NO;
    layer.opacity = 0.0f;
    layer.hidden = YES;
    layer.contentsScale = UIScreen.mainScreen.scale;
    return layer;
}

- (void)updateRimArcPathsIfNeededForBounds:(CGRect)bounds {
    if (bounds.size.width <= 1.0 || bounds.size.height <= 1.0) return;
    if (fabs(_rimCachedSize.width - bounds.size.width) <= 0.1
        && fabs(_rimCachedSize.height - bounds.size.height) <= 0.1
        && _topRimLayer.path && _bottomRimLayer.path) {
        return;
    }
    _rimCachedSize = bounds.size;
    _topRimLayer.frame = bounds;
    _bottomRimLayer.frame = bounds;

    CGRect inset = CGRectInset(bounds, 0.425, 0.425);
    CGFloat w = CGRectGetWidth(inset), h = CGRectGetHeight(inset);
    if (w <= 1.0 || h <= 1.0) return;
    CGFloat r = MIN(w, h) * 0.5;
    CGFloat minX = CGRectGetMinX(inset), maxX = CGRectGetMaxX(inset);
    CGFloat minY = CGRectGetMinY(inset), maxY = CGRectGetMaxY(inset);
    CGFloat leftCX = minX + r, rightCX = maxX - r;
    CGFloat topCY = minY + r, botCY = maxY - r;
    const CGFloat pi = (CGFloat)M_PI;
    const CGFloat padAngle = pi * 0.12;

    UIBezierPath *topPath = [UIBezierPath bezierPath];
    [topPath addArcWithCenter:CGPointMake(leftCX, topCY) radius:r
                   startAngle:(pi - padAngle) endAngle:(-pi * 0.5) clockwise:YES];
    [topPath addLineToPoint:CGPointMake(rightCX, minY)];
    [topPath addArcWithCenter:CGPointMake(rightCX, topCY) radius:r
                   startAngle:(-pi * 0.5) endAngle:(-padAngle) clockwise:YES];
    _topRimLayer.path = topPath.CGPath;

    UIBezierPath *botPath = [UIBezierPath bezierPath];
    [botPath addArcWithCenter:CGPointMake(rightCX, botCY) radius:r
                   startAngle:padAngle endAngle:(pi * 0.5) clockwise:YES];
    [botPath addLineToPoint:CGPointMake(leftCX, maxY)];
    [botPath addArcWithCenter:CGPointMake(leftCX, botCY) radius:r
                   startAngle:(pi * 0.5) endAngle:(pi - padAngle) clockwise:YES];
    _bottomRimLayer.path = botPath.CGPath;
}

- (void)applyGlassMaterialAnimated:(BOOL)animated {
    BOOL light = _lightAppearance;
    void (^changes)(void) = ^{
        if (@available(iOS 26.0, *)) {
            if (self->_usesLiquidGlass) {
                UIGlassEffect *glass = [UIGlassEffect effectWithStyle:UIGlassEffectStyleClear];
                glass.tintColor = light
                    ? [UIColor colorWithWhite:1.0 alpha:0.24]
                    : [UIColor colorWithRed:10.0 / 255.0 green:10.0 / 255.0 blue:14.0 / 255.0 alpha:0.22];
                glass.interactive = YES;
                self->_glassView.overrideUserInterfaceStyle = light ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
                self->_glassView.effect = glass;
                self->_capsuleContainer.layer.borderWidth = 0.0;
                self->_capsuleContainer.layer.borderColor = nil;
                self->_fallbackTintOverlay.hidden = YES;
                self->_topSheenLayer.hidden = YES;
            }
        }
        if (!self->_usesLiquidGlass) {
            UIBlurEffectStyle style = light ? UIBlurEffectStyleSystemThinMaterialLight : UIBlurEffectStyleSystemThinMaterialDark;
            self->_glassView.effect = [UIBlurEffect effectWithStyle:style];
            self->_glassView.overrideUserInterfaceStyle = light ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
            self->_fallbackTintOverlay.hidden = NO;
            self->_fallbackTintOverlay.backgroundColor = light
                ? [UIColor colorWithWhite:1.0 alpha:0.24]
                : [UIColor colorWithRed:12.0 / 255.0 green:12.0 / 255.0 blue:16.0 / 255.0 alpha:0.22];
            self->_capsuleContainer.layer.borderWidth = 0.75;
            self->_capsuleContainer.layer.borderColor = light
                ? [UIColor colorWithWhite:0.0 alpha:0.10].CGColor
                : [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
            self->_topSheenLayer.hidden = NO;
            self->_topSheenLayer.colors = @[
                (id)[UIColor colorWithWhite:1.0 alpha:(light ? 0.30 : 0.16)].CGColor,
                (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
            ];
        }

        CGColorRef rimStroke = [UIColor colorWithWhite:(light ? 0.96 : 1.0) alpha:1.0].CGColor;
        self->_topRimLayer.strokeColor = rimStroke;
        self->_bottomRimLayer.strokeColor = rimStroke;

        // 选中半透明灰胶囊（绝不使用抖音红）
        self->_selectionPill.backgroundColor = light
            ? [UIColor colorWithWhite:0.0 alpha:0.08]
            : [UIColor colorWithWhite:1.0 alpha:0.22];
        self->_selectionPill.layer.borderColor = light
            ? [UIColor colorWithWhite:0.0 alpha:0.06].CGColor
            : [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;

        self->_siriaiLineLayer.backgroundColor = light
            ? [UIColor colorWithWhite:0.12 alpha:0.46].CGColor
            : [UIColor colorWithWhite:1.0 alpha:0.86].CGColor;
    };

    if (animated && _materialInitialized && !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.22 animations:changes];
    } else {
        changes();
    }
    _materialInitialized = YES;
}

- (void)setLightAppearance:(BOOL)lightAppearance {
    [self setLightAppearance:lightAppearance animated:NO];
}

- (void)setLightAppearance:(BOOL)lightAppearance animated:(BOOL)animated {
    if (_lightAppearance == lightAppearance && _materialInitialized) return;
    _lightAppearance = lightAppearance;
    [self applyGlassMaterialAnimated:animated];
    [self refreshButtonImages];
}

- (void)refreshButtonImages {
    BOOL lightInk = !_lightAppearance;
    for (NSInteger i = 0; i < (NSInteger)_buttons.count; i++) {
        BOOL sel = (i == (NSInteger)_selectedTab);
        UIImage *img = [DKInstagramIconView dockIconImageForKind:(DKInstagramDockIconKind)i
                                                        selected:sel
                                                        lightInk:lightInk
                                                            side:kDKInsDockIconSide];
        [_buttons[i] setImage:img forState:UIControlStateNormal];
    }
}

- (CGRect)restCapsuleFrame {
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 1.0 || h <= 1.0) return CGRectZero;
    CGFloat capW = MIN(kDKInsDockMaxWidth, MAX(240.0, w - kDKInsDockHorizontalInset * 2.0));
    CGFloat safeBottom = self.safeAreaInsets.bottom;
    CGFloat capY = (h > kDKInsDockHeight + safeBottom + 4.0)
        ? (h - safeBottom - kDKInsDockHeight - 4.0)
        : MAX(0.0, (h - kDKInsDockHeight) * 0.5 - (safeBottom > 0.0 ? 8.0 : 0.0));
    return CGRectMake((w - capW) * 0.5, capY, capW, kDKInsDockHeight);
}

- (CGRect)pillFrameForTab:(DKInsBottomTab)tab inCapsuleSize:(CGSize)capSize {
    CGFloat innerW = MAX(1.0, capSize.width - kDKInsDockPillInset * 2.0);
    CGFloat slotW = innerW / 5.0;
    CGFloat pillH = MAX(1.0, capSize.height - kDKInsDockPillInset * 2.0);
    NSInteger idx = MAX(0, MIN(4, (NSInteger)tab));
    return CGRectMake(kDKInsDockPillInset + slotW * idx, kDKInsDockPillInset, slotW, pillH);
}

- (CGRect)capsuleFrameInSelf {
    if (_siriaiMode && _dockFrame.progress > 0.65 && !CGRectIsEmpty(_siriaiLineLayer.frame)) {
        return _siriaiLineLayer.frame;
    }
    return _capsuleContainer.frame;
}

- (BOOL)readPresentedCapsuleWidth:(CGFloat *)widthOut center:(CGPoint *)centerOut {
    CALayer *pres = _capsuleContainer.layer.presentationLayer ?: _capsuleContainer.layer;
    if (!pres) return NO;
    CGFloat sx = hypot(pres.transform.m11, pres.transform.m12);
    if (sx <= 1e-4) sx = 1.0;
    if (widthOut) *widthOut = CGRectGetWidth(pres.bounds) * sx;
    if (centerOut) {
        *centerOut = CGPointMake(pres.position.x + pres.transform.m41,
                                 pres.position.y + pres.transform.m42);
    }
    return YES;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect rest = [self restCapsuleFrame];
    if (CGRectIsEmpty(rest)) return;

    _capsuleContainer.bounds = CGRectMake(0.0, 0.0, rest.size.width, rest.size.height);
    _capsuleContainer.center = CGPointMake(CGRectGetMidX(rest), CGRectGetMidY(rest));
    _capsuleContainer.layer.cornerRadius = rest.size.height * 0.5;

    _glassView.frame = _capsuleContainer.bounds;
    [self updateRimArcPathsIfNeededForBounds:_glassView.bounds];
    if (!_usesLiquidGlass) {
        _glassView.layer.cornerRadius = rest.size.height * 0.5;
        _glassView.layer.masksToBounds = YES;
        _fallbackTintOverlay.frame = _capsuleContainer.bounds;
        _topSheenLayer.frame = CGRectMake(0.0, 0.0, rest.size.width, 16.0);
    }

    CGRect pill = [self pillFrameForTab:_selectedTab inCapsuleSize:rest.size];
    _selectionPill.frame = pill;
    _selectionPill.layer.cornerRadius = pill.size.height * 0.5;

    // 实际按钮点击热区始终锚定在胶囊稳定布局网格内，绝不随视觉滞后漂移。
    CGFloat innerW = rest.size.width - kDKInsDockPillInset * 2.0;
    CGFloat slotW = innerW / 5.0;
    for (NSInteger i = 0; i < (NSInteger)_buttons.count; i++) {
        _buttons[i].frame = CGRectMake(kDKInsDockPillInset + slotW * i, 0.0, slotW, rest.size.height);
    }

    [self layoutDirectBadge];
    [self applyCurrentDockPose];
}

- (void)layoutDirectBadge {
    if (!_badgeValue) {
        _directBadgeLabel.hidden = YES;
        return;
    }
    _directBadgeLabel.hidden = NO;
    CGRect directFrame = _buttons[DKInsBottomTabDirect].frame;
    if (_badgeValue.length == 0) {
        CGFloat dot = 8.0;
        _directBadgeLabel.text = @"";
        _directBadgeLabel.frame = CGRectMake(CGRectGetMidX(directFrame) + 7.0,
                                             CGRectGetMidY(directFrame) - 14.0, dot, dot);
        _directBadgeLabel.layer.cornerRadius = dot * 0.5;
    } else {
        _directBadgeLabel.text = _badgeValue;
        CGSize sz = [_directBadgeLabel sizeThatFits:CGSizeMake(40.0, 17.0)];
        CGFloat bh = 17.0;
        CGFloat bw = MAX(bh, ceil(sz.width) + 8.0);
        _directBadgeLabel.frame = CGRectMake(CGRectGetMidX(directFrame) + 5.0,
                                             CGRectGetMidY(directFrame) - 16.0, bw, bh);
        _directBadgeLabel.layer.cornerRadius = bh * 0.5;
    }
}

- (void)setSelectedTab:(DKInsBottomTab)selectedTab animated:(BOOL)animated {
    if (selectedTab < DKInsBottomTabHome || selectedTab > DKInsBottomTabProfile) return;
    BOOL changed = (_selectedTab != selectedTab);
    _selectedTab = selectedTab;
    [self refreshButtonImages];
    if (!changed) return;

    CGRect targetPill = [self pillFrameForTab:selectedTab inCapsuleSize:_capsuleContainer.bounds.size];
    if (animated && !UIAccessibilityIsReduceMotionEnabled() && !CGRectIsEmpty(targetPill)) {
        [UIView animateWithDuration:0.32 delay:0.0 usingSpringWithDamping:0.82 initialSpringVelocity:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self->_selectionPill.frame = targetPill;
            self->_selectionPill.layer.cornerRadius = targetPill.size.height * 0.5;
        } completion:nil];
    } else if (!CGRectIsEmpty(targetPill)) {
        _selectionPill.frame = targetPill;
        _selectionPill.layer.cornerRadius = targetPill.size.height * 0.5;
    }
}

- (void)setDirectBadgeValue:(NSString *)badgeValue {
    if (_badgeValue == badgeValue || [_badgeValue isEqualToString:badgeValue]) return;
    _badgeValue = [badgeValue copy];
    [self layoutDirectBadge];
}

- (void)applyCollapseProgress:(CGFloat)progress siriai:(BOOL)siriai shellY:(CGFloat)shellY {
    DKDockFrame f = {0};
    f.progress = fmax(-0.08, fmin(1.08, (double)progress));
    f.shellY = (double)shellY;
    f.stretchX = 1.0;
    f.originX = f.originY = f.highlightX = 0.5;
    [self applyDockFrame:f siriai:siriai hideLine:NO];
}

- (void)applyDockFrame:(DKDockFrame)frame siriai:(BOOL)siriai hideLine:(BOOL)hideLine {
    _dockFrame = frame;
    _siriaiMode = siriai;
    _hideSiriaiLine = hideLine;
    [self applyCurrentDockPose];
}

- (void)applyCurrentDockPose {
    CGRect rest = [self restCapsuleFrame];
    if (CGRectIsEmpty(rest)) return;

    DKDockFrame f = _dockFrame;
    double rawP = fmax(-0.08, fmin(1.08, f.progress));
    double p = fmax(0.0, fmin(1.0, rawP));
    double overtravel = rawP - p; // 保留端点柔和回弹超调，绝不生硬裁切！

    BOOL atRest = (fabs(rawP) <= 0.0004 && fabs(f.shellY) < 0.03 && fabs(f.shellX) < 0.03
                   && fabs(f.strain) < 0.003 && fabs(f.strainX) < 0.003
                   && fabs(f.iconLagX) < 0.03 && fabs(f.iconLagY) < 0.03
                   && fabs(f.pillLagX) < 0.03 && fabs(f.pillLagY) < 0.03
                   && f.highlight < 0.003);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    if (atRest) {
        _capsuleContainer.transform = CGAffineTransformIdentity;
        _capsuleContainer.alpha = 1.0;
        _capsuleContainer.userInteractionEnabled = YES;
        _glassView.layer.sublayerTransform = CATransform3DIdentity;
        _selectionPill.layer.sublayerTransform = CATransform3DIdentity;
        for (UIButton *btn in _buttons) {
            btn.imageView.layer.sublayerTransform = CATransform3DIdentity;
        }
        _topRimLayer.opacity = 0.0f;
        _topRimLayer.hidden = YES;
        _bottomRimLayer.opacity = 0.0f;
        _bottomRimLayer.hidden = YES;
        _siriaiLineLayer.opacity = 0.0f;
        [CATransaction commit];
        return;
    }

    // 1. 外层胶囊双轴位置与液态宏观/微弹性形变（严格消费同一帧 DKDockFrame，复用液态 TikTok/SiriAI C2 几何曲线）
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    CGFloat bottomLimit = MAX(rest.size.height + 10.0, CGRectGetHeight(self.bounds) - CGRectGetMinY(rest));
    CGFloat glassAlpha = 1.0;
    CGFloat sx = 1.0, sy = 1.0, dx = 0.0, dy = 0.0;
    CGFloat iconScaleBreath = 1.0;
    double extraRimOpacity = 0.0;
    if (_siriaiMode) {
        DKSiriaiLiquidGeometry sShape = DKSiriaiLiquidShape(
            rest.size.width, rest.size.height, 0.0, 0.0, bottomLimit,
            p, 1.0, f.directionBlend, reduceMotion ? 0.0 : f.strain);
        DKSiriaiLiquidApplyRebound(&sShape, reduceMotion ? 0.0 : overtravel, rest.size.width, 0.0, bottomLimit);
        sx = (CGFloat)fmax(0.22, sShape.width / MAX(1.0, rest.size.width));
        sy = (CGFloat)fmax(0.08, sShape.height / MAX(1.0, rest.size.height));
        CGFloat lateralWeight = (CGFloat)fmax(0.0, 1.0 - p * 0.85);
        CGFloat glassFrac = (CGFloat)fmax(0.0, fmin(1.0, (sShape.height - 4.0) / 16.0));
        dx = (CGFloat)(f.shellX * lateralWeight);
        dy = (CGFloat)((sShape.centerY - rest.size.height * 0.5) + f.shellY * glassFrac);
        glassAlpha = (CGFloat)fmax(0.0, fmin(1.0, sShape.glassAlpha));
        _capsuleContainer.alpha = glassAlpha;
        _capsuleContainer.userInteractionEnabled = (p < 0.55);

        CGFloat lineW = (CGFloat)fmax(88.0, sShape.width);
        CGFloat lineH = (CGFloat)fmax(3.0, fmin(4.5, sShape.height));
        _siriaiLineLayer.bounds = CGRectMake(0.0, 0.0, lineW, lineH);
        _siriaiLineLayer.position = CGPointMake(CGRectGetMidX(rest) + dx * 0.35,
                                                CGRectGetMinY(rest) + (CGFloat)sShape.centerY);
        _siriaiLineLayer.cornerRadius = lineH * 0.5;
        float lineOp = _hideSiriaiLine ? 0.0f : (float)fmax(0.0, fmin(1.0, (p - 0.55) / 0.45));
        _siriaiLineLayer.opacity = lineOp;
    } else {
        // INS / TikTok 原位液态 Q 弹几何：保持原位锚定（仅柔和下沉 2.4pt，绝不突兀下坠 11pt 与微上提打架），
        // 完整引入果冻高度脉动、体积守恒挤压拉伸与方向展开呼吸感。
        double liveTension = reduceMotion ? 0.0
            : DKDockLimit(f.velocity * 0.14 + f.strain * 0.45, -1.0, 1.0);
        double liveMicro = reduceMotion ? 0.0 : DKDockLimit(f.strain * 0.85, -1.0, 1.0);
        DKTikTokLiquidOptics optics = {0};
        DKTikTokDockGeometry shape = DKTikTokDockShapeLiquid(
            rest.size.width, rest.size.height, rest.size.width * 0.81, 0.0, 0.0, 1.0, bottomLimit,
            rawP, liveTension, 0.0, f.directionBlend,
            _lightAppearance ? 1 : 0, reduceMotion ? 1 : 0, &optics);
        sx = (CGFloat)fmax(0.70, shape.scaleX);
        sy = (CGFloat)fmax(0.68, shape.scaleY);
        extraRimOpacity = optics.rimOpacity;
        if (!reduceMotion && fabs(liveMicro) > 1e-4) {
            DKTikTokLiquidOptics microOpt = DKTikTokEvaluateLiquidOptics(
                liveMicro, p, f.directionBlend, 1.0, _lightAppearance ? 1 : 0, 0);
            sx *= (CGFloat)microOpt.scaleX;
            sy *= (CGFloat)microOpt.scaleY;
            iconScaleBreath = (CGFloat)microOpt.iconScaleDelta;
            extraRimOpacity = fmax(extraRimOpacity, microOpt.rimOpacity);
        }
        dx = (CGFloat)f.shellX;
        dy = (CGFloat)((shape.capsuleCenterY - rest.size.height * 0.5) + f.shellY);
        glassAlpha = (CGFloat)(1.0 - 0.08 * p);
        _capsuleContainer.alpha = glassAlpha;
        _capsuleContainer.userInteractionEnabled = YES;
        _siriaiLineLayer.opacity = 0.0f;
    }

    CGAffineTransform xform = CGAffineTransformMakeTranslation(dx, dy);
    if (fabs(f.tiltAngle) > 1e-4 && p < 0.45) {
        xform = CGAffineTransformRotate(xform, (CGFloat)(f.tiltAngle * (1.0 - p)));
    }
    xform = CGAffineTransformScale(xform, sx, sy);
    _capsuleContainer.transform = xform;

    // 2. 液态玻璃折射与 2D 弹性变形（外层容器 + 折射层同帧统一投影）
    CGFloat visH = rest.size.height * sy;
    DKDockGlassWarp warp = DKDockGlassProject(f, rest.size.width, visH, MAX(0.05, sy));
    CATransform3D glass3D = CATransform3DIdentity;
    glass3D.m11 = (CGFloat)warp.scaleX;
    glass3D.m14 = (CGFloat)warp.perspectiveX;
    glass3D.m41 = (CGFloat)warp.offsetX;
    glass3D.m21 = (CGFloat)warp.shearX;
    glass3D.m22 = (CGFloat)warp.scaleY;
    glass3D.m12 = (CGFloat)warp.shearY;
    glass3D.m42 = (CGFloat)warp.offsetY;
    _glassView.layer.sublayerTransform = glass3D;

    // 3. 无遮罩动态边缘高光同步（随触点 highlightX 滑动，绝不断裂或延迟）
    CGFloat activity = (CGFloat)fmin(1.0, f.highlight) * glassAlpha;
    float baseRim = (float)fmax(activity * (_siriaiMode ? 0.26 : 0.42), extraRimOpacity * glassAlpha);
    float topSheen = (float)(0.70 + 0.27 * tanh(2.0 * f.strain));
    float topOp = baseRim * topSheen;
    float botOp = baseRim * (1.40f - topSheen);
    BOOL wantRim = (topOp > 0.002f || botOp > 0.002f) && glassAlpha > 0.05;
    if (wantRim) {
        CGFloat center = (CGFloat)(0.13 + 0.74 * f.highlightX);
        CGFloat span = (_siriaiMode ? 0.27 : 0.36) - 0.06 * activity;
        CGFloat start = MAX(0.0, center - span), end = MIN(1.0, center + span);
        _topRimLayer.strokeStart = start;
        _topRimLayer.strokeEnd = end;
        _bottomRimLayer.strokeStart = 1.0 - end;
        _bottomRimLayer.strokeEnd = 1.0 - start;
        _topRimLayer.hidden = (topOp <= 0.002f);
        _topRimLayer.opacity = topOp;
        _bottomRimLayer.hidden = (botOp <= 0.002f);
        _bottomRimLayer.opacity = botOp;
    } else {
        _topRimLayer.opacity = 0.0f;
        _topRimLayer.hidden = YES;
        _bottomRimLayer.opacity = 0.0f;
        _bottomRimLayer.hidden = YES;
    }

    // 4. 选中胶囊与容器同帧物理滞后同步
    CGFloat pillX = (CGFloat)(f.pillLagX / MAX(0.25, sx));
    CGFloat pillY = (CGFloat)(f.pillLagY / MAX(0.25, sy));
    _selectionPill.layer.sublayerTransform = CATransform3DMakeTranslation(pillX, pillY, 0.0);

    // 5. 内部图标按距触点远近产生柔性双轴滞后与轻呼吸（仅作用于 imageView.layer，点击区域 btn.frame 丝毫不变！）
    NSUInteger btnCount = _buttons.count;
    for (NSUInteger i = 0; i < btnCount; i++) {
        UIButton *btn = _buttons[i];
        double slot01 = (btnCount > 1) ? ((double)i / (double)(btnCount - 1)) : 0.5;
        double distWeight = 1.0 - 0.45 * fabs(slot01 - f.originX);
        CGFloat ix = (CGFloat)(f.iconLagX * distWeight / MAX(0.25, sx));
        CGFloat iy = (CGFloat)(f.iconLagY * distWeight / MAX(0.25, sy));
        CATransform3D iconT = CATransform3DMakeTranslation(ix, iy, 0.0);
        if (fabs(iconScaleBreath - 1.0) > 0.0005) {
            iconT = CATransform3DScale(iconT, iconScaleBreath, iconScaleBreath, 1.0);
        }
        btn.imageView.layer.sublayerTransform = iconT;
    }

    [CATransaction commit];
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.isHidden || self.alpha < 0.01) return nil;
    // SiriAI 短线态下允许点击短线直接展开 Dock
    if (_siriaiMode && _dockFrame.progress > 0.55) {
        CGRect hitRect = CGRectInset(_siriaiLineLayer.frame, -28.0, -18.0);
        if (CGRectContainsPoint(hitRect, point)) {
            return self;
        }
        return nil;
    }
    CGPoint inCap = [self convertPoint:point toView:_capsuleContainer];
    if (CGRectContainsPoint(CGRectInset(_capsuleContainer.bounds, -6.0, -6.0), inCap)) {
        UIView *hit = [_capsuleContainer hitTest:inCap withEvent:event];
        return hit ?: _capsuleContainer;
    }
    return nil;
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    if (_siriaiMode && _dockFrame.progress > 0.55) {
        DKInstagramDockSetCompact(NO, YES);
    }
}

#pragma mark - 按钮按压反馈与触发

- (void)handleTabDown:(UIButton *)btn {
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    [UIView animateWithDuration:0.09 animations:^{
        btn.transform = CGAffineTransformMakeScale(0.86, 0.86);
    }];
}

- (void)handleTabUp:(UIButton *)btn {
    [UIView animateWithDuration:0.24 delay:0.0 usingSpringWithDamping:0.72 initialSpringVelocity:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        btn.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)handleTabTap:(UIButton *)btn {
    DKInsBottomTab tab = (DKInsBottomTab)btn.tag;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    // Search 为上下文搜索路由（push 原生搜索页），不改变底栏当前选中胶囊；其余 4 项立即平滑过渡。
    if (tab != DKInsBottomTabSearch) {
        [self setSelectedTab:tab animated:YES];
    }
    if (self.onSelectTab) self.onSelectTab(tab);
}

@end
