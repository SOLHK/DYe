//
//  DKInstagramIconView.m
//  DYKiller / Dye
//
//  严格 1:1 还原 Instagram Reels 右侧点赞、评论、收藏、分享四款线框图标与点赞红心/书签收藏弹性动画。
//

#import "DKInstagramIconView.h"
#import "DKTabBarIconDraw.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>

// 24×24 标准化 viewBox 矢量路径，逐像素对齐 Instagram Reels 右侧栏：
// 1. 点赞爱心：宽润双瓣、柔和顶谷、圆润底尖。
static const char *const kDKInsHeartPath =
    "M12 20.45 C11.72 20.45 11.44 20.35 11.21 20.17 "
    "C8.92 18.42 2.45 13.52 2.45 8.68 C2.45 5.58 4.86 3.55 7.62 3.55 "
    "C9.46 3.55 11.05 4.54 12.0 6.12 C12.95 4.54 14.54 3.55 16.38 3.55 "
    "C19.14 3.55 21.55 5.58 21.55 8.68 C21.55 13.52 15.08 18.42 12.79 20.17 "
    "C12.56 20.35 12.28 20.45 12.0 20.45 Z";

// 2. 评论气泡：正圆轮廓 + 右下角（4:30 方向）严格对称 C1 尖圆小尾，内部留空（无圆点、无横线）。
static const char *const kDKInsCommentPath =
    "M19.49 16.33 A8.65 8.65 0 1 0 16.33 19.49 "
    "L20.31 20.62 Q20.75 20.75 20.62 20.31 Z";

// 3. 收藏书签：竖向对称丝带，顶部微圆角，底部居中倒 V 切口。
static const char *const kDKInsBookmarkPath =
    "M6.55 3.35 H17.45 A1.9 1.9 0 0 1 19.35 5.25 V20.20 "
    "C19.35 20.66 18.82 20.92 18.45 20.63 L12.36 15.55 "
    "C12.15 15.38 11.85 15.38 11.64 15.55 L5.55 20.63 "
    "C5.18 20.92 4.65 20.66 4.65 20.20 V5.25 A1.9 1.9 0 0 1 6.55 3.35 Z";

// 4. 分享纸飞机：平顶翼缘 + 右上机头 + 右下尾尖 + 内折痕线（空心线框）。
static const char *const kDKInsShareOuterPath =
    "M2.85 4.35 H21.15 L12.30 20.15 L9.65 11.85 Z";
static const char *const kDKInsShareCreasePath =
    "M9.65 11.85 L20.85 4.55";

static const CGFloat kDKInsStrokeWidth24 = 1.98;
static const CGFloat kDKInsFilledStrokeWidth24 = 1.15;

// 视觉比例：在抖音 36–40pt 图标槽位内呈现约 28.5pt 精致 Instagram 线框体量，微下移 1.8pt 紧贴下方数字。
static const CGFloat kDKInsOpticalRatio = 0.76;
static const CGFloat kDKInsMaxGlyphSide = 29.5;
static const CGFloat kDKInsVerticalOpticalOffset = 1.8;

static UIColor *DKInsLikeRedColor(void) {
    // Instagram 官方点赞红 #FF3040
    return [UIColor colorWithRed:1.0 green:(48.0 / 255.0) blue:(64.0 / 255.0) alpha:1.0];
}

static CGPathRef DKInsCreateScaledPath(const char *svgData, CGRect glyphRect) {
    CGPathRef raw = DKSVGPathCreate(svgData);
    if (!raw) return NULL;
    CGAffineTransform t = CGAffineTransformMakeTranslation(CGRectGetMinX(glyphRect), CGRectGetMinY(glyphRect));
    t = CGAffineTransformScale(t, CGRectGetWidth(glyphRect) / 24.0, CGRectGetHeight(glyphRect) / 24.0);
    CGPathRef scaled = CGPathCreateCopyByTransformingPath(raw, &t);
    CGPathRelease(raw);
    return scaled;
}

