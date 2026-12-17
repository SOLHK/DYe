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
#import "DKInsPortalMirrorView.h"
#import "DKInstagramHDR.h"
#import "DKInstagramAuthorView.h"
#import "DKInstagramVariableBlurView.h"
#import "DKUtils.h"
#import "DKVideoFeedTable.h"
#import "DKViewAdjust.h"
#import "DKVideoFullscreen.h"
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
static char kDKSearchGradientKey;
static char kDKInsNativeGradOrigHiddenKey;
static char kDKInsSceneExposureKey;
static char kDKInsPendingExposureKey;
static char kDKInsVideoLayoutPendingKey;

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

// Drawing even a 16x16 thumbnail can trigger full cover decoding.
static CGFloat DKInsEstimateImageLuminance(CGImageRef image) {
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
            CGContextDrawImage(ctx, CGRectMake(0, 0, side, side), image);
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

    return lum;
}

// 仅作为首帧 Metal 画布尚未就绪时的瞬时兜底底图（严格限定在 y >= vidH 区域，绝不覆盖上方实时视频，也不烘焙黑边暗角）。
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
        CGFloat drawH = (CGFloat)h / 0.12;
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
            if (avgEdgeLum < 0.035) {
                isPitchDarkEdge = YES;
            } else {
                vImage_Buffer vA = { .data = bufA, .height = (vImagePixelCount)h, .width = (vImagePixelCount)w, .rowBytes = rowBytes };
                vImage_Buffer vB = { .data = bufB, .height = (vImagePixelCount)h, .width = (vImagePixelCount)w, .rowBytes = rowBytes };
                vImage_Error err = vImageBoxConvolve_ARGB8888(&vA, &vB, NULL, 0, 0, 7, 13, NULL, kvImageEdgeExtend);
                if (err == kvImageNoError) err = vImageBoxConvolve_ARGB8888(&vB, &vA, NULL, 0, 0, 7, 13, NULL, kvImageEdgeExtend);

                if (err == kvImageNoError) {
                    CGContextRef ctxEdge = CGBitmapContextCreate(bufA, w, h, 8, rowBytes, cs, bi);
                    if (ctxEdge) {
                        CGImageRef blurredCG = CGBitmapContextCreateImage(ctxEdge);
                        CGContextRelease(ctxEdge);
                        if (blurredCG) {
                            result = [UIImage imageWithCGImage:blurredCG scale:1.0 orientation:UIImageOrientationUp];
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
    SEL getter = NSSelectorFromString(key);
    return [obj respondsToSelector:getter] ? ((id (*)(id, SEL))objc_msgSend)(obj, getter) : nil;
}

#pragma mark - 1. 横屏模糊环境背景视图

// The ambient layer only displays a static cover. Crop and blur a small
// bitmap once instead of moving two full-screen backdrop filters per swipe.
static UIImage *DKInsAmbientImage(UIImage *cover, CGSize size) {
    if (cover.size.width <= 1.0 || cover.size.height <= 1.0) return nil;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = 1.0;
    format.opaque = YES;
    format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    __block BOOL blurred = NO;
    UIImage *result = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGFloat scale = MAX(size.width / cover.size.width, size.height / cover.size.height);
        CGFloat w = cover.size.width * scale, h = cover.size.height * scale;
        [cover drawInRect:CGRectMake((size.width - w) * 0.5, (size.height - h) * 0.5, w, h)];
        CGContextRef cg = context.CGContext;
        if (CGBitmapContextGetBitsPerPixel(cg) != 32) return;
        vImage_Buffer pixels = { CGBitmapContextGetData(cg), CGBitmapContextGetHeight(cg),
                                 CGBitmapContextGetWidth(cg), CGBitmapContextGetBytesPerRow(cg) };
        vImage_Buffer temp = pixels;
        temp.data = malloc(pixels.rowBytes * pixels.height);
        if (!temp.data) return;
        vImage_Error err = vImageBoxConvolve_ARGB8888(&pixels, &temp, NULL, 0, 0, 17, 17, NULL, kvImageEdgeExtend);
        if (err == kvImageNoError) err = vImageBoxConvolve_ARGB8888(&temp, &pixels, NULL, 0, 0, 17, 17, NULL, kvImageEdgeExtend);
        free(temp.data);
        blurred = err == kvImageNoError;
        CGContextSetGrayFillColor(cg, 0.025, 0.68);
        CGContextFillRect(cg, (CGRect){CGPointZero, size});
    }];
    return blurred ? result : nil;
}

@interface DKInsAmbientBlurView : UIView
- (void)updateCover:(UIImage *)cover url:(NSString *)urlString itemID:(NSString *)itemID;
- (void)clearCover;
@end

@implementation DKInsAmbientBlurView {
    NSString *_coverKey;
    __weak UIImage *_source;
    NSURLSessionDataTask *_request;
    NSUInteger _generation;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.clipsToBounds = YES;
        self.backgroundColor = [UIColor colorWithWhite:0.05 alpha:1.0];
        self.layer.contentsGravity = kCAGravityResizeAspectFill;
    }
    return self;
}

