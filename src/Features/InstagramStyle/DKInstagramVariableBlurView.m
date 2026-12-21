//
//  DKInstagramVariableBlurView.m
//  DYKiller / Dye
//
//  纯光学渐进高斯模糊：
//  - 优先采用 CAFilter("variableBlur") 注入 _UIVisualEffectBackdropView.layer.filters，
//    并开启 inputNormalizeEdges=YES 防止底边采黑，同时隐藏所有带灰白底色的 _UIVisualEffectSubview；
//  - 若当前系统缺少 CAFilter("variableBlur")，自动回退至 UIBlurEffect + 连续 C2 渐变遮罩，
//    确保全版本与模拟器下绝不崩溃且无硬边断层。
//

#import "DKInstagramVariableBlurView.h"

#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <math.h>

static NSCache<NSString *, UIImage *> *DKInsVariableBlurMaskCache(void) {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 24;
    });
    return cache;
}

/// 逐像素生成 1×128 连续 C2 五次平滑步进遮罩图（零一阶/二阶导数起点，肉眼完全看不到模糊边界）。
static UIImage *DKInsGenerateVariableBlurMaskImage(DKInstagramBlurDirection direction,
                                                   CGFloat rampSpan,
                                                   CGFloat curveExponent) {
    double span = fmax(0.20, fmin(1.00, (double)rampSpan));
    double expo = fmax(0.65, fmin(2.60, (double)curveExponent));
    NSString *key = [NSString stringWithFormat:@"%ld_%.3f_%.2f", (long)direction, span, expo];
    UIImage *cached = [DKInsVariableBlurMaskCache() objectForKey:key];
    if (cached) return cached;

    enum { kMaskW = 1, kMaskH = 128 };
    const size_t w = kMaskW;
    const size_t h = kMaskH;
    uint8_t pixels[kMaskH * 4];
    for (size_t row = 0; row < h; row++) {
        double t = (double)row / (double)(h - 1);
        double u = 0.0;
        if (direction == DKInstagramBlurDirectionBottomToTop) {
            // y=0 (top): 0.0 -> y=span: 1.0 -> y=1.0 (bottom): 1.0
            u = fmax(0.0, fmin(1.0, t / span));
        } else {
            // y=0 (top): 1.0 -> y=1-span: 1.0 -> y=1.0 (bottom): 0.0
            double hold = 1.0 - span;
            u = (t <= hold) ? 1.0 : fmax(0.0, fmin(1.0, (1.0 - t) / span));
        }
        // 五次 Hermite 曲线 6u^5 - 15u^4 + 10u^3（C2 连续：起点/终点一阶与二阶导数皆为 0）
        double s = u * u * u * (u * (u * 6.0 - 15.0) + 10.0);
        double a = (s > 0.0) ? pow(s, expo) : 0.0;
        uint8_t alphaByte = (uint8_t)lround(fmax(0.0, fmin(1.0, a)) * 255.0);
        // Premultiplied white alpha
        pixels[row * 4 + 0] = alphaByte;
        pixels[row * 4 + 1] = alphaByte;
        pixels[row * 4 + 2] = alphaByte;
        pixels[row * 4 + 3] = alphaByte;
    }

    UIImage *image = nil;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    if (cs) {
        CGBitmapInfo bi = (CGBitmapInfo)(kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        CGContextRef ctx = CGBitmapContextCreate(pixels, w, h, 8, w * 4, cs, bi);
        if (ctx) {
            CGImageRef cgImg = CGBitmapContextCreateImage(ctx);
            if (cgImg) {
                image = [UIImage imageWithCGImage:cgImg scale:1.0 orientation:UIImageOrientationUp];
                CGImageRelease(cgImg);
            }
            CGContextRelease(ctx);
        }
        CGColorSpaceRelease(cs);
    }
    if (image) {
        [DKInsVariableBlurMaskCache() setObject:image forKey:key];
    }
    return image;
}

static UIBlurEffect *DKInsCreateSystemVariableBlurEffect(CGFloat radius, UIImage *maskImage) {
    if (!maskImage) return nil;
    static SEL sSel = NULL;
    static BOOL sChecked = NO;
    static BOOL sSupported = NO;
    if (!sChecked) {
        sChecked = YES;
        sSel = NSSelectorFromString(@"effectWithVariableBlurRadius:imageMask:");
        if ([UIBlurEffect respondsToSelector:sSel]) {
            NSMethodSignature *sig = [UIBlurEffect methodSignatureForSelector:sSel];
            if (sig && sig.numberOfArguments == 4 && sig.methodReturnType[0] == '@') {
                char a2 = [sig getArgumentTypeAtIndex:2][0];
                char a3 = [sig getArgumentTypeAtIndex:3][0];
                if ((a2 == 'd' || a2 == 'f') && a3 == '@') sSupported = YES;
            }
        }
    }
    if (!sSupported) return nil;
    @try {
        UIBlurEffect *(*fn)(id, SEL, double, UIImage *) =
            (UIBlurEffect *(*)(id, SEL, double, UIImage *))objc_msgSend;
        id effect = fn(UIBlurEffect.class, sSel, (double)fmax(1.0, radius), maskImage);
        if ([effect isKindOfClass:UIBlurEffect.class]) return (UIBlurEffect *)effect;
    } @catch (__unused NSException *e) {}
    return nil;
}

static id DKInsCreateVariableBlurCAFilter(CGFloat radius, CGImageRef maskCGImage) {
    if (!maskCGImage) return nil;
    Class filterClass = NSClassFromString(@"CAFilter");
    SEL factorySel = NSSelectorFromString(@"filterWithType:");
    if (!filterClass || ![filterClass respondsToSelector:factorySel]) return nil;
    @try {
        id (*fn)(id, SEL, NSString *) = (id (*)(id, SEL, NSString *))objc_msgSend;
        id filter = fn(filterClass, factorySel, @"variableBlur");
        if (!filter) return nil;
        [filter setValue:@(fmax(1.0, (double)radius)) forKey:@"inputRadius"];
        [filter setValue:(__bridge id)maskCGImage forKey:@"inputMaskImage"];
        [filter setValue:@YES forKey:@"inputNormalizeEdges"];
        return filter;
    } @catch (__unused NSException *e) {
        return nil;
    }
}

@implementation DKInstagramVariableBlurView {
    UIVisualEffectView *_effectView;
    CAGradientLayer *_fallbackMaskLayer;
    CAGradientLayer *_tintLayer;
    BOOL _filterApplied;
    BOOL _usingCAFilter;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = YES;

        _blurRadius = 24.0;
        _direction = DKInstagramBlurDirectionBottomToTop;
        _rampSpan = 0.68;
        _curveExponent = 1.35;
        _tintMaxAlpha = 0.0;

        _effectView = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleRegular]];
        _effectView.userInteractionEnabled = NO;
        _effectView.backgroundColor = UIColor.clearColor;
        _effectView.frame = self.bounds;
        [self addSubview:_effectView];

        _tintLayer = [CAGradientLayer layer];
        _tintLayer.startPoint = CGPointMake(0.5, 0.0);
        _tintLayer.endPoint = CGPointMake(0.5, 1.0);
        _tintLayer.hidden = YES;
        [self.layer addSublayer:_tintLayer];
    }
    return self;
}

