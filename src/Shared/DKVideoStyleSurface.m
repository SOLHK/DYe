//
//  DKVideoStyleSurface.m
//  DYKiller / Dye
//
//  纯 CoreAnimation 实现视频同款「柔性粉雾」（#F5F2F6 哑光雾白）、「粉雾玻璃」（透明液态玻璃粉雾叠层）
//  与左上角樱粉微光选中胶囊（#EEB1C2 → #E7E5E8）。
//

#import "DKVideoStyleSurface.h"
#import "DKUtils.h"

#import <math.h>
#import <objc/runtime.h>

static char kDKVideoInkOrigTextColorKey;
static char kDKVideoInkOrigImageKey;
static char kDKVideoInkOrigTintKey;
static char kDKVideoInkAppliedKey;

UIColor *DKVideoMatteInkColor(BOOL emphasized) {
    return [UIColor colorWithRed:20.0 / 255.0
                           green:20.0 / 255.0
                            blue:22.0 / 255.0
                           alpha:(emphasized ? 1.0 : 0.60)];
}

UIColor *DKVideoPinkMistGlassTintColor(BOOL lightBackdrop) {
    // 严格同源视频底色系：#F5F2F6 珍珠雾白轻融一缕樱粉，作为 UIGlassEffectStyleClear 透明底染，保留真实液态玻璃折射。
    if (lightBackdrop) {
        return [UIColor colorWithRed:245.0 / 255.0
                               green:236.0 / 255.0
                                blue:242.0 / 255.0
                               alpha:0.24];
    }
    return [UIColor colorWithRed:245.0 / 255.0
                           green:236.0 / 255.0
                            blue:242.0 / 255.0
                           alpha:0.18];
}

UIColor *DKVideoPinkMistSelectedTintColor(BOOL lightBackdrop) {
    // 与视频选中胶囊 #EEB1C2 同色系的轻盈透明樱粉液态玻璃染色（用于粉雾玻璃默认选中块）。
    if (lightBackdrop) {
        return [UIColor colorWithRed:240.0 / 255.0
                               green:168.0 / 255.0
                                blue:190.0 / 255.0
                               alpha:0.24];
    }
    return [UIColor colorWithRed:244.0 / 255.0
                           green:162.0 / 255.0
                            blue:188.0 / 255.0
                           alpha:0.24];
}

#pragma mark - DKVideoMatteBackdropLayer（纯 CALayer 非液态/非模糊玻璃哑光柔雾底色 #F5F2F6）

@implementation DKVideoMatteBackdropLayer {
    CALayer *_fillLayer;
    CAShapeLayer *_borderLayer;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    [self dk_setupLayers];
    return self;
}

- (instancetype)initWithLayer:(id)layer {
    self = [super initWithLayer:layer];
    if (!self) return nil;
    return self;
}

- (void)dk_setupLayers {
    self.masksToBounds = NO;
    self.shadowColor = UIColor.blackColor.CGColor;
    self.shadowOpacity = 0.08f;
    self.shadowRadius = 7.0;
    self.shadowOffset = CGSizeMake(0.0, 2.0);

    _fillLayer = [CALayer layer];
    // 严格采样自视频顶栏底色 #F5F2F6 (RGB 245, 242, 246)
    _fillLayer.backgroundColor = [UIColor colorWithRed:245.0 / 255.0
                                                 green:242.0 / 255.0
                                                  blue:246.0 / 255.0
                                                 alpha:0.95].CGColor;
    _fillLayer.masksToBounds = YES;
    _fillLayer.cornerCurve = kCACornerCurveCircular;
    [self addSublayer:_fillLayer];

    _borderLayer = [CAShapeLayer layer];
    _borderLayer.fillColor = NULL;
    _borderLayer.strokeColor = [UIColor colorWithRed:216.0 / 255.0
                                               green:212.0 / 255.0
                                                blue:220.0 / 255.0
                                               alpha:0.85].CGColor;
    _borderLayer.lineWidth = 0.65;
    _borderLayer.contentsScale = UIScreen.mainScreen.scale;
    [self addSublayer:_borderLayer];
}