static CGRect DKInsGlyphRectInBounds(CGRect bounds) {
    CGFloat minSide = MIN(CGRectGetWidth(bounds), CGRectGetHeight(bounds));
    if (!isfinite(minSide) || minSide <= 1.0) return CGRectZero;
    CGFloat side = MIN(kDKInsMaxGlyphSide, minSide * kDKInsOpticalRatio);
    CGFloat x = CGRectGetMidX(bounds) - side * 0.5;
    CGFloat y = CGRectGetMidY(bounds) - side * 0.5 + kDKInsVerticalOpticalOffset;
    return CGRectMake(x, y, side, side);
}

static void DKInsConfigureHighFPS(CAAnimation *anim) {
    if (@available(iOS 15.0, *)) {
        anim.preferredFrameRateRange = CAFrameRateRangeMake(80.0f, 120.0f, 120.0f);
    }
}

@implementation DKInstagramIconView {
    CALayer *_containerLayer;
    CAShapeLayer *_primaryLayer;
    CAShapeLayer *_detailLayer;
    CGSize _lastLaidOutSize;
    BOOL _pressed;
}

- (instancetype)initWithKind:(DKInstagramIconKind)kind {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;

        _containerLayer = [CALayer layer];
        _containerLayer.shadowColor = UIColor.blackColor.CGColor;
        _containerLayer.shadowOffset = CGSizeMake(0.0, 1.0);
        _containerLayer.shadowRadius = 2.6;
        _containerLayer.shadowOpacity = 0.36f;
        [self.layer addSublayer:_containerLayer];

        _primaryLayer = [CAShapeLayer layer];
        _primaryLayer.lineCap = kCALineCapRound;
        _primaryLayer.lineJoin = kCALineJoinRound;
        [_containerLayer addSublayer:_primaryLayer];

        _detailLayer = [CAShapeLayer layer];
        _detailLayer.fillColor = UIColor.clearColor.CGColor;
        _detailLayer.lineCap = kCALineCapRound;
        _detailLayer.lineJoin = kCALineJoinRound;
        [_containerLayer addSublayer:_detailLayer];

        [self configureKind:kind active:NO];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    if (size.width <= 1.0 || size.height <= 1.0) return;
    if (CGSizeEqualToSize(size, _lastLaidOutSize) && _primaryLayer.path != NULL) return;
    _lastLaidOutSize = size;
    [self rebuildPaths];
}

- (void)rebuildPaths {
    CGRect bounds = self.bounds;
    if (CGRectGetWidth(bounds) <= 1.0 || CGRectGetHeight(bounds) <= 1.0) return;

    CGRect glyph = DKInsGlyphRectInBounds(bounds);
    CGFloat scale24 = CGRectGetWidth(glyph) / 24.0;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _containerLayer.bounds = bounds;
    _containerLayer.position = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
    _primaryLayer.frame = bounds;
    _detailLayer.frame = bounds;

    const char *primarySVG = NULL;
    const char *detailSVG = NULL;
    switch (_kind) {
        case DKInstagramIconKindLike:
            primarySVG = kDKInsHeartPath;
            break;
        case DKInstagramIconKindComment:
            primarySVG = kDKInsCommentPath;
            break;
        case DKInstagramIconKindFavorite:
            primarySVG = kDKInsBookmarkPath;
            break;
        case DKInstagramIconKindShare:
            primarySVG = kDKInsShareOuterPath;
            detailSVG = kDKInsShareCreasePath;
            break;
        default:
            break;
    }

    CGPathRef p1 = primarySVG ? DKInsCreateScaledPath(primarySVG, glyph) : NULL;
    _primaryLayer.path = p1;
    if (p1) CGPathRelease(p1);

    CGPathRef p2 = detailSVG ? DKInsCreateScaledPath(detailSVG, glyph) : NULL;
    _detailLayer.path = p2;
    _detailLayer.hidden = (p2 == NULL);
    if (p2) CGPathRelease(p2);

    [self applyStaticColorsWithScale24:scale24];
    [CATransaction commit];
}

