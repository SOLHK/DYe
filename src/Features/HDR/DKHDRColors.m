#import "DKHDRTargets.h"
#import <CoreImage/CoreImage.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "DKMediaSaveRuntime.h"

typedef NS_ENUM(NSUInteger, DKHDRField) {
    DKText,
    DKRichText,
    DKTitle,
    DKImage,
    DKOriginalImage,
    DKYYLayer,
    DKStroke,
    DKFill,
    DKTrack
};

#pragma mark - CoreImage 16-bit Half-Float Extended Linear sRGB Image Promotion

static CIContext *DKHDRSharedCIContext(void) {
    static CIContext *ctx = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
        NSMutableDictionary *opts = [NSMutableDictionary dictionary];
        if (cs) {
            opts[kCIContextWorkingColorSpace] = (__bridge id)cs;
            opts[kCIContextOutputColorSpace] = (__bridge id)cs;
        }
        opts[kCIContextWorkingFormat] = @(kCIFormatRGBAh);
        opts[kCIContextCacheIntermediates] = @NO;
        ctx = [CIContext contextWithOptions:opts];
        if (cs) CGColorSpaceRelease(cs);
    });
    return ctx;
}

static BOOL DKHDRCGImageIsExtended(CGImageRef cg) {
    if (!cg) return NO;
    CGColorSpaceRef cs = CGImageGetColorSpace(cg);
    if (!cs) return NO;
    if (CGColorSpaceUsesExtendedRange(cs)) return YES;
    if (@available(iOS 14.0, *)) {
        if (CGColorSpaceIsHDR(cs)) return YES;
    }
    return NO;
}

static CGImageRef DKHDRCreatePromotedCGImage(CGImageRef src, CGFloat factor) CF_RETURNS_RETAINED {
    if (!src || factor <= 1.01) return NULL;
    if (DKHDRCGImageIsExtended(src)) return NULL;
    size_t w = CGImageGetWidth(src);
    size_t h = CGImageGetHeight(src);
    if (w == 0 || h == 0 || w > 1280 || h > 640) return NULL;

    CIContext *ctx = DKHDRSharedCIContext();
    if (!ctx) return NULL;

    CIImage *ci = [CIImage imageWithCGImage:src];
    if (!ci || CGRectIsEmpty(ci.extent)) return NULL;

    CIFilter *filter = [CIFilter filterWithName:@"CIColorMatrix"];
    if (!filter) return NULL;
    [filter setValue:ci forKey:kCIInputImageKey];
    [filter setValue:[CIVector vectorWithX:factor Y:0.0 Z:0.0 W:0.0] forKey:@"inputRVector"];
    [filter setValue:[CIVector vectorWithX:0.0 Y:factor Z:0.0 W:0.0] forKey:@"inputGVector"];
    [filter setValue:[CIVector vectorWithX:0.0 Y:0.0 Z:factor W:0.0] forKey:@"inputBVector"];
    [filter setValue:[CIVector vectorWithX:0.0 Y:0.0 Z:0.0 W:1.0] forKey:@"inputAVector"];
    [filter setValue:[CIVector vectorWithX:0.0 Y:0.0 Z:0.0 W:0.0] forKey:@"inputBiasVector"];
    CIImage *outCI = filter.outputImage;
    if (!outCI) return NULL;

    CGColorSpaceRef outCS = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
    if (!outCS) return NULL;
    CGImageRef outCG = [ctx createCGImage:outCI fromRect:ci.extent format:kCIFormatRGBAh colorSpace:outCS];
    CGColorSpaceRelease(outCS);
    return outCG;
}