- (void)dk_syncGeometry {
    if (!_fillLayer || !_borderLayer) return;
    CGRect b = self.bounds;
    if (!isfinite(b.size.width) || !isfinite(b.size.height) || b.size.width <= 0.5 || b.size.height <= 0.5) return;
    CGFloat radius = MIN(b.size.width, b.size.height) * 0.5;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _fillLayer.frame = b;
    _fillLayer.cornerRadius = radius;
    CGRect inset = CGRectInset(b, 0.325, 0.325);
    CGFloat ir = MAX(0.0, MIN(inset.size.width, inset.size.height) * 0.5);
    _borderLayer.frame = b;
    _borderLayer.path = [UIBezierPath bezierPathWithRoundedRect:inset cornerRadius:ir].CGPath;
    self.shadowPath = [UIBezierPath bezierPathWithRoundedRect:b cornerRadius:radius].CGPath;
    [CATransaction commit];
}

- (void)setBounds:(CGRect)bounds {
    BOOL changed = !CGSizeEqualToSize(self.bounds.size, bounds.size);
    [super setBounds:bounds];
    if (changed) [self dk_syncGeometry];
}

- (void)setFrame:(CGRect)frame {
    BOOL changed = !CGSizeEqualToSize(self.frame.size, frame.size);
    [super setFrame:frame];
    if (changed) [self dk_syncGeometry];
}

- (void)layoutSublayers {
    [super layoutSublayers];
    [self dk_syncGeometry];
}

@end

#pragma mark - DKVideoPinkMistGlassLayer（纯 CALayer 粉雾玻璃透明叠层：视频同款樱粉微光 + 珍珠粉雾底色）

@implementation DKVideoPinkMistGlassLayer {
    CALayer *_clipLayer;
    CALayer *_baseMistLayer;
    CAGradientLayer *_pinkGlowLayer;
    CAGradientLayer *_topBevelLayer;
    CAGradientLayer *_rimGradientLayer;
    CAShapeLayer *_rimMaskLayer;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _lightBackdrop = NO;
    [self dk_setupLayers];
    [self dk_applyPalette];
    return self;
}

- (instancetype)initWithLayer:(id)layer {
    self = [super initWithLayer:layer];
    if (!self) return nil;
    if ([layer isKindOfClass:DKVideoPinkMistGlassLayer.class]) {
        _lightBackdrop = ((DKVideoPinkMistGlassLayer *)layer).lightBackdrop;
    }
    return self;
}

- (void)dk_setupLayers {
    self.masksToBounds = NO;

    _clipLayer = [CALayer layer];
    _clipLayer.masksToBounds = YES;
    _clipLayer.cornerCurve = kCACornerCurveCircular;
    [self addSublayer:_clipLayer];

    // 1. 透明珍珠粉雾基底（#F5F2F6 低不透明度薄纱，让底层 UIGlassEffect 真实折射穿透）
    _baseMistLayer = [CALayer layer];
    [_clipLayer addSublayer:_baseMistLayer];

    // 2. 视频同款左上角樱粉径向微光（5 段丝滑渐隐，贴合左上圆弧向右下珍珠雾自然消散）
    _pinkGlowLayer = [CAGradientLayer layer];
    _pinkGlowLayer.type = kCAGradientLayerRadial;
    _pinkGlowLayer.startPoint = CGPointMake(0.10, 0.12);
    _pinkGlowLayer.endPoint = CGPointMake(0.84, 0.96);
    _pinkGlowLayer.locations = @[ @0.0, @0.26, @0.58, @0.84, @1.0 ];
    [_clipLayer addSublayer:_pinkGlowLayer];

    // 3. 3D 液态玻璃立体对角反光带（左上极轻柔樱光 → 右下微弱珍珠折光回弹）
    _topBevelLayer = [CAGradientLayer layer];
    _topBevelLayer.startPoint = CGPointMake(0.0, 0.0);
    _topBevelLayer.endPoint = CGPointMake(1.0, 1.0);
    _topBevelLayer.locations = @[ @0.0, @0.45, @1.0 ];
    [_clipLayer addSublayer:_topBevelLayer];

    // 4. 外缘粉银玻璃折光细边（左上樱粉微光弧 → 中段收敛 → 右下珍珠银高光点）
    _rimGradientLayer = [CAGradientLayer layer];
    _rimGradientLayer.startPoint = CGPointMake(0.0, 0.0);
    _rimGradientLayer.endPoint = CGPointMake(1.0, 1.0);
    _rimGradientLayer.locations = @[ @0.0, @0.32, @0.68, @1.0 ];
    _rimMaskLayer = [CAShapeLayer layer];
    _rimMaskLayer.fillColor = NULL;
    _rimMaskLayer.strokeColor = UIColor.blackColor.CGColor;
    _rimMaskLayer.lineWidth = 0.75;
    _rimMaskLayer.contentsScale = UIScreen.mainScreen.scale;
    _rimGradientLayer.mask = _rimMaskLayer;
    [self addSublayer:_rimGradientLayer];
}

