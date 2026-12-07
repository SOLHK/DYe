//
//  DKInstagramVideoLayout.xm
//  DYKiller / Dye
//
//  第三阶段：Instagram Reels 视频全屏、横屏模糊背景填充、实时 GPU 渐进底部模糊遮罩与暗景 HDR 亮度估算：
//   - 竖屏全屏模式：视频铺满至底部安全区；
//   - 底部模糊遮罩模式（不裁切视频）：保持视频原生未裁切比例，利用 QuartzCore CAPortalLayer 在 GPU 侧
//     120Hz 零拷贝实时镜像底栏上方视频边缘像素，并叠加原生渐进高斯模糊（variableBlur / 梯度 UIBlurEffect），
//     同时消除抖音原生 AWEGradientView 与暗角层在视频底边的断层切线，彻底复刻原生 Instagram Reels 的无缝底部模糊；
//   - 横屏 16:9 视频：开启底部模糊遮罩时保持原生 Instagram Reels 纯黑上下留白与高对比 HDR 白字；
//   - 自动估算当前视频封面平均亮度（O(1) 缓存），为顶栏/右侧栏/作者区提供暗景 HDR 曝光倍率。
//

#import "DKInstagramStyle.h"
#import "DKInstagramHDR.h"
#import "DKUtils.h"
#import "DKVideoFeedTable.h"
#import "DouyinHeaders.h"

#import <Accelerate/Accelerate.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>
#import <stdlib.h>

static char kDKInsAmbientBlurKey;
static char kDKInsBottomBlurMaskKey;
static char kDKInsBottomBlurCoverURLKey;
static char kDKInsScrimViewKey;
static char kDKInsCoverURLKey;
static char kDKInsNativeGradOrigHiddenKey;
static char kDKInsSceneExposureKey;

static NSHashTable<AWEPlayVideoViewController *> *gInsVideoControllers;
static NSHashTable<AWEPlayInteractionViewController *> *gInsInteractionControllers;
static CGFloat gInsGlobalHDRExposure = 1.48;

static NSCache<NSString *, UIImage *> *DKInsCoverImageCache(void) {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 48;
    });
    return cache;
}

static NSCache<NSString *, UIImage *> *DKInsBottomBlurStripCache(void) {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 64;
    });
    return cache;
}

static NSCache<NSString *, NSNumber *> *DKInsSceneLuminanceCache(void) {
    static NSCache<NSString *, NSNumber *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 128;
    });
    return cache;
}

/// 极轻量估算视频画面亮度（16×16 采样、重点加权上下文字覆盖区，单次 < 0.05ms 且按 URL 缓存）。
static CGFloat DKInsEstimateImageLuminance(UIImage *image, NSString *cacheKey) {
    if (!image || !image.CGImage) return 0.35;
    NSString *key = cacheKey.length ? cacheKey
        : [NSString stringWithFormat:@"lum_%p_%.0fx%.0f", image, image.size.width, image.size.height];
    NSNumber *cached = [DKInsSceneLuminanceCache() objectForKey:key];
    if (cached) return cached.doubleValue;

    const size_t side = 16;
    uint8_t rgba[16 * 16 * 4];
    memset(rgba, 0, sizeof(rgba));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat lum = 0.35;
    if (cs) {
        CGBitmapInfo bi = (CGBitmapInfo)(kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        CGContextRef ctx = CGBitmapContextCreate(rgba, side, side, 8, side * 4, cs, bi);
        if (ctx) {
            CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
            CGContextDrawImage(ctx, CGRectMake(0, 0, side, side), image.CGImage);
            CGContextRelease(ctx);

            double weightedSum = 0.0;
            double totalWeight = 0.0;
            for (size_t y = 0; y < side; y++) {
                // 顶部 3 行（Reels 顶栏）与底部 5 行（作者文案/底栏）给予更高权重，精准感知文字背景明暗
                double rowW = (y < 3 || y >= side - 5) ? 2.2 : 1.0;
                for (size_t x = 0; x < side; x++) {
                    size_t idx = (y * side + x) * 4;
                    double r = rgba[idx + 0] / 255.0;
                    double g = rgba[idx + 1] / 255.0;
                    double b = rgba[idx + 2] / 255.0;
                    double pxLum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
                    double colW = (x >= side - 4) ? 1.5 : 1.0; // 右侧互动按钮区适度加权
                    double w = rowW * colW;
                    weightedSum += pxLum * w;
                    totalWeight += w;
                }
            }
            if (totalWeight > 0.0) {
                lum = (CGFloat)(weightedSum / totalWeight);
            }
        }
        CGColorSpaceRelease(cs);
    }

    [DKInsSceneLuminanceCache() setObject:@(lum) forKey:key];
    return lum;
}

/// 生成 1×128 渐进模糊遮罩图（顶部透明=0px 无模糊，跨越视频底边平滑增至 1.0 全模糊）。
static UIImage *DKInsSharedProgressiveBlurMaskImage(void) {
    static UIImage *sMask = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const CGFloat w = 2.0;
        const CGFloat h = 128.0;
        UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.defaultFormat;
        fmt.scale = 1.0;
        fmt.opaque = NO;
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(w, h) format:fmt];
        sMask = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            if (!cs) return;
            // overlapH=34pt 占总高 117pt 约 29%：文案正下方仍保持 100% 锐利，进度条附近柔和起雾，
            // y=30%（镜像接缝）处已达 72% 浓密模糊，y=46%..100%（底栏背后）平滑达到 100% 奶油模糊，零接缝感。
            CGFloat comps[] = {
                1.0, 1.0, 1.0, 0.00,
                1.0, 1.0, 1.0, 0.12,
                1.0, 1.0, 1.0, 0.72,
                1.0, 1.0, 1.0, 0.96,
                1.0, 1.0, 1.0, 1.00,
            };
            CGFloat locs[] = { 0.00, 0.12, 0.30, 0.46, 1.00 };
            CGGradientRef grad = CGGradientCreateWithColorComponents(cs, comps, locs, 5);
            if (grad) {
                CGContextDrawLinearGradient(ctx.CGContext, grad, CGPointMake(0, 0), CGPointMake(0, h), 0);
                CGGradientRelease(grad);
            }
            CGColorSpaceRelease(cs);
        }];
    });
    return sMask;
}