- (void)clearCover {
    ++_generation;
    [_request cancel];
    _request = nil;
    _source = nil;
    _coverKey = nil;
    self.layer.contents = nil;
}

- (void)updateCover:(UIImage *)cover url:(NSString *)urlString itemID:(NSString *)itemID {
    CGSize bounds = self.bounds.size;
    if (bounds.width < 1.0 || bounds.height < 1.0) return;
    CGFloat ratio = 192.0 / MAX(bounds.width, bounds.height);
    CGSize size = CGSizeMake(MAX(1, round(bounds.width * ratio)), MAX(1, round(bounds.height * ratio)));
    NSString *identity = urlString.length ? urlString : itemID;
    NSString *key = identity.length ? [NSString stringWithFormat:@"%.0fx%.0f/%@", size.width, size.height, identity] : nil;
    BOOL same = key ? [key isEqualToString:_coverKey] : (!_coverKey && cover && cover == _source);
    if (same && (!cover || _source == cover)) return;
    if (!same) [self clearCover];
    if (!cover && !urlString.length) return;

    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 24;
        queue = dispatch_queue_create("com.dye.reels.ambient", DISPATCH_QUEUE_SERIAL);
    });
    [_request cancel];
    _request = nil;
    _coverKey = key;
    _source = cover;
    NSUInteger generation = ++_generation;
    UIImage *cached = key && !same ? [cache objectForKey:key] : nil;
    if (cached) {
        self.layer.contents = (__bridge id)cached.CGImage;
        return;
    }

    __weak typeof(self) weakSelf = self;
    void (^render)(UIImage *) = ^(UIImage *source) {
        dispatch_async(queue, ^{
            UIImage *image = DKInsAmbientImage(source, size);
            dispatch_async(dispatch_get_main_queue(), ^{
                DKInsAmbientBlurView *view = weakSelf;
                if (!view || view->_generation != generation) return;
                view->_request = nil;
                if (!image) return;
                if (key) [cache setObject:image forKey:key];
                view.layer.contents = (__bridge id)image.CGImage;
            });
        });
    };
    if (cover) {
        render(cover);
    } else {
        NSURL *url = [NSURL URLWithString:urlString];
        if (!url) return;
        _request = [NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *data, __unused NSURLResponse *response, NSError *error) {
            if (error.code == NSURLErrorCancelled) return;
            render(!error && data.length ? [UIImage imageWithData:data] : nil);
        }];
        [_request resume];
    }
}

- (void)dealloc {
    [_request cancel];
}
@end

#pragma mark - 1b. Instagram 120Hz 实时镜像 + 顶层原生渐进模糊遮罩（彻底根除视频底边硬切分层）

@implementation DKInsPortalMirrorView {
    BOOL _portalSupported;
}

+ (Class)layerClass {
    static Class sCls = Nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sCls = NSClassFromString(@"CAPortalLayer");
    });
    return sCls ?: CALayer.class;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        Class portalCls = NSClassFromString(@"CAPortalLayer");
        _portalSupported = (portalCls != Nil && [self.layer isKindOfClass:portalCls]);
        if (_portalSupported) {
            @try {
                [self.layer setValue:@NO forKey:@"hidesSourceLayer"];
                [self.layer setValue:@YES forKey:@"matchesOpacity"];
                [self.layer setValue:@NO forKey:@"matchesPosition"];
                [self.layer setValue:@NO forKey:@"matchesTransform"];
                if ([self.layer respondsToSelector:NSSelectorFromString(@"setAllowsBackdropGroups:")]) {
                    [self.layer setValue:@YES forKey:@"allowsBackdropGroups"];
                }
            } @catch (__unused NSException *e) {
                _portalSupported = NO;
            }
        }
    }
    return self;
}