- (void)setLightBackdrop:(BOOL)lightBackdrop {
    if (_lightBackdrop == lightBackdrop) return;
    _lightBackdrop = lightBackdrop;
    [self dk_applyPalette];
}

- (void)dk_applyPalette {
    if (!_baseMistLayer || !_pinkGlowLayer) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (_lightBackdrop) {
        // 浅色背景上的透明粉雾玻璃：清晰呈现视频同款 #F5F2F6 珍珠雾底与 #EEB1C2 左上樱粉微光，同时透出底层液态折射
        _baseMistLayer.backgroundColor = [UIColor colorWithRed:245.0 / 255.0
                                                         green:242.0 / 255.0
                                                          blue:246.0 / 255.0
                                                         alpha:0.16].CGColor;
        _pinkGlowLayer.colors = @[
            (__bridge id)[UIColor colorWithRed:242.0 / 255.0 green:142.0 / 255.0 blue:168.0 / 255.0 alpha:0.44].CGColor,
            (__bridge id)[UIColor colorWithRed:241.0 / 255.0 green:166.0 / 255.0 blue:186.0 / 255.0 alpha:0.26].CGColor,
            (__bridge id)[UIColor colorWithRed:237.0 / 255.0 green:196.0 / 255.0 blue:207.0 / 255.0 alpha:0.10].CGColor,
            (__bridge id)[UIColor colorWithRed:240.0 / 255.0 green:228.0 / 255.0 blue:234.0 / 255.0 alpha:0.03].CGColor,
            (__bridge id)[UIColor colorWithRed:245.0 / 255.0 green:242.0 / 255.0 blue:246.0 / 255.0 alpha:0.00].CGColor,
        ];
        _topBevelLayer.colors = @[
            (__bridge id)[UIColor colorWithRed:255.0 / 255.0 green:232.0 / 255.0 blue:240.0 / 255.0 alpha:0.12].CGColor,
            (__bridge id)[UIColor colorWithRed:245.0 / 255.0 green:242.0 / 255.0 blue:246.0 / 255.0 alpha:0.00].CGColor,
            (__bridge id)[UIColor colorWithRed:248.0 / 255.0 green:246.0 / 255.0 blue:252.0 / 255.0 alpha:0.10].CGColor,
        ];
        _rimGradientLayer.colors = @[
            (__bridge id)[UIColor colorWithRed:228.0 / 255.0 green:158.0 / 255.0 blue:178.0 / 255.0 alpha:0.78].CGColor,
            (__bridge id)[UIColor colorWithRed:222.0 / 255.0 green:188.0 / 255.0 blue:200.0 / 255.0 alpha:0.46].CGColor,
            (__bridge id)[UIColor colorWithRed:210.0 / 255.0 green:208.0 / 255.0 blue:216.0 / 255.0 alpha:0.42].CGColor,
            (__bridge id)[UIColor colorWithRed:224.0 / 255.0 green:222.0 / 255.0 blue:230.0 / 255.0 alpha:0.58].CGColor,
        ];
    } else {
        // 深色视频画面上的透明粉雾玻璃：高通透液态玻璃折射叠加视频同款左上角樱粉柔光与淡淡珍珠粉雾
        _baseMistLayer.backgroundColor = [UIColor colorWithRed:242.0 / 255.0
                                                         green:238.0 / 255.0
                                                          blue:246.0 / 255.0
                                                         alpha:0.09].CGColor;
        _pinkGlowLayer.colors = @[
            (__bridge id)[UIColor colorWithRed:246.0 / 255.0 green:150.0 / 255.0 blue:178.0 / 255.0 alpha:0.40].CGColor,
            (__bridge id)[UIColor colorWithRed:242.0 / 255.0 green:170.0 / 255.0 blue:192.0 / 255.0 alpha:0.24].CGColor,
            (__bridge id)[UIColor colorWithRed:238.0 / 255.0 green:198.0 / 255.0 blue:212.0 / 255.0 alpha:0.10].CGColor,
            (__bridge id)[UIColor colorWithRed:238.0 / 255.0 green:226.0 / 255.0 blue:234.0 / 255.0 alpha:0.03].CGColor,
            (__bridge id)[UIColor colorWithRed:242.0 / 255.0 green:238.0 / 255.0 blue:246.0 / 255.0 alpha:0.00].CGColor,
        ];
        _topBevelLayer.colors = @[
            (__bridge id)[UIColor colorWithRed:255.0 / 255.0 green:226.0 / 255.0 blue:238.0 / 255.0 alpha:0.08].CGColor,
            (__bridge id)[UIColor colorWithRed:242.0 / 255.0 green:238.0 / 255.0 blue:246.0 / 255.0 alpha:0.00].CGColor,
            (__bridge id)[UIColor colorWithRed:240.0 / 255.0 green:238.0 / 255.0 blue:248.0 / 255.0 alpha:0.09].CGColor,
        ];
        _rimGradientLayer.colors = @[
            (__bridge id)[UIColor colorWithRed:252.0 / 255.0 green:184.0 / 255.0 blue:204.0 / 255.0 alpha:0.82].CGColor,
            (__bridge id)[UIColor colorWithRed:244.0 / 255.0 green:198.0 / 255.0 blue:214.0 / 255.0 alpha:0.40].CGColor,
            (__bridge id)[UIColor colorWithRed:236.0 / 255.0 green:234.0 / 255.0 blue:244.0 / 255.0 alpha:0.26].CGColor,
            (__bridge id)[UIColor colorWithRed:248.0 / 255.0 green:246.0 / 255.0 blue:252.0 / 255.0 alpha:0.48].CGColor,
        ];
    }
    [CATransaction commit];
}