/// 尝试构造系统原生渐进模糊 UIBlurEffect（iOS 16–27 私有 API，严格校验签名，不可用时自动返回 nil 走标准兜底）。
static UIBlurEffect *DKInsCreateProgressiveBlurEffect(CGFloat maxRadius) {
    static SEL sVarBlurSel = NULL;
    static BOOL sChecked = NO;
    static BOOL sSupported = NO;
    if (!sChecked) {
        sChecked = YES;
        sVarBlurSel = NSSelectorFromString(@"effectWithVariableBlurRadius:imageMask:");
        if ([UIBlurEffect respondsToSelector:sVarBlurSel]) {
            NSMethodSignature *sig = [UIBlurEffect methodSignatureForSelector:sVarBlurSel];
            if (sig && sig.numberOfArguments == 4 && sig.methodReturnType[0] == '@') {
                char arg2 = [sig getArgumentTypeAtIndex:2][0];
                char arg3 = [sig getArgumentTypeAtIndex:3][0];
                if ((arg2 == 'd' || arg2 == 'f') && arg3 == '@') {
                    sSupported = YES;
                }
            }
        }
    }
    if (!sSupported) return nil;
    UIImage *mask = DKInsSharedProgressiveBlurMaskImage();
    if (!mask) return nil;
    @try {
        UIBlurEffect *(*fn)(id, SEL, double, UIImage *) =
            (UIBlurEffect *(*)(id, SEL, double, UIImage *))objc_msgSend;
        id effect = fn(UIBlurEffect.class, sVarBlurSel, (double)maxRadius, mask);
        if ([effect isKindOfClass:UIBlurEffect.class]) return (UIBlurEffect *)effect;
    } @catch (__unused NSException *e) {}
    return nil;
}

// 静态封面模糊底条：仅作为视频首帧尚未解码或 CAPortalLayer 不可用时的瞬间过渡底图，避免黑闪。
static UIImage *DKInsRenderBottomBlurStripImage(UIImage *sourceImage, NSString *cacheKey) {
    if (!sourceImage || sourceImage.size.width <= 1.0 || sourceImage.size.height <= 1.0) return nil;
    NSString *key = cacheKey.length ? cacheKey
        : [NSString stringWithFormat:@"ptr_%p_%.0fx%.0f", sourceImage, sourceImage.size.width, sourceImage.size.height];
    UIImage *cached = [DKInsBottomBlurStripCache() objectForKey:key];
    if (cached) return cached;

    const size_t w = 72;
    const size_t h = 36;
    const size_t rowBytes = w * 4;

    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.defaultFormat;
    fmt.scale = 1.0;
    fmt.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(w, h) format:fmt];
    UIImage *mirroredStrip = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef c = ctx.CGContext;
        CGContextTranslateCTM(c, 0.0, (CGFloat)h);
        CGContextScaleCTM(c, 1.0, -1.0);
        CGFloat drawH = (CGFloat)h / 0.24;
        CGFloat rectY = (CGFloat)h - drawH;
        [sourceImage drawInRect:CGRectMake(0.0, rectY, (CGFloat)w, drawH)];
    }];

    CGImageRef cgStrip = mirroredStrip.CGImage;
    if (!cgStrip) return nil;

    void *bufA = calloc(h, rowBytes);
    void *bufB = calloc(h, rowBytes);
    if (!bufA || !bufB) {
        free(bufA);
        free(bufB);
        return nil;
    }

    UIImage *result = nil;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    if (cs) {
        CGBitmapInfo bi = (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
        CGContextRef ctxA = CGBitmapContextCreate(bufA, w, h, 8, rowBytes, cs, bi);
        if (ctxA) {
            CGContextDrawImage(ctxA, CGRectMake(0, 0, w, h), cgStrip);
            CGContextRelease(ctxA);

            vImage_Buffer vA = { .data = bufA, .height = (vImagePixelCount)h, .width = (vImagePixelCount)w, .rowBytes = rowBytes };
            vImage_Buffer vB = { .data = bufB, .height = (vImagePixelCount)h, .width = (vImagePixelCount)w, .rowBytes = rowBytes };
            const uint32_t kernel = 17;
            vImage_Error err = vImageBoxConvolve_ARGB8888(&vA, &vB, NULL, 0, 0, kernel, kernel, NULL, kvImageEdgeExtend);
            if (err == kvImageNoError) err = vImageBoxConvolve_ARGB8888(&vB, &vA, NULL, 0, 0, kernel, kernel, NULL, kvImageEdgeExtend);
            if (err == kvImageNoError) err = vImageBoxConvolve_ARGB8888(&vA, &vB, NULL, 0, 0, kernel, kernel, NULL, kvImageEdgeExtend);

            if (err == kvImageNoError) {
                CGContextRef ctxOut = CGBitmapContextCreate(bufB, w, h, 8, rowBytes, cs, bi);
                if (ctxOut) {
                    CGImageRef outCG = CGBitmapContextCreateImage(ctxOut);
                    if (outCG) {
                        result = [UIImage imageWithCGImage:outCG scale:1.0 orientation:UIImageOrientationUp];
                        CGImageRelease(outCG);
                    }
                    CGContextRelease(ctxOut);
                }
            }
        }
        CGColorSpaceRelease(cs);
    }
    free(bufA);
    free(bufB);

    if (result) {
        [DKInsBottomBlurStripCache() setObject:result forKey:key];
    }
    return result;
}