- (void)applyStaticColorsWithScale24:(CGFloat)scale24 {
    if (!isfinite(scale24) || scale24 <= 0.0) {
        CGRect glyph = DKInsGlyphRectInBounds(self.bounds);
        scale24 = CGRectGetWidth(glyph) > 0.0 ? (CGRectGetWidth(glyph) / 24.0) : 1.0;
    }
    CGFloat strokeW = kDKInsStrokeWidth24 * scale24;
    CGFloat filledStrokeW = kDKInsFilledStrokeWidth24 * scale24;

    if (_kind == DKInstagramIconKindLike && _active) {
        CGColorRef red = DKInsLikeRedColor().CGColor;
        _primaryLayer.fillColor = red;
        _primaryLayer.strokeColor = red;
        _primaryLayer.lineWidth = filledStrokeW;
    } else if (_kind == DKInstagramIconKindFavorite && _active) {
        CGColorRef white = UIColor.whiteColor.CGColor;
        _primaryLayer.fillColor = white;
        _primaryLayer.strokeColor = white;
        _primaryLayer.lineWidth = filledStrokeW;
    } else {
        CGColorRef white = UIColor.whiteColor.CGColor;
        _primaryLayer.fillColor = UIColor.clearColor.CGColor;
        _primaryLayer.strokeColor = white;
        _primaryLayer.lineWidth = strokeW;
    }
    _detailLayer.strokeColor = UIColor.whiteColor.CGColor;
    _detailLayer.lineWidth = strokeW;
}

- (void)configureKind:(DKInstagramIconKind)kind active:(BOOL)active {
    [self stopAnimationsAndRestoreStatic];
    _kind = kind;
    _active = active;
    _lastLaidOutSize = CGSizeZero;
    [self rebuildPaths];
}

- (void)setActive:(BOOL)active animated:(BOOL)animated {
    BOOL changed = (_active != active);
    _active = active;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self applyStaticColorsWithScale24:0.0];
    [CATransaction commit];

    if (!animated || !changed || UIAccessibilityIsReduceMotionEnabled()) {
        [_containerLayer removeAnimationForKey:@"dk.insPop"];
        return;
    }

    // Instagram Reels 原生点赞 / 收藏果冻弹跳曲线：
    // 激活时干脆弹出 (1.0 -> 0.78 -> 1.26 -> 0.94 -> 1.0)，取消时轻柔回收 (1.0 -> 0.86 -> 1.03 -> 1.0)。
    CAKeyframeAnimation *pop = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    if (active) {
        pop.values = @[ @1.0, @0.78, @1.26, @0.94, @1.0 ];
        pop.keyTimes = @[ @0.0, @0.16, @0.50, @0.78, @1.0 ];
        pop.duration = (_kind == DKInstagramIconKindLike) ? 0.36 : 0.32;
    } else {
        pop.values = @[ @1.0, @0.86, @1.03, @1.0 ];
        pop.keyTimes = @[ @0.0, @0.30, @0.72, @1.0 ];
        pop.duration = 0.24;
    }
    pop.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    DKInsConfigureHighFPS(pop);
    [_containerLayer addAnimation:pop forKey:@"dk.insPop"];
}

- (void)setPressed:(BOOL)pressed {
    if (_pressed == pressed) return;
    _pressed = pressed;
    CGFloat targetScale = pressed ? 0.86 : 1.0;
    CATransform3D targetT = CATransform3DMakeScale(targetScale, targetScale, 1.0);
    if (UIAccessibilityIsReduceMotionEnabled()) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _containerLayer.transform = CATransform3DIdentity;
        [CATransaction commit];
        return;
    }
    CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:@"transform"];
    spring.fromValue = [NSValue valueWithCATransform3D:_containerLayer.presentationLayer
                        ? _containerLayer.presentationLayer.transform : _containerLayer.transform];
    spring.toValue = [NSValue valueWithCATransform3D:targetT];
    spring.mass = 1.0;
    spring.stiffness = pressed ? 460.0 : 320.0;
    spring.damping = pressed ? 32.0 : 22.0;
    spring.duration = spring.settlingDuration;
    DKInsConfigureHighFPS(spring);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _containerLayer.transform = targetT;
    [CATransaction commit];
    [_containerLayer addAnimation:spring forKey:@"dk.insPress"];
}