- (void)dk_syncGeometry {
    if (!_clipLayer || !_rimMaskLayer) return;
    CGRect b = self.bounds;
    if (!isfinite(b.size.width) || !isfinite(b.size.height) || b.size.width <= 0.5 || b.size.height <= 0.5) return;
    CGFloat radius = MIN(b.size.width, b.size.height) * 0.5;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _clipLayer.frame = b;
    _clipLayer.cornerRadius = radius;
    _baseMistLayer.frame = b;
    _pinkGlowLayer.frame = b;
    _topBevelLayer.frame = b;
    _rimGradientLayer.frame = b;
    CGRect inset = CGRectInset(b, 0.375, 0.375);
    CGFloat ir = MAX(0.0, MIN(inset.size.width, inset.size.height) * 0.5);
    _rimMaskLayer.frame = b;
    _rimMaskLayer.path = [UIBezierPath bezierPathWithRoundedRect:inset cornerRadius:ir].CGPath;
    [CATransaction commit];
}

- (void)setBounds:(CGRect)bounds {
    BOOL changed = !CGSizeEqualToSize(self.bounds.size, bounds.size);
    [super setBounds:bounds];
    if (changed) [self dk_syncGeometry];
}

- (void)setFrame:(CGRect)frame {
    BOOL changed = !CGSizeEqualToSize(self.frame.size, frame.size);
    [super setFrame:frame];
    if (changed) [self dk_syncGeometry];
}

- (void)layoutSublayers {
    [super layoutSublayers];
    [self dk_syncGeometry];
}

@end

