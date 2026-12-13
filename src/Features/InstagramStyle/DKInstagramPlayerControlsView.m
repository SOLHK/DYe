//
//  DKInstagramPlayerControlsView.m
//  DYKiller / Dye
//
//  Instagram Reels 中央半透明玻璃播放按钮 + 独立圆形静音按钮实现。
//

#import "DKInstagramPlayerControlsView.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKUtils.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>

static const CGFloat kDKInsPlayButtonDiameter = 66.0;
static const CGFloat kDKInsMuteButtonDiameter = 40.0;
static const CGFloat kDKInsPlayMuteGap = 14.0;

@interface DKInsGlassCircleControl : UIControl
@property (nonatomic, strong, readonly) UIVisualEffectView *blurView;
@property (nonatomic, strong, readonly) CALayer *rimLayer;
@property (nonatomic, assign, readonly) BOOL usesLiquidGlass;
- (void)syncGlassAppearance;
@end

@implementation DKInsGlassCircleControl {
    NSInteger _appliedDarkState; // -1 未初始化, 0 浅色无底色, 1 深色暗底
}

- (instancetype)initWithDiameter:(CGFloat)diameter {
    if ((self = [super initWithFrame:CGRectMake(0.0, 0.0, diameter, diameter)])) {
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;
        self.exclusiveTouch = YES;
        _appliedDarkState = -1;

        if (@available(iOS 26.0, *)) {
            _usesLiquidGlass = (NSClassFromString(@"UIGlassEffect") != nil);
        } else {
            _usesLiquidGlass = NO;
        }

        _blurView = [[UIVisualEffectView alloc] initWithEffect:nil];
        _blurView.userInteractionEnabled = NO;
        if (@available(iOS 26.0, *)) {
            if (_usesLiquidGlass) {
                _blurView.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
            }
        }
        if (!_usesLiquidGlass) {
            _blurView.layer.masksToBounds = YES;
        }
        [self addSubview:_blurView];

        // 细微边缘描边：采用纯 stroked CAShapeLayer（绝不写父层 shadowOpacity 破坏 UIGlassEffect）
        CAShapeLayer *rim = [CAShapeLayer layer];
        rim.fillColor = UIColor.clearColor.CGColor;
        rim.strokeColor = [UIColor colorWithWhite:1.0 alpha:_usesLiquidGlass ? 0.28 : 0.30].CGColor;
        rim.lineWidth = 0.75;
        [self.layer addSublayer:rim];
        _rimLayer = rim;

        [self syncGlassAppearance];

        [self addTarget:self action:@selector(handlePressDown)
      forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
        [self addTarget:self action:@selector(handlePressUp)
      forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    }
    return self;
}

- (void)syncGlassAppearance {
    BOOL dark = (DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark);
    NSInteger wantState = dark ? 1 : 0;
    if (_appliedDarkState == wantState && _blurView.effect != nil) return;
    _appliedDarkState = wantState;

    UIUserInterfaceStyle style = dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
    [UIView performWithoutAnimation:^{
        if (@available(iOS 26.0, *)) {
            if (self->_usesLiquidGlass) {
                UIGlassEffect *glass = [UIGlassEffect effectWithStyle:UIGlassEffectStyleClear];
                // 浅色模式严格使用无底色通透液态玻璃（tintColor = nil），深色模式使用暗色玻璃染色
                glass.tintColor = dark ? DKGlassTintForStyle(UIUserInterfaceStyleDark) : nil;
                glass.interactive = YES;
                self->_blurView.overrideUserInterfaceStyle = style;
                self->_blurView.effect = glass;
            }
        }
        if (!self->_usesLiquidGlass) {
            self->_blurView.overrideUserInterfaceStyle = style;
            self->_blurView.effect = [UIBlurEffect effectWithStyle:dark
                ? UIBlurEffectStyleSystemUltraThinMaterialDark
                : UIBlurEffectStyleSystemUltraThinMaterialLight];
            self->_blurView.backgroundColor = dark
                ? [UIColor colorWithWhite:0.06 alpha:0.24]
                : UIColor.clearColor;
        }
        ((CAShapeLayer *)self->_rimLayer).strokeColor =
            [UIColor colorWithWhite:1.0 alpha:(dark ? 0.24 : 0.34)].CGColor;
    }];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) [self syncGlassAppearance];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self syncGlassAppearance];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    _blurView.frame = b;
    if (!_usesLiquidGlass) {
        _blurView.layer.cornerRadius = MIN(CGRectGetWidth(b), CGRectGetHeight(b)) * 0.5;
    }
    _rimLayer.frame = b;
    CGRect inset = CGRectInset(b, 0.375, 0.375);
    ((CAShapeLayer *)_rimLayer).path = [UIBezierPath bezierPathWithOvalInRect:inset].CGPath;
}