- (void)setBlurRadius:(CGFloat)blurRadius {
    CGFloat clamped = fmax(1.0, fmin(60.0, blurRadius));
    if (fabs(_blurRadius - clamped) < 0.25) return;
    _blurRadius = clamped;
    _filterApplied = NO;
    [self setNeedsLayout];
}

- (void)setDirection:(DKInstagramBlurDirection)direction {
    if (_direction == direction) return;
    _direction = direction;
    _filterApplied = NO;
    [self updateTintLayer];
    [self setNeedsLayout];
}

- (void)setRampSpan:(CGFloat)rampSpan {
    CGFloat clamped = fmax(0.20, fmin(1.00, rampSpan));
    if (fabs(_rampSpan - clamped) < 0.01) return;
    _rampSpan = clamped;
    _filterApplied = NO;
    [self updateTintLayer];
    [self setNeedsLayout];
}

- (void)setCurveExponent:(CGFloat)curveExponent {
    CGFloat clamped = fmax(0.65, fmin(2.60, curveExponent));
    if (fabs(_curveExponent - clamped) < 0.02) return;
    _curveExponent = clamped;
    _filterApplied = NO;
    [self setNeedsLayout];
}

- (void)setTintColorOverride:(UIColor *)tintColorOverride {
    _tintColorOverride = tintColorOverride;
    [self updateTintLayer];
}

- (void)setTintMaxAlpha:(CGFloat)tintMaxAlpha {
    _tintMaxAlpha = fmax(0.0, fmin(1.0, tintMaxAlpha));
    [self updateTintLayer];
}

- (void)refreshBlurFilter {
    _filterApplied = NO;
    [self applyVariableBlurIfPossible];
    [self updateTintLayer];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) {
        _filterApplied = NO;
        [self setNeedsLayout];
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    // 系统浅深色切换后 UIKit 会重置 _UIVisualEffectBackdropView 的 filters，必须重新注入。
    _filterApplied = NO;
    [self updateTintLayer];
    [self setNeedsLayout];
}

- (UIView *)findBackdropAndHideTintSubviews {
    UIView *backdropView = nil;
    for (UIView *sub in _effectView.subviews) {
        NSString *clsName = NSStringFromClass(sub.class);
        if ([clsName containsString:@"Backdrop"]) {
            backdropView = sub;
            sub.hidden = NO;
        } else {
            // 隐藏所有附带灰白/暗黑蒙层的 _UIVisualEffectSubview，保证纯光学零色偏模糊。
            sub.hidden = YES;
        }
    }
    return backdropView;
}