#pragma mark - DKVideoSelectedPillLayer（纯 CALayer 视频同款樱粉微光选中胶囊 #EEB1C2 → #E7E5E8）

@implementation DKVideoSelectedPillLayer {
    CALayer *_clipLayer;
    CALayer *_baseFillLayer;
    CAGradientLayer *_pinkGlowLayer;
    CAGradientLayer *_topBevelLayer;
    CAGradientLayer *_rimGradientLayer;
    CAShapeLayer *_rimMaskLayer;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _lightBackdrop = YES;
    [self dk_setupLayers];
    [self dk_applyPalette];
    return self;
}

- (instancetype)initWithLayer:(id)layer {
    self = [super initWithLayer:layer];
    if (!self) return nil;
    if ([layer isKindOfClass:DKVideoSelectedPillLayer.class]) {
        DKVideoSelectedPillLayer *other = (DKVideoSelectedPillLayer *)layer;
        _lightBackdrop = other.lightBackdrop;
        _translucentGlass = other.translucentGlass;
    }
    return self;
}

- (void)dk_setupLayers {
    self.masksToBounds = NO;

    _clipLayer = [CALayer layer];
    _clipLayer.masksToBounds = YES;
    _clipLayer.cornerCurve = kCACornerCurveCircular;
    [self addSublayer:_clipLayer];

    // 1. 柔和珍珠雾灰基础层
    _baseFillLayer = [CALayer layer];
    [_clipLayer addSublayer:_baseFillLayer];

    // 2. 标志性左上角樱粉径向微光（5 段丝滑渐隐，贴合左上圆弧向右下雾灰自然消散，无过曝白斑）
    _pinkGlowLayer = [CAGradientLayer layer];
    _pinkGlowLayer.type = kCAGradientLayerRadial;
    _pinkGlowLayer.startPoint = CGPointMake(0.10, 0.12);
    _pinkGlowLayer.endPoint = CGPointMake(0.84, 0.96);
    _pinkGlowLayer.locations = @[ @0.0, @0.26, @0.58, @0.84, @1.0 ];
    [_clipLayer addSublayer:_pinkGlowLayer];

    // 3. 立体光影层：深色玻璃为对角珍珠折光回弹，浅色/柔性粉雾为极柔顶部内收光影
    _topBevelLayer = [CAGradientLayer layer];
    [_clipLayer addSublayer:_topBevelLayer];

    // 4. 外缘细微粉银液态折光描边（左上樱粉微光弧 → 中段收敛 → 右下珍珠银高光点）
    _rimGradientLayer = [CAGradientLayer layer];
    _rimGradientLayer.startPoint = CGPointMake(0.0, 0.0);
    _rimGradientLayer.endPoint = CGPointMake(1.0, 1.0);
    _rimGradientLayer.locations = @[ @0.0, @0.32, @0.68, @1.0 ];
    _rimMaskLayer = [CAShapeLayer layer];
    _rimMaskLayer.fillColor = NULL;
    _rimMaskLayer.strokeColor = UIColor.blackColor.CGColor;
    _rimMaskLayer.lineWidth = 0.75;
    _rimMaskLayer.contentsScale = UIScreen.mainScreen.scale;
    _rimGradientLayer.mask = _rimMaskLayer;
    [self addSublayer:_rimGradientLayer];
}

- (void)setLightBackdrop:(BOOL)lightBackdrop {
    if (_lightBackdrop == lightBackdrop) return;
    _lightBackdrop = lightBackdrop;
    [self dk_applyPalette];
}

- (void)setTranslucentGlass:(BOOL)translucentGlass {
    if (_translucentGlass == translucentGlass) return;
    _translucentGlass = translucentGlass;
    [self dk_applyPalette];
}