static UIImage *DKHDRPromoteUIImage(UIImage *image, CGFloat factor) {
    if (!image || !image.CGImage || factor <= 1.01) return nil;
    if (DKHDRCGImageIsExtended(image.CGImage)) return nil;

    static char kPromotedCacheKey;
    NSInteger bucket = (NSInteger)llround((double)factor * 20.0);
    NSNumber *key = @(bucket);
    NSMutableDictionary<NSNumber *, UIImage *> *cache = objc_getAssociatedObject(image, &kPromotedCacheKey);
    if (cache) {
        UIImage *hit = cache[key];
        if (hit) return hit;
    }

    CGFloat qFactor = (CGFloat)bucket / 20.0;
    CGImageRef outCG = DKHDRCreatePromotedCGImage(image.CGImage, qFactor);
    if (!outCG) return nil;
    UIImage *hdr = [[UIImage imageWithCGImage:outCG scale:image.scale orientation:image.imageOrientation]
                    imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    CGImageRelease(outCG);
    if (!hdr) return nil;

    if (!cache) {
        cache = [NSMutableDictionary dictionaryWithCapacity:4];
        objc_setAssociatedObject(image, &kPromotedCacheKey, cache, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (cache.count >= 6) [cache removeAllObjects];
    cache[key] = hdr;
    return hdr;
}

#pragma mark - Glyph Classification

typedef NS_ENUM(NSInteger, DKHDRGlyphKind) {
    DKHDRGlyphUnsupported = 0,
    DKHDRGlyphWhite = 1,
    DKHDRGlyphBrightChromatic = 2,
};

// 分析小图标位图：
// - DKHDRGlyphWhite: 单色白色图标（允许半透明暗色阴影），适合模板着色或 16-bit 线性增益；
// - DKHDRGlyphBrightChromatic: 亮色饱和图标（如红心、粉红选中底栏图标、黄星），通过 16-bit Extended Linear sRGB
//   原色增益保留准确色相绝不变白；
// - DKHDRGlyphUnsupported: 深色墨迹（浅色页黑图标）或复杂照片/低亮背景图，禁止增强。
static DKHDRGlyphKind DKHDRClassifyGlyphImage(UIImage *image) {
    static char kKindKey;
    if (!image.CGImage || image.images.count) return DKHDRGlyphUnsupported;
    if (DKHDRCGImageIsExtended(image.CGImage)) return DKHDRGlyphUnsupported;
    NSNumber *cached = objc_getAssociatedObject(image, &kKindKey);
    if (cached) return (DKHDRGlyphKind)cached.integerValue;

    uint8_t pixels[16 * 16 * 4] = {0};
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels, 16, 16, 8, 64, cs,
                                                 kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!context) return DKHDRGlyphUnsupported;
    CGContextDrawImage(context, CGRectMake(0, 0, 16, 16), image.CGImage);
    CGContextRelease(context);

    unsigned visible = 0, colored = 0, strongOpaque = 0, brightWhite = 0, brightAny = 0, darkOpaque = 0;
    for (NSUInteger i = 0; i < sizeof pixels; i += 4) {
        unsigned r = pixels[i], g = pixels[i + 1], b = pixels[i + 2], a = pixels[i + 3];
        if (a < 40) continue;
        visible++;
        unsigned hi = MAX(r, MAX(g, b));
        unsigned lo = MIN(r, MIN(g, b));
        if ((hi - lo) > a * 0.22) colored++;
        if (a >= 120) {
            strongOpaque++;
            if (lo >= a * 0.76) brightWhite++;
            if (hi >= a * 0.68) brightAny++;
            if (hi <= a * 0.35) darkOpaque++;
        }
    }

    DKHDRGlyphKind result = DKHDRGlyphUnsupported;
    BOOL achromatic = visible > 0 && colored <= visible * 0.08;
    BOOL hasWhiteBody = strongOpaque > 0 ? (brightWhite >= strongOpaque * 0.45) : (visible > 0);
    if (achromatic && hasWhiteBody) {
        result = DKHDRGlyphWhite;
    } else if (visible > 0 && strongOpaque > 0 && brightAny >= strongOpaque * 0.50 && darkOpaque <= strongOpaque * 0.20) {
        // 避免把大尺寸彩色照片（全铺满 16x16 无透明边）误判为彩色矢量图标。
        if (visible < 245 || (image.size.width <= 44.0 && image.size.height <= 44.0)) {
            result = DKHDRGlyphBrightChromatic;
        }
    }
    objc_setAssociatedObject(image, &kKindKey, @(result), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return result;
}

#pragma mark - Intermediate Layer PreferredDynamicRange Reference-Counted Promotion

@interface DKHDRLayerRangeRecord : NSObject
@property (nonatomic, copy) NSString *originalRange;
@property (nonatomic, assign) NSUInteger refCount;
@end

@implementation DKHDRLayerRangeRecord
@end

static NSMapTable<CALayer *, DKHDRLayerRangeRecord *> *sLayerRangeTable = nil;

static BOOL DKHDRLayerIsBarrierForPromotion(CALayer *layer) {
    if (!layer) return YES;
    NSString *cls = NSStringFromClass(layer.class);
    if ([cls containsString:@"Backdrop"] || [cls containsString:@"Portal"]
        || [cls containsString:@"Lens"] || [cls containsString:@"SDF"]) return YES;
    id del = layer.delegate;
    if ([del isKindOfClass:UIView.class]) {
        UIView *v = (UIView *)del;
        if ([v isKindOfClass:UIWindow.class] || [v isKindOfClass:UIVisualEffectView.class]
            || [v isKindOfClass:UITableViewCell.class] || [v isKindOfClass:UICollectionViewCell.class]
            || [v isKindOfClass:UIScrollView.class]) {
            return YES;
        }
        NSString *vCls = NSStringFromClass(v.class);
        if ([vCls containsString:@"Backdrop"] || [vCls containsString:@"Platter"]
            || [vCls containsString:@"LiquidLens"] || [vCls containsString:@"Effect"]) {
            return YES;
        }
        if ([v.nextResponder isKindOfClass:NSClassFromString(@"AWEPlayInteractionViewController")]) {
            return YES;
        }
    }
    return NO;
}

static void DKHDRRetainDynamicRangeOnLayer(CALayer *layer, NSMutableArray<CALayer *> *tracked) {
    if (!layer) return;
    if (@available(iOS 26.0, *)) {
        if (!sLayerRangeTable) sLayerRangeTable = [NSMapTable weakToStrongObjectsMapTable];
        DKHDRLayerRangeRecord *rec = [sLayerRangeTable objectForKey:layer];
        if (!rec) {
            rec = [DKHDRLayerRangeRecord new];
            rec.originalRange = layer.preferredDynamicRange ?: CADynamicRangeStandard;
            rec.refCount = 0;
            [sLayerRangeTable setObject:rec forKey:layer];
        }
        rec.refCount++;
        if (![layer.preferredDynamicRange isEqual:CADynamicRangeHigh]) {
            layer.preferredDynamicRange = CADynamicRangeHigh;
        }
        [tracked addObject:layer];
    }
}

static void DKHDRReleaseDynamicRangeOnLayers(NSArray<CALayer *> *tracked) {
    if (!tracked.count || !sLayerRangeTable) return;
    if (@available(iOS 26.0, *)) {
        for (CALayer *layer in tracked) {
            DKHDRLayerRangeRecord *rec = [sLayerRangeTable objectForKey:layer];
            if (!rec) continue;
            if (rec.refCount > 1) {
                rec.refCount--;
            } else {
                if ([layer.preferredDynamicRange isEqual:CADynamicRangeHigh]) {
                    layer.preferredDynamicRange = rec.originalRange ?: CADynamicRangeStandard;
                }
                [sLayerRangeTable removeObjectForKey:layer];
            }
        }
    }
}

#pragma mark - Diagnostics State

static NSUInteger sOverwriteHealCount = 0;
static NSMutableDictionary<NSString *, NSString *> *sUnsupportedControls = nil;

void DKHDRResetUnsupportedControls(void) {
    if (!sUnsupportedControls) sUnsupportedControls = [NSMutableDictionary dictionary];
    [sUnsupportedControls removeAllObjects];
}

void DKHDRRecordUnsupportedControl(NSString *name, NSString *reason) {
    if (!name.length || !reason.length) return;
    if (!sUnsupportedControls) sUnsupportedControls = [NSMutableDictionary dictionary];
    if (sUnsupportedControls.count < 24) {
        sUnsupportedControls[name] = reason;
    }
}

#pragma mark - DKHDRBinding

@interface DKHDRBinding : NSObject {
    CGColorRef _origCGColor;
    CGColorRef _appliedCGColor;
    CGImageRef _origYYImage;
    CGImageRef _appliedYYImage;
}
@property (nonatomic, weak) UIView *view;
@property (nonatomic, weak) CALayer *layer;
@property (nonatomic) DKHDRField field;
@property (nonatomic) DKHDRRole role;
@property (nonatomic) CGFloat factor;
@property (nonatomic, strong) id original;
@property (nonatomic, strong) id applied;
@property (nonatomic, strong) UIColor *nativeTint;
@property (nonatomic, strong) UIColor *appliedTint;
@property (nonatomic, strong) NSMutableArray<CALayer *> *promotedLayers;
@property (nonatomic) NSInteger nativeImageRange;
@property (nonatomic) BOOL hasImageRange;
@property (nonatomic) BOOL seen;
@property (nonatomic, copy) NSString *colorSpaceTag;
- (CGImageRef)promoteYYContents:(CGImageRef)rawImage CF_RETURNS_RETAINED;
@end

static NSMapTable<CALayer *, DKHDRBinding *> *sYYLayerBindings = nil;

static UIColor *DKFromCG(CGColorRef color) {
    return color ? [UIColor colorWithCGColor:color] : nil;
}

@implementation DKHDRBinding

- (void)dealloc {
    if (_origCGColor) { CGColorRelease(_origCGColor); _origCGColor = NULL; }
    if (_appliedCGColor) { CGColorRelease(_appliedCGColor); _appliedCGColor = NULL; }
    if (_origYYImage) { CGImageRelease(_origYYImage); _origYYImage = NULL; }
    if (_appliedYYImage) { CGImageRelease(_appliedYYImage); _appliedYYImage = NULL; }
}

- (void)setOrigCGColor:(CGColorRef)c {
    if (_origCGColor == c) return;
    if (_origCGColor) CGColorRelease(_origCGColor);
    _origCGColor = c ? CGColorRetain(c) : NULL;
}

- (void)setAppliedCGColor:(CGColorRef)c {
    if (_appliedCGColor == c) return;
    if (_appliedCGColor) CGColorRelease(_appliedCGColor);
    _appliedCGColor = c ? CGColorRetain(c) : NULL;
}

- (void)setOrigYYImage:(CGImageRef)img {
    if (_origYYImage == img) return;
    if (_origYYImage) CGImageRelease(_origYYImage);
    _origYYImage = img ? CGImageRetain(img) : NULL;
}

- (void)setAppliedYYImage:(CGImageRef)img {
    if (_appliedYYImage == img) return;
    if (_appliedYYImage) CGImageRelease(_appliedYYImage);
    _appliedYYImage = img ? CGImageRetain(img) : NULL;
}

- (BOOL)isCGColorField {
    return _field == DKStroke || _field == DKFill || _field == DKTrack;
}

- (CGColorRef)readCGColor {
    switch (_field) {
        case DKStroke: return [(CAShapeLayer *)_layer strokeColor];
        case DKFill: return [(CAShapeLayer *)_layer fillColor];
        case DKTrack: return _layer.backgroundColor;
        default: return NULL;
    }
}

- (void)writeCGColor:(CGColorRef)color {
    switch (_field) {
        case DKStroke: [(CAShapeLayer *)_layer setStrokeColor:color]; break;
        case DKFill: [(CAShapeLayer *)_layer setFillColor:color]; break;
        case DKTrack: _layer.backgroundColor = color; break;
        default: break;
    }
}

- (id)read {
    switch (_field) {
        case DKText: return [(UILabel *)_view textColor];
        case DKRichText: return [(UILabel *)_view attributedText];
        case DKTitle: return [(UIButton *)_view titleColorForState:UIControlStateNormal];
        case DKImage:
        case DKOriginalImage:
            return [(UIImageView *)_view image];
        case DKYYLayer:
            return _layer.contents;
        case DKStroke:
        case DKFill:
        case DKTrack:
            return DKFromCG([self readCGColor]);
    }
    return nil;
}

- (void)write:(id)value {
    switch (_field) {
        case DKText: [(UILabel *)_view setTextColor:value]; break;
        case DKRichText: [(UILabel *)_view setAttributedText:value]; break;
        case DKTitle: [(UIButton *)_view setTitleColor:value forState:UIControlStateNormal]; break;
        case DKImage:
        case DKOriginalImage:
            [(UIImageView *)_view setImage:value]; break;
        case DKYYLayer:
            _layer.contents = value; break;
        case DKStroke:
        case DKFill:
        case DKTrack:
            if ([value isKindOfClass:UIColor.class]) [self writeCGColor:[(UIColor *)value CGColor]];
            break;
    }
}

- (BOOL)isBoundActive {
    if ([self isCGColorField]) return _appliedCGColor != NULL;
    if (_field == DKYYLayer) return _factor > 1.0 && _layer != nil;
    return _applied != nil;
}

- (BOOL)matchesAppliedCurrent {
    if ([self isCGColorField]) {
        CGColorRef cur = [self readCGColor];
        return _appliedCGColor && cur && CGColorEqualToColor(cur, _appliedCGColor);
    }
    if (_field == DKYYLayer) {
        id c = _layer.contents;
        if (!c) return YES;
        CGImageRef cur = (__bridge CGImageRef)c;
        if (_appliedYYImage && cur == _appliedYYImage) return YES;
        return DKHDRCGImageIsExtended(cur);
    }
    id cur = [self read];
    if (!_applied) return NO;
    if (![_applied isEqual:cur]) return NO;
    if (_appliedTint && ![_appliedTint isEqual:_view.tintColor]) return NO;
    return YES;
}

- (void)promoteIntermediateLayers {
    if (!_promotedLayers) _promotedLayers = [NSMutableArray arrayWithCapacity:6];
    if (_promotedLayers.count) return;
    // 1. 从绘制叶图层沿 superlayer 向上打通至 view.layer（覆盖 _containerLayer / _canvasLayer / _pressLayer / _containerView.layer）
    CALayer *cur = _layer;
    for (int hop = 0; cur && hop < 5; hop++) {
        if (hop > 0 && DKHDRLayerIsBarrierForPromotion(cur)) break;
        DKHDRRetainDynamicRangeOnLayer(cur, _promotedLayers);
        if (cur == _view.layer) break;
        cur = cur.superlayer;
    }
    // 2. 从 view.layer 向上穿透中间包装容器（如 DKInsTopNavBarView、DKInstagramAuthorView、AWEFeedVideoButtonContainerView、AWEFeedProgressSlider）
    UIView *v = _view;
    if (v.layer && ![_promotedLayers containsObject:v.layer] && !DKHDRLayerIsBarrierForPromotion(v.layer)) {
        DKHDRRetainDynamicRangeOnLayer(v.layer, _promotedLayers);
    }
    UIView *parent = v.superview;
    for (int up = 0; parent && up < 3; up++) {
        if (DKHDRLayerIsBarrierForPromotion(parent.layer)) break;
        // 仅穿透直接包裹透明/阴影/文字组的轻量业务容器（不扩大至满屏背景）
        if (![_promotedLayers containsObject:parent.layer]) {
            DKHDRRetainDynamicRangeOnLayer(parent.layer, _promotedLayers);
        }
        parent = parent.superview;
    }
}

- (void)releaseIntermediateLayers {
    if (_promotedLayers.count) {
        DKHDRReleaseDynamicRangeOnLayers(_promotedLayers);
        [_promotedLayers removeAllObjects];
    }
}

- (CGImageRef)promoteYYContents:(CGImageRef)rawImage {
    if (!rawImage || _factor <= 1.01) return NULL;
    if (DKHDRCGImageIsExtended(rawImage)) return NULL;
    if (_origYYImage == rawImage && _appliedYYImage) {
        return CGImageRetain(_appliedYYImage);
    }
    CGFloat yyFactor = MIN(_factor, 2.05);
    CGImageRef promoted = DKHDRCreatePromotedCGImage(rawImage, yyFactor);
    if (!promoted) return NULL;
    [self setOrigYYImage:rawImage];
    [self setAppliedYYImage:promoted];
    _colorSpaceTag = @"CIFormatRGBAh(ExtendedLinearSRGB)";
    return promoted; // caller owns one retain
}

- (void)restore {
    if (_field == DKYYLayer) {
        if (_layer && sYYLayerBindings && [sYYLayerBindings objectForKey:_layer] == self) {
            [sYYLayerBindings removeObjectForKey:_layer];
        }
        if (_layer && _origYYImage) {
            id cur = _layer.contents;
            if (!cur || (__bridge CGImageRef)cur == _appliedYYImage || DKHDRCGImageIsExtended((__bridge CGImageRef)cur)) {
                _layer.contents = (__bridge id)_origYYImage;
            }
        }
        [self setOrigYYImage:NULL];
        [self setAppliedYYImage:NULL];
    } else if ([self isCGColorField]) {
        CGColorRef cur = [self readCGColor];
        if (_appliedCGColor && cur && CGColorEqualToColor(cur, _appliedCGColor)) {
            [self writeCGColor:_origCGColor];
        }
        [self setOrigCGColor:NULL];
        [self setAppliedCGColor:NULL];
    } else {
        if (_applied && [[self read] isEqual:_applied]) {
            [self write:_original];
        }
        if (_appliedTint && [_view.tintColor isEqual:_appliedTint]) {
            _view.tintColor = _nativeTint;
        }
    }

    if (_hasImageRange && [_view isKindOfClass:UIImageView.class]) {
        if (@available(iOS 17.0, *)) {
            ((UIImageView *)_view).preferredImageDynamicRange = (UIImageDynamicRange)_nativeImageRange;
        }
    }
    [self releaseIntermediateLayers];
    [_layer setNeedsDisplay];
    [_view setNeedsDisplay];
    _hasImageRange = NO;
    _appliedTint = _nativeTint = nil;
    _original = _applied = nil;
    _factor = 1.0;
    _colorSpaceTag = nil;
}

- (id)exposed:(CGFloat)factor pendingTint:(UIColor **)tintOut {
    if (tintOut) *tintOut = nil;
    if (_field == DKRichText) {
        NSAttributedString *text = _original;
        if (![text isKindOfClass:NSAttributedString.class] || text.length == 0) return nil;
        NSRange run = NSMakeRange(0, 0);
        UIColor *ink = [text attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:&run];
        // 防御 iOS 26/27 CoreText 多段 attributedText 含 linearExposure 变黑缺陷：仅允许整段单一前景色。
        if (![ink isKindOfClass:UIColor.class] || !NSEqualRanges(run, NSMakeRange(0, text.length))) {
            DKHDRRecordUnsupportedControl(NSStringFromClass(_view.class), @"多段彩色attributedText(规避iOS26 CoreText黑字缺陷)");
            return nil;
        }
        UIColor *boost = DKHDRColor(ink, factor, _role == DKHDRFollow);
        if (boost == ink) return nil;
        NSMutableAttributedString *result = text.mutableCopy;
        [result addAttribute:NSForegroundColorAttributeName value:boost range:run];
        _colorSpaceTag = @"UIColor(linearExposure)";
        return result;
    }
    if (_field == DKImage) {
        UIImage *image = _original;
        if (![image isKindOfClass:UIImage.class]) return nil;
        BOOL templated = image.renderingMode == UIImageRenderingModeAlwaysTemplate;
        if (!templated && DKHDRClassifyGlyphImage(image) != DKHDRGlyphWhite) return nil;
        UIColor *ink = templated ? (_view.tintColor ?: UIColor.whiteColor) : UIColor.whiteColor;
        UIColor *boost = DKHDRColor(ink, factor, NO);
        if (boost == ink) return nil;
        if (tintOut) *tintOut = boost;
        _colorSpaceTag = @"UIColor(linearExposure)+Template";
        return templated ? image : [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    }
    if (_field == DKOriginalImage) {
        UIImage *image = _original;
        if (![image isKindOfClass:UIImage.class]) return nil;
        DKHDRGlyphKind gKind = DKHDRClassifyGlyphImage(image);
        if (gKind == DKHDRGlyphUnsupported) return nil;
        CGFloat imgFactor = (gKind == DKHDRGlyphBrightChromatic) ? MIN(factor, 1.95) : factor;
        UIImage *hdrImg = DKHDRPromoteUIImage(image, imgFactor);
        if (!hdrImg) return nil;
        _colorSpaceTag = @"CIFormatRGBAh(ExtendedLinearSRGB)";
        return hdrImg;
    }
    if (![_original isKindOfClass:UIColor.class]) return nil;
    UIColor *boost = DKHDRColor(_original, factor, _role == DKHDRFollow);
    if (boost == _original && (_role == DKHDRActions || _role == DKHDRDock) && _field == DKText) {
        // 保留底栏红色选中文字等亮色文字的色相，同时提供适度线性曝光
        if (@available(iOS 26.0, *)) {
            CGFloat r = 0, g = 0, b = 0, a = 0;
            UIColor *color = _original;
            if (color.linearExposure <= 1.0 && DKHDRColorExtractRGBA(color, &r, &g, &b, &a)
                && a > 0.5 && MIN(r, MIN(g, b)) >= 0 && MAX(r, MAX(g, b)) <= 1.02 && MAX(r, MAX(g, b)) >= 0.70) {
                boost = [UIColor colorWithRed:MIN(1.0, r) green:MIN(1.0, g) blue:MIN(1.0, b)
                                        alpha:a linearExposure:MIN(factor, 1.95)];
            }
        }
    }
    if (boost == _original) return nil;
    _colorSpaceTag = @"UIColor(linearExposure)";
    return boost;
}

- (void)apply:(CGFloat)factor {
    if (fabs(_factor - factor) < 0.005 && [self isBoundActive]) {
        if ([self matchesAppliedCurrent]) return;
        // 外部布局或宿主重绘覆盖了已绑定的 HDR 属性：计数并自愈。
        sOverwriteHealCount++;
    }
    if ([self isBoundActive]) [self restore];
    _factor = factor;

    // 1. YYLabel 走 16-bit Extended Linear sRGB 图层位图提升（零 CoreText 黑字风险）
    if (_field == DKYYLayer) {
        if (!_layer) return;
        [self promoteIntermediateLayers];
        if (!sYYLayerBindings) sYYLayerBindings = [NSMapTable weakToWeakObjectsMapTable];
        [sYYLayerBindings setObject:self forKey:_layer];
        id curContents = _layer.contents;
        if (curContents && CFGetTypeID((__bridge CFTypeRef)curContents) == CGImageGetTypeID()) {
            CGImageRef raw = (__bridge CGImageRef)curContents;
            CGImageRef promoted = [self promoteYYContents:raw];
            if (promoted) {
                _layer.contents = (__bridge id)promoted;
                CGImageRelease(promoted);
            }
        } else {
            _colorSpaceTag = @"CIFormatRGBAh(ExtendedLinearSRGB)";
        }
        return;
    }

    // 2. CAShapeLayer / CALayer 直接写入 kCGColorSpaceExtendedLinearSRGB CGColorRef（免疫无 HDR trait 截断）
    if ([self isCGColorField]) {
        CGColorRef origCG = [self readCGColor];
        if (!origCG) return;
        UIColor *baseColor = [UIColor colorWithCGColor:origCG];
        BOOL allowChromatic = (_role == DKHDRActions || _role == DKHDRDock);
        CGColorRef extCG = DKHDRCreateExtendedCGColor(baseColor, factor, _role == DKHDRFollow, allowChromatic);
        if (!extCG) return;
        [self setOrigCGColor:origCG];
        [self promoteIntermediateLayers];
        [self writeCGColor:extCG];
        CGColorRef readback = [self readCGColor];
        [self setAppliedCGColor:(readback ?: extCG)];
        CGColorRelease(extCG);
        _colorSpaceTag = @"kCGColorSpaceExtendedLinearSRGB";
        [_layer setNeedsDisplay];
        return;
    }

    // 3. UIKit 属性（UILabel / UIButton / UIImageView）
    _original = [self read];
    if (!_original) return;
    UIColor *pendingTint = nil;
    id nextValue = [self exposed:factor pendingTint:&pendingTint];
    if (!nextValue) return;

    [self promoteIntermediateLayers];
    if ((_field == DKImage || _field == DKOriginalImage) && [_view isKindOfClass:UIImageView.class]) {
        if (@available(iOS 17.0, *)) {
            UIImageView *iv = (UIImageView *)_view;
            _nativeImageRange = (NSInteger)iv.preferredImageDynamicRange;
            _hasImageRange = YES;
            iv.preferredImageDynamicRange = UIImageDynamicRangeHigh;
        }
    }
    if (pendingTint) {
        _nativeTint = _view.tintColor;
        _appliedTint = pendingTint;
        _view.tintColor = pendingTint;
    }
    if (nextValue != _original || _field == DKImage || _field == DKOriginalImage) {
        [self write:nextValue];
    }
    [_layer setNeedsDisplay];
    if (_view.layer && _view.layer != _layer) [_view.layer setNeedsDisplay];
    [_view setNeedsDisplay];
    _applied = [self read];
}

@end

#pragma mark - Global Binding Registry & YYTextAsyncLayer Bridge

static NSMutableArray<DKHDRBinding *> *bindings = nil;

CGImageRef DKHDRPromoteYYLayerContentsIfBound(CALayer *layer, CGImageRef rawImage) {
    if (!layer || !rawImage || !sYYLayerBindings) return NULL;
    DKHDRBinding *b = [sYYLayerBindings objectForKey:layer];
    if (!b || b.factor <= 1.01) return NULL;
    return [b promoteYYContents:rawImage];
}

NSUInteger DKHDRBoundTargetCount(void) {
    return bindings.count;
}

static NSString *DKHDRRoleName(DKHDRRole role) {
    switch (role) {
        case DKHDRActions: return @"actions";
        case DKHDRCounts: return @"counts";
        case DKHDRInfo: return @"info";
        case DKHDRFollow: return @"follow";
        case DKHDRProgress: return @"progress";
        case DKHDRTop: return @"top";
        case DKHDRDock: return @"dock";
        default: return @"other";
    }
}

NSDictionary *DKHDRColorDiagnosticsDict(void) {
    NSUInteger roleCounts[DKHDRCount] = {0};
    NSMutableSet<NSString *> *spaces = [NSMutableSet set];
    for (DKHDRBinding *b in bindings) {
        if ((unsigned)b.role < DKHDRCount) roleCounts[b.role]++;
        if (b.colorSpaceTag.length) [spaces addObject:b.colorSpaceTag];
    }
    NSMutableDictionary *byRole = [NSMutableDictionary dictionaryWithCapacity:DKHDRCount];
    for (unsigned r = 0; r < DKHDRCount; r++) {
        byRole[DKHDRRoleName((DKHDRRole)r)] = @(roleCounts[r]);
    }
    return @{
        @"boundByRole": byRole,
        @"promotedIntermediateLayers": @(sLayerRangeTable ? sLayerRangeTable.count : 0),
        @"overwriteHealCount": @(sOverwriteHealCount),
        @"colorSpaces": [spaces.allObjects sortedArrayUsingSelector:@selector(compare:)],
        @"unsupportedControls": sUnsupportedControls ? [sUnsupportedControls copy] : @{},
    };
}

NSString *DKHDRColorDiagnosticsText(void) {
    NSDictionary *d = DKHDRColorDiagnosticsDict();
    NSDictionary *byRole = d[@"boundByRole"];
    NSArray *spaces = d[@"colorSpaces"];
    NSDictionary *unsup = d[@"unsupportedControls"];
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"  角色绑定分布: 互动=%@ 计数=%@ 文案=%@ 关注=%@ 进度=%@ 顶栏=%@ 底栏=%@ | 穿透中间层=%@ | 覆写自愈=%@\n",
     byRole[@"actions"] ?: @0, byRole[@"counts"] ?: @0, byRole[@"info"] ?: @0,
     byRole[@"follow"] ?: @0, byRole[@"progress"] ?: @0, byRole[@"top"] ?: @0,
     byRole[@"dock"] ?: @0, d[@"promotedIntermediateLayers"] ?: @0, d[@"overwriteHealCount"] ?: @0];
    [out appendFormat:@"  生效色彩链路: %@\n", spaces.count ? [spaces componentsJoinedByString:@", "] : @"无"];
    if (unsup.count > 0) {
        NSMutableArray<NSString *> *items = [NSMutableArray arrayWithCapacity:unsup.count];
        for (NSString *k in [unsup.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            [items addObject:[NSString stringWithFormat:@"%@(%@)", k, unsup[k]]];
        }
        [out appendFormat:@"  受限/保护控件: %@\n", [items componentsJoinedByString:@"; "]];
    }
    return out;
}

static void DKBind(UIView *view, CALayer *layer, DKHDRRole role, DKHDRField field, CGFloat exposure) {
    for (DKHDRBinding *b in bindings) {
        if (b.view != view || b.layer != layer || b.field != field) continue;
        if (b.seen) return;
        if (b.role != role) { [b restore]; b.role = role; }
        b.seen = YES;
        [b apply:exposure];
        return;
    }
    DKHDRBinding *b = [DKHDRBinding new];
    b.view = view;
    b.layer = layer;
    b.field = field;
    b.role = role;
    b.seen = YES;
    [b apply:exposure];
    if ([b isBoundActive]) [bindings addObject:b];
}

void DKHDRRestoreColors(void) {
    if (!bindings.count) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (DKHDRBinding *binding in bindings) [binding restore];
    [bindings removeAllObjects];
    [CATransaction commit];
}

void DKHDRUpdateColors(UIViewController *page, unsigned mask, CGFloat exposure) {
    if (!bindings) bindings = [NSMutableArray array];
    DKHDRResetUnsupportedControls();
    for (DKHDRBinding *b in bindings) b.seen = NO;
    Class yyLabelCls = NSClassFromString(@"YYLabel");

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKHDRCollectTargets(page, ^(UIView *v, CALayer *ink, DKHDRRole role) {
        if (!DKHDREnabledForRole(mask, role) || !v.window || v.hidden || v.alpha <= 0.01) return;
        if (ink) {
            if (ink.hidden || ink.opacity <= 0.01f) return;
            if (role == DKHDRProgress) {
                DKBind(v, ink, role, DKTrack, exposure);
            } else if ([ink isKindOfClass:CAShapeLayer.class]) {
                DKBind(v, ink, role, DKStroke, exposure);
                DKBind(v, ink, role, DKFill, exposure);
            } else {
                DKBind(v, ink, role, DKTrack, exposure);
            }
        } else if ([v isKindOfClass:UIButton.class]) {
            UIButton *button = (UIButton *)v;
            if (button.currentTitle.length && !button.currentAttributedTitle) {
                DKBind(v, button.titleLabel.layer ?: button.layer, role, DKTitle, exposure);
            }
        } else if ([v isKindOfClass:UIImageView.class]) {
            UIImageView *iv = (UIImageView *)v;
            if (iv.isAnimating || !iv.image) return;
            if (role == DKHDRDock) {
                if (iv.image.renderingMode == UIImageRenderingModeAlwaysTemplate) {
                    DKBind(v, v.layer, role, DKImage, exposure);
                } else {
                    DKBind(v, v.layer, role, DKOriginalImage, exposure);
                }
            } else {
                if (iv.image.renderingMode == UIImageRenderingModeAlwaysTemplate
                    || DKHDRClassifyGlyphImage(iv.image) == DKHDRGlyphWhite) {
                    DKBind(v, v.layer, role, DKImage, exposure);
                } else if (role == DKHDRActions && DKHDRClassifyGlyphImage(iv.image) == DKHDRGlyphBrightChromatic) {
                    DKBind(v, v.layer, role, DKOriginalImage, exposure);
                }
            }
        } else if (yyLabelCls && [v isKindOfClass:yyLabelCls]) {
            // YYLabel 使用 YYTextAsyncLayer 8-bit 异步位图，禁止注入 CoreText linearExposure，改由 16-bit half-float 位图链路提升。
            DKBind(v, v.layer, role, DKYYLayer, exposure);
        } else if ([v isKindOfClass:UILabel.class] ||
                   (DKMediaMethod(v.class, @selector(textColor), "@") && DKMediaMethod(v.class, @selector(setTextColor:), "v@"))) {
            NSAttributedString *text = [v respondsToSelector:@selector(attributedText)] ? [(UILabel *)v attributedText] : nil;
            NSRange run = NSMakeRange(0, 0);
            BOOL hasRichColor = text.length > 0
                && [text attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:&run] != nil;
            if (hasRichColor && [v respondsToSelector:@selector(setAttributedText:)]) {
                if (NSEqualRanges(run, NSMakeRange(0, text.length))) {
                    DKBind(v, v.layer, role, DKRichText, exposure);
                } else {
                    DKHDRRecordUnsupportedControl(NSStringFromClass(v.class), @"多段彩色UILabel(规避iOS26 CoreText黑字缺陷)");
                }
            } else {
                DKBind(v, v.layer, role, DKText, exposure);
            }
        }
    });
    for (NSInteger i = (NSInteger)bindings.count - 1; i >= 0; i--) {
        DKHDRBinding *b = bindings[i];
        if (!b.seen || ![b isBoundActive]) {
            [b restore];
            [bindings removeObjectAtIndex:i];
        }
    }
    [CATransaction commit];
}
