//
//  DKInstagramVideoLayout.xm
//  DYKiller / Dye
//
//  第三阶段：Instagram Reels 视频全屏、横屏模糊背景填充、顶部/底部透明渐变压暗与隐藏「全屏观看」。
//   - 竖屏视频：复用 Dye 视频全屏与满高表逻辑，从顶部状态栏铺满至底部安全区；
//   - 横屏视频：保持完整前景画面（绝不拉伸），重置抖音为「全屏观看」上移的 -31pt 偏移，
//     并在底层挂载真实视频封面驱动的模糊环境背景（UIBlurEffect + 微暗压层），彻底消除上下大面积死黑空白；
//   - 顶部与底部渐变压暗层（CAGradientLayer，不阻断触摸、不影响视频画质），保证白色文字恒定清晰。
//

#import "DKInstagramStyle.h"
#import "DKUtils.h"
#import "DKVideoFeedTable.h"
#import "DouyinHeaders.h"

#import <Accelerate/Accelerate.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <math.h>
#import <stdlib.h>

static char kDKInsAmbientBlurKey;
static char kDKInsBottomBlurMaskKey;
static char kDKInsBottomBlurCoverURLKey;
static char kDKInsScrimViewKey;
static char kDKInsCoverURLKey;

static NSHashTable<AWEPlayVideoViewController *> *gInsVideoControllers;
static NSHashTable<AWEPlayInteractionViewController *> *gInsInteractionControllers;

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

// 从视频真实封面裁剪底部 28% 并沿底边垂直镜像，再用 Accelerate vImage 三遍盒式卷积做平滑高斯模糊，
// 1:1 复刻 Instagram Reels 底部同色系柔和模糊遮罩（无黑边、无暗角、耗时 < 0.3ms）。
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
        CGFloat drawH = (CGFloat)h / 0.28;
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

#pragma mark - 1b. Instagram 底部模糊遮罩视图（保持原生未裁切视频比例时无缝延展底栏区域）

@interface DKInsBottomBlurMaskView : UIView
@property (nonatomic, assign) CGFloat featherHeight;
- (void)setBlurredImage:(UIImage *)blurredImage;
- (void)setFallbackColor:(UIColor *)color;
@end

@implementation DKInsBottomBlurMaskView {
    UIView *_fallbackView;
    UIImageView *_blurImageView;
    CAGradientLayer *_alphaMaskLayer;
    CAGradientLayer *_softTintLayer;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = YES;
        _featherHeight = 24.0;

        _fallbackView = [[UIView alloc] initWithFrame:CGRectZero];
        _fallbackView.backgroundColor = [UIColor colorWithRed:24.0 / 255.0 green:24.0 / 255.0 blue:28.0 / 255.0 alpha:1.0];
        _fallbackView.userInteractionEnabled = NO;
        [self addSubview:_fallbackView];

        _blurImageView = [[UIImageView alloc] initWithFrame:self.bounds];
        _blurImageView.contentMode = UIViewContentModeScaleToFill;
        _blurImageView.userInteractionEnabled = NO;
        [self addSubview:_blurImageView];

        _alphaMaskLayer = [CAGradientLayer layer];
        _alphaMaskLayer.startPoint = CGPointMake(0.5, 0.0);
        _alphaMaskLayer.endPoint = CGPointMake(0.5, 1.0);
        _alphaMaskLayer.colors = @[
            (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.62].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:1.0].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:1.0].CGColor,
        ];
        _blurImageView.layer.mask = _alphaMaskLayer;

        _softTintLayer = [CAGradientLayer layer];
        _softTintLayer.startPoint = CGPointMake(0.5, 0.0);
        _softTintLayer.endPoint = CGPointMake(0.5, 1.0);
        _softTintLayer.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.0].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.10].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.18].CGColor,
        ];
        _softTintLayer.locations = @[ @0.0, @0.38, @1.0 ];
        [self.layer addSublayer:_softTintLayer];
    }
    return self;
}

- (void)setBlurredImage:(UIImage *)blurredImage {
    if (_blurImageView.image != blurredImage) {
        _blurImageView.image = blurredImage;
    }
}

- (void)setFallbackColor:(UIColor *)color {
    UIColor *resolved = color ?: [UIColor colorWithRed:24.0 / 255.0 green:24.0 / 255.0 blue:28.0 / 255.0 alpha:1.0];
    if (![_fallbackView.backgroundColor isEqual:resolved]) {
        _fallbackView.backgroundColor = resolved;
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 1.0 || h <= 1.0) return;

    CGFloat feather = MIN(MAX(12.0, _featherHeight), h * 0.45);
    CGFloat midLoc = (feather * 0.65) / h;
    CGFloat opaqueLoc = MIN(0.95, (feather + 1.0) / h);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _fallbackView.frame = CGRectMake(0.0, feather, w, MAX(0.0, h - feather));
    _blurImageView.frame = self.bounds;
    _alphaMaskLayer.frame = self.bounds;
    _alphaMaskLayer.locations = @[ @0.0, @(midLoc), @(opaqueLoc), @1.0 ];
    _softTintLayer.frame = self.bounds;
    [CATransaction commit];
}

@end

#pragma mark - 2. 顶部与底部透明至深色渐变压暗层

