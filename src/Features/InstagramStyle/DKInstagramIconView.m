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

#import "DKRefreshRateCoordinator.h"
#import "DKInstagramIconView.h"
#import "DKHDRControls.h"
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
    if (self.window) DKHDRRebind();
}

- (void)dk_visitHDRControls:(DKHDRVisitor)visit {
    if (_kind == DKInstagramIconKindLike || _kind == DKInstagramIconKindFavorite ||
        _kind == DKInstagramIconKindShare || _kind == DKInstagramIconKindComment ||
        _kind == DKInstagramIconKindRepost || _kind == DKInstagramIconKindMore) {
        visit(self, _primaryLayer, DKHDRActions);
        visit(self, _detailLayer, DKHDRActions);
    }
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
        _detailLayer.strokeColor = red;
    } else if (_kind == DKInstagramIconKindFavorite && _active) {
        CGColorRef white = UIColor.whiteColor.CGColor;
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
        CGColorRef white = UIColor.whiteColor.CGColor;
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
    // 相同状态的布局同步不覆盖 HDR 描边，也不中断正在播放的点按动画。
    if (_active == active) return;
    _active = active;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self applyStaticColorsWithScale24:0.0];
    [CATransaction commit];
    if (self.window) DKHDRRebind();

    if (!animated || UIAccessibilityIsReduceMotionEnabled()) {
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
    DKRefreshRateConfigureAnimation(pop, nil);
    [_containerLayer addAnimation:pop forKey:@"dk.insPop"];
}

