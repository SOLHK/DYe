//
//  DKInstagramIconView.m
//  DYKiller / Dye
//
//  1:1 矢量还原 Instagram Reels：
//   - 右侧五键（严格按 Like → Comment → Repost → Share → Save 顺序）：
//       Like:    纯白空心爱心 → #FF3040 实心红心弹性跳动
//       Comment: 右下尾 C1 对称空心圆形气泡
//       Repost:  Instagram 双折返循环双箭头（激活态为清爽绿 #00D26A 弹性跳动）
//       Share:   40° 斜向右上飞行的 Instagram 纸飞机（圆润顶角 + 中轴折痕）
//       Save:    竖向折口书签线框 → 纯白实心弹性跳动
//   - 底部五栏（Home / Reels / Direct / Search / Profile）：
//       与参考图二一致的纯白线性/选中态矢量图标。
//

#import "DKInstagramIconView.h"
#import "DKInstagramHDR.h"
#import "DKTabBarIconDraw.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>

#pragma mark - 右侧五键 24×24 矢量路径

// 1. Like 点赞爱心
static const char *const kDKInsHeartPath =
    "M12 20.45 C11.72 20.45 11.44 20.35 11.21 20.17 "
    "C8.92 18.42 2.45 13.52 2.45 8.68 C2.45 5.58 4.86 3.55 7.62 3.55 "
    "C9.46 3.55 11.05 4.54 12.0 6.12 C12.95 4.54 14.54 3.55 16.38 3.55 "
    "C19.14 3.55 21.55 5.58 21.55 8.68 C21.55 13.52 15.08 18.42 12.79 20.17 "
    "C12.56 20.35 12.28 20.45 12.0 20.45 Z";

// 2. Comment 评论气泡（严格对称 4:30 方向 C1 小尾）
static const char *const kDKInsCommentPath =
    "M19.49 16.33 A8.65 8.65 0 1 0 16.33 19.49 "
    "L20.31 20.62 Q20.75 20.75 20.62 20.31 Z";

// 3. Repost 转发双循环箭头（参考图二右侧第三键：左支向上折右 + 右支向下折左，对称箭头尖）
static const char *const kDKInsRepostMainPath =
    "M7.10 15.30 V8.20 A2.70 2.70 0 0 1 9.80 5.50 H14.90 "
    "M16.90 8.70 V15.80 A2.70 2.70 0 0 1 14.20 18.50 H9.10";
static const char *const kDKInsRepostArrowsPath =
    "M4.55 12.85 L7.10 15.40 L9.65 12.85 "
    "M19.45 11.15 L16.90 8.60 L14.35 11.15";

// 4. Share 分享纸飞机（与 Instagram 底栏纸飞机同源：40° 飞行轴、顶部 +15° 上扬、柔和微圆角）
static const char *const kDKInsShareOuterPath =
    "M20.04 3.76 Q21.10 3.47 20.63 4.47 L13.58 19.44 Q13.06 20.53 12.84 19.34 "
    "L11.48 12.05 Q11.40 11.61 10.98 11.45 L4.03 8.85 Q2.90 8.42 4.07 8.10 Z";
static const char *const kDKInsShareCreasePath =
    "M11.40 11.61 L20.50 3.97";

// 5. Save 收藏书签
static const char *const kDKInsBookmarkPath =
    "M6.55 3.35 H17.45 A1.9 1.9 0 0 1 19.35 5.25 V20.20 "
    "C19.35 20.66 18.82 20.92 18.45 20.63 L12.36 15.55 "
    "C12.15 15.38 11.85 15.38 11.64 15.55 L5.55 20.63 "
    "C5.18 20.92 4.65 20.66 4.65 20.20 V5.25 A1.9 1.9 0 0 1 6.55 3.35 Z";

// 6. More 更多选项（Instagram Reels 第六键：上长下短双白圆角横杠 =）
static const char *const kDKInsMorePath =
    "M4.90 9.10 H19.10 M4.90 14.90 H14.80";