- (void)stopAnimationsAndRestoreStatic {
    _pressed = NO;
    [_containerLayer removeAllAnimations];
    [_primaryLayer removeAllAnimations];
    [_detailLayer removeAllAnimations];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _containerLayer.transform = CATransform3DIdentity;
    [self applyStaticColorsWithScale24:0.0];
    [CATransaction commit];
}

+ (void)drawStaticKind:(DKInstagramIconKind)kind active:(BOOL)active inContext:(CGContextRef)context rect:(CGRect)rect {
    if (!context || CGRectGetWidth(rect) <= 0.0 || CGRectGetHeight(rect) <= 0.0) return;
    CGContextSaveGState(context);
    CGContextTranslateCTM(context, CGRectGetMinX(rect), CGRectGetMinY(rect));
    CGContextScaleCTM(context, CGRectGetWidth(rect) / 24.0, CGRectGetHeight(rect) / 24.0);
    CGContextSetLineCap(context, kCGLineCapRound);
    CGContextSetLineJoin(context, kCGLineJoinRound);

    const char *primarySVG = NULL;
    const char *detailSVG = NULL;
    switch (kind) {
        case DKInstagramIconKindLike: primarySVG = kDKInsHeartPath; break;
        case DKInstagramIconKindComment: primarySVG = kDKInsCommentPath; break;
        case DKInstagramIconKindFavorite: primarySVG = kDKInsBookmarkPath; break;
        case DKInstagramIconKindShare:
            primarySVG = kDKInsShareOuterPath;
            detailSVG = kDKInsShareCreasePath;
            break;
        default: break;
    }

    if (primarySVG) {
        CGPathRef p = DKSVGPathCreate(primarySVG);
        if (p) {
            CGContextAddPath(context, p);
            if (kind == DKInstagramIconKindLike && active) {
                CGContextSetRGBFillColor(context, 1.0, 48.0 / 255.0, 64.0 / 255.0, 1.0);
                CGContextSetRGBStrokeColor(context, 1.0, 48.0 / 255.0, 64.0 / 255.0, 1.0);
                CGContextSetLineWidth(context, kDKInsFilledStrokeWidth24);
                CGContextDrawPath(context, kCGPathFillStroke);
            } else if (kind == DKInstagramIconKindFavorite && active) {
                CGContextSetRGBFillColor(context, 1.0, 1.0, 1.0, 1.0);
                CGContextSetRGBStrokeColor(context, 1.0, 1.0, 1.0, 1.0);
                CGContextSetLineWidth(context, kDKInsFilledStrokeWidth24);
                CGContextDrawPath(context, kCGPathFillStroke);
            } else {
                CGContextSetRGBStrokeColor(context, 1.0, 1.0, 1.0, 1.0);
                CGContextSetLineWidth(context, kDKInsStrokeWidth24);
                CGContextDrawPath(context, kCGPathStroke);
            }
            CGPathRelease(p);
        }
    }
    if (detailSVG) {
        CGPathRef p = DKSVGPathCreate(detailSVG);
        if (p) {
            CGContextAddPath(context, p);
            CGContextSetRGBStrokeColor(context, 1.0, 1.0, 1.0, 1.0);
            CGContextSetLineWidth(context, kDKInsStrokeWidth24);
            CGContextDrawPath(context, kCGPathStroke);
            CGPathRelease(p);
        }
    }
    CGContextRestoreGState(context);
}

@end