- (void)applyVariableBlurIfPossible {
    UIView *backdrop = [self findBackdropAndHideTintSubviews];
    if (!backdrop) return;

    UIImage *maskImage = DKInsGenerateVariableBlurMaskImage(_direction, _rampSpan, _curveExponent);
    id caFilter = maskImage.CGImage ? DKInsCreateVariableBlurCAFilter(_blurRadius, maskImage.CGImage) : nil;

    if (caFilter) {
        @try {
            backdrop.layer.filters = @[ caFilter ];
            if ([backdrop.layer respondsToSelector:NSSelectorFromString(@"setScale:")]) {
                @try { [backdrop.layer setValue:@(1.0) forKey:@"scale"]; } @catch (__unused NSException *e2) {}
            }
            if (_effectView.layer.mask != nil) _effectView.layer.mask = nil;
            _usingCAFilter = YES;
            _filterApplied = YES;
            return;
        } @catch (__unused NSException *e) {
        }
    }

    // 二级兜底：尝试系统私有 UIBlurEffect variableBlur（无色偏）
    UIBlurEffect *sysVarBlur = DKInsCreateSystemVariableBlurEffect(_blurRadius, maskImage);
    if (sysVarBlur) {
        _effectView.effect = sysVarBlur;
        [self findBackdropAndHideTintSubviews];
        if (_effectView.layer.mask != nil) _effectView.layer.mask = nil;
        _usingCAFilter = NO;
        _filterApplied = YES;
        return;
    }

    // 三级兜底：用 C2 渐变遮罩叠加标准高斯模糊（仍保证无色偏、无硬边）。
    _usingCAFilter = NO;
    if (!_fallbackMaskLayer) {
        _fallbackMaskLayer = [CAGradientLayer layer];
        _fallbackMaskLayer.startPoint = CGPointMake(0.5, 0.0);
        _fallbackMaskLayer.endPoint = CGPointMake(0.5, 1.0);
    }
    NSMutableArray *colors = [NSMutableArray arrayWithCapacity:9];
    NSMutableArray<NSNumber *> *locs = [NSMutableArray arrayWithCapacity:9];
    for (NSInteger i = 0; i <= 8; i++) {
        double t = (double)i / 8.0;
        double u = (_direction == DKInstagramBlurDirectionBottomToTop)
            ? fmax(0.0, fmin(1.0, t / fmax(0.20, (double)_rampSpan)))
            : (t <= (1.0 - _rampSpan) ? 1.0 : fmax(0.0, fmin(1.0, (1.0 - t) / fmax(0.20, (double)_rampSpan))));
        double s = u * u * u * (u * (u * 6.0 - 15.0) + 10.0);
        double a = (s > 0.0) ? pow(s, _curveExponent) : 0.0;
        // The standard material has a fixed radius. Cap its mix for a subtle sheet edge.
        if (_blurRadius < 2.) a *= _blurRadius / 24.;
        [colors addObject:(id)[UIColor colorWithWhite:1.0 alpha:(CGFloat)a].CGColor];
        [locs addObject:@(t)];
    }
    _fallbackMaskLayer.colors = colors;
    _fallbackMaskLayer.locations = locs;
    _fallbackMaskLayer.frame = _effectView.bounds;
    _effectView.layer.mask = _fallbackMaskLayer;
    _filterApplied = YES;
}

- (void)updateTintLayer {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!_tintColorOverride || _tintMaxAlpha <= 0.001) {
        _tintLayer.hidden = YES;
    } else {
        _tintLayer.hidden = NO;
        UIColor *resolved = [_tintColorOverride resolvedColorWithTraitCollection:self.traitCollection];
        NSMutableArray *colors = [NSMutableArray arrayWithCapacity:6];
        NSMutableArray<NSNumber *> *locs = [NSMutableArray arrayWithCapacity:6];
        for (NSInteger i = 0; i <= 5; i++) {
            double t = (double)i / 5.0;
            double u = (_direction == DKInstagramBlurDirectionBottomToTop) ? t : (1.0 - t);
            double s = u * u * (3.0 - 2.0 * u);
            [colors addObject:(id)[resolved colorWithAlphaComponent:(CGFloat)(_tintMaxAlpha * s)].CGColor];
            [locs addObject:@(t)];
        }
        _tintLayer.colors = colors;
        _tintLayer.locations = locs;
    }
    [CATransaction commit];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    if (CGRectGetWidth(b) <= 0.5 || CGRectGetHeight(b) <= 0.5) return;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!CGRectEqualToRect(_effectView.frame, b)) {
        _effectView.frame = b;
    }
    if (!CGRectEqualToRect(_tintLayer.frame, b)) {
        _tintLayer.frame = b;
    }
    if (_fallbackMaskLayer && !_usingCAFilter) {
        _fallbackMaskLayer.frame = _effectView.bounds;
    }
    [CATransaction commit];

    // 检查 backdrop filters 是否被 UIKit 清空（如前后台切换或 cell 复用），必要时自动补装。
    if (!_filterApplied) {
        [self applyVariableBlurIfPossible];
    } else if (_usingCAFilter) {
        UIView *backdrop = [self findBackdropAndHideTintSubviews];
        if (backdrop && backdrop.layer.filters.count == 0) {
            [self applyVariableBlurIfPossible];
        }
    }
}

@end
