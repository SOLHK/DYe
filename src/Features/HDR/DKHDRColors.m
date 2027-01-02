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
    DKImageIconPart,
    DKImageTextPart,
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

static char kDockCaptionTop;

void DKHDRMarkDockCaption(UIImage *image, CGFloat captionTop) {
    if (image) objc_setAssociatedObject(image, &kDockCaptionTop, @(captionTop), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static CGImageRef DKHDRCreatePromotedCGImage(CGImageRef src, CGFloat factor, CGFloat captionPixels,
                                              BOOL textOnly) CF_RETURNS_RETAINED {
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
    // Core Image 的原点在左下角。两段不重叠，透明像素的 alpha 只合成一次。
    if (captionPixels > 0 && captionPixels < h) {
        CGRect text, icon;
        CGRectDivide(ci.extent, &text, &icon, captionPixels, CGRectMinYEdge);
        outCI = [[outCI imageByCroppingToRect:textOnly ? text : icon]
                 imageByCompositingOverImage:[ci imageByCroppingToRect:textOnly ? icon : text]];
    }

    CGColorSpaceRef outCS = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
    if (!outCS) return NULL;
    CGImageRef outCG = [ctx createCGImage:outCI fromRect:ci.extent format:kCIFormatRGBAh colorSpace:outCS];
    CGColorSpaceRelease(outCS);
    if (!outCG) return NULL;
    if (@available(iOS 26.0, *)) {
        CGImageRef tagged = CGImageCreateCopyWithContentHeadroom((float)factor, outCG);
        CGImageRelease(outCG);
        return tagged;
    }
    return outCG;
}

static UIImage *DKHDRPromoteUIImage(UIImage *image, CGFloat factor, DKHDRField field) {
    if (!image || !image.CGImage || factor <= 1.01) return nil;
    if (DKHDRCGImageIsExtended(image.CGImage)) return nil;

    static char kPromotedCacheKey;
    NSInteger bucket = (NSInteger)llround((double)factor * 20.0);
    NSNumber *key = @((bucket << 8) | field);
    NSMutableDictionary<NSNumber *, UIImage *> *cache = objc_getAssociatedObject(image, &kPromotedCacheKey);
    if (cache) {
        UIImage *hit = cache[key];
        if (hit) return hit;
    }

    CGFloat qFactor = (CGFloat)bucket / 20.0;
    NSNumber *top = objc_getAssociatedObject(image, &kDockCaptionTop);
    CGFloat captionPixels = field == DKImage ? 0 : CGImageGetHeight(image.CGImage) - round(top.doubleValue * image.scale);
    CGImageRef outCG = DKHDRCreatePromotedCGImage(image.CGImage, qFactor, captionPixels, field == DKImageTextPart);
    if (!outCG) return nil;
    UIImage *hdr = [[UIImage imageWithCGImage:outCG scale:image.scale orientation:image.imageOrientation]
                    imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    CGImageRelease(outCG);
    if (!hdr) return nil;
    if (top) DKHDRMarkDockCaption(hdr, top.doubleValue);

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

#pragma mark - Drawing layer ownership

// preferredDynamicRange 只影响本层。描边和填充共用绘制层，最后一个绑定退出时再复原。
@class DKHDRBinding;
@interface DKHDRLayerRangeRecord : NSObject
@property (nonatomic, copy) NSString *originalRange;
@property (nonatomic, copy) NSString *originalFormat;
@property (nonatomic) CGFloat originalHeadroom;
@property (nonatomic) CGFloat appliedHeadroom;
@property (nonatomic, weak) DKHDRBinding *drawing;
@property (nonatomic, weak) DKHDRBinding *fill;
@end

@implementation DKHDRLayerRangeRecord
@end

static NSMapTable<CALayer *, DKHDRLayerRangeRecord *> *sLayerRangeTable;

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
@property (nonatomic, strong) DKHDRLayerRangeRecord *rangeRecord;
@property (nonatomic) NSInteger nativeImageRange;
@property (nonatomic) BOOL hasImageRange;
@property (nonatomic) BOOL seen;
@property (nonatomic, copy) NSString *colorSpaceTag;
- (CGImageRef)promoteYYContents:(CGImageRef)rawImage CF_RETURNS_RETAINED;
@end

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

- (BOOL)isImageField {
    return _field == DKImage || _field == DKImageIconPart || _field == DKImageTextPart;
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
        case DKImageIconPart:
        case DKImageTextPart:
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
        case DKImageIconPart:
        case DKImageTextPart:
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

- (void)prepareDrawingLayer {
    if (@available(iOS 26.0, *)) {
        CALayer *layer = _layer;
        if (!layer) return;
        if (!_rangeRecord) {
            if (!sLayerRangeTable) sLayerRangeTable = [NSMapTable weakToStrongObjectsMapTable];
            _rangeRecord = [sLayerRangeTable objectForKey:layer];
            if (!_rangeRecord) {
                _rangeRecord = [DKHDRLayerRangeRecord new];
                _rangeRecord.originalRange = layer.preferredDynamicRange;
                [sLayerRangeTable setObject:_rangeRecord forKey:layer];
            }
            if (_field == DKFill) _rangeRecord.fill = self;
            else _rangeRecord.drawing = self;
        }
        if (_hasImageRange && ((UIImageView *)_view).preferredImageDynamicRange != UIImageDynamicRangeHigh) {
            ((UIImageView *)_view).preferredImageDynamicRange = UIImageDynamicRangeHigh;
        }
        if (![layer.preferredDynamicRange isEqual:CADynamicRangeHigh]) {
            layer.preferredDynamicRange = CADynamicRangeHigh;
        }
        if ((_role == DKHDRCounts || _role == DKHDRDockText) && (_field == DKText || _field == DKRichText)) {
            if (!_rangeRecord.originalFormat) {
                _rangeRecord.originalFormat = layer.contentsFormat;
                _rangeRecord.originalHeadroom = layer.contentsHeadroom;
            }
            _rangeRecord.appliedHeadroom = _factor;
            if (layer.contentsHeadroom != _factor) layer.contentsHeadroom = _factor;
            // UIKit may select RGBA8 while invalidating the label. The format
            // request must follow all invalidation, including setNeedsDisplay.
            if (![layer.contentsFormat isEqual:kCAContentsFormatRGBA16Float]) {
                layer.contentsFormat = kCAContentsFormatRGBA16Float;
                if (![layer.contentsFormat isEqual:kCAContentsFormatRGBA16Float]) {
                    DKHDRRecordUnsupportedControl(NSStringFromClass(_view.class),
                        [NSString stringWithFormat:@"请求 RGBA16Float，系统读回 %@", layer.contentsFormat]);
                }
            }
        }
    }
}

- (void)releaseDrawingLayer {
    if (!_rangeRecord) return;
    if (@available(iOS 26.0, *)) {
        CALayer *layer = _layer;
        if (_field == DKFill) _rangeRecord.fill = nil;
        else _rangeRecord.drawing = nil;
        if (layer && !_rangeRecord.drawing && !_rangeRecord.fill) {
            if ([layer.preferredDynamicRange isEqual:CADynamicRangeHigh]) {
                layer.preferredDynamicRange = _rangeRecord.originalRange;
            }
            if (_rangeRecord.originalFormat && fabs(layer.contentsHeadroom - _rangeRecord.appliedHeadroom) < 0.001)
                layer.contentsHeadroom = _rangeRecord.originalHeadroom;
            if (_rangeRecord.originalFormat && [layer.contentsFormat isEqual:kCAContentsFormatRGBA16Float]) {
                layer.contentsFormat = _rangeRecord.originalFormat;
            }
            [sLayerRangeTable removeObjectForKey:layer];
        }
    }
    _rangeRecord = nil;
}

- (CGImageRef)promoteYYContents:(CGImageRef)rawImage {
    if (!rawImage || _factor <= 1.01) return NULL;
    if (DKHDRCGImageIsExtended(rawImage)) return NULL;
    if (_origYYImage == rawImage && _appliedYYImage) {
        return CGImageRetain(_appliedYYImage);
    }
    CGFloat yyFactor = MIN(_factor, 2.05);
    CGImageRef promoted = DKHDRCreatePromotedCGImage(rawImage, yyFactor, 0, NO);
    if (!promoted) return NULL;
    [self setOrigYYImage:rawImage];
    [self setAppliedYYImage:promoted];
    _colorSpaceTag = @"CIFormatRGBAh(ExtendedLinearSRGB)";
    return promoted; // caller owns one retain
}

- (void)restore {
    if (_field == DKYYLayer) {
        // 先解绑再写回原图，防止 setContents: 在还原过程中再次增强。
        [self releaseDrawingLayer];
        if (_layer && _origYYImage) {
            id cur = _layer.contents;
            if (cur && (__bridge CGImageRef)cur == _appliedYYImage) {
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

    if (_hasImageRange) {
        if (@available(iOS 17.0, *)) {
            UIImageView *iv = (UIImageView *)_view;
            if (iv.preferredImageDynamicRange == UIImageDynamicRangeHigh) {
                iv.preferredImageDynamicRange = (UIImageDynamicRange)_nativeImageRange;
            }
        }
    }
    [_layer setNeedsDisplay];
    [_view setNeedsDisplay];
    if (_field != DKYYLayer) [self releaseDrawingLayer];
    _hasImageRange = NO;
    _appliedTint = _nativeTint = nil;
    _original = _applied = nil;
    _factor = 1.0;
    _colorSpaceTag = nil;
}

- (UIColor *)exposedInk:(UIColor *)color factor:(CGFloat)factor {
    UIColor *boost = DKHDRColor(color, factor, _role == DKHDRFollow);
    if (boost == color && (_role == DKHDRActions || _role == DKHDRDockIcons || _role == DKHDRDockText)) {
        // 保留底栏红色选中文字等亮色文字的色相，同时提供适度线性曝光
        if (@available(iOS 26.0, *)) {
            CGFloat r = 0, g = 0, b = 0, a = 0;
            if (color.linearExposure <= 1.0 && DKHDRColorExtractRGBA(color, &r, &g, &b, &a)
                && a > 0.5 && MIN(r, MIN(g, b)) >= 0 && MAX(r, MAX(g, b)) <= 1.02 && MAX(r, MAX(g, b)) >= 0.70) {
                boost = [UIColor colorWithRed:MIN(1.0, r) green:MIN(1.0, g) blue:MIN(1.0, b)
                                        alpha:a linearExposure:MIN(factor, 1.95)];
            }
        }
    }
    return boost;
}

- (id)exposed:(CGFloat)factor pendingTint:(UIColor **)tintOut {
    if (tintOut) *tintOut = nil;
    if (_field == DKRichText) {
        NSAttributedString *text = _original;
        if (![text isKindOfClass:NSAttributedString.class] || text.length == 0) return nil;
        NSRange run = NSMakeRange(0, 0);
        UIColor *ink = [text attribute:NSForegroundColorAttributeName atIndex:0 longestEffectiveRange:&run inRange:NSMakeRange(0, text.length)];
        // 防御 iOS 26/27 CoreText 多段 attributedText 含 linearExposure 变黑缺陷：仅允许整段单一前景色。
        if (![ink isKindOfClass:UIColor.class] || !NSEqualRanges(run, NSMakeRange(0, text.length))) {
            DKHDRRecordUnsupportedControl(NSStringFromClass(_view.class), @"多段彩色attributedText(规避iOS26 CoreText黑字缺陷)");
            return nil;
        }
        UIColor *boost = [self exposedInk:ink factor:factor];
        if (boost == ink) return nil;
        NSMutableAttributedString *result = text.mutableCopy;
        [result addAttribute:NSForegroundColorAttributeName value:boost range:run];
        _colorSpaceTag = @"UIColor(linearExposure)";
        return result;
    }
    if ([self isImageField]) {
        // 始终按原图判定。下一轮 UIImageView 持有的是增强图，不能将它当作外来 HDR 图跳过。
        UIImage *image = _original;
        if (![image isKindOfClass:UIImage.class]) return nil;
        BOOL templated = image.renderingMode == UIImageRenderingModeAlwaysTemplate;
        BOOL dock = _role == DKHDRDockIcons || _role == DKHDRDockText;
        DKHDRGlyphKind kind = templated ? DKHDRGlyphWhite : DKHDRClassifyGlyphImage(image);
        if (templated || (!dock && kind == DKHDRGlyphWhite)) {
            UIColor *ink = templated ? (_view.tintColor ?: UIColor.whiteColor) : UIColor.whiteColor;
            UIColor *boost = [self exposedInk:ink factor:factor];
            if (boost == ink) return nil;
            if (tintOut) *tintOut = boost;
            _colorSpaceTag = @"UIColor(linearExposure)+Template";
            return templated ? image : [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        }
        if (kind == DKHDRGlyphUnsupported || (!dock && _role != DKHDRActions)) return nil;
        CGFloat imgFactor = kind == DKHDRGlyphBrightChromatic ? MIN(factor, 1.95) : factor;
        UIImage *hdrImg = DKHDRPromoteUIImage(image, imgFactor, _field);
        if (!hdrImg) return nil;
        _colorSpaceTag = @"CIFormatRGBAh(ExtendedLinearSRGB)";
        return hdrImg;
    }
    if (![_original isKindOfClass:UIColor.class]) return nil;
    UIColor *boost = [self exposedInk:_original factor:factor];
    if (boost == _original) return nil;
    _colorSpaceTag = @"UIColor(linearExposure)";
    return boost;
}

- (void)apply:(CGFloat)factor {
    if (fabs(_factor - factor) < 0.005 && [self isBoundActive]) {
        if ([self matchesAppliedCurrent]) {
            [self prepareDrawingLayer];
            return;
        }
        // 外部布局或宿主重绘覆盖了已绑定的 HDR 属性：计数并自愈。
        sOverwriteHealCount++;
    }
    if ([self isBoundActive]) [self restore];
    _factor = factor;

    // 1. YYLabel 走 16-bit Extended Linear sRGB 图层位图提升（零 CoreText 黑字风险）
    if (_field == DKYYLayer) {
        if (!_layer) return;
        [self prepareDrawingLayer];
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
        BOOL allowChromatic = (_role == DKHDRActions || _role == DKHDRDockIcons);
        CGColorRef extCG = DKHDRCreateExtendedCGColor(baseColor, factor, _role == DKHDRFollow, allowChromatic);
        if (!extCG) return;
        [self setOrigCGColor:origCG];
        [self prepareDrawingLayer];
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

    if ([self isImageField]) {
        if (@available(iOS 17.0, *)) {
            UIImageView *iv = (UIImageView *)_view;
            _nativeImageRange = (NSInteger)iv.preferredImageDynamicRange;
            _hasImageRange = YES;
        }
    }
    [self prepareDrawingLayer];
    if (pendingTint) {
        _nativeTint = _view.tintColor;
        _appliedTint = pendingTint;
        _view.tintColor = pendingTint;
    }
    if (nextValue != _original) {
        [self write:nextValue];
    }
    [_layer setNeedsDisplay];
    if (_view.layer && _view.layer != _layer) [_view.layer setNeedsDisplay];
    [_view setNeedsDisplay];
    _applied = [self read];
    if (_field == DKText || _field == DKRichText) [self prepareDrawingLayer];
}

@end

#pragma mark - Global Binding Registry & YYTextAsyncLayer Bridge

static NSMutableArray<DKHDRBinding *> *bindings = nil;

CGImageRef DKHDRPromoteYYLayerContentsIfBound(CALayer *layer, CGImageRef rawImage) {
    if (!layer || !rawImage || !sLayerRangeTable || !NSThread.isMainThread) return NULL;
    DKHDRBinding *b = [sLayerRangeTable objectForKey:layer].drawing;
    if (b.field != DKYYLayer) return NULL;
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
        case DKHDRDockIcons: return @"dockIcons";
        case DKHDRDockText: return @"dockText";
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
    [out appendFormat:@"  角色绑定分布: 互动=%@ 计数=%@ 文案=%@ 关注=%@ 进度=%@ 顶栏=%@ 底栏图标=%@ 底栏文字=%@ | 增强图层=%@ | 覆写自愈=%@\n",
     byRole[@"actions"] ?: @0, byRole[@"counts"] ?: @0, byRole[@"info"] ?: @0,
     byRole[@"follow"] ?: @0, byRole[@"progress"] ?: @0, byRole[@"top"] ?: @0,
     byRole[@"dockIcons"] ?: @0, byRole[@"dockText"] ?: @0, d[@"promotedIntermediateLayers"] ?: @0, d[@"overwriteHealCount"] ?: @0];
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
    // 按绘制层直接查找。只有 CAShapeLayer 会同时拥有描边和填充两项。
    DKHDRLayerRangeRecord *record = [sLayerRangeTable objectForKey:layer];
    DKHDRBinding *b = field == DKFill ? record.fill : record.drawing;
    if (b.seen) return;
    BOOL created = b == nil;
    if (created) b = [DKHDRBinding new];
    if (created || b.view != view || b.field != field || b.role != role) {
        if (!created) [b restore];
        b.view = view;
        b.layer = layer;
        b.field = field;
        b.role = role;
    }
    b.seen = YES;
    [b apply:exposure];
    if (created && [b isBoundActive]) [bindings addObject:b];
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
        if (!v.window || v.hidden || v.alpha <= 0.01) return;
        if (!ink && [v isKindOfClass:UIImageView.class]) {
            UIImageView *iv = (UIImageView *)v;
            if (iv.isAnimating || !iv.image) return;
            DKHDRField field = DKImage;
            if (role == DKHDRDockIcons) {
                NSNumber *top = objc_getAssociatedObject(iv.image, &kDockCaptionTop);
                if (top) {
                    BOOL icons = top.doubleValue > 0 && DKHDREnabledForRole(mask, DKHDRDockIcons);
                    BOOL text = DKHDREnabledForRole(mask, DKHDRDockText);
                    if (!icons && !text) return;
                    if (!icons) role = DKHDRDockText;
                    if (top.doubleValue > 0 && icons != text) field = text ? DKImageTextPart : DKImageIconPart;
                }
            }
            if (DKHDREnabledForRole(mask, role)) DKBind(v, v.layer, role, field, exposure);
            return;
        }
        if (!DKHDREnabledForRole(mask, role)) return;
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
        } else if (yyLabelCls && [v isKindOfClass:yyLabelCls]) {
            // YYLabel 使用 YYTextAsyncLayer 8-bit 异步位图，禁止注入 CoreText linearExposure，改由 16-bit half-float 位图链路提升。
            DKBind(v, v.layer, role, DKYYLayer, exposure);
        } else if ([v isKindOfClass:UILabel.class] ||
                   (DKMediaMethod(v.class, @selector(textColor), "@") && DKMediaMethod(v.class, @selector(setTextColor:), "v@"))) {
            NSAttributedString *text = [v respondsToSelector:@selector(attributedText)] ? [(UILabel *)v attributedText] : nil;
            NSRange run = NSMakeRange(0, 0);
            NSRange all = NSMakeRange(0, text.length);
            UIColor *ink = text.length ? [text attribute:NSForegroundColorAttributeName atIndex:0
                                      longestEffectiveRange:&run inRange:all] : nil;
            if (text.length && !NSEqualRanges(run, all)) {
                DKHDRRecordUnsupportedControl(NSStringFromClass(v.class), @"多段彩色UILabel(规避iOS26 CoreText黑字缺陷)");
                return;
            }
            // UIKit synthesizes attributedText for ordinary labels too. Keep
            // their single foreground on textColor so the exposure survives
            // re-layout and remains observable through the same property.
            BOOL plain = !ink || ([v isKindOfClass:UILabel.class] &&
                ([ink isEqual:((UILabel *)v).textColor] ||
                 (DKHDRColorIsWhiteInk(ink) && DKHDRColorIsWhiteInk(((UILabel *)v).textColor))));
            DKBind(v, v.layer, role, plain || ![v respondsToSelector:@selector(setAttributedText:)] ? DKText : DKRichText, exposure);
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
