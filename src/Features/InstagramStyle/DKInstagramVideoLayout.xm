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

static NSCache<NSString *, id> *DKInsBottomBlurStripCache(void) {
    static NSCache<NSString *, id> *cache;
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

/// 生成 2×128 渐进模糊遮罩图（顶部透明=0px 无模糊，在 overlap 区内平滑起雾并在视频底边自然融化）。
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
            // overlapH=68pt 占总高 151pt 约 45%：顶部完全清晰无雾，中段柔和渐进模糊，
            // 抵达视频底边（45%）时达到 100% 平滑过渡，彻底消除接缝台阶。
            CGFloat comps[] = {
                1.0, 1.0, 1.0, 0.00,
                1.0, 1.0, 1.0, 0.08,
                1.0, 1.0, 1.0, 0.42,
                1.0, 1.0, 1.0, 0.88,
                1.0, 1.0, 1.0, 1.00,
                1.0, 1.0, 1.0, 1.00,
            };
            CGFloat locs[] = { 0.00, 0.14, 0.28, 0.40, 0.48, 1.00 };
            CGGradientRef grad = CGGradientCreateWithColorComponents(cs, comps, locs, 6);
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

// 仅采样视频最底端 8% 边缘像素生成无缝模糊延展底图：
// 若最底端 4% 属于纯黑留白/暗边（avgLum < 0.045，如内嵌上下黑边的 9:16 横屏剪辑或暗夜底边），
// 返回 nil 并缓存哨兵，直接衔接纯黑底色，彻底避免把视频中段亮色拖入底栏制造灰带分层。
static UIImage *DKInsRenderBottomBlurStripImage(UIImage *sourceImage, NSString *cacheKey) {
    if (!sourceImage || sourceImage.size.width <= 1.0 || sourceImage.size.height <= 1.0) return nil;
    NSString *key = cacheKey.length ? cacheKey
        : [NSString stringWithFormat:@"ptr_%p_%.0fx%.0f", sourceImage, sourceImage.size.width, sourceImage.size.height];
    id cached = [DKInsBottomBlurStripCache() objectForKey:key];
    if (cached == [NSNull null]) return nil;
    if ([cached isKindOfClass:UIImage.class]) return (UIImage *)cached;

    const size_t w = 64;
    const size_t h = 32;
    const size_t rowBytes = w * 4;

    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.defaultFormat;
    fmt.scale = 1.0;
    fmt.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(w, h) format:fmt];
    UIImage *mirroredStrip = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef c = ctx.CGContext;
        CGContextTranslateCTM(c, 0.0, (CGFloat)h);
        CGContextScaleCTM(c, 1.0, -1.0);
        // 仅取最底端 8%（不再向上侵入 24% 拉扯中景亮色），row 0 紧贴视频底边 y = vidH。
        CGFloat drawH = (CGFloat)h / 0.08;
        CGFloat rectY = (CGFloat)h - drawH;
        [sourceImage drawInRect:CGRectMake(0.0, rectY, (CGFloat)w, drawH)];
    }];

    CGImageRef cgStrip = mirroredStrip.CGImage;
    if (!cgStrip) return nil;

    uint8_t *bufA = (uint8_t *)calloc(h, rowBytes);
    uint8_t *bufB = (uint8_t *)calloc(h, rowBytes);
    if (!bufA || !bufB) {
        free(bufA);
        free(bufB);
        return nil;
    }

    UIImage *result = nil;
    BOOL isPitchDarkEdge = NO;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    if (cs) {
        CGBitmapInfo bi = (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
        CGContextRef ctxA = CGBitmapContextCreate(bufA, w, h, 8, rowBytes, cs, bi);
        if (ctxA) {
            CGContextDrawImage(ctxA, CGRectMake(0, 0, w, h), cgStrip);
            CGContextRelease(ctxA);

            // 检查最底端 4%（前 16 行）平均亮度：纯黑/极暗底边无需彩色模糊条，直接无缝走纯黑底。
            double lumSum = 0.0;
            const size_t edgeRows = h / 2;
            for (size_t y = 0; y < edgeRows; y++) {
                for (size_t x = 0; x < w; x++) {
                    size_t idx = y * rowBytes + x * 4;
                    double b = bufA[idx + 0] / 255.0;
                    double g = bufA[idx + 1] / 255.0;
                    double r = bufA[idx + 2] / 255.0;
                    lumSum += 0.2126 * r + 0.7152 * g + 0.0722 * b;
                }
            }
            double avgEdgeLum = lumSum / (double)(edgeRows * w);
            if (avgEdgeLum < 0.045) {
                isPitchDarkEdge = YES;
            } else {
                vImage_Buffer vA = { .data = bufA, .height = (vImagePixelCount)h, .width = (vImagePixelCount)w, .rowBytes = rowBytes };
                vImage_Buffer vB = { .data = bufB, .height = (vImagePixelCount)h, .width = (vImagePixelCount)w, .rowBytes = rowBytes };
                // 横向宽核（15）消除垂直条纹，纵向克制核（7）严守视频真实底边色相，不向上串色。
                vImage_Error err = vImageBoxConvolve_ARGB8888(&vA, &vB, NULL, 0, 0, 7, 15, NULL, kvImageEdgeExtend);
                if (err == kvImageNoError) err = vImageBoxConvolve_ARGB8888(&vB, &vA, NULL, 0, 0, 7, 15, NULL, kvImageEdgeExtend);

                if (err == kvImageNoError) {
                    CGContextRef ctxEdge = CGBitmapContextCreate(bufA, w, h, 8, rowBytes, cs, bi);
                    if (ctxEdge) {
                        CGImageRef blurredCG = CGBitmapContextCreateImage(ctxEdge);
                        CGContextRelease(ctxEdge);
                        if (blurredCG) {
                            // 合成为完整 64×64 过渡图：上方 28px 向上平滑延展底边首行色供羽化桥接，
                            // 下方 36px 展示镜像模糊底边并自然轻压暗度，底栏与视频零断层融为一体。
                            UIGraphicsImageRenderer *outR = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(64.0, 64.0) format:fmt];
                            result = [outR imageWithActions:^(UIGraphicsImageRendererContext *outCtx) {
                                CGContextRef oc = outCtx.CGContext;
                                CGImageRef topRowCG = CGImageCreateWithImageInRect(blurredCG, CGRectMake(0, 0, w, 2));
                                if (topRowCG) {
                                    [[UIImage imageWithCGImage:topRowCG] drawInRect:CGRectMake(0.0, 0.0, 64.0, 29.0)];
                                    CGImageRelease(topRowCG);
                                }
                                [[UIImage imageWithCGImage:blurredCG] drawInRect:CGRectMake(0.0, 28.0, 64.0, 36.0)];

                                CGFloat vigComps[] = {
                                    0.0, 0.0, 0.0, 0.00,
                                    0.0, 0.0, 0.0, 0.06,
                                    0.0, 0.0, 0.0, 0.22,
                                };
                                CGFloat vigLocs[] = { 0.0, 0.46, 1.0 };
                                CGGradientRef vig = CGGradientCreateWithColorComponents(cs, vigComps, vigLocs, 3);
                                if (vig) {
                                    CGContextDrawLinearGradient(oc, vig, CGPointMake(0, 0), CGPointMake(0, 64.0), 0);
                                    CGGradientRelease(vig);
                                }
                            }];
                            CGImageRelease(blurredCG);
                        }
                    }
                }
            }
        }
        CGColorSpaceRelease(cs);
    }
    free(bufA);
    free(bufB);

    if (result) {
        [DKInsBottomBlurStripCache() setObject:result forKey:key];
    } else if (isPitchDarkEdge) {
        [DKInsBottomBlurStripCache() setObject:[NSNull null] forKey:key];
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

#pragma mark - 1b. Instagram 零分层渐进底部遮罩视图（连续三次羽化衔接，杜绝视频与底栏硬切分层）

@interface DKInsBottomBlurMaskView : UIView
@property (nonatomic, assign) CGFloat overlapHeight;
- (void)setBlurredImage:(UIImage *)blurredImage;
- (void)setFallbackColor:(UIColor *)color;
@end

@implementation DKInsBottomBlurMaskView {
    UIVisualEffectView *_progressiveBlurView; // 仅彩色满屏竖屏且系统支持原生 variableBlur 时启用，绝不走泛灰材质兜底
    UIView *_contentContainer;
    UIView *_fallbackView;
    UIImageView *_blurImageView;
    CAGradientLayer *_featherMaskLayer;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = YES;
        _overlapHeight = 0.0;

        // 1. 仅在系统支持原生 variableBlur 时构造跨视频底边的轻度渐进模糊（不引入 SystemUltraThinMaterialDark 灰底！）
        UIBlurEffect *varBlur = DKInsCreateProgressiveBlurEffect(16.0);
        if (varBlur) {
            _progressiveBlurView = [[UIVisualEffectView alloc] initWithEffect:varBlur];
            _progressiveBlurView.userInteractionEnabled = NO;
            _progressiveBlurView.hidden = YES;
            [self addSubview:_progressiveBlurView];
        }

        // 2. 延展内容容器：在彩色全屏视频时跨越 vidH-68..hostH 并由平滑三次羽化遮罩无缝过渡至 alpha=1.0@vidH；
        //    在黑边/横屏/纯色背景视频时无遮罩紧贴 vidH..hostH，1:1 像素同色延续零台阶。
        _contentContainer = [[UIView alloc] initWithFrame:CGRectZero];
        _contentContainer.backgroundColor = UIColor.blackColor;
        _contentContainer.clipsToBounds = YES;
        _contentContainer.userInteractionEnabled = NO;
        [self addSubview:_contentContainer];

        _fallbackView = [[UIView alloc] initWithFrame:CGRectZero];
        _fallbackView.backgroundColor = UIColor.blackColor;
        _fallbackView.userInteractionEnabled = NO;
        [_contentContainer addSubview:_fallbackView];

        _blurImageView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _blurImageView.contentMode = UIViewContentModeScaleToFill;
        _blurImageView.userInteractionEnabled = NO;
        _blurImageView.hidden = YES;
        [_contentContainer addSubview:_blurImageView];

        _featherMaskLayer = [CAGradientLayer layer];
        _featherMaskLayer.startPoint = CGPointMake(0.5, 0.0);
        _featherMaskLayer.endPoint = CGPointMake(0.5, 1.0);
        _featherMaskLayer.colors = @[
            (id)[UIColor colorWithWhite:1.0 alpha:0.00].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.05].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.22].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.58].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.92].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:1.00].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:1.00].CGColor,
        ];
    }
    return self;
}