static id DKInsVidSafeValue(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    @try { return [obj valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

#pragma mark - 1. 横屏模糊环境背景视图

@interface DKInsAmbientBlurView : UIView
@property (nonatomic, strong, readonly) UIImageView *coverImageView;
- (void)setCoverImage:(UIImage *)image;
@end

@implementation DKInsAmbientBlurView {
    UIVisualEffectView *_blurView;
    UIView *_veilView;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.clipsToBounds = YES;
        self.backgroundColor = [UIColor colorWithWhite:0.05 alpha:1.0];

        _coverImageView = [[UIImageView alloc] initWithFrame:self.bounds];
        _coverImageView.contentMode = UIViewContentModeScaleAspectFill;
        _coverImageView.clipsToBounds = YES;
        _coverImageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:_coverImageView];

        _blurView = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
        _blurView.frame = self.bounds;
        _blurView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:_blurView];

        _veilView = [[UIView alloc] initWithFrame:self.bounds];
        _veilView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.24];
        _veilView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:_veilView];
    }
    return self;
}

- (void)setCoverImage:(UIImage *)image {
    if (_coverImageView.image != image) {
        _coverImageView.image = image;
    }
}

@end

#pragma mark - 1b. Instagram 实时 GPU 渐进底部模糊遮罩视图（零断层、零裁切、同步模拟近底栏实时画面）

@interface DKInsBottomBlurMaskView : UIView
@property (nonatomic, assign) CGFloat overlapHeight;
@property (nonatomic, assign) CGFloat sourceVideoHeight;
- (void)setPortalSourceLayer:(CALayer *)sourceLayer sourceSize:(CGSize)sourceSize;
- (void)setBlurredImage:(UIImage *)blurredImage;
- (void)setFallbackColor:(UIColor *)color;
@end

@implementation DKInsBottomBlurMaskView {
    UIView *_extensionContainer;
    UIView *_fallbackView;
    UIImageView *_blurImageView;
    CALayer *_portalLayer; // CAPortalLayer，实时 GPU 零拷贝镜像视频底缘
    __weak CALayer *_boundSourceLayer;
    CGSize _portalSourceSize;
    UIVisualEffectView *_progressiveBlurView;
    UIView *_fallbackBlurMaskView;
    CAGradientLayer *_fallbackBlurMaskGrad;
    BOOL _usesNativeVariableBlur;
    CAGradientLayer *_softTintLayer;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = YES;
        _overlapHeight = 34.0;
        _sourceVideoHeight = 0.0;

        // 1. 底部延展容器（严格位于视频底边 y = vidH 以下至屏幕底边 y = hostH）
        _extensionContainer = [[UIView alloc] initWithFrame:CGRectZero];
        _extensionContainer.backgroundColor = UIColor.blackColor;
        _extensionContainer.clipsToBounds = YES;
        _extensionContainer.userInteractionEnabled = NO;
        [self addSubview:_extensionContainer];

        _fallbackView = [[UIView alloc] initWithFrame:CGRectZero];
        _fallbackView.backgroundColor = UIColor.blackColor;
        _fallbackView.userInteractionEnabled = NO;
        [_extensionContainer addSubview:_fallbackView];

        _blurImageView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _blurImageView.contentMode = UIViewContentModeScaleToFill;
        _blurImageView.userInteractionEnabled = NO;
        [_extensionContainer addSubview:_blurImageView];

        Class portalCls = NSClassFromString(@"CAPortalLayer");
        if (portalCls && [portalCls isSubclassOfClass:CALayer.class]) {
            CALayer *portal = [[portalCls alloc] init];
            @try {
                [portal setValue:@NO forKey:@"hidesSourceLayer"];
                [portal setValue:@YES forKey:@"matchesOpacity"];
                [portal setValue:@NO forKey:@"matchesPosition"];
                [portal setValue:@NO forKey:@"matchesTransform"];
            } @catch (__unused NSException *e) {}
            portal.hidden = YES;
            [_extensionContainer.layer addSublayer:portal];
            _portalLayer = portal;
        }

        // 2. 跨视频底边渐进高斯模糊层（覆盖 y = vidH - 44 .. hostH，彻底融化视频底边与延展层的接缝）
        UIBlurEffect *varBlur = DKInsCreateProgressiveBlurEffect(24.0);
        if (varBlur) {
            _usesNativeVariableBlur = YES;
            _progressiveBlurView = [[UIVisualEffectView alloc] initWithEffect:varBlur];
        } else {
            _usesNativeVariableBlur = NO;
            _progressiveBlurView = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
            _progressiveBlurView.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
            _fallbackBlurMaskView = [[UIView alloc] initWithFrame:CGRectZero];
            _fallbackBlurMaskGrad = [CAGradientLayer layer];
            _fallbackBlurMaskGrad.startPoint = CGPointMake(0.5, 0.0);
            _fallbackBlurMaskGrad.endPoint = CGPointMake(0.5, 1.0);
            _fallbackBlurMaskGrad.colors = @[
                (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
                (id)[UIColor colorWithWhite:1.0 alpha:0.22].CGColor,
                (id)[UIColor colorWithWhite:1.0 alpha:0.78].CGColor,
                (id)[UIColor colorWithWhite:1.0 alpha:1.0].CGColor,
                (id)[UIColor colorWithWhite:1.0 alpha:1.0].CGColor,
            ];
            _fallbackBlurMaskGrad.locations = @[ @0.0, @0.16, @0.36, @0.54, @1.0 ];
            [_fallbackBlurMaskView.layer addSublayer:_fallbackBlurMaskGrad];
            _progressiveBlurView.maskView = _fallbackBlurMaskView;
        }
        _progressiveBlurView.userInteractionEnabled = NO;
        [self addSubview:_progressiveBlurView];

        // 3. 极轻连续暗度衔接（无硬边、无分层，令底栏液态玻璃与白字自然沉稳）
        _softTintLayer = [CAGradientLayer layer];
        _softTintLayer.startPoint = CGPointMake(0.5, 0.0);
        _softTintLayer.endPoint = CGPointMake(0.5, 1.0);
        _softTintLayer.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.00].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.07].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.16].CGColor,
        ];
        _softTintLayer.locations = @[ @0.0, @0.42, @1.0 ];
        [self.layer addSublayer:_softTintLayer];
    }
    return self;
}