@interface DKInsScrimOverlayView : UIView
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
            (id)[UIColor colorWithWhite:0.0 alpha:0.46].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.18].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.0].CGColor,
        ];
        _topGradient.locations = @[ @0.0, @0.55, @1.0 ];
        _topGradient.startPoint = CGPointMake(0.5, 0.0);
        _topGradient.endPoint = CGPointMake(0.5, 1.0);
        [self.layer addSublayer:_topGradient];

        _bottomGradient = [CAGradientLayer layer];
        _bottomGradient.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.0].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.26].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.64].CGColor,
        ];
        _bottomGradient.locations = @[ @0.0, @0.46, @1.0 ];
        _bottomGradient.startPoint = CGPointMake(0.5, 0.0);
        _bottomGradient.endPoint = CGPointMake(0.5, 1.0);
        [self.layer addSublayer:_bottomGradient];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 1.0 || h <= 1.0) return;

    CGFloat topSafe = self.safeAreaInsets.top;
    CGFloat topH = MAX(124.0, topSafe + 74.0);
    CGFloat botH = MIN(h * 0.42, 268.0);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _topGradient.frame = CGRectMake(0.0, 0.0, w, topH);
    _bottomGradient.frame = CGRectMake(0.0, h - botH, w, botH);
    [CATransaction commit];
}

@end

#pragma mark - 3. 横屏判定与封面取图

static AWEAwemeModel *DKInsModelForVideoVC(AWEPlayVideoViewController *vc) {
    id model = DKInsVidSafeValue(vc, @"model");
    if (!model) model = DKInsVidSafeValue(vc.parentViewController, @"model");
    return [model isKindOfClass:%c(AWEAwemeModel)] ? model : nil;
}

static BOOL DKInsVideoIsLandscape(AWEPlayVideoViewController *vc) {
    AWEAwemeModel *model = DKInsModelForVideoVC(vc);
    if (model.video) {
        double w = model.video.width.doubleValue;
        double h = model.video.height.doubleValue;
        if (w > 1.0 && h > 1.0) return (w / h) > 1.05;
    }
    // 兜底检查实际视频渲染层 TTSampleBufferDisplayLayerView 尺寸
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
    // 扫描封面容器内的首个有图 UIImageView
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

static NSString *DKInsCoverURLForVideoVC(AWEPlayVideoViewController *vc) {
    AWEAwemeModel *model = DKInsModelForVideoVC(vc);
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
    if (!DKInstagramBottomBlurMaskActive() || isImagePost || !cellHost || !mergeView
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

    CGFloat feather = 24.0;
    mask.featherHeight = feather;
    CGRect targetFrame = CGRectMake(0.0, MAX(0.0, vidH - feather), hostW, barH + feather);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!CGRectEqualToRect(mask.frame, targetFrame)) mask.frame = targetFrame;
    if (mask.hidden) mask.hidden = NO;
    [CATransaction commit];

    // 同步底色兜底（横屏/3:4 视频的智能背景色）与真实封面高斯模糊底条
    UIView *bgView = DKInsVidSafeValue(vc, @"playerBackgroundView");
    if ([bgView isKindOfClass:UIView.class] && bgView.backgroundColor) {
        [mask setFallbackColor:bgView.backgroundColor];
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
                                    UIImage *blurred = DKInsRenderBottomBlurStripImage(img, urlStr);
                                    if (blurred) [strongMask setBlurredImage:blurred];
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

    DKInsSyncBottomBlurMaskForVideoVC(vc);

    UIView *root = vc.view;
    DKInsAmbientBlurView *blur = objc_getAssociatedObject(vc, &kDKInsAmbientBlurKey);
    BOOL active = DKInstagramVideoFullscreenActive();
    BOOL landscape = active && DKInsVideoIsLandscape(vc);

    // 横屏视频在隐藏「全屏观看」后，消除抖音原生把 TTPlayerView 上移 -31.35pt 的偏移，让前景视频居中无黑块。
    if (landscape) {
        Class ttCls = NSClassFromString(@"TTPlayerView");
        if (ttCls) {
            for (UIView *sub in root.subviews) {
                if ([sub isKindOfClass:ttCls]) {
                    sub.backgroundColor = UIColor.clearColor;
                    if (fabs(sub.frame.origin.y) > 0.5 && fabs(sub.frame.origin.y) < 80.0
                        && fabs(sub.frame.size.height - root.bounds.size.height) < 2.0) {
                        CGRect f = sub.frame;
                        f.origin.y = 0.0;
                        sub.frame = f;
                    }
                    break;
                }
            }
        }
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

        UIImage *liveCover = DKInsExtractCoverImageFromVideoVC(vc);
        if (liveCover) {
            [blur setCoverImage:liveCover];
        } else {
            NSString *urlStr = DKInsCoverURLForVideoVC(vc);
            if (urlStr.length) {
                UIImage *cached = [DKInsCoverImageCache() objectForKey:urlStr];
                if (cached) {
                    [blur setCoverImage:cached];
                } else {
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
    if (active) {
        if (!scrim) {
            scrim = [[DKInsScrimOverlayView alloc] initWithFrame:root.bounds];
            objc_setAssociatedObject(vc, &kDKInsScrimViewKey, scrim, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (scrim.superview != root) [root insertSubview:scrim atIndex:0];
        else if (root.subviews.firstObject != scrim) [root sendSubviewToBack:scrim];
        // 渐变压暗层覆盖交互层；若开启「底部模糊遮罩」，严格止步于原生视频底边（不压暗底栏模糊遮罩）。
        CGRect targetFrame = root.bounds;
        if (!DKInstagramBottomBlurMaskActive()) {
            CGFloat screenH = CGRectGetHeight(root.window ? root.window.bounds : UIScreen.mainScreen.bounds);
            if (screenH > CGRectGetHeight(targetFrame)) {
                targetFrame.size.height = screenH;
            }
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