- (void)handlePressDown {
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    [UIView animateWithDuration:0.12 delay:0.0 usingSpringWithDamping:0.78 initialSpringVelocity:0.2
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.transform = CGAffineTransformMakeScale(1.12, 1.12);
    } completion:nil];
}

- (void)handlePressUp {
    if (UIAccessibilityIsReduceMotionEnabled()) {
        self.transform = CGAffineTransformIdentity;
        return;
    }
    [UIView animateWithDuration:0.32 delay:0.0 usingSpringWithDamping:0.64 initialSpringVelocity:0.4
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.transform = CGAffineTransformIdentity;
    } completion:nil];
}

@end

@implementation DKInstagramPlayerControlsView {
    DKInsGlassCircleControl *_playControl;
    DKInsGlassCircleControl *_muteControl;
    CAShapeLayer *_playTriangleLayer;
    CAShapeLayer *_speakerBodyLayer;
    CAShapeLayer *_speakerWaveLayer;
    CAShapeLayer *_speakerSlashLayer;
    CGRect _videoRect;
    BOOL _hasVideoRect;
    BOOL _showingPlay;
    BOOL _showingMute;
    BOOL _muted;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;
        self.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;

        // 1. 中央独立圆形半透明玻璃播放按钮
        _playControl = [[DKInsGlassCircleControl alloc] initWithDiameter:kDKInsPlayButtonDiameter];
        _playControl.accessibilityLabel = @"播放";
        _playControl.alpha = 0.0;
        _playControl.hidden = YES;
        [_playControl addTarget:self action:@selector(handlePlayTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_playControl];

        _playTriangleLayer = [CAShapeLayer layer];
        _playTriangleLayer.fillColor = UIColor.whiteColor.CGColor;
        _playTriangleLayer.strokeColor = UIColor.whiteColor.CGColor;
        _playTriangleLayer.lineWidth = 2.4;
        _playTriangleLayer.lineJoin = kCALineJoinRound;
        _playTriangleLayer.shadowColor = UIColor.blackColor.CGColor;
        _playTriangleLayer.shadowOffset = CGSizeMake(0.0, 1.0);
        _playTriangleLayer.shadowRadius = 2.2;
        _playTriangleLayer.shadowOpacity = 0.28f;
        [_playControl.layer addSublayer:_playTriangleLayer];

        // 2. 上方较小圆形独立静音按钮
        _muteControl = [[DKInsGlassCircleControl alloc] initWithDiameter:kDKInsMuteButtonDiameter];
        _muteControl.accessibilityLabel = @"静音切换";
        _muteControl.alpha = 0.0;
        _muteControl.hidden = YES;
        [_muteControl addTarget:self action:@selector(handleMuteTap) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_muteControl];

        _speakerBodyLayer = [CAShapeLayer layer];
        _speakerBodyLayer.fillColor = UIColor.whiteColor.CGColor;
        _speakerBodyLayer.strokeColor = UIColor.whiteColor.CGColor;
        _speakerBodyLayer.lineWidth = 1.2;
        _speakerBodyLayer.lineJoin = kCALineJoinRound;
        _speakerBodyLayer.shadowColor = UIColor.blackColor.CGColor;
        _speakerBodyLayer.shadowOffset = CGSizeMake(0.0, 1.0);
        _speakerBodyLayer.shadowRadius = 1.8;
        _speakerBodyLayer.shadowOpacity = 0.28f;
        [_muteControl.layer addSublayer:_speakerBodyLayer];

        _speakerWaveLayer = [CAShapeLayer layer];
        _speakerWaveLayer.fillColor = UIColor.clearColor.CGColor;
        _speakerWaveLayer.strokeColor = UIColor.whiteColor.CGColor;
        _speakerWaveLayer.lineWidth = 1.75;
        _speakerWaveLayer.lineCap = kCALineCapRound;
        [_muteControl.layer addSublayer:_speakerWaveLayer];

        _speakerSlashLayer = [CAShapeLayer layer];
        _speakerSlashLayer.fillColor = UIColor.clearColor.CGColor;
        _speakerSlashLayer.strokeColor = UIColor.whiteColor.CGColor;
        _speakerSlashLayer.lineWidth = 1.9;
        _speakerSlashLayer.lineCap = kCALineCapRound;
        _speakerSlashLayer.opacity = 0.0f;
        [_muteControl.layer addSublayer:_speakerSlashLayer];

        [self rebuildVectorPaths];
    }
    return self;
}