- (void)setPortalSourceLayer:(CALayer *)sourceLayer sourceSize:(CGSize)sourceSize {
    if (!_portalLayer) return;
    if (_boundSourceLayer != sourceLayer) {
        _boundSourceLayer = sourceLayer;
        @try {
            [_portalLayer setValue:sourceLayer forKey:@"sourceLayer"];
        } @catch (__unused NSException *e) {
            _boundSourceLayer = nil;
        }
    }
    if (!CGSizeEqualToSize(_portalSourceSize, sourceSize)) {
        _portalSourceSize = sourceSize;
        [self setNeedsLayout];
    }
    BOOL shouldShow = (_boundSourceLayer != nil && sourceSize.width > 10.0 && sourceSize.height > 10.0);
    if (_portalLayer.hidden == shouldShow) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _portalLayer.hidden = !shouldShow;
        [CATransaction commit];
    }
}

- (void)setBlurredImage:(UIImage *)blurredImage {
    if (_blurImageView.image != blurredImage) {
        _blurImageView.image = blurredImage;
    }
    _blurImageView.hidden = (blurredImage == nil);
}

- (void)setFallbackColor:(UIColor *)color {
    UIColor *resolved = color ?: UIColor.blackColor;
    if (![_fallbackView.backgroundColor isEqual:resolved]) {
        _fallbackView.backgroundColor = resolved;
        _extensionContainer.backgroundColor = resolved;
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 1.0 || h <= 1.0) return;

    CGFloat overlap = MIN(MAX(16.0, _overlapHeight), h * 0.55);
    CGFloat extH = MAX(0.0, h - overlap);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _extensionContainer.frame = CGRectMake(0.0, overlap, w, extH);
    _fallbackView.frame = _extensionContainer.bounds;
    _blurImageView.frame = _extensionContainer.bounds;

    if (_portalLayer) {
        CGFloat srcW = (_portalSourceSize.width > 10.0) ? _portalSourceSize.width : w;
        CGFloat srcH = (_portalSourceSize.height > 10.0) ? _portalSourceSize.height : MAX(extH, _sourceVideoHeight);
        // 锚点钉在源视频层底边中点 (0.5, 1.0)，摆放在延展容器顶边中点 (w/2, 0.0) 并沿 Y 轴镜像：
        // 源视频 y = vidH 像素与延展层 y = vidH 像素 1:1 精确首尾相接，零断层、120Hz 同步实时画面！
        _portalLayer.bounds = CGRectMake(0.0, 0.0, srcW, srcH);
        _portalLayer.anchorPoint = CGPointMake(0.5, 1.0);
        _portalLayer.position = CGPointMake(w * 0.5, 0.0);
        _portalLayer.transform = CATransform3DMakeScale(1.0, -1.0, 1.0);
    }

    _progressiveBlurView.frame = self.bounds;
    if (!_usesNativeVariableBlur && _fallbackBlurMaskView) {
        _fallbackBlurMaskView.frame = _progressiveBlurView.bounds;
        _fallbackBlurMaskGrad.frame = _fallbackBlurMaskView.bounds;
        if (_progressiveBlurView.maskView != _fallbackBlurMaskView) {
            _progressiveBlurView.maskView = _fallbackBlurMaskView;
        }
    }
    _softTintLayer.frame = self.bounds;
    [CATransaction commit];
}

@end

#pragma mark - 2. 顶部与底部透明至深色渐变压暗层

@interface DKInsScrimOverlayView : UIView
@property (nonatomic, assign) BOOL smoothBottomBlurMode;
@end

@implementation DKInsScrimOverlayView {
    CAGradientLayer *_topGradient;
    CAGradientLayer *_bottomGradient;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = YES;

        _topGradient = [CAGradientLayer layer];
        _topGradient.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.44].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.16].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.0].CGColor,
        ];
        _topGradient.locations = @[ @0.0, @0.55, @1.0 ];
        _topGradient.startPoint = CGPointMake(0.5, 0.0);
        _topGradient.endPoint = CGPointMake(0.5, 1.0);
        [self.layer addSublayer:_topGradient];

        _bottomGradient = [CAGradientLayer layer];
        _bottomGradient.startPoint = CGPointMake(0.5, 0.0);
        _bottomGradient.endPoint = CGPointMake(0.5, 1.0);
        [self.layer addSublayer:_bottomGradient];
        [self applyBottomGradientColors];
    }
    return self;
}

- (void)setSmoothBottomBlurMode:(BOOL)smoothBottomBlurMode {
    if (_smoothBottomBlurMode == smoothBottomBlurMode) return;
    _smoothBottomBlurMode = smoothBottomBlurMode;
    [self applyBottomGradientColors];
    [self setNeedsLayout];
}

- (void)applyBottomGradientColors {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (_smoothBottomBlurMode) {
        // 底部模糊遮罩模式：全域满高柔顺轻压，绝不在视频底边制造深暗阶跃断层！
        _bottomGradient.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.00].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.14].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.26].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.22].CGColor,
        ];
        _bottomGradient.locations = @[ @0.0, @0.42, @0.72, @1.0 ];
    } else {
        _bottomGradient.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.00].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.26].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.64].CGColor,
        ];
        _bottomGradient.locations = @[ @0.0, @0.46, @1.0 ];
    }
    [CATransaction commit];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 1.0 || h <= 1.0) return;

    CGFloat topSafe = self.safeAreaInsets.top;
    CGFloat topH = MAX(124.0, topSafe + 74.0);
    CGFloat botH = _smoothBottomBlurMode ? MIN(h * 0.36, 300.0) : MIN(h * 0.42, 268.0);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _topGradient.frame = CGRectMake(0.0, 0.0, w, topH);
    _bottomGradient.frame = CGRectMake(0.0, h - botH, w, botH);
    [CATransaction commit];
}