#pragma mark - 底部五栏 24×24 矢量路径（Home / Reels / Direct / Search / Profile）

// Home 房屋（空心轮廓 + 内门拱）
static const char *const kDKDockHomeOutlinePath =
    "M3.60 10.35 L11.15 3.70 C11.64 3.27 12.36 3.27 12.85 3.70 L20.40 10.35 "
    "C20.78 10.69 21.00 11.18 21.00 11.69 V19.35 A1.65 1.65 0 0 1 19.35 21.00 "
    "H15.10 V15.35 A1.35 1.35 0 0 0 13.75 14.00 H10.25 A1.35 1.35 0 0 0 8.90 15.35 "
    "V21.00 H4.65 A1.65 1.65 0 0 1 3.00 19.35 V11.69 C3.00 11.18 3.22 10.69 3.60 10.35 Z";

// Reels 圆角竖屏播放框（与图二选中胶囊内图标 1:1 一致：圆角矩形 + 居中向右三角形）
static const char *const kDKDockReelsBoxPath =
    "M6.10 3.40 H17.90 A3.10 3.10 0 0 1 21.00 6.50 V17.50 A3.10 3.10 0 0 1 17.90 20.60 "
    "H6.10 A3.10 3.10 0 0 1 3.00 17.50 V6.50 A3.10 3.10 0 0 1 6.10 3.40 Z";
static const char *const kDKDockReelsPlayPath =
    "M10.10 8.85 C10.10 8.32 10.68 8.00 11.13 8.28 L15.72 11.18 "
    "C16.14 11.45 16.14 12.05 15.72 12.32 L11.13 15.22 C10.68 15.50 10.10 15.18 10.10 14.65 Z";

// Direct 纸飞机（Instagram 底栏同款：40° 右上斜飞、顶部 +15° 轻扬、居中视觉质心与柔和圆角）
static const char *const kDKDockDirectOuterPath =
    "M20.04 3.76 Q21.10 3.47 20.63 4.47 L13.58 19.44 Q13.06 20.53 12.84 19.34 "
    "L11.48 12.05 Q11.40 11.61 10.98 11.45 L4.03 8.85 Q2.90 8.42 4.07 8.10 Z";
static const char *const kDKDockDirectCreasePath =
    "M11.40 11.61 L20.50 3.97";
static const char *const kDKDockDirectCreaseCutPath =
    "M11.40 11.61 L17.22 6.73";

// Search 放大镜
static const char *const kDKDockSearchCirclePath =
    "M10.75 3.60 A7.15 7.15 0 1 0 10.75 17.90 A7.15 7.15 0 1 0 10.75 3.60 Z";
static const char *const kDKDockSearchHandlePath =
    "M16.15 16.15 L20.60 20.60";

// Profile 圆框人像（图二最右：外圆 + 头部圆 + 肩部弧线）
static const char *const kDKDockProfileOuterPath =
    "M12.00 3.00 A9.00 9.00 0 1 0 12.00 21.00 A9.00 9.00 0 1 0 12.00 3.00 Z";
static const char *const kDKDockProfileHeadPath =
    "M12.00 6.85 A2.95 2.95 0 1 0 12.00 12.75 A2.95 2.95 0 1 0 12.00 6.85 Z";
static const char *const kDKDockProfileShouldersPath =
    "M6.55 18.65 C7.55 15.85 9.60 14.55 12.00 14.55 C14.40 14.55 16.45 15.85 17.45 18.65";

static const CGFloat kDKInsStrokeWidth24 = 1.98;
static const CGFloat kDKInsFilledStrokeWidth24 = 1.15;
static const CGFloat kDKInsOpticalRatio = 0.76;
static const CGFloat kDKInsMaxGlyphSide = 29.0;
static const CGFloat kDKInsVerticalOpticalOffset = 1.6;