- (UIControl *)playButton { return _playControl; }
- (UIControl *)muteButton { return _muteControl; }
- (BOOL)showingPlayButton { return _showingPlay; }
- (BOOL)showingMuteButton { return _showingMute; }
- (BOOL)mutedState { return _muted; }

- (void)rebuildVectorPaths {
    // 居中白色实心圆角播放三角形（光学重心右移 +2.4pt，尺寸与 66pt 圆形比例协调）
    CGFloat ps = kDKInsPlayButtonDiameter;
    CGFloat pcx = ps * 0.5 + 2.4;
    CGFloat pcy = ps * 0.5;
    UIBezierPath *tri = [UIBezierPath bezierPath];
    [tri moveToPoint:CGPointMake(pcx - 9.2, pcy - 11.2)];
    [tri addLineToPoint:CGPointMake(pcx + 10.6, pcy)];
    [tri addLineToPoint:CGPointMake(pcx - 9.2, pcy + 11.2)];
    [tri closePath];
    _playTriangleLayer.frame = CGRectMake(0.0, 0.0, ps, ps);
    _playTriangleLayer.path = tri.CGPath;

    // 40pt 静音圆形内的扬声器图标（主体 + 声波弧 / 斜杠）
    CGFloat ms = kDKInsMuteButtonDiameter;
    CGFloat mcx = ms * 0.5;
    CGFloat mcy = ms * 0.5;

    UIBezierPath *body = [UIBezierPath bezierPath];
    [body moveToPoint:CGPointMake(mcx - 8.2, mcy - 3.2)];
    [body addLineToPoint:CGPointMake(mcx - 4.2, mcy - 3.2)];
    [body addLineToPoint:CGPointMake(mcx + 0.6, mcy - 7.4)];
    [body addLineToPoint:CGPointMake(mcx + 0.6, mcy + 7.4)];
    [body addLineToPoint:CGPointMake(mcx - 4.2, mcy + 3.2)];
    [body addLineToPoint:CGPointMake(mcx - 8.2, mcy + 3.2)];
    [body closePath];
    _speakerBodyLayer.frame = CGRectMake(0.0, 0.0, ms, ms);
    _speakerBodyLayer.path = body.CGPath;

    UIBezierPath *waves = [UIBezierPath bezierPath];
    [waves addArcWithCenter:CGPointMake(mcx + 1.4, mcy) radius:4.2
                 startAngle:-(CGFloat)(M_PI * 0.30) endAngle:(CGFloat)(M_PI * 0.30) clockwise:YES];
    [waves moveToPoint:CGPointMake(mcx + 1.4 + 7.4 * cos(-(CGFloat)(M_PI * 0.32)),
                                   mcy + 7.4 * sin(-(CGFloat)(M_PI * 0.32)))];
    [waves addArcWithCenter:CGPointMake(mcx + 1.4, mcy) radius:7.4
                 startAngle:-(CGFloat)(M_PI * 0.32) endAngle:(CGFloat)(M_PI * 0.32) clockwise:YES];
    _speakerWaveLayer.frame = CGRectMake(0.0, 0.0, ms, ms);
    _speakerWaveLayer.path = waves.CGPath;

    // 静音斜杠（清晰可读，与扬声器居中交错）
    UIBezierPath *slash = [UIBezierPath bezierPath];
    [slash moveToPoint:CGPointMake(mcx - 7.8, mcy - 7.8)];
    [slash addLineToPoint:CGPointMake(mcx + 8.0, mcy + 8.0)];
    _speakerSlashLayer.frame = CGRectMake(0.0, 0.0, ms, ms);
    _speakerSlashLayer.path = slash.CGPath;
}

- (void)setVideoPresentationRect:(CGRect)rect {
    if (CGRectIsEmpty(rect) || CGRectGetWidth(rect) < 40.0 || CGRectGetHeight(rect) < 40.0) {
        if (!_hasVideoRect) return;
        _hasVideoRect = NO;
        [self setNeedsLayout];
        return;
    }
    if (_hasVideoRect && CGRectEqualToRect(_videoRect, rect)) return;
    _videoRect = rect;
    _hasVideoRect = YES;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect area = _hasVideoRect ? _videoRect : self.bounds;
    if (CGRectIsEmpty(area)) return;

    CGFloat cx = CGRectGetMidX(area);
    CGFloat cy = CGRectGetMidY(area);
    _playControl.bounds = CGRectMake(0.0, 0.0, kDKInsPlayButtonDiameter, kDKInsPlayButtonDiameter);
    _playControl.center = CGPointMake(cx, cy);

    // 独立静音按钮位于中央播放按钮正上方（14pt 间距），保持足够独立触摸隔离。
    CGFloat muteY = cy - kDKInsPlayButtonDiameter * 0.5 - kDKInsPlayMuteGap - kDKInsMuteButtonDiameter * 0.5;
    CGFloat minSafeY = self.safeAreaInsets.top + 56.0 + kDKInsMuteButtonDiameter * 0.5;
    if (muteY < minSafeY) muteY = minSafeY;
    _muteControl.bounds = CGRectMake(0.0, 0.0, kDKInsMuteButtonDiameter, kDKInsMuteButtonDiameter);
    _muteControl.center = CGPointMake(cx, muteY);
}