@end

#pragma mark - 3. 横屏判定、播放器定位与封面取图

static AWEAwemeModel *DKInsModelForVideoVC(AWEPlayVideoViewController *vc) {
    id model = DKInsVidSafeValue(vc, @"model");
    if (!model) model = DKInsVidSafeValue(vc.parentViewController, @"model");
    return [model isKindOfClass:%c(AWEAwemeModel)] ? model : nil;
}

static BOOL DKInsModelIsLandscape(AWEAwemeModel *model) {
    if (model.video) {
        double w = model.video.width.doubleValue;
        double h = model.video.height.doubleValue;
        if (w > 1.0 && h > 1.0) return (w / h) > 1.05;
    }
    return NO;
}

static UIView *DKInsFindTTPlayerViewInVideoVC(AWEPlayVideoViewController *vc) {
    if (!vc || !vc.isViewLoaded) return nil;
    Class ttCls = NSClassFromString(@"TTPlayerView");
    if (!ttCls) return nil;
    for (UIView *sub in vc.view.subviews) {
        if ([sub isKindOfClass:ttCls]) return sub;
    }
    return nil;
}

static BOOL DKInsVideoIsLandscape(AWEPlayVideoViewController *vc) {
    if (DKInsModelIsLandscape(DKInsModelForVideoVC(vc))) return YES;
    Class displayCls = NSClassFromString(@"TTSampleBufferDisplayLayerView");
    if (displayCls && vc.isViewLoaded) {
        for (UIView *sub in vc.view.subviews) {
            for (UIView *leaf in sub.subviews) {
                if ([leaf isKindOfClass:displayCls]) {
                    CGSize sz = leaf.bounds.size;
                    if (sz.width > 10.0 && sz.height > 10.0) return (sz.width / sz.height) > 1.05;
                }
            }
        }
    }
    return NO;
}

static UIImage *DKInsExtractCoverImageFromVideoVC(AWEPlayVideoViewController *vc) {
    UIImageView *coverIV = DKInsVidSafeValue(vc, @"coverImageView");
    if ([coverIV isKindOfClass:UIImageView.class] && coverIV.image.size.width > 1.0) {
        return coverIV.image;
    }
    if (vc.isViewLoaded) {
        for (UIView *sub in vc.view.subviews) {
            if ([sub isKindOfClass:DKInsAmbientBlurView.class]) continue;
            for (UIView *child in sub.subviews) {
                if ([child isKindOfClass:UIImageView.class]) {
                    UIImage *img = ((UIImageView *)child).image;
                    if (img && img.size.width > 10.0) return img;
                }
            }
        }
    }
    return nil;
}

static NSString *DKInsCoverURLForModel(AWEAwemeModel *model) {
    id video = model.video;
    if (!video) return nil;
    for (NSString *key in @[ @"originCover", @"coverURL", @"cover", @"dynamicCover" ]) {
        id urlModel = DKInsVidSafeValue(video, key);
        id list = DKInsVidSafeValue(urlModel, @"originURLList") ?: DKInsVidSafeValue(urlModel, @"URLList");
        if ([list isKindOfClass:NSArray.class]) {
            for (id s in (NSArray *)list) {
                if ([s isKindOfClass:NSString.class] && [(NSString *)s hasPrefix:@"http"]) return s;
            }
        }
    }
    return nil;
}

static NSString *DKInsCoverURLForVideoVC(AWEPlayVideoViewController *vc) {
    return DKInsCoverURLForModel(DKInsModelForVideoVC(vc));
}

static void DKInsPublishGlobalHDRExposure(CGFloat exposure) {
    if (!isfinite(exposure)) return;
    CGFloat clamped = fmax(1.0, fmin(1.85, exposure));
    if (fabs(gInsGlobalHDRExposure - clamped) > 0.04) {
        gInsGlobalHDRExposure = clamped;
        DKInstagramTopBarSyncHDR();
    }
}

