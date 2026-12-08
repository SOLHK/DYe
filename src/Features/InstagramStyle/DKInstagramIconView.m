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
//       1:1 像素级还原新版 Instagram 底栏五键（含选中/未选中全十态）。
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

// 3. Repost 转发双循环箭头（1:1 复刻 Instagram 图六/图九：左支向上箭头+左下圆弧右折，右支向下箭头+右上圆弧左折）
static const char *const kDKInsRepostMainPath =
    "M6.80 6.20 V15.20 A2.80 2.80 0 0 0 9.60 18.00 H13.40 "
    "M17.20 17.80 V8.80 A2.80 2.80 0 0 0 14.40 6.00 H10.60";
static const char *const kDKInsRepostArrowsPath =
    "M4.10 8.90 L6.80 6.20 L9.50 8.90 "
    "M14.50 15.10 L17.20 17.80 L19.90 15.10";

// 4. Share 分享纸飞机（1:1 复刻新版 Instagram 图六/图九：平直上边 + 圆钝底尾 + 内收折痕）
static const char *const kDKInsShareOuterPath =
    "M4.05 3.85 H19.95 C21.50 3.85 22.45 5.55 21.65 6.88 L14.08 19.65 "
    "C13.15 21.22 10.78 20.90 10.30 19.12 L8.65 12.80 C8.52 12.33 8.26 11.91 7.89 11.60 "
    "L2.82 7.22 C1.62 6.18 2.35 3.85 4.05 3.85 Z";
static const char *const kDKInsShareCreasePath =
    "M8.60 12.15 L15.50 8.15";

// 5. Save 收藏书签
static const char *const kDKInsBookmarkPath =
    "M6.55 3.35 H17.45 A1.9 1.9 0 0 1 19.35 5.25 V20.20 "
    "C19.35 20.66 18.82 20.92 18.45 20.63 L12.36 15.55 "
    "C12.15 15.38 11.85 15.38 11.64 15.55 L5.55 20.63 "
    "C5.18 20.92 4.65 20.66 4.65 20.20 V5.25 A1.9 1.9 0 0 1 6.55 3.35 Z";

// 6. More 更多选项（Instagram Reels / 首页卡片 1:1 上长下短双圆角横杠 =）
static const char *const kDKInsMorePath =
    "M4.60 9.00 H19.40 M4.60 15.00 H13.80";

#pragma mark - 底部五栏 24×24 矢量路径（Home / Reels / Direct / Search / Profile，1:1 对齐新版 Instagram 底栏）

// 1. Home 房屋（圆顶屋脊 + 大圆拱门洞；未选中空心轮廓，选中实心填充）
static const char *const kDKDockHomePath =
    "M2.95 10.15 L10.75 2.75 C11.46 2.08 12.54 2.08 13.25 2.75 L21.05 10.15 "
    "C21.40 10.48 21.60 10.95 21.60 11.44 V20.00 A1.80 1.80 0 0 1 19.80 21.80 "
    "H15.65 A0.85 0.85 0 0 1 14.80 20.95 V15.20 A2.80 2.80 0 0 0 9.20 15.20 "
    "V20.95 A0.85 0.85 0 0 1 8.35 21.80 H4.20 A1.80 1.80 0 0 1 2.40 20.00 "
    "V11.44 C2.40 10.95 2.60 10.48 2.95 10.15 Z";

// 2. Reels 竖向大圆角播放框（宽 16.0 × 高 20.8、圆角 5.4 + 居中圆角播放三角；选中态实心白框 + 透明镂空播放三角）
static const char *const kDKDockReelsBoxPath =
    "M9.40 1.60 H14.60 A5.40 5.40 0 0 1 20.00 7.00 V17.00 A5.40 5.40 0 0 1 14.60 22.40 "
    "H9.40 A5.40 5.40 0 0 1 4.00 17.00 V7.00 A5.40 5.40 0 0 1 9.40 1.60 Z";
static const char *const kDKDockReelsPlayPath =
    "M9.35 8.70 C9.35 7.98 10.14 7.55 10.74 7.94 L15.72 11.24 "
    "C16.26 11.60 16.26 12.40 15.72 12.76 L10.74 16.06 C10.14 16.45 9.35 16.02 9.35 15.30 Z";