- (void)updateSpeakerIconForMuted:(BOOL)muted animated:(BOOL)animated {
    _muted = muted;
    _muteControl.accessibilityLabel = muted ? @"取消静音" : @"静音";
    void (^apply)(void) = ^{
        self->_speakerWaveLayer.opacity = muted ? 0.0f : 1.0f;
        self->_speakerSlashLayer.opacity = muted ? 1.0f : 0.0f;
    };
    if (animated && !UIAccessibilityIsReduceMotionEnabled()) {
        [CATransaction begin];
        [CATransaction setAnimationDuration:0.18];
        apply();
        [CATransaction commit];
    } else {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        apply();
        [CATransaction commit];
    }
}

- (void)animateControl:(UIControl *)control visible:(BOOL)visible animated:(BOOL)animated {
    BOOL reduce = UIAccessibilityIsReduceMotionEnabled();
    if (!animated || reduce) {
        [control.layer removeAllAnimations];
        control.transform = CGAffineTransformIdentity;
        control.alpha = visible ? 1.0 : 0.0;
        control.hidden = !visible;
        control.userInteractionEnabled = visible;
        return;
    }

    if (visible) {
        if (control.isHidden || control.alpha < 0.05) {
            control.hidden = NO;
            control.alpha = 0.0;
            control.transform = CGAffineTransformMakeScale(0.90, 0.90);
        }
        control.userInteractionEnabled = YES;
        [UIView animateWithDuration:0.24 delay:0.0 usingSpringWithDamping:0.91 initialSpringVelocity:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            control.alpha = 1.0;
            control.transform = CGAffineTransformIdentity;
        } completion:nil];
    } else {
        control.userInteractionEnabled = NO;
        [UIView animateWithDuration:0.18 delay:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                         animations:^{
            control.alpha = 0.0;
            control.transform = CGAffineTransformMakeScale(0.92, 0.92);
        } completion:^(BOOL finished) {
            if (finished && control.alpha < 0.02) {
                control.hidden = YES;
                control.transform = CGAffineTransformIdentity;
            }
        }];
    }
}

- (void)applyShowPlay:(BOOL)showPlay
             showMute:(BOOL)showMute
                muted:(BOOL)muted
             animated:(BOOL)animated {
    BOOL playChanged = (_showingPlay != showPlay);
    BOOL muteVisChanged = (_showingMute != showMute);
    BOOL muteStateChanged = (_muted != muted);

    _showingPlay = showPlay;
    _showingMute = showMute;

    if (muteStateChanged || !animated) {
        [self updateSpeakerIconForMuted:muted animated:animated];
    }
    if (playChanged || !animated) {
        [self animateControl:_playControl visible:showPlay animated:animated];
    }
    if (muteVisChanged || !animated) {
        [self animateControl:_muteControl visible:showMute animated:animated];
    }
}

// 严格仅响应两个按钮自身的命中区域；其余一切屏幕区域穿透给原视频手势（双击点赞/单击暂停/滑动切视频/进度条）。
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    (void)event;
    if (self.isHidden || self.alpha < 0.01) return nil;
    if (_showingMute && !_muteControl.isHidden && _muteControl.userInteractionEnabled) {
        CGPoint p = [self convertPoint:point toView:_muteControl];
        if (CGRectContainsPoint(CGRectInset(_muteControl.bounds, -8.0, -8.0), p)) {
            return _muteControl;
        }
    }
    if (_showingPlay && !_playControl.isHidden && _playControl.userInteractionEnabled) {
        CGPoint p = [self convertPoint:point toView:_playControl];
        if (CGRectContainsPoint(CGRectInset(_playControl.bounds, -6.0, -6.0), p)) {
            return _playControl;
        }
    }
    return nil;
}

- (void)handlePlayTap {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    if (self.onTapPlay) self.onTapPlay();
}

- (void)handleMuteTap {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleSoft] impactOccurred];
    if (self.onTapMute) self.onTapMute();
}

- (void)refreshAppearance {
    [_playControl syncGlassAppearance];
    [_muteControl syncGlassAppearance];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) [self refreshAppearance];
}

@end