- (void)setSourceView:(UIView *)sourceView {
    if (_sourceView == sourceView) return;
    _sourceView = sourceView;
    if (!_portalSupported) return;
    @try {
        [self.layer setValue:sourceView.layer forKey:@"sourceLayer"];
    } @catch (__unused NSException *e) {
        _portalSupported = NO;
    }
}

- (void)clearPortal {
    _sourceView = nil;
    if (_portalSupported) {
        @try { [self.layer setValue:nil forKey:@"sourceLayer"]; } @catch (__unused NSException *e) {}
    }
}

- (void)dealloc {
    [self clearPortal];
}

@end

@interface DKInsBottomBlurMaskView : UIView
@property (nonatomic, assign) CGFloat overlapHeight;
@property (nonatomic, assign) BOOL liveBlurActive;
- (void)setMirrorSourceView:(UIView *)sourceView sourceRectInHost:(CGRect)sourceRectInHost;
- (void)setFallbackCoverImage:(UIImage *)blurredImage;
- (void)setFallbackColor:(UIColor *)color;
- (void)teardownPortal;
@end

@implementation DKInsBottomBlurMaskView {
    UIView *_mirrorContainer;           // 严格位于 y = vidH..hostH（绝不侵入上方实时画面）
    UIView *_fallbackView;
    UIImageView *_fallbackCoverView;    // 仅作为 Metal 帧尚未上屏时的首帧兜底，位于 CAPortalLayer 之下
    DKInsPortalMirrorView *_portalView; // 120Hz GPU 零拷贝实时垂直镜像视频底缘
    DKInstagramVariableBlurView *_variableBlurView; // 置顶横跨 [vidH - overlap .. hostH]，光学融合折缝与视频边缘
    CGRect _sourceRectInHost;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = YES;
        _overlapHeight = 0.0;
        _liveBlurActive = NO;

        _mirrorContainer = [[UIView alloc] initWithFrame:CGRectZero];
        _mirrorContainer.backgroundColor = UIColor.blackColor;
        _mirrorContainer.clipsToBounds = YES;
        _mirrorContainer.userInteractionEnabled = NO;
        [self addSubview:_mirrorContainer];

        _fallbackView = [[UIView alloc] initWithFrame:CGRectZero];
        _fallbackView.backgroundColor = UIColor.blackColor;
        _fallbackView.userInteractionEnabled = NO;
        [_mirrorContainer addSubview:_fallbackView];

        _fallbackCoverView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _fallbackCoverView.contentMode = UIViewContentModeScaleToFill;
        _fallbackCoverView.userInteractionEnabled = NO;
        _fallbackCoverView.hidden = YES;
        [_mirrorContainer addSubview:_fallbackCoverView];

        _portalView = [[DKInsPortalMirrorView alloc] initWithFrame:CGRectZero];
        _portalView.hidden = YES;
        [_mirrorContainer addSubview:_portalView];

        // 顶层纯光学渐进模糊：顶部 0px（C2 零导数起雾，无上边界线）→ 跨过 vidH 处 18~20px 抹平镜像折线 → 底栏背后 26px 柔光
        // 2.0.7：对齐 Instagram Reels——模糊只在文案与进度条下方起雾，强度减淡（半径 26→15），
        // 曲线更缓（指数 1.62）、爬坡更长，让视频底缘到底栏背后是一段自然的薄雾而不是一块模糊带。
        _variableBlurView = [[DKInstagramVariableBlurView alloc] initWithFrame:CGRectZero];
        _variableBlurView.direction = DKInstagramBlurDirectionBottomToTop;
        _variableBlurView.blurRadius = 15.0;
        _variableBlurView.curveExponent = 1.62;
        _variableBlurView.rampSpan = 0.78;
        _variableBlurView.hidden = YES;
        [self addSubview:_variableBlurView];
    }
    return self;
}

- (void)setMirrorSourceView:(UIView *)sourceView sourceRectInHost:(CGRect)sourceRectInHost {
    _sourceRectInHost = sourceRectInHost;
    BOOL hasLive = (_liveBlurActive && sourceView != nil && _portalView.portalSupported);
    _portalView.sourceView = hasLive ? sourceView : nil;
    _portalView.hidden = !hasLive;
    [self setNeedsLayout];
}