static const char *const kDKDockReelsPlayCutoutPath =
    "M9.05 8.40 C9.05 7.64 9.89 7.19 10.52 7.61 L16.05 11.21 "
    "C16.63 11.59 16.63 12.41 16.05 12.79 L10.52 16.39 C9.89 16.81 9.05 16.36 9.05 15.60 Z";

// 3. Direct 纸飞机（平直上边 + 圆钝底尾 + 内收折痕；选中态实心 + 折痕透明镂空）
static const char *const kDKDockDirectOuterPath =
    "M4.05 3.45 H19.95 C21.55 3.45 22.52 5.20 21.70 6.56 L14.08 19.65 "
    "C13.15 21.25 10.75 20.92 10.28 19.12 L8.62 12.75 C8.50 12.28 8.24 11.86 7.87 11.55 "
    "L2.76 7.05 C1.55 5.98 2.30 3.45 4.05 3.45 Z";
static const char *const kDKDockDirectCreasePath =
    "M8.60 12.10 L15.50 8.05";
static const char *const kDKDockDirectCreaseCutPath =
    "M7.75 12.58 L15.30 8.12";

// 4. Search 放大镜（未选中常规线宽 2.05，选中态粗环加粗线宽 3.15 且外径一致）
static const char *const kDKDockSearchCirclePath =
    "M10.55 2.40 A8.15 8.15 0 1 0 10.55 18.70 A8.15 8.15 0 1 0 10.55 2.40 Z";
static const char *const kDKDockSearchHandlePath =
    "M16.50 16.50 L21.45 21.45";
static const char *const kDKDockSearchSelectedCirclePath =
    "M10.55 2.95 A7.60 7.60 0 1 0 10.55 18.15 A7.60 7.60 0 1 0 10.55 2.95 Z";
static const char *const kDKDockSearchSelectedHandlePath =
    "M16.20 16.20 L21.15 21.15";

// 5. Profile 圆框人像（未选中外圆+空心头+内裁肩弧；选中态实心白圆+透明镂空人像并保留底缘白边）
static const char *const kDKDockProfileOuterPath =
    "M12.00 2.00 A10.00 10.00 0 1 0 12.00 22.00 A10.00 10.00 0 1 0 12.00 2.00 Z";
static const char *const kDKDockProfileHeadPath =
    "M12.00 6.20 A3.05 3.05 0 1 0 12.00 12.30 A3.05 3.05 0 1 0 12.00 6.20 Z";
static const char *const kDKDockProfileShouldersPath =
    "M5.35 19.35 C6.80 16.35 9.15 15.00 12.00 15.00 C14.85 15.00 17.20 16.35 18.65 19.35";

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
        pop.values = @[ @1.0, @0.89, @1.14, @1.0 ];
        pop.keyTimes = @[ @0.0, @0.22, @0.58, @1.0 ];
        pop.duration = (_kind == DKInstagramIconKindLike) ? 0.28 : 0.25;
    } else {
        pop.values = @[ @1.0, @0.92, @1.0 ];
        pop.keyTimes = @[ @0.0, @0.38, @1.0 ];
        pop.duration = 0.20;
    }
    pop.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.22f :1.0f :0.36f :1.0f];
    DKInsConfigureHighFPS(pop);
    [_containerLayer addAnimation:pop forKey:@"dk.insPop"];
}