static UIColor *DKInsLikeRedColor(void) {
    return [UIColor colorWithRed:1.0 green:(48.0 / 255.0) blue:(64.0 / 255.0) alpha:1.0];
}

static UIColor *DKInsRepostGreenColor(void) {
    return [UIColor colorWithRed:(0.0 / 255.0) green:(210.0 / 255.0) blue:(106.0 / 255.0) alpha:1.0];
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
        _hdrExposure = 1.48;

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
        case DKInstagramIconKindRepost:
            primarySVG = kDKInsRepostMainPath;
            detailSVG = kDKInsRepostArrowsPath;
            break;
        case DKInstagramIconKindShare:
            primarySVG = kDKInsShareOuterPath;
            detailSVG = kDKInsShareCreasePath;
            break;
        case DKInstagramIconKindFavorite:
            primarySVG = kDKInsBookmarkPath;
            break;
        case DKInstagramIconKindMore:
            primarySVG = kDKInsMorePath;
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

- (void)setHdrExposure:(CGFloat)hdrExposure {
    CGFloat clamped = isfinite(hdrExposure) ? fmax(1.0, fmin(2.0, hdrExposure)) : 1.0;
    if (fabs(_hdrExposure - clamped) < 0.02) return;
    _hdrExposure = clamped;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self applyStaticColorsWithScale24:0.0];
    [CATransaction commit];
}

- (void)applyStaticColorsWithScale24:(CGFloat)scale24 {
    if (!isfinite(scale24) || scale24 <= 0.0) {
        CGRect glyph = DKInsGlyphRectInBounds(self.bounds);
        scale24 = CGRectGetWidth(glyph) > 0.0 ? (CGRectGetWidth(glyph) / 24.0) : 1.0;
    }
    CGFloat strokeW = kDKInsStrokeWidth24 * scale24;
    CGFloat filledStrokeW = kDKInsFilledStrokeWidth24 * scale24;
    BOOL hdrOn = (_hdrExposure > 1.02);
    DKInsSetLayerHDR(self.layer, hdrOn);
    DKInsSetLayerHDR(_containerLayer, hdrOn);
    DKInsSetLayerHDR(_primaryLayer, hdrOn);
    DKInsSetLayerHDR(_detailLayer, hdrOn);

    if (_kind == DKInstagramIconKindLike && _active) {
        CGColorRef red = DKInsLikeRedColor().CGColor;
        _primaryLayer.fillColor = red;
        _primaryLayer.strokeColor = red;
        _primaryLayer.lineWidth = filledStrokeW;
        _detailLayer.strokeColor = red;
    } else if (_kind == DKInstagramIconKindFavorite && _active) {
        CGColorRef white = DKInsHDRWhiteColor(1.0, _hdrExposure).CGColor;
        _primaryLayer.fillColor = white;
        _primaryLayer.strokeColor = white;
        _primaryLayer.lineWidth = filledStrokeW;
        _detailLayer.strokeColor = white;
    } else if (_kind == DKInstagramIconKindRepost && _active) {
        CGColorRef green = DKInsRepostGreenColor().CGColor;
        _primaryLayer.fillColor = UIColor.clearColor.CGColor;
        _primaryLayer.strokeColor = green;
        _primaryLayer.lineWidth = strokeW * 1.08;
        _detailLayer.strokeColor = green;
    } else {
        CGColorRef white = DKInsHDRWhiteColor(1.0, _hdrExposure).CGColor;
        _primaryLayer.fillColor = UIColor.clearColor.CGColor;
        _primaryLayer.strokeColor = white;
        _primaryLayer.lineWidth = strokeW;
        _detailLayer.strokeColor = white;
    }
    _detailLayer.lineWidth = (_kind == DKInstagramIconKindRepost && _active) ? (strokeW * 1.08) : strokeW;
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
        case DKInstagramIconKindRepost:
            primarySVG = kDKInsRepostMainPath;
            detailSVG = kDKInsRepostArrowsPath;
            break;
        case DKInstagramIconKindShare:
            primarySVG = kDKInsShareOuterPath;
            detailSVG = kDKInsShareCreasePath;
            break;
        case DKInstagramIconKindFavorite: primarySVG = kDKInsBookmarkPath; break;
        case DKInstagramIconKindMore: primarySVG = kDKInsMorePath; break;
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
            } else if (kind == DKInstagramIconKindRepost && active) {
                CGContextSetRGBStrokeColor(context, 0.0, 210.0 / 255.0, 106.0 / 255.0, 1.0);
                CGContextSetLineWidth(context, kDKInsStrokeWidth24 * 1.08);
                CGContextDrawPath(context, kCGPathStroke);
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
            if (kind == DKInstagramIconKindRepost && active) {
                CGContextSetRGBStrokeColor(context, 0.0, 210.0 / 255.0, 106.0 / 255.0, 1.0);
                CGContextSetLineWidth(context, kDKInsStrokeWidth24 * 1.08);
            } else {
                CGContextSetRGBStrokeColor(context, 1.0, 1.0, 1.0, 1.0);
                CGContextSetLineWidth(context, kDKInsStrokeWidth24);
            }
            CGContextDrawPath(context, kCGPathStroke);
            CGPathRelease(p);
        }
    }
    CGContextRestoreGState(context);
}