- (void)dk_applyPalette {
    if (!_baseFillLayer || !_pinkGlowLayer) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (_lightBackdrop) {
        // 1:1 匹配视频浅底胶囊：#E8E7EB 基底 + 左上角叠加出精确 #EEB1C2 → #E7C5CE → #E7E6E9；
        // 叠在液态玻璃（粉雾玻璃/清透/模糊）上时适当放透基底，保留底层液态玻璃折射。
        CGFloat baseAlpha = _translucentGlass ? 0.44 : 0.94;
        CGFloat peakAlpha = _translucentGlass ? 0.56 : 0.62;
        CGFloat midAlpha  = _translucentGlass ? 0.34 : 0.38;
        CGFloat softAlpha = _translucentGlass ? 0.13 : 0.14;
        _baseFillLayer.backgroundColor = [UIColor colorWithRed:234.0 / 255.0
                                                         green:233.0 / 255.0
                                                          blue:238.0 / 255.0
                                                         alpha:baseAlpha].CGColor;
        _pinkGlowLayer.colors = @[
            (__bridge id)[UIColor colorWithRed:242.0 / 255.0 green:142.0 / 255.0 blue:168.0 / 255.0 alpha:peakAlpha].CGColor,
            (__bridge id)[UIColor colorWithRed:241.0 / 255.0 green:165.0 / 255.0 blue:185.0 / 255.0 alpha:midAlpha].CGColor,
            (__bridge id)[UIColor colorWithRed:237.0 / 255.0 green:196.0 / 255.0 blue:207.0 / 255.0 alpha:softAlpha].CGColor,
            (__bridge id)[UIColor colorWithRed:234.0 / 255.0 green:224.0 / 255.0 blue:230.0 / 255.0 alpha:0.04].CGColor,
            (__bridge id)[UIColor colorWithRed:234.0 / 255.0 green:233.0 / 255.0 blue:238.0 / 255.0 alpha:0.00].CGColor,
        ];
        _topBevelLayer.startPoint = CGPointMake(0.5, 0.0);
        _topBevelLayer.endPoint = CGPointMake(0.5, 0.24);
        _topBevelLayer.locations = @[ @0.0, @1.0 ];
        _topBevelLayer.colors = @[
            (__bridge id)[UIColor colorWithRed:178.0 / 255.0 green:138.0 / 255.0 blue:150.0 / 255.0 alpha:0.09].CGColor,
            (__bridge id)[UIColor colorWithRed:234.0 / 255.0 green:233.0 / 255.0 blue:238.0 / 255.0 alpha:0.00].CGColor,
        ];
        _rimGradientLayer.colors = @[
            (__bridge id)[UIColor colorWithRed:228.0 / 255.0 green:158.0 / 255.0 blue:178.0 / 255.0 alpha:0.82].CGColor,
            (__bridge id)[UIColor colorWithRed:222.0 / 255.0 green:186.0 / 255.0 blue:198.0 / 255.0 alpha:0.48].CGColor,
            (__bridge id)[UIColor colorWithRed:210.0 / 255.0 green:208.0 / 255.0 blue:216.0 / 255.0 alpha:0.44].CGColor,
            (__bridge id)[UIColor colorWithRed:224.0 / 255.0 green:222.0 / 255.0 blue:230.0 / 255.0 alpha:0.62].CGColor,
        ];
    } else {
        // 深色玻璃底上的同款樱粉微光胶囊（顶栏与底栏 1:1 共用）：
        // 去掉左上角白斑过曝，呈现清透樱粉晕染 → 右侧通透珍珠玻璃 + 3D 液态折光细边。
        _baseFillLayer.backgroundColor = [UIColor colorWithRed:240.0 / 255.0
                                                         green:236.0 / 255.0
                                                          blue:244.0 / 255.0
                                                         alpha:0.16].CGColor;
        _pinkGlowLayer.colors = @[
            (__bridge id)[UIColor colorWithRed:246.0 / 255.0 green:150.0 / 255.0 blue:178.0 / 255.0 alpha:0.56].CGColor,
            (__bridge id)[UIColor colorWithRed:242.0 / 255.0 green:168.0 / 255.0 blue:190.0 / 255.0 alpha:0.36].CGColor,
            (__bridge id)[UIColor colorWithRed:238.0 / 255.0 green:196.0 / 255.0 blue:210.0 / 255.0 alpha:0.15].CGColor,
            (__bridge id)[UIColor colorWithRed:236.0 / 255.0 green:224.0 / 255.0 blue:232.0 / 255.0 alpha:0.04].CGColor,
            (__bridge id)[UIColor colorWithRed:240.0 / 255.0 green:236.0 / 255.0 blue:244.0 / 255.0 alpha:0.00].CGColor,
        ];
        _topBevelLayer.startPoint = CGPointMake(0.0, 0.0);
        _topBevelLayer.endPoint = CGPointMake(1.0, 1.0);
        _topBevelLayer.locations = @[ @0.0, @0.45, @1.0 ];
        _topBevelLayer.colors = @[
            (__bridge id)[UIColor colorWithRed:255.0 / 255.0 green:224.0 / 255.0 blue:236.0 / 255.0 alpha:0.08].CGColor,
            (__bridge id)[UIColor colorWithRed:245.0 / 255.0 green:242.0 / 255.0 blue:248.0 / 255.0 alpha:0.00].CGColor,
            (__bridge id)[UIColor colorWithRed:238.0 / 255.0 green:236.0 / 255.0 blue:246.0 / 255.0 alpha:0.10].CGColor,
        ];
        _rimGradientLayer.colors = @[
            (__bridge id)[UIColor colorWithRed:252.0 / 255.0 green:184.0 / 255.0 blue:204.0 / 255.0 alpha:0.88].CGColor,
            (__bridge id)[UIColor colorWithRed:244.0 / 255.0 green:198.0 / 255.0 blue:214.0 / 255.0 alpha:0.42].CGColor,
            (__bridge id)[UIColor colorWithRed:236.0 / 255.0 green:234.0 / 255.0 blue:244.0 / 255.0 alpha:0.28].CGColor,
            (__bridge id)[UIColor colorWithRed:248.0 / 255.0 green:246.0 / 255.0 blue:252.0 / 255.0 alpha:0.52].CGColor,
        ];
    }
    [CATransaction commit];
}

