#import "DKHDRTargets.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "DKMediaSaveRuntime.h"

typedef NS_ENUM(NSUInteger, DKHDRField) {
    DKText, DKRichText, DKTitle, DKImage, DKStroke, DKFill, DKTrack
};

@interface DKHDRBinding : NSObject
@property(nonatomic, weak) UIView *view;
@property(nonatomic, weak) CALayer *layer;
@property(nonatomic) DKHDRField field;
@property(nonatomic) DKHDRRole role;
@property(nonatomic) CGFloat factor;
@property(nonatomic, strong) id original, applied;
@property(nonatomic, strong) UIColor *nativeTint, *appliedTint;
@property(nonatomic, copy) NSString *range;
@property(nonatomic, copy) NSString *viewRange;
@property(nonatomic) NSInteger nativeImageRange;
@property(nonatomic) BOOL hasImageRange;
@property(nonatomic) BOOL seen;
@end

static UIColor *DKFromCG(CGColorRef color) {
    return color ? [UIColor colorWithCGColor:color] : nil;
}

// 原生非模板位图只对已确认单色白色图标（允许带半透明暗色投影）启用模板着色。彩色标记、红心及动图保留原样。
static BOOL DKWhiteGlyph(UIImage *image) {
    static char key;
    if (!image.CGImage || image.images.count) return NO;
    NSNumber *cached = objc_getAssociatedObject(image, &key);
    if (cached) return cached.boolValue;
    uint8_t pixels[16 * 16 * 4] = {0};
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels, 16, 16, 8, 64, cs,
                                                 kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!context) return NO;
    CGContextDrawImage(context, CGRectMake(0, 0, 16, 16), image.CGImage);
    CGContextRelease(context);
    unsigned visible = 0, colored = 0, strongOpaque = 0, brightWhite = 0;
    for (NSUInteger i = 0; i < sizeof pixels; i += 4) {
        unsigned r = pixels[i], g = pixels[i + 1], b = pixels[i + 2], a = pixels[i + 3];
        if (a < 40) continue;
        visible++;
        unsigned hi = MAX(r, MAX(g, b));
        unsigned lo = MIN(r, MIN(g, b));
        if ((hi - lo) > a * 0.22) colored++;
        if (a >= 120) {
            strongOpaque++;
            if (lo >= a * 0.78) brightWhite++;
        }
    }
    BOOL achromatic = visible > 0 && colored <= visible * 0.08;
    BOOL hasWhiteBody = strongOpaque > 0 ? (brightWhite >= strongOpaque * 0.45) : (visible > 0);
    BOOL result = achromatic && hasWhiteBody;
    objc_setAssociatedObject(image, &key, @(result), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return result;
}

@implementation DKHDRBinding
- (id)read {
    switch (_field) {
        case DKText: return [(UILabel *)_view textColor];
        case DKRichText: return [(UILabel *)_view attributedText];
        case DKTitle: return [(UIButton *)_view titleColorForState:UIControlStateNormal];
        case DKImage: return [(UIImageView *)_view image];
        case DKStroke: return DKFromCG([(CAShapeLayer *)_layer strokeColor]);
        case DKFill: return DKFromCG([(CAShapeLayer *)_layer fillColor]);
        case DKTrack: return DKFromCG(_layer.backgroundColor);
    }
    return nil;
}

- (void)write:(id)value {
    switch (_field) {
        case DKText: [(UILabel *)_view setTextColor:value]; break;
        case DKRichText: [(UILabel *)_view setAttributedText:value]; break;
        case DKTitle: [(UIButton *)_view setTitleColor:value forState:UIControlStateNormal]; break;
        case DKImage: [(UIImageView *)_view setImage:value]; break;
        case DKStroke: [(CAShapeLayer *)_layer setStrokeColor:[(UIColor *)value CGColor]]; break;
        case DKFill: [(CAShapeLayer *)_layer setFillColor:[(UIColor *)value CGColor]]; break;
        case DKTrack: _layer.backgroundColor = [(UIColor *)value CGColor]; break;
    }
}