- (void)setPressed:(BOOL)pressed {
    if (_pressed == pressed) return;
    _pressed = pressed;
    CGFloat targetScale = pressed ? 0.90 : 1.0;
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
    spring.stiffness = pressed ? 440.0 : 380.0;
    spring.damping = pressed ? 38.0 : 34.0;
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
                CGFloat alpha = selected ? 1.0 : 0.96;
                CGContextSetRGBStrokeColor(c, 1.0, 1.0, 1.0, alpha);
                CGContextSetRGBFillColor(c, 1.0, 1.0, 1.0, alpha);
            } else {
                CGFloat alpha = selected ? 1.0 : 0.88;
                CGContextSetRGBStrokeColor(c, 18.0 / 255.0, 20.0 / 255.0, 26.0 / 255.0, alpha);
                CGContextSetRGBFillColor(c, 18.0 / 255.0, 20.0 / 255.0, 26.0 / 255.0, alpha);
            }

            switch (kind) {
                case DKInstagramDockIconHome: {
                    CGPathRef p = DKSVGPathCreate(kDKDockHomePath);
                    if (p) {
                        CGContextAddPath(c, p);
                        if (selected) {
                            CGContextSetLineWidth(c, 1.55);
                            CGContextDrawPath(c, kCGPathFillStroke);
                        } else {
                            CGContextSetLineWidth(c, 2.00);
                            CGContextDrawPath(c, kCGPathStroke);
                        }
                        CGPathRelease(p);
                    }
                    break;
                }
                case DKInstagramDockIconReels: {
                    CGPathRef box = DKSVGPathCreate(kDKDockReelsBoxPath);
                    if (selected) {
                        if (box) {
                            CGContextAddPath(c, box);
                            CGContextSetLineWidth(c, 1.55);
                            CGContextDrawPath(c, kCGPathFillStroke);
                        }
                        CGPathRef playCut = DKSVGPathCreate(kDKDockReelsPlayCutoutPath);
                        if (playCut) {
                            CGContextSaveGState(c);
                            CGContextSetBlendMode(c, kCGBlendModeClear);
                            CGContextAddPath(c, playCut);
                            CGContextDrawPath(c, kCGPathFill);
                            CGContextRestoreGState(c);
                            CGPathRelease(playCut);
                        }
                    } else {
                        if (box) {
                            CGContextAddPath(c, box);
                            CGContextSetLineWidth(c, 2.00);
                            CGContextDrawPath(c, kCGPathStroke);
                        }
                        CGPathRef play = DKSVGPathCreate(kDKDockReelsPlayPath);
                        if (play) {
                            CGContextAddPath(c, play);
                            CGContextSetLineWidth(c, 1.85);
                            CGContextDrawPath(c, kCGPathStroke);
                            CGPathRelease(play);
                        }
                    }
                    if (box) CGPathRelease(box);
                    break;
                }
                case DKInstagramDockIconDirect: {
                    CGPathRef outer = DKSVGPathCreate(kDKDockDirectOuterPath);
                    if (outer) {
                        CGContextAddPath(c, outer);
                        if (selected) {
                            CGContextSetLineWidth(c, 1.45);
                            CGContextDrawPath(c, kCGPathFillStroke);
                        } else {
                            CGContextSetLineWidth(c, 2.00);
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
                            CGContextSetLineWidth(c, 2.35);
                            CGContextDrawPath(c, kCGPathStroke);
                            CGContextRestoreGState(c);
                        } else {
                            CGContextAddPath(c, crease);
                            CGContextSetLineWidth(c, 2.00);
                            CGContextDrawPath(c, kCGPathStroke);
                        }
                        CGPathRelease(crease);
                    }
                    break;
                }
                case DKInstagramDockIconSearch: {
                    CGPathRef circle = DKSVGPathCreate(selected ? kDKDockSearchSelectedCirclePath : kDKDockSearchCirclePath);
                    CGPathRef handle = DKSVGPathCreate(selected ? kDKDockSearchSelectedHandlePath : kDKDockSearchHandlePath);
                    CGFloat lw = selected ? 3.15 : 2.05;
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
                    if (selected) {
                        // 选中态：实心圆盘 + 透明镂空头肩剪影（保留底部完整白色圆弧边）
                        CGContextAddEllipseInRect(c, CGRectMake(1.05, 1.05, 21.90, 21.90));
                        CGContextDrawPath(c, kCGPathFill);

                        CGContextSaveGState(c);
                        CGContextSetBlendMode(c, kCGBlendModeClear);
                        CGContextAddEllipseInRect(c, CGRectMake(12.0 - 3.65, 9.10 - 3.65, 7.30, 7.30));
                        CGContextDrawPath(c, kCGPathFill);
                        CGContextAddEllipseInRect(c, CGRectMake(12.0 - 8.45, 12.0 - 8.45, 16.90, 16.90));
                        CGContextClip(c);
                        CGContextAddEllipseInRect(c, CGRectMake(12.0 - 7.10, 19.60 - 4.70, 14.20, 9.40));
                        CGContextDrawPath(c, kCGPathFill);
                        CGContextRestoreGState(c);
                    } else {
                        CGPathRef outer = DKSVGPathCreate(kDKDockProfileOuterPath);
                        CGPathRef head = DKSVGPathCreate(kDKDockProfileHeadPath);
                        CGPathRef shoulders = DKSVGPathCreate(kDKDockProfileShouldersPath);
                        if (outer) {
                            CGContextAddPath(c, outer);
                            CGContextSetLineWidth(c, 2.00);
                            CGContextDrawPath(c, kCGPathStroke);
                            CGPathRelease(outer);
                        }
                        if (head) {
                            CGContextAddPath(c, head);
                            CGContextSetLineWidth(c, 1.95);
                            CGContextDrawPath(c, kCGPathStroke);
                            CGPathRelease(head);
                        }
                        if (shoulders) {
                            CGContextSaveGState(c);
                            CGContextAddEllipseInRect(c, CGRectMake(2.20, 2.20, 19.60, 19.60));
                            CGContextClip(c);
                            CGContextAddPath(c, shoulders);
                            CGContextSetLineWidth(c, 1.95);
                            CGContextDrawPath(c, kCGPathStroke);
                            CGContextRestoreGState(c);
                            CGPathRelease(shoulders);
                        }
                    }
                    break;
                }
            }
        }];
    img = [img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    if (img) [cache setObject:img forKey:key];
    return img;
}