- (void)setFallbackCoverImage:(UIImage *)blurredImage {
    if (_fallbackCoverView.image != blurredImage) {
        _fallbackCoverView.image = blurredImage;
    }
    _fallbackCoverView.hidden = (!_liveBlurActive || blurredImage == nil);
}

- (void)setFallbackColor:(UIColor *)color {
    UIColor *resolved = color ?: UIColor.blackColor;
    if (![_fallbackView.backgroundColor isEqual:resolved]) {
        _fallbackView.backgroundColor = resolved;
        _mirrorContainer.backgroundColor = resolved;
    }
}

- (void)setLiveBlurActive:(BOOL)liveBlurActive {
    if (_liveBlurActive == liveBlurActive) return;
    _liveBlurActive = liveBlurActive;
    if (!liveBlurActive) {
        [_portalView clearPortal];
        _portalView.hidden = YES;
        _fallbackCoverView.hidden = YES;
        _variableBlurView.hidden = YES;
    }
    [self setNeedsLayout];
}

- (void)teardownPortal {
    [_portalView clearPortal];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 1.0 || h <= 1.0) return;

    CGFloat overlap = (_liveBlurActive && _overlapHeight > 4.0) ? MIN(_overlapHeight, h * 0.65) : 0.0;
    CGFloat barH = MAX(0.0, h - overlap);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    // 1. 镜像区严格贴在 [overlap .. h]（即宿主坐标系 y = vidH .. hostH），绝不盖住上方实时视频！
    _mirrorContainer.frame = CGRectMake(0.0, overlap, w, barH);
    _fallbackView.frame = _mirrorContainer.bounds;
    _fallbackCoverView.frame = _mirrorContainer.bounds;
    _fallbackCoverView.hidden = (!_liveBlurActive || _fallbackCoverView.image == nil);

    if (_liveBlurActive && _portalView.sourceView && _portalView.portalSupported && barH > 0.5) {
        CGFloat srcW = CGRectGetWidth(_sourceRectInHost) > 1.0 ? CGRectGetWidth(_sourceRectInHost) : w;
        CGFloat srcH = CGRectGetHeight(_sourceRectInHost) > 1.0 ? CGRectGetHeight(_sourceRectInHost) : MAX(100.0, h);
        CGFloat midX = CGRectGetWidth(_sourceRectInHost) > 1.0 ? CGRectGetMidX(_sourceRectInHost) : w * 0.5;
        // 垂直翻转镜像数学关系（anchorPoint = 0.5, 0.5，scaleY = -1.0）：
        // parentY = centerY - (localY - srcH * 0.5)。
        // 令 localY = srcH - 0.5（视频最底行像素）落到 mirrorContainer.y = 0.0，
        // 则 centerY = srcH * 0.5 - 0.5，完全杜绝 @3x 亚像素黑缝！
        _portalView.transform = CGAffineTransformIdentity;
        _portalView.bounds = CGRectMake(0.0, 0.0, srcW, srcH);
        _portalView.center = CGPointMake(midX, srcH * 0.5 - 0.5);
        _portalView.transform = CGAffineTransformMakeScale(1.0, -1.0);
        _portalView.hidden = NO;
    } else {
        _portalView.hidden = YES;
    }

    // 2. 顶层原生渐进模糊覆盖完整 [vidH - overlap .. hostH]，跨过 vidH 丝滑过渡至底栏全柔焦。
    if (_liveBlurActive && overlap > 4.0) {
        // 爬坡覆盖「折缝上方的少量重叠 + 底栏区 70%」，顶部起点零导数，文案底边处几乎不模糊。
        CGFloat rampSpan = fmax(0.55, fmin(0.92, (overlap + barH * 0.70) / h));
        _variableBlurView.rampSpan = rampSpan;
        _variableBlurView.frame = self.bounds;
        _variableBlurView.hidden = NO;
    } else {
        _variableBlurView.hidden = YES;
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
        // 底部模糊遮罩模式：9 段二次平滑曲线单调微暗，消除任何可见梯度折点，贯穿整屏底边。
        _bottomGradient.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.00].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.01].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.04].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.09].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.15].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.22].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.30].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.37].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.43].CGColor,
        ];
        _bottomGradient.locations = @[ @0.00, @0.13, @0.26, @0.40, @0.54, @0.67, @0.80, @0.91, @1.00 ];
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

