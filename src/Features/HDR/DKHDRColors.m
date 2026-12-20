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
@property(nonatomic) BOOL seen;
@end

static UIColor *DKFromCG(CGColorRef color) {
    return color ? [UIColor colorWithCGColor:color] : nil;
}

// 原生非模板位图只对已确认单色的图标使用原图的 alpha。彩色标记及动图保留。
static BOOL DKWhiteGlyph(UIImage *image) {
    static char key;
    if (!image.CGImage || image.images.count) return NO;
    NSNumber *cached = objc_getAssociatedObject(image, &key);
    if (cached) return cached.boolValue;
    uint8_t pixels[12*12*4] = {0};
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels,12,12,8,48,cs,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!context) return NO;
    CGContextDrawImage(context, CGRectMake(0,0,12,12), image.CGImage);
    CGContextRelease(context);
    unsigned visible = 0, white = 0;
    for (NSUInteger i = 0; i < sizeof pixels; i += 4) {
        unsigned a = pixels[i+3];
        if (a < 48) continue;
        visible++;
        if (MIN(pixels[i], MIN(pixels[i+1],pixels[i+2])) >= a * 0.84) white++;
    }
    BOOL result = visible && white >= visible * 0.92;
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
    if (@available(iOS 26.0, *)) {
        if (_range && [_layer.preferredDynamicRange isEqual:CADynamicRangeHigh]) _layer.preferredDynamicRange = _range;
    }
    _range = nil;
    _appliedTint = _nativeTint = nil;
    _original = _applied = nil;
}

- (id)exposed:(CGFloat)factor {
    if (_field == DKRichText) {
        NSAttributedString *text = _original;
        __block NSMutableAttributedString *result;
        [text enumerateAttribute:NSForegroundColorAttributeName inRange:NSMakeRange(0,text.length) options:0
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
        _nativeTint = _view.tintColor;
        UIColor *ink = templated ? _nativeTint : UIColor.whiteColor;
        UIColor *boost = DKHDRColor(ink, factor, NO);
        if (boost == ink) return nil;
        _appliedTint = boost;
        _view.tintColor = boost;
        return templated ? image : [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    }
    if (![_original isKindOfClass:UIColor.class]) return nil;
    UIColor *boost = DKHDRColor(_original, factor, _role == DKHDRFollow);
    // 选中态的彩色矢量图标保留原色相，不把红心或收藏填充改成白色。
    if (boost == _original && _role == DKHDRActions && (_field == DKFill || _field == DKStroke)) {
        if (@available(iOS 26.0, *)) {
            CGFloat r,g,b,a;
            UIColor *color = _original;
            if (color.linearExposure <= 1 && [color getRed:&r green:&g blue:&b alpha:&a]
                && a > 0 && MIN(r,MIN(g,b)) >= 0 && MAX(r,MAX(g,b)) <= 1 && MAX(r,MAX(g,b)) >= 0.65)
                boost = [UIColor colorWithRed:r green:g blue:b alpha:a linearExposure:factor];
        }
    }
    return boost == _original ? nil : boost;
}

- (void)apply:(CGFloat)factor {
    id current = [self read];
    if (fabs(_factor - factor) < 0.005 && [_applied isEqual:current]
        && (!_appliedTint || [_appliedTint isEqual:_view.tintColor])) return;
    if (_applied) [self restore];
    _factor = factor;
    _original = [self read];
    if (!_original) return;
    _applied = [self exposed:factor];
    if (!_applied) return;
    if (@available(iOS 26.0, *)) {
        if (![_layer.preferredDynamicRange isEqual:CADynamicRangeHigh]) {
            _range = _layer.preferredDynamicRange;
            _layer.preferredDynamicRange = CADynamicRangeHigh;
        }
    }
    if (_applied != _original) {
        [self write:_applied];
        _applied = [self read]; // UIKit 会复制 attributedText，CALayer 也会重新封装 CGColor。
    }
}
@end

static NSMutableArray<DKHDRBinding *> *bindings;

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
                DKBind(v,button.titleLabel.layer,role,DKTitle,exposure);
        } else if ([v isKindOfClass:UIImageView.class]) {
            if (![(UIImageView *)v isAnimating]) DKBind(v,v.layer,role,DKImage,exposure);
        } else if ([v isKindOfClass:UILabel.class] ||
                   (DKMediaMethod(v.class, @selector(textColor), "@") && DKMediaMethod(v.class, @selector(setTextColor:), "v@"))) {
            NSAttributedString *text = [v respondsToSelector:@selector(attributedText)] ? [(UILabel *)v attributedText] : nil;
            NSRange run = NSMakeRange(0,0);
            BOOL rich = text.length && [text attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:&run]
                && (run.length < text.length || ![v isKindOfClass:UILabel.class]) && [v respondsToSelector:@selector(setAttributedText:)];
            DKBind(v,v.layer,role,rich ? DKRichText : DKText,exposure);
        }
    });
    for (NSInteger i = (NSInteger)bindings.count-1; i >= 0; i--) {
        DKHDRBinding *b = bindings[i];
        if (!b.seen || !b.applied) {
            [b restore];
            [bindings removeObjectAtIndex:i];
        }
    }
    [CATransaction commit];
}