- (void)setPressed:(BOOL)pressed {
    if (_pressed == pressed) return;
    _pressed = pressed;
    CGFloat targetScale = pressed ? 0.90 : 1.0;
    CATransform3D targetT = CATransform3DMakeScale(targetScale, targetScale, 1.0);
    if (UIAccessibilityIsReduceMotionEnabled()) {
        [_containerLayer removeAnimationForKey:@"dk.insPress"];
        [_containerLayer removeAnimationForKey:@"dk.insPop"];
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
    DKRefreshRateConfigureAnimation(spring, nil);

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

- (CGRect)dk_dockOpticalBounds {
    if (CGRectIsEmpty(self.bounds)) return CGRectZero;
    if (!_primaryLayer.path && _kind != DKInstagramIconKindNone) {
        [self rebuildPaths];
    }
    CGRect unionBox = CGRectNull;
    if (_primaryLayer.path && !_primaryLayer.hidden && _primaryLayer.opacity > 0.01f) {
        CGRect b = CGPathGetBoundingBox(_primaryLayer.path);
        if (!CGRectIsNull(b) && !CGRectIsInfinite(b)) {
            CGFloat pad = MAX(0.5, _primaryLayer.lineWidth * 0.5);
            unionBox = CGRectInset(b, -pad, -pad);
        }
    }
    if (_detailLayer.path && !_detailLayer.hidden && _detailLayer.opacity > 0.01f) {
        CGRect b2 = CGPathGetBoundingBox(_detailLayer.path);
        if (!CGRectIsNull(b2) && !CGRectIsInfinite(b2)) {
            CGFloat pad2 = MAX(0.5, _detailLayer.lineWidth * 0.5);
            CGRect eb2 = CGRectInset(b2, -pad2, -pad2);
            unionBox = CGRectIsNull(unionBox) ? eb2 : CGRectUnion(unionBox, eb2);
        }
    }
    if (!CGRectIsNull(unionBox) && !CGRectIsEmpty(unionBox)) {
        return CGRectIntersection(unionBox, self.bounds);
    }
    return DKInsGlyphRectInBounds(self.bounds);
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
    return [self dockIconImageForKind:kind selected:selected lightInk:lightInk redInk:NO side:side];
}

+ (UIImage *)dockIconImageForKind:(DKInstagramDockIconKind)kind selected:(BOOL)selected lightInk:(BOOL)lightInk redInk:(BOOL)redInk side:(CGFloat)side {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; });
    BOOL red = selected && redInk;
    NSString *key = [NSString stringWithFormat:@"%ld|%d|%d|%.1f", (long)kind, selected ? 1 : 0, red ? 2 : (lightInk ? 1 : 0), side];
    UIImage *cached = [cache objectForKey:key];
    if (cached) return cached;

    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
    fmt.opaque = NO;
    fmt.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    UIImage *img = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGContextRef c = ctx.CGContext;
            CGContextScaleCTM(c, side / 24.0, side / 24.0);
            CGContextSetLineCap(c, kCGLineCapRound);
            CGContextSetLineJoin(c, kCGLineJoinRound);
            // HDR 增强直接读取 CGImage，选中色必须写进像素，不能只留在 UIImage 的着色信息里。
            if (red) {
                [DKInsDockRedColor() set];
            } else if (lightInk) {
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
            CGSize sz = CGSizeMake(withChevron ? 134.0 : 120.0, 30.0);
            UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
            fmt.opaque = NO;
            UIImage *im = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt]
                imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
                    CGContextRef c = ctx.CGContext;
                    CGContextSetStrokeColorWithColor(c, UIColor.whiteColor.CGColor);
                    CGContextSetLineJoin(c, kCGLineJoinRound);

                    // 1:1 复刻新版 Instagram 艺术体字标（124×28 实测母版等比缩放至 116×26.2pt）
                    CGContextSaveGState(c);
                    CGContextTranslateCTM(c, 2.0, 2.0);
                    CGContextScaleCTM(c, 0.935, 0.935);
                    CGFloat sw = 2.68;

                    void (^strokeButtLine)(CGPoint, CGPoint) = ^(CGPoint a, CGPoint b) {
                        CGContextSetLineCap(c, kCGLineCapButt);
                        CGContextSetLineWidth(c, sw);
                        CGContextMoveToPoint(c, a.x, a.y);
                        CGContextAddLineToPoint(c, b.x, b.y);
                        CGContextStrokePath(c);
                    };
                    void (^strokePathWithCap)(UIBezierPath *, CGFloat, CGLineCap) =
                        ^(UIBezierPath *path, CGFloat w, CGLineCap cap) {
                            CGContextSetLineCap(c, cap);
                            CGContextSetLineWidth(c, w);
                            CGContextAddPath(c, path.CGPath);
                            CGContextStrokePath(c);
                        };

                    // 1. 'I'
                    strokeButtLine(CGPointMake(1.50, 0.55), CGPointMake(1.50, 20.50));

                    // 2 + 3. 'n' → 's' 标志性手写连笔（n 右腿底弧顺势右上挑入 s 顶点）
                    strokeButtLine(CGPointMake(6.85, 6.10), CGPointMake(6.85, 20.50));
                    UIBezierPath *nsPath = [UIBezierPath bezierPath];
                    [nsPath moveToPoint:CGPointMake(6.85, 11.50)];
                    [nsPath addCurveToPoint:CGPointMake(11.80, 6.95)
                              controlPoint1:CGPointMake(6.85, 7.70)
                              controlPoint2:CGPointMake(9.10, 6.95)];
                    [nsPath addCurveToPoint:CGPointMake(16.55, 12.00)
                              controlPoint1:CGPointMake(14.80, 6.95)
                              controlPoint2:CGPointMake(16.55, 8.60)];
                    [nsPath addLineToPoint:CGPointMake(16.55, 16.50)];
                    [nsPath addCurveToPoint:CGPointMake(20.80, 17.20)
                              controlPoint1:CGPointMake(16.55, 19.90)
                              controlPoint2:CGPointMake(19.00, 20.10)];
                    [nsPath addCurveToPoint:CGPointMake(25.60, 6.95)
                              controlPoint1:CGPointMake(22.70, 13.90)
                              controlPoint2:CGPointMake(24.10, 9.60)];
                    [nsPath addCurveToPoint:CGPointMake(31.40, 15.80)
                              controlPoint1:CGPointMake(27.70, 9.20)
                              controlPoint2:CGPointMake(31.30, 12.60)];
                    [nsPath addCurveToPoint:CGPointMake(27.10, 19.45)
                              controlPoint1:CGPointMake(31.50, 18.70)
                              controlPoint2:CGPointMake(29.40, 19.55)];
                    [nsPath addCurveToPoint:CGPointMake(24.90, 18.90)
                              controlPoint1:CGPointMake(26.20, 19.40)
                              controlPoint2:CGPointMake(25.50, 19.20)];
                    strokePathWithCap(nsPath, sw, kCGLineCapButt);

                    // 4. 't'
                    UIBezierPath *tStem = [UIBezierPath bezierPath];
                    [tStem moveToPoint:CGPointMake(36.70, 1.80)];
                    [tStem addLineToPoint:CGPointMake(36.70, 16.40)];
                    [tStem addCurveToPoint:CGPointMake(41.20, 19.35)
                             controlPoint1:CGPointMake(36.70, 19.10)
                             controlPoint2:CGPointMake(38.00, 19.45)];
                    strokePathWithCap(tStem, sw, kCGLineCapButt);
                    strokeButtLine(CGPointMake(32.30, 7.10), CGPointMake(41.10, 7.10));

                    // 5. 'a' (first)
                    UIBezierPath *a1 = [UIBezierPath bezierPath];
                    [a1 moveToPoint:CGPointMake(55.85, 12.50)];
                    [a1 addCurveToPoint:CGPointMake(49.90, 6.95)
                          controlPoint1:CGPointMake(55.85, 8.50)
                          controlPoint2:CGPointMake(53.40, 6.95)];
                    [a1 addCurveToPoint:CGPointMake(44.05, 13.25)
                          controlPoint1:CGPointMake(45.90, 6.95)
                          controlPoint2:CGPointMake(44.05, 9.50)];
                    [a1 addCurveToPoint:CGPointMake(49.80, 19.45)
                          controlPoint1:CGPointMake(44.05, 17.10)
                          controlPoint2:CGPointMake(45.90, 19.45)];
                    [a1 addCurveToPoint:CGPointMake(55.85, 13.90)
                          controlPoint1:CGPointMake(53.40, 19.45)
                          controlPoint2:CGPointMake(55.85, 17.60)];
                    strokePathWithCap(a1, sw, kCGLineCapRound);
                    strokeButtLine(CGPointMake(55.85, 6.00), CGPointMake(55.85, 20.50));

                    // 6. 'g'
                    UIBezierPath *gBowl = [UIBezierPath bezierPath];
                    [gBowl moveToPoint:CGPointMake(72.45, 12.50)];
                    [gBowl addCurveToPoint:CGPointMake(66.60, 6.95)
                             controlPoint1:CGPointMake(72.45, 8.50)
                             controlPoint2:CGPointMake(70.00, 6.95)];
                    [gBowl addCurveToPoint:CGPointMake(60.75, 13.25)
                             controlPoint1:CGPointMake(62.60, 6.95)
                             controlPoint2:CGPointMake(60.75, 9.50)];
                    [gBowl addCurveToPoint:CGPointMake(66.60, 19.45)
                             controlPoint1:CGPointMake(60.75, 17.10)
                             controlPoint2:CGPointMake(62.60, 19.45)];
                    [gBowl addCurveToPoint:CGPointMake(72.45, 13.90)
                             controlPoint1:CGPointMake(70.00, 19.45)
                             controlPoint2:CGPointMake(72.45, 17.60)];
                    strokePathWithCap(gBowl, sw, kCGLineCapRound);
                    UIBezierPath *gDesc = [UIBezierPath bezierPath];
                    [gDesc moveToPoint:CGPointMake(72.45, 6.00)];
                    [gDesc addLineToPoint:CGPointMake(72.45, 21.70)];
                    [gDesc addCurveToPoint:CGPointMake(68.10, 26.40)
                             controlPoint1:CGPointMake(72.45, 25.10)
                             controlPoint2:CGPointMake(70.80, 26.40)];
                    [gDesc addCurveToPoint:CGPointMake(64.70, 23.00)
                             controlPoint1:CGPointMake(65.60, 26.40)
                             controlPoint2:CGPointMake(64.70, 24.90)];
                    [gDesc addCurveToPoint:CGPointMake(65.20, 21.40)
                             controlPoint1:CGPointMake(64.70, 22.30)
                             controlPoint2:CGPointMake(64.90, 21.80)];
                    strokePathWithCap(gDesc, sw, kCGLineCapButt);

                    // 7. 'r' → 'a' 标志性平顶横折连笔
                    UIBezierPath *rPath = [UIBezierPath bezierPath];
                    [rPath moveToPoint:CGPointMake(75.90, 7.05)];
                    [rPath addLineToPoint:CGPointMake(82.70, 7.05)];
                    [rPath addCurveToPoint:CGPointMake(79.20, 15.60)
                             controlPoint1:CGPointMake(81.50, 9.70)
                             controlPoint2:CGPointMake(79.50, 13.00)];
                    [rPath addCurveToPoint:CGPointMake(83.40, 19.45)
                             controlPoint1:CGPointMake(78.90, 18.20)
                             controlPoint2:CGPointMake(80.60, 19.45)];
                    [rPath addCurveToPoint:CGPointMake(87.40, 17.30)
                             controlPoint1:CGPointMake(85.30, 19.35)
                             controlPoint2:CGPointMake(86.40, 18.60)];
                    strokePathWithCap(rPath, sw, kCGLineCapButt);

                    // 8. 'a' (second)
                    UIBezierPath *a2 = [UIBezierPath bezierPath];
                    [a2 moveToPoint:CGPointMake(99.00, 12.50)];
                    [a2 addCurveToPoint:CGPointMake(93.05, 6.95)
                          controlPoint1:CGPointMake(99.00, 8.50)
                          controlPoint2:CGPointMake(96.55, 6.95)];
                    [a2 addCurveToPoint:CGPointMake(87.20, 13.25)
                          controlPoint1:CGPointMake(89.05, 6.95)
                          controlPoint2:CGPointMake(87.20, 9.50)];
                    [a2 addCurveToPoint:CGPointMake(92.95, 19.45)
                          controlPoint1:CGPointMake(87.20, 17.10)
                          controlPoint2:CGPointMake(89.05, 19.45)];
                    [a2 addCurveToPoint:CGPointMake(99.00, 13.90)
                          controlPoint1:CGPointMake(96.55, 19.45)
                          controlPoint2:CGPointMake(99.00, 17.60)];
                    strokePathWithCap(a2, sw, kCGLineCapRound);
                    strokeButtLine(CGPointMake(99.00, 6.00), CGPointMake(99.00, 20.50));

                    // 9. 'm'
                    strokeButtLine(CGPointMake(104.25, 6.00), CGPointMake(104.25, 20.50));
                    UIBezierPath *m1 = [UIBezierPath bezierPath];
                    [m1 moveToPoint:CGPointMake(104.25, 11.40)];
                    [m1 addCurveToPoint:CGPointMake(108.95, 6.95)
                          controlPoint1:CGPointMake(104.25, 7.70)
                          controlPoint2:CGPointMake(106.40, 6.95)];
                    [m1 addCurveToPoint:CGPointMake(113.45, 11.80)
                          controlPoint1:CGPointMake(111.55, 6.95)
                          controlPoint2:CGPointMake(113.45, 8.50)];
                    strokePathWithCap(m1, sw, kCGLineCapRound);
                    strokeButtLine(CGPointMake(113.45, 11.40), CGPointMake(113.45, 20.50));

                    UIBezierPath *m2 = [UIBezierPath bezierPath];
                    [m2 moveToPoint:CGPointMake(113.45, 11.40)];
                    [m2 addCurveToPoint:CGPointMake(118.05, 6.95)
                          controlPoint1:CGPointMake(113.45, 7.70)
                          controlPoint2:CGPointMake(115.60, 6.95)];
                    [m2 addCurveToPoint:CGPointMake(122.45, 11.80)
                          controlPoint1:CGPointMake(120.60, 6.95)
                          controlPoint2:CGPointMake(122.45, 8.50)];
                    strokePathWithCap(m2, sw, kCGLineCapRound);
                    strokeButtLine(CGPointMake(122.45, 11.40), CGPointMake(122.45, 20.50));

                    CGContextRestoreGState(c);

                    // 10. 可选右侧轻细下拉折线箭头 '⌄'
                    if (withChevron) {
                        UIBezierPath *chev = [UIBezierPath bezierPath];
                        [chev moveToPoint:CGPointMake(123.6, 12.6)];
                        [chev addLineToPoint:CGPointMake(127.0, 16.0)];
                        [chev addLineToPoint:CGPointMake(130.4, 12.6)];
                        strokePathWithCap(chev, 1.55, kCGLineCapRound);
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