- (void)dk_syncGeometry {
    if (!_clipLayer || !_rimMaskLayer) return;
    CGRect b = self.bounds;
    if (!isfinite(b.size.width) || !isfinite(b.size.height) || b.size.width <= 0.5 || b.size.height <= 0.5) return;
    CGFloat radius = MIN(b.size.width, b.size.height) * 0.5;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _clipLayer.frame = b;
    _clipLayer.cornerRadius = radius;
    _baseFillLayer.frame = b;
    _pinkGlowLayer.frame = b;
    _topBevelLayer.frame = b;
    _rimGradientLayer.frame = b;
    CGRect inset = CGRectInset(b, 0.375, 0.375);
    CGFloat ir = MAX(0.0, MIN(inset.size.width, inset.size.height) * 0.5);
    _rimMaskLayer.frame = b;
    _rimMaskLayer.path = [UIBezierPath bezierPathWithRoundedRect:inset cornerRadius:ir].CGPath;
    [CATransaction commit];
}

- (void)setBounds:(CGRect)bounds {
    BOOL changed = !CGSizeEqualToSize(self.bounds.size, bounds.size);
    [super setBounds:bounds];
    if (changed) [self dk_syncGeometry];
}

- (void)setFrame:(CGRect)frame {
    BOOL changed = !CGSizeEqualToSize(self.frame.size, frame.size);
    [super setFrame:frame];
    if (changed) [self dk_syncGeometry];
}

- (void)layoutSublayers {
    [super layoutSublayers];
    [self dk_syncGeometry];
}

@end

#pragma mark - UIView 封装（供普通视图与 UIVisualEffectView.contentView 使用）

@implementation DKVideoMatteBackdropView

+ (Class)layerClass {
    return DKVideoMatteBackdropLayer.class;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    self.backgroundColor = UIColor.clearColor;
    self.opaque = NO;
    self.clipsToBounds = NO;
    return self;
}

@end

@implementation DKVideoPinkMistGlassView

+ (Class)layerClass {
    return DKVideoPinkMistGlassLayer.class;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    self.backgroundColor = UIColor.clearColor;
    self.opaque = NO;
    self.clipsToBounds = NO;
    return self;
}