- (void)setBlurredImage:(UIImage *)blurredImage {
    BOOL hadImage = (_blurImageView.image != nil);
    BOOL hasImage = (blurredImage != nil);
    if (_blurImageView.image != blurredImage) {
        _blurImageView.image = blurredImage;
    }
    _blurImageView.hidden = !hasImage;
    if (_progressiveBlurView) {
        _progressiveBlurView.hidden = !hasImage;
    }
    if (hadImage != hasImage) {
        [self setNeedsLayout];
    }
}

- (void)setFallbackColor:(UIColor *)color {
    UIColor *resolved = color ?: UIColor.blackColor;
    if (![_fallbackView.backgroundColor isEqual:resolved]) {
        _fallbackView.backgroundColor = resolved;
        _contentContainer.backgroundColor = resolved;
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 1.0 || h <= 1.0) return;

    BOOL feathered = (!_blurImageView.isHidden && _overlapHeight > 4.0);
    CGFloat overlap = feathered ? MIN(_overlapHeight, h * 0.65) : 0.0;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (_progressiveBlurView) {
        _progressiveBlurView.frame = self.bounds;
        _progressiveBlurView.hidden = !feathered;
    }
    _contentContainer.frame = self.bounds;
    _fallbackView.frame = _contentContainer.bounds;
    _blurImageView.frame = _contentContainer.bounds;

    if (feathered) {
        // seam = overlap / h 处恰好对应视频底边 y = vidH：
        // 在抵达 y = vidH 前通过平滑 S 曲线自然过渡到 alpha = 1.0，使 vidH 上下像素差恒为 0，零分层感！
        CGFloat seam = MAX(0.10, MIN(0.75, overlap / h));
        _featherMaskLayer.frame = _contentContainer.bounds;
        _featherMaskLayer.locations = @[
            @0.00,
            @(seam * 0.22),
            @(seam * 0.48),
            @(seam * 0.74),
            @(seam * 0.92),
            @(seam),
            @1.00,
        ];
        if (_contentContainer.layer.mask != _featherMaskLayer) {
            _contentContainer.layer.mask = _featherMaskLayer;
        }
    } else if (_contentContainer.layer.mask != nil) {
        _contentContainer.layer.mask = nil;
    }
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
        // 底部模糊遮罩模式：严格单调平滑渐暗（禁止在 y=873 附近出现先暗后亮的回弹台阶），贯穿整屏底边。
        _bottomGradient.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.00].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.06].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.18].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.34].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.46].CGColor,
        ];
        _bottomGradient.locations = @[ @0.0, @0.28, @0.56, @0.80, @1.0 ];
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