static void DKInsUpdateSceneExposureForVideoVC(AWEPlayVideoViewController *vc, UIImage *cover, NSString *urlStr) {
    if (!vc) return;
    BOOL landscape = DKInsVideoIsLandscape(vc);
    CGFloat exposure = 1.48;
    if (landscape) {
        exposure = DKInsHDRExposureForSceneLuminance(0.0, YES);
    } else if (cover) {
        CGFloat lum = DKInsEstimateImageLuminance(cover, urlStr);
        exposure = DKInsHDRExposureForSceneLuminance(lum, NO);
    } else if (urlStr.length) {
        NSNumber *cachedLum = [DKInsSceneLuminanceCache() objectForKey:urlStr];
        if (cachedLum) {
            exposure = DKInsHDRExposureForSceneLuminance(cachedLum.doubleValue, NO);
        }
    }
    objc_setAssociatedObject(vc, &kDKInsSceneExposureKey, @(exposure), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (vc.viewIfLoaded.window) {
        DKInsPublishGlobalHDRExposure(exposure);
    }
}

/// 在开启「底部模糊遮罩」时静默抖音原生贴底 AWEGradientView（它硬截断在 y=873 造成严重分层暗线），关闭后无损恢复。
static void DKInsSyncNativeBottomGradientForVideoVC(AWEPlayVideoViewController *vc, BOOL suppress) {
    if (!vc || !vc.isViewLoaded) return;
    Class gradCls = NSClassFromString(@"AWEGradientView");
    if (!gradCls) return;
    CGFloat rootH = CGRectGetHeight(vc.view.bounds);
    if (rootH < 200.0) return;

    for (UIView *sub in vc.view.subviews) {
        if ([sub isKindOfClass:DKInsAmbientBlurView.class]) continue;
        for (UIView *child in sub.subviews) {
            if (![child isKindOfClass:gradCls]) continue;
            // 仅处理贴底暗角渐变（origin.y 位于画面下半段），顶部状态栏渐变原样不动
            if (CGRectGetMinY(child.frame) < rootH * 0.40) continue;
            NSNumber *saved = objc_getAssociatedObject(child, &kDKInsNativeGradOrigHiddenKey);
            if (suppress) {
                if (!saved) {
                    objc_setAssociatedObject(child, &kDKInsNativeGradOrigHiddenKey, @(child.hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                if (!child.hidden) child.hidden = YES;
            } else if (saved) {
                child.hidden = saved.boolValue;
                objc_setAssociatedObject(child, &kDKInsNativeGradOrigHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }
}

static UIView *DKInsCellHostForVideoVC(AWEPlayVideoViewController *vc, UIView **mergeViewOut) {
    UIViewController *mergeVC = vc.parentViewController;
    UIView *mergeView = mergeVC.viewIfLoaded ?: vc.viewIfLoaded;
    if (mergeViewOut) *mergeViewOut = mergeView;
    return mergeView.superview;
}

static void DKInsSyncBottomBlurMaskForVideoVC(AWEPlayVideoViewController *vc) {
    if (!vc || !vc.isViewLoaded) return;
    DKInsBottomBlurMaskView *mask = objc_getAssociatedObject(vc, &kDKInsBottomBlurMaskKey);
    UIView *mergeView = nil;
    UIView *cellHost = DKInsCellHostForVideoVC(vc, &mergeView);
    AWEAwemeModel *model = DKInsModelForVideoVC(vc);
    BOOL isImagePost = (model && model.awemeType == 68);
    BOOL blurMaskOn = DKInstagramBottomBlurMaskActive();

    DKInsSyncNativeBottomGradientForVideoVC(vc, blurMaskOn && !isImagePost);

    if (!blurMaskOn || isImagePost || !cellHost || !mergeView
        || mergeView.isHidden || mergeView.alpha < 0.01) {
        if (mask) {
            [mask setPortalSourceLayer:nil sourceSize:CGSizeZero];
            [mask removeFromSuperview];
            objc_setAssociatedObject(vc, &kDKInsBottomBlurMaskKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(vc, &kDKInsBottomBlurCoverURLKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
        }
        return;
    }

    CGFloat hostW = CGRectGetWidth(cellHost.bounds);
    CGFloat hostH = CGRectGetHeight(cellHost.bounds);
    if (hostW <= 20.0 || hostH <= 120.0) return;

    UIView *table = DKFeedTableForView(mergeView);
    NSNumber *origNum = table ? DKVideoFeedTableOriginalHeight(table) : nil;
    CGFloat vidH = CGRectGetHeight(mergeView.frame);
    if (origNum && origNum.doubleValue > 100.0 && origNum.doubleValue < hostH - 1.0) {
        vidH = origNum.doubleValue;
    }
    CGFloat barH = hostH - vidH;
    if (barH < 24.0) {
        CGFloat safeBot = cellHost.window ? cellHost.window.safeAreaInsets.bottom : cellHost.safeAreaInsets.bottom;
        barH = 49.0 + safeBot;
        vidH = MAX(100.0, hostH - barH);
    }

    if (!mask) {
        mask = [[DKInsBottomBlurMaskView alloc] initWithFrame:CGRectZero];
        objc_setAssociatedObject(vc, &kDKInsBottomBlurMaskKey, mask, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (mask.superview != cellHost) {
        [cellHost insertSubview:mask aboveSubview:mergeView];
    } else {
        NSUInteger mergeIdx = [cellHost.subviews indexOfObjectIdenticalTo:mergeView];
        NSUInteger maskIdx = [cellHost.subviews indexOfObjectIdenticalTo:mask];
        if (mergeIdx != NSNotFound && maskIdx != NSNotFound && maskIdx != mergeIdx + 1) {
            [cellHost insertSubview:mask aboveSubview:mergeView];
        }
    }

    CGFloat overlap = 34.0;
    mask.overlapHeight = overlap;
    mask.sourceVideoHeight = vidH;
    CGRect targetFrame = CGRectMake(0.0, MAX(0.0, vidH - overlap), hostW, barH + overlap);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!CGRectEqualToRect(mask.frame, targetFrame)) mask.frame = targetFrame;
    if (mask.hidden) mask.hidden = NO;
    [CATransaction commit];

    // 1. 绑定实时 GPU CAPortalLayer 到当前播放的 TTPlayerView.layer（实时跟随正在播放的视频画面，彻底告别静态封面错色！）
    UIView *playerView = DKInsFindTTPlayerViewInVideoVC(vc);
    if (playerView && playerView.layer && CGRectGetWidth(playerView.bounds) > 10.0 && CGRectGetHeight(playerView.bounds) > 10.0) {
        [mask setPortalSourceLayer:playerView.layer sourceSize:playerView.bounds.size];
    } else {
        [mask setPortalSourceLayer:nil sourceSize:CGSizeZero];
    }

    // 2. 横屏 16:9 视频保持纯黑底（与原生 Instagram Reels 图四一致）；竖屏视频补齐封面模糊兜底图（防首帧闪黑）
    BOOL landscape = DKInsVideoIsLandscape(vc);
    if (landscape) {
        [mask setFallbackColor:UIColor.blackColor];
        [mask setBlurredImage:nil];
        return;
    }

    UIView *bgView = DKInsVidSafeValue(vc, @"playerBackgroundView");
    if ([bgView isKindOfClass:UIView.class] && bgView.backgroundColor) {
        [mask setFallbackColor:bgView.backgroundColor];
    } else {
        [mask setFallbackColor:UIColor.blackColor];
    }

    NSString *urlStr = DKInsCoverURLForVideoVC(vc);
    UIImage *liveCover = DKInsExtractCoverImageFromVideoVC(vc);
    if (liveCover) {
        UIImage *blurred = DKInsRenderBottomBlurStripImage(liveCover, urlStr);
        if (blurred) [mask setBlurredImage:blurred];
    } else if (urlStr.length) {
        UIImage *cachedStrip = [DKInsBottomBlurStripCache() objectForKey:urlStr];
        if (cachedStrip) {
            [mask setBlurredImage:cachedStrip];
        } else {
            UIImage *cachedCover = [DKInsCoverImageCache() objectForKey:urlStr];
            if (cachedCover) {
                UIImage *blurred = DKInsRenderBottomBlurStripImage(cachedCover, urlStr);
                if (blurred) [mask setBlurredImage:blurred];
            } else {
                NSString *lastURL = objc_getAssociatedObject(vc, &kDKInsBottomBlurCoverURLKey);
                if (![urlStr isEqualToString:lastURL]) {
                    objc_setAssociatedObject(vc, &kDKInsBottomBlurCoverURLKey, urlStr, OBJC_ASSOCIATION_COPY_NONATOMIC);
                    NSURL *url = [NSURL URLWithString:urlStr];
                    if (url) {
                        __weak AWEPlayVideoViewController *weakVC = vc;
                        __weak DKInsBottomBlurMaskView *weakMask = mask;
                        [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *data, __unused NSURLResponse *r, NSError *e) {
                            if (e || data.length == 0) return;
                            UIImage *img = [UIImage imageWithData:data];
                            if (!img) return;
                            [DKInsCoverImageCache() setObject:img forKey:urlStr];
                            dispatch_async(dispatch_get_main_queue(), ^{
                                AWEPlayVideoViewController *strongVC = weakVC;
                                DKInsBottomBlurMaskView *strongMask = weakMask;
                                if (!strongVC || !strongMask) return;
                                if ([urlStr isEqualToString:objc_getAssociatedObject(strongVC, &kDKInsBottomBlurCoverURLKey)]) {
                                    DKInsUpdateSceneExposureForVideoVC(strongVC, img, urlStr);
                                    if (!DKInsVideoIsLandscape(strongVC)) {
                                        UIImage *blurred = DKInsRenderBottomBlurStripImage(img, urlStr);
                                        if (blurred) [strongMask setBlurredImage:blurred];
                                    }
                                }
                            });
                        }] resume];
                    }
                }
            }
        }
    }
}

static void DKInsSyncVideoControllerLayout(AWEPlayVideoViewController *vc) {
    if (!vc || !vc.isViewLoaded) return;
    if (!gInsVideoControllers) gInsVideoControllers = [NSHashTable weakObjectsHashTable];
    [gInsVideoControllers addObject:vc];

    NSString *urlStr = DKInsCoverURLForVideoVC(vc);
    UIImage *liveCover = DKInsExtractCoverImageFromVideoVC(vc);
    if (!liveCover && urlStr.length) {
        liveCover = [DKInsCoverImageCache() objectForKey:urlStr];
    }
    DKInsUpdateSceneExposureForVideoVC(vc, liveCover, urlStr);
    DKInsSyncBottomBlurMaskForVideoVC(vc);

    UIView *root = vc.view;
    DKInsAmbientBlurView *blur = objc_getAssociatedObject(vc, &kDKInsAmbientBlurKey);
    BOOL active = DKInstagramVideoFullscreenActive();
    BOOL landscape = active && DKInsVideoIsLandscape(vc);
    // 开启「底部模糊遮罩」时，横屏 16:9 遵循原生 Instagram Reels 纯黑留白美学（绝不硬贴封面色块），
    // 同时仍消除抖音原生为「全屏观看」强行上移的 -31pt 偏移，让横屏居中呈现。
    BOOL wantAmbientBlur = landscape && !DKInstagramBottomBlurMaskActive();

    if (landscape) {
        UIView *ttView = DKInsFindTTPlayerViewInVideoVC(vc);
        if (ttView) {
            if (wantAmbientBlur) {
                ttView.backgroundColor = UIColor.clearColor;
            }
            if (fabs(ttView.frame.origin.y) > 0.5 && fabs(ttView.frame.origin.y) < 80.0
                && fabs(ttView.frame.size.height - root.bounds.size.height) < 2.0) {
                CGRect f = ttView.frame;
                f.origin.y = 0.0;
                ttView.frame = f;
            }
        }
    }

    if (wantAmbientBlur) {
        if (!blur) {
            blur = [[DKInsAmbientBlurView alloc] initWithFrame:root.bounds];
            objc_setAssociatedObject(vc, &kDKInsAmbientBlurKey, blur, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (blur.superview != root) {
            [root insertSubview:blur atIndex:0];
        } else if (root.subviews.firstObject != blur) {
            [root sendSubviewToBack:blur];
        }
        if (!CGRectEqualToRect(blur.frame, root.bounds)) blur.frame = root.bounds;
        blur.hidden = NO;

        if (liveCover) {
            [blur setCoverImage:liveCover];
        } else if (urlStr.length) {
            NSString *lastURL = objc_getAssociatedObject(vc, &kDKInsCoverURLKey);
            if (![urlStr isEqualToString:lastURL]) {
                objc_setAssociatedObject(vc, &kDKInsCoverURLKey, urlStr, OBJC_ASSOCIATION_COPY_NONATOMIC);
                NSURL *url = [NSURL URLWithString:urlStr];
                if (url) {
                    __weak AWEPlayVideoViewController *weakVC = vc;
                    __weak DKInsAmbientBlurView *weakBlur = blur;
                    [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *data, __unused NSURLResponse *r, NSError *e) {
                        if (e || data.length == 0) return;
                        UIImage *img = [UIImage imageWithData:data];
                        if (!img) return;
                        [DKInsCoverImageCache() setObject:img forKey:urlStr];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            AWEPlayVideoViewController *strongVC = weakVC;
                            DKInsAmbientBlurView *strongBlur = weakBlur;
                            if (!strongVC || !strongBlur) return;
                            if ([urlStr isEqualToString:objc_getAssociatedObject(strongVC, &kDKInsCoverURLKey)]) {
                                [strongBlur setCoverImage:img];
                            }
                        });
                    }] resume];
                }
            }
        }
    } else if (blur) {
        if (!active) {
            [blur removeFromSuperview];
            objc_setAssociatedObject(vc, &kDKInsAmbientBlurKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(vc, &kDKInsCoverURLKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
        } else {
            blur.hidden = YES;
        }
    }
}

static void DKInsSyncScrimForInteraction(AWEPlayInteractionViewController *vc) {
    if (!vc || !vc.isViewLoaded) return;
    if (!gInsInteractionControllers) gInsInteractionControllers = [NSHashTable weakObjectsHashTable];
    [gInsInteractionControllers addObject:vc];

    UIView *root = vc.view;
    DKInsScrimOverlayView *scrim = objc_getAssociatedObject(vc, &kDKInsScrimViewKey);
    BOOL active = DKInstagramVideoFullscreenActive();
    BOOL blurMaskOn = DKInstagramBottomBlurMaskActive();
    if (active) {
        if (!scrim) {
            scrim = [[DKInsScrimOverlayView alloc] initWithFrame:root.bounds];
            objc_setAssociatedObject(vc, &kDKInsScrimViewKey, scrim, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        scrim.smoothBottomBlurMode = blurMaskOn;
        if (scrim.superview != root) [root insertSubview:scrim atIndex:0];
        else if (root.subviews.firstObject != scrim) [root sendSubviewToBack:scrim];
        // 始终铺满整屏高度（956pt），彻底消除此前在视频底边 y=873 硬切产生的“两个界面分层”断层感！
        CGRect targetFrame = root.bounds;
        CGFloat screenH = CGRectGetHeight(root.window ? root.window.bounds : UIScreen.mainScreen.bounds);
        if (screenH > CGRectGetHeight(targetFrame)) {
            targetFrame.size.height = screenH;
        }
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (!CGRectEqualToRect(scrim.frame, targetFrame)) scrim.frame = targetFrame;
        if (scrim.hidden) scrim.hidden = NO;
        [CATransaction commit];
    } else if (scrim) {
        [scrim removeFromSuperview];
        objc_setAssociatedObject(vc, &kDKInsScrimViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

CGFloat DKInstagramSceneHDRExposureForInteractionVC(UIViewController *interactionVC) {
    if (!DKInstagramStyleEnabled()) return 1.0;
    if (interactionVC) {
        id model = DKInsVidSafeValue(interactionVC, @"model");
        if ([model isKindOfClass:%c(AWEAwemeModel)]) {
            AWEAwemeModel *aweme = (AWEAwemeModel *)model;
            if (DKInsModelIsLandscape(aweme)) {
                return DKInsHDRExposureForSceneLuminance(0.0, YES);
            }
            NSString *urlStr = DKInsCoverURLForModel(aweme);
            if (urlStr.length) {
                NSNumber *cachedLum = [DKInsSceneLuminanceCache() objectForKey:urlStr];
                if (cachedLum) {
                    return DKInsHDRExposureForSceneLuminance(cachedLum.doubleValue, NO);
                }
                UIImage *cachedImg = [DKInsCoverImageCache() objectForKey:urlStr];
                if (cachedImg) {
                    CGFloat lum = DKInsEstimateImageLuminance(cachedImg, urlStr);
                    return DKInsHDRExposureForSceneLuminance(lum, NO);
                }
            }
        }
        // 回查同 Cell 下的 AWEPlayVideoViewController 已计算的场景曝光
        UIView *cellView = interactionVC.viewIfLoaded.superview;
        if (cellView) {
            for (AWEPlayVideoViewController *vvc in gInsVideoControllers.allObjects) {
                UIView *mergeV = nil;
                if (DKInsCellHostForVideoVC(vvc, &mergeV) == cellView) {
                    NSNumber *expNum = objc_getAssociatedObject(vvc, &kDKInsSceneExposureKey);
                    if (expNum) return expNum.doubleValue;
                }
            }
        }
    }
    return gInsGlobalHDRExposure;
}

CGFloat DKInstagramCurrentGlobalHDRExposure(void) {
    return DKInstagramStyleEnabled() ? gInsGlobalHDRExposure : 1.0;
}

void DKInstagramVideoLayoutRefresh(void) {
    for (AWEPlayVideoViewController *vc in gInsVideoControllers.allObjects) {
        DKInsSyncVideoControllerLayout(vc);
    }
    for (AWEPlayInteractionViewController *vc in gInsInteractionControllers.allObjects) {
        DKInsSyncScrimForInteraction(vc);
    }
}

#pragma mark - Hooks

%hook AWEPlayVideoViewController

- (void)setModel:(id)model {
    %orig;
    DKInsSyncVideoControllerLayout(self);
}

- (void)willDisplay {
    %orig;
    DKInsSyncVideoControllerLayout(self);
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKInsSyncVideoControllerLayout(self);
}

- (void)viewDidLayoutSubviews {
    %orig;
    DKInsSyncVideoControllerLayout(self);
}

- (void)updatePlayerBackgroundViewIfNeededWhenLandscape:(BOOL)landscape fromHomepageHot:(BOOL)fromHomepageHot {
    %orig;
    DKInsSyncVideoControllerLayout(self);
}

%end

%hook AWEPlayInteractionViewController

- (void)viewDidLoad {
    %orig;
    DKInsSyncScrimForInteraction(self);
}

- (void)setModel:(id)model {
    %orig;
    DKInsSyncScrimForInteraction(self);
}

- (void)willDisplay {
    %orig;
    DKInsSyncScrimForInteraction(self);
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKInsSyncScrimForInteraction(self);
}

- (void)viewDidLayoutSubviews {
    %orig;
    DKInsSyncScrimForInteraction(self);
}

- (void)didDisplay {
    %orig;
    DKInsSyncScrimForInteraction(self);
}

%end

%ctor {
    %init;
}