- (BOOL)lightBackdrop {
    return ((DKVideoPinkMistGlassLayer *)self.layer).lightBackdrop;
}

- (void)setLightBackdrop:(BOOL)lightBackdrop {
    ((DKVideoPinkMistGlassLayer *)self.layer).lightBackdrop = lightBackdrop;
}

@end

@implementation DKVideoSelectedPillView

+ (Class)layerClass {
    return DKVideoSelectedPillLayer.class;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    self.backgroundColor = UIColor.clearColor;
    self.opaque = NO;
    self.clipsToBounds = NO;
    return self;
}

- (BOOL)lightBackdrop {
    return ((DKVideoSelectedPillLayer *)self.layer).lightBackdrop;
}

- (void)setLightBackdrop:(BOOL)lightBackdrop {
    ((DKVideoSelectedPillLayer *)self.layer).lightBackdrop = lightBackdrop;
}

- (BOOL)translucentGlass {
    return ((DKVideoSelectedPillLayer *)self.layer).translucentGlass;
}

- (void)setTranslucentGlass:(BOOL)translucentGlass {
    ((DKVideoSelectedPillLayer *)self.layer).translucentGlass = translucentGlass;
}

@end

#pragma mark - 柔雾白底深色前景无损适配

static void DKVideoApplyInkToView(UIView *view, BOOL enabled, NSUInteger depth) {
    if (!view || depth > 8) return;
    if ([view isKindOfClass:DKVideoMatteBackdropView.class]
        || [view isKindOfClass:DKVideoPinkMistGlassView.class]
        || [view isKindOfClass:DKVideoSelectedPillView.class]
        || [view isKindOfClass:UIVisualEffectView.class]) return;

    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        BOOL applied = [objc_getAssociatedObject(label, &kDKVideoInkAppliedKey) boolValue];
        if (enabled) {
            if (!applied) {
                objc_setAssociatedObject(label, &kDKVideoInkOrigTextColorKey, label.textColor ?: NSNull.null,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(label, &kDKVideoInkAppliedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            UIColor *ink = DKVideoMatteInkColor(YES);
            if (![label.textColor isEqual:ink]) label.textColor = ink;
        } else if (applied) {
            id orig = objc_getAssociatedObject(label, &kDKVideoInkOrigTextColorKey);
            if ([orig isKindOfClass:UIColor.class]) label.textColor = orig;
            objc_setAssociatedObject(label, &kDKVideoInkOrigTextColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(label, &kDKVideoInkAppliedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if ([view isKindOfClass:UIImageView.class]) {
        UIImageView *iv = (UIImageView *)view;
        BOOL applied = [objc_getAssociatedObject(iv, &kDKVideoInkAppliedKey) boolValue];
        if (enabled) {
            if (!applied && iv.image) {
                objc_setAssociatedObject(iv, &kDKVideoInkOrigImageKey, iv.image, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(iv, &kDKVideoInkOrigTintKey, iv.tintColor ?: NSNull.null,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(iv, &kDKVideoInkAppliedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (iv.image && iv.image.renderingMode != UIImageRenderingModeAlwaysTemplate) {
                iv.image = [iv.image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
            }
            UIColor *ink = DKVideoMatteInkColor(YES);
            if (![iv.tintColor isEqual:ink]) iv.tintColor = ink;
        } else if (applied) {
            UIImage *origImg = objc_getAssociatedObject(iv, &kDKVideoInkOrigImageKey);
            id origTint = objc_getAssociatedObject(iv, &kDKVideoInkOrigTintKey);
            if (origImg) iv.image = origImg;
            iv.tintColor = [origTint isKindOfClass:UIColor.class] ? origTint : nil;
            objc_setAssociatedObject(iv, &kDKVideoInkOrigImageKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(iv, &kDKVideoInkOrigTintKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(iv, &kDKVideoInkAppliedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }

    for (UIView *sub in view.subviews) {
        DKVideoApplyInkToView(sub, enabled, depth + 1);
    }
}

void DKVideoStyleApplyDarkInk(UIView *root, BOOL enabled) {
    DKVideoApplyInkToView(root, enabled, 0);
}