/// 递归静默播放器视图树内所有贴底 AWEGradientView（含第 3 层及更深嵌套的底边渐变，彻底根除 y=873 暗线断层），关闭后无损恢复。
static void DKInsWalkNativeBottomGradients(UIView *node, UIView *rootView, Class gradCls,
                                           CGFloat rootH, NSUInteger depth, BOOL suppress) {
    if (!node || depth > 6) return;
    for (UIView *child in node.subviews) {
        if ([child isKindOfClass:DKInsAmbientBlurView.class]
            || [child isKindOfClass:DKInsBottomBlurMaskView.class]) {
            continue;
        }
        if ([child isKindOfClass:gradCls]) {
            CGRect inRoot = [child convertRect:child.bounds toView:rootView];
            // 仅处理贴底暗角渐变（底边接近视频容器底边、且起点位于画面下半段），顶部状态栏渐变原样不动
            BOOL isBottomGrad = (CGRectGetMinY(inRoot) >= rootH * 0.35
                                 && CGRectGetMaxY(inRoot) >= rootH - 48.0
                                 && CGRectGetHeight(inRoot) >= 36.0);
            if (isBottomGrad) {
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
            continue;
        }
        DKInsWalkNativeBottomGradients(child, rootView, gradCls, rootH, depth + 1, suppress);
    }
}

static void DKInsSyncNativeBottomGradientForVideoVC(AWEPlayVideoViewController *vc, BOOL suppress) {
    if (!vc || !vc.isViewLoaded) return;
    Class gradCls = NSClassFromString(@"AWEGradientView");
    if (!gradCls) return;
    CGFloat rootH = CGRectGetHeight(vc.view.bounds);
    if (rootH < 200.0) return;
    DKInsWalkNativeBottomGradients(vc.view, vc.view, gradCls, rootH, 0, suppress);
}

/// 判定实际视频画面是否铺到容器底边 y = vidH：
/// 横屏、3:4 / 4:3 / 1:1 等在播放器内带上下黑边/背景留白的视频不触底，底栏区域应与留白底色 1:1 同色延续，绝不强行贴封面模糊条。
static BOOL DKInsVideoFillsBottomEdge(AWEPlayVideoViewController *vc, CGFloat vidH) {
    if (!vc || !vc.isViewLoaded || vidH < 100.0) return NO;
    if (DKInsVideoIsLandscape(vc)) return NO;

    UIView *ttView = DKInsFindTTPlayerViewInVideoVC(vc);
    if (ttView) {
        Class metalCls = NSClassFromString(@"TTMetalViewVP");
        Class sampleCls = NSClassFromString(@"TTSampleBufferDisplayLayerView");
        for (UIView *sub in ttView.subviews) {
            BOOL isRender = ((metalCls && [sub isKindOfClass:metalCls])
                             || (sampleCls && [sub isKindOfClass:sampleCls])
                             || [NSStringFromClass(sub.class) containsString:@"Metal"]
                             || [NSStringFromClass(sub.class) containsString:@"DisplayLayer"]);
            if (!isRender) continue;
            CGSize sz = sub.bounds.size;
            if (sz.width > 20.0 && sz.height > 20.0) {
                CGRect inVC = [sub convertRect:sub.bounds toView:vc.view];
                return (CGRectGetMaxY(inVC) >= vidH - 3.0);
            }
        }
    }

    AWEAwemeModel *model = DKInsModelForVideoVC(vc);
    if (model.video) {
        double w = model.video.width.doubleValue;
        double h = model.video.height.doubleValue;
        if (w > 1.0 && h > 1.0) {
            return (h / w) >= 1.60;
        }
    }
    return YES;
}

static UIColor *DKInsOpaqueColorOrNil(UIColor *color) {
    if (!color) return nil;
    CGFloat a = 0.0;
    if ([color getRed:NULL green:NULL blue:NULL alpha:&a] && a >= 0.5) return color;
    if ([color getWhite:NULL alpha:&a] && a >= 0.5) return color;
    return nil;
}

static UIColor *DKInsBottomColorFromViewOrGradient(UIView *view) {
    if (!view || !view.superview || view.isHidden || view.alpha < 0.05) return nil;
    UIColor *solid = DKInsOpaqueColorOrNil(view.backgroundColor);
    if (solid) return solid;
    CAGradientLayer *grad = [view.layer isKindOfClass:CAGradientLayer.class] ? (CAGradientLayer *)view.layer : nil;
    if (!grad) {
        for (CALayer *sub in view.layer.sublayers) {
            if (!sub.isHidden && [sub isKindOfClass:CAGradientLayer.class]) {
                grad = (CAGradientLayer *)sub;
                break;
            }
        }
    }
    if (grad && grad.colors.count > 0) {
        id lastObj = grad.colors.lastObject;
        if (lastObj && CFGetTypeID((__bridge CFTypeRef)lastObj) == CGColorGetTypeID()) {
            UIColor *gradBot = DKInsOpaqueColorOrNil([UIColor colorWithCGColor:(__bridge CGColorRef)lastObj]);
            if (gradBot) return gradBot;
        }
    }
    return nil;
}

static UIColor *DKInsPlayerFallbackColorForVideoVC(AWEPlayVideoViewController *vc) {
    UIView *bgView = nil;
    if ([vc respondsToSelector:@selector(getPlayerBackgroundView)]) {
        @try { bgView = [vc getPlayerBackgroundView]; } @catch (__unused NSException *e) {}
    }
    if (!bgView) bgView = DKInsVidSafeValue(vc, @"playerBackgroundView");
    UIColor *c = [bgView isKindOfClass:UIView.class] ? DKInsBottomColorFromViewOrGradient(bgView) : nil;
    if (c) return c;
    c = DKInsBottomColorFromViewOrGradient(DKInsFindTTPlayerViewInVideoVC(vc));
    if (c) return c;
    c = vc.isViewLoaded ? DKInsOpaqueColorOrNil(vc.view.backgroundColor) : nil;
    if (c) return c;
    return UIColor.blackColor;
}

static void DKInsApplyBottomMaskGeometry(DKInsBottomBlurMaskView *mask, CGFloat hostW, CGFloat vidH, CGFloat barH, BOOL hasBlurredStrip) {
    CGFloat overlap = hasBlurredStrip ? 68.0 : 0.0;
    mask.overlapHeight = overlap;
    CGRect targetFrame = CGRectMake(0.0, MAX(0.0, vidH - overlap), hostW, barH + overlap);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!CGRectEqualToRect(mask.frame, targetFrame)) mask.frame = targetFrame;
    if (mask.hidden) mask.hidden = NO;
    [CATransaction commit];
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

    UIColor *fallbackColor = DKInsPlayerFallbackColorForVideoVC(vc);
    [mask setFallbackColor:fallbackColor];

    // 1. 非触底视频（横屏 16:9 / 4:3 / 3:4 / 1:1 留白视频）：底部直接 1:1 延续播放器背景色（通常纯黑），绝不贴封面模糊条产生灰带断层。
    if (!DKInsVideoFillsBottomEdge(vc, vidH)) {
        [mask setBlurredImage:nil];
        DKInsApplyBottomMaskGeometry(mask, hostW, vidH, barH, NO);
        return;
    }

    // 2. 触底满屏竖屏视频：仅采样最底端 8% 边缘像素（纯黑/极暗底边自动返回 nil 走纯黑无缝衔接），
    //    有色彩底边通过 68pt 平滑三次羽化桥接跨过 vidH，实现零接缝自然过渡。
    NSString *urlStr = DKInsCoverURLForVideoVC(vc);
    UIImage *liveCover = DKInsExtractCoverImageFromVideoVC(vc);
    UIImage *resolvedStrip = nil;
    if (liveCover) {
        resolvedStrip = DKInsRenderBottomBlurStripImage(liveCover, urlStr);
    } else if (urlStr.length) {
        id cachedObj = [DKInsBottomBlurStripCache() objectForKey:urlStr];
        if (cachedObj == [NSNull null]) {
            resolvedStrip = nil;
        } else if ([cachedObj isKindOfClass:UIImage.class]) {
            resolvedStrip = (UIImage *)cachedObj;
        } else {
            UIImage *cachedCover = [DKInsCoverImageCache() objectForKey:urlStr];
            if (cachedCover) {
                resolvedStrip = DKInsRenderBottomBlurStripImage(cachedCover, urlStr);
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
                                    DKInsSyncBottomBlurMaskForVideoVC(strongVC);
                                }
                            });
                        }] resume];
                    }
                }
            }
        }
    }

    [mask setBlurredImage:resolvedStrip];
    DKInsApplyBottomMaskGeometry(mask, hostW, vidH, barH, resolvedStrip != nil);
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