+ (UIImage *)dockIconImageForKind:(DKInstagramDockIconKind)kind selected:(BOOL)selected side:(CGFloat)side {
    return [self dockIconImageForKind:kind selected:selected lightInk:YES side:side];
}

+ (UIImage *)dockIconImageForKind:(DKInstagramDockIconKind)kind selected:(BOOL)selected lightInk:(BOOL)lightInk side:(CGFloat)side {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; });
    NSString *key = [NSString stringWithFormat:@"%ld|%d|%d|%.1f", (long)kind, selected ? 1 : 0, lightInk ? 1 : 0, side];
    UIImage *cached = [cache objectForKey:key];
    if (cached) return cached;

    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
    fmt.opaque = NO;
    UIImage *img = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGContextRef c = ctx.CGContext;
            CGContextScaleCTM(c, side / 24.0, side / 24.0);
            CGContextSetLineCap(c, kCGLineCapRound);
            CGContextSetLineJoin(c, kCGLineJoinRound);
            if (lightInk) {
                CGFloat alpha = selected ? 1.0 : 0.90;
                CGContextSetRGBStrokeColor(c, 1.0, 1.0, 1.0, alpha);
                CGContextSetRGBFillColor(c, 1.0, 1.0, 1.0, alpha);
            } else {
                CGFloat alpha = selected ? 1.0 : 0.84;
                CGContextSetRGBStrokeColor(c, 18.0 / 255.0, 20.0 / 255.0, 26.0 / 255.0, alpha);
                CGContextSetRGBFillColor(c, 18.0 / 255.0, 20.0 / 255.0, 26.0 / 255.0, alpha);
            }

            switch (kind) {
                case DKInstagramDockIconHome: {
                    CGPathRef p = DKSVGPathCreate(kDKDockHomeOutlinePath);
                    if (p) {
                        CGContextAddPath(c, p);
                        if (selected) {
                            CGContextSetLineWidth(c, 1.1);
                            CGContextDrawPath(c, kCGPathFillStroke);
                        } else {
                            CGContextSetLineWidth(c, 1.85);
                            CGContextDrawPath(c, kCGPathStroke);
                        }
                        CGPathRelease(p);
                    }
                    break;
                }
                case DKInstagramDockIconReels: {
                    CGPathRef box = DKSVGPathCreate(kDKDockReelsBoxPath);
                    CGPathRef play = DKSVGPathCreate(kDKDockReelsPlayPath);
                    if (selected) {
                        // 参考图二：实心白圆角框 + 居中播放三角镂空（even-odd fill）
                        if (box) CGContextAddPath(c, box);
                        if (play) CGContextAddPath(c, play);
                        CGContextDrawPath(c, kCGPathEOFill);
                    } else {
                        if (box) {
                            CGContextAddPath(c, box);
                            CGContextSetLineWidth(c, 1.85);
                            CGContextDrawPath(c, kCGPathStroke);
                        }
                        if (play) {
                            CGContextAddPath(c, play);
                            CGContextSetLineWidth(c, 1.55);
                            CGContextDrawPath(c, kCGPathStroke);
                        }
                    }
                    if (box) CGPathRelease(box);
                    if (play) CGPathRelease(play);
                    break;
                }
                case DKInstagramDockIconDirect: {
                    CGPathRef outer = DKSVGPathCreate(kDKDockDirectOuterPath);
                    if (outer) {
                        CGContextAddPath(c, outer);
                        if (selected) {
                            CGContextSetLineWidth(c, 1.15);
                            CGContextDrawPath(c, kCGPathFillStroke);
                        } else {
                            CGContextSetLineWidth(c, 1.85);
                            CGContextDrawPath(c, kCGPathStroke);
                        }
                        CGPathRelease(outer);
                    }
                    CGPathRef crease = DKSVGPathCreate(selected ? kDKDockDirectCreaseCutPath : kDKDockDirectCreasePath);
                    if (crease) {
                        if (selected) {
                            CGContextSaveGState(c);
                            CGContextSetBlendMode(c, kCGBlendModeClear);
                            CGContextAddPath(c, crease);
                            CGContextSetLineWidth(c, 1.85);
                            CGContextDrawPath(c, kCGPathStroke);
                            CGContextRestoreGState(c);
                        } else {
                            CGContextAddPath(c, crease);
                            CGContextSetLineWidth(c, 1.80);
                            CGContextDrawPath(c, kCGPathStroke);
                        }
                        CGPathRelease(crease);
                    }
                    break;
                }
                case DKInstagramDockIconSearch: {
                    CGPathRef circle = DKSVGPathCreate(kDKDockSearchCirclePath);
                    CGPathRef handle = DKSVGPathCreate(kDKDockSearchHandlePath);
                    CGFloat lw = selected ? 2.35 : 1.85;
                    if (circle) {
                        CGContextAddPath(c, circle);
                        CGContextSetLineWidth(c, lw);
                        CGContextDrawPath(c, kCGPathStroke);
                        CGPathRelease(circle);
                    }
                    if (handle) {
                        CGContextAddPath(c, handle);
                        CGContextSetLineWidth(c, lw);
                        CGContextDrawPath(c, kCGPathStroke);
                        CGPathRelease(handle);
                    }
                    break;
                }
                case DKInstagramDockIconProfile: {
                    CGPathRef outer = DKSVGPathCreate(kDKDockProfileOuterPath);
                    CGPathRef head = DKSVGPathCreate(kDKDockProfileHeadPath);
                    CGPathRef shoulders = DKSVGPathCreate(kDKDockProfileShouldersPath);
                    CGFloat lw = selected ? 2.20 : 1.80;
                    if (outer) {
                        CGContextAddPath(c, outer);
                        CGContextSetLineWidth(c, lw);
                        CGContextDrawPath(c, kCGPathStroke);
                        CGPathRelease(outer);
                    }
                    if (head) {
                        CGContextAddPath(c, head);
                        if (selected) {
                            CGContextDrawPath(c, kCGPathFill);
                        } else {
                            CGContextSetLineWidth(c, 1.75);
                            CGContextDrawPath(c, kCGPathStroke);
                        }
                        CGPathRelease(head);
                    }
                    if (shoulders) {
                        CGContextAddPath(c, shoulders);
                        CGContextSetLineWidth(c, lw);
                        CGContextDrawPath(c, kCGPathStroke);
                        CGPathRelease(shoulders);
                    }
                    break;
                }
            }
        }];
    img = [img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    if (img) [cache setObject:img forKey:key];
    return img;
}

@end