static void DKInsApplySceneExposure(AWEPlayVideoViewController *vc, CGFloat exposure) {
    // 同一作品的作者、互动键和更多按钮共享本次亮度结果。换模型时不沿用旧 cell 的曝光。
    AWEAwemeModel *model = DKInsModelForVideoVC(vc);
    NSNumber *stored = objc_getAssociatedObject(model, &kDKInsSceneExposureKey);
    if (!stored || stored.doubleValue != exposure) {
        stored = @(exposure);
        if (model) objc_setAssociatedObject(model, &kDKInsSceneExposureKey, stored, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(vc, &kDKInsSceneExposureKey, stored, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *view = vc.viewIfLoaded;
    UIWindow *window = view.window;
    if (window && CGRectContainsPoint([view convertRect:view.bounds toView:window],
                                      CGPointMake(CGRectGetMidX(window.bounds), CGRectGetMidY(window.bounds)))) {
        DKInsPublishGlobalHDRExposure(exposure);
    }
}

static void DKInsUpdateSceneExposureForVideoVC(AWEPlayVideoViewController *vc, UIImage *cover, NSString *urlStr, BOOL landscape) {
    if (!vc) return;
    if (landscape) {
        objc_setAssociatedObject(vc, &kDKInsPendingExposureKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsApplySceneExposure(vc, DKInsHDRExposureForSceneLuminance(0.0, YES));
        return;
    }

    AWEAwemeModel *current = DKInsModelForVideoVC(vc);
    NSString *key = urlStr.length ? [urlStr copy] : (current.itemID.length ? [@"item:" stringByAppendingString:current.itemID] : nil);
    NSNumber *cached = key ? [DKInsSceneLuminanceCache() objectForKey:key] : nil;
    DKInsApplySceneExposure(vc, cached ? DKInsHDRExposureForSceneLuminance(cached.doubleValue, NO) : 1.48);
    NSString *pending = objc_getAssociatedObject(vc, &kDKInsPendingExposureKey);
    if (pending && ![pending isEqual:key])
        objc_setAssociatedObject(vc, &kDKInsPendingExposureKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (cached || !current || !key || [key isEqual:pending] || !cover.CGImage) return;

    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("com.dye.reels.luminance", DISPATCH_QUEUE_SERIAL); });
    objc_setAssociatedObject(vc, &kDKInsPendingExposureKey, key, OBJC_ASSOCIATION_COPY_NONATOMIC);
    __weak AWEPlayVideoViewController *weakVC = vc;
    __weak AWEAwemeModel *weakModel = current;
    CGImageRef image = CGImageRetain(cover.CGImage);
    dispatch_async(queue, ^{
        CGFloat lum = DKInsEstimateImageLuminance(image);
        CGImageRelease(image);
        dispatch_async(dispatch_get_main_queue(), ^{
            AWEPlayVideoViewController *video = weakVC;
            if (!video || ![key isEqual:objc_getAssociatedObject(video, &kDKInsPendingExposureKey)]) return;
            objc_setAssociatedObject(video, &kDKInsPendingExposureKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            AWEAwemeModel *model = weakModel;
            if (!model || DKInsModelForVideoVC(video) != model || !DKInstagramStyleEnabled()
                || DKInsVideoIsLandscape(video) || DKVideoIsProfileCoverPreview(video.viewIfLoaded)) return;
            if (urlStr.length && ![key isEqualToString:DKInsCoverURLForModel(model)]) return;
            [DKInsSceneLuminanceCache() setObject:@(lum) forKey:key];
            CGFloat exposure = DKInsHDRExposureForSceneLuminance(lum, NO);
            DKInsApplySceneExposure(video, exposure);
            for (AWEPlayInteractionViewController *page in gInsInteractionControllers.allObjects) {
                if (!page.viewIfLoaded.window || DKInsVidSafeValue(page, @"model") != model) continue;
                if (DKVideoFeedSmoothScrollIsCoastingFlyBy((UITableView *)DKFeedTableForView(page.viewIfLoaded))) continue;
                for (UIView *child in page.viewIfLoaded.subviews) {
                    if ([child isKindOfClass:DKInstagramAuthorView.class])
                        ((DKInstagramAuthorView *)child).hdrExposure = exposure;
                }
                [page.rightContainerView setNeedsLayout];
            }
        });
    });
}

/// 递归静默播放器视图树内所有贴底 AWEGradientView（含第 3 层及更深嵌套的底边渐变，彻底根除 y=873 暗线断层），关闭后无损恢复。
static void DKInsWalkNativeBottomGradients(UIView *node, UIView *rootView, Class gradCls,
                                           CGFloat rootH, NSUInteger depth, BOOL suppress, CGFloat searchBottom) {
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
            // 41.5 switches between two overlaid gradients by rewriting hidden.
            // Cover both drawing layers and leave their native visibility alone.
            BOOL search = searchBottom > 0 && suppress;
            BOOL mute = search && (isBottomGrad || (CGRectGetMinY(inRoot) >= searchBottom * 0.35
                && fabs(CGRectGetMaxY(inRoot) - searchBottom) <= 1 && CGRectGetHeight(inRoot) >= 36));
            if (mute || objc_getAssociatedObject(child, &kDKSearchGradientKey)) {
                DKAdjustFade(child, mute ? 0 : 1, CGSizeZero);
                objc_setAssociatedObject(child, &kDKSearchGradientKey, mute ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            NSNumber *saved = objc_getAssociatedObject(child, &kDKInsNativeGradOrigHiddenKey);
            if (isBottomGrad && suppress && !search) {
                if (!saved) {
                    objc_setAssociatedObject(child, &kDKInsNativeGradOrigHiddenKey, @(child.hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                if (!child.hidden) child.hidden = YES;
            } else if (saved) {
                child.hidden = saved.boolValue;
                objc_setAssociatedObject(child, &kDKInsNativeGradOrigHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            continue;
        }
        DKInsWalkNativeBottomGradients(child, rootView, gradCls, rootH, depth + 1, suppress, searchBottom);
    }
}

static void DKInsSyncNativeBottomGradientForVideoVC(AWEPlayVideoViewController *vc, BOOL suppress, CGFloat searchBottom) {
    if (!vc || !vc.isViewLoaded) return;
    Class gradCls = NSClassFromString(@"AWEGradientView");
    if (!gradCls) return;
    CGFloat rootH = CGRectGetHeight(vc.view.bounds);
    if (rootH < 200.0) return;
    DKInsWalkNativeBottomGradients(vc.view, vc.view, gradCls, rootH, 0, suppress, searchBottom);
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
        for (CALayer *sub in [view.layer.sublayers copy]) {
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

static void DKInsApplyBottomMaskGeometry(DKInsBottomBlurMaskView *mask, CGFloat hostW, CGFloat vidH, CGFloat barH, BOOL liveBlur) {
    // 2.0.7：重叠区由 92pt 收窄到 12pt。旧值会把模糊一直拉到作者名/文案上方（用户图七），
    // Instagram 的做法是只在进度条以下起雾，文案及以上保持清晰。镜像折线处像素上下对称，
    // 12pt 的零导数爬坡足以抹平，不再需要大范围重叠。
    CGFloat overlap = liveBlur ? 12.0 : 0.0;
    mask.liveBlurActive = liveBlur;
    mask.overlapHeight = overlap;
    CGRect targetFrame = CGRectMake(0.0, MAX(0.0, vidH - overlap), hostW, barH + overlap);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!CGRectEqualToRect(mask.frame, targetFrame)) mask.frame = targetFrame;
    if (mask.hidden) mask.hidden = NO;
    [CATransaction commit];
    [mask setNeedsLayout];
}

static UIView *DKInsCellHostForVideoVC(AWEPlayVideoViewController *vc, UIView **mergeViewOut) {
    UIViewController *mergeVC = vc.parentViewController;
    UIView *mergeView = mergeVC.viewIfLoaded ?: vc.viewIfLoaded;
    if (mergeViewOut) *mergeViewOut = mergeView;
    return mergeView.superview;
}

static void DKInsSyncBottomBlurMaskForVideoVC(AWEPlayVideoViewController *vc, BOOL allowMask) {
    if (!vc || !vc.isViewLoaded) return;
    DKInsBottomBlurMaskView *mask = objc_getAssociatedObject(vc, &kDKInsBottomBlurMaskKey);
    BOOL wantsBlur = allowMask && DKInstagramBottomBlurMaskActive();
    UIView *ownerTable = DKFeedTableForView(vc.viewIfLoaded);
    BOOL search = allowMask && [ownerTable isKindOfClass:%c(AWEAwemeDetailTableView)]
        && (DKVideoSearchViewportActive(ownerTable) || DKVideoUsesNativeSearchGeometry(ownerTable, nil));
    BOOL blurMaskOn = wantsBlur && !search;
    // 搜索详情的透明栏和悬浮栏共用播放器。保留顶部渐变，去掉输入栏背后的原生贴底渐变。
    BOOL suppressGradient = blurMaskOn || search;
    static char kDKInsEverSuppressedGradKey;
    if (!suppressGradient && !mask && !objc_getAssociatedObject(vc, &kDKInsEverSuppressedGradKey)) return;
    UIView *mergeView = nil;
    UIView *cellHost = DKInsCellHostForVideoVC(vc, &mergeView);
    AWEAwemeModel *model = DKInsModelForVideoVC(vc);
    BOOL isImagePost = (model && model.awemeType == 68);
    if (suppressGradient && !isImagePost) {
        objc_setAssociatedObject(vc, &kDKInsEverSuppressedGradKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CGFloat bottom = search ? (DKVideoFeedTableOriginalHeight(ownerTable) ?: @(CGRectGetHeight(ownerTable.bounds))).doubleValue : 0;
        DKInsSyncNativeBottomGradientForVideoVC(vc, YES, bottom);
    } else if (objc_getAssociatedObject(vc, &kDKInsEverSuppressedGradKey)) {
        objc_setAssociatedObject(vc, &kDKInsEverSuppressedGradKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsSyncNativeBottomGradientForVideoVC(vc, NO, 0);
    }

    if (!blurMaskOn || isImagePost || !cellHost || !mergeView
        || mergeView.isHidden || mergeView.alpha < 0.01) {
        if (mask) {
            [mask teardownPortal];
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

    // 1. 非触底视频（横屏 16:9 / 4:3 / 3:4 / 1:1 留白视频）：底部直接 1:1 延续播放器背景色（纯黑），绝不制造灰带。
    if (!DKInsVideoFillsBottomEdge(vc, vidH)) {
        [mask setFallbackCoverImage:nil];
        [mask setMirrorSourceView:nil sourceRectInHost:CGRectZero];
        DKInsApplyBottomMaskGeometry(mask, hostW, vidH, barH, NO);
        return;
    }

    // 2. 触底满屏竖屏视频：
    //    - 直接以 TTPlayerView（纯视频层，不含水印/渐变）为 CAPortalLayer 镜像源，120Hz 零拷贝反射至 vidH..hostH；
    //    - 仅在首帧 Metal 画布未就绪前用无暗角封面底条在 CAPortalLayer 下方垫底；
    //    - 顶层 DKInstagramVariableBlurView 跨越 [vidH - 92 .. hostH] 光学融化镜像折线，彻底无缝。
    UIView *mirrorSource = DKInsFindTTPlayerViewInVideoVC(vc) ?: vc.view;
    CGRect sourceRect = mirrorSource ? [mirrorSource convertRect:mirrorSource.bounds toView:cellHost] : CGRectMake(0.0, 0.0, hostW, vidH);

    NSString *urlStr = DKInsCoverURLForVideoVC(vc);
    UIImage *liveCover = DKInsExtractCoverImageFromVideoVC(vc);
    UIImage *fallbackStrip = nil;
    if (liveCover) {
        fallbackStrip = DKInsRenderBottomBlurStripImage(liveCover, urlStr);
    } else if (urlStr.length) {
        id cachedObj = [DKInsBottomBlurStripCache() objectForKey:urlStr];
        if ([cachedObj isKindOfClass:UIImage.class]) {
            fallbackStrip = (UIImage *)cachedObj;
        } else if (cachedObj != [NSNull null]) {
            UIImage *cachedCover = [DKInsCoverImageCache() objectForKey:urlStr];
            if (cachedCover) {
                fallbackStrip = DKInsRenderBottomBlurStripImage(cachedCover, urlStr);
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
                                if (!strongVC || !strongMask || DKVideoIsProfileCoverPreview(strongVC.viewIfLoaded)) return;
                                if ([urlStr isEqualToString:objc_getAssociatedObject(strongVC, &kDKInsBottomBlurCoverURLKey)]) {
                                    DKInsUpdateSceneExposureForVideoVC(strongVC, img, urlStr, DKInsVideoIsLandscape(strongVC));
                                    DKInsSyncBottomBlurMaskForVideoVC(strongVC, YES);
                                }
                            });
                        }] resume];
                    }
                }
            }
        }
    }

    DKInsApplyBottomMaskGeometry(mask, hostW, vidH, barH, YES);
    [mask setFallbackCoverImage:fallbackStrip];
    [mask setMirrorSourceView:mirrorSource sourceRectInHost:sourceRect];
}

static void DKInsSyncVideoControllerLayout(AWEPlayVideoViewController *vc) {
    if (!vc || !vc.isViewLoaded) return;
    UIView *root = vc.view;
    BOOL profileCover = DKVideoIsProfileCoverPreview(root);
    NSString *urlStr = nil;
    UIImage *liveCover = nil;
    if (profileCover) {
        // 复用播放器归属可能在首次布局之后才确定，撤回已挂载的效果。
        if (![gInsVideoControllers containsObject:vc]) return;
        [gInsVideoControllers removeObject:vc];
    } else {
        if (!gInsVideoControllers) gInsVideoControllers = [NSHashTable weakObjectsHashTable];
        [gInsVideoControllers addObject:vc];
    }
    BOOL instagram = !profileCover && DKInstagramStyleEnabled();
    BOOL active = instagram && DKInstagramVideoFullscreenActive() && !DKVideoUsesNativeSearchGeometry(root, vc);
    BOOL isLandscape = instagram && DKInsVideoIsLandscape(vc);
    BOOL landscape = active && isLandscape;
    BOOL wantAmbientBlur = landscape && !DKInstagramBottomBlurMaskActive();
    if (instagram) {
        if (!isLandscape || wantAmbientBlur) {
            urlStr = DKInsCoverURLForVideoVC(vc);
            NSString *pending = objc_getAssociatedObject(vc, &kDKInsPendingExposureKey);
            if (wantAmbientBlur || !urlStr.length || (![urlStr isEqual:pending]
                && ![DKInsSceneLuminanceCache() objectForKey:urlStr])) {
                liveCover = DKInsExtractCoverImageFromVideoVC(vc);
                if (!liveCover && urlStr.length) liveCover = [DKInsCoverImageCache() objectForKey:urlStr];
            }
        }
        DKInsUpdateSceneExposureForVideoVC(vc, liveCover, urlStr, isLandscape);
    }
    DKInsSyncBottomBlurMaskForVideoVC(vc, !profileCover);

    DKInsAmbientBlurView *blur = objc_getAssociatedObject(vc, &kDKInsAmbientBlurKey);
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

        [blur updateCover:liveCover url:urlStr itemID:DKInsModelForVideoVC(vc).itemID];
    } else if (blur) {
        if (!blur.hidden) [blur clearCover];
        if (!active) {
            [blur removeFromSuperview];
            objc_setAssociatedObject(vc, &kDKInsAmbientBlurKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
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
    // 搜索详情不叠加 Instagram 遮罩。
    BOOL active = !DKVideoIsProfileCoverPreview(root) && DKInstagramVideoFullscreenActive()
        && !DKVideoUsesNativeSearchGeometry(root, vc);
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
            NSNumber *exposure = objc_getAssociatedObject(aweme, &kDKInsSceneExposureKey);
            if (exposure) return exposure.doubleValue;
            NSString *urlStr = DKInsCoverURLForModel(aweme);
            if (urlStr.length) {
                NSNumber *cachedLum = [DKInsSceneLuminanceCache() objectForKey:urlStr];
                if (cachedLum) {
                    return DKInsHDRExposureForSceneLuminance(cachedLum.doubleValue, NO);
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
    if (objc_getAssociatedObject(self, &kDKInsVideoLayoutPendingKey)) return;
    objc_setAssociatedObject(self, &kDKInsVideoLayoutPendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak AWEPlayVideoViewController *weakVC = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        AWEPlayVideoViewController *vc = weakVC;
        if (!vc) return;
        objc_setAssociatedObject(vc, &kDKInsVideoLayoutPendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsSyncVideoControllerLayout(vc);
    });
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