+ (UIImage *)instagramWordmarkImageWithChevron:(BOOL)showChevron {
    static UIImage *cachedWithChevron = nil;
    static UIImage *cachedPlain = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIImage *(^renderWordmark)(BOOL) = ^UIImage *(BOOL withChevron) {
            CGSize sz = CGSizeMake(withChevron ? 132.0 : 120.0, 30.0);
            UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
            fmt.opaque = NO;
            UIImage *im = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt]
                imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
                    CGContextRef c = ctx.CGContext;
                    CGContextSetStrokeColorWithColor(c, UIColor.whiteColor.CGColor);
                    CGContextSetLineJoin(c, kCGLineJoinRound);
                    CGFloat sw = 2.25;

                    void (^strokeButtLine)(CGPoint, CGPoint) = ^(CGPoint a, CGPoint b) {
                        CGContextSetLineCap(c, kCGLineCapButt);
                        CGContextSetLineWidth(c, sw);
                        CGContextMoveToPoint(c, a.x, a.y);
                        CGContextAddLineToPoint(c, b.x, b.y);
                        CGContextStrokePath(c);
                    };
                    void (^strokeRoundPath)(UIBezierPath *, CGFloat) = ^(UIBezierPath *path, CGFloat w) {
                        CGContextSetLineCap(c, kCGLineCapRound);
                        CGContextSetLineWidth(c, w);
                        CGContextAddPath(c, path.CGPath);
                        CGContextStrokePath(c);
                    };

                    // 1. 'I'
                    strokeButtLine(CGPointMake(4.5, 3.2), CGPointMake(4.5, 21.8));

                    // 2. 'n'
                    strokeButtLine(CGPointMake(10.0, 8.6), CGPointMake(10.0, 21.8));
                    UIBezierPath *nArch = [UIBezierPath bezierPath];
                    [nArch moveToPoint:CGPointMake(10.0, 13.4)];
                    [nArch addCurveToPoint:CGPointMake(15.0, 8.9)
                             controlPoint1:CGPointMake(10.0, 10.2)
                             controlPoint2:CGPointMake(12.2, 8.9)];
                    [nArch addCurveToPoint:CGPointMake(19.6, 14.0)
                             controlPoint1:CGPointMake(17.9, 8.9)
                             controlPoint2:CGPointMake(19.6, 10.8)];
                    strokeRoundPath(nArch, sw);
                    strokeButtLine(CGPointMake(19.6, 13.8), CGPointMake(19.6, 21.8));

                    // 3. 's' (Instagram Sans Headline 艺术体 s)
                    UIBezierPath *sPath = [UIBezierPath bezierPath];
                    [sPath moveToPoint:CGPointMake(31.2, 10.8)];
                    [sPath addCurveToPoint:CGPointMake(26.4, 9.3)
                             controlPoint1:CGPointMake(30.4, 9.2)
                             controlPoint2:CGPointMake(28.3, 8.8)];
                    [sPath addCurveToPoint:CGPointMake(26.0, 13.8)
                             controlPoint1:CGPointMake(24.0, 9.9)
                             controlPoint2:CGPointMake(23.8, 12.6)];
                    [sPath addCurveToPoint:CGPointMake(30.6, 15.6)
                             controlPoint1:CGPointMake(27.6, 14.6)
                             controlPoint2:CGPointMake(29.2, 14.8)];
                    [sPath addCurveToPoint:CGPointMake(28.6, 21.1)
                             controlPoint1:CGPointMake(32.7, 16.9)
                             controlPoint2:CGPointMake(32.0, 20.6)];
                    [sPath addCurveToPoint:CGPointMake(23.4, 19.0)
                             controlPoint1:CGPointMake(26.2, 21.4)
                             controlPoint2:CGPointMake(24.2, 20.4)];
                    strokeRoundPath(sPath, sw);

                    // 4. 't'
                    strokeButtLine(CGPointMake(37.2, 4.6), CGPointMake(37.2, 17.8));
                    UIBezierPath *tFoot = [UIBezierPath bezierPath];
                    [tFoot moveToPoint:CGPointMake(37.2, 17.6)];
                    [tFoot addCurveToPoint:CGPointMake(41.0, 20.8)
                             controlPoint1:CGPointMake(37.2, 20.4)
                             controlPoint2:CGPointMake(38.7, 21.1)];
                    strokeRoundPath(tFoot, sw);
                    strokeButtLine(CGPointMake(34.1, 9.3), CGPointMake(40.8, 9.3));

                    // 5. 'a' (first)
                    UIBezierPath *a1 = [UIBezierPath bezierPath];
                    [a1 moveToPoint:CGPointMake(54.2, 14.8)];
                    [a1 addCurveToPoint:CGPointMake(49.0, 8.9)
                          controlPoint1:CGPointMake(54.2, 10.9)
                          controlPoint2:CGPointMake(51.9, 8.9)];
                    [a1 addCurveToPoint:CGPointMake(43.6, 15.0)
                          controlPoint1:CGPointMake(45.7, 8.9)
                          controlPoint2:CGPointMake(43.6, 11.6)];
                    [a1 addCurveToPoint:CGPointMake(49.0, 21.2)
                          controlPoint1:CGPointMake(43.6, 18.5)
                          controlPoint2:CGPointMake(45.7, 21.2)];
                    [a1 addCurveToPoint:CGPointMake(54.2, 15.4)
                          controlPoint1:CGPointMake(51.9, 21.2)
                          controlPoint2:CGPointMake(54.2, 19.2)];
                    strokeRoundPath(a1, sw);
                    strokeButtLine(CGPointMake(54.2, 8.6), CGPointMake(54.2, 21.8));

                    // 6. 'g'
                    UIBezierPath *gBowl = [UIBezierPath bezierPath];
                    [gBowl moveToPoint:CGPointMake(68.8, 14.6)];
                    [gBowl addCurveToPoint:CGPointMake(63.6, 8.9)
                             controlPoint1:CGPointMake(68.8, 10.8)
                             controlPoint2:CGPointMake(66.5, 8.9)];
                    [gBowl addCurveToPoint:CGPointMake(58.2, 14.9)
                             controlPoint1:CGPointMake(60.3, 8.9)
                             controlPoint2:CGPointMake(58.2, 11.5)];
                    [gBowl addCurveToPoint:CGPointMake(63.6, 20.9)
                             controlPoint1:CGPointMake(58.2, 18.3)
                             controlPoint2:CGPointMake(60.3, 20.9)];
                    [gBowl addCurveToPoint:CGPointMake(68.8, 15.2)
                             controlPoint1:CGPointMake(66.5, 20.9)
                             controlPoint2:CGPointMake(68.8, 19.0)];
                    strokeRoundPath(gBowl, sw);
                    strokeButtLine(CGPointMake(68.8, 8.6), CGPointMake(68.8, 22.0));
                    UIBezierPath *gTail = [UIBezierPath bezierPath];
                    [gTail moveToPoint:CGPointMake(68.8, 21.6)];
                    [gTail addCurveToPoint:CGPointMake(63.5, 27.4)
                             controlPoint1:CGPointMake(68.8, 25.8)
                             controlPoint2:CGPointMake(66.4, 27.4)];
                    [gTail addCurveToPoint:CGPointMake(58.7, 24.3)
                             controlPoint1:CGPointMake(60.8, 27.4)
                             controlPoint2:CGPointMake(59.2, 25.9)];
                    strokeRoundPath(gTail, sw);

                    // 7. 'r' (标志性艺术体手写 r)
                    UIBezierPath *rPath = [UIBezierPath bezierPath];
                    [rPath moveToPoint:CGPointMake(72.9, 10.6)];
                    [rPath addCurveToPoint:CGPointMake(75.8, 9.1)
                             controlPoint1:CGPointMake(73.0, 9.3)
                             controlPoint2:CGPointMake(74.0, 9.1)];
                    [rPath addLineToPoint:CGPointMake(81.4, 9.1)];
                    [rPath addCurveToPoint:CGPointMake(75.5, 17.4)
                             controlPoint1:CGPointMake(79.5, 11.1)
                             controlPoint2:CGPointMake(76.6, 14.6)];
                    [rPath addCurveToPoint:CGPointMake(78.2, 21.1)
                             controlPoint1:CGPointMake(74.6, 19.6)
                             controlPoint2:CGPointMake(75.7, 21.1)];
                    [rPath addCurveToPoint:CGPointMake(82.2, 19.1)
                             controlPoint1:CGPointMake(80.0, 21.1)
                             controlPoint2:CGPointMake(81.4, 20.2)];
                    strokeRoundPath(rPath, sw);

                    // 8. 'a' (second)
                    UIBezierPath *a2 = [UIBezierPath bezierPath];
                    [a2 moveToPoint:CGPointMake(95.0, 14.8)];
                    [a2 addCurveToPoint:CGPointMake(89.8, 8.9)
                          controlPoint1:CGPointMake(95.0, 10.9)
                          controlPoint2:CGPointMake(92.7, 8.9)];
                    [a2 addCurveToPoint:CGPointMake(84.4, 15.0)
                          controlPoint1:CGPointMake(86.5, 8.9)
                          controlPoint2:CGPointMake(84.4, 11.6)];
                    [a2 addCurveToPoint:CGPointMake(89.8, 21.2)
                          controlPoint1:CGPointMake(84.4, 18.5)
                          controlPoint2:CGPointMake(86.5, 21.2)];
                    [a2 addCurveToPoint:CGPointMake(95.0, 15.4)
                          controlPoint1:CGPointMake(92.7, 21.2)
                          controlPoint2:CGPointMake(95.0, 19.2)];
                    strokeRoundPath(a2, sw);
                    strokeButtLine(CGPointMake(95.0, 8.6), CGPointMake(95.0, 21.8));

                    // 9. 'm'
                    strokeButtLine(CGPointMake(99.0, 8.6), CGPointMake(99.0, 21.8));
                    UIBezierPath *m1 = [UIBezierPath bezierPath];
                    [m1 moveToPoint:CGPointMake(99.0, 13.2)];
                    [m1 addCurveToPoint:CGPointMake(103.2, 8.9)
                          controlPoint1:CGPointMake(99.0, 10.2)
                          controlPoint2:CGPointMake(100.8, 8.9)];
                    [m1 addCurveToPoint:CGPointMake(107.3, 14.0)
                          controlPoint1:CGPointMake(105.7, 8.9)
                          controlPoint2:CGPointMake(107.3, 10.8)];
                    strokeRoundPath(m1, sw);
                    strokeButtLine(CGPointMake(107.3, 13.8), CGPointMake(107.3, 21.8));

                    UIBezierPath *m2 = [UIBezierPath bezierPath];
                    [m2 moveToPoint:CGPointMake(107.3, 13.2)];
                    [m2 addCurveToPoint:CGPointMake(111.5, 8.9)
                          controlPoint1:CGPointMake(107.3, 10.2)
                          controlPoint2:CGPointMake(109.1, 8.9)];
                    [m2 addCurveToPoint:CGPointMake(115.6, 14.0)
                          controlPoint1:CGPointMake(114.0, 8.9)
                          controlPoint2:CGPointMake(115.6, 10.8)];
                    strokeRoundPath(m2, sw);
                    strokeButtLine(CGPointMake(115.6, 13.8), CGPointMake(115.6, 21.8));

                    // 10. 右侧轻细下拉折线箭头 '⌄'
                    if (withChevron) {
                        UIBezierPath *chev = [UIBezierPath bezierPath];
                        [chev moveToPoint:CGPointMake(122.4, 13.6)];
                        [chev addLineToPoint:CGPointMake(125.8, 17.0)];
                        [chev addLineToPoint:CGPointMake(129.2, 13.6)];
                        strokeRoundPath(chev, 1.55);
                    }
                }];
            return [im imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        };
        cachedWithChevron = renderWordmark(YES);
        cachedPlain = renderWordmark(NO);
    });
    return showChevron ? cachedWithChevron : cachedPlain;
}

@end