- (void)restore {
    if (_applied && [[self read] isEqual:_applied]) [self write:_original];
    if (_appliedTint && [_view.tintColor isEqual:_appliedTint]) _view.tintColor = _nativeTint;
    if (_hasImageRange && [_view isKindOfClass:UIImageView.class]) {
        if (@available(iOS 17.0, *)) {
            ((UIImageView *)_view).preferredImageDynamicRange = (UIImageDynamicRange)_nativeImageRange;
        }
    }
    if (@available(iOS 26.0, *)) {
        if (_range && [_layer.preferredDynamicRange isEqual:CADynamicRangeHigh]) {
            _layer.preferredDynamicRange = _range;
        }
        if (_viewRange && _view.layer && _view.layer != _layer
            && [_view.layer.preferredDynamicRange isEqual:CADynamicRangeHigh]) {
            _view.layer.preferredDynamicRange = _viewRange;
        }
    }
    [_layer setNeedsDisplay];
    [_view setNeedsDisplay];
    _range = _viewRange = nil;
    _hasImageRange = NO;
    _appliedTint = _nativeTint = nil;
    _original = _applied = nil;
}

- (id)exposed:(CGFloat)factor pendingTint:(UIColor **)tintOut {
    if (tintOut) *tintOut = nil;
    if (_field == DKRichText) {
        NSAttributedString *text = _original;
        __block NSMutableAttributedString *result;
        [text enumerateAttribute:NSForegroundColorAttributeName inRange:NSMakeRange(0, text.length) options:0
            usingBlock:^(UIColor *ink, NSRange range, __unused BOOL *stop) {
                if (![ink isKindOfClass:UIColor.class]) return;
                UIColor *boost = DKHDRColor(ink, factor, self.role == DKHDRFollow);
                if (boost == ink) return;
                if (!result) result = text.mutableCopy;
                [result addAttribute:NSForegroundColorAttributeName value:boost range:range];
            }];
        return result;
    }
    if (_field == DKImage) {
        UIImage *image = _original;
        BOOL templated = image.renderingMode == UIImageRenderingModeAlwaysTemplate;
        if (!templated && !DKWhiteGlyph(image)) return nil;
        UIColor *ink = templated ? (_view.tintColor ?: UIColor.whiteColor) : UIColor.whiteColor;
        UIColor *boost = DKHDRColor(ink, factor, NO);
        if (boost == ink) return nil;
        if (tintOut) *tintOut = boost;
        return templated ? image : [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    }
    if (![_original isKindOfClass:UIColor.class]) return nil;
    UIColor *boost = DKHDRColor(_original, factor, _role == DKHDRFollow);
    // 选中态的彩色矢量图标保留原色相，不把红心、绿色转发或收藏填充改成白色。
    if (boost == _original && _role == DKHDRActions && (_field == DKFill || _field == DKStroke)) {
        if (@available(iOS 26.0, *)) {
            CGFloat r = 0, g = 0, b = 0, a = 0;
            UIColor *color = _original;
            if (color.linearExposure <= 1 && [color getRed:&r green:&g blue:&b alpha:&a]
                && a > 0 && MIN(r, MIN(g, b)) >= 0 && MAX(r, MAX(g, b)) <= 1.02 && MAX(r, MAX(g, b)) >= 0.55) {
                boost = [UIColor colorWithRed:MIN(1.0, r) green:MIN(1.0, g) blue:MIN(1.0, b) alpha:a linearExposure:factor];
            }
        }
    }
    return boost == _original ? nil : boost;
}

- (void)apply:(CGFloat)factor {
    id current = [self read];
    if (fabs(_factor - factor) < 0.005 && _applied && [_applied isEqual:current]
        && (!_appliedTint || [_appliedTint isEqual:_view.tintColor])) return;
    if (_applied) [self restore];
    _factor = factor;
    _original = [self read];
    if (!_original) return;
    UIColor *pendingTint = nil;
    id nextValue = [self exposed:factor pendingTint:&pendingTint];
    if (!nextValue) return;

    // 关键顺序：先为宿主图层与绘制图层开启 CADynamicRangeHigh / UIImageDynamicRangeHigh，
    // 再写入带 linearExposure 的颜色与 tintColor，确保 UIKit/CoreAnimation 立刻切换为 EDR 16-bit 渲染缓冲。
    if (@available(iOS 26.0, *)) {
        if (_layer && ![_layer.preferredDynamicRange isEqual:CADynamicRangeHigh]) {
            _range = _layer.preferredDynamicRange;
            _layer.preferredDynamicRange = CADynamicRangeHigh;
        }
        if (_view.layer && _view.layer != _layer && ![_view.layer.preferredDynamicRange isEqual:CADynamicRangeHigh]) {
            _viewRange = _view.layer.preferredDynamicRange;
            _view.layer.preferredDynamicRange = CADynamicRangeHigh;
        }
    }
    if (_field == DKImage && [_view isKindOfClass:UIImageView.class]) {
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
    if (nextValue != _original || _field == DKImage) {
        [self write:nextValue];
    }
    [_layer setNeedsDisplay];
    if (_view.layer && _view.layer != _layer) [_view.layer setNeedsDisplay];
    [_view setNeedsDisplay];
    _applied = [self read]; // UIKit 会复制 attributedText，CALayer 也会重新封装 CGColor。
}
@end

static NSMutableArray<DKHDRBinding *> *bindings;

NSUInteger DKHDRBoundTargetCount(void) {
    return bindings.count;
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
    if (b.applied) [bindings addObject:b];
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
    for (DKHDRBinding *b in bindings) b.seen = NO;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    DKHDRCollectTargets(page, ^(UIView *v, CALayer *ink, DKHDRRole role) {
        if (!DKHDREnabledForRole(mask, role) || !v.window || v.hidden || v.alpha <= 0.01) return;
        if (ink) {
            if (ink.hidden || ink.opacity <= 0.01) return;
            if (role == DKHDRProgress) DKBind(v, ink, role, DKTrack, exposure);
            else if ([ink isKindOfClass:CAShapeLayer.class]) {
                DKBind(v, ink, role, DKStroke, exposure);
                DKBind(v, ink, role, DKFill, exposure);
            }
        } else if ([v isKindOfClass:UIButton.class]) {
            UIButton *button = (UIButton *)v;
            if (button.currentTitle.length && !button.currentAttributedTitle)
                DKBind(v, button.titleLabel.layer ?: button.layer, role, DKTitle, exposure);
        } else if ([v isKindOfClass:UIImageView.class]) {
            if (![(UIImageView *)v isAnimating]) DKBind(v, v.layer, role, DKImage, exposure);
        } else if ([v isKindOfClass:UILabel.class] ||
                   (DKMediaMethod(v.class, @selector(textColor), "@") && DKMediaMethod(v.class, @selector(setTextColor:), "v@"))) {
            NSAttributedString *text = [v respondsToSelector:@selector(attributedText)] ? [(UILabel *)v attributedText] : nil;
            NSRange run = NSMakeRange(0, 0);
            BOOL hasRichColor = text.length > 0
                && [text attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:&run] != nil;
            BOOL rich = hasRichColor && [v respondsToSelector:@selector(setAttributedText:)];
            DKBind(v, v.layer, role, rich ? DKRichText : DKText, exposure);
        }
    });
    for (NSInteger i = (NSInteger)bindings.count - 1; i >= 0; i--) {
        DKHDRBinding *b = bindings[i];
        if (!b.seen || !b.applied) {
            [b restore];
            [bindings removeObjectAtIndex:i];
        }
    }
    [CATransaction commit];
}
